const std = @import("std");
const js = @import("../root.zig");

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;

const File = struct { []const u8, []const u8 };

/// An embedder whose modules are `files`. A name with a leading "late" is answered
/// only by `answer`.
const Site = struct {
    eng: js.Engine,
    files: []const File,
    arena: std.heap.ArenaAllocator,
    known: std.StringHashMapUnmanaged(*js.modules.Module) = .empty,
    late: std.ArrayListUnmanaged(*js.modules.Load) = .empty,
    loads: usize = 0,

    fn init(gpa: std.mem.Allocator, limits: js.Limits, files: []const File) !*Site {
        const site = try gpa.create(Site);
        errdefer gpa.destroy(site);
        site.* = .{ .eng = try .init(gpa, limits), .files = files, .arena = .init(gpa) };
        site.eng.setModuleLoader(.{ .ctx = site, .load = load, .meta = meta });
        return site;
    }

    fn deinit(self: *Site) void {
        const gpa = self.arena.child_allocator;
        self.arena.deinit();
        self.eng.deinit();
        gpa.destroy(self);
    }

    fn meta(ctx: *anyopaque, module: *js.modules.Module, object: *js.value.JsObject) js.Error!void {
        const self: *Site = @ptrCast(@alignCast(ctx));
        try object.set(self.eng.inner.heap.alloc(), "isMain", .{ .bool_val = module.id == 0 });
    }

    fn load(ctx: *anyopaque, request: *js.modules.Load) js.Error!void {
        const self: *Site = @ptrCast(@alignCast(ctx));
        self.loads += 1;
        if (std.mem.startsWith(u8, request.specifier, "late")) return try self.late.append(self.arena.allocator(), request);
        try self.answer(request);
    }

    fn answer(self: *Site, request: *js.modules.Load) js.Error!void {
        try self.eng.finishLoad(request, .{ .module = try self.find(request.specifier, request.type) });
    }

    fn find(self: *Site, name: []const u8, kind: ?[]const u8) js.Error!*js.modules.Module {
        if (self.known.get(name)) |known| return known;
        const text = for (self.files) |file| {
            if (std.mem.eql(u8, file[0], name)) break file[1];
        } else return self.eng.inner.throwJsError("TypeError", "No such module");
        const made = if (kind == null)
            try self.eng.makeModule(text, 0)
        else if (std.mem.eql(u8, kind.?, "json"))
            try self.eng.makeJsonModule(text, 0)
        else
            try self.eng.makeTextModule(text, 0);
        try self.known.put(self.arena.allocator(), try self.arena.allocator().dupe(u8, name), made);
        return made;
    }

    /// Load, link and run "main".
    fn run(self: *Site) !void {
        const main = try self.find("main", null);
        const loading = try self.eng.loadRequested(main);
        if (loading.state == .rejected) {
            self.eng.inner.thrown = loading.result;
            return error.JsException;
        }
        try self.eng.linkModule(main);
        const done = try self.eng.evaluateModule(main);
        done.handled = true;
        try self.eng.drainMicrotasks();
        if (done.state == .rejected) {
            self.eng.inner.thrown = done.result;
            return error.JsException;
        }
    }
};

fn expectOutput(expected: []const u8, files: []const File) !void {
    return expectOutputWithin(.{}, expected, files);
}

fn expectOutputWithin(limits: js.Limits, expected: []const u8, files: []const File) !void {
    const site: *Site = try .init(std.testing.allocator, limits, files);
    defer site.deinit();
    site.run() catch |err| {
        if (site.eng.inner.thrown) |thrown| if (thrown == .err) std.debug.print("{s}: {s}\n", .{ thrown.err.name, thrown.err.message });
        return err;
    };
    try expectEqualStrings(expected, site.eng.consoleOutput());
}

fn expectError(expected: []const u8, files: []const File) !void {
    const site: *Site = try .init(std.testing.allocator, .{}, files);
    defer site.deinit();
    try std.testing.expectError(error.JsException, site.run());
    try expectEqualStrings(expected, site.eng.inner.thrown.?.err.name);
}

