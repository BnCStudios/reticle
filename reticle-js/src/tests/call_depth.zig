//! How deep script can call itself, and what happens then.

const std = @import("std");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const testing = std.testing;
const Vm = vm_mod.Vm;

/// More than the scripts here need.
const enough: vm_mod.Limits = .{ .max_instructions = 20_000_000 };

fn expectText(vm: *Vm, expected: []const u8, source: []const u8) !void {
    errdefer std.debug.print("{s}\n", .{source});
    const got = vm.eval(source) catch |err| {
        if (vm.thrown) |thrown| if (thrown == .err) std.debug.print("{s}: {s}\n", .{ thrown.err.name, thrown.err.message });
        return err;
    };
    try testing.expectEqualStrings(expected, (try vm.valueToString(got)).bytes);
    try testing.expectEqual(0, vm.stack.items.len);
    try testing.expectEqual(0, vm.call_depth);
    try testing.expectEqual(null, vm.frames);
    vm.resetInstructionCount();
}

test "script can call itself thousands of times deep" {
    var vm = try Vm.init(testing.allocator, enough);
    defer vm.deinit();
    for ([_][2][]const u8{
        .{ "function sum(n) { return n ? n + sum(n - 1) : 0; } sum(9000)", "40504500" },
        .{ "function even(n) { return n === 0 || odd(n - 1); } function odd(n) { return n !== 0 && even(n - 1); } even(5001)", "false" },
        .{ "const o = { down(n) { return n ? this.down(n - 1) + this.one : 0; }, one: 1 }; o.down(5000)", "5000" },
        .{ "function Node(n) { this.n = n; if (n) this.next = new Node(n - 1); } var l = new Node(5000), c = 0; for (; l; l = l.next) c += l.n; c", "12502500" },
        .{ "class A { constructor(n) { this.n = n; } } class B extends A { constructor(n) { super(n); this.next = n ? new B(n - 1) : null; } } l = new B(5000); c = 0; for (; l; l = l.next) c++; c", "5001" },
        .{ "function spread(a, b) { return a ? spread(...[a - 1, b + 1]) : b; } spread(5000, 0)", "5000" },
        .{ "function closes(n) { const kept = () => n; return n ? closes(n - 1) + kept() - n : kept(); } closes(5000)", "0" },
        .{ "function many(n) { return n ? many(n - 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, n) : arguments.length; } many(5000)", "19" },
        .{ "function thrower(n) { if (!n) throw new Error('end'); try { thrower(n - 1); } finally { c++; } } c = 0; try { thrower(5000); } catch (e) { e.message + c; }", "end5000" },
    }) |case| try expectText(&vm, case[1], case[0]);
}

test "what calls itself without end gets an error that it can catch" {
    var vm = try Vm.init(testing.allocator, enough);
    defer vm.deinit();
    try expectText(&vm, "RangeError: Maximum call stack size exceeded,true",
        \\var depth = 0;
        \\function deep() { depth++; deep(); }
        \\const first = (() => { try { deep(); } catch (e) { return String(e); } })();
        \\[first, depth > 5000].join()
    );
    // It is as deep the next time, and the code around the error goes on.
    try expectText(&vm, "same", "const was = depth; depth = 0; try { deep(); } catch (e) {} Math.abs(depth - was) < 3 ? 'same' : depth + ' and ' + was");
    try expectText(&vm, "9000", "function count(n) { return n ? 1 + count(n - 1) : 0; } count(9000)");
    // Variables of a call count too.
    try expectText(&vm, "RangeError", "function wide() { let x1 = 1, x2 = 2; return wide(...Array(500).fill(x1 + x2)); } try { wide(); } catch (e) { e.name; }");
}

