const std = @import("std");
const engine_mod = @import("engine");
const devtools_mod = @import("devtools");
const input_support_mod = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const cdp = input_support_mod.cdp;
const cdpKey = input_support_mod.cdpKey;
const clickId = input_support_mod.clickId;
const expectJs = input_support_mod.expectJs;
const initEngine = input_support_mod.initEngine;
const logger = input_support_mod.logger;
const next_page = input_support_mod.next_page;
const next_url = input_support_mod.next_url;
const nodeById = input_support_mod.nodeById;
const observeAndAct = input_support_mod.observeAndAct;
const page_url = input_support_mod.page_url;

const leaving_page =
    \\<!doctype html><html><body><form id="f" method="post" action="/next"><input id="name"><button id="go" type="button">Go</button></form>
    \\<script>
    \\  var f = document.getElementById("f"); var after = "";
    \\  function on(id, type, fn) { document.getElementById(id).addEventListener(type, fn); }
    \\</script></body></html>
;

test "a listener that leaves the document finishes before the document is replaced" {
    const cases = [_]struct { script: []const u8, url: []const u8 }{
        .{ .script = "on('go', 'click', function() { f.submit(); after = f.id; console.log('ran ' + after); })", .url = next_url },
        .{ .script = "on('go', 'click', function() { f.requestSubmit(); console.log('ran f'); })", .url = next_url },
        .{ .script = "on('name', 'blur', function() { history.go(0); console.log('ran f'); })", .url = page_url },
        .{ .script = "on('go', 'click', function() { history.back(); console.log('ran f'); })", .url = "https://form.example/first" },
        .{ .script = "on('go', 'click', function() { location.reload(); console.log('ran f'); })", .url = page_url },
        .{ .script = "on('go', 'click', function() { location.assign('/next'); console.log('ran f'); })", .url = next_url },
        .{ .script = "f.addEventListener('submit', function(ev) { ev.preventDefault(); f.submit(); console.log('ran f'); }); on('go', 'click', function() { f.requestSubmit(); })", .url = next_url },
        .{ .script = "on('go', 'click', function() { Promise.resolve().then(function() { f.submit(); console.log('ran f'); }); })", .url = next_url },
    };
    for (cases) |case| {
        var engine = try initEngine();
        defer engine.deinit();
        try engine.addRoute(next_url, next_page);
        try engine.navigateHtml("https://form.example/first", next_page);
        try engine.navigateHtml(page_url, leaving_page);
        _ = try engine.evalJs(case.script);
        try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
        const doc_id = engine.documentId();
        const res = try clickId(&engine, "go");
        errdefer std.debug.print("case: {s}\n", .{case.script});
        try testing.expect(res.navigated);
        try testing.expectEqual(doc_id + 1, engine.documentId());
        try testing.expectEqualStrings(case.url, engine.currentUrl());
        try testing.expectEqualStrings("ran f", engine.consoleRing().get(engine.consoleRing().len() - 1).?.message);
    }
}

test "a button submits the form that it names" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);
    try engine.navigateHtml(page_url, "<form id=f method=post action=/next></form><button id=go form=f>Go</button>");
    try testing.expect((try clickId(&engine, "go")).navigated);
    try testing.expectEqualStrings(next_url, engine.currentUrl());
}

test "a listener's navigation survives a link that stays in the document" {
    for ([_][]const u8{ "#", "javascript:void(0)", "/unrouted" }) |href| {
        errdefer std.debug.print("href: {s}\n", .{href});
        var engine = try initEngine();
        defer engine.deinit();
        try engine.addRoute(next_url, next_page);
        const html = try std.fmt.allocPrint(testing.allocator, "<!doctype html><html><body><a id=\"link\" href=\"{s}\">Go</a></body></html>", .{href});
        defer testing.allocator.free(html);
        try engine.navigateHtml(page_url, html);
        _ = try engine.evalJs("document.getElementById('link').addEventListener('click', function() { location.href = '/next'; });");
        const res = try clickId(&engine, "link");
        try testing.expect(res.navigated);
        try testing.expectEqualStrings(next_url, engine.currentUrl());
    }

    // A link that does load a document wins over what its listener asked for.
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);
    try engine.addRoute("https://form.example/linked", next_page);
    try engine.navigateHtml(page_url, "<!doctype html><html><body><a id=\"link\" href=\"/linked\">Go</a></body></html>");
    _ = try engine.evalJs("document.getElementById('link').addEventListener('click', function() { location.href = '/next'; });");
    _ = try clickId(&engine, "link");
    try testing.expectEqualStrings("https://form.example/linked", engine.currentUrl());
}