fn expectEarlyError(source: []const u8) !void {
    var eng = try js.Engine.init(std.testing.allocator, .{});
    defer eng.deinit();
    std.testing.expectError(error.JsException, eng.makeModule(source, 0)) catch |err| {
        std.debug.print("accepted: {s}\n", .{source});
        return err;
    };
    try expectEqualStrings("SyntaxError", eng.inner.thrown.?.err.name);
}

test "imported variables follow the exporting module" {
    try expectOutput("1 1\n2 2\n3 3\nTypeError 3\nf 7", &.{
        .{
            "main",
            \\import { n, n as other, add, default as f } from "a";
            \\import seven from "b";
            \\console.log(n, other);
            \\add();
            \\console.log(n, other);
            \\(() => add())();
            \\console.log(n, other);
            \\try { n = 9; } catch (e) { console.log(e.name, n); }
            \\console.log(f.name, seven);
        },
        .{ "a", "export let n = 1; export function add() { n++; } export default function f() {}" },
        .{ "b", "export default 3 + 4;" },
    });
}

test "a module runs once, after what it imports" {
    try expectOutput("c\na\nb\nmain", &.{
        .{ "main", "import 'a'; import 'b'; import 'a'; console.log('main');" },
        .{ "a", "import 'c'; console.log('a');" },
        .{ "b", "import 'c'; import 'a'; console.log('b');" },
        .{ "c", "console.log('c');" },
    });
}

test "modules import each other in a cycle" {
    try expectOutput("ReferenceError\neven\ntrue", &.{
        .{ "main", "import { even } from 'a'; console.log(even(10));" },
        .{ "a", "import { odd } from 'b'; export function even(n) { return n === 0 || odd(n - 1); } export const late = 1; " },
        .{
            "b",
            \\import { even, late } from 'a';
            \\try { late; } catch (e) { console.log(e.name); }
            \\console.log(even.name);
            \\export function odd(n) { return n !== 0 && even(n - 1); }
        },
    });
}

test "exports pass through other modules" {
    try expectOutput("1 2 3 2\na,b,ns,renamed\nundefined", &.{
        .{
            "main",
            \\import { a, b, renamed, ns } from "hub";
            \\import * as all from "hub";
            \\console.log(a, b, renamed, ns.b);
            \\console.log(Object.keys(all).join());
            \\console.log(all.default);
        },
        .{ "hub", "export * from 'one'; export { b, c as renamed } from 'two'; export * as ns from 'two'; export * from 'hub';" },
        .{ "one", "export const a = 1; export default 8;" },
        .{ "two", "export const b = 2, c = 3;" },
    });
}

test "a default export does not pass through export *" {
    try expectError("SyntaxError", &.{
        .{ "main", "import d from 'hub';" },
        .{ "hub", "export * from 'one';" },
        .{ "one", "export default 1;" },
    });
}

test "a name from two modules is ambiguous, one variable by two ways is not" {
    const one: File = .{ "one", "export const x = 1; export const y = 2;" };
    const two: File = .{ "two", "export const x = 3; export { y } from 'one';" };
    const hub: File = .{ "hub", "export * from 'one'; export * from 'two';" };
    try expectOutput("2 y", &.{
        .{ "main", "import { y } from 'hub'; import * as all from 'hub'; console.log(y, Object.keys(all).join());" },
        hub,
        one,
        two,
    });
    try expectError("SyntaxError", &.{ .{ "main", "import { x } from 'hub';" }, hub, one, two });
    try expectError("SyntaxError", &.{.{ "main", "import { x } from 'main'; export { x } from 'main';" }});
}

