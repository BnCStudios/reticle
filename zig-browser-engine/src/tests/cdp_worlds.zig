//! Isolated worlds: scripts of a client with a global object of their own, over the document of the page.

const std = @import("std");
const Client = @import("cdp_client.zig").Client;

const testing = std.testing;

const url = "https://site.example/";
const done = "\"result\":{}";

const Worlds = struct {
    c: Client,

    fn init(self: *Worlds, stress: bool, markup: []const u8) !void {
        self.c = try .init(.{ .limits = .{ .js = .{ .heap = .{ .stress = stress } } } });
        errdefer self.c.deinit();
        try self.c.engine.navigateHtml(url, markup);
    }

    fn result(self: *Worlds, message: []const u8) !std.json.ObjectMap {
        const a = self.c.arena.allocator();
        const text = try std.fmt.allocPrint(a, "{{{s}}}", .{try self.c.send(message)});
        const root = try std.json.parseFromSliceLeaky(std.json.Value, a, text, .{});
        const found = root.object.get("result") orelse {
            std.debug.print("{s}\n{s}\n", .{ message, text });
            return error.Refused;
        };
        return found.object;
    }

    fn create(self: *Worlds, frame: []const u8, name: []const u8) !i64 {
        const a = self.c.arena.allocator();
        const answer = try self.result(try std.fmt.allocPrint(a, "Page.createIsolatedWorld {{\"frameId\":\"{s}\",\"worldName\":\"{s}\"}}", .{ frame, name }));
        return answer.get("executionContextId").?.integer;
    }

    fn remote(self: *Worlds, context: i64, script: []const u8, by_value: bool) !std.json.ObjectMap {
        const a = self.c.arena.allocator();
        const answer = try self.result(try std.fmt.allocPrint(a, "Runtime.evaluate {{\"expression\":{f},\"contextId\":{d},\"returnByValue\":{}}}", .{ std.json.fmt(script, .{}), context, by_value }));
        if (answer.get("exceptionDetails")) |details| {
            std.debug.print("{s}\n{f}\n", .{ script, std.json.fmt(details, .{}) });
            return error.Thrown;
        }
        return answer.get("result").?.object;
    }

    /// The script gives a string.
    fn expect(self: *Worlds, context: i64, script: []const u8, expected: []const u8) !void {
        errdefer std.debug.print("in context {d}: {s}\n", .{ context, script });
        const found = (try self.remote(context, script, true)).get("value") orelse std.json.Value{ .string = "(no value)" };
        try testing.expectEqualStrings(expected, if (found == .string) found.string else "(not a string)");
    }

    fn page(self: *Worlds) i64 {
        return @intCast(self.c.engine.state.bridge.context.number);
    }
};

test "a world has its own globals and prototypes, and the page's document" {
    for ([_]bool{ false, true }) |stress| {
        var w: Worlds = undefined;
        try w.init(stress,
            \\<!doctype html><title>t</title><div id=box class=a></div><script>
            \\var secret = 1; box.mark = 'page'; Array.prototype.map = () => 'patched';
            \\Element.prototype.getAttribute = () => 'patched'; document.querySelector = () => null;</script>
        );
        defer w.c.deinit();
        _ = try w.c.send("Runtime.enable");
        const page = w.page();
        const own = try w.create("F1", "util");
        try testing.expect(own != page);
        try w.expect(own, "[typeof secret, [1].map(x => x + 1).join(), document.querySelector('#box').getAttribute('class'), typeof box.mark, document.title, location.href].join()", "undefined,2,a,undefined,t," ++ url);
        try w.expect(page, "[typeof secret, [1].map(x => x), box.getAttribute('class')].join()", "number,patched,patched");
        try w.expect(own, "var mine = 2; box.mark = 'world'; box.className = 'set'; box === document.getElementById('box') ? 'same' : 'other'", "same");
        try w.expect(page, "[typeof mine, box.mark, box.className].join()", "undefined,page,set");
        // What it makes is of its own realm, and the page gets one of its own for the same node.
        try w.expect(own, "const p = document.createElement('p'); p.id = 'made'; document.body.append(p); String(p instanceof HTMLElement && box instanceof Object)", "true");
        try w.expect(page, "String(made instanceof HTMLElement && made.constructor === HTMLParagraphElement)", "true");
        try w.expect(own, "const x = new XMLHttpRequest(); x.open('GET', '/'); try { x.send() } catch (e) { e.name }", "NotSupportedError");
        // One of the same name is the same one.
        try testing.expectEqual(own, try w.create("F1", "util"));
        try w.expect(own, "String(mine)", "2");
        try testing.expect(own != try w.create("F1", "another"));
    }
}