test "a fragment link keeps the document and its typed text and fires hashchange once" {
    for ([_][]const u8{ "#sec", "/signup#sec" }) |href| {
        errdefer std.debug.print("href: {s}\n", .{href});
        var engine = try initEngine();
        defer engine.deinit();
        const html = try std.fmt.allocPrint(testing.allocator, "<!doctype html><html><body><input id=\"name\"><a id=\"link\" href=\"{s}\">Section</a><p id=\"sec\">s</p></body></html>", .{href});
        defer testing.allocator.free(html);
        const url = "https://form.example/signup";
        try engine.addRoute(url, html);
        try engine.navigateHtml(url, html);
        _ = try engine.evalJs("var hashes = 0; window.addEventListener('hashchange', function() { hashes++; });");
        _ = try clickId(&engine, "name");
        try engine.typeText("Ada");
        const doc_id = engine.documentId();
        const res = try clickId(&engine, "link");
        try testing.expect(!res.navigated);
        try testing.expectEqual(doc_id, engine.documentId());
        try testing.expectEqualStrings(url ++ "#sec", engine.currentUrl());
        try expectJs(&engine, "document.getElementById('name').value + ' ' + hashes + ' ' + location.hash", "Ada 1 #sec");
        // The same link again changes nothing.
        _ = try clickId(&engine, "link");
        try expectJs(&engine, "hashes", "1");
    }
}

test "timers, scripts, and CDP calls may leave the document, and results never outlive it" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);

    try engine.navigateHtml(page_url, leaving_page);
    _ = try engine.evalJs("setTimeout(function() { f.submit(); }, 5); requestAnimationFrame(function() { history.go(0); });");
    _ = try engine.tickTimers(5);
    try testing.expectEqualStrings(next_url, engine.currentUrl());

    try engine.navigateHtml(page_url, leaving_page);
    const gone = try engine.evalJs("f.submit(); 'text from the old heap'");
    try testing.expect(gone == .undefined);
    try testing.expectEqualStrings(next_url, engine.currentUrl());

    try engine.navigateHtml(page_url, leaving_page);
    var called = try cdp(&engine, "{{\"id\":1,\"method\":\"Runtime.callFunctionOn\",\"params\":{{\"functionDeclaration\":\"function() {{ f.submit(); return 'kept'; }}\",\"returnByValue\":true}}}}", .{});
    defer called.deinit();
    try testing.expectEqualStrings("kept", called.value.object.get("result").?.object.get("result").?.object.get("value").?.string);
    try testing.expectEqualStrings(next_url, engine.currentUrl());
}

test "a page that redirects while loading leaves one history entry per page, and a loop ends" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><script>location.href = "/next";</script><script>console.log("second script ran");</script></body></html>
    );
    try testing.expectEqualStrings(next_url, engine.currentUrl());
    try testing.expectEqualStrings("second script ran", engine.consoleRing().get(0).?.message);
    try testing.expectEqual(@as(usize, 2), engine.domSummary().history_len);

    try engine.navigateHtml(page_url, "<!doctype html><html><body><script>location.reload();</script></body></html>");
    try testing.expectEqualStrings(page_url, engine.currentUrl());
}