test "a namespace object shows the variables and cannot be changed" {
    try expectOutput(
        \\ReferenceError
        \\false
        \\b,a Module null
        \\[object Module] false false true
        \\1 true true false
        \\5 5
        \\TypeError TypeError TypeError TypeError
        \\true true false
        \\TypeError
    , &.{
        .{
            "main",
            \\import * as ns from "main";
            \\try { ns.a; } catch (e) { console.log(e.name); }
            \\console.log(Reflect.deleteProperty(ns, "a"));
            \\export let a = 1;
            \\export { a as "b" };
            \\console.log(Reflect.ownKeys(ns).filter(k => typeof k === "string").reverse().join(), ns[Symbol.toStringTag], Object.getPrototypeOf(ns));
            \\console.log(Object.prototype.toString.call(ns), Object.isExtensible(ns), "c" in ns, "a" in ns);
            \\const d = Object.getOwnPropertyDescriptor(ns, "a");
            \\console.log(d.value, d.writable, d.enumerable, d.configurable);
            \\a = 5;
            \\console.log(ns.a, ns.b);
            \\const names = [() => { ns.a = 1; }, () => { ns.z = 1; }, () => { delete ns.a; }, () => Object.defineProperty(ns, "a", { value: 6 })];
            \\console.log(...names.map(f => { try { f(); return "none"; } catch (e) { return e.name; } }));
            \\console.log(Reflect.defineProperty(ns, "a", { value: 5 }), delete ns.z, Reflect.set(ns, "a", 5));
            \\try { Object.freeze(ns); } catch (e) { console.log(e.name); }
        },
    });
}

test "module code is strict, has no this and no globals of its own" {
    try expectOutput("undefined undefined\nReferenceError", &.{
        .{
            "main",
            \\var v = 1; let l = 2; function f() { return this; }
            \\console.log(this, f());
            \\try { missing = 1; } catch (e) { console.log(e.name); }
        },
    });
}

test "scripts do not see the variables of modules" {
    const site: *Site = try .init(std.testing.allocator, .{}, &.{.{ "main", "var v = 1; export let l = 2; function f() {}" }});
    defer site.deinit();
    try site.run();
    _ = try site.eng.eval("console.log(typeof v, typeof l, typeof f);");
    try expectEqualStrings("undefined undefined undefined", site.eng.consoleOutput());
}

test "early errors of modules" {
    for ([_][]const u8{
        "import { a } from 'a'; let a;",
        "import { a, a } from 'a';",
        "import { default } from 'a';",
        "import { eval } from 'a';",
        "import { 'a-b' } from 'a';",
        "export { missing };",
        "export { 'text' };",
        "export let a; export { a };",
        "export default 1; export default 2;",
        "let a; export { a as x, a as x };",
        "{ import 'a'; }",
        "function f() { export let a; }",
        "import 'a' with { type: 'json', 'type': 'json' };",
        "import 'a' with { type: 1 };",
        "export let a = 1, a = 2;",
        "var await;",
        "yield = 1;",
        "aw\\u0061it 0;",
        "with ({}) {}",
        "return;",
        "new.target;",
        "function f() { await 1; }",
        "export { a as '\\uD800' }; let a;",
        "function f() {} var f;",
        "new import('a');",
        "import.other;",
    }) |source| try expectEarlyError(source);

    var eng = try js.Engine.init(std.testing.allocator, .{});
    defer eng.deinit();
    for ([_][]const u8{ "import 'a';", "export let a;", "import.meta;", "() => import.meta;" }) |script| {
        try std.testing.expectError(error.InvalidSyntax, eng.eval(script));
    }
}

test "await at the top of modules keeps the order of the dependants" {
    try expectOutput("a1\nb\na2\nc\nmain 3", &.{
        .{ "main", "import { x } from 'a'; import 'b'; import 'c'; console.log('main', x);" },
        .{ "a", "console.log('a1'); export const x = await Promise.resolve(3); console.log('a2');" },
        .{ "b", "console.log('b');" },
        .{ "c", "import 'a'; console.log('c');" },
    });
    try expectOutput("0,1,2", &.{
        .{ "main", "const seen = []; for await (const n of [0, Promise.resolve(1), 2]) if (await /[0-9]/.test(n)) seen.push(n); console.log(seen.join());" },
    });
}

