const std = @import("std");
const linux = std.os.linux;
const memory = @import("../memory/linux.zig");
const windows = @import("../memory/windows.zig");
const darwin = @import("../memory/darwin.zig");
const cache = @import("../cache.zig");
const abi = @import("../abi.zig");

fn checkMaps(address: usize, expected: ?[]const u8) !void {
    const fd = linux.open("/proc/self/maps", .{}, 0);
    if (linux.errno(fd) != .SUCCESS) return error.NoMaps;
    defer _ = linux.close(@intCast(fd));
    var data: [256 * 1024]u8 = undefined;
    var len: usize = 0;
    while (true) {
        if (len == data.len) return error.MapsTooLarge;
        const n = linux.read(@intCast(fd), data[len..].ptr, data.len - len);
        if (linux.errno(n) != .SUCCESS) return error.ReadFailed;
        if (n == 0) break;
        len += n;
    }
    var lines = std.mem.tokenizeScalar(u8, data[0..len], '\n');
    var found = false;
    while (lines.next()) |line| {
        var words = std.mem.tokenizeAny(u8, line, "- ");
        const start = try std.fmt.parseInt(usize, words.next().?, 16);
        const end = try std.fmt.parseInt(usize, words.next().?, 16);
        const perms = line[std.mem.indexOfScalar(u8, line, ' ').? + 1 ..][0..4];
        try std.testing.expect(!(perms[1] == 'w' and perms[2] == 'x'));
        if (start <= address and address < end) {
            found = true;
            std.debug.print("maps {s}\n", .{line});
            try std.testing.expectEqualStrings(expected orelse return error.StillMapped, perms);
        }
    }
    try std.testing.expectEqual(expected != null, found);
}

test "Linux W^X mapping and teardown" {
    if (@import("builtin").os.tag != .linux or cache.target == null) return error.SkipZigTest;
    {
        const page = try memory.map(std.heap.pageSize());
        defer memory.unmap(page);
        try checkMaps(@intFromPtr(page.ptr), "rw-p");
        try memory.seal(page);
        try checkMaps(@intFromPtr(page.ptr), "r-xp");
    }
    const address = blk: {
        var vm = try cache.Cache.init(.{ .allow_jit = true });
        defer vm.deinit();
        const addr = @intFromPtr(vm.leaf(.mul_add_f64));
        try checkMaps(addr, "r-xp");
        break :blk addr;
    };
    try checkMaps(address, null);
}

test "distinct VMs own separate immutable trap-padded pages" {
    if (cache.target == null) return error.SkipZigTest;
    var a = try cache.Cache.init(.{ .allow_jit = true });
    defer a.deinit();
    if (cache.target.? == .aarch64) {
        try std.testing.expectEqualSlices(u8, "\x00\x00\x20\xd4", a.page[a.page.len - 4 ..]);
    } else try std.testing.expectEqual(@as(u8, 0xcc), a.page[a.page.len - 1]);
    if (@import("builtin").os.tag == .macos) {
        try std.testing.expectError(error.CacheFull, cache.Cache.init(.{ .allow_jit = true }));
    } else {
        var b = try cache.Cache.init(.{ .allow_jit = true });
        defer b.deinit();
        try std.testing.expect(a.leaf(.mul_f64) != b.leaf(.mul_f64));
    }
}

const Region = extern struct {
    base: usize,
    allocation_base: usize,
    allocation_protect: u32,
    partition: u32,
    size: usize,
    state: u32,
    protect: u32,
    type: u32,
};
extern "kernel32" fn VirtualQuery(usize, *Region, usize) callconv(.winapi) usize;

fn expectRegion(address: usize, state: u32, protect: u32) !void {
    var region: Region = undefined;
    try std.testing.expectEqual(@sizeOf(Region), VirtualQuery(address, &region, @sizeOf(Region)));
    try std.testing.expectEqual(state, region.state);
    try std.testing.expectEqual(protect, region.protect);
}

test "Windows W^X mapping and teardown" {
    if (@import("builtin").os.tag != .windows or cache.target == null) return error.SkipZigTest;
    const commit = 0x1000;
    const free = 0x10000;
    {
        const page = try windows.map(std.heap.pageSize());
        defer windows.unmap(page);
        try expectRegion(@intFromPtr(page.ptr), commit, 0x04); // PAGE_READWRITE
        try windows.seal(page);
        try expectRegion(@intFromPtr(page.ptr), commit, 0x20); // PAGE_EXECUTE_READ
    }
    var vm = try cache.Cache.init(.{ .allow_jit = true });
    const address = @intFromPtr(vm.page.ptr);
    try expectRegion(address, commit, 0x20);
    vm.deinit();
    try expectRegion(address, free, 0x01); // PAGE_NOACCESS
}

// Executing faults while the write window of this thread is open, and runs the
// old instructions when the instruction cache still holds them.
test "Darwin write window closes and new instructions run" {
    if (@import("builtin").os.tag != .macos or cache.target == null) return error.SkipZigTest;
    const page = try darwin.map(std.heap.pageSize());
    defer darwin.unmap(page);
    const answer: *const fn () callconv(.c) u32 = @ptrCast(@alignCast(page.ptr));
    for (0..4096) |i| {
        {
            darwin.beginWrite();
            defer darwin.endWrite();
            std.mem.writeInt(u32, page[0..4], 0x52800000 | (@as(u32, @intCast(i)) << 5), .little); // mov w0, #i
            std.mem.writeInt(u32, page[4..8], 0xd65f03c0, .little); // ret
        }
        try darwin.seal(page);
        try std.testing.expectEqual(i, answer());
    }
}

test "Darwin navigation falls back while the last document owns the page" {
    if (@import("builtin").os.tag != .macos or cache.target == null) return error.SkipZigTest;
    var document = try cache.Cache.init(.{ .allow_jit = true });
    // More refusals than pages in the budget, so a reservation that one of them kept would show.
    for (0..cache.hard_limit / std.heap.pageSize() + 1) |_| {
        try std.testing.expectError(error.CacheFull, cache.Cache.init(.{ .allow_jit = true, .limit = cache.hard_limit }));
        document.deinit();
        document = try cache.Cache.init(.{ .allow_jit = true });
        var state: abi.KernelState = .{ .trips = 3, .value = 2, .factor = 3 };
        document.leaf(.mul_f64)(&state);
        try std.testing.expectEqual(54, state.value);
    }
    document.deinit();
}
