const kernel = struct {
    extern "kernel32" fn VirtualAlloc(?*anyopaque, usize, u32, u32) callconv(.winapi) ?[*]u8;
    extern "kernel32" fn VirtualFree([*]const u8, usize, u32) callconv(.winapi) i32;
    extern "kernel32" fn VirtualProtect([*]const u8, usize, u32, *u32) callconv(.winapi) i32;
    extern "kernel32" fn GetCurrentProcess() callconv(.winapi) *anyopaque;
    extern "kernel32" fn FlushInstructionCache(*anyopaque, [*]const u8, usize) callconv(.winapi) i32;
    extern "kernel32" fn SetProcessMitigationPolicy(u32, *const u32, usize) callconv(.winapi) i32;
};

pub fn map(size: usize) ![]u8 {
    const ptr = kernel.VirtualAlloc(null, size, 0x3000, 0x04) orelse return error.MapFailed; // RESERVE | COMMIT, PAGE_READWRITE
    return ptr[0..size];
}

pub fn seal(bytes: []const u8) !void {
    var old: u32 = undefined;
    if (kernel.VirtualProtect(bytes.ptr, bytes.len, 0x20, &old) == 0 or old != 0x04) return error.ProtectFailed; // PAGE_EXECUTE_READ
    if (kernel.FlushInstructionCache(kernel.GetCurrentProcess(), bytes.ptr, bytes.len) == 0) return error.FlushFailed;
}

pub fn unmap(bytes: []const u8) void {
    if (kernel.VirtualFree(bytes.ptr, 0, 0x8000) == 0) @panic("VirtualFree failed");
}

pub fn prohibit() bool {
    const flags: u32 = 1; // ProhibitDynamicCode
    return kernel.SetProcessMitigationPolicy(2, &flags, @sizeOf(u32)) != 0; // ProcessDynamicCodePolicy
}