test "an error stops everything that depends on the module" {
    const site: *Site = try .init(std.testing.allocator, .{}, &.{
        .{ "main", "import 'a'; console.log('main');" },
        .{ "a", "import 'b'; await 0; console.log('a'); throw new RangeError('a');" },
        .{ "b", "console.log('b');" },
    });
    defer site.deinit();
    for (0..2) |_| {
        try std.testing.expectError(error.JsException, site.run());
        try expectEqualStrings("RangeError", site.eng.inner.thrown.?.err.name);
    }
    try expectEqualStrings("b\na", site.eng.consoleOutput());
}

test "import() gives the namespace, or the error" {
    try expectOutput("start\n1 true\nSyntaxError\nTypeError\nRangeError\nRangeError true\nboom", &.{
        .{
            "main",
            \\console.log("start");
            \\const one = await import("a"), two = await import("a");
            \\console.log(one.x, one === two);
            \\const failing = async (name) => { try { await import(name); } catch (e) { return e; } };
            \\console.log((await failing("broken")).name);
            \\console.log((await failing("missing")).name);
            \\const error = await failing("throws");
            \\console.log(error.name);
            \\console.log((await failing("throws")).name, error === await failing("throws"));
            \\console.log(await failing({ toString() { throw "boom"; } }));
        },
        .{ "a", "export const x = 1;" },
        .{ "broken", "let let;" },
        .{ "throws", "throw new RangeError();" },
    });
}

test "scripts can import()" {
    const site: *Site = try .init(std.testing.allocator, .{}, &.{.{ "a", "export default 4;" }});
    defer site.deinit();
    _ = try site.eng.eval("import('a').then(m => console.log(m.default));");
    try site.eng.drainMicrotasks();
    try expectEqualStrings("4", site.eng.consoleOutput());
}

test "import() without a loader is rejected" {
    var eng = try js.Engine.init(std.testing.allocator, .{});
    defer eng.deinit();
    _ = try eng.eval("import('a').catch(e => console.log(e.name));");
    try eng.drainMicrotasks();
    try expectEqualStrings("TypeError", eng.consoleOutput());
}

test "import attributes choose JSON and text modules" {
    const data: File = .{ "data", "{\"a\": [1, 2]}" };
    try expectOutput("2 default\ntrue\nTypeError TypeError TypeError", &.{
        .{
            "main",
            \\import data from "data" with { type: "json" };
            \\import * as ns from "data" with { "type": "json", };
            \\console.log(data.a[1], Object.keys(ns).join());
            \\console.log((await import("data", { with: { type: "json" } })).default === data);
            \\const failing = async (options) => { try { await import("data", options); } catch (e) { return e.name; } };
            \\console.log(await failing(1), await failing({ with: { type: 1 } }), await failing({ with: { other: "" } }));
        },
        data,
    });
    try expectOutput("13", &.{ .{ "main", "import text from 'data' with { type: 'text' }; console.log(text.length);" }, data });
    try expectError("SyntaxError", &.{ .{ "main", "import text from 'data' with { other: 'x' };" }, data });
    try expectError("SyntaxError", &.{ .{ "main", "import text from 'bad' with { type: 'json' };" }, .{ "bad", "{" } });
}

test "all import attributes are read before one is refused" {
    try expectOutput("true 2", &.{.{
        "main",
        \\const marker = {};
        \\let reads = 0;
        \\const failing = (attributes) => import("main", { with: attributes }).catch((e) => e);
        \\const thrown = await failing({ type: 1, get later() { throw marker; } });
        \\await failing({ get type() { reads++; }, get other() { reads++; return ""; } });
        \\console.log(thrown === marker, reads);
        ,
    }});
}

test "import.meta is one object for each module" {
    try expectOutput("true true null\nfalse", &.{
        .{ "main", "import 'a'; const get = () => import.meta; console.log(get() === import.meta, import.meta.isMain, Object.getPrototypeOf(import.meta));" ++ " import { meta } from 'a'; console.log(meta.isMain);" },
        .{ "a", "export const meta = import.meta;" },
    });
}