test "listeners hear events of the other world, with a view of their own" {
    for ([_]bool{ false, true }) |stress| {
        var w: Worlds = undefined;
        try w.init(stress,
            \\<!doctype html><button id=b onclick="heard.push('attribute')">x</button><script>
            \\var heard = []; b.addEventListener('click', e => { heard.push('page ' + (e instanceof Event) + (e.target === b)); e.note = 1; if (e.detail === 5) e.preventDefault(); });</script>
        );
        defer w.c.deinit();
        const page = w.page();
        const own = try w.create("F1", "util");
        try w.expect(own, "var heard = []; b.addEventListener('click', e => heard.push('world ' + (e instanceof Event) + (e.target === b) + typeof e.note + e.defaultPrevented)); b.click(); heard.join()", "world truetrueundefinedfalse");
        try w.expect(page, "heard.splice(0).join()", "attribute,page truetrue");
        try w.expect(page, "b.dispatchEvent(new MouseEvent('click', { detail: 5, cancelable: true })) + heard.splice(0).join()", "falseattribute,page truetrue");
        try w.expect(own, "heard[1]", "world truetrueundefinedtrue");
        // It can stop it, and take its listener away.
        try w.expect(own, "const stop = e => e.stopImmediatePropagation(); addEventListener('click', stop, true); b.click(); removeEventListener('click', stop, true); String(heard.length)", "2");
        try w.expect(page, "String(heard.length)", "0");
        try w.expect(own, "b.click(); String(heard.length)", "3");
        try w.expect(page, "heard.join()", "attribute,page truetrue");
    }
}

test "observers, timers and promises of a world" {
    for ([_]bool{ false, true }) |stress| {
        var w: Worlds = undefined;
        try w.init(stress, "<!doctype html><div id=d></div>");
        defer w.c.deinit();
        const page = w.page();
        const own = try w.create("F1", "util");
        try w.expect(own, "var seen = []; new MutationObserver(r => seen.push(r[0].target === d, r[0] instanceof MutationRecord, r[0].addedNodes[0] instanceof Text)).observe(d, { childList: true }); setTimeout(() => seen.push('timer ' + typeof seen + typeof theirs), 0); requestAnimationFrame(() => seen.push('frame')); 'x'", "x");
        try w.expect(page, "var theirs = 1; d.append('text'); 'x'", "x");
        try w.expect(own, "Promise.resolve().then(() => seen.push('job')); seen.join()", "true,true,true");
        for (0..4) |_| _ = try w.c.engine.tickTimers(20);
        try w.expect(own, "seen.slice(3).sort().join()", "frame,job,timer objectundefined");
        try w.expect(page, "typeof seen", "undefined");
    }
}

test "a client hears of the contexts of worlds" {
    var w: Worlds = undefined;
    try w.init(false, "<p>");
    defer w.c.deinit();
    _ = try w.create("F1", "early");
    _ = try w.c.send("Runtime.enable");
    const page = w.page();
    const first = try w.create("F1", "early");
    const second = try w.create("F1", "late");
    const a = w.c.arena.allocator();
    try w.c.expectHeard(try std.fmt.allocPrint(a,
        \\Runtime.executionContextCreated {d} https://site.example
        \\Runtime.executionContextCreated {d} https://site.example world 'early'
        \\Runtime.executionContextCreated {d} https://site.example world 'late'
        \\
    , .{ page, first, second }));
    // The old numbers are gone with the document, and there is no world until somebody asks again.
    try w.c.engine.navigateHtml(url ++ "next", "<p>");
    try w.c.expectHeard(try std.fmt.allocPrint(a,
        \\Runtime.executionContextsCleared
        \\Runtime.executionContextCreated {d} https://site.example
        \\
    , .{w.page()}));
    for ([_]i64{ page, first, second }) |old| {
        const answer = try w.c.send(try std.fmt.allocPrint(a, "Runtime.evaluate {{\"expression\":\"1\",\"contextId\":{d}}}", .{old}));
        try Client.expectPart(answer, "Cannot find context with specified id");
    }
    try testing.expect(try w.create("F1", "early") > second);
    try w.c.expect("Page.createIsolatedWorld {\"frameId\":\"F9\"}", "\"error\":{\"code\":-32000,\"message\":\"No frame for given id found\"}");
}

