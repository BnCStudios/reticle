//! A script error and an engine failure during event dispatch have different results: the page
//! keeps going after the first, and the caller gets an error for the second.

const std = @import("std");
const engine_mod = @import("engine");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

const page_url = "https://form.example/page";

const form_html =
    \\<!doctype html><html><body><p id="out"></p>
    \\<form id="f" action="/next" method="get"><input id="q" name="q" value="1"><button id="go">Go</button></form>
;

fn openPage(allocator: std.mem.Allocator, limits: engine_mod.EngineLimits, comptime script: []const u8) !BrowserEngine {
    var few = limits;
    // Many of these scripts are endless.
    few.js.max_instructions = 500_000;
    var engine = try BrowserEngine.init(allocator, .{ .viewport_width = 320, .viewport_height = 240, .limits = few });
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, form_html ++ "<script>var f = document.getElementById('f'); var go = document.getElementById('go');" ++
        " var log = '', keep = []; function on(el, type, fn) { el.addEventListener(type, fn); }" ++ script ++ "</script></body></html>");
    return engine;
}

fn clickGo(engine: *BrowserEngine) !engine_mod.ClickResult {
    const r = (try engine.elementRectById("go")).?;
    return engine.click(r.x + r.w / 2, r.y + r.h / 2);
}

fn expectJs(engine: *BrowserEngine, expression: []const u8, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, (try engine.evalJs(expression)).string.bytes);
}

fn consoleHas(engine: *const BrowserEngine, text: []const u8) bool {
    const ring = engine.state.console;
    for (0..ring.len()) |i| {
        const entry = ring.get(i).?;
        if (entry.level == .err and std.mem.indexOf(u8, entry.message, text) != null) return true;
    }
    return false;
}

fn expectNotSubmitted(engine: *const BrowserEngine) !void {
    try testing.expect(engine.state.last_submission == null);
    try testing.expectEqualStrings(page_url, engine.currentUrl());
}

/// Clicks the submit button and expects the dispatch to fail with `expected`.
fn expectClickFails(limits: engine_mod.EngineLimits, comptime script: []const u8, expected: anyerror) !void {
    var engine = try openPage(testing.allocator, limits, script);
    defer engine.deinit();
    try testing.expectError(expected, clickGo(&engine));
    try expectNotSubmitted(&engine);
}

test "a full script heap stops input with an error instead of submitting a form the page cancels" {
    var engine = try openPage(testing.allocator, .{ .js = .{ .heap = .{ .max_heap_objects = 3000 } } },
        \\var moves = []; on(document, 'mousemove', function(ev) { moves.push(ev); });
        \\on(f, 'submit', function(ev) { ev.preventDefault(); });
    );
    defer engine.deinit();
    try testing.expect((try clickGo(&engine)).clicked);
    try expectNotSubmitted(&engine);

    var failure: ?anyerror = null;
    for (0..4000) |i| {
        const x: f32 = @floatFromInt(i % 300);
        _ = engine.dispatchMouseInput(.{ .kind = .moved, .x = x, .y = 5 }, .human) catch |err| {
            failure = err;
            break;
        };
    }
    const clicked = clickGo(&engine);
    try expectNotSubmitted(&engine);
    try testing.expectEqual(@as(?anyerror, error.HeapLimitExceeded), failure);
    try testing.expectError(error.HeapLimitExceeded, clicked);
}

/// Fails one allocation and no later ones, so that nothing after it reports the failure again.
const OneFailure = struct {
    child: std.mem.Allocator,
    left: ?usize = null,
    failed: bool = false,

    fn allocator(self: *OneFailure) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *OneFailure = @ptrCast(@alignCast(ctx));
        if (self.left) |left| {
            self.left = if (left == 0) null else left - 1;
            if (left == 0) {
                self.failed = true;
                return null;
            }
        }
        return self.child.rawAlloc(len, alignment, ret_addr);
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, len: usize, ret_addr: usize) bool {
        const self: *OneFailure = @ptrCast(@alignCast(ctx));
        return self.child.rawResize(memory, alignment, len, ret_addr);
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, len: usize, ret_addr: usize) ?[*]u8 {
        const self: *OneFailure = @ptrCast(@alignCast(ctx));
        return self.child.rawRemap(memory, alignment, len, ret_addr);
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *OneFailure = @ptrCast(@alignCast(ctx));
        self.child.rawFree(memory, alignment, ret_addr);
    }
};