test "modules may arrive later and in any order" {
    const site: *Site = try .init(std.testing.allocator, .{}, &.{
        .{ "main", "import 'late1'; import { x } from 'late2'; console.log('main', x);" },
        .{ "late1", "import 'late2'; console.log('late1');" },
        .{ "late2", "export const x = 2; console.log('late2');" },
    });
    defer site.deinit();
    const main = try site.find("main", null);
    const loading = try site.eng.loadRequested(main);
    try expectEqual(2, site.late.items.len);
    try expectEqual(.pending, loading.state);
    try site.answer(site.late.items[1]);
    try expectEqual(.pending, loading.state);
    try site.answer(site.late.items[0]);
    try expectEqual(3, site.late.items.len);
    try site.answer(site.late.items[2]);
    try expectEqual(.fulfilled, loading.state);
    try site.run();
    try expectEqualStrings("late2\nlate1\nmain 2", site.eng.consoleOutput());
    try expectEqual(3, site.loads);
}

test "a module that failed to load can be asked for again" {
    const site: *Site = try .init(std.testing.allocator, .{}, &.{ .{ "main", "import 'late'; console.log('main');" }, .{ "late", "" } });
    defer site.deinit();
    const loading = try site.eng.loadRequested(try site.find("main", null));
    loading.handled = true;
    try site.eng.finishLoad(site.late.items[0], .{ .failed = .{ .number = 1 } });
    try expectEqual(.rejected, loading.state);
    try site.answer(site.late.items[0]);
    try expectEqual(.rejected, loading.state);
    const again = try site.eng.loadRequested(try site.find("main", null));
    try site.answer(site.late.items[1]);
    try expectEqual(.fulfilled, again.state);
}

test "a long chain of modules does not use up the stack" {
    const count = 3000;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const files = try a.alloc(File, count + 1);
    files[0] = .{ "main", "import { x } from 'm1'; console.log(x);" };
    for (1..count) |i| files[i] = .{
        try std.fmt.allocPrint(a, "m{d}", .{i}),
        try std.fmt.allocPrint(a, "export {{ x }} from 'm{d}';", .{i + 1}),
    };
    files[count] = .{ try std.fmt.allocPrint(a, "m{d}", .{count}), "await 0; export const x = 'end';" };
    try expectOutputWithin(.{ .max_instructions = 5_000_000 }, "end", files);
}

test "resolving exports is charged to the script" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Without a budget each step doubles the ways to the last module.
    const count = 40;
    const files = try a.alloc(File, 2 * count + 1);
    files[0] = .{ "main", "import { x } from 'a0';" };
    for (0..count) |i| {
        const text = try std.fmt.allocPrint(a, "export * from 'a{0d}'; export * from 'b{0d}';", .{(i + 1) % count});
        files[1 + 2 * i] = .{ try std.fmt.allocPrint(a, "a{d}", .{i}), text };
        files[2 + 2 * i] = .{ try std.fmt.allocPrint(a, "b{d}", .{i}), text };
    }
    try expectError("SyntaxError", files);
}

test "out of memory at any allocation leaves nothing behind" {
    const files = [_]File{
        .{ "main", "import * as ns from 'a'; import { x } from 'a'; import d from 'd' with { type: 'json' }; await 0; console.log(x, ns.x, d.k, (await import('b')).default);" },
        .{ "a", "export * from 'b'; export let x = 1;" },
        .{ "b", "import 'a'; export default 2;" },
        .{ "d", "{\"k\": 3}" },
    };
    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = fail_index });
        const site = Site.init(failing.allocator(), .{}, &files) catch |err| {
            try expectEqual(error.OutOfMemory, err);
            continue;
        };
        defer site.deinit();
        if (site.run()) {
            if (failing.has_induced_failure) continue;
            try expectEqualStrings("1 1 3 2", site.eng.consoleOutput());
            break;
        } else |err| try expectEqual(error.OutOfMemory, err);
    }
    try expect(fail_index > 10);
}

