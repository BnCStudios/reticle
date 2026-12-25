//! What an embedder adds: objects with properties that are found when they are read, places
//! that it fills, and errors of its own.

const std = @import("std");
const js = @import("../root.zig");
const object = @import("../value/object.zig");
const support = @import("support.zig");

const testing = std.testing;
const Error = js.vm.Error;
const JsObject = object.JsObject;
const Property = js.value.Property;
const Value = js.Value;
const Vm = js.vm.Vm;

/// The squares of the first `length` numbers, by index, and `first`.
const Squares = struct {
    length: usize,

    const Slot = js.internal.Slot(Squares, "Squares");
    pub const names: js.internal.Names = .{ .get = get, .list = list };

    fn get(_: *Vm, obj: *const JsObject, key: []const u8) Error!?Property {
        const self = Slot.of(.{ .object = @constCast(obj) }).?;
        if (std.mem.eql(u8, key, "first")) return .{ .key = key, .val = .{ .number = 0 }, .writable = false, .enumerable = false };
        const index = js.objects.arrayIndex(key) orelse return null;
        if (index >= self.length) return null;
        return .{ .key = key, .val = .{ .number = @floatFromInt(index * index) }, .writable = false };
    }

    fn list(vm: *Vm, obj: *const JsObject, out: *js.value.JsArray) Error!void {
        const self = Slot.of(.{ .object = @constCast(obj) }).?;
        for (0..self.length) |i| {
            var buf: [20]u8 = undefined;
            const text = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(text) });
        }
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString("first") });
    }
};

fn expectSquares(cases: []const [2][]const u8) !void {
    for (cases) |case| {
        var vm = try Vm.init(testing.allocator, .{ .heap = .{ .stress = true } });
        defer vm.deinit();
        const squares = try Squares.Slot.create(&vm, vm.object_proto, .{ .length = 3 });
        try vm.setGlobal("s", squares);
        errdefer std.debug.print("in {s}\n", .{case[0]});
        const source = try std.fmt.allocPrint(testing.allocator, "(() => {{ try {{ return String({s}) }} catch (e) {{ return e.name }} }})()", .{case[0]});
        defer testing.allocator.free(source);
        try testing.expectEqualStrings(case[1], (try vm.eval(source)).string.bytes);
    }
}

test "an object shows properties that are found when they are read" {
    try expectSquares(&.{
        .{ "[s[2], s['1'], s[3], s.first, s.other]", "4,1,,0," },
        .{ "[2 in s, 3 in s, 'first' in s, Object.hasOwn(s, 0), Object.hasOwn(s, 9)]", "true,false,true,true,false" },
        .{ "[Object.create(s)[2], 2 in Object.create(s)]", "4,true" },
        .{ "(s.own = 7, [Object.keys(s), Object.getOwnPropertyNames(s)].join('|'))", "0,1,2,own|0,1,2,first,own" },
        .{ "(k => { for (const n in s) k += n; return k })('')", "012" },
        .{ "JSON.stringify([s, { ...s }, Object.assign({}, s), Object.entries(s)])", "[{\"0\":0,\"1\":1,\"2\":4},{\"0\":0,\"1\":1,\"2\":4},{\"0\":0,\"1\":1,\"2\":4},[[\"0\",0],[\"1\",1],[\"2\",4]]]" },
        .{ "Object.assign({ set 0(v) { for (let i = 0; i < 9; i++) ({ i }) } }, s)[2]", "4" },
        .{ "JSON.stringify(Object.getOwnPropertyDescriptor(s, 1))", "{\"value\":1,\"writable\":false,\"enumerable\":true,\"configurable\":true}" },
        .{ "Array.prototype.map.call({ __proto__: s, length: 3 }, x => x + 1)", "1,2,5" },
        .{ "new Proxy(s, {})[2]", "4" },
    });
}

test "script does not write to properties that are found when they are read" {
    try expectSquares(&.{
        .{ "(s[1] = 5, s[7] = 5, s.first = 5, [s[1], s[7], s.first])", "1,,0" },
        .{ "(() => { 'use strict'; s[1] = 5 })()", "TypeError" },
        .{ "(() => { 'use strict'; s[7] = 5 })()", "TypeError" },
        .{ "Object.defineProperty(s, 1, { value: 5 })", "TypeError" },
        .{ "Object.defineProperty(s, 7, { value: 5 })", "TypeError" },
        .{ "[Reflect.set(s, 0, 1), Reflect.deleteProperty(s, 0), Reflect.deleteProperty(s, 7), s[0]]", "false,false,true,0" },
        .{ "[Reflect.set({}, 7, 5, s), Object.hasOwn(s, 7), Reflect.set({}, 'more', 5, s), s.more]", "false,false,true,5" },
        .{ "(s.own = 1, s.own = 2, [s.own, delete s.own, s.own])", "2,true," },
    });
}

