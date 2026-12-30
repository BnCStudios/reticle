//! The four ways to run a loop, side by side: the general interpreter, `vm/fast.zig` one instruction at a
//! time, the register loops of `vm/hot_blocks.zig` and the numeric kernels of `jit/`. Whatever the budget,
//! they give the same value or error, and stop at the same instruction with the same variables.

const std = @import("std");
const bytecode = @import("../bytecode.zig");
const calls = @import("../vm/calls.zig");
const evaluate = @import("../jit/evaluate.zig");
const meter = @import("../vm/budget.zig");
const script_calls = @import("../vm/script_calls.zig");
const support = @import("support.zig");
const vm_mod = @import("../vm.zig");

const gpa = testing.allocator;
const testing = std.testing;
const Value = vm_mod.Value;
const Vm = vm_mod.Vm;
const parts_per_instruction = meter.parts_per_instruction;

pub const Mode = enum {
    generic,
    scalar,
    registers,
    segments,

    pub fn select(mode: Mode) void {
        meter.Testing.generic = mode == .generic;
        meter.Testing.scalar = mode == .scalar;
        meter.Testing.price = if (mode == .generic) plainPrice else null;
        evaluate.Testing.off = mode != .segments;
        tail = 0;
    }
};

/// Instructions of a pair or triple, whose first one is paid for, that are still to come.
threadlocal var tail: usize = 0;

/// What an instruction costs in `vm/fast.zig`, or null when the general interpreter would run it there
/// too. The comparison with it covers what is charged as well, so this is a second statement of that.
fn plainPrice(vm: *const Vm, op: bytecode.OpCode) ?usize {
    if (tail > 0) {
        tail -= 1;
        return 1;
    }
    const left = vm.limits.max_instructions * parts_per_instruction - vm.instruction_count * parts_per_instruction - vm.parts_debt;
    const cost = op.metadata().cost;
    if (left < cost) return null;
    const stack = vm.stack.items;
    switch (op) {
        .get_local, .local_const, .local_local, .push_const, .init_local, .store_local, .inc_local, .get_var, .method_named, .add, .mul, .div, .mod, .neg, .strict_eq, .const_add, .const_mul, .const_mod, .const_strict_eq, .const_lt, .lt, .jump_if_false, .jump => {},
        // Those of numbers too large for 64 bits take the long way, first the constant and then the operator.
        .const_bit_and => if (!isShort(stack[stack.len - 1])) return null,
        .bit_and => if (!isShort(stack[stack.len - 1]) or !isShort(stack[stack.len - 2])) return null,
        .call_method => {
            if (left <= meter.quick_call_cost) return null;
            // The general way charges for the call itself while it runs.
            const extra = meter.native_call_cost * parts_per_instruction / meter.elements_per_instruction - meter.quick_call_cost - 1;
            const total = vm.instruction_count * parts_per_instruction + vm.parts_debt - extra;
            const own = @constCast(vm);
            own.instruction_count = total / parts_per_instruction;
            own.parts_debt = total % parts_per_instruction;
            return 0;
        },
        else => return null,
    }
    tail = cost - 1;
    return 1;
}

fn isShort(val: Value) bool {
    return @abs(val.number) < 9007199254740992;
}

const max_slots = 4;

pub const Outcome = struct {
    failure: ?vm_mod.Error = null,
    number: ?u64 = null,
    thrown: ?u64 = null,
    instructions: usize = 0,
    debt: usize = 0,
    /// Where an error left the outermost function, and what was on its part of the stack.
    ip: ?usize = null,
    height: usize = 0,
    slots: [max_slots]u64 = @splat(0),
};

threadlocal var left_at: Outcome = .{};
/// What the last call gave.
threadlocal var result: Value = .undefined;

fn noteError(vm: *const Vm, call: *const script_calls.Call) void {
    const stack = vm.stack.items[call.frame.base..];
    left_at.ip = call.ip;
    left_at.height = stack.len;
    for (stack[0..@min(stack.len, max_slots)], left_at.slots[0..@min(stack.len, max_slots)]) |val, *slot| slot.* = bitsOf(val);
}

