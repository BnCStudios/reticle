const std = @import("std");
const abi = @import("../abi.zig");
const cache = @import("../cache.zig");

test "native recurrences match scalar state including zero trips and wrap" {
    if (cache.target == null) return error.SkipZigTest;
    var vm = try cache.Cache.init(.{ .allow_jit = true });
    defer vm.deinit();
    for (std.enums.values(abi.Op)) |op| {
        for ([_]u32{ 0, 1, 3, 17 }) |trips| {
            var state: abi.KernelState = .{
                .index = 0xfffffffe,
                .trips = trips,
                .value = -1.25,
                .factor = -0.75,
                .addend = 0.25,
                .word = 0xfffffffd,
                .multiplier = 0xfffffffb,
                .increment = 13,
                .mask = 0x7f,
            };
            var expected = state;
            for (0..trips) |_| {
                switch (op) {
                    .sum_index_f64 => expected.value += @floatFromInt(expected.index),
                    .mul_f64 => expected.value *= expected.factor,
                    .mul_add_f64 => expected.value = expected.value * expected.factor + expected.addend,
                    .masked_affine_i32, .imul_affine_i32 => {
                        expected.word = expected.word *% expected.multiplier +% expected.increment;
                        if (op == .masked_affine_i32) expected.word &= expected.mask;
                    },
                }
                expected.index +%= 1;
            }
            vm.leaf(op)(&state);
            try std.testing.expectEqualDeep(expected, state);
        }
    }
}

// SysV arguments rdi = state and rsi = leaf. Save the caller's six registers,
// align the stack for the call and compare rsp against its saved value.
fn canary() callconv(.naked) void {
    asm volatile (
        \\ pushq %%rbx
        \\ pushq %%rbp
        \\ pushq %%r12
        \\ pushq %%r13
        \\ pushq %%r14
        \\ pushq %%r15
        \\ subq $8, %%rsp
        \\ movq %%rsp, (%%rsp)
        \\ movq $101, %%rbx
        \\ movq $102, %%rbp
        \\ movq $103, %%r12
        \\ movq $104, %%r13
        \\ movq $105, %%r14
        \\ movq $106, %%r15
        \\ callq *%%rsi
        \\ xorl %%eax, %%eax
        \\ cmpq %%rsp, (%%rsp)
        \\ jne 1f
        \\ cmpq $101, %%rbx
        \\ jne 1f
        \\ cmpq $102, %%rbp
        \\ jne 1f
        \\ cmpq $103, %%r12
        \\ jne 1f
        \\ cmpq $104, %%r13
        \\ jne 1f
        \\ cmpq $105, %%r14
        \\ jne 1f
        \\ cmpq $106, %%r15
        \\ jne 1f
        \\ movl $1, %%eax
        \\1:
        \\ addq $8, %%rsp
        \\ popq %%r15
        \\ popq %%r14
        \\ popq %%r13
        \\ popq %%r12
        \\ popq %%rbp
        \\ popq %%rbx
        \\ retq
    );
}

test "SysV callee saved registers and stack pointer" {
    if (cache.target != .sysv) return error.SkipZigTest;
    var vm = try cache.Cache.init(.{ .allow_jit = true });
    defer vm.deinit();
    const invoke: *const fn (*abi.KernelState, abi.Leaf) callconv(.c) u32 = @ptrCast(&canary);
    for (std.enums.values(abi.Op)) |op| {
        var state: abi.KernelState = .{ .trips = 5 };
        try std.testing.expectEqual(1, invoke(&state, vm.leaf(op)));
        try std.testing.expectEqual(5, state.index);
    }
}
