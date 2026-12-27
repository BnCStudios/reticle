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

/// Text by name, which script can change, except under the name `fixed`.
const Labels = struct {
    texts: std.ArrayListUnmanaged(struct { name: []const u8, text: *js.value.JsString }) = .empty,

    const Slot = js.internal.Slot(Labels, "Labels");
    pub const names: js.internal.Names = .{ .get = get, .list = list, .change = .{ .set = set, .delete = delete } };

    fn find(obj: *const JsObject, key: []const u8) ?usize {
        for (Slot.of(.{ .object = @constCast(obj) }).?.texts.items, 0..) |label, i| if (std.mem.eql(u8, label.name, key)) return i;
        return null;
    }

    fn get(_: *Vm, obj: *const JsObject, key: []const u8) Error!?Property {
        const i = find(obj, key) orelse return null;
        return .{ .key = key, .val = .{ .string = Slot.of(.{ .object = @constCast(obj) }).?.texts.items[i].text } };
    }

    fn list(vm: *Vm, obj: *const JsObject, out: *js.value.JsArray) Error!void {
        for (Slot.of(.{ .object = @constCast(obj) }).?.texts.items) |label| {
            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(label.name) });
        }
    }

    fn set(vm: *Vm, obj: *JsObject, key: []const u8, val: Value) Error!void {
        const text = try vm.valueToString(val);
        if (std.mem.eql(u8, key, "fixed")) return vm.throwJsError("RangeError", "fixed");
        const self = Slot.of(.{ .object = obj }).?;
        if (find(obj, key)) |i| {
            self.texts.items[i].text = text;
        } else try self.texts.append(vm.heap.alloc(), .{ .name = try vm.heap.alloc().dupe(u8, key), .text = text });
    }

    fn delete(_: *Vm, obj: *JsObject, key: []const u8) Error!void {
        _ = Slot.of(.{ .object = obj }).?.texts.orderedRemove(find(obj, key).?);
    }
};

