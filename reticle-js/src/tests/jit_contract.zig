//! The numeric kernels by themselves: what a round comes to, how many run, and the interface for an
//! embedder with machine code. Nothing here runs script but the last tests.

const std = @import("std");
const contract = @import("../jit/contract.zig");
const evaluate = @import("../jit/evaluate.zig");
const kernel = @import("../jit/kernel.zig");
const planning = @import("../jit/plan.zig");
const vm_mod = @import("../vm.zig");

const testing = std.testing;
const KernelState = contract.KernelState;
const Vm = vm_mod.Vm;
const inf = std.math.inf(f64);
const nan = std.math.nan(f64);
const tiny = std.math.floatTrueMin(f64);

/// Where the 32 bits, the exact integers and binary64 itself begin and end.
pub const edges = [_]f64{
    0,                     -0.0,                   nan,                    inf,                    -inf,
    tiny,                  -tiny,                  std.math.floatMin(f64), std.math.floatMax(f64), -std.math.floatMax(f64),
    1,                     -1,                     0.5,                    -0.5,                   3,
    -3,                    1e-300,                 1.5,                    1103515245,             12345,
    2147483646,            2147483647,             -2147483647,            2147483648,             -2147483648,
    -2147483649,           4294967295,             4294967296,             -4294967295,            -4294967296,
    4294967297,            9007199254740991,       9007199254740992,       -9007199254740991,      -9007199254740992,
    9223372036854775808.0, -9223372036854775808.0, 1.8446744073709552e19,  1e300,                  -1e300,
};
const masks = [_]?i32{ null, 0, 1, 255, 0x7fffffff, -1, -2147483648, 0x55555555, 0x40000001, -256, -1431655766 };

/// ECMA-262 `ToInt32`, from the bits of the number.
fn toInt32(n: f64) i32 {
    const bits: u64 = @bitCast(n);
    const exponent = @as(i32, @intCast(bits >> 52 & 0x7ff)) - 1075;
    // Infinity and NaN have the exponent 972.
    if (exponent >= 32 or exponent <= -53) return 0;
    const digits = bits & (1 << 52) - 1 | 1 << 52;
    const size: u32 = @truncate(if (exponent >= 0) digits << @intCast(exponent) else digits >> @intCast(-exponent));
    return @bitCast(if (bits >> 63 == 1) 0 -% size else size);
}

/// One round as the language has it: an operation, and a rounding, at a time.
fn step(round: planning.Round, x: f64, i: f64) f64 {
    var next = switch (round.update) {
        .add_index => x + i,
        .multiply => x * round.operand,
        .method => @as(f64, @floatFromInt(toInt32(x) *% toInt32(round.operand))),
    };
    if (round.addend) |addend| next += addend;
    if (round.mask) |mask| next = @floatFromInt(toInt32(next) & mask);
    return next;
}

fn isSame(a: f64, b: f64) bool {
    return std.math.isNan(a) and std.math.isNan(b) or @as(u64, @bitCast(a)) == @as(u64, @bitCast(b));
}

fn expectRounds(code: ?contract.CodeMemory, round: planning.Round, from: f64, index: u32, trips: u32) !void {
    const plan = planning.of(round) orelse return;
    if (!plan.admits(from)) return;
    var x = from;
    for (0..trips) |n| x = step(round, x, @floatFromInt(index + n));
    const got = evaluate.run(code, &plan, from, index, trips);
    if (isSame(x, got)) return;
    std.debug.print("{any} from {d} at {d}, {d} rounds: expected {d}, got {d}\n", .{ round, from, index, trips, x, got });
    return error.TestExpectedEqual;
}

fn expectEverywhere(code: ?contract.CodeMemory) !void {
    var ran: std.EnumSet(contract.Op) = .empty;
    for ([_]planning.Update{ .add_index, .multiply, .method }) |update| for (edges) |operand| {
        if (update == .add_index and operand != 0) continue;
        for ([_]?f64{ null, 0, -0.0, 7, -7, 0.1, 12345, 2147483647, 4294967296, 9007199254740991, -9007199254740991, nan, inf }) |addend| for (masks) |mask| {
            const round: planning.Round = .{ .update = update, .operand = operand, .addend = addend, .mask = mask };
            if (planning.of(round)) |plan| ran.insert(plan.op);
            for (edges) |x| for ([_]u32{ 0, 4294967290 }) |index| for ([_]u32{ 1, 2, 5 }) |trips| {
                try expectRounds(code, round, x, index, trips);
            };
        };
    };
    try testing.expectEqual(ran.count(), std.enums.values(contract.Op).len);
}