/// What goes on calling itself through native code.
const through_native = [_][]const u8{
    "function f() { [1, 2].sort(f); return 0; } f();",
    "function f() { [1].map(f); } f();",
    "function f() { [1].reduce(f, 0); } f();",
    "function f() { 'x'.replace('x', f); } f();",
    "function f() { 'xy'.replace(/x(y)/g, f); } f();",
    "function f() { f.call(null); } f();",
    "function f() { f.apply(null, [1]); } f();",
    "function f() { Reflect.apply(f, null, []); } f();",
    "var b = f.bind(null, 1); function f() { b(); } f();",
    "var o = { get x() { return this.x; } }; o.x;",
    "var o = { set x(v) { this.x = v; } }; o.x = 1;",
    "var o = { toString() { return '' + this; } }; '' + o;",
    "var o = { [Symbol.toPrimitive]() { return +this; } }; +o;",
    "var p = new Proxy({}, { get(t, k, r) { return r[k]; } }); p.x;",
    "var p = new Proxy({}, { has() { return 'x' in p; } }); 'x' in p;",
    "var p = new Proxy(function () {}, { apply() { return p(); } }); p();",
    "function F() { Reflect.construct(F, []); } new F();",
    "class A { x = new A(); } new A();",
    "class A { constructor() { new B(); } } class B extends A {} new B();",
    "class A { static [Symbol.hasInstance]() { return 1 instanceof A; } } 1 instanceof A;",
    "var o = { [Symbol.iterator]() { return [...o]; } }; [...o];",
    "function* g() { yield* g(); } g().next();",
    "function* g() { for (const x of g()) yield x; } [...g()];",
    "function f() { JSON.parse('[1]', f); } f();",
    "var o = { toJSON() { return JSON.stringify(o); } }; JSON.stringify(o);",
    "function f() { new Map([[1, 1]]).forEach(f); } f();",
    "function f() { new Promise(f); } f(); throw new RangeError('the promises got it');",
    "function f() { eval('f()'); } f();",
    "function f(a = f()) {} f();",
    "let a = []; for (let i = 0; i < 20000; i++) a = [a]; String(a);",
    // What the innermost call does takes the most that it can.
    "function f() { try { f.call(); } catch (e) { new Function('return ' + '['.repeat(100) + ']'.repeat(100))(); eval('eval(\\'(((((((((1)))))))))\\')'); throw e; } } f();",
};

fn runThroughNative(failed: *?anyerror) void {
    failed.* = if (tryThroughNative()) |_| null else |err| err;
}

fn tryThroughNative() !void {
    for (through_native) |source| {
        errdefer std.debug.print("{s}\n", .{source});
        var vm = try Vm.init(testing.allocator, enough);
        defer vm.deinit();
        vm.realm.code_policy = .always;
        try testing.expectError(error.JsException, vm.eval(source));
        try testing.expectEqualStrings("RangeError", vm.thrown.?.err.name);
        vm.thrown = null;
        vm.resetInstructionCount();
        try expectText(&vm, "3", "1 + 2");
    }
}

test "calls through native code end before the native stack does" {
    // With what the built-ins need above the last call.
    var failed: ?anyerror = null;
    const thread = try std.Thread.spawn(.{ .stack_size = (vm_mod.Limits{}).max_native_stack + (2 << 20) }, runThroughNative, .{&failed});
    thread.join();
    if (failed) |err| return err;
}

test "calls through native code go as deep as pages need" {
    var vm = try Vm.init(testing.allocator, enough);
    defer vm.deinit();
    try expectText(&vm, "true",
        \\function measure(name, start) { let n = 0; try { start(() => n++); } catch (e) {} if (n < 35) throw name + n; }
        \\measure('map', tell => { (function f() { tell(); [1].map(f); })(); });
        \\measure('sort', tell => { (function f() { tell(); [1, 2].sort(f); return 0; })(); });
        \\measure('replace', tell => { (function f() { tell(); 'x'.replace(/x/, f); })(); });
        \\measure('call', tell => { (function f() { tell(); f.call(null); })(); });
        \\measure('getter', tell => { ({ get x() { tell(); return this.x; } }).x; });
        \\measure('proxy', tell => { const p = new Proxy({}, { get(t, k, r) { tell(); return r[k]; } }); p.x; });
        \\measure('generator', tell => { (function* g() { tell(); yield* g(); })().next(); });
        \\true
    );
}

/// Calls itself as deep as it can through native code, and leaves how deep that was in `n`.
const deepest = "var n = 0; function f() { n++; f.call(); } try { f(); } catch (e) { if (!(e instanceof RangeError)) throw e; }";

/// One of the threads that run the same `Vm` in turn.
const Turn = struct {
    vm: *Vm,
    levels: f64 = 0,
    failure: ?anyerror = null,
    thread: std.Thread.Id = undefined,
    /// What the other thread does while a call waits.
    inside: ?*Turn = null,

    fn run(self: *Turn) std.Io.Cancelable!void {
        self.thread = std.Thread.getCurrentId();
        self.levels = self.measure() catch |err| {
            self.failure = err;
            return;
        };
    }

    fn measure(self: *Turn) !f64 {
        if (self.inside != null) {
            try self.vm.defineHostFn("wait", self, wait);
            _ = try self.vm.eval("let left = 20; (function down() { if (left--) down.call(); else wait(); })();");
        }
        _ = try self.vm.eval(deepest);
        return (try self.vm.eval("n")).number;
    }

    fn wait(_: *anyopaque, ctx: ?*anyopaque, _: value.Value, _: []const value.Value) anyerror!value.Value {
        const self: *Turn = @ptrCast(@alignCast(ctx.?));
        try onThreadOfAGroup(self.inside.?);
        return .undefined;
    }
};