test "no single allocation failure lets a cancelled submission through" {
    var fail_at: usize = 0;
    while (true) : (fail_at += 1) {
        var failing = OneFailure{ .child = testing.allocator };
        {
            var engine = try openPage(failing.allocator(), .{},
                \\on(f, 'submit', function(ev) {
                \\  var kept = []; for (var i = 0; i < 40; i++) kept.push({ text: 'item number ' + i, ev: ev });
                \\  ev.preventDefault();
                \\});
            );
            defer engine.deinit();
            failing.left = fail_at;
            if (clickGo(&engine)) |result| {
                try testing.expect(result.clicked and !result.submitted);
            } else |err| try testing.expectEqual(error.OutOfMemory, err);
            try expectNotSubmitted(&engine);
        }
        if (!failing.failed) break;
    }
    try testing.expect(fail_at > 20);
}

test "an exception stays with its listener: it is logged, the others run, and the default action follows" {
    var engine = try openPage(testing.allocator, .{},
        \\on(f, 'submit', function() { log += 'a'; throw new TypeError('first'); });
        \\on(f, 'submit', function() { log += 'b'; queueMicrotask(function() { log += 'c'; }); });
        \\on(document, 'submit', function(ev) { log += 'd' + ev.defaultPrevented; });
    );
    defer engine.deinit();
    const result = try clickGo(&engine);
    try testing.expect(result.submitted);
    try testing.expect(engine.state.last_submission != null);
    try testing.expect(consoleHas(&engine, "script error: TypeError: first"));
    try expectJs(&engine, "log", "abcdfalse");
}

test "a cancellation before the exception counts" {
    var engine = try openPage(testing.allocator, .{}, "on(f, 'submit', function(ev) { ev.preventDefault(); throw 'late'; });");
    defer engine.deinit();
    try testing.expect((try clickGo(&engine)).clicked);
    try expectNotSubmitted(&engine);
    try testing.expect(consoleHas(&engine, "script error: late"));
}

test "a listener that calls itself too deep throws an error like any other" {
    var engine = try openPage(testing.allocator, .{ .js = .{ .max_instructions = 5_000_000 } }, "function deep() { return deep() + 1; } on(f, 'submit', deep); on(f, 'submit', function(ev) { ev.preventDefault(); log += 'next'; });");
    defer engine.deinit();
    try testing.expect((try clickGo(&engine)).clicked);
    try testing.expect(consoleHas(&engine, "script error: RangeError: Maximum call stack size exceeded"));
    try expectJs(&engine, "log", "next");
}

test "limits reached in a listener stop the submission and name themselves" {
    try expectClickFails(.{}, "on(f, 'submit', function(ev) { while (true) {} });", error.InstructionLimitExceeded);
    try expectClickFails(.{ .js = .{ .heap = .{ .max_heap_objects = 9000 } } }, "on(f, 'submit', function(ev) { var a = []; while (true) a.push({}); });", error.HeapLimitExceeded);
    try expectClickFails(.{}, "function again() { queueMicrotask(again); } on(f, 'submit', again);", error.InstructionLimitExceeded);
    try expectClickFails(.{}, "function again() { queueMicrotask(again); f.dispatchEvent(new Event('x')); } on(f, 'x', function() {}); on(f, 'submit', again);", error.InstructionLimitExceeded);
}

test "a microtask that dispatches an event runs once" {
    var engine = try openPage(testing.allocator, .{},
        \\on(f, 'x', function() { log += 'x'; queueMicrotask(function() { log += 'm'; }); });
        \\queueMicrotask(function() { log += 'a'; f.dispatchEvent(new Event('x')); log += 'b'; });
        \\queueMicrotask(function() { log += 'c'; });
    );
    defer engine.deinit();
    try expectJs(&engine, "log", "axbcm");
}

test "later listeners do not run after an engine failure" {
    var engine = try openPage(testing.allocator, .{},
        \\on(go, 'click', function() { while (true) {} }); on(go, 'click', function() { log += 'second'; });
        \\on(document, 'click', function() { log += 'outer'; });
    );
    defer engine.deinit();
    try testing.expectError(error.InstructionLimitExceeded, clickGo(&engine));
    try expectNotSubmitted(&engine);
    try expectJs(&engine, "log", "");
}