test "one assignment to location.href asks for one navigation" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, leaving_page);
    _ = try engine.evalJs("location.href = '/nowhere'");
    try testing.expectEqualStrings("https://form.example/nowhere", engine.lastNavigatedHref().?);
    try expectJs(&engine, "location.href", page_url);
    try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
    try engine.typeText("abc");
    try expectJs(&engine, "document.getElementById('name').value", "abc");
}

test "typing stops at the key whose listener leaves the document" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);
    try engine.navigateHtml(page_url, leaving_page);
    _ = try engine.evalJs("on('name', 'keydown', function(ev) { console.log(ev.key); if (ev.key === 'b') f.submit(); })");
    try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
    try engine.typeText("abc");
    try testing.expectEqualStrings(next_url, engine.currentUrl());
    try testing.expectEqualStrings("b", engine.consoleRing().get(engine.consoleRing().len() - 1).?.message);
}

test "an element removed during its click is not clicked and submits nothing" {
    const cases = [_]struct { removed: []const u8, on: []const u8, clicked: bool }{
        .{ .removed = "go", .on = "pointerup", .clicked = false },
        .{ .removed = "go", .on = "mouseup", .clicked = false },
        .{ .removed = "f", .on = "mouseup", .clicked = false },
        .{ .removed = "f", .on = "pointerdown", .clicked = false },
        .{ .removed = "f", .on = "click", .clicked = true },
        .{ .removed = "go", .on = "click", .clicked = true },
    };
    for (cases) |case| {
        var engine = try initEngine();
        defer engine.deinit();
        try engine.navigateHtml(page_url,
            \\<!doctype html><html><body><div id="box"><form id="f" action="/save"><button id="go">Go</button></form></div>
            \\<script>
            \\  var clicks = 0;
            \\  document.getElementById("go").addEventListener("click", function() { clicks++; });
            \\  function removeOn(id, type) {
            \\    var victim = document.getElementById(id);
            \\    var parent = document.getElementById(id === "go" ? "f" : "box");
            \\    document.getElementById("go").addEventListener(type, function() { parent.removeChild(victim); });
            \\  }
            \\</script></body></html>
        );
        const script = try std.fmt.allocPrint(testing.allocator, "removeOn('{s}', '{s}')", .{ case.removed, case.on });
        defer testing.allocator.free(script);
        errdefer std.debug.print("case: {s}\n", .{script});
        _ = try engine.evalJs(script);
        const res = try clickId(&engine, "go");
        try testing.expectEqual(case.clicked, res.clicked);
        try testing.expect(!res.submitted);
        try testing.expect(engine.lastSubmission() == null);
        try expectJs(&engine, "clicks", if (case.clicked) "1" else "0");
    }
}

test "typing after a queued navigation goes nowhere, and an unreachable address does not stop it" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);
    for ([_][]const u8{ "location.href = '/next'", "f.submit()", "history.back()" }) |leave| {
        try engine.navigateHtml(next_url, next_page);
        try engine.navigateHtml(page_url, leaving_page);
        const script = try std.fmt.allocPrint(testing.allocator, "on('name', 'input', function() {{ console.log('typed'); {s}; }})", .{leave});
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        engine.clearConsole();
        try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
        const out = try engine.typeTextAs("abc", .human);
        errdefer std.debug.print("case: {s}\n", .{leave});
        try testing.expect(out.navigated);
        try testing.expectEqual(@as(usize, 1), out.typed_characters);
        try testing.expectEqual(@as(usize, 1), engine.consoleRing().len());
        try testing.expectEqualStrings(next_url, engine.currentUrl());
    }

    try engine.navigateHtml(page_url, leaving_page);
    _ = try engine.evalJs("on('name', 'input', function() { location.href = '/nowhere'; })");
    try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
    const out = try engine.typeTextAs("abc", .human);
    try testing.expect(!out.navigated);
    try testing.expectEqual(@as(usize, 3), out.typed_characters);
}

