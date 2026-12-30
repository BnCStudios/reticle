//! What the interpreter and a numeric kernel agree on. A kernel runs a known number of rounds of a
//! loop on plain numbers. It gets no value, scope, object or address of the engine, calls nothing and
//! makes nothing, so it can neither fail nor stop early: all that could end it is worked out before.
//!
//! When a loop with rounds of `cost` parts has run `n` of them in a segment, then at its head
//! - the counter and the accumulator are what they are after `n` rounds,
//! - `debit(n, cost)` parts of the budget are used up, and nothing is on the operand stack.
//! Whatever `Exit` says, the interpreter goes on there as if it had run the rounds itself. The jump
//! back that led to the loop is paid for already, and the comparison that ends it is still to come.

const std = @import("std");

/// The only thing that a kernel gets. The layout is part of the interface for native code.
pub const KernelState = extern struct {
    /// The accumulator of a kernel of binary64 numbers.
    value: f64 = 0,
    factor: f64 = 1,
    addend: f64 = 0,
    /// The counter of the loop. A kernel adds `trips` to it, modulo 2^32.
    index: u32 = 0,
    /// How many rounds to run. A kernel leaves this and the operands as they are.
    trips: u32 = 0,
    /// The accumulator of a kernel of 32 bit integers.
    word: u32 = 0,
    multiplier: u32 = 1,
    increment: u32 = 0,
    mask: u32 = std.math.maxInt(u32),
};

comptime {
    if (@sizeOf(KernelState) != 48 or @alignOf(KernelState) != 8) @compileError("the size of the kernel state is fixed");
    for (@typeInfo(KernelState).@"struct".field_names, [_]usize{ 0, 8, 16, 24, 28, 32, 36, 40, 44 }) |name, offset| {
        if (@offsetOf(KernelState, name) != offset) @compileError("the kernel state has moved: " ++ name);
    }
}

/// What one round does. Binary64 operations round one by one, integers wrap at 32 bits.
pub const Op = enum(u8) {
    /// value += index
    sum_index_f64,
    /// value *= factor
    mul_f64,
    /// value = value * factor + addend, rounded twice
    mul_add_f64,
    /// word = (word * multiplier + increment) & mask
    masked_affine_i32,
    /// word = word * multiplier + increment
    imul_affine_i32,
    /// value = value + index + addend, rounded twice
    sum_index_add_f64,
    /// word = (word + index + increment) & mask
    masked_sum_i32,
};

pub const Leaf = *const fn (*KernelState) callconv(.c) void;

/// Kernels in memory that an embedder has made executable. This package has none, and needs none.
pub const CodeMemory = struct {
    ctx: *anyopaque,
    /// The kernel for `op`, or null to run the one that is compiled in. Asked before each segment, on the
    /// thread of the `Vm`. The kernel has to stay until the `Vm` is gone.
    leaf: *const fn (ctx: *anyopaque, op: Op) ?Leaf,
};

/// Why a segment has no more rounds.
pub const Exit = enum(u32) {
    /// The next counter is no integer from 0 up to 2^32.
    refused = 0,
    /// The condition of the loop is false next.
    bound = 1,
    /// The budget, or what is left until `Limits.stop` is asked, does not cover another round.
    fuel = 2,
    /// The next round takes the side arm.
    side_arm = 3,
    /// `max_trips` ran, and another segment can follow.
    limit = 4,
};

pub const Segment = struct { trips: u32, exit: Exit };

/// A bound for how long nothing but the kernel runs, some microseconds.
pub const max_trips = 4096;

/// Counters stay below this.
pub const index_end = 1 << 32;

/// Integers up to here, and only those, are all exact in binary64.
pub const exact_end = 1 << 53;

/// What `trips` rounds cost. `Block.cost` has the prices of `vm/budget.zig` for one.
pub fn debit(trips: u32, cost: usize) usize {
    return @as(usize, trips) * cost;
}
