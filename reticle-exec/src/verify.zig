//! Closed instruction language. Each operation has exactly one legal encoding
//! per ABI. Match independent golden bytes, including all ModRM/register and
//! displacement bits. No prefix, trailing data or alternate branch is legal.
const std = @import("std");
const abi = @import("abi.zig");

pub fn verify(target: abi.Target, op: abi.Op, code: []const u8) error{InvalidCode}!void {
    switch (target) {
        .aarch64 => {
            const words = arm(op);
            if (code.len != words.len * 4) return error.InvalidCode;
            for (words, 0..) |word, i| {
                if (std.mem.readInt(u32, code[i * 4 ..][0..4], .little) != word)
                    return error.InvalidCode;
            }
        },
        .sysv, .win64 => {
            const prefix = "\x48\x89\xf9"; // mov rcx, rdi
            const body = if (target == .sysv) std.mem.cutPrefix(u8, code, prefix) orelse return error.InvalidCode else code;
            if (!std.mem.eql(u8, body, x86(op))) return error.InvalidCode;
        },
    }
}

// jz lands exactly on ret. jnz lands on the first arithmetic instruction.
fn x86(op: abi.Op) []const u8 {
    const start = "\x8b\x51\x1c\x85\xd2\x74";
    const fp = "\x44\x8b\x41\x18\xf2\x0f\x10\x01";
    const int = "\x44\x8b\x41\x18\x8b\x41\x20";
    const next = "\x41\xff\xc0\xff\xca\x75";
    const end_fp = "\x44\x89\x41\x18\xf2\x0f\x11\x01\xc3";
    const end_int = "\x44\x89\x41\x18\x89\x41\x20\xc3";
    return switch (op) {
        .sum_index_f64 => start ++ "\x20" ++ fp ++ "\xf2\x49\x0f\x2a\xc8\xf2\x0f\x58\xc1" ++ next ++ "\xf0" ++ end_fp,
        .mul_f64 => start ++ "\x1c" ++ fp ++ "\xf2\x0f\x59\x41\x08" ++ next ++ "\xf4" ++ end_fp,
        .mul_add_f64 => start ++ "\x21" ++ fp ++ "\xf2\x0f\x59\x41\x08\xf2\x0f\x58\x41\x10" ++ next ++ "\xef" ++ end_fp,
        .masked_affine_i32 => start ++ "\x1f" ++ int ++ "\x0f\xaf\x41\x24\x03\x41\x28\x23\x41\x2c" ++ next ++ "\xef" ++ end_int,
        .imul_affine_i32 => start ++ "\x1c" ++ int ++ "\x0f\xaf\x41\x24\x03\x41\x28" ++ next ++ "\xf2" ++ end_int,
    };
}

// cbz skips to ret. b.ne goes back four or three whole instructions.
fn arm(op: abi.Op) []const u32 {
    return switch (op) {
        .sum_index_f64 => &.{ 0xb9401c01, 0x34000141, 0xb9401802, 0xfd400000, 0x1e630041, 0x1e612800, 0x11000442, 0x71000421, 0x54ffff81, 0xb9001802, 0xfd000000, 0xd65f03c0 },
        .mul_f64 => &.{ 0xb9401c01, 0x34000141, 0xb9401802, 0xfd400000, 0xfd400401, 0x1e610800, 0x11000442, 0x71000421, 0x54ffffa1, 0xb9001802, 0xfd000000, 0xd65f03c0 },
        .mul_add_f64 => &.{ 0xb9401c01, 0x34000181, 0xb9401802, 0xfd400000, 0xfd400401, 0xfd400802, 0x1e610800, 0x1e622800, 0x11000442, 0x71000421, 0x54ffff81, 0xb9001802, 0xfd000000, 0xd65f03c0 },
        .masked_affine_i32 => &.{ 0xb9401c01, 0x340001a1, 0xb9401802, 0xb9402003, 0xb9402404, 0xb9402805, 0xb9402c06, 0x1b041463, 0x0a060063, 0x11000442, 0x71000421, 0x54ffff81, 0xb9001802, 0xb9002003, 0xd65f03c0 },
        .imul_affine_i32 => &.{ 0xb9401c01, 0x34000161, 0xb9401802, 0xb9402003, 0xb9402404, 0xb9402805, 0x1b041463, 0x11000442, 0x71000421, 0x54ffffa1, 0xb9001802, 0xb9002003, 0xd65f03c0 },
    };
}
