const std = @import("std");
const js = @import("../root.zig");
const support = @import("support.zig");

const testing = std.testing;
const Realm = js.Realm;
const Vm = js.vm.Vm;

fn start(stress: bool) !Vm {
    var vm = try Vm.init(testing.allocator, .{ .heap = .{ .stress = stress } });
    errdefer vm.deinit();
    vm.realm.code_policy = .always;
    return vm;
}

/// A second realm, which the script of the first one has as `other`.
fn addOther(vm: *Vm) !*Realm {
    const other = try vm.newRealm();
    other.code_policy = .always;
    try vm.setGlobal("other", .{ .object = other.global_object });
    return other;
}

fn evalIn(vm: *Vm, realm: *Realm, source: []const u8) !void {
    const before = vm.enter(realm);
    defer vm.goBack(before);
    _ = try vm.eval(source);
}

const in_other =
    \\var name = 'other', list = [1], map = new Map([[1, 2]]), error = new RangeError('r'), promise = Promise.resolve(3);
    \\let hidden = 'let';
    \\function own() { return [[] instanceof Array, this === globalThis, name, hidden, typeof here].join(); }
    \\function plain() { return []; }
    \\function fail() { null.x; }
    \\function call(f) { return f(); }
    \\function* count() { yield []; }
    \\async function later() { await null; return []; }
    \\var Base = class { constructor() { this.made = []; } };
    \\Array.prototype.mark = 'other';
;

const cases = [_][2][]const u8{
    .{ "[other.Array === Array, other.name, name, typeof hidden]", "false,other,here,undefined" },
    .{ "other.own()", "true,true,other,let,undefined" },
    .{ "(0, other.own)()", "true,true,other,let,undefined" },
    .{ "[other.list instanceof Array, other.list instanceof other.Array, Array.isArray(other.list), other.list.mark, typeof [].mark]", "false,true,true,other,undefined" },
    .{ "Object.getPrototypeOf(other.list) === other.Array.prototype", "true" },
    .{ "[other.map instanceof Map, other.map instanceof other.Map, other.map.get(1)]", "false,true,2" },
    .{ "[other.error instanceof RangeError, other.error instanceof other.RangeError]", "false,true" },
    .{ "(() => { try { other.fail() } catch (e) { return [e instanceof TypeError, e instanceof other.TypeError] } })()", "false,true" },
    .{ "(() => { try { other.call(() => null.x) } catch (e) { return [e instanceof TypeError, e instanceof other.TypeError] } })()", "true,false" },
    .{ "(() => { try { other.list.reduce() } catch (e) { return e instanceof other.TypeError } })()", "true" },
    .{ "[other.call(() => name), other.call(() => [] instanceof Array)]", "here,true" },
    .{ "[other.plain() instanceof Array, other.plain().mark]", "false,other" },
    .{ "[other.own instanceof Function, other.own instanceof other.Function, other.own.call === Function.prototype.call]", "false,true,false" },
    .{ "other.own.call(undefined)", "true,true,other,let,undefined" },
    .{ "[other.eval('name'), new other.Function('return name')(), other.eval('[]') instanceof other.Array]", "other,other,true" },
    .{ "(eval => { const name = 'local'; return eval('name') })(other.eval)", "other" },
    .{ "[...other.count()][0] instanceof other.Array", "true" },
    .{ "(() => { const F = new other.Function(); F.prototype = null; return Object.getPrototypeOf(Reflect.construct(Date, [], F)) === other.Date.prototype })()", "true" },
    .{ "(() => { class D extends other.Base {} const d = new D(); return [d instanceof D, d.made instanceof other.Array, Object.getPrototypeOf(D) === other.Base] })()", "true,true,true" },
    .{ "other.Array.prototype.map.call([1], x => x) instanceof other.Array", "true" },
    .{ "Array.prototype.map.call(other.list, x => x) instanceof Array", "true" },
    .{ "[Symbol.iterator === other.Symbol.iterator, Symbol.for('a') === other.Symbol.for('a')]", "true,true" },
    .{ "(() => { 'use strict'; try { Object.setPrototypeOf(other.Object.prototype, {}); } catch (e) { return e.name } })()", "TypeError" },
    .{ "[new other.Date(5).getTime(), new other.Date(5) instanceof other.Date, new Date(5) instanceof other.Date]", "5,true,false" },
    .{ "(other.added = 1, [other.eval('added'), typeof added])", "1,undefined" },
    .{ "(/b/.exec('abc'), [RegExp['$`'], other.RegExp['$`']])", "a," },
    .{ "structuredClone(other.list) instanceof Array", "true" },
};

