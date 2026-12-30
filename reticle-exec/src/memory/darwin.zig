//! Hardened runtime requires com.apple.security.cs.allow-jit. The write
//! switch covers every JIT page on this thread, so allow one live mapping.
//! A second document falls back until the owner has unmapped its page.
const std = @import("std");
const c = std.c;
extern "c" fn pthread_jit_write_protect_supported_np() c_int;
extern "c" fn pthread_jit_write_protect_np(c_int) void;
extern "c" fn sys_icache_invalidate([*]const u8, usize) void;

var live = std.atomic.Value(bool).init(false);

pub fn map(size: usize) ![]u8 {
    if (pthread_jit_write_protect_supported_np() == 0) return error.Unsupported;
    if (live.swap(true, .acquire)) return error.CacheFull;
    errdefer live.store(false, .release);
    const ptr = c.mmap(null, size, .{ .READ = true, .WRITE = true, .EXEC = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .JIT = true }, -1, 0);
    if (ptr == c.MAP_FAILED) return error.MapFailed;
    return @as([*]u8, @ptrCast(ptr))[0..size];
}

pub fn beginWrite() void {
    pthread_jit_write_protect_np(0);
}

pub fn endWrite() void {
    pthread_jit_write_protect_np(1);
}

pub fn seal(bytes: []const u8) !void {
    sys_icache_invalidate(bytes.ptr, bytes.len);
}

pub fn unmap(bytes: []const u8) void {
    if (c.munmap(@ptrCast(@alignCast(bytes.ptr)), bytes.len) != 0) @panic("munmap failed");
    live.store(false, .release);
}
