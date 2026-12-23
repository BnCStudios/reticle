//! Where a script must stop recursing so that the native stack never runs out.
//! The evaluator recurses natively, and how much one JavaScript call takes
//! depends on the platform and build mode, so counted limits cannot bound it.
const std = @import("std");
const builtin = @import("builtin");

/// What the engine may use between two checks. Host callbacks run in what is
/// left of it. Unoptimized frames are far larger.
pub const reserve = if (builtin.mode == .debug) 2 << 20 else 1 << 20;

/// The frames that hold one execution, which are entered before any script
/// recursion and so need room of their own.
pub const execution = if (builtin.mode == .debug) 5 << 20 else 2 << 20;

/// Linux keeps at least twice this much address space free below the first
/// thread's stack, so the stack can grow this far whatever its limit says.
const first_thread_span = 64 << 20;

/// The lowest address at which a script may still go deeper on this thread.
pub fn floor() usize {
    return floorAbove(bottom());
}

/// No address will do where the bottom is unknown: a guess could let a script
/// run off a small stack.
pub fn floorAbove(low: ?usize) usize {
    return (low orelse return std.math.maxInt(usize)) +| reserve;
}

/// Whether an execution can start here at all.
pub fn hasRoom() bool {
    return @frameAddress() >= floor() +| execution;
}

/// Lowest address the stack of the current thread can reach; null if unknown.
fn bottom() ?usize {
    if (comptime builtin.os.tag.isDarwin()) {
        const thread = std.c.pthread_self();
        return @intFromPtr(pthread_get_stackaddr_np(thread)) -| pthread_get_stacksize_np(thread);
    }
    if (builtin.os.tag == .windows) {
        var low: usize = 0;
        var high: usize = 0;
        GetCurrentThreadStackLimits(&low, &high);
        return low;
    }
    if (builtin.os.tag == .linux) {
        const linux = std.os.linux;
        if (linux.gettid() != linux.getpid()) return mappingStart("/proc/self/maps", @frameAddress());
        // The first thread's mapping grows, up to a limit that may change.
        // The program's name lies at the top of that stack.
        const limit = std.posix.getrlimit(.STACK) catch return null;
        return firstThreadBottom(linux.getauxval(std.elf.AT.EXECFN), limit.cur);
    }
    return null;
}

pub fn firstThreadBottom(top: usize, limit: u64) ?usize {
    if (top < first_thread_span) return null;
    return top - @as(usize, @intCast(@min(limit, first_thread_span)));
}

/// Start of the mapping that holds `address`; a guard page ends it.
fn mappingStart(maps: [*:0]const u8, address: usize) ?usize {
    const linux = std.os.linux;
    const opened = linux.open(maps, .{ .CLOEXEC = true }, 0);
    if (linux.errno(opened) != .SUCCESS) return null;
    const fd: linux.fd_t = @intCast(opened);
    defer _ = linux.close(fd);
    var buffer: [1024]u8 = undefined;
    // Each line starts with "start-end " in hexadecimal.
    var bounds: [2]usize = @splat(0);
    var field: usize = 0;
    while (true) {
        const count = linux.read(fd, &buffer, buffer.len);
        if (linux.errno(count) != .SUCCESS or count == 0) return null;
        for (buffer[0..count]) |c| {
            if (c == '\n') {
                bounds = @splat(0);
                field = 0;
            } else if (field < 2) {
                if (std.fmt.charToDigit(c, 16)) |digit| {
                    bounds[field] = bounds[field] *% 16 +% digit;
                } else |_| {
                    field += 1;
                    if (field == 2 and address >= bounds[0] and address < bounds[1]) return bounds[0];
                }
            }
        }
    }
}

extern "c" fn pthread_get_stackaddr_np(thread: std.c.pthread_t) *anyopaque;
extern "c" fn pthread_get_stacksize_np(thread: std.c.pthread_t) usize;
extern "kernel32" fn GetCurrentThreadStackLimits(low: *usize, high: *usize) callconv(.winapi) void;