test "modules survive collections" {
    const site: *Site = try .init(std.testing.allocator, .{ .heap = .{ .stress = true } }, &.{
        .{
            "main",
            \\import { items, grow, default as f } from "a";
            \\import * as ns from "a";
            \\import data from "d" with { type: "json" };
            \\for (let i = 0; i < 50; i++) grow({ i });
            \\await 0;
            \\console.log(items.length, ns.items[49].i, f().i, data.k[1].v);
            \\const late = await import("late");
            \\console.log(late.x.y, (await import("late")) === late, import.meta === f.meta());
            \\try { await import("bad"); } catch (e) { console.log(e.what); }
            \\try { await import("bad"); } catch (e) { console.log(e.what); }
        },
        .{
            "a",
            \\export let items = [];
            \\export function grow(x) { items = [...items, x]; }
            \\export default () => items[7];
            \\import { default as self } from "a";
            \\const meta = import.meta;
            \\self.meta = () => meta;
            \\await new Promise((r) => { for (let i = 0; i < 20; i++) ({ i }); r(); });
        },
        .{ "d", "{\"k\": [1, {\"v\": \"deep\"}]}" },
        .{ "late", "import { z } from 'late2'; export const x = { y: 'y' + z() };" },
        .{ "late2", "for (let i = 0; i < 20; i++) [i]; export const z = () => 'z';" },
        .{ "bad", "await 0; throw { what: 'thrown' + 1 };" },
    });
    defer site.deinit();
    try site.run();
    const vm = &site.eng.inner;
    // Nothing but the engine knows of the request now.
    var answered: usize = 0;
    while (answered < site.late.items.len) : (answered += 1) {
        try expectEqual(1, vm.realm.modules.loads.items.len);
        _ = try vm.eval("for (let i = 0; i < 50; i++) ({ i })");
        try site.answer(site.late.items[answered]);
        try site.eng.drainMicrotasks();
    }
    try expectEqual(0, vm.realm.modules.loads.items.len);
    try expect(answered >= 2);
    try expect(vm.heap.collections > 100);
    try expectEqualStrings("50 49 7 deep\nyz true false\nthrown1\nthrown1", site.eng.consoleOutput());
}

test "the code of a module is freed when it has run" {
    const site: *Site = try .init(std.testing.allocator, .{ .heap = .{ .stress = true } }, &.{
        .{ "main", "import { n } from 'a'; console.log(n);" },
        .{ "a", "export const n = [1, 2].map((x) => x + 1)[1];" },
    });
    defer site.deinit();
    try site.run();
    const vm = &site.eng.inner;
    _ = try vm.eval("for (let i = 0; i < 5; i++) ({ i })");
    for ([_][]const u8{ "main", "a" }) |name| {
        const module = try site.find(name, null);
        try expectEqual(null, module.waitingCode());
        // Other code can have the number since.
        const chunks = vm.chunks.items;
        try expect(module.chunk.? >= chunks.len or chunks[module.chunk.?].module != module);
    }
    try expectEqualStrings("3", site.eng.consoleOutput());
}

test "a module stays linked when one after it cannot be linked" {
    const site: *Site = try .init(std.testing.allocator, .{}, &.{
        .{ "main", "import 'good'; import 'bad';" },
        .{ "good", "import { x } from 'leaf'; import 'round'; export function read() { return x; }" },
        .{ "round", "import { read } from 'good'; import { x as y } from 'leaf'; export const again = () => read() + y;" },
        .{ "leaf", "export let x = 7;" },
        .{ "bad", "import { missing } from 'leaf';" },
    });
    defer site.deinit();
    try std.testing.expectError(error.JsException, site.run());
    try expectEqualStrings("SyntaxError", site.eng.inner.thrown.?.err.name);
    _ = try site.eng.eval("Promise.all([import('good'), import('round')]).then(([g, r]) => console.log(g.read(), r.again()), (e) => console.log(e.name));");
    try site.eng.drainMicrotasks();
    try expectEqualStrings("7 14", site.eng.consoleOutput());
}

/// The state of what `evaluateModule` returns for each name, after all jobs.
fn expectRejected(site: *Site, names: []const []const u8) !void {
    for (names) |name| {
        const module = try site.find(name, null);
        _ = try site.eng.loadRequested(module);
        try site.eng.linkModule(module);
        const done = try site.eng.evaluateModule(module);
        done.handled = true;
        try site.eng.drainMicrotasks();
        try expectEqual(.rejected, done.state);
        try std.testing.expect(std.mem.indexOf(u8, done.result.err.message, "InstructionLimitExceeded") != null);
    }
}