test "a page cannot catch or ignore an engine failure of a nested dispatch or document change" {
    const cancel = "on(f, 'submit', function(ev) { ";
    // A full document.
    try expectClickFails(.{ .dom = .{ .max_nodes = 60 } }, cancel ++ "try { while (true) keep.push(document.createElement('p')); } catch (e) {} });", error.NodeLimitExceeded);
    try expectClickFails(.{ .dom = .{ .max_attrs_per_node = 4 } }, cancel ++ "try { for (var i = 0; i < 9; i++) f.setAttribute('a' + i, ''); } catch (e) {} });", error.AttrLimitExceeded);
    // Listeners that call each other without end.
    try expectClickFails(.{}, "on(f, 'again', function() { try { f.dispatchEvent(new Event('again')); } catch (e) {} });" ++
        cancel ++ "try { f.dispatchEvent(new Event('again')); } catch (e) {} });", error.DispatchDepthExceeded);
    // The same through a submission that script starts.
    try expectClickFails(.{}, "go.setAttribute('type', 'button'); on(go, 'click', function() { try { f.requestSubmit(); } catch (e) {} });" ++
        cancel ++ "while (true) {} });", error.InstructionLimitExceeded);
    // And when the binding itself is the listener, so that no script runs after the failure.
    try expectClickFails(.{}, "go.setAttribute('type', 'button'); on(f, 'click', f.requestSubmit.bind(f, null));" ++ cancel ++ "while (true) {} });", error.InstructionLimitExceeded);
}

test "a failure three dispatches deep fails all of them" {
    const inner = "on(f, 'inner', function() { try { while (true) keep.push(document.createElement('p')); } catch (e) {} });" ++
        "on(f, 'middle', function() { try { f.dispatchEvent(new Event('inner')); } catch (e) {} });";
    const limits = engine_mod.EngineLimits{ .dom = .{ .max_nodes = 60 } };
    try expectClickFails(limits, inner ++ "on(f, 'submit', function() { try { f.dispatchEvent(new Event('middle')); } catch (e) {} });", error.NodeLimitExceeded);
    try expectClickFails(limits, inner ++ "go.setAttribute('type', 'button'); on(f, 'submit', function() { try { f.dispatchEvent(new Event('middle')); } catch (e) {} });" ++
        "on(go, 'click', function() { try { f.requestSubmit(); } catch (e) {} });", error.NodeLimitExceeded);
}

test "a failure while the page is told about an invalid field stops the submission by name" {
    const field = "var q = document.getElementById('q'); q.setAttribute('required', ''); q.value = '';";
    try expectClickFails(.{}, field ++ "on(q, 'invalid', function() { while (true) {} });", error.InstructionLimitExceeded);
    // Only the failure is reported, not that the field was invalid.
    try expectClickFails(.{ .dom = .{ .max_nodes = 60 } }, field ++ "go.setAttribute('type', 'button'); on(q, 'invalid', function() { try { while (true) keep.push(document.createElement('p')); } catch (e) {} });" ++
        "on(go, 'click', function() { try { f.checkValidity(); } catch (e) {} });", error.NodeLimitExceeded);
}

test "a script without an event gets the failure of a dispatch it starts" {
    var engine = try openPage(testing.allocator, .{}, "on(f, 'submit', function() { while (true) {} });");
    defer engine.deinit();
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("try { f.requestSubmit(); } catch (e) {} 1"));
    try expectNotSubmitted(&engine);
}

test "a policy that script inserts and the engine cannot keep fails the dispatch" {
    try expectClickFails(.{}, "on(f, 'submit', function() { var m = document.createElement('meta'); m.setAttribute('http-equiv', 'Content-Security-Policy');" ++
        "m.setAttribute('content', 'img-src ' + 'a '.repeat(20000)); document.querySelector('head').appendChild(m); });", error.PolicyTooLarge);
}

test "a callFunctionOn whose microtask fails does not report success" {
    var engine = try openPage(testing.allocator, .{}, "");
    defer engine.deinit();
    const response = try engine.devtoolsDispatch(testing.allocator, "{\"id\":1,\"method\":\"Runtime.callFunctionOn\",\"params\":{\"functionDeclaration\":" ++
        "\"function() { Promise.resolve().then(function() { while (true) {} }); return 1; }\"}}");
    defer testing.allocator.free(response);
    try testing.expect(std.mem.indexOf(u8, response, "\"description\":\"Error: InstructionLimitExceeded\"}}") != null);
}