test "a navigation that fails after the document changed still changes the document id" {
    var fail_at: usize = 0;
    var failed_after_swap: usize = 0;
    while (true) : (fail_at += 1) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        {
            var engine = try BrowserEngine.init(failing.allocator(), .{ .viewport_width = 160, .viewport_height = 80 });
            defer engine.deinit();
            try engine.navigateHtml(page_url, "<!doctype html><html><body><button id=\"old\">Go</button></body></html>");
            const doc_id = engine.documentId();
            const press = devtools_mod.input.MouseInput{ .kind = .pressed, .x = 10, .y = 10 };
            _ = try engine.dispatchMouseInput(press, .human);
            failing.fail_index = failing.alloc_index + fail_at;
            const result = engine.navigateHtml(next_url, next_page);
            failing.fail_index = std.math.maxInt(usize);
            if (result) |_| {} else |err| try testing.expectEqual(error.OutOfMemory, err);
            const swapped = engine.dom().getElementById("old") == null;
            try testing.expectEqual(swapped, engine.documentId() != doc_id);
            try testing.expectEqual(swapped, engine.state.input_states.of(.human).buttons == 0);
            try testing.expectEqualStrings(if (swapped) next_url else page_url, engine.currentUrl());
            if (swapped and failing.has_induced_failure) failed_after_swap += 1;
        }
        try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
        if (!failing.has_induced_failure) break;
    }
    try testing.expect(failed_after_swap > 0);
}

test "a key that leaves the page is released on the next page for a person and an agent alike" {
    const landing = "<!doctype html><html><body>next" ++ logger;
    const Route = enum { cdp, agent, typing };
    for ([_]Route{ .cdp, .agent, .typing }) |route| {
        errdefer std.debug.print("route: {t}\n", .{route});
        var engine = try initEngine();
        defer engine.deinit();
        try engine.addRoute(next_url, landing);
        try engine.navigateHtml(page_url, "<!doctype html><html><body><a id=\"link\" href=\"/next\">Go</a></body></html>");
        switch (route) {
            .agent => try observeAndAct(&engine, "link", "\"action\":\"press\",\"key\":\"Enter\""),
            .cdp => {
                try testing.expect(try engine.focusNode(nodeById(&engine, "link")));
                try cdpKey(&engine, "Enter", "\\r", 0);
            },
            .typing => {
                try testing.expect(try engine.focusNode(nodeById(&engine, "link")));
                try engine.typeText("\nabc");
            },
        }
        try testing.expectEqualStrings(next_url, engine.currentUrl());
        // Nothing else that was meant for the first page arrives.
        try expectJs(&engine, "take()", "keyup:BODY ");
    }
}

fn unloaded(engine: *BrowserEngine) !engine_mod.SubmissionRecord {
    const nav = engine.takeUnloadedNavigation();
    try testing.expect(nav != null);
    return nav.?;
}