test "script changes properties that are found when they are read" {
    for ([_][2][]const u8{
        .{ "(o.a = 1, o.b = 2, o.a = { toString() { return 'x'.repeat(3) } }, [o.a, typeof o.b, Object.keys(o)])", "xxx,string,a,b" },
        .{ "(o[1] = 'i', o['0'] = 'z', [o[1], o['1'], o[0], Object.keys(o)])", "i,i,z,1,0" },
        .{ "(o.a = 1, [delete o.a, delete o.a, 'a' in o, o.a])", "true,true,false," },
        .{ "(Object.defineProperty(o, 'a', { value: 7 }), JSON.stringify(Object.getOwnPropertyDescriptor(o, 'a')))", "{\"value\":\"7\",\"writable\":true,\"enumerable\":true,\"configurable\":true}" },
        .{ "[Reflect.defineProperty(o, 'a', { get() {} }), Reflect.defineProperty(o, 'a', { enumerable: true }), 'a' in o]", "false,false,false" },
        .{ "(() => { 'use strict'; o.fixed = 1 })()", "RangeError" },
        .{ "Object.defineProperty(o, 'fixed', { value: 1 })", "RangeError" },
        .{ "(o.a = 1, Object.freeze(o))", "TypeError" },
        .{ "[Reflect.preventExtensions(o), Object.isExtensible(o), (o.a = 1, o.a)]", "false,true,1" },
        .{ "[Reflect.set({}, 'a', 5, o), o.a, Reflect.set(o, 'b', 6, {}), 'b' in o]", "true,5,true,false" },
        .{ "(() => { var heir = Object.create(o); o.a = 1; heir.a = 2; heir.c = 3; return [o.a, heir.a, 'c' in o] })()", "1,2,false" },
        .{ "(Object.prototype.a = 'above', [o.a, o.a = 'own', o.a, delete o.a, o.a])", "above,own,own,true,above" },
        .{ "(Object.defineProperty(Object.prototype, 'a', { set() { throw 1 }, configurable: true }), o.a = 'own', o.a)", "own" },
        .{ "(o[Symbol.iterator] = 5, [o[Symbol.iterator], Object.keys(o).length])", "5,0" },
        .{ "(Object.assign(o, { a: 1, b: 2 }), JSON.stringify({ ...o }))", "{\"a\":\"1\",\"b\":\"2\"}" },
        .{ "(o.a = 1, o.a++, o.a += 'x', o.a)", "2x" },
        .{ "(new Proxy(o, {}).a = 4, o.a)", "4" },
        .{ "(() => { o.b = 0; with (o) { b = 9 } return o.b })()", "9" },
    }) |case| {
        errdefer std.debug.print("in {s}\n", .{case[0]});
        var vm = try Vm.init(testing.allocator, .{ .heap = .{ .stress = true } });
        defer vm.deinit();
        try vm.setGlobal("o", try Labels.Slot.create(&vm, vm.object_proto, .{}));
        const source = try std.fmt.allocPrint(testing.allocator, "(() => {{ try {{ return String({s}) }} catch (e) {{ return e.name }} }})()", .{case[0]});
        defer testing.allocator.free(source);
        try testing.expectEqualStrings(case[1], (try vm.eval(source)).string.bytes);
    }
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

const Accessors = struct {
    vm: *Vm,
    made: usize = 0,

    fn makeAccessor(ctx: *anyopaque, _: *const JsObject, name: []const u8) Error![2]Value {
        const self: *Accessors = @ptrCast(@alignCast(ctx));
        self.made += 1;
        const getter = try self.vm.heap.newBuiltin(name, read, self, 0);
        return .{ .{ .native_fn = getter }, .{ .native_fn = try self.vm.heap.newBuiltin(name, write, self, 1) } };
    }

    fn read(vm: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
        return .{ .string = try @as(*Vm, @ptrCast(@alignCast(vm))).heap.newString("read") };
    }

    fn write(vm: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
        try @as(*Vm, @ptrCast(@alignCast(vm))).setGlobal("wrote", args[0]);
        return .undefined;
    }
};

test "an embedder makes accessors when they are used" {
    for ([_]struct { []const u8, []const u8, ?usize }{
        .{ "o.on", "read", 1 },
        .{ "o.on + o.on", "readread", 1 },
        .{ "Object.create(o).on", "read", 1 },
        .{ "(o.on = 5, wrote)", "5", 1 },
        .{ "(Object.create(o).on = 6, wrote)", "6", 1 },
        .{ "Reflect.get(o, 'on')", "read", 1 },
        .{ "typeof Object.getOwnPropertyDescriptor(o, 'on').get", "function", 1 },
        .{ "Object.getOwnPropertyDescriptor(o, 'on').set.length", "1", 1 },
        .{ "typeof o.__lookupGetter__('on')", "function", 1 },
        .{ "'on' in o", "true", null },
        .{ "Object.keys(o)", "on", null },
        .{ "(delete o.on, o.on)", "undefined", null },
        .{ "(Object.defineProperty(o, 'on', { value: 1 }), o.on)", "1", null },
        .{ "on + globalThis.on", "readread", 1 },
        .{ "(on = 7, wrote)", "7", 1 },
        .{ "typeof on", "string", 1 },
        .{ "(() => { var got = ''; for (var k in o) got += o[k]; return got })()", "read", 1 },
    }) |case| {
        errdefer std.debug.print("in {s}\n", .{case[0]});
        var vm = try Vm.init(testing.allocator, .{ .heap = .{ .stress = true } });
        defer vm.deinit();
        var accessors: Accessors = .{ .vm = &vm };
        vm.host = .{ .ctx = &accessors, .roots = Embedder.roots, .make_accessor = Accessors.makeAccessor };
        const at_global = for ([_][]const u8{ "on + ", "(on ", "typeof on" }) |start| {
            if (std.mem.startsWith(u8, case[0], start)) break true;
        } else false;
        const obj = if (at_global) vm.global_object else try vm.heap.newObject(vm.object_proto);
        if (!at_global) try vm.setGlobal("o", .{ .object = obj });
        try obj.appendLazyAccessor(vm.heap.alloc(), "on");
        const source = try std.fmt.allocPrint(testing.allocator, "String({s})", .{case[0]});
        defer testing.allocator.free(source);
        try testing.expectEqualStrings(case[1], (try vm.eval(source)).string.bytes);
        // Whether it is made before it is replaced does not matter.
        if (case[2]) |made| try testing.expectEqual(made, accessors.made);
    }
}

test "an embedder makes functions that find names in objects first" {
    var vm = try Vm.init(testing.allocator, .{ .heap = .{ .stress = true } });
    defer vm.deinit();
    _ = try vm.eval("var a = 'global', b = 'global', c = 'global'; var outer = { a: 'outer', b: 'outer', method() { return this === outer; } }, inner = { a: 'inner', event: 'no' };");
    const Scoped = struct {
        fn call(v: *Vm, body: []const u8, within: bool) Error!Value {
            const objects = [_]Value{ try v.eval("outer"), try v.eval("inner") };
            const f = try v.functionWithin("onping", "event", body, if (within) &objects else &.{});
            try v.setGlobal("made", f);
            return v.callVisible(f, .{ .number = 1 }, &.{.{ .string = try v.heap.newString("arg") }});
        }
    };
    for ([_]struct { []const u8, []const u8, []const u8 }{
        .{ "return [a, b, c, event].join()", "inner,outer,global,arg", "global,global,global,arg" },
        .{ "a = 1; b = 2; c = 3; var r = [inner.a, outer.b, globalThis.c].join(); inner.a = 'inner'; outer.b = 'outer'; c = 'global'; return r", "1,2,3", "inner,outer,3" },
        .{ "return typeof method === 'function' && method()", "true", "false" },
        .{ "var a = 'own'; return (() => a + typeof this)()", "ownobject", "ownobject" },
        .{ "return String(made) // }", "function onping(event) {\nreturn String(made) // }\n}", "function onping(event) {\nreturn String(made) // }\n}" },
    }) |case| for ([_]bool{ true, false }) |within| {
        errdefer std.debug.print("in {s}, {}\n", .{ case[0], within });
        try vm.setGlobal("a", .{ .string = try vm.heap.newString("global") });
        try vm.setGlobal("b", .{ .string = try vm.heap.newString("global") });
        const result = try vm.valueToString(try Scoped.call(&vm, case[0], within));
        try testing.expectEqualStrings(if (within) case[1] else case[2], result.bytes);
    };
    for ([_][]const u8{ "}{", "}, function () {", "return (", "/*", "`" }) |text| {
        errdefer std.debug.print("in {s}\n", .{text});
        try testing.expectError(error.JsException, vm.functionWithin("onping", "event", text, &.{}));
        try testing.expectEqualStrings("SyntaxError", vm.thrown.?.err.name);
        vm.thrown = null;
    }
}
