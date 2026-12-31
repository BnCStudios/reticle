const std = @import("std");
const linux = std.os.linux;
const memory = @import("../memory/linux.zig");
const cache = @import("../cache.zig");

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