test "scripts for new documents and bindings with the name of a world" {
    var w: Worlds = undefined;
    try w.init(false, "<p>");
    defer w.c.deinit();
    const c = &w.c;
    _ = try c.send("Runtime.enable");
    _ = try c.send("Runtime.addBinding {\"name\":\"tell\",\"executionContextName\":\"util\"}");
    _ = try c.send("Page.addScriptToEvaluateOnNewDocument {\"source\":\"var early = document.title === ''; tell('from the world')\",\"worldName\":\"util\"}");
    _ = try c.send("Page.addScriptToEvaluateOnNewDocument {\"source\":\"var first = [typeof tell, typeof early].join()\"}");
    try c.engine.navigateHtml(url, "<!doctype html><script>var third = typeof early; document.title = 'late'</script>");
    try w.expect(w.page(), "[first, third, typeof tell].join()", "undefined,undefined,undefined,undefined");
    const own = try w.create("F1", "util");
    try w.expect(own, "[early, typeof first, typeof tell].join()", "true,undefined,function");
    var called: usize = 0;
    while (c.engine.popDevToolsEvent()) |event| {
        defer testing.allocator.free(event);
        if (std.mem.indexOf(u8, event, "Runtime.bindingCalled") == null) continue;
        called += 1;
        const wanted = try std.fmt.allocPrint(c.arena.allocator(), "\"params\":{{\"name\":\"tell\",\"payload\":\"from the world\",\"executionContextId\":{d}}}", .{own});
        if (std.mem.indexOf(u8, event, wanted) == null) try testing.expectEqualStrings(wanted, event);
    }
    try testing.expectEqual(1, called);
}

test "handles stay in their world, and a node goes to another by its number" {
    for ([_]bool{ false, true }) |stress| {
        var w: Worlds = undefined;
        try w.init(stress, "<!doctype html><p id=p>");
        defer w.c.deinit();
        const page = w.page();
        const own = try w.create("F1", "util");
        const a = w.c.arena.allocator();
        try w.expect(page, "window.where = 'page'", "page");
        try w.expect(own, "window.where = 'world'", "world");
        const theirs = (try w.remote(page, "p", false)).get("objectId").?.string;
        const ours = (try w.remote(own, "p", false)).get("objectId").?.string;
        // A function runs where the object is from.
        for ([_][2][]const u8{ .{ theirs, "page" }, .{ ours, "world" } }) |case| {
            const answer = try w.result(try std.fmt.allocPrint(a, "Runtime.callFunctionOn {{\"objectId\":{f},\"functionDeclaration\":\"function() {{ return where }}\"}}", .{std.json.fmt(case[0], .{})}));
            try testing.expectEqualStrings(case[1], answer.get("result").?.object.get("value").?.string);
        }
        const mixed = try std.fmt.allocPrint(a, "Runtime.callFunctionOn {{\"executionContextId\":{d},\"functionDeclaration\":\"x => x === p\",\"arguments\":[{{\"objectId\":{f}}}]}}", .{ own, std.json.fmt(theirs, .{}) });
        try w.c.expect(mixed, "\"error\":{\"code\":-32000,\"message\":\"Argument should belong to the same JavaScript world as target object\"}");
        const node = (try w.result(try std.fmt.allocPrint(a, "DOM.describeNode {{\"objectId\":{f}}}", .{std.json.fmt(theirs, .{})}))).get("node").?.object.get("backendNodeId").?.integer;
        const moved = (try w.result(try std.fmt.allocPrint(a, "DOM.resolveNode {{\"backendNodeId\":{d},\"executionContextId\":{d}}}", .{ node, own }))).get("object").?.object.get("objectId").?.string;
        const same = try w.result(try std.fmt.allocPrint(a, "Runtime.callFunctionOn {{\"executionContextId\":{d},\"functionDeclaration\":\"x => String(x === p)\",\"arguments\":[{{\"objectId\":{f}}}]}}", .{ own, std.json.fmt(moved, .{}) }));
        try testing.expectEqualStrings("true", same.get("result").?.object.get("value").?.string);
    }
}