test "each realm has its own global object and built-ins" {
    for ([_]bool{ false, true }) |stress| {
        var failed = false;
        for (cases) |case| {
            var vm = try start(stress);
            defer vm.deinit();
            _ = try vm.eval("var name = 'here', here = 1");
            try evalIn(&vm, try addOther(&vm), in_other);
            const actual = try support.scriptText(&vm, case[0]);
            if (std.mem.eql(u8, case[1], actual)) continue;
            std.debug.print("{s}\n  expected {s}\n  got      {s}\n", .{ case[0], case[1], actual });
            failed = true;
        }
        try testing.expect(!failed);
    }
}

test "a job runs in the realm of its function" {
    var vm = try start(true);
    defer vm.deinit();
    _ = try vm.eval("var name = 'here', out = []");
    try evalIn(&vm, try addOther(&vm), in_other);
    _ = try vm.eval(
        \\other.later().then(made => out.push(made instanceof other.Array, [] instanceof Array, name));
        \\other.promise.then(new other.Function('v', 'top = [name, v].join()'));
        \\out.push(other.later() instanceof other.Promise, other.promise instanceof Promise);
    );
    try vm.drainMicrotasks();
    try testing.expectEqualStrings("true,false,true,true,here", try support.scriptText(&vm, "out.join()"));
    try testing.expectEqualStrings("other,3", try support.scriptText(&vm, "other.top"));
    try testing.expectEqual(vm.realmAt(0), vm.realm);
}

test "a module runs in the realm that it was made in" {
    var eng = try js.Engine.init(testing.allocator, .{ .heap = .{ .stress = true } });
    defer eng.deinit();
    const vm = &eng.inner;
    _ = try vm.eval("var name = 'here'");
    try evalIn(vm, try addOther(vm), in_other);
    const module = made: {
        const before = vm.enter(vm.realms.items[1].?);
        defer vm.goBack(before);
        break :made try eng.makeModule("globalThis.seen = [name, [] instanceof Array, await later() instanceof Array].join()", 0);
    };
    try testing.expectEqual(.fulfilled, (try eng.loadRequested(module)).state);
    try eng.linkModule(module);
    const done = try eng.evaluateModule(module);
    try eng.drainMicrotasks();
    try testing.expectEqual(.fulfilled, done.state);
    try testing.expectEqualStrings("other,true,true,undefined", try support.scriptText(vm, "[other.seen, typeof seen].join()"));
}

test "a realm stays as long as something of it does" {
    for ([_][]const u8{
        "var kept = other.own",
        "var kept = other.list",
        "var kept = other.count()",
        "var kept = other.Math.max",
        "var kept = other.Object.create(null)",
        "var kept = new WeakMap(); kept.set(globalThis, other.plain())",
        "var kept = new other.Promise(() => {}).then(other.own)",
    }) |source| {
        errdefer std.debug.print("in {s}\n", .{source});
        var vm = try start(true);
        defer vm.deinit();
        const other = try addOther(&vm);
        try evalIn(&vm, other, in_other);
        _ = try vm.eval(source);
        _ = try vm.eval("other = null");
        vm.collect();
        try testing.expectEqual(other, vm.realms.items[1]);
        other.is_held = false;
        vm.collect();
        try testing.expectEqual(other, vm.realms.items[1]);
        _ = try vm.eval("kept = null");
        vm.collect();
        try testing.expectEqual(null, vm.realms.items[1]);
        // Its place is free for the next one.
        const next = try addOther(&vm);
        try testing.expectEqual(1, next.id);
        try evalIn(&vm, next, in_other);
        try testing.expectEqualStrings("true,true,other,let,undefined", try support.scriptText(&vm, "other.own()"));
    }
}

