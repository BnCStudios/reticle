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

const Win64Registers = extern struct {
    /// xmm6 to xmm15, both halves.
    xmm: [10][2]u64 align(16),
    /// rbx, rbp, rdi, rsi and r12 to r15.
    gpr: [8]u64,
};

// Win64 arguments rcx = state, rdx = leaf and r8 = registers. Call the leaf
// with the given registers and put there what it left in them. The frame holds
// the shadow space at 0, the caller's xmm6 to xmm15 at 32, rsp at 192 and r8
// at 200. Without the right rsp there is no way back, so that ends in ud2.
fn win64Canary() callconv(.naked) void {
    asm volatile (
        \\ pushq %%rbx
        \\ pushq %%rbp
        \\ pushq %%rdi
        \\ pushq %%rsi
        \\ pushq %%r12
        \\ pushq %%r13
        \\ pushq %%r14
        \\ pushq %%r15
        \\ subq $216, %%rsp
        \\ movaps %%xmm6, 32(%%rsp)
        \\ movaps %%xmm7, 48(%%rsp)
        \\ movaps %%xmm8, 64(%%rsp)
        \\ movaps %%xmm9, 80(%%rsp)
        \\ movaps %%xmm10, 96(%%rsp)
        \\ movaps %%xmm11, 112(%%rsp)
        \\ movaps %%xmm12, 128(%%rsp)
        \\ movaps %%xmm13, 144(%%rsp)
        \\ movaps %%xmm14, 160(%%rsp)
        \\ movaps %%xmm15, 176(%%rsp)
        \\ movq %%rsp, 192(%%rsp)
        \\ movq %%r8, 200(%%rsp)
        \\ movaps 0(%%r8), %%xmm6
        \\ movaps 16(%%r8), %%xmm7
        \\ movaps 32(%%r8), %%xmm8
        \\ movaps 48(%%r8), %%xmm9
        \\ movaps 64(%%r8), %%xmm10
        \\ movaps 80(%%r8), %%xmm11
        \\ movaps 96(%%r8), %%xmm12
        \\ movaps 112(%%r8), %%xmm13
        \\ movaps 128(%%r8), %%xmm14
        \\ movaps 144(%%r8), %%xmm15
        \\ movq 160(%%r8), %%rbx
        \\ movq 168(%%r8), %%rbp
        \\ movq 176(%%r8), %%rdi
        \\ movq 184(%%r8), %%rsi
        \\ movq 192(%%r8), %%r12
        \\ movq 200(%%r8), %%r13
        \\ movq 208(%%r8), %%r14
        \\ movq 216(%%r8), %%r15
        \\ callq *%%rdx
        \\ cmpq %%rsp, 192(%%rsp)
        \\ je 1f
        \\ ud2
        \\1:
        \\ movq 200(%%rsp), %%rax
        \\ movaps %%xmm6, 0(%%rax)
        \\ movaps %%xmm7, 16(%%rax)
        \\ movaps %%xmm8, 32(%%rax)
        \\ movaps %%xmm9, 48(%%rax)
        \\ movaps %%xmm10, 64(%%rax)
        \\ movaps %%xmm11, 80(%%rax)
        \\ movaps %%xmm12, 96(%%rax)
        \\ movaps %%xmm13, 112(%%rax)
        \\ movaps %%xmm14, 128(%%rax)
        \\ movaps %%xmm15, 144(%%rax)
        \\ movq %%rbx, 160(%%rax)
        \\ movq %%rbp, 168(%%rax)
        \\ movq %%rdi, 176(%%rax)
        \\ movq %%rsi, 184(%%rax)
        \\ movq %%r12, 192(%%rax)
        \\ movq %%r13, 200(%%rax)
        \\ movq %%r14, 208(%%rax)
        \\ movq %%r15, 216(%%rax)
        \\ movaps 32(%%rsp), %%xmm6
        \\ movaps 48(%%rsp), %%xmm7
        \\ movaps 64(%%rsp), %%xmm8
        \\ movaps 80(%%rsp), %%xmm9
        \\ movaps 96(%%rsp), %%xmm10
        \\ movaps 112(%%rsp), %%xmm11
        \\ movaps 128(%%rsp), %%xmm12
        \\ movaps 144(%%rsp), %%xmm13
        \\ movaps 160(%%rsp), %%xmm14
        \\ movaps 176(%%rsp), %%xmm15
        \\ addq $216, %%rsp
        \\ popq %%r15
        \\ popq %%r14
        \\ popq %%r13
        \\ popq %%r12
        \\ popq %%rsi
        \\ popq %%rdi
        \\ popq %%rbp
        \\ popq %%rbx
        \\ retq
    );
}

// What a leaf with a wrong register allocation could do.
fn clobberWin64() callconv(.naked) void {
    asm volatile (
        \\ xorps %%xmm15, %%xmm15
        \\ xorl %%esi, %%esi
        \\ retq
    );
}

test "Win64 callee saved registers and stack pointer" {
    if (cache.target != .win64) return error.SkipZigTest;
    var vm = try cache.Cache.init(.{ .allow_jit = true });
    defer vm.deinit();
    const invoke: *const fn (*abi.KernelState, abi.Leaf, *Win64Registers) callconv(.c) void = @ptrCast(&win64Canary);
    var wanted: Win64Registers = undefined;
    for (&wanted.xmm, 0..) |*pair, i| pair.* = .{ 0x6000 + i, ~@as(u64, 0x6000 + i) };
    for (&wanted.gpr, 0..) |*word, i| word.* = 0xa5a5_0000_0000_0000 + i;
    for (std.enums.values(abi.Op)) |op| {
        var state: abi.KernelState = .{ .trips = 5 };
        var seen = wanted;
        invoke(&state, vm.leaf(op), &seen);
        try std.testing.expectEqualDeep(wanted, seen);
        try std.testing.expectEqual(5, state.index);
    }
    var state: abi.KernelState = .{};
    var seen = wanted;
    invoke(&state, @ptrCast(&clobberWin64), &seen);
    wanted.xmm[9] = .{ 0, 0 };
    wanted.gpr[3] = 0;
    try std.testing.expectEqualDeep(wanted, seen);
}