test "stream listeners keep exceptions and engine failures apart" {
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240 });
    defer engine.deinit();
    try engine.addEventSourceRoute(.{ .url = "https://form.example/events", .initial_chunk = "data: one\n\n" });
    try engine.addWebSocketRoute(.{ .url = "wss://form.example/ws" });
    try engine.navigateHtml(page_url, form_html);
    _ = try engine.evalJs(
        \\var log = ''; var es = new EventSource('https://form.example/events');
        \\es.onopen = function() { log += 'a'; throw new Error('in open'); };
        \\es.addEventListener('open', function() { log += 'b'; });
        \\es.onmessage = function(e) { log += e.data; };
        \\var ws = new WebSocket('wss://form.example/ws');
        \\ws.onmessage = function(e) { log += e.data; if (e.data === 'deep') while (true) {} throw new Error('in message'); };
        \\ws.addEventListener('message', function() { log += '!'; });
    );
    try expectJs(&engine, "log", "abone");
    try testing.expect(consoleHas(&engine, "script error: Error: in open"));
    try engine.deliverWebSocketText("wss://form.example/ws", "two");
    try expectJs(&engine, "log", "abonetwo!");
    try testing.expect(consoleHas(&engine, "script error: Error: in message"));
    try testing.expectError(error.InstructionLimitExceeded, engine.deliverWebSocketText("wss://form.example/ws", "deep"));
    try expectJs(&engine, "log", "abonetwo!deep");
}

test "a failed assignment is reported once and does not fail later input" {
    var engine = try openPage(testing.allocator, .{ .dom = .{ .max_attrs_per_node = 3 } }, "on(f, 'submit', function(ev) { ev.preventDefault(); document.getElementById('q').className = 'c'; });");
    defer engine.deinit();
    try testing.expectError(error.AttrLimitExceeded, clickGo(&engine));
    try expectNotSubmitted(&engine);
    _ = try engine.dispatchMouseInput(.{ .kind = .moved, .x = 5, .y = 5 }, .human);
}

test "CDP input and agent actions report an engine failure by name" {
    const loop = "on(go, 'click', function() { while (true) {} });";
    {
        var engine = try openPage(testing.allocator, .{}, loop);
        defer engine.deinit();
        const r = (try engine.elementRectById("go")).?;
        for ([_][]const u8{ "mousePressed", "mouseReleased" }, [_]bool{ false, true }) |kind, fails| {
            const request = try std.fmt.allocPrint(testing.allocator, "{{\"id\":1,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"{s}\",\"x\":{d},\"y\":{d},\"button\":\"left\",\"clickCount\":1}}}}", .{ kind, r.x + 2, r.y + 2 });
            defer testing.allocator.free(request);
            const response = try engine.devtoolsDispatch(testing.allocator, request);
            defer testing.allocator.free(response);
            try testing.expectEqual(fails, std.mem.indexOf(u8, response, "InstructionLimitExceeded") != null);
        }
        try expectNotSubmitted(&engine);
    }
    var engine = try openPage(testing.allocator, .{}, loop);
    defer engine.deinit();
    var id_buf: [32]u8 = undefined;
    try testing.expectError(error.InstructionLimitExceeded, engine_mod.agent.act(&engine, .{
        .document_id = try std.fmt.bufPrint(&id_buf, "doc-{d}", .{engine.documentId()}),
        .revision = try engine.documentRevision(),
        .node = engine.dom().getElementById("go").?,
        .action = .click,
    }));
    try expectNotSubmitted(&engine);
}

test "window, load, timer, and microtask failures are logged or returned" {
    var engine = try openPage(testing.allocator, .{},
        \\window.addEventListener('load', function() { throw new Error('at load'); });
        \\window.addEventListener('load', function() { while (true) {} });
        \\window.addEventListener('hashchange', function() { while (true) {} });
        \\setTimeout(function() { queueMicrotask(function() { while (true) {} }); }, 1);
    );
    defer engine.deinit();
    try testing.expect(consoleHas(&engine, "script error: Error: at load"));
    try testing.expect(consoleHas(&engine, "load error: InstructionLimitExceeded"));
    _ = try engine.tickTimers(5);
    try testing.expect(consoleHas(&engine, "microtask error: InstructionLimitExceeded"));
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("location.hash = 'x'"));
}