test "a navigation without a route is left to the host, the last one with its fragment" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);
    try testing.expectEqual(null, engine.takeUnloadedNavigation());
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><a id="link" href="/away?q=1#there">Away</a><a id="here" href="#here">Here</a><a id="next" href="/next">Next</a>
        \\<form id="f" method="post" action="/send"><input name="a" value="b c"></form></body></html>
    );
    _ = try clickId(&engine, "link");
    {
        var nav = try unloaded(&engine);
        defer nav.deinit(testing.allocator);
        try testing.expectEqualStrings("https://form.example/away?q=1#there", nav.url);
        try testing.expectEqual(.GET, nav.method);
        try testing.expectEqualStrings("", nav.body);
    }
    try testing.expectEqual(null, engine.takeUnloadedNavigation());
    try testing.expectEqualStrings("https://form.example/away?q=1", engine.lastNavigatedHref().?);

    // Moving within the page needs no host.
    _ = try clickId(&engine, "here");
    try testing.expectEqual(null, engine.takeUnloadedNavigation());

    _ = try engine.evalJs("location.href = '/first'; document.getElementById('f').submit();");
    {
        var nav = try unloaded(&engine);
        defer nav.deinit(testing.allocator);
        try testing.expectEqualStrings("https://form.example/send", nav.url);
        try testing.expectEqual(.POST, nav.method);
        try testing.expectEqualStrings("a=b+c", nav.body);
        try testing.expectEqualStrings("application/x-www-form-urlencoded", nav.content_type.?);
    }
    _ = try engine.evalJs("document.getElementById('f').submit(); location.href = '/last';");
    {
        var nav = try unloaded(&engine);
        defer nav.deinit(testing.allocator);
        try testing.expectEqualStrings("https://form.example/last", nav.url);
    }
    // A new document leaves nothing of the old one to load.
    _ = try clickId(&engine, "link");
    _ = try clickId(&engine, "next");
    try testing.expectEqualStrings(next_url, engine.currentUrl());
    try testing.expectEqual(null, engine.takeUnloadedNavigation());

    try engine.navigateHtml("https://form.example/third", next_page);
    try engine.dropPreviousHistoryEntry();
    try testing.expectEqualStrings("https://form.example/third", engine.currentUrl());
    try testing.expect(try engine.back());
    try testing.expectEqualStrings(page_url ++ "#here", engine.currentUrl());
    // Twice, because the first entry has none before it.
    for (0..2) |_| {
        try engine.dropPreviousHistoryEntry();
        try testing.expectEqual(@as(usize, 2), engine.domSummary().history_len);
        try testing.expectEqual(@as(?usize, 0), engine.domSummary().history_index);
    }
}

test "an address with a control character is not followed as it is" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><html><body><a id=\"link\" href=\"/x\">x</a></body></html>");
    const link = nodeById(&engine, "link");
    for ([_][]const u8{
        "https://form.example/z HTTP/1.1\r\nX-Injected: yes\r\nX-Rest:",
        "/a\tb",
        "/a\x01b",
        "mailto:a b",
    }) |href| {
        errdefer std.debug.print("href: {s}\n", .{href});
        try engine.dom().setAttribute(link, "href", href);
        engine.clearConsole();
        _ = try clickId(&engine, "link");
        try testing.expectEqual(null, engine.lastNavigatedHref());
        try testing.expectEqual(null, engine.takeUnloadedNavigation());
        try testing.expectEqualStrings("navigation stopped: invalid URL", engine.consoleRing().get(0).?.message);
        try testing.expectEqualStrings(page_url, engine.currentUrl());
    }
    // A space alone is encoded.
    try engine.dom().setAttribute(link, "href", "/a b");
    _ = try clickId(&engine, "link");
    try testing.expectEqualStrings("https://form.example/a%20b", engine.lastNavigatedHref().?);
}

test "assigning the fragment that the address has already asks for nothing" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);
    try engine.navigateHtml(page_url ++ "#here", "<!doctype html><html><body></body></html>");
    _ = try engine.evalJs("location.href = '/next'; location.hash = 'here'");
    try testing.expectEqualStrings(next_url, engine.currentUrl());
}

test "setting the hash to nothing leaves an address without a fragment alone" {
    // The URL standard would add a "#"; Chrome 158 does what is here.
    for ([_][3][]const u8{
        .{ "", "#", "" },   .{ "", "", "" },     .{ "", "##", "##" }, .{ "#", "", "#" },
        .{ "#", "#", "#" }, .{ "#a", "#", "#" }, .{ "#a", "", "#" },  .{ "#a", "a", "#a" },
    }) |case| {
        errdefer std.debug.print("'{s}' set to '{s}'\n", .{ case[0], case[1] });
        var engine = try initEngine();
        defer engine.deinit();
        var buf: [256]u8 = undefined;
        try engine.navigateHtml(try std.fmt.bufPrint(&buf, page_url ++ "{s}", .{case[0]}), "<!doctype html><html><body></body></html>");
        _ = try engine.evalJs(try std.fmt.bufPrint(&buf, "location.hash = '{s}'", .{case[1]}));
        try testing.expectEqualStrings(try std.fmt.bufPrint(&buf, page_url ++ "{s}", .{case[2]}), engine.currentUrl());
    }
}