const Embedder = struct {
    vm: *Vm,
    made: usize = 0,

    fn roots(_: *anyopaque, _: *js.Tracer) void {}

    fn make(ctx: *anyopaque, name: []const u8) Error!Value {
        const self: *Embedder = @ptrCast(@alignCast(ctx));
        self.made += 1;
        return .{ .string = try self.vm.heap.newString(name) };
    }

    fn dress(ctx: *anyopaque, err: *js.value.JsError) Error!void {
        const self: *Embedder = @ptrCast(@alignCast(ctx));
        const props = try self.vm.heap.newObject(null);
        try props.set(self.vm.heap.alloc(), "name", .{ .string = try self.vm.heap.newString("Dressed") });
        (try props.ensureRare(self.vm.heap.alloc())).owner = .{ .err = err };
        err.props = props;
    }
};

fn fail(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_ptr));
    return vm.throwJsError(args[0].string.bytes, "m");
}

test "an embedder fills places when they are read and completes its errors" {
    var vm = try Vm.init(testing.allocator, .{ .heap = .{ .stress = true } });
    defer vm.deinit();
    var embedder: Embedder = .{ .vm = &vm };
    vm.host = .{ .ctx = &embedder, .roots = Embedder.roots, .make = Embedder.make, .dress_error = Embedder.dress };
    const obj = try vm.heap.newObject(vm.object_proto);
    try vm.setGlobal("o", .{ .object = obj });
    for ([_][]const u8{ "Late", "Never" }) |name| {
        try obj.set(vm.heap.alloc(), name, .undefined);
        obj.setLazy(name, .host);
    }
    try testing.expectEqual(0, embedder.made);
    try testing.expectEqualStrings("LateLate", try support.scriptText(&vm, "o.Late + o.Late"));
    try testing.expectEqual(1, embedder.made);

    try vm.setGlobal("fail", .{ .native_fn = try vm.heap.newNativeFn("fail", fail, null) });
    const caught = "(n => { try { fail(n) } catch (e) { return e.name } })";
    try testing.expectEqualStrings("Dressed", try support.scriptText(&vm, caught ++ "('OddError')"));
    try testing.expectEqualStrings("TypeError", try support.scriptText(&vm, caught ++ "('TypeError')"));
}

test "script writes to a place that an embedder has not filled" {
    var vm = try Vm.init(testing.allocator, .{ .heap = .{ .stress = true } });
    defer vm.deinit();
    var embedder: Embedder = .{ .vm = &vm };
    vm.host = .{ .ctx = &embedder, .roots = Embedder.roots, .make = Embedder.make, .dress_error = Embedder.dress };
    const squares = try Squares.Slot.create(&vm, vm.object_proto, .{ .length = 3 });
    try vm.setGlobal("s", squares);
    for ([_][]const u8{ "Late", "Never" }) |name| {
        try squares.object.set(vm.heap.alloc(), name, .undefined);
        squares.object.setLazy(name, .host);
    }
    try testing.expectEqualStrings("5,Never,true", try support.scriptText(&vm, "(s.Late = 5, [s.Late, s.Never, delete s.Never].join())"));
}

fn endTask(ctx: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(ctx));
    try testing.expect(vm.isRunning());
    vm.resetInstructionCount();
    try vm.drainMicrotasks();
    return .undefined;
}

test "what script calls can neither renew its budget nor run the jobs" {
    var vm = try Vm.init(testing.allocator, .{ .max_instructions = 5000 });
    defer vm.deinit();
    const end_task = try vm.heap.newBuiltin("endTask", endTask, null, 0);
    try vm.setGlobal("endTask", .{ .native_fn = end_task });
    for ([_][]const u8{
        "for (var i = 0; i < 5000; i++) endTask()",
        "while (true) endTask()",
        "while (true) [1].forEach(endTask)",
        "var o = { get x() { return endTask(); } }; while (true) o.x",
        "Promise.resolve().then(function again() { endTask(); return Promise.resolve().then(again); })",
    }) |source| {
        vm.resetInstructionCount();
        const result = if (vm.eval(source)) |_| vm.drainMicrotasks() else |err| err;
        try testing.expectError(error.InstructionLimitExceeded, result);
        try testing.expect(!vm.isRunning());
    }
    vm.resetInstructionCount();
    _ = try vm.eval("var order = ''; Promise.resolve().then(() => { order += 'job'; }); [1].sort(); endTask(); order += 'script,';");
    // Also when the host calls the native function itself.
    _ = try vm.callVisible(.{ .native_fn = end_task }, .undefined, &.{});
    try testing.expectEqualStrings("script,", (try vm.eval("order")).string.bytes);
    try vm.drainMicrotasks();
    try testing.expectEqualStrings("script,job", (try vm.eval("order")).string.bytes);
}