test "a kernel gives the numbers of the language at every edge" {
    try expectEverywhere(null);
}

test "a kernel gives the numbers of the language for random loops" {
    var prng = std.Random.DefaultPrng.init(0x37_6);
    const random = prng.random();
    for (0..20_000) |_| {
        const round: planning.Round = .{
            .update = random.enumValue(planning.Update),
            .operand = number(random),
            .addend = if (random.boolean()) number(random) else null,
            .mask = if (random.boolean()) random.int(i32) else null,
        };
        try expectRounds(null, round, number(random), random.uintLessThan(u32, 1 << 31), random.intRangeAtMost(u32, 1, 40));
    }
}

/// Of every size, most often an integer.
fn number(random: std.Random) f64 {
    return switch (random.uintLessThan(u8, 8)) {
        0 => edges[random.uintLessThan(usize, edges.len)],
        1 => @bitCast(random.int(u64)),
        2 => random.float(f64) * 100 - 50,
        3, 4 => @floatFromInt(random.int(i32)),
        5 => @floatFromInt(random.int(i54)),
        else => @floatFromInt(random.int(i16)),
    };
}

test "a loop has a plan only when 32 bits give the same" {
    const Op = contract.Op;
    for ([_]struct { planning.Round, ?Op }{
        .{ .{ .update = .add_index }, .sum_index_f64 },
        .{ .{ .update = .add_index, .addend = 0.5 }, .sum_index_add_f64 },
        .{ .{ .update = .add_index, .mask = 255 }, .masked_sum_i32 },
        .{ .{ .update = .add_index, .addend = 0.5, .mask = 255 }, null },
        .{ .{ .update = .multiply, .operand = nan }, .mul_f64 },
        .{ .{ .update = .multiply, .operand = 0.1, .addend = 0.2 }, .mul_add_f64 },
        .{ .{ .update = .multiply, .operand = 3, .addend = 7, .mask = 255 }, .masked_affine_i32 },
        .{ .{ .update = .multiply, .operand = 0.5, .mask = 255 }, null },
        .{ .{ .update = .multiply, .operand = inf, .mask = 0 }, null },
        // 2^31 * 2^22 is exact with a sum behind it, 2^31 * 2^22 - 1 the last that is.
        .{ .{ .update = .multiply, .operand = 4194303, .mask = -1 }, .masked_affine_i32 },
        .{ .{ .update = .multiply, .operand = 4194304, .mask = -1 }, null },
        .{ .{ .update = .multiply, .operand = -4194303, .addend = 2147483647, .mask = -1 }, .masked_affine_i32 },
        .{ .{ .update = .multiply, .operand = -4194303, .addend = 2147483648, .mask = -1 }, null },
        // The product of the language rounds, that of `imul` never does.
        .{ .{ .update = .multiply, .operand = 1103515245, .addend = 12345, .mask = 0x7fffffff }, null },
        .{ .{ .update = .method, .operand = 1103515245, .addend = 12345, .mask = 0x7fffffff }, .masked_affine_i32 },
        .{ .{ .update = .method, .operand = 3 }, .imul_affine_i32 },
        .{ .{ .update = .method, .operand = nan, .addend = -0.0 }, .imul_affine_i32 },
        .{ .{ .update = .method, .operand = 3, .addend = 0.5 }, null },
        .{ .{ .update = .method, .operand = 3, .addend = 9007199254740991, .mask = 1 }, null },
        .{ .{ .update = .method, .operand = 3, .addend = nan, .mask = 1 }, null },
    }) |case| {
        const round, const op = case;
        errdefer std.debug.print("{any}\n", .{round});
        const plan = planning.of(round);
        try testing.expectEqual(op, if (plan) |p| p.op else null);
        if (plan) |p| try testing.expectEqual(round.update == .method, p.needs_imul);
    }
    const plan = planning.of(.{ .update = .multiply, .operand = 3, .mask = 255 }).?;
    for ([_]f64{ 0, -0.0, 255, -255 }) |x| try testing.expect(plan.admits(x));
    for ([_]f64{ 256, 0.5, nan, inf, -inf, tiny }) |x| try testing.expect(!plan.admits(x));
}

