//! What the budget of a task pays for: every script without end ends, and native work costs as much
//! as the instructions that take as long.

const std = @import("std");
const vm_mod = @import("../vm.zig");

const Vm = vm_mod.Vm;
const testing = std.testing;

fn run(vm: *Vm, source: []const u8) vm_mod.Error!void {
    _ = try vm.eval(source);
    try vm.drainMicrotasks();
}

const endless = [_][]const u8{
    "for (;;);",
    "while (true) try { while (true); } catch (e) {} finally { continue; }",
    "function f(n) { try { if (n) f(n - 1); } finally { if (n) f(n - 1); } } for (;;) f(9);",
    "({ get x() { for (;;); } }).x",
    "for (;;) ({ get x() { return 1; } }).x",
    "new Proxy({}, { get() { for (;;); } }).x",
    "const p = new Proxy({}, { has() { return true; } }); for (;;) 'x' in p;",
    "'' + { toString() { for (;;); } }",
    "+{ valueOf() { for (;;); } }",
    "some.sort(() => { for (;;); })",
    "for (;;) some.sort(() => 1);",
    "some.map(() => { for (;;); })",
    "[...{ [Symbol.iterator]() { return { next: () => ({ value: 1, done: false }) }; } }]",
    "Array.from({ length: 2 ** 32 - 1 }, () => 1)",
    "Array.prototype.indexOf.call({ length: 2 ** 50 }, 1)",
    "(function* () { for (;;) yield 1; })().forEach(() => {})",
    "/(a+)+$/.test('a'.repeat(60) + '!')",
    "'a'.replace(/a/, () => { for (;;); })",
    "for (;;) 'aaa'.replace(/a/g, 'b');",
    "JSON.stringify({ toJSON() { for (;;); } })",
    "JSON.parse('[1]', () => { for (;;); })",
    "structuredClone({ get x() { for (;;); } })",
    "class A { static { for (;;); } }",
    "for (;;) new Function('a', 'return a');",
    "eval('for (;;);')",
    "(function again() { Promise.resolve().then(again); })()",
    "Promise.resolve().then(() => { for (;;); })",
    "Promise.resolve({ get then() { for (;;); } })",
    "Promise.resolve({ then(done) { done(this); } })",
    "(async () => { for (;;) await 1; })()",
    "(async () => { async function* g() { for (;;) yield 1; } for await (const x of g()); })()",
    "(async () => { for await (const x of { [Symbol.asyncIterator]() { return { next: async () => ({ done: false }) }; } }); })()",
};

test "the embedder can end a script before its instructions are used up" {
    const Waiting = struct {
        left: usize = std.math.maxInt(usize),

        fn isDue(ctx: *anyopaque) bool {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.left -|= 1;
            return self.left == 0;
        }
    };
    var waiting: Waiting = .{};
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 1 << 26, .min_instructions = 1000, .stop = .{ .ctx = &waiting, .is_due = Waiting.isDue } });
    defer vm.deinit();
    vm.realm.code_policy = .always;
    _ = try vm.eval("var some = [3, 1, 2];");
    for (endless ++ [_][]const u8{ "/(a*)*b/.test('a'.repeat(1000))", "[3, 1, 2].sort(() => { for (;;); })" }) |source| {
        errdefer std.debug.print("{s}\n", .{source});
        waiting.left = 5;
        vm.resetInstructionCount();
        try testing.expectError(error.InstructionLimitExceeded, run(&vm, source));
        // It is asked every few milliseconds. When it is time, a short task still comes to its end.
        try testing.expectEqual(0, waiting.left);
        vm.resetInstructionCount();
        try testing.expectEqual(3, (try vm.eval("1 + 2")).number);
        try testing.expectError(error.InstructionLimitExceeded, run(&vm, "for (;;);"));
        waiting.left = std.math.maxInt(usize);
        vm.resetInstructionCount();
        try testing.expectEqual(3, (try vm.eval("1 + 2")).number);
    }
    // The tasks did not use up what they had, so the next one gets as much as the first.
    try testing.expectEqual(0, vm.task_start);
}

test "every script without end ends, and the next task runs" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    vm.realm.code_policy = .always;
    _ = try vm.eval("var some = [3, 1, 2];");
    for (endless) |source| {
        errdefer std.debug.print("{s}\n", .{source});
        vm.resetInstructionCount();
        try testing.expectError(error.InstructionLimitExceeded, run(&vm, source));
        vm.resetInstructionCount();
        try testing.expectEqual(3, (try vm.eval("1 + 2")).number);
    }
}