fn bitsOf(val: Value) u64 {
    return switch (val) {
        // One NaN is as good as another.
        .number => |n| if (std.math.isNan(n)) 1 else @bitCast(n),
        .bool_val => |b| 2 + @as(u64, @intFromBool(b)),
        .undefined => 4,
        else => 5 + @as(u64, @backingInt(std.meta.activeTag(val))),
    };
}

/// Call `f` with `args` and `fuel` parts of an instruction.
pub fn outcome(vm: *Vm, mode: Mode, f: Value, args: []const Value, fuel: usize) !Outcome {
    mode.select();
    defer Mode.segments.select();
    script_calls.Testing.failed = noteError;
    defer script_calls.Testing.failed = null;
    // Some are used up before, so that `plainPrice` can give them back.
    vm.limits.max_instructions = 8 + (fuel + parts_per_instruction - 1) / parts_per_instruction;
    const used = vm.limits.max_instructions * parts_per_instruction - fuel;
    vm.instruction_count = used / parts_per_instruction;
    vm.parts_debt = used % parts_per_instruction;
    vm.thrown = null;
    left_at = .{};
    const height = vm.stack.items.len;
    // Here collections are possible. The caller has put `f` on the stack.
    if (vm.callVisible(f, .undefined, args)) |val| {
        left_at.number = bitsOf(val);
        result = val;
    } else |err| {
        left_at.failure = err;
        if (vm.thrown) |val| left_at.thrown = bitsOf(val);
    }
    left_at.instructions = vm.instruction_count;
    left_at.debt = vm.parts_debt;
    try testing.expectEqual(height, vm.stack.items.len);
    try testing.expect(vm.frames == null and vm.call_depth == 0);
    return left_at;
}

/// Run `f` in every mode with `fuel`. Whether that was enough.
fn compare(vm: *Vm, f: Value, args: []const Value, fuel: usize) !bool {
    const expected = try outcome(vm, .generic, f, args, fuel);
    for ([_]Mode{ .scalar, .registers, .segments }) |mode| {
        const got = try outcome(vm, mode, f, args, fuel);
        testing.expectEqualDeep(expected, got) catch |err| {
            std.debug.print("{t} with {d} parts, from {any}\n", .{ mode, fuel, args });
            return err;
        };
    }
    return expected.failure == null or expected.failure.? != error.InstructionLimitExceeded;
}

fn compile(vm: *Vm, source: []const u8) !Value {
    vm.limits.max_instructions = 1 << 40;
    vm.thrown = null;
    const f = try vm.eval(source);
    // Loops are hot from the ninth round on, and names are known where they were found.
    try vm.push(f);
    _ = vm.callValue(f, .undefined, &.{.{ .number = 1 }}) catch |err| try testing.expectEqual(error.JsException, err);
    return f;
}

fn compareAtEveryCutoff(vm: *Vm, source: []const u8, xs: []const f64) !void {
    errdefer std.debug.print("in {s}\n", .{source});
    const f = try compile(vm, source);
    try testing.expect(vm.chunks.items[f.function.chunk_index].blocks != null);
    for (xs) |x| {
        for (0..4000) |fuel| {
            if (try compare(vm, f, &.{.{ .number = x }}, fuel)) break;
        } else return error.TestUnexpectedResult;
    }
}