test "a realm that native code goes back to stays until it has" {
    var vm = try start(true);
    defer vm.deinit();
    const other = try addOther(&vm);
    try evalIn(&vm, other, in_other);
    const first = vm.enter(other);
    {
        const before = vm.enter(first);
        defer vm.goBack(before);
        // Another way around it leaves as many to go back.
        const inner = vm.enter(other);
        _ = vm.enter(first);
        vm.goBack(other);
        vm.goBack(inner);
        other.is_held = false;
        _ = try vm.eval("other = null");
        vm.collect();
        try testing.expectEqual(other, vm.realms.items[1]);
    }
    try testing.expectEqual(other, vm.realm);
    try testing.expectEqualStrings("true,true,other,let,undefined", try support.scriptText(&vm, "own()"));
    vm.goBack(first);
    vm.collect();
    try testing.expectEqual(null, vm.realms.items[1]);
}

test "running out of memory while a realm is made leaves the others usable" {
    var fail_index: usize = 0;
    var failures: usize = 0;
    while (true) : (fail_index += 7) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        var vm = try Vm.init(failing.allocator(), .{});
        defer vm.deinit();
        failing.fail_index = failing.alloc_index + fail_index;
        const result = vm.newRealm();
        failing.fail_index = std.math.maxInt(usize);
        vm.collect();
        try testing.expectEqual(1, (try vm.eval("[1].map(x => x)[0]")).number);
        if (result) |_| break else |err| try testing.expectEqual(error.OutOfMemory, err);
        failures += 1;
        try testing.expectEqual(null, if (vm.realms.items.len > 1) vm.realms.items[1] else null);
    }
    try testing.expect(failures > 0);
}

test "running out of memory while two realms run script leaves both usable" {
    var fail_index: usize = 0;
    while (true) : (fail_index += 5) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        var vm = try Vm.init(failing.allocator(), .{ .heap = .{ .stress = true } });
        defer vm.deinit();
        const other = try addOther(&vm);
        try evalIn(&vm, other, in_other);
        failing.fail_index = failing.alloc_index + fail_index;
        const result = vm.eval("[...other.count(), new other.Array(3).map(x => x), other.later()]");
        const is_done = !failing.has_induced_failure;
        failing.fail_index = std.math.maxInt(usize);
        if (is_done) _ = try result;
        try testing.expectEqual(vm.realmAt(0), vm.realm);
        try testing.expectEqualStrings("true,true,other,let,undefined", try support.scriptText(&vm, "other.own()"));
        if (is_done) break;
    }
}

test "an object takes the place of the global object of one realm after another" {
    var vm = try start(true);
    defer vm.deinit();
    const place = try vm.heap.newObject(null);
    try vm.setGlobal("place", .{ .object = place });
    const first = try vm.newRealm();
    first.code_policy = .always;
    try vm.exchangeGlobals(place, first.global_object);
    _ = try vm.eval("var set = Object.assign(place, {})");
    try evalIn(&vm, first, "var name = 'first'; function read() { return [name, this === globalThis, typeof later, globalThis.name].join() }");
    _ = try vm.eval("var read = place.read, list = new place.Array()");
    try testing.expectEqualStrings("true,first,true,undefined,first,first", try support.scriptText(&vm, "[set === place, read(), place.name].join()"));

    const second = try vm.newRealm();
    second.code_policy = .always;
    try vm.exchangeGlobals(place, second.global_object);
    first.is_held = false;
    try evalIn(&vm, second, "var name = 'second', later = 1; function read() { return [name, this === globalThis, typeof later, globalThis.name].join() }");
    try testing.expectEqualStrings("true,first,true,undefined,first,second,true,number,second", try support.scriptText(&vm, "[set === place, read(), place.read()].join()"));
    try testing.expectEqualStrings("false,true,true", try support.scriptText(&vm, "[list instanceof place.Array, new place.Array() instanceof place.Array, place.globalThis === place].join()"));
    _ = try vm.eval("read = list = null; [1].map(x => x)");
    vm.collect();
    try testing.expectEqual(null, vm.realms.items[1]);
    try testing.expectEqualStrings("second,true,number,second", try support.scriptText(&vm, "place.read()"));
}

/// What the host of one realm is told, by the number that a promise was rejected with.
const Heard = struct {
    rejected: std.ArrayList(f64) = .empty,
    handled: std.ArrayList(f64) = .empty,

    fn tell(ctx: *anyopaque, promises: []const *js.value.JsPromise, _: usize) js.Error!void {
        const self: *@This() = @ptrCast(@alignCast(ctx));
        for (promises) |p| {
            p.is_reported = true;
            try self.rejected.append(testing.allocator, p.result.number);
        }
    }

    fn tellLate(ctx: *anyopaque, p: *js.value.JsPromise) js.Error!void {
        const self: *@This() = @ptrCast(@alignCast(ctx));
        try self.handled.append(testing.allocator, p.result.number);
    }
};

