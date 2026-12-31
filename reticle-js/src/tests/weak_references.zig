//! WeakRef, FinalizationRegistry, and symbols as weak keys.

const std = @import("std");
const js = @import("../root.zig");
const expectAll = @import("date.zig").expectAll;

const testing = std.testing;
const Vm = js.vm.Vm;

fn expectText(vm: *Vm, source: []const u8, expected: []const u8) !void {
    const res = try vm.eval(source);
    const text = (try vm.valueToString(res)).bytes;
    testing.expectEqualStrings(expected, text) catch |err| {
        std.debug.print("  for {s}\n", .{source});
        return err;
    };
}

test "what can be held weakly" {
    try expectAll(.{}, &.{
        .{ "new WeakRef(Symbol('s')).deref().description", "s" },
        .{ "new WeakRef(Symbol.iterator).deref() === Symbol.iterator", "true" },
        .{ "new WeakRef(Symbol.for('s'))", "TypeError" },
        .{ "new WeakRef(1)", "TypeError" },
        .{ "WeakRef({})", "TypeError" },
        .{ "new WeakSet([Symbol.for('s')])", "TypeError" },
        .{ "(() => { const s = Symbol(), m = new WeakMap([[s, 1]]); return [m.get(s), m.has(s), m.delete(s), m.has(s)] })()", "1,true,true,false" },
        .{ "new FinalizationRegistry()", "TypeError" },
        .{ "new FinalizationRegistry(() => {}).register(1)", "TypeError" },
        .{ "(() => { const o = {}; new FinalizationRegistry(() => {}).register(o, o) })()", "TypeError" },
        .{ "new FinalizationRegistry(() => {}).register({}, 1, 1)", "TypeError" },
        .{ "new FinalizationRegistry(() => {}).unregister()", "TypeError" },
        .{ "(() => { const r = new FinalizationRegistry(() => {}), t = {}; r.register({}, 1, t); r.register({}, 2, t); r.register({}, 3); return [r.unregister(t), r.unregister(t)] })()", "true,false" },
    });
}

test "a WeakRef lets go of its target after the job" {
    var vm = try Vm.init(testing.allocator, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    try expectText(&vm, "var kept = {}, r = new WeakRef({ n: 1 }), k = new WeakRef(kept), s = new WeakRef(Symbol()); r.deref().n", "1");
    // This job saw the targets.
    vm.collect();
    try expectText(&vm, "[r.deref().n, typeof s.deref()].join()", "1,symbol");
    try vm.drainMicrotasks();
    vm.collect();
    try expectText(&vm, "[r.deref(), k.deref() === kept, s.deref()].join()", ",true,");
}

test "a FinalizationRegistry hears of targets that are gone" {
    var vm = try Vm.init(testing.allocator, .{ .heap = .{ .stress = false } });
    defer vm.deinit();
    try expectText(&vm,
        \\var log = [], kept = {}, token = {};
        \\var reg = new FinalizationRegistry((x) => { log.push(x); if (x === "throws") throw "oops"; });
        \\reg.register({}, "a"); reg.register(kept, "kept"); reg.register({}, "off", token); reg.register({}, "throws"); reg.register(Symbol(), "b");
        \\reg.unregister(token)
    , "true");
    try vm.drainMicrotasks();
    vm.collect();
    // No script runs in a collection.
    try expectText(&vm, "log.length", "0");
    try vm.drainMicrotasks();
    try expectText(&vm, "log.sort().join()", "a,b,throws");
    try testing.expectEqual(1, vm.unhandledRejections().len);
    vm.collect();
    try vm.drainMicrotasks();
    try expectText(&vm, "kept = null; log.length", "3");
    vm.collect();
    try vm.drainMicrotasks();
    try expectText(&vm, "log.length + log[3]", "4kept");
}

test "a FinalizationRegistry goes on after its job was dropped" {
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 100_000, .heap = .{ .stress = false } });
    defer vm.deinit();
    try expectText(&vm,
        \\var log = [], reg = new FinalizationRegistry((x) => { log.push(x); });
        \\reg.register({}, "a"); Promise.resolve().then(() => { for (;;) ; }); "ready"
    , "ready");
    vm.collect();
    // The first job leaves nothing for that of the registry.
    try testing.expectError(error.InstructionLimitExceeded, vm.drainMicrotasks());
    vm.resetInstructionCount();
    try expectText(&vm, "reg.register({}, 'b'); log.length", "0");
    try vm.drainMicrotasks();
    vm.collect();
    try vm.drainMicrotasks();
    try expectText(&vm, "log.sort().join()", "a,b");
}