test "abort and database upgrade listeners keep exceptions and engine failures apart" {
    var engine = try openPage(testing.allocator, .{}, "");
    defer engine.deinit();
    _ = try engine.evalJs("var c = new AbortController(); c.signal.onabort = function() { throw new Error('in abort'); }; c.abort();");
    try testing.expect(consoleHas(&engine, "script error: Error: in abort"));
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("function deep() { while (true) {} } var d = new AbortController(); d.signal.onabort = deep; d.abort();"));

    const open = "var r = indexedDB.open('NAME', 1); r.onerror = function() { log += r.error.message; }; r.onupgradeneeded = function() { BODY };";
    _ = try engine.evalJs(comptime replaced(open, "NAME", "one", "BODY", "throw 1;"));
    _ = try engine.tickTimers(5);
    try expectJs(&engine, "log", "AbortError");
    if (engine.evalJs(comptime replaced(open, "NAME", "two", "BODY", "deep();"))) |_| {
        _ = try engine.tickTimers(5);
        try testing.expect(consoleHas(&engine, "InstructionLimitExceeded"));
    } else |err| try testing.expectEqual(error.InstructionLimitExceeded, err);
    // The request is over, without the database of the aborted upgrade. Its listeners do not run.
    try expectJs(&engine, "log + ' ' + r.readyState + ' ' + r.error.message + ' ' + (r.result === undefined)", "AbortError done AbortError true");
}

test "window listeners that do not fit fail the dispatch, also when a nested submit adds them" {
    const fill = "for (var i = 0; i < 128; i++) window.addEventListener('x', function() {}); ";
    try expectClickFails(.{ .max_listeners = 129 }, fill ++ "on(f, 'submit', function() { try { window.addEventListener('y', function() {}); } catch (e) {} });", error.ListenerLimitExceeded);
    var engine = try openPage(testing.allocator, .{ .max_listeners = 131 }, fill ++ "go.setAttribute('type', 'button'); on(f, 'submit', function() { window.addEventListener('y', function() {}); });" ++
        "on(go, 'click', function() { f.requestSubmit(); }); on(go, 'click', function() { log += 'later'; });");
    defer engine.deinit();
    try testing.expectError(error.ListenerLimitExceeded, clickGo(&engine));
    try expectNotSubmitted(&engine);
    try expectJs(&engine, "log", "");
}

test "a page cannot catch the engine failure of a fetch" {
    try expectClickFails(.{}, "on(f, 'submit', function() { try { var d = new FormData(); d.append('a', 'x'.repeat(300000)); fetch('/u', { method: 'POST', body: d }); } catch (e) {} });", error.FormTooLarge);
}

test "a policy that script inserts and removes again still fails the dispatch" {
    const add = "on(f, 'submit', function() { var h = document.querySelector('head'); var m = document.createElement('meta'); m.setAttribute('http-equiv', 'Content-Security-Policy');" ++
        "m.setAttribute('content', 'img-src ' + 'a '.repeat(20000)); try { h.appendChild(m); } catch (e) { ";
    try expectClickFails(.{}, add ++ "h.removeChild(m); } });", error.PolicyTooLarge);
    // This takes effect before the document is looked at again, which then finds no policy.
    try expectClickFails(.{}, add ++ "Object.defineProperty(h, 'innerHTML', { value: '', writable: true, configurable: true }); } });", error.PolicyTooLarge);
}

/// Errors that say no to the page, to the peer or to the caller. The engine did not run out of anything.
const refusals = [_][]const u8{
    "AbortError",            "FormNotFound",    "HierarchyRequestError", "IncompleteFrame",            "InputDocumentReplaced",
    "InvalidCharacterError", "InvalidKey",      "InvalidNode",           "InvalidOpcode",              "InvalidOrigin",
    "InvalidPosition",       "InvalidSelector", "InvalidTarget",         "InvalidUrl",                 "InvalidViewport",
    "JsException",           "LineTooLong",     "NoFocusedInput",        "NoModificationAllowedError", "NotFoundError",
    "NotSupportedError",     "ReservedBitsSet", "SecurityError",         "SsrfBlocked",                "StreamAlreadyFinished",
    "SyntaxError",           "InvalidSyntax",   "CompileError",          "ControlFrameFragmented",     "CspBlocked",
    "NoValue",               "NotAFunction",    "ReferenceChainTooLong", "InvalidMessage",             "InvalidStateError",
    "WrongDocumentError",    "IndexSizeError",  "InvalidNodeTypeError",
};