test "the host of each realm hears of the promises of that realm" {
    var vm = try start(true);
    defer vm.deinit();
    const other = try addOther(&vm);
    var heard: [2]Heard = .{ .{}, .{} };
    defer for (&heard) |*one| {
        one.rejected.deinit(testing.allocator);
        one.handled.deinit(testing.allocator);
    };
    for ([_]*Realm{ vm.realm, other }, &heard) |realm, *one| realm.host = .{ .ctx = one, .rejected = Heard.tell, .handled_late = Heard.tellLate };
    _ = try vm.eval("var a = other.Promise.reject(1), b = Promise.reject(2), c = other.Promise.reject(3), d = Promise.reject(4);");
    try vm.drainMicrotasks();
    try testing.expectEqualSlices(f64, &.{ 2, 4 }, heard[0].rejected.items);
    try testing.expectEqualSlices(f64, &.{ 1, 3 }, heard[1].rejected.items);
    _ = try vm.eval("Promise.prototype.then.call(c, () => {}, () => {}); Promise.prototype.then.call(d, () => {}, () => {});");
    try vm.drainMicrotasks();
    try testing.expectEqualSlices(f64, &.{4}, heard[0].handled.items);
    try testing.expectEqualSlices(f64, &.{3}, heard[1].handled.items);
}

test "what the callback of a FinalizationRegistry throws is told to the host of its own realm" {
    var vm = try start(false);
    defer vm.deinit();
    const other = try addOther(&vm);
    var heard: [2]Heard = .{ .{}, .{} };
    defer for (&heard) |*one| {
        one.rejected.deinit(testing.allocator);
        one.handled.deinit(testing.allocator);
    };
    for ([_]*Realm{ vm.realm, other }, &heard) |realm, *one| realm.host = .{ .ctx = one, .rejected = Heard.tell };
    // The callback decides, whoever made the registry.
    try evalIn(&vm, other,
        \\var clean = (x) => { throw x; };
        \\var own = new FinalizationRegistry(clean);
        \\own.register({}, 1); own.register({}, 2);
    );
    _ = try vm.eval("var lent = new FinalizationRegistry(other.clean); lent.register({}, 3); var mine = new FinalizationRegistry((x) => { throw x; }); mine.register({}, 4);");
    try vm.drainMicrotasks();
    // The first realm is the current one, as when its script makes a collection necessary.
    vm.collect();
    try vm.drainMicrotasks();
    try testing.expectEqualSlices(f64, &.{4}, heard[0].rejected.items);
    std.mem.sort(f64, heard[1].rejected.items, {}, std.sort.asc(f64));
    try testing.expectEqualSlices(f64, &.{ 1, 2, 3 }, heard[1].rejected.items);
    try testing.expectEqual(0, vm.unhandledRejections().len);
}

test "which script threw something is known by its realm, as long as that is there" {
    var vm = try start(false);
    defer vm.deinit();
    const other = try addOther(&vm);
    {
        const before = vm.enter(other);
        defer vm.goBack(before);
        _ = try vm.evalFrom("var fail = () => { throw 1 }, call = f => f()", .{ .host = 7 });
    }
    _ = try vm.evalFrom("var fail = () => { throw 1 }", .{ .host = 3 });
    for ([_]struct { []const u8, js.Thrower }{
        .{ "other.fail()", .{ .realm = other.id, .host = 7 } },
        .{ "other.call(fail)", .{ .realm = 0, .host = 3 } },
        .{ "throw 1", .{ .realm = 0, .host = 5 } },
    }) |case| {
        try testing.expectError(error.JsException, vm.evalFrom(case[0], .{ .host = 5 }));
        try testing.expectEqual(case[1], vm.throwerOf(vm.thrown.?));
    }
    try testing.expectError(error.JsException, vm.eval("{ const { fail } = other; other = null; fail() }"));
    const id = other.id;
    other.is_held = false;
    vm.collect();
    try testing.expectEqual(null, vm.realms.items[id]);
    // Its number is that of another realm now.
    try testing.expectEqual(id, (try vm.newRealm()).id);
    try testing.expectEqual(js.Thrower{ .realm = 0 }, vm.throwerOf(.{ .number = 1 }));
}
