const std = @import("std");
const linux = std.os.linux;

pub fn map(size: usize) ![]u8 {
    // READ_IMPLIES_EXEC would turn the initial RW mapping into RWX.
    const personality = linux.syscall1(.personality, 0xffffffff);
    if (linux.errno(personality) != .SUCCESS or personality & 0x0400000 != 0) return error.UnsafePersonality;
    const addr = linux.mmap(null, size, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    if (linux.errno(addr) != .SUCCESS) return error.MapFailed;
    return @as([*]u8, @ptrFromInt(addr))[0..size];
}

pub fn seal(bytes: []const u8) !void {
    if (linux.mprotect(bytes.ptr, bytes.len, .{ .READ = true, .EXEC = true }) != 0)
        return error.ProtectFailed;
    if (@import("builtin").cpu.arch == .aarch64) flush(bytes);
}

fn flush(bytes: []const u8) void {
    const ctr = asm volatile ("mrs %[ctr], ctr_el0"
        : [ctr] "=r" (-> u64),
    );
    const start = @intFromPtr(bytes.ptr);
    const end = start + bytes.len;
    const dc = @as(usize, 4) << @intCast((ctr >> 16) & 15);
    const ic = @as(usize, 4) << @intCast(ctr & 15);
    var addr = start & ~(dc - 1);
    while (addr < end) : (addr += dc) {
        asm volatile ("dc cvau, %[addr]"
            :
            : [addr] "r" (addr),
            : .{ .memory = true });
    }
    asm volatile ("dsb ish" ::: .{ .memory = true });
    addr = start & ~(ic - 1);
    while (addr < end) : (addr += ic) {
        asm volatile ("ic ivau, %[addr]"
            :
            : [addr] "r" (addr),
            : .{ .memory = true });
    }
    asm volatile ("dsb ish" ::: .{ .memory = true });
    asm volatile ("isb" ::: .{ .memory = true });
}

pub fn unmap(bytes: []const u8) void {
    if (linux.munmap(bytes.ptr, bytes.len) != 0) @panic("munmap failed");
}

pub fn prohibit() bool {
    return linux.prctl(65, 1, 0, 0, 0) == 0; // PR_SET_MDWE, PR_MDWE_REFUSE_EXEC_GAIN
}
