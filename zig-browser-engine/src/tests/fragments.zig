const std = @import("std");
const engine_mod = @import("engine");
const dom_runtime_mod = @import("dom_runtime");
const input_support_mod = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const NodeId = dom_runtime_mod.NodeId;
const testing = std.testing;
const cdpKey = input_support_mod.cdpKey;
const clickId = input_support_mod.clickId;
const expectJs = input_support_mod.expectJs;
const initEngine = input_support_mod.initEngine;
const loadLogged = input_support_mod.loadLogged;
const logger = input_support_mod.logger;
const next_page = input_support_mod.next_page;
const next_url = input_support_mod.next_url;
const nodeById = input_support_mod.nodeById;
const page_url = input_support_mod.page_url;

const fragment_page =
    \\<style>body { margin: 0; } a, input, #there, #gap { display: block; height: 20px; } #gap { height: 400px; } #end { height: 900px; }</style>
    \\<a id="link" href="#">Go</a><input id="before"><div id="gap"></div><h2 id="there" style="margin: 0">There</h2>
    \\<input id="after"><a name="old">Old</a><div id="caf&#233;">x</div><div id="gone" style="display: none"></div><div id="end"></div>
;

test "a fragment link scrolls to its target and takes the focus off the link" {
    const cases = [_]struct { href: []const u8, y: f32, focused: ?[]const u8 = null, next: []const u8 }{
        .{ .href = "#there", .y = 446, .next = "after" },
        .{ .href = "#old", .y = 492, .next = "link" },
        .{ .href = "#caf%C3%A9", .y = 512, .next = "link" },
        .{ .href = "#after", .y = 466, .focused = "after", .next = "link" },
        // The top of the page, a hidden target, and none at all.
        .{ .href = "#", .y = 0, .focused = "link", .next = "before" },
        .{ .href = "#top", .y = 0, .focused = "link", .next = "before" },
        .{ .href = "#ToP", .y = 0, .focused = "link", .next = "before" },
        .{ .href = "#gone", .y = 10, .next = "link" },
        .{ .href = "#missing", .y = 10, .focused = "link", .next = "before" },
    };
    for (cases) |case| {
        errdefer std.debug.print("href: {s}\n", .{case.href});
        var engine = try loadLogged(fragment_page);
        defer engine.deinit();
        const script = try std.fmt.allocPrint(testing.allocator, "document.getElementById('link').setAttribute('href', '{s}')", .{case.href});
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        try testing.expect(try engine.scroll(0, 10));
        // Twice, because the same link scrolls again.
        for (0..2) |_| {
            const res = try engine.click(5, 5);
            try testing.expect(res.hit and !res.navigated);
            try testing.expectApproxEqAbs(case.y, engine.state.scroll_y, 0.01);
            const focused: ?NodeId = if (case.focused) |id| nodeById(&engine, id) else null;
            try testing.expectEqual(focused, engine.dom().activeElement());
            _ = try engine.scroll(0, 10 - engine.state.scroll_y);
        }
        try cdpKey(&engine, "Tab", "", 0);
        try testing.expectEqual(@as(?NodeId, nodeById(&engine, case.next)), engine.dom().activeElement());
    }
}

