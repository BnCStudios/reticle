//! The kernels in compiled Zig: one loop for each `contract.Op`, with nothing else in it.

const std = @import("std");
const contract = @import("contract.zig");

const KernelState = contract.KernelState;
const Op = contract.Op;

pub fn of(op: Op) contract.Leaf {
    return kernels[@backingInt(op)];
}

const kernels = blk: {
    const ops = std.enums.values(Op);
    var table: [ops.len]contract.Leaf = undefined;
    for (ops) |op| table[@backingInt(op)] = Kernel(op).run;
    break :blk table;
};

fn Kernel(comptime op: Op) type {
    return struct {
        fn run(state: *KernelState) callconv(.c) void {
            // Not through the pointer, so that all of it stays in registers.
            var s = state.*;
            for (0..s.trips) |_| {
                round(&s);
                s.index +%= 1;
            }
            state.value = s.value;
            state.word = s.word;
            state.index = s.index;
        }

        inline fn round(s: *KernelState) void {
            switch (op) {
                .sum_index_f64 => s.value += @floatFromInt(s.index),
                .mul_f64 => s.value *= s.factor,
                .mul_add_f64 => {
                    const product = s.value * s.factor;
                    s.value = product + s.addend;
                },
                .masked_affine_i32 => s.word = (s.word *% s.multiplier +% s.increment) & s.mask,
                .imul_affine_i32 => s.word = s.word *% s.multiplier +% s.increment,
                .sum_index_add_f64 => {
                    const sum = s.value + @as(f64, @floatFromInt(s.index));
                    s.value = sum + s.addend;
                },
                .masked_sum_i32 => s.word = (s.word +% s.index +% s.increment) & s.mask,
            }
        }
    };
}