test "all ways to run a loop agree at every part of the budget" {
    var vm = try Vm.init(gpa, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    evaluate.Testing.segments = 0;
    const nan = std.math.nan(f64);
    const inf = std.math.inf(f64);
    for ([_][]const u8{
        // One for each kernel, and each with a side arm.
        "(function(x){for(let i=0;i<21;i++){x+=i;}return x;})",
        "(function(x){for(let i=0;i<21;i++){x=x+i+0.5;}return x;})",
        "(function(x){for(let i=0;i<21;i++){x=(x+i+9)&1023;}return x;})",
        "(function(x){for(let i=0;i<21;i++){x=x*3;}return x;})",
        "(function(x){for(let i=0;i<21;i++){x=x*0.3+0.7;}return x;})",
        "(function(x){for(let i=0;i<21;i++){x=(x*3+7)&255;}return x;})",
        "(function(x){for(let i=0;i<21;i++){x=Math.imul(x,1103515245);}return x;})",
        "(function(x){for(let i=0;i<21;i++){x=Math.imul(x,1103515245)+4294967296;}return x;})",
        "(function(x){for(let i=0;i<21;i++){x=(Math.imul(x,1103515245)+12345)&2147483647;}return x;})",
        "(function(x){for(let i=0;i<21;i++){x+=i;if(i%7===3)x+=5;}throw x;})",
        "(function(x){for(let i=0;i<21;i++){x=(x*3+7)&255;if(i%6===0)x+=0.5;}return x;})",
        "(function(x){for(let i=0;i<21;i++){x=(Math.imul(x,17)+3)&255;if(i%9===8)x+=1;}throw x;})",
        // The side arm at every round, and at none.
        "(function(x){for(let i=0;i<14;i++){x=x*3;if(i%1===0)x+=1;}return x;})",
        "(function(x){for(let i=0;i<14;i++){x=x*3;if(i%5===5)x+=1;}return x;})",
    }) |source| try compareAtEveryCutoff(&vm, source, &.{ 1, nan });
    // One from the edges for each place where a kernel could differ.
    for ([_]struct { []const u8, []const f64 }{
        .{ "(function(x){for(let i=0;i<12;i++){x=(x*4194303+7)&4294967295;}return x;})", &.{ -2147483648, 2147483648, 0.5, -0.0 } },
        .{ "(function(x){for(let i=0;i<12;i++){x=(x*1103515245+12345)&2147483647;}return x;})", &.{ 2147483647, inf } },
        .{ "(function(x){for(let i=0;i<12;i++){x=x*0;}return x;})", &.{ -1, 0, -0.0, inf } },
        .{ "(function(x){for(let i=0;i<12;i++){x=(x+i)&4294967295;}return x;})", &.{ 2147483647, -2147483648, 9007199254740991, 1e300 } },
        .{ "(function(x){for(let i=0;i<12;i++){x=(Math.imul(x,1e400)+9007199254740991)&1;}return x;})", &.{ 3, nan } },
        .{ "(function(x){for(let i=0;i<12;i++){x=Math.imul(x,4294967295)+0;}return x;})", &.{ -0.0, 4294967297, 9223372036854775808 } },
        .{ "(function(x){for(let i=-0;i<12;i++){x+=i;}return 1/x;})", &.{ -0.0, 0 } },
        .{ "(function(x){for(let i=-0;i<1;i++){x+=i;}return 1/x;})", &.{ -0.0, 0 } },
        .{ "(function(x){for(let i=-3;i<12;i++){x+=i;}return x;})", &.{ 9007199254740990, 0.1 } },
        .{ "(function(x){for(let i=0.5;i<12;i++){x+=i;}return x;})", &.{1} },
        .{ "(function(x){for(let i=0;i<11.5;i++){x=x*3;}return x;})", &.{ 5e-324, 1e300 } },
        .{ "(function(x){for(let i=4294967285;i<4294967300;i++){x=x+i+1;}return x;})", &.{ 9007199254740991, 0 } },
    }) |case| try compareAtEveryCutoff(&vm, case[0], case[1]);
    try testing.expect(evaluate.Testing.segments > 10_000);
}

test "all ways to run a loop agree for random loops" {
    const constants = [_][]const u8{
        "0",          "1",          "3",          "17",         "255",               "0.5",              "0.1",              "12345",
        "65535",      "1103515245", "2147483646", "2147483647", "2147483648",        "4294967295",       "4294967296",       "4294967297",
        "1431655765", "2863311530", "2147483649", "5e-324",     "2.2250738585e-308", "9007199254740991", "9007199254740992", "9223372036854775808",
        "1e300",      "1e400",
    };
    // The last ones take the long way as a mask, and `plainPrice` cannot see them.
    const long = 4;
    const edges = @import("jit_contract.zig").edges;
    var prng = std.Random.DefaultPrng.init(0x37_6_1);
    const random = prng.random();
    var vm = try Vm.init(gpa, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    var ran: usize = 0;
    var text: [256]u8 = undefined;
    for (0..160) |_| {
        var out: std.Io.Writer = .fixed(&text);
        const first = random.uintLessThan(usize, 5);
        try out.print("(function(x){{for(let i={d};i<{d};i++){{x=(", .{ first, first + random.intRangeAtMost(usize, 1, 60) });
        const constant = struct {
            fn pick(r: std.Random) []const u8 {
                return constants[r.uintLessThan(usize, constants.len)];
            }
        }.pick;
        switch (random.uintLessThan(u8, 3)) {
            0 => try out.writeAll("x+i"),
            1 => try out.print("x*{s}", .{constant(random)}),
            else => try out.print("Math.imul(x,{s})", .{constant(random)}),
        }
        if (random.boolean()) try out.print("+{s}", .{constant(random)});
        try out.writeAll(")");
        if (random.uintLessThan(u8, 3) > 0) try out.print("&{s}", .{constants[random.uintLessThan(usize, constants.len - long)]});
        try out.writeAll(";");
        if (random.boolean()) try out.print("if(i%{d}==={d})x+=0.5;", .{ random.intRangeAtMost(u8, 1, 30), random.uintLessThan(u8, 12) });
        try out.writeAll("}return x;})");
        const source = out.buffered();
        errdefer std.debug.print("in {s}\n", .{source});
        const f = try compile(&vm, source);
        for (0..3) |_| {
            const args = [_]Value{.{ .number = if (random.boolean()) edges[random.uintLessThan(usize, edges.len)] else @floatFromInt(random.int(i32)) }};
            evaluate.Testing.segments = 0;
            try testing.expect(try compare(&vm, f, &args, 1 << 20));
            ran += @intFromBool(evaluate.Testing.segments > 0);
            for (0..12) |_| _ = try compare(&vm, f, &args, random.uintLessThan(usize, 2400));
        }
    }
    // Most of them do have kernels.
    try testing.expect(ran > 240);
}

test "segments follow one another in a long loop" {
    var vm = try Vm.init(gpa, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    const f = try compile(&vm, "(function(x){for(let i=0;i<10000;i++){x=(Math.imul(x,1103515245)+12345)&2147483647;}return x;})");
    const args = [_]Value{.{ .number = 1 }};
    evaluate.Testing.segments = 0;
    try testing.expect(try compare(&vm, f, &args, 1 << 24));
    try testing.expectEqual(3, evaluate.Testing.segments);
    // Around the ends of the segments, whose rounds cost 23 parts.
    for ([_]usize{ 0, 4096, 8192, 10000 }) |round| for (0..60) |more| {
        _ = try compare(&vm, f, &args, round * 23 + more * 5);
    };
}

/// An embedder that ends the task at the question number `last`.
const Stopping = struct {
    questions: usize = 0,
    last: usize,

    fn isDue(ctx: *anyopaque) bool {
        const self: *Stopping = @ptrCast(@alignCast(ctx));
        self.questions += 1;
        return self.questions >= self.last;
    }
};

test "a long loop asks as often whether to stop, and stops at the same place" {
    var stopping: Stopping = .{ .last = undefined };
    var vm = try Vm.init(gpa, .{ .stop = .{ .ctx = &stopping, .is_due = Stopping.isDue }, .heap = .{ .stress = false } });
    defer vm.deinit();
    stopping.last = 1000;
    // About eight times as many instructions as there are between two questions.
    const f = try compile(&vm, "(function(x){for(let i=0;i<300000;i++){x=(Math.imul(x,1103515245)+12345)&2147483647;if(i%70001===7)x+=1;}return x;})");
    for ([_]usize{ 1, 2, 5, 1000 }) |last| {
        var expected: ?Outcome = null;
        var questions: usize = undefined;
        for ([_]Mode{ .scalar, .registers, .segments }) |mode| {
            errdefer std.debug.print("{t}, ends at question {d}\n", .{ mode, last });
            stopping = .{ .last = last };
            vm.next_look = 0;
            const got = try outcome(&vm, mode, f, &.{.{ .number = 1 }}, 1 << 26);
            if (expected) |known| {
                try testing.expectEqualDeep(known, got);
                try testing.expectEqual(questions, stopping.questions);
            } else {
                expected = got;
                questions = stopping.questions;
                try testing.expectEqual(last < 1000, got.failure != null);
                try testing.expect(questions >= @min(last, 9));
            }
        }
    }
}

/// How many segments run in `source`, which gives the same without them.
fn segmentsIn(vm: *Vm, source: []const u8) !usize {
    errdefer std.debug.print("in {s}\n", .{source});
    Mode.registers.select();
    vm.resetInstructionCount();
    const expected = try gpa.dupe(u8, try support.scriptText(vm, source));
    defer gpa.free(expected);
    try vm.drainMicrotasks();
    Mode.segments.select();
    vm.resetInstructionCount();
    evaluate.Testing.segments = 0;
    try testing.expectEqualStrings(expected, try support.scriptText(vm, source));
    try vm.drainMicrotasks();
    return evaluate.Testing.segments;
}

test "only the function Math.imul itself is taken for it" {
    const loop = "for(let i=0;i<40;i++){x=(ops.step(x,3)+1)&255;}return x;})()";
    for ([_]struct { []const u8, bool }{
        // By any name.
        .{ "(function(){const ops={};let x=1;" ++ loop, false },
        .{ "var ops={step:Math.imul};(function(){let x=1;" ++ loop, true },
        .{ "var ops={step:Math.max};(function(){let x=1;" ++ loop, false },
        .{ "var ops={step:Math.min};(function(){let x=1;" ++ loop, false },
        .{ "var ops={step:Math.imul.bind(null)};(function(){let x=1;" ++ loop, false },
        .{ "var ops={step:(a,b)=>Math.imul(a,b)};(function(){let x=1;" ++ loop, false },
        .{ "var ops={step:Math.max};Object.defineProperty(ops.step,'name',{value:'imul'});(function(){let x=1;" ++ loop, false },
        // It is looked up again after each round that leaves the loop.
        .{ "(function(){let x=1;for(let i=0;i<40;i++){x=(Math.imul(x,3)+1)&255;}return x;})()", true },
    }) |case| {
        var vm = try Vm.init(gpa, .{ .heap = .{ .stress = false } });
        defer vm.deinit();
        try testing.expectEqual(case[1], try segmentsIn(&vm, case[0]) > 0);
    }
    var vm = try Vm.init(gpa, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    // Replaced in the loop, after 10 rounds of which 8 are cold, then put back.
    const swapped = "(function(){const own=Math.imul;let x=1;for(let i=0;i<60;i++){x=(Math.imul(x,3)+1)&255;if(i%20===10)Math.imul=Math.imul===own?Math.max:own;}Math.imul=own;return x;})()";
    try testing.expectEqual(2, try segmentsIn(&vm, swapped));
    const thrown = "(function(){const own=Math.imul;let x=1;try{for(let i=0;i<60;i++){x=(Math.imul(x,3)+1)&255;if(i%50===20)Math.imul=()=>{throw 7};}}catch(e){Math.imul=own;return e+x;}})()";
    try testing.expectEqual(1, try segmentsIn(&vm, thrown));
}

test "loops that can be suspended, and those while everything is collected, have no segments" {
    const loop = "let x=1;for(let i=0;i<40;i++){x=(x*3+1)&255;}";
    const cases = [_]struct { []const u8, bool }{
        .{ "(function(){" ++ loop ++ "return x;})()", true },
        .{ "(()=>{" ++ loop ++ "return x;})()", true },
        .{ "new (class{constructor(){" ++ loop ++ "this.x=x;}})().x", true },
        .{ "[...(function*(){" ++ loop ++ "yield x;})()].join()", false },
        .{ "var seen=0;(async function(){" ++ loop ++ "seen=await x;})();0", false },
        .{ "var seen=0;(async()=>{await 1;" ++ loop ++ "seen=x;})();0", false },
        .{ "var seen=0;(async function*(){" ++ loop ++ "yield x;})().next().then(r=>{seen=r.value;});0", false },
        // A plain function that one of them calls is plain, also while its parameters are set up.
        .{ "[...(function*(a=(()=>{" ++ loop ++ "return x;})()){yield a;})()].join()", true },
    };
    for ([_]bool{ false, true }) |stress| for (cases) |case| {
        var vm = try Vm.init(gpa, .{ .heap = .{ .stress = stress } });
        defer vm.deinit();
        try testing.expectEqual(case[1] and !stress, try segmentsIn(&vm, case[0]) > 0);
        if (try vm.getGlobal("seen")) |seen| try testing.expectEqual(49, seen.number);
    };
}

test "a collection that is due comes first" {
    var vm = try Vm.init(gpa, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    const f = try compile(&vm, "(function(x){for(let i=0;i<40;i++){x=x*3+1;if(i%10===5)({x});}return x;})");
    // Finding out what is alive uses up nearly all of it.
    var needed: usize = 1 << 40;
    for (0..1200) |less| {
        const fuel = needed - less;
        var expected: ?Outcome = null;
        for ([_]Mode{ .scalar, .registers, .segments }) |mode| {
            errdefer std.debug.print("{t} with {d} parts\n", .{ mode, fuel });
            vm.heap.collections = 1;
            vm.blind = 0;
            vm.collect();
            vm.heap.hurry();
            const got = try outcome(&vm, mode, f, &.{.{ .number = 1 }}, fuel);
            try testing.expect(vm.heap.collections > 2);
            if (expected) |known| try testing.expectEqualDeep(known, got) else expected = got;
        }
        if (less == 0) try testing.expectEqual(null, expected.?.failure);
        if (less == 0) needed -= vm.limits.max_instructions * parts_per_instruction - vm.instruction_count * parts_per_instruction - vm.parts_debt - 1;
    }
}

// ---- Sorting ----

fn isDifference(vm: *Vm, source: []const u8) !?bool {
    vm.limits.max_instructions = 1 << 40;
    return if (calls.Difference.of(vm, try vm.eval(source))) |found| found.is_reversed else null;
}

test "only a function that returns the difference of its arguments is taken for one" {
    var vm = try Vm.init(gpa, .{});
    defer vm.deinit();
    for ([_]struct { []const u8, ?bool }{
        .{ "((a, b) => a - b)", false },
        .{ "((a, b) => b - a)", true },
        .{ "(function (a, b) { return a - b; })", false },
        .{ "(function (a, b) { const d = b - a; return d; })", true },
        .{ "((a, b, c) => a - b)", null },
        .{ "((a, b) => a - a)", null },
        .{ "((a, b) => a - b - a)", null },
        .{ "((a, b) => -(a - b))", null },
        .{ "((a, b) => a + b)", null },
        .{ "((a, b) => a)", null },
        .{ "((a) => a - 1)", null },
        .{ "((a, b) => a.x - b.x)", null },
        .{ "((a, b) => { a = b; return a - b; })", null },
        .{ "((a, b = 1) => a - b)", null },
        .{ "((a, ...b) => a - b)", null },
        .{ "(function (a, b) { arguments[0]; return a - b; })", null },
        .{ "(async (a, b) => a - b)", null },
        .{ "(function* (a, b) { return a - b; })", null },
        .{ "(class { constructor(a, b) { return a - b; } })", null },
        .{ "Math.max", null },
        .{ "((a, b) => a - b).bind(null)", null },
        .{ "new Proxy((a, b) => a - b, {})", null },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectEqual(case[1], try isDifference(&vm, case[0]));
    }
}

test "sorting by a difference costs and gives the same as calling the function" {
    const sources = [_][]const u8{
        "(function(){return [5,3,9,1,7,2,8].sort((a,b)=>a-b).join();})",
        "(function(){return [5,3,9,1,7,2,8].sort((a,b)=>b-a).join();})",
        "(function(){return [3,-0,NaN,0,1/0,-1/0,5e-324,-5e-324,NaN,2].sort((a,b)=>a-b).map(x=>Object.is(x,-0)?'-0':x).join();})",
        "(function(){return [3,,undefined,1,,2].sort((a,b)=>{const d=a-b;return d;}).join();})",
        "(function(){return [3,'2',null,true,{valueOf(){return 2.5;}},1].toSorted((a,b)=>a-b).join();})",
        "(function(){try{[3,2,{valueOf(){throw 9;}},1,5].sort((a,b)=>a-b);}catch(e){return e;}})",
        "(function(){try{[3,2,1n,1,5].sort((a,b)=>a-b);}catch(e){return e.name;}})",
        "(function(){const a=[4,3,{valueOf(){a.length=0;a.push(7);return 3.5;}},1,2];a.sort((a,b)=>b-a);return a.join();})",
    };
    var vm = try Vm.init(gpa, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    for (sources) |source| {
        errdefer std.debug.print("in {s}\n", .{source});
        vm.limits.max_instructions = 1 << 40;
        const f = try vm.eval(source);
        try vm.push(f);
        _ = try vm.callValue(f, .undefined, &.{});
        for (0..200_000) |half| {
            const fuel = half * 3;
            const expected = try sorted(&vm, .registers, f, fuel);
            const got = try sorted(&vm, .segments, f, fuel);
            try testing.expectEqualDeep(expected.outcome, got.outcome);
            try testing.expectEqualStrings(expected.text[0..expected.len], got.text[0..got.len]);
            if (expected.outcome.failure == null) break;
        } else return error.TestUnexpectedResult;
    }
}

const Sorted = struct { outcome: Outcome, text: [128]u8 = undefined, len: usize = 0 };

fn sorted(vm: *Vm, mode: Mode, f: Value, fuel: usize) !Sorted {
    // Neither the memory that others left nor what they found decides when to collect.
    vm.heap.due_at = .{ .memory = 1 << 60, .objects = 1 << 60, .text = 1 << 60, .buffers = 1 << 60 };
    var res: Sorted = .{ .outcome = try outcome(vm, mode, f, &.{}, fuel) };
    if (res.outcome.failure == null) {
        vm.limits.max_instructions = 1 << 40;
        const text = (try vm.valueToString(result)).bytes;
        res.len = @min(text.len, res.text.len);
        @memcpy(res.text[0..res.len], text[0..res.len]);
    }
    return res;
}

test "a long sort asks as often whether to stop, and stops at the same place" {
    var stopping: Stopping = .{ .last = 1000 };
    var vm = try Vm.init(gpa, .{ .stop = .{ .ctx = &stopping, .is_due = Stopping.isDue }, .heap = .{ .stress = false } });
    defer vm.deinit();
    vm.limits.max_instructions = 1 << 40;
    const f = try vm.eval("var a=[];for(let i=0,x=1;i<3000;i++){x=Math.imul(x,48271)&0x7fffffff;a.push(x);}(function(){return a.toSorted((a,b)=>a-b)[7];})");
    try vm.push(f);
    _ = try vm.callValue(f, .undefined, &.{});
    for ([_]usize{ 1, 2, 4, 1000 }) |last| {
        var outcomes: [2]Outcome = undefined;
        var questions: [2]usize = undefined;
        for ([_]Mode{ .registers, .segments }, &outcomes, &questions) |mode, *got, *asked| {
            stopping = .{ .last = last };
            vm.next_look = 0;
            vm.heap.due_at = .{ .memory = 1 << 60, .objects = 1 << 60, .text = 1 << 60, .buffers = 1 << 60 };
            got.* = try outcome(&vm, mode, f, &.{}, 1 << 26);
            asked.* = stopping.questions;
        }
        try testing.expectEqualDeep(outcomes[0], outcomes[1]);
        try testing.expectEqual(questions[0], questions[1]);
        try testing.expect(questions[0] >= @min(last, 4));
    }
}