test "native work costs about as many instructions as take as long" {
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 1 << 40, .heap = .{ .max_string_bytes = 1 << 28 } });
    defer vm.deinit();
    vm.realm.code_policy = .always;
    _ = try vm.eval(
        \\var a = Array.from({ length: 20000 }, (_, i) => i * 7919 % 100003), objects = a.slice(0, 2000).map((x) => ({ x, y: 'v' + x }));
        \\var words = a.map((x) => 'key' + x), text = a.join(), long = 'a'.repeat(200000), accents = '\u00e9\u4e00x'.repeat(20000);
        \\var set = new Set(a), bytes = new Uint8Array(1 << 20), floats = new Float64Array(a), wide = {}, json = JSON.stringify(objects), escaped = encodeURIComponent(accents);
        \\for (const w of words.slice(0, 3000)) wide[w] = 1;
    );
    // Measured with optimization on a slow computer: as many instructions take as long as this.
    for ([_]struct { usize, []const u8 }{
        .{ 15_000, "a.slice().sort()" },
        .{ 15_000, "floats.slice().sort()" },
        .{ 2_000, "a.join()" },
        .{ 600, "a.slice()" },
        .{ 600, "bytes.fill(3)" },
        .{ 1_200, "a.fill(1)" },
        .{ 600, "a.indexOf(-1)" },
        .{ 600, "words.includes('none')" },
        .{ 2_000, "a.map(String)" },
        .{ 1_000, "[...set]" },
        .{ 10_000, "structuredClone(objects)" },
        .{ 2_000, "structuredClone(bytes)" },
        .{ 5_000, "JSON.parse(json)" },
        .{ 5_000, "JSON.stringify(objects)" },
        .{ 10_000, "text.split(',')" },
        .{ 1_000, "text.replaceAll('1', '22')" },
        .{ 2_500, "text.replace(/1/g, '22')" },
        .{ 5_000, "text.match(/\\d+/g)" },
        .{ 100_000, "[...text.matchAll(/\\d+/g)]" },
        .{ 700, "/b/.test(long)" },
        .{ 3_000, "long.toUpperCase()" },
        .{ 15_000, "accents.toUpperCase()" },
        .{ 40_000, "accents.normalize('NFD')" },
        .{ 80_000, "accents.localeCompare(accents + 'a')" },
        .{ 12_000, "encodeURIComponent(accents)" },
        .{ 12_000, "decodeURIComponent(escaped)" },
        .{ 300, "'ab'.repeat(100000)" },
        .{ 2_500, "Object.keys(wide)" },
        .{ 3_000, "({ ...wide })" },
        .{ 1_000, "Object.entries(wide)" },
    }) |case| {
        const least, const work = case;
        errdefer std.debug.print("{s} used {d}\n", .{ work, vm.instruction_count });
        vm.heap.due_at = .{ .memory = 1 << 60, .objects = 1 << 60, .text = 1 << 60, .buffers = 1 << 60 };
        vm.resetInstructionCount();
        _ = try vm.eval(work);
        try testing.expect(vm.instruction_count >= least);
    }
}

test "script that computes for a while does not use up what a page has for a task" {
    // How many instructions of the budget a thousand rounds take, at least and at most. They stand
    // for 100 ns each. A round that is counted for more than it takes ends pages too early.
    for ([_]struct { usize, usize, []const u8 }{
        .{ 50, 250, "(function () { for (let i = 0; i < 100000; i++); })()" },
        .{ 50, 250, "(function () { for (let i = 0; ; i++) if (i === 100000) return; })()" },
        .{ 100, 700, "(function () { let x = 1; for (let i = 0; i < 100000; i++) x = (x * 31 + i) & 0xffff; })()" },
        .{ 100, 700, "var x = 1; for (var i = 0; i < 100000; i++) x = (x * 31 + i) & 0xffff;" },
        .{ 150, 700, "(function () { for (let i = 0; i < 100000; i++) Math.abs(i); })()" },
        .{ 500, 1_500, "let i = 0; const end = Date.now() + 1e9; while (Date.now() < end && i++ < 100000);" },
        .{ 300, 1_500, "(function () { const f = (a) => a; for (let i = 0; i < 100000; i++) f(i); })()" },
        .{ 1_000, 5_000, "(function () { for (let i = 0; i < 100000; i++) ({ i }); })()" },
    }) |case| {
        const least, const most, const source = case;
        var vm = try Vm.init(testing.allocator, .{ .max_instructions = 50_000_000, .heap = .{ .stress = false } });
        defer vm.deinit();
        errdefer std.debug.print("{d} for {s}\n", .{ vm.instruction_count / 100, source });
        _ = try vm.eval(source);
        try testing.expect(vm.instruction_count >= 100 * least and vm.instruction_count <= 100 * most);
    }
}