fn expectClassified(name: []const u8, failure: bool) !void {
    const refusal = for (refusals) |known| {
        if (std.mem.eql(u8, known, name)) break true;
    } else false;
    if (refusal != failure) return;
    std.debug.print("error.{s}: is it an engine failure or a refusal?\n", .{name});
    return error.TestUnexpectedResult;
}

test "every error of the bindings is either an engine failure or a known refusal" {
    var unknown: usize = 0;
    inline for (.{ dom_runtime_mod.DomError, dom_runtime_mod.EventError, js_mod.Error }) |Set| {
        inline for (@typeInfo(Set).error_set.error_names.?) |name| {
            expectClassified(name, engine_mod.bridge.isEngineFailure(@field(anyerror, name))) catch {
                unknown += 1;
            };
        }
    }
    @setEvalBranchQuota(50_000_000);
    inline for (comptime withParts(&.{ "bridge.zig", "computed_style.zig", "dom_markup.zig", "engine.zig", "fetch.zig", "forms.zig", "guard.zig", "security.zig", "storage_bindings.zig", "streaming.zig", "style_resolver.zig", "timers.zig" })) |file| {
        inline for (comptime errorNames(@embedFile(file))) |name| {
            expectClassified(name, engine_mod.bridge.isEngineFailure(@field(anyerror, name))) catch {
                unknown += 1;
            };
        }
    }
    try testing.expectEqual(@as(usize, 0), unknown);
}

/// These files and all that they import from the folders of their parts.
fn withParts(comptime roots: []const []const u8) []const []const u8 {
    var files = roots;
    var next: usize = 0;
    while (next < files.len) : (next += 1) {
        const source = @embedFile(files[next]);
        const folder = files[next][0..(std.mem.lastIndexOfScalar(u8, files[next], '/') orelse 0)];
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, source, at, "@import(\"")) |found| {
            const start = found + "@import(\"".len;
            at = std.mem.indexOfScalarPos(u8, source, start, '"').?;
            const name = source[start..at];
            if (!std.mem.endsWith(u8, name, ".zig") or std.mem.startsWith(u8, name, "../")) continue;
            if (folder.len == 0 and std.mem.indexOfScalar(u8, name, '/') == null) continue;
            const path = if (folder.len == 0) name else folder ++ "/" ++ name;
            for (files) |known| {
                if (std.mem.eql(u8, known, path)) break;
            } else files = files ++ .{path};
        }
    }
    return files;
}

/// Every `error.Name` in Zig source, once.
fn errorNames(comptime source: []const u8) []const []const u8 {
    var names: []const []const u8 = &.{};
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, source, at, "error.")) |found| {
        const start = found + "error.".len;
        at = start;
        while (at < source.len and std.ascii.isAlphanumeric(source[at])) at += 1;
        const name = source[start..at];
        if (name.len == 0 or !std.ascii.isUpper(name[0])) continue;
        for (names) |known| {
            if (std.mem.eql(u8, known, name)) break;
        } else names = names ++ .{name};
    }
    return names;
}

fn replaced(comptime text: []const u8, comptime a: []const u8, comptime a_to: []const u8, comptime b: []const u8, comptime b_to: []const u8) []const u8 {
    const at = std.mem.indexOf(u8, text, a).?;
    const bt = std.mem.indexOf(u8, text, b).?;
    return text[0..at] ++ a_to ++ text[at + a.len .. bt] ++ b_to ++ text[bt + b.len ..];
}

test "an uncaught exception of a script or timer is logged with its message" {
    var engine = try openPage(testing.allocator, .{},
        \\setTimeout(function() { throw new RangeError('late'); }, 5);
        \\nothing.here;
    );
    defer engine.deinit();
    _ = try engine.tickTimers(10);
    try testing.expect(consoleHas(&engine, "script error: ReferenceError: nothing is not defined"));
    try testing.expect(consoleHas(&engine, "script error: RangeError: late"));
}
