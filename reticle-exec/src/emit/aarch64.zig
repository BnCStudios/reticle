const std = @import("std");
const Buffer = @import("buffer.zig").Buffer;
const Op = @import("../abi.zig").Op;

pub fn emit(out: *Buffer, op: Op) !void {
    try out.word(0xb9401c01); // ldr w1, [x0, #28]
    const skip = out.len;
    try out.word(0); // cbz w1, done
    try out.word(0xb9401802); // ldr w2, [x0, #24]
    if (op.floating()) {
        try out.word(0xfd400000); // ldr d0, [x0]
        if (op != .sum_index_f64) try out.word(0xfd400401); // d1 = factor
        if (op == .mul_add_f64) try out.word(0xfd400802); // d2 = addend
    } else {
        try out.word(0xb9402003); // w3 = word
        try out.word(0xb9402404); // w4 = multiplier
        try out.word(0xb9402805); // w5 = increment
        if (op == .masked_affine_i32) try out.word(0xb9402c06); // w6 = mask
    }
    const loop = out.len;
    switch (op) {
        .sum_index_f64 => {
            try out.word(0x1e630041); // ucvtf d1, w2
            try out.word(0x1e612800); // fadd d0, d0, d1
        },
        .mul_f64, .mul_add_f64 => {
            try out.word(0x1e610800); // fmul d0, d0, d1
            if (op == .mul_add_f64) try out.word(0x1e622800); // fadd d0, d0, d2
        },
        .masked_affine_i32, .imul_affine_i32 => {
            try out.word(0x1b041463); // madd w3, w3, w4, w5
            if (op == .masked_affine_i32) try out.word(0x0a060063); // and w3, w3, w6
        },
    }
    try out.word(0x11000442); // add w2, w2, #1
    try out.word(0x71000421); // subs w1, w1, #1
    const back: u19 = 0 -% @as(u19, @intCast((out.len - loop) / 4));
    try out.word(0x54000001 | (@as(u32, back) << 5)); // b.ne loop
    try out.word(0xb9001802);
    try out.word(if (op.floating()) 0xfd000000 else 0xb9002003);
    const forward: u32 = @intCast((out.len - skip) / 4);
    std.mem.writeInt(u32, out.bytes[skip..][0..4], 0x34000001 | (forward << 5), .little);
    try out.word(0xd65f03c0);
}