test "a module that a limit stopped has failed for good" {
    const forever = "for (;;) {}";
    // It ends at once, after an `await`, in a module that waited, and in one that waited for another.
    const cases = [_][4]File{
        .{ .{ "main", forever }, .{ "a", "" }, .{ "b", "import 'main';" }, .{ "c", "import 'b';" } },
        .{ .{ "main", "await null; " ++ forever }, .{ "a", "" }, .{ "b", "import 'main';" }, .{ "c", "import 'b';" } },
        .{ .{ "main", "import 'a'; " ++ forever }, .{ "a", "await null;" }, .{ "b", "import 'main';" }, .{ "c", "import 'b';" } },
        .{ .{ "main", "import 'b'; " }, .{ "a", "await null;" }, .{ "b", "import 'a'; await null; " ++ forever }, .{ "c", "import 'main';" } },
    };
    for (&cases) |*files| {
        const site: *Site = try .init(std.testing.allocator, .{ .max_instructions = 20_000 }, files);
        defer site.deinit();
        try std.testing.expectError(error.InstructionLimitExceeded, site.run());
        site.eng.resetInstructionCount();
        try expectRejected(site, &.{ "main", "b", "c", "main" });
    }
}

test "names of a namespace that are array indices come first, as in Chrome" {
    // ECMA-262 has them among the others, in the order of their characters.
    try expectOutput("2,10,01,a,b 2,10,01,a,b 2,10,01,a,b", &.{
        .{
            "main",
            \\import * as ns from "a";
            \\const seen = [];
            \\for (const key in ns) seen.push(key);
            \\console.log(Object.keys(ns).join(), Reflect.ownKeys(ns).slice(0, 5).join(), seen.join());
        },
        .{ "a", "const v = 1; export { v as '10', v as b, v as '01', v as '2', v as a };" },
    });
}

test "a property called await is divided" {
    const source = "const o = { await: 8 }, g = 2; console.log(o?.await / 2 / g, o.await / 2);";
    var eng = try js.Engine.init(std.testing.allocator, .{});
    defer eng.deinit();
    try expect(if (eng.makeModule(source, 0)) |_| true else |_| false);
    try expectOutput("2 4", &.{.{ "main", source }});
}

fn stateOf(site: *Site, name: []const u8) !@TypeOf((js.value.JsPromise{}).state) {
    const done = try site.eng.evaluateModule(site.known.get(name).?);
    done.handled = true;
    return done.state;
}

test "a limit ends the modules that it kept from running, not those that have finished" {
    const site: *Site = try .init(std.testing.allocator, .{ .max_instructions = 20_000 }, &.{
        .{ "main", "import 'middle'; import 'sibling'; import 'loops'; import 'after'; import 'top';" },
        .{ "leaf", "await null;" },
        .{ "middle", "import 'leaf';" },
        .{ "sibling", "import 'leaf'; await null; await null;" },
        .{ "loops", "import 'middle'; for (;;) {}" },
        .{ "after", "import 'leaf';" },
        .{ "last", "import 'after'; await null;" },
        .{ "top", "import 'last';" },
    });
    defer site.deinit();
    try std.testing.expectError(error.InstructionLimitExceeded, site.run());
    site.eng.resetInstructionCount();
    try site.eng.drainMicrotasks();
    for ([_][]const u8{ "leaf", "middle" }) |name| try expectEqual(.fulfilled, try stateOf(site, name));
    for ([_][]const u8{ "main", "loops", "sibling", "after", "last", "top" }) |name| try expectEqual(.rejected, try stateOf(site, name));
}

/// None of these waits for anything but a job.
const waiting_files = [_]File{
    .{ "main", "import 'a'; import 'b'; import 'c'; import 'e'; await null;" },
    .{ "leaf", "await null; await null;" },
    .{ "a", "import 'leaf'; await null; await null;" },
    .{ "b", "import 'leaf'; import 'round'; export let b = 1;" },
    .{ "round", "import { b } from 'b'; import 'a'; b;" },
    .{ "c", "import 'b'; for (let i = 0; i < 20; i++) ;" },
    .{ "e", "import 'c'; import 'fails';" },
    .{ "fails", "import 'leaf'; throw 1;" },
};