test "a loop that makes the engine collect memory pays for it" {
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 1 << 40, .heap = .{ .stress = false } });
    defer vm.deinit();
    _ = try vm.eval("var kept = []; for (let i = 0; i < 50000; i++) kept.push({ i });");
    const loop = "for (let i = 0; i < 200; i++) kept.slice();";
    vm.heap.due_at = .{ .memory = 1 << 60, .objects = 1 << 60, .text = 1 << 60, .buffers = 1 << 60 };
    vm.resetInstructionCount();
    _ = try vm.eval(loop);
    const without = vm.instruction_count;
    vm.heap.hurry();
    const before = vm.heap.collections;
    vm.resetInstructionCount();
    _ = try vm.eval(loop);
    const collections = vm.heap.collections - before;
    try testing.expect(collections > 5);
    try testing.expect(vm.instruction_count - without > collections * 50_000 / 2);
}

test "the same script uses as many instructions every time" {
    var counts: [2]usize = undefined;
    for (&counts) |*count| {
        var vm = try Vm.init(testing.allocator, .{ .max_instructions = 1 << 40 });
        defer vm.deinit();
        try run(&vm, "var kept = [], n = 0; for (let i = 0; i < 40000; i++) { kept.push({ i, s: 'text' + i }); if (i % 100 === 0) n += JSON.stringify(kept.slice(-50)).length; } kept.sort((a, b) => a.s < b.s ? -1 : 1);");
        try testing.expect(vm.heap.limits.stress or vm.heap.collections > 0);
        count.* = vm.instruction_count;
    }
    try testing.expectEqual(counts[0], counts[1]);
}

test "numeric kernels use up as much of the budget as their loops did" {
    // What a round costs is part of what a page can do. It stands here once in numbers.
    for ([_]struct { usize, []const u8 }{
        .{ 10, "(function () { let x = 1; for (let i = 0; i < 50000; i++) x += i; return x; })" },
        .{ 12, "(function () { let x = 1; for (let i = 0; i < 50000; i++) x = x * 3 + 7; return x; })" },
        .{ 14, "(function () { let x = 1; for (let i = 0; i < 50000; i++) x = (x * 3 + 7) & 255; return x; })" },
        .{ 23, "(function () { let x = 1; for (let i = 0; i < 50000; i++) x = (Math.imul(x, 1103515245) + 12345) & 0x7fffffff; return x; })" },
    }) |case| {
        const parts, const source = case;
        errdefer std.debug.print("{s}\n", .{source});
        var vm = try Vm.init(testing.allocator, .{ .heap = .{ .stress = false } });
        defer vm.deinit();
        const f = try vm.eval(source);
        _ = try vm.callValue(f, .undefined, &.{});
        evaluate.Testing.segments = 0;
        vm.resetInstructionCount();
        _ = try vm.callValue(f, .undefined, &.{});
        try testing.expectEqual(13, evaluate.Testing.segments);
        const used = vm.instruction_count * meter.parts_per_instruction + vm.parts_debt;
        // Around the loop there are a few instructions.
        try testing.expect(used > parts * 50_000 and used < parts * 50_000 + 100);
    }
}

test "a page that is stopped again and again gets less each time" {
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 64_000, .min_instructions = 3_000 });
    defer vm.deinit();
    for ([_]usize{ 64_000, 32_000, 16_000, 8_000, 4_000, 3_000, 3_000 }) |budget| {
        // A task that ends by itself changes nothing.
        for (0..2) |_| {
            vm.resetInstructionCount();
            try testing.expectEqual(budget, vm.limits.max_instructions - vm.instruction_count);
            _ = try vm.eval("1");
        }
        vm.resetInstructionCount();
        try testing.expectError(error.InstructionLimitExceeded, vm.eval("for (;;);"));
    }
    for (0..100) |_| {
        vm.resetInstructionCount();
        try testing.expectError(error.InstructionLimitExceeded, vm.eval("for (;;);"));
    }
    // One with a small budget keeps it.
    var small = try Vm.init(testing.allocator, .{ .max_instructions = 2_000 });
    defer small.deinit();
    for (0..5) |_| {
        small.resetInstructionCount();
        try testing.expectEqual(0, small.instruction_count);
        try testing.expectError(error.InstructionLimitExceeded, small.eval("for (;;);"));
    }
}

const meter = @import("../vm/budget.zig");
const bytecode = @import("../bytecode.zig");
const Value = vm_mod.Value;
const Testing = meter.Testing;
const evaluate = @import("../jit/evaluate.zig");

threadlocal var paired_constant = false;