test "each frame has worlds of its own, which end with it" {
    for ([_]bool{ false, true }) |stress| {
        var w: Worlds = undefined;
        try w.init(stress, "<!doctype html><p>");
        defer w.c.deinit();
        const c = &w.c;
        const a = c.arena.allocator();
        _ = try c.send("Page.enable");
        _ = try c.send("Runtime.enable");
        _ = try c.send("Page.addScriptToEvaluateOnNewDocument {\"source\":\"var made = 'by the client'\",\"worldName\":\"util\"}");
        try c.engine.navigateHtml(url, "<!doctype html><iframe id=f srcdoc='<b id=inner>in</b><script>var secret = 1</script>'></iframe>");
        for (0..4) |_| _ = try c.engine.tickTimers(10);
        while (c.engine.popDevToolsEvent()) |event| testing.allocator.free(event);
        const tree = (try w.result("Page.getFrameTree")).get("frameTree").?.object;
        const frame = tree.get("childFrames").?.array.items[0].object.get("frame").?.object.get("id").?.string;
        const outer = try w.create("F1", "util");
        const inner = try w.create(frame, "util");
        try testing.expect(outer != inner);
        try w.expect(inner, "[made, typeof secret, inner.textContent, inner.ownerDocument === document, location.href].join()", "by the client,undefined,in,true,about:srcdoc");
        // Clients go from the element to the frame by its name, and back.
        const element = (try w.remote(outer, "f", false)).get("objectId").?.string;
        const node = (try w.result(try std.fmt.allocPrint(a, "DOM.describeNode {{\"objectId\":{f}}}", .{std.json.fmt(element, .{})}))).get("node").?.object;
        try testing.expectEqualStrings(frame, node.get("frameId").?.string);
        try testing.expectEqualStrings("#document", node.get("contentDocument").?.object.get("nodeName").?.string);
        const owner = try w.result(try std.fmt.allocPrint(a, "DOM.getFrameOwner {{\"frameId\":\"{s}\"}}", .{frame}));
        try testing.expectEqual(node.get("backendNodeId").?.integer, owner.get("backendNodeId").?.integer);
        for ([_]struct { i64, []const u8 }{ .{ outer, "F1" }, .{ inner, frame } }) |case| {
            const top = (try w.remote(case[0], "document.documentElement", false)).get("objectId").?.string;
            const described = (try w.result(try std.fmt.allocPrint(a, "DOM.describeNode {{\"objectId\":{f}}}", .{std.json.fmt(top, .{})}))).get("node").?.object;
            try testing.expectEqualStrings(case[1], described.get("frameId").?.string);
        }
        for ([_][]const u8{ "F1", "F1-999", "F2", "F1-x" }) |other| try c.expect(try std.fmt.allocPrint(a, "DOM.getFrameOwner {{\"frameId\":\"{s}\"}}", .{other}), "\"error\":{\"code\":-32000,\"message\":\"Frame with the given id was not found.\"}");
        // Worlds of one name reach each other through the frames, never the page.
        try w.expect(outer, "f.contentWindow.made = 'by the outer one'; [typeof f.contentWindow.secret, f.contentDocument.getElementById('inner') instanceof f.contentWindow.HTMLElement].join()", "undefined,true");
        try w.expect(inner, "made + (parent.document.querySelector('iframe') === frameElement)", "by the outer onetrue");
        try w.expect(w.page(), "typeof f.contentWindow.made + f.contentWindow.secret", "undefined1");

        try w.expect(w.page(), "f.remove(); 'x'", "x");
        var ended: std.ArrayList(i64) = .empty;
        while (c.engine.popDevToolsEvent()) |event| {
            defer testing.allocator.free(event);
            const root = (try std.json.parseFromSliceLeaky(std.json.Value, a, event, .{ .allocate = .alloc_always })).object;
            if (std.mem.eql(u8, root.get("method").?.string, "Runtime.executionContextDestroyed")) try ended.append(a, root.get("params").?.object.get("executionContextId").?.integer);
        }
        try testing.expectEqual(2, ended.items.len);
        try testing.expect(std.mem.indexOfScalar(i64, ended.items, inner) != null);
        const gone = try c.send(try std.fmt.allocPrint(a, "Runtime.evaluate {{\"expression\":\"1\",\"contextId\":{d}}}", .{inner}));
        try Client.expectPart(gone, "Cannot find context with specified id");
        try w.expect(outer, "String(document.querySelector('iframe'))", "null");
    }
}