test "a fragment link gives the focus only to a target that is rendered" {
    const cases = [_]struct { style: []const u8, box: []const u8 = "", focused: bool }{
        .{ .style = "display: none", .focused = false },
        .{ .style = "visibility: hidden", .focused = false },
        .{ .style = "", .box = "display: none", .focused = false },
        .{ .style = "", .focused = true },
        .{ .style = "height: 0; padding: 0; border: 0", .focused = true },
    };
    for (cases) |case| {
        errdefer std.debug.print("style: {s} box: {s}\n", .{ case.style, case.box });
        const html = try std.fmt.allocPrint(testing.allocator, "<a id=\"link\" href=\"#name\">Go</a><div style=\"{s}\"><input id=\"name\" style=\"{s}\"></div><input id=\"next\">", .{ case.box, case.style });
        defer testing.allocator.free(html);
        var engine = try initEngine();
        defer engine.deinit();
        try engine.navigateHtml(page_url, html);
        _ = try clickId(&engine, "link");
        try expectJs(&engine, "document.activeElement.id", if (case.focused) "name" else "");
        if (case.focused) try engine.typeText("a") else try testing.expectError(error.NoFocusedInput, engine.typeText("a"));
        try expectJs(&engine, "document.getElementById('name').value", if (case.focused) "a" else "");
        // Tab goes on from the target either way.
        try cdpKey(&engine, "Tab", "", 0);
        try expectJs(&engine, "document.activeElement.id", "next");
    }
}

test "location.hash scrolls like a link, going back returns, and pushState stays put" {
    var engine = try loadLogged(fragment_page);
    defer engine.deinit();
    _ = try clickId(&engine, "before");
    _ = try engine.evalJs("take(); location.hash = 'there'");
    try testing.expectApproxEqAbs(@as(f32, 446), engine.state.scroll_y, 0.01);
    try expectJs(&engine, "take()", "focusout:before ");
    // Shift+Tab goes on backwards from the target.
    try cdpKey(&engine, "Tab", "", 8);
    try testing.expectEqual(@as(?NodeId, nodeById(&engine, "before")), engine.dom().activeElement());
    try testing.expect(try engine.back());
    try testing.expectApproxEqAbs(@as(f32, 0), engine.state.scroll_y, 0.01);
    try testing.expect(try engine.forward());
    try testing.expectApproxEqAbs(@as(f32, 446), engine.state.scroll_y, 0.01);
    _ = try engine.evalJs("history.pushState(null, '', '#old')");
    try testing.expectApproxEqAbs(@as(f32, 446), engine.state.scroll_y, 0.01);
}

test "the page scrolls to content that is only absolutely positioned" {
    const cases = [_]struct { body: []const u8, y: f32 }{
        .{ .body = "<div style=\"position: absolute; top: 510px; width: 10px; height: 50px; margin-bottom: 30px\"></div>", .y = 320 },
        .{ .body = "<div style=\"position: fixed; top: 510px; width: 10px; height: 50px\"></div>", .y = 0 },
        .{ .body = "<div style=\"position: absolute; top: 510px; width: 0; height: 50px\"></div>", .y = 0 },
        .{ .body = "<div style=\"height: 20px\"><div style=\"height: 500px\"></div></div>", .y = 260 },
        .{ .body = "<div style=\"height: 20px; overflow: hidden\"><div style=\"height: 500px\"></div></div>", .y = 0 },
    };
    for (cases) |case| {
        errdefer std.debug.print("body: {s}\n", .{case.body});
        var engine = try initEngine();
        defer engine.deinit();
        const html = try std.fmt.allocPrint(testing.allocator, "<!doctype html><html><body style=\"margin: 0\">{s}</body></html>", .{case.body});
        defer testing.allocator.free(html);
        try engine.navigateHtml(page_url, html);
        _ = try engine.scroll(0, 5000);
        try testing.expectApproxEqAbs(case.y, engine.state.scroll_y, 0.01);
    }
}

test "hashchange names both addresses, also when going back" {
    var engine = try loadLogged(fragment_page);
    defer engine.deinit();
    _ = try engine.evalJs("var seen = ''; window.addEventListener('hashchange', function(ev) { seen = ev.oldURL + ' ' + ev.newURL + ' ' + location.hash; });");
    _ = try engine.evalJs("location.hash = 'there'");
    try expectJs(&engine, "seen", page_url ++ " " ++ page_url ++ "#there #there");
    _ = try engine.scroll(0, -1000);
    _ = try engine.click(5, 5);
    try expectJs(&engine, "seen", page_url ++ "#there " ++ page_url ++ "# ");
    try testing.expect(try engine.back());
    try expectJs(&engine, "seen", page_url ++ "# " ++ page_url ++ "#there #there");
    try testing.expect(try engine.back());
    try expectJs(&engine, "seen", page_url ++ "#there " ++ page_url ++ " ");
    _ = try engine.evalJs("seen = ''; history.pushState(null, '', '/other')");
    try testing.expect(try engine.back());
    try expectJs(&engine, "seen", "");
}