/// The generic interpreter normally charges for conversions and searches
/// even when a numeric operation needs neither. Price only the known
/// numeric instructions in this fixture at one part each. If the last part
/// cannot cover a pair, the first instruction pays its normal generic cost.
fn numericPrice(vm: *const Vm, op: bytecode.OpCode) ?usize {
    // A push in local_const can itself carry the mark of another pair.
    // Only the first pair executes when dispatch comes through the local.
    const tail = paired_constant;
    paired_constant = op == .local_const;
    if (!tail and op.first() != op and vm.instruction_count + 1 == vm.limits.max_instructions and vm.parts_debt == meter.parts_per_instruction - 1) return null;
    return switch (op.first()) {
        .get_local, .push_const, .init_local, .store_local, .inc_local, .add, .mul, .mod, .strict_eq, .bit_and, .lt, .jump_if_false, .jump => 1,
        else => null,
    };
}

const Outcome = struct {
    failure: ?vm_mod.Error = null,
    number: ?u64 = null,
    thrown: ?u64 = null,
    instructions: usize,
    parts: usize,
};

fn outcome(vm: *Vm, f: Value, fuel: usize) !Outcome {
    vm.limits.max_instructions = (fuel + meter.parts_per_instruction - 1) / meter.parts_per_instruction;
    vm.instruction_count = 0;
    vm.parts_debt = vm.limits.max_instructions * meter.parts_per_instruction - fuel;
    vm.thrown = null;
    paired_constant = false;
    var result: Outcome = .{ .instructions = undefined, .parts = undefined };
    if (vm.callValue(f, .undefined, &.{})) |v| {
        result.number = @bitCast(v.number);
    } else |err| {
        result.failure = err;
        if (vm.thrown) |t| result.thrown = @bitCast(t.number);
    }
    result.instructions = vm.instruction_count;
    result.parts = vm.parts_debt;
    try testing.expectEqual(1, vm.stack.items.len);
    try testing.expectEqual(-17, vm.stack.items[0].number);
    try testing.expect(vm.frames == null);
    return result;
}

test "hot blocks match forced generic execution at every fuel part" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    defer Testing.generic = false;
    defer Testing.price = null;
    for ([_][]const u8{
        "(function(){let x=1;for(let i=0;i<23;i++){x=(x*3+7)&255;}return x;})",
        "(function(){let x=0;for(let i=0;i<23;i++){x+=i;if(i%7===3)x+=5;}throw x;})",
    }) |source| {
        vm.limits.max_instructions = 500000;
        vm.resetInstructionCount();
        vm.thrown = null;
        const f = try vm.eval(source);
        const chunk = vm.chunks.items[f.function.chunk_index];
        try testing.expect(chunk.blocks != null);
        try vm.push(.{ .number = -17 });
        defer _ = vm.pop() catch unreachable;
        var finished = false;
        for (0..700) |fuel| {
            errdefer std.debug.print("fuel {d} in {s}\n", .{ fuel, source });
            Testing.generic = true;
            Testing.price = numericPrice;
            const expected = try outcome(&vm, f, fuel);
            Testing.generic = false;
            Testing.price = null;
            evaluate.Testing.off = true;
            defer evaluate.Testing.off = false;
            try testing.expectEqualDeep(expected, try outcome(&vm, f, fuel));
            evaluate.Testing.off = false;
            const got = try outcome(&vm, f, fuel);
            try testing.expectEqualDeep(expected, got);
            if (got.failure == null or got.failure.? != error.InstructionLimitExceeded) {
                try testing.expect(got.number != null or got.thrown != null);
                finished = true;
                break;
            }
        }
        try testing.expect(finished and chunk.blocks.?[0].visits == 8);
    }
}

test "method block charges native calls and side exits like scalar dispatch" {
    var vm = try Vm.init(testing.allocator, .{});
    defer vm.deinit();
    defer Testing.scalar = false;
    const f = try vm.eval("(function(){let x=1;for(let i=0;i<24;i++){x=(Math.imul(x,17)+3)&255;if(i%9===2)x+=1;}return x;})");
    _ = try vm.callValue(f, .undefined, &.{});
    try testing.expectEqual(8, vm.chunks.items[f.function.chunk_index].blocks.?[0].visits);
    try vm.push(.{ .number = -17 });
    defer _ = vm.pop() catch unreachable;
    for (0..900) |fuel| {
        errdefer std.debug.print("fuel {d}\n", .{fuel});
        Testing.scalar = true;
        const expected = try outcome(&vm, f, fuel);
        Testing.scalar = false;
        for ([_]bool{ true, false }) |off| {
            evaluate.Testing.off = off;
            defer evaluate.Testing.off = false;
            try testing.expectEqualDeep(expected, try outcome(&vm, f, fuel));
        }
        if (expected.number != null) return;
    }
    return error.TestUnexpectedResult;
}
