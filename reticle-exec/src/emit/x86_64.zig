const Buffer = @import("buffer.zig").Buffer;
const Op = @import("../abi.zig").Op;

pub fn emit(out: *Buffer, op: Op, sysv: bool) !void {
    // Normalize the first argument to rcx. On SysV rdi is read only.
    if (sysv) try out.put("\x48\x89\xf9");
    try out.put("\x8b\x51\x1c\x85\xd2\x74\x00"); // edx = trips, jz done
    const skip = out.len - 1;
    try out.put("\x44\x8b\x41\x18"); // r8d = index
    try out.put(if (op.floating()) "\xf2\x0f\x10\x01" else "\x8b\x41\x20");
    const loop = out.len;
    switch (op) {
        .sum_index_f64 => {
            try out.put("\xf2\x49\x0f\x2a\xc8"); // cvtsi2sd xmm1, r8 (zero extended)
            try out.put("\xf2\x0f\x58\xc1");
        },
        .mul_f64, .mul_add_f64 => {
            try out.put("\xf2\x0f\x59\x41\x08");
            if (op == .mul_add_f64) try out.put("\xf2\x0f\x58\x41\x10");
        },
        .masked_affine_i32, .imul_affine_i32 => {
            try out.put("\x0f\xaf\x41\x24\x03\x41\x28"); // imul, add
            if (op == .masked_affine_i32) try out.put("\x23\x41\x2c");
        },
    }
    try out.put("\x41\xff\xc0\xff\xca\x75"); // inc r8d, dec edx, jnz loop
    try out.put(&.{0 -% @as(u8, @intCast(out.len + 1 - loop))});
    try out.put("\x44\x89\x41\x18");
    try out.put(if (op.floating()) "\xf2\x0f\x11\x01" else "\x89\x41\x20");
    out.bytes[skip] = @intCast(out.len - (skip + 1));
    try out.put("\xc3");
}