/// Like the workers of the server.
fn onThreadOfAGroup(turn: *Turn) !void {
    var group: std.Io.Group = .init;
    try group.concurrent(testing.io, Turn.run, .{turn});
    try group.await(testing.io);
    if (turn.failure) |err| return err;
}

test "one virtual machine goes as deep on each thread that runs it" {
    var vm = try Vm.init(testing.allocator, enough);
    defer vm.deinit();
    var levels: [4]f64 = undefined;
    var last: ?std.Thread.Id = null;
    for (&levels, 0..) |*found, i| {
        var turn: Turn = .{ .vm = &vm };
        // The group can take the same thread again, which is still there meanwhile.
        if (i % 2 == 0) try onThreadOfAGroup(&turn) else {
            const thread = try std.Thread.spawn(.{}, Turn.run, .{&turn});
            thread.join();
            if (turn.failure) |err| return err;
        }
        try testing.expect(last != turn.thread);
        last = turn.thread;
        found.* = turn.levels;
        vm.resetInstructionCount();
    }
    for (levels) |found| try testing.expectEqual(levels[0], found);
    try testing.expect(levels[0] > 30);
}

test "another thread has a stack of its own while a call waits" {
    var vm = try Vm.init(testing.allocator, enough);
    defer vm.deinit();
    var inner: Turn = .{ .vm = &vm };
    var outer: Turn = .{ .vm = &vm, .inside = &inner };
    try onThreadOfAGroup(&outer);
    try testing.expect(inner.levels > 30 and outer.levels > 30);
}

/// Takes `bytes` of the stack for real.
noinline fn take(bytes: usize) usize {
    var some: [16 << 10]u8 = undefined;
    const written: *volatile [some.len]u8 = &some;
    written[bytes % some.len] = 1;
    const rest = if (bytes > some.len) take(bytes - some.len) else 0;
    return rest + written[bytes % some.len];
}

test "threads of a group have the stack that calls and the engine need" {
    const Task = struct {
        fn run(result: *usize) std.Io.Cancelable!void {
            result.* = take(14 << 20);
        }
    };
    var group: std.Io.Group = .init;
    var results: [3]usize = @splat(0);
    for (&results) |*result| try group.concurrent(testing.io, Task.run, .{result});
    try group.await(testing.io);
    for (results) |result| try testing.expect(result > 800);
}

test "async functions and generators that call themselves too deep reject" {
    var vm = try Vm.init(testing.allocator, enough);
    defer vm.deinit();
    _ = try vm.eval(
        \\var said = [];
        \\async function deep(n) { await deep(n + 1); }
        \\deep(0).catch(e => said.push('async ' + e.name));
        \\async function walk(n) { if (n) { await null; return 1 + await walk(n - 1); } return 0; }
        \\walk(1000).then(n => said.push(n));
        \\async function* gen(n) { yield* gen(n + 1); }
        \\gen(0).next().catch(e => said.push('generator ' + e.name));
    );
    try vm.drainMicrotasks();
    try expectText(&vm, "async RangeError,1000,generator RangeError", "said.sort((a, b) => typeof a > typeof b ? 1 : a > b ? 1 : -1); ['async RangeError', 1000, 'generator RangeError'].filter(x => said.includes(x)).join()");
}

test "a collection while thousands of calls run keeps what they have" {
    var vm = try Vm.init(testing.allocator, enough);
    defer vm.deinit();
    try expectText(&vm, "4501500",
        \\function f(n) { const own = { n }, list = [n]; if (n % 500 === 0) for (let i = 0; i < 20000; i++) ({ i }); return n ? f(n - 1) + own.n + list[0] - n : 0; }
        \\f(3000)
    );
}

test "the room of calls that are over is freed in a collection" {
    var vm = try Vm.init(testing.allocator, enough);
    defer vm.deinit();
    _ = try vm.eval("function f(n) { return n && f(n - 1); } f(5000)");
    try testing.expect(vm.call_room.free.items.len >= 5000);
    vm.collect();
    try testing.expectEqual(0, vm.call_room.free.items.len);
    try testing.expectEqual(0, vm.call_room.made);
}

fn deepWithLittleMemory(allocator: std.mem.Allocator) !void {
    var vm = try Vm.init(allocator, enough);
    defer vm.deinit();
    _ = try vm.eval("class A { constructor(n) { try { this.next = n && new A(n - 1); } finally { this.n = n; } } } new A(30).n");
}

test "deep calls survive every failed allocation" {
    try testing.checkAllAllocationFailures(testing.allocator, deepWithLittleMemory, .{});
}
