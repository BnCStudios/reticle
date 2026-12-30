const std = @import("std");
const builtin = @import("builtin");
const abi = @import("abi.zig");
const buffer = @import("emit/buffer.zig");
const verify = @import("verify.zig").verify;

pub const target: ?abi.Target = switch (builtin.os.tag) {
    .linux, .windows => switch (builtin.cpu.arch) {
        .x86_64 => if (builtin.os.tag == .windows) .win64 else .sysv,
        .aarch64 => .aarch64,
        else => null,
    },
    .macos => if (builtin.cpu.arch == .aarch64) .aarch64 else null,
    else => null,
};

const Provider = switch (builtin.os.tag) {
    .linux => @import("memory/linux.zig"),
    .windows => @import("memory/windows.zig"),
    .macos => @import("memory/darwin.zig"),
    else => struct {},
};

/// Irreversible. Only the headless entry point of an exec-enabled build
/// should call this, before starting workers, for a process-wide opt-out.
pub fn prohibitDynamicCode() bool {
    if (target == null) return false;
    return switch (builtin.os.tag) {
        .linux, .windows => Provider.prohibit(),
        else => false,
    };
}

pub const default_limit = 4 << 20;
pub const hard_limit = 16 << 20;
pub const Options = struct {
    allow_jit: bool = false,
    is_private: bool = false,
    /// Ceiling on aggregate process usage when admitting this document.
    limit: usize = default_limit,
};

pub const Budget = struct {
    used: std.atomic.Value(usize) = .init(0),

    pub fn reserve(self: *Budget, size: usize, limit: usize) !void {
        const cap = @min(limit, hard_limit);
        var old = self.used.load(.monotonic);
        while (true) {
            if (old > cap or size > cap - old) return error.CacheFull;
            old = self.used.cmpxchgWeak(old, old + size, .monotonic, .monotonic) orelse return;
        }
    }

    fn release(self: *Budget, size: usize) void {
        const old = self.used.fetchSub(size, .monotonic);
        std.debug.assert(old >= size);
    }
};

var process: Budget = .{};

/// Owned by one VM. Do not copy. Stop all callers before deinit.
/// All operations fit on one page, so a cache never grows or evicts.
pub const Cache = struct {
    page: []const u8,

    pub fn init(options: Options) !Cache {
        if (target == null) return error.Unsupported;
        return create(Provider, &process, options);
    }

    /// The pointer is valid only for this cache's lifetime.
    pub fn leaf(self: *const Cache, op: abi.Op) abi.Leaf {
        const offset = @as(usize, @backingInt(op)) * buffer.slot_size;
        return @ptrCast(@alignCast(self.page.ptr + offset));
    }

    pub fn deinit(self: *Cache) void {
        if (target != null) {
            Provider.unmap(self.page);
            process.release(self.page.len);
        }
        self.* = undefined;
    }
};

/// Generic only inside the package, so tests can inject OS failures without
/// callbacks or allocation inside a Darwin write window.
pub fn create(comptime Memory: type, budget: *Budget, options: Options) !Cache {
    if (!options.allow_jit or options.is_private) return error.Disabled;
    const size = std.heap.pageSize();
    try budget.reserve(size, options.limit);
    errdefer budget.release(size);
    const page = try Memory.map(size);
    errdefer Memory.unmap(page);
    {
        if (@hasDecl(Memory, "beginWrite")) Memory.beginWrite();
        defer if (@hasDecl(Memory, "endWrite")) Memory.endWrite();
        try fill(page, target orelse return error.Unsupported);
    }
    try Memory.seal(page);
    return .{ .page = page };
}

fn fill(page: []u8, machine: abi.Target) !void {
    switch (machine) {
        .sysv, .win64 => @memset(page, 0xcc),
        .aarch64 => {
            var i: usize = 0;
            while (i < page.len) : (i += 4)
                std.mem.writeInt(u32, page[i..][0..4], 0xd4200000, .little); // brk #0
        },
    }
    for (std.enums.values(abi.Op), 0..) |op, i| {
        const slot = page[i * buffer.slot_size ..][0..buffer.slot_size];
        const code = try buffer.emit(slot, machine, op);
        try verify(machine, op, code);
    }
}