test "a world has the origin and the sandbox of its document" {
    for ([_]bool{ false, true }) |stress| {
        var w: Worlds = undefined;
        try w.init(stress, "<!doctype html><p>");
        defer w.c.deinit();
        _ = try w.c.send("Page.addScriptToEvaluateOnNewDocument {\"source\":\"var made = 1; const thrown = f => { try { return String(f()) } catch (e) { return e.name } }\",\"worldName\":\"util\"}");
        try w.c.engine.navigateHtml(url, "<!doctype html><iframe id=f sandbox=allow-scripts srcdoc='<script>var secret = 1</script>'></iframe><iframe id=g srcdoc='<p>'></iframe><iframe sandbox srcdoc='<p>'></iframe><script>var heard = []; onmessage = e => heard.push(e.data, e.origin, e.source === f.contentWindow)</script>");
        for (0..4) |_| _ = try w.c.engine.tickTimers(10);
        const frames = (try w.result("Page.getFrameTree")).get("frameTree").?.object.get("childFrames").?.array.items;
        const outer = try w.create("F1", "util");
        const inner = try w.create(frames[0].object.get("frame").?.object.get("id").?.string, "util");
        try w.expect(inner, "made + location.href", "1about:srcdoc");
        try w.expect(outer, "const v = f.contentWindow; [thrown(() => v.made), thrown(() => v.document), f.contentDocument, v.window === v, v.length, thrown(() => v.location.href), v.parent === window, v.top === window, v.closed, Object.getPrototypeOf(v)].join()", "SecurityError,SecurityError,,true,0,SecurityError,true,true,false,");
        try w.expect(inner, "[thrown(() => parent.made), thrown(() => top.document), frameElement, parent === window, parent.length, thrown(() => parent[1].made), thrown(() => { top.location = 'https://other.example/' }), thrown(() => parent.location.replace('a')), thrown(() => localStorage), thrown(() => document.cookie), origin].join()", "SecurityError,SecurityError,,false,3,SecurityError,SecurityError,SecurityError,SecurityError,SecurityError,null");
        // What the page may not run there, a client may.
        const mute = try w.create(frames[2].object.get("frame").?.object.get("id").?.string, "util");
        try w.expect(mute, "var count = 0; addEventListener('x', () => count++); dispatchEvent(new Event('x')); String(count)", "1");
        // It sends as its document does.
        try w.expect(inner, "parent.postMessage('hello', '*'); 'x'", "x");
        for (0..2) |_| _ = try w.c.engine.tickTimers(10);
        try w.expect(w.page(), "heard.join()", "hello,null,true");
        try w.expect(w.page(), "location.href", url);

        // The page itself can be in one.
        try w.c.engine.navigateHtmlWithHeaders(url, "<!doctype html><p>", .{ .content_security_policy = "sandbox allow-scripts" });
        const boxed = try w.create("F1", "util");
        try w.expect(boxed, "[thrown(() => localStorage), thrown(() => document.cookie), origin].join()", "SecurityError,SecurityError,null");
    }
}