/// After an error of `run` that is not an exception, all modules have ended.
fn expectNoneWaits(site: *Site) !void {
    site.eng.resetInstructionCount();
    try site.eng.drainMicrotasks();
    for (site.eng.inner.realm.modules.all.items) |module| {
        errdefer std.debug.print("module {d}: {t}, wait {?d}, pending {d}\n", .{ module.id, module.status, module.wait, module.pending });
        try expect(module.wait == null);
        if (module.promise) |promise| try expect(promise.state != .pending);
    }
}

test "a module catches at once what its await throws" {
    try expectOutput("caught\nafter\nlater", &.{.{
        "main",
        \\const p = Promise.resolve(1);
        \\Object.defineProperty(p, "constructor", { get() { throw 1; } });
        \\Promise.resolve().then(() => console.log("later"));
        \\try { await p; } catch { console.log("caught"); }
        \\console.log("after");
    }});
}

test "no limit leaves a module waiting" {
    var stops: [2]usize = @splat(0);
    for (0..2) |kind| for (0..2000) |limit| {
        const site: *Site = try .init(std.testing.allocator, .{}, &waiting_files);
        defer site.deinit();
        const main = try site.find("main", null);
        _ = try site.eng.loadRequested(main);
        try site.eng.linkModule(main);
        site.eng.resetInstructionCount();
        const field = if (kind == 0) &site.eng.inner.limits.max_instructions else &site.eng.inner.limits.max_microtasks;
        const usual = field.*;
        field.* = limit;
        const result = if (site.eng.evaluateModule(main)) |done| result: {
            done.handled = true;
            break :result site.eng.drainMicrotasks();
        } else |err| err;
        field.* = usual;
        if (result) |_| break else |err| try expect(err != error.JsException);
        stops[kind] += 1;
        errdefer std.debug.print("limit {d} of kind {d}\n", .{ limit, kind });
        try expectNoneWaits(site);
    } else return error.NeverFinished;
    errdefer std.debug.print("stopped {any} times\n", .{stops});
    try expect(stops[0] > 10 and stops[1] > 0);
}

test "a module that awaits one that a limit stopped ends too" {
    const site: *Site = try .init(std.testing.allocator, .{}, &.{ .{ "endless", "await null; for (;;) ;" }, .{ "main", "await endless;" } });
    defer site.deinit();
    for ([_][]const u8{ "endless", "main" }) |name| {
        const module = try site.find(name, null);
        _ = try site.eng.loadRequested(module);
        try site.eng.linkModule(module);
        const done = try site.eng.evaluateModule(module);
        try site.eng.setGlobal(name, .{ .promise = done });
    }
    try std.testing.expectError(error.InstructionLimitExceeded, site.eng.drainMicrotasks());
    try expectNoneWaits(site);
}

test "running out of memory leaves no module waiting" {
    var files = waiting_files;
    files[2][1] = "import 'leaf'; await null; const kept = []; for (let i = 0; i < 10; i++) kept.push(Array(2000).fill(i)); await null;";
    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{});
        const site: *Site = try .init(failing.allocator(), .{}, &files);
        defer site.deinit();
        const main = try site.find("main", null);
        _ = try site.eng.loadRequested(main);
        try site.eng.linkModule(main);
        failing.fail_index = failing.alloc_index + fail_index;
        failing.resize_fail_index = failing.resize_index + fail_index;
        const result = if (site.eng.evaluateModule(main)) |done| result: {
            done.handled = true;
            break :result site.eng.drainMicrotasks();
        } else |err| err;
        failing.fail_index = std.math.maxInt(usize);
        failing.resize_fail_index = std.math.maxInt(usize);
        if (result) |_| {} else |err| try expectEqual(error.OutOfMemory, err);
        try expectNoneWaits(site);
        if (!failing.has_induced_failure) break;
    }
    try expect(fail_index > 5);
}
