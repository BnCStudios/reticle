//! Which kernel does what a loop does, for which numbers, and how many rounds of it can run at once.
//! What cannot be shown to be the same has no plan and stays with `vm/hot_blocks.zig`.

const std = @import("std");
const contract = @import("contract.zig");
const value = @import("../value.zig");

const Exit = contract.Exit;
const KernelState = contract.KernelState;

/// What a loop does with its accumulator before the sum with `addend` and the `mask`.
pub const Update = enum { add_index, multiply, method };

/// One round: x = ((x + i or x * operand or method(x, operand)) + addend) & mask.
pub const Round = struct {
    update: Update,
    operand: f64 = 0,
    addend: ?f64 = null,
    mask: ?i32 = null,
};

pub const Plan = struct {
    op: contract.Op,
    /// The method has to be `Math.imul` itself.
    needs_imul: bool = false,
    /// Null when every number will do. Otherwise the accumulator has to be an integer that is no
    /// further from zero than this, as it always is after one round.
    reach: ?f64 = null,
    factor: f64 = 1,
    /// The sum with -0 changes no number.
    addend: f64 = -0.0,
    multiplier: u32 = 1,
    increment: u32 = 0,
    mask: u32 = std.math.maxInt(u32),

    pub fn admits(self: *const Plan, x: f64) bool {
        const reach = self.reach orelse return true;
        return @abs(x) <= reach and @trunc(x) == x;
    }

    /// What a kernel starts with. `admits(x)` is true.
    pub fn load(self: *const Plan, x: f64, index: u32, trips: u32) KernelState {
        return .{
            .value = x,
            .factor = self.factor,
            .addend = self.addend,
            .index = index,
            .trips = trips,
            .word = if (self.wraps()) wordOf(x) else 0,
            .multiplier = self.multiplier,
            .increment = self.increment,
            .mask = self.mask,
        };
    }

    /// The accumulator after at least one round.
    pub fn result(self: *const Plan, state: *const KernelState) f64 {
        if (!self.wraps()) return state.value;
        // Without a mask the last sum is one of numbers, and can leave the 32 bits.
        if (self.op == .imul_affine_i32) return signed(state.word -% self.increment) + self.addend;
        return signed(state.word);
    }

    fn wraps(self: *const Plan) bool {
        return switch (self.op) {
            .masked_affine_i32, .imul_affine_i32, .masked_sum_i32 => true,
            .sum_index_f64, .mul_f64, .mul_add_f64, .sum_index_add_f64 => false,
        };
    }
};

/// ECMA-262 `ToUint32`, of every number.
fn wordOf(n: f64) u32 {
    return @bitCast((value.Value{ .number = n }).toInt32());
}

fn signed(word: u32) f64 {
    return @floatFromInt(@as(i32, @bitCast(word)));
}

fn isInteger(n: f64) bool {
    return std.math.isFinite(n) and @trunc(n) == n;
}

/// The kernel for `round`, if there is one that gives the same numbers.
pub fn of(round: Round) ?Plan {
    const addend = round.addend orelse -0.0;
    if (round.mask == null) switch (round.update) {
        .add_index => return .{ .op = if (round.addend == null) .sum_index_f64 else .sum_index_add_f64, .addend = addend },
        .multiply => return .{ .op = if (round.addend == null) .mul_f64 else .mul_add_f64, .factor = round.operand, .addend = addend },
        .method => {},
    };

    // All others wrap at 32 bits. That gives the same as numbers do while every number on the way
    // to the mask, or to the next `imul`, is an exact integer. Sums below have a bound that is
    // itself exact, or at least 2^53 also after rounding.
    if (!isInteger(addend)) return null;
    const mask = round.mask orelse -1;
    // How far from zero the accumulator can be after the mask.
    const reach: f64 = if (mask < 0) 1 << 31 else @floatFromInt(mask);
    const furthest = switch (round.update) {
        .add_index => reach + contract.index_end,
        .multiply => if (isInteger(round.operand)) reach * @abs(round.operand) else return null,
        .method => 1 << 31,
    };
    if (!(furthest + @abs(addend) < contract.exact_end)) return null;
    return .{
        .op = if (round.mask == null) .imul_affine_i32 else if (round.update == .add_index) .masked_sum_i32 else .masked_affine_i32,
        .needs_imul = round.update == .method,
        .reach = if (round.update == .method) null else reach,
        .addend = addend,
        .multiplier = if (round.update == .add_index) 1 else wordOf(round.operand),
        .increment = wordOf(addend),
        .mask = @bitCast(mask),
    };
}

/// `n` as a counter: an integer from 0 up to 2^32, but not -0, which a sum can tell from 0.
fn counter(n: f64) ?u32 {
    if (!(n >= 0 and n < contract.index_end) or std.math.signbit(n) or @trunc(n) != n) return null;
    return @intFromFloat(n);
}

/// How many rounds can run from the counter `i` on: while `i < end`, before the one with `i == side`, and
/// as long as `left` pays `cost` for each. That is exact, as `i` goes up by one.
pub fn segment(i: f64, end: f64, side: ?f64, left: usize, cost: usize) contract.Segment {
    const start = counter(i) orelse return .{ .trips = 0, .exit = .refused };
    if (!(i < end)) return .{ .trips = 0, .exit = .bound };
    // Behind the last counter that has a round.
    const stop: u64 = if (end >= contract.index_end) contract.index_end else @intFromFloat(@ceil(end));
    var trips = stop - start;
    var exit: Exit = if (end > contract.index_end) .refused else .bound;
    if (side) |at| if (at >= i and at - i < @as(f64, @floatFromInt(trips))) {
        trips = @intFromFloat(at - i);
        exit = .side_arm;
    };
    if (trips > contract.max_trips) {
        trips = contract.max_trips;
        exit = .limit;
    }
    if (trips * cost > left) {
        trips = left / cost;
        exit = .fuel;
    }
    return .{ .trips = @intCast(trips), .exit = exit };
}