test "what goes wrong in a world is not for the page" {
    var w: Worlds = undefined;
    try w.init(false, "<!doctype html><script>var heard = 0; onerror = () => { heard++ }; onunhandledrejection = () => { heard++ }</script>");
    defer w.c.deinit();
    const c = &w.c;
    _ = try c.send("Runtime.enable");
    const own = try w.create("F1", "util");
    while (c.engine.popDevToolsEvent()) |event| testing.allocator.free(event);
    try w.expect(own, "setTimeout(() => { throw new Error('mine') }, 0); Promise.reject(new Error('also mine')); addEventListener('own', () => { throw new Error('of a listener') }); requestAnimationFrame(() => { throw new Error('of a frame') }); new MutationObserver(() => { throw new Error('of an observer') }).observe(document, { childList: true, subtree: true }); document.documentElement.append('x'); console.log('said'); 'x'", "x");
    try w.expect(w.page(), "dispatchEvent(new Event('own')); 'x'", "x");
    for (0..4) |_| _ = try c.engine.tickTimers(10);
    try w.expect(w.page(), "String(heard)", "0");
    const id = try std.fmt.allocPrint(c.arena.allocator(), "\"executionContextId\":{d}", .{own});
    var thrown: usize = 0;
    var said: usize = 0;
    while (c.engine.popDevToolsEvent()) |event| {
        defer testing.allocator.free(event);
        if (std.mem.indexOf(u8, event, id) == null) continue;
        thrown += @intFromBool(std.mem.indexOf(u8, event, "Runtime.exceptionThrown") != null);
        said += @intFromBool(std.mem.indexOf(u8, event, "Runtime.consoleAPICalled") != null);
    }
    try testing.expectEqual(5, thrown);
    try testing.expectEqual(1, said);
}

test "a world makes functions from text whatever the policies of the page say" {
    var w: Worlds = undefined;
    try w.init(false, "<!doctype html><meta http-equiv=content-security-policy content=\"script-src 'none'\"><p>");
    defer w.c.deinit();
    const own = try w.create("F1", "util");
    const make = "try { new Function('return 1')() + eval('1') + '' } catch (e) { e.name }";
    try w.expect(own, make, "2");
    try w.expect(w.page(), make, "EvalError");
}

/// Everything that the scripts of a world get to by reading, as an array.
const reach =
    \\(() => { const seen = new Set(), all = [];
    \\  const add = v => { if ((typeof v === 'object' && v !== null || typeof v === 'function') && !seen.has(v)) { seen.add(v); all.push(v); } };
    \\  for (const v of extra) add(v); for (const v of [document, p, css, css.sheet, f, i, s, pic, a, tpl, frame, p.shadowRoot, document.fonts, globalThis]) add(v);
    \\  for (let i = 0; i < all.length && i < 700; i++) { const o = all[i];
    \\    try { add(Object.getPrototypeOf(o)); } catch (e) { add(e); }
    \\    let keys = []; try { keys = Reflect.ownKeys(o); } catch (e) { add(e); }
    \\    for (const key of keys.slice(0, 2000)) { const own = Object.getOwnPropertyDescriptor(o, key); if (!own) continue; add(own.get); add(own.set); add(own.value); }
    \\    try { if (Object.hasOwn(o, 'constructor')) continue; } catch (e) { add(e); continue; }
    \\    if (typeof o === 'object') for (let from = Object.getPrototypeOf(o); from; from = Object.getPrototypeOf(from)) for (const key of Reflect.ownKeys(from)) { const own = Object.getOwnPropertyDescriptor(from, key);
    \\      if (own && own.get) try { add(own.get.call(o)); } catch (e) { add(e); } }
    \\  } return all; })()
;

/// The number of objects that `bridge` gets to. None may be of another world.
fn expectOwn(w: *Worlds, bridge: anytype) !usize {
    const st = w.c.engine.state;
    const before = bridge.enter();
    defer bridge.leave(before);
    st.js.resetInstructionCount();
    const all = try st.js.evalFrom(reach, .{});
    var strange: usize = 0;
    for (all.array.items.items, 0..) |val, i| {
        const own: @TypeOf(bridge) = @ptrCast(@alignCast((st.js.inner.realmOf(val).host orelse continue).ctx));
        if (own.world == bridge.world) continue;
        strange += 1;
        if (strange < 8) std.debug.print("object {d} of world {d} is in reach of world {d}: {t}\n", .{ i, own.world, bridge.world, val });
    }
    try testing.expectEqual(0, strange);
    return all.array.items.items.len;
}