test "a segment ends where the loop, the budget or the side arm does" {
    // Against going through the loop one round at a time.
    for ([_]f64{ 0, 1, 5, 4294967290 }) |i| for ([_]f64{ -1, 0, 0.5, 1, 4.5, 5, 6, 12, 12.25, 4294967290, 4294967291.5, 4294967295, 4294967296, 4294967300, inf, nan }) |end| {
        for ([_]?f64{ null, i, i + 1, i + 4, i + 40 }) |side| for ([_]usize{ 0, 1, 6, 7, 8, 13, 14, 49, 1 << 40 }) |left| {
            errdefer std.debug.print("from {d} to {d}, side arm {any}, {d} parts\n", .{ i, end, side, left });
            var at = i;
            var parts = left;
            const exit: contract.Exit = while (true) {
                if (at >= 4294967296 and at < end) break .refused;
                if (!(at < end)) break .bound;
                if (at - i == contract.max_trips) break .limit;
                if (at == side) break .side_arm;
                if (parts < 7) break .fuel;
                parts -= 7;
                at += 1;
            };
            const got = planning.segment(i, end, side, left, 7);
            try testing.expectEqual(at - i, @as(f64, @floatFromInt(got.trips)));
            try testing.expectEqual(left - parts, contract.debit(got.trips, 7));
            // Several reasons can hold at the same time.
            if (exit == .refused or exit == .limit) try testing.expectEqual(exit, got.exit);
            if (exit == .bound) try testing.expect(got.exit == .bound);
            if (exit == .side_arm) try testing.expect(got.exit == .side_arm);
            if (exit == .fuel) try testing.expect(got.exit == .fuel);
        };
    };
    for ([_]f64{ -0.0, -1, 0.5, 4294967296, inf, -inf, nan }) |i| {
        try testing.expectEqual(contract.Segment{ .trips = 0, .exit = .refused }, planning.segment(i, 1e300, null, 1 << 40, 7));
    }
}

test "a kernel changes nothing but the accumulator and the counter" {
    for (std.enums.values(contract.Op)) |op| {
        const before: KernelState = .{ .value = 3, .factor = 5, .addend = 7, .index = 4294967295, .trips = 3, .word = 9, .multiplier = 11, .increment = 13, .mask = 0xffff };
        var state = before;
        kernel.of(op)(&state);
        try testing.expectEqual(2, state.index);
        var expected = before;
        expected.index = state.index;
        expected.value = state.value;
        expected.word = state.word;
        try testing.expectEqual(expected, state);
        // Nothing to do is nothing done.
        state = before;
        state.trips = 0;
        kernel.of(op)(&state);
        state.trips = before.trips;
        try testing.expectEqual(before, state);
    }
}

/// An embedder with kernels of its own for some operations.
const Provider = struct {
    asked: usize = 0,
    ran: std.EnumSet(contract.Op) = .empty,

    threadlocal var calls: usize = 0;

    fn memory(self: *Provider) contract.CodeMemory {
        return .{ .ctx = self, .leaf = leafOf };
    }

    fn leafOf(ctx: *anyopaque, op: contract.Op) ?contract.Leaf {
        const self: *Provider = @ptrCast(@alignCast(ctx));
        self.asked += 1;
        if (op != .masked_affine_i32) return null;
        self.ran.insert(op);
        return maskedAffine;
    }

    fn maskedAffine(state: *KernelState) callconv(.c) void {
        calls += 1;
        for (0..state.trips) |_| state.word = (state.word *% state.multiplier +% state.increment) & state.mask;
        state.index +%= state.trips;
    }
};

test "kernels of an embedder run instead, and the compiled ones where it has none" {
    var provider: Provider = .{};
    Provider.calls = 0;
    try expectEverywhere(provider.memory());
    try testing.expect(Provider.calls > 0 and provider.asked > Provider.calls);

    const sources = [_][]const u8{
        "(function(){let x=1;for(let i=0;i<9000;i++){x=(Math.imul(x,1103515245)+12345)&2147483647;if(i%1000===0)x+=1;}return x;})()",
        "(function(){let x=1;for(let i=0;i<9000;i++)x+=i;return x;})()",
    };
    for (sources, [_]bool{ true, false }) |source, is_native| {
        var plain = try Vm.init(testing.allocator, .{ .heap = .{ .stress = false } });
        defer plain.deinit();
        var native = try Vm.init(testing.allocator, .{ .heap = .{ .stress = false }, .code_memory = provider.memory() });
        defer native.deinit();
        Provider.calls = 0;
        provider.asked = 0;
        try testing.expectEqual((try plain.eval(source)).number, (try native.eval(source)).number);
        try testing.expectEqual(plain.instruction_count, native.instruction_count);
        try testing.expectEqual(plain.parts_debt, native.parts_debt);
        try testing.expect(provider.asked > 0);
        try testing.expectEqual(is_native, Provider.calls > 0);
    }
}