test "hashchange reports the move even when a listener changes the address first" {
    var engine = try loadLogged(fragment_page);
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var seen = ""; window.addEventListener("hashchange", function(ev) { seen += ev.oldURL + " " + ev.newURL + " "; });
    );
    _ = try engine.evalJs("location.hash = 'a'");
    _ = try engine.evalJs("location.hash = 'b'");
    _ = try engine.evalJs("seen = ''; window.addEventListener('popstate', function() { history.replaceState(null, '', '#b'); });");
    try testing.expect(try engine.back());
    try expectJs(&engine, "seen + location.hash", page_url ++ "#b " ++ page_url ++ "#a #b");

    // Losing the focus runs a listener between the move and its event.
    _ = try clickId(&engine, "before");
    _ = try engine.evalJs(
        \\seen = "";
        \\document.getElementById("before").addEventListener("blur", function() { history.replaceState(null, "", "#c"); });
        \\location.hash = "there";
    );
    try expectJs(&engine, "seen + location.hash", page_url ++ "#b " ++ page_url ++ "#there #c");
}

test "a navigation to a fragment that fails leaves a history that can still be used" {
    const url = next_url ++ "#after";
    // The script queues a navigation to nowhere, which is followed once the page is in the history.
    // Its URL is too long for memory that is there already.
    const html = fragment_page ++ "<script>location.href = '/missing?' + 'x'.repeat(4000);</script>";
    for ([_]bool{ false, true }) |streamed| {
        var fail_at: usize = 0;
        var failed_in_history: usize = 0;
        while (true) : (fail_at += 1) {
            errdefer std.debug.print("streamed: {} fail_at: {d}\n", .{ streamed, fail_at });
            var failing = testing.FailingAllocator.init(testing.allocator, .{});
            {
                var engine = try BrowserEngine.init(failing.allocator(), .{ .viewport_width = 160, .viewport_height = 80 });
                defer engine.deinit();
                try engine.navigateHtml(page_url, next_page);
                failing.fail_index = failing.alloc_index + fail_at;
                const result = if (streamed) engine.navigateHtmlStreamed(url, &.{html}) else engine.navigateHtml(url, html);
                failing.fail_index = std.math.maxInt(usize);
                const entries = engine.state.history.items;
                if (result) |_| {} else |err| {
                    try testing.expectEqual(error.OutOfMemory, err);
                    if (entries.len == 2) failed_in_history += 1;
                }
                if (entries.len == 2) {
                    try testing.expectEqualStrings(url, entries[1].url);
                    try testing.expectEqualStrings(html, entries[1].html);
                }
            }
            try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
            if (!failing.has_induced_failure) break;
        }
        try testing.expect(failed_in_history > 0);
    }
}

test "a link to a place on another page keeps the fragment and scrolls there" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, "<!doctype html><html><body><script>var early = location.hash;</script>" ++ fragment_page ++ logger);
    try engine.navigateHtml(page_url, "<!doctype html><html><body><a id=\"link\" href=\"/next#after\">Go</a></body></html>");
    const res = try clickId(&engine, "link");
    try testing.expect(res.navigated);
    try testing.expectEqualStrings(next_url ++ "#after", engine.currentUrl());
    try expectJs(&engine, "early", "#after");
    try testing.expectApproxEqAbs(@as(f32, 466), engine.state.scroll_y, 0.01);
    try testing.expectEqual(@as(?NodeId, nodeById(&engine, "after")), engine.dom().activeElement());
}