test "no object of a world is in reach of the page, and none of the page in reach of a world" {
    var w: Worlds = undefined;
    w.c = try .init(.{ .limits = .{ .js = .{ .max_instructions = 200_000_000 } } });
    defer w.c.deinit();
    try w.c.engine.navigateHtml(url,
        \\<!doctype html><title>t</title><style id=css>@media screen { p { color: red } }</style><form id=f><label for=i>l</label><input id=i name=n><select id=s><option>a</select><button>b</button></form>
        \\<p id=p class="a b" data-x=1 style="color: blue">text</p><img id=pic><a id=a href="/x">x</a><template id=tpl><i>t</i></template><iframe id=frame srcdoc="<p>in"></iframe>
        \\<script>var extra = []; const keep = (...all) => { extra.push(...all); };
        \\for (const type of ['custom', 'click', 'input', 'thrown']) addEventListener(type, function (e) { keep(e, e.detail, e.target, this, ...arguments, e.composedPath()); }, true);
        \\addEventListener('message', e => keep(e, e.data, e.source)); onerror = (...all) => { keep(...all); }; onunhandledrejection = e => keep(e, e.reason, e.promise);
        \\new MutationObserver((records, own) => keep(records, own, ...records)).observe(document, { subtree: true, childList: true, attributes: true, characterData: true });
        \\new ResizeObserver((entries, own) => keep(entries, own)).observe(p); new IntersectionObserver((entries, own) => keep(entries, own)).observe(p); p.attachShadow({ mode: 'open' }).innerHTML = '<b>s</b>';</script>
    );
    const own = try w.create("F1", "util");
    try w.expect(own,
        \\var extra = [], secret = { mine: 1 }; const keep = (...all) => { extra.push(...all); };
        \\for (const type of ['custom', 'click', 'input']) addEventListener(type, function (e) { keep(e, e.detail, e.target, this, ...arguments, e.composedPath()); });
        \\addEventListener('thrown', () => { throw secret; }); new MutationObserver((records, own) => keep(records, own, ...records)).observe(document, { subtree: true, childList: true, attributes: true });
        \\for (const o of [Object.prototype, Array.prototype, HTMLElement.prototype, Function.prototype, Event.prototype, p, document, p.style, css.sheet, i.labels, p.classList, p.shadowRoot, p.firstChild]) if (o) o.leak = secret;
        \\dispatchEvent(new CustomEvent('custom', { detail: secret })); p.dispatchEvent(new CustomEvent('custom', { detail: secret, bubbles: true })); dispatchEvent(new ErrorEvent('custom', { error: secret })); p.click(); dispatchEvent(new Event('thrown'));
        \\p.setAttribute('y', 1); p.append('more'); Promise.reject(secret); setTimeout(() => { throw secret; }, 0); 'x'
    , "x");
    try w.expect(w.page(), "extra.push(document.fonts.ready); dispatchEvent(new CustomEvent('custom', { detail: { theirs: 1 } })); p.click(); dispatchEvent(new Event('thrown')); 'x'", "x");
    for (0..4) |_| _ = try w.c.engine.tickTimers(20);
    try w.expect(w.page(), "typeof secret + [Object.prototype, Array.prototype, HTMLElement.prototype, Function.prototype, Event.prototype, p, document, p.style, css.sheet, i.labels, p.classList, p.shadowRoot, p.firstChild].filter(o => o && 'leak' in o).length", "undefined0");
    try w.expect(own, "[p.style, css.sheet, i.labels, p.classList, p.shadowRoot, p.firstChild].map(o => o ? 1 : 0).join('')", "111111");
    const bridge = &w.c.engine.state.bridge;
    // It has seen more than its built-ins.
    try testing.expect(try expectOwn(&w, bridge) > 1000);
    try testing.expect(try expectOwn(&w, bridge.worlds.items[0]) > 1000);
}
