//! What a client sends to a new page, and what it hears of the documents that follow.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

const Client = struct {
    engine: BrowserEngine,
    arena: std.heap.ArenaAllocator,

    fn init(options: engine_mod.engine.EngineOptions) !Client {
        var engine: BrowserEngine = try .init(testing.allocator, options);
        engine.state.devtools.frame_id = "F1";
        return .{ .engine = engine, .arena = .init(testing.allocator) };
    }

    fn deinit(c: *Client) void {
        c.engine.deinit();
        c.arena.deinit();
    }

    /// Sends `method {params}` and returns the answer without its number.
    fn send(c: *Client, message: []const u8) ![]const u8 {
        const a = c.arena.allocator();
        const cut = std.mem.indexOfScalar(u8, message, ' ') orelse message.len;
        const params = if (cut == message.len) "{}" else message[cut + 1 ..];
        const answer = try c.engine.devtoolsDispatch(a, try std.fmt.allocPrint(a, "{{\"id\":7,\"method\":\"{s}\",\"params\":{s}}}", .{ message[0..cut], params }));
        try testing.expect(std.mem.startsWith(u8, answer, "{\"id\":7,"));
        return answer["{\"id\":7,".len .. answer.len - 1];
    }

    fn expect(c: *Client, message: []const u8, answer: []const u8) !void {
        try testing.expectEqualStrings(answer, try c.send(message));
    }

    fn value(c: *Client, script: []const u8, expected: []const u8) !void {
        const a = c.arena.allocator();
        const answer = try c.send(try std.fmt.allocPrint(a, "Runtime.evaluate {{\"expression\":{f},\"returnByValue\":true}}", .{std.json.fmt(script, .{})}));
        const parsed = try std.json.parseFromSliceLeaky(std.json.Value, a, try std.fmt.allocPrint(a, "{{{s}}}", .{answer}), .{});
        try testing.expectEqualStrings(expected, parsed.object.get("result").?.object.get("result").?.object.get("value").?.string);
    }

    /// The events since the last call, one on each line, with their most telling parts.
    fn heard(c: *Client) ![]const u8 {
        const a = c.arena.allocator();
        var out: std.ArrayList(u8) = .empty;
        while (c.engine.popDevToolsEvent()) |event| {
            defer testing.allocator.free(event);
            const root = (try std.json.parseFromSliceLeaky(std.json.Value, a, event, .{})).object;
            const method = root.get("method").?.string;
            const params = switch (root.get("params").?) {
                .object => |object| object,
                else => |other| {
                    try out.print(a, "{s} with {t} for its parameters\n", .{ method, other });
                    continue;
                },
            };
            if (std.mem.startsWith(u8, method, "Network.") or std.mem.startsWith(u8, method, "DOM.")) continue;
            try out.appendSlice(a, method);
            if (params.get("frameId")) |frame| try testing.expectEqualStrings("F1", frame.string);
            if (params.get("name")) |name| try out.print(a, " {s} {s}", .{ params.get("loaderId").?.string, name.string });
            if (params.get("frame")) |frame| {
                try testing.expectEqualStrings("F1", frame.object.get("id").?.string);
                try out.print(a, " {s} {s}", .{ frame.object.get("loaderId").?.string, frame.object.get("url").?.string });
            }
            if (params.get("context")) |context| {
                try testing.expectEqualStrings("F1", context.object.get("auxData").?.object.get("frameId").?.string);
                try testing.expect(context.object.get("auxData").?.object.get("isDefault").?.bool);
                try out.print(a, " {d} {s}", .{ context.object.get("id").?.integer, context.object.get("origin").?.string });
            }
            try out.append(a, '\n');
        }
        return out.items;
    }

    fn expectHeard(c: *Client, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, try c.heard());
    }
};

const done = "\"result\":{}";
const at_start =
    \\Page.lifecycleEvent loader-1 commit
    \\Page.lifecycleEvent loader-1 DOMContentLoaded
    \\Page.lifecycleEvent loader-1 load
    \\Page.lifecycleEvent loader-1 networkAlmostIdle
    \\Page.lifecycleEvent loader-1 networkIdle
    \\Runtime.executionContextCreated 1 ://
    \\
;

test "the messages of Playwright and of Puppeteer to a new page" {
    const first_frame = "\"result\":{\"frameTree\":{\"frame\":{\"id\":\"F1\",\"loaderId\":\"loader-1\",\"url\":\"about:blank\",\"domainAndRegistry\":\"\",\"securityOrigin\":\"://\",\"mimeType\":\"text/html\",\"secureContextType\":\"InsecureScheme\",\"crossOriginIsolatedContextType\":\"NotIsolated\",\"gatedAPIFeatures\":[]}}}";
    for ([_][]const [2][]const u8{
        &.{
            .{ "Page.enable", done },
            .{ "Page.getFrameTree", first_frame },
            .{ "Log.enable", done },
            .{ "Page.setLifecycleEventsEnabled {\"enabled\":true}", done },
            .{ "Runtime.enable", done },
            .{ "Page.addScriptToEvaluateOnNewDocument {\"source\":\"\",\"worldName\":\"w\"}", "\"result\":{\"identifier\":\"1\"}" },
            .{ "Network.enable", done },
            .{ "Emulation.setFocusEmulationEnabled {\"enabled\":true}", done },
            .{ "Emulation.setDeviceMetricsOverride {\"mobile\":false,\"width\":1280,\"height\":720,\"screenWidth\":1280,\"screenHeight\":720,\"deviceScaleFactor\":1,\"screenOrientation\":{\"angle\":0,\"type\":\"landscapePrimary\"}}", done },
            .{ "Page.setFontFamilies {\"fontFamilies\":{\"standard\":\"Times New Roman\"}}", done },
            .{ "Emulation.setEmulatedMedia {\"media\":\"\",\"features\":[{\"name\":\"prefers-color-scheme\",\"value\":\"light\"},{\"name\":\"prefers-reduced-motion\",\"value\":\"no-preference\"},{\"name\":\"forced-colors\",\"value\":\"none\"},{\"name\":\"prefers-contrast\",\"value\":\"no-preference\"}]}", done },
            .{ "Inspector.enable", done },
            .{ "Runtime.runIfWaitingForDebugger", done },
        },
        &.{
            .{ "Runtime.runIfWaitingForDebugger", done },
            .{ "Network.enable", done },
            .{ "Page.enable", done },
            .{ "Page.getFrameTree", first_frame },
            .{ "Page.setLifecycleEventsEnabled {\"enabled\":true}", done },
            .{ "Runtime.enable", done },
            .{ "Audits.enable", done },
            .{ "Performance.enable", done },
            .{ "Log.enable", done },
            .{ "Page.addScriptToEvaluateOnNewDocument {\"source\":\"//# sourceURL=x\",\"worldName\":\"w\"}", "\"result\":{\"identifier\":\"1\"}" },
            .{ "Emulation.setDeviceMetricsOverride {\"mobile\":false,\"width\":800,\"height\":600,\"deviceScaleFactor\":1,\"screenOrientation\":{\"angle\":0,\"type\":\"portraitPrimary\"}}", done },
            .{ "Emulation.setTouchEmulationEnabled {\"enabled\":false}", done },
        },
    }) |messages| {
        var c: Client = try .init(.{});
        defer c.deinit();
        for (messages) |message| try c.expect(message[0], message[1]);
        try c.expectHeard(at_start);
    }
}

test "what a client hears of a document" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml("https://www.site.example/early", "<p>nobody listens");
    try c.expectHeard("");
    for ([_][]const u8{ "Page.enable", "Runtime.enable", "Runtime.enable", "Page.setLifecycleEventsEnabled {\"enabled\":true}" }) |message| try c.expect(message, done);
    try c.expectHeard(
        \\Runtime.executionContextCreated 2 https://www.site.example
        \\Page.lifecycleEvent loader-2 commit
        \\Page.lifecycleEvent loader-2 DOMContentLoaded
        \\Page.lifecycleEvent loader-2 load
        \\
    );
    try c.engine.navigateHtml("http://site.example/next?a", "<p>text");
    try c.expectHeard(
        \\Runtime.executionContextsCleared
        \\Page.lifecycleEvent loader-3 init
        \\Page.frameNavigated loader-3 http://site.example/next?a
        \\Runtime.executionContextCreated 3 http://site.example
        \\Page.domContentEventFired
        \\Page.lifecycleEvent loader-3 DOMContentLoaded
        \\Page.loadEventFired
        \\Page.lifecycleEvent loader-3 load
        \\Page.frameStoppedLoading
        \\
    );
    try c.expect("Page.getFrameTree", "\"result\":{\"frameTree\":{\"frame\":{\"id\":\"F1\",\"loaderId\":\"loader-3\",\"url\":\"http://site.example/next?a\",\"domainAndRegistry\":\"site.example\",\"securityOrigin\":\"http://site.example\",\"mimeType\":\"text/html\",\"secureContextType\":\"InsecureScheme\",\"crossOriginIsolatedContextType\":\"NotIsolated\",\"gatedAPIFeatures\":[]}}}");
    _ = try c.engine.tickTimers(500);
    try c.expectHeard("Page.lifecycleEvent loader-3 networkAlmostIdle\nPage.lifecycleEvent loader-3 networkIdle\n");
    _ = try c.engine.tickTimers(5000);
    for ([_][]const u8{ "Page.disable", "Runtime.disable", "Page.setLifecycleEventsEnabled {\"enabled\":false}" }) |message| try c.expect(message, done);
    try c.engine.navigateHtml("https://site.example/quiet", "");
    try c.expectHeard("");
}

test "the network is idle half a second after the last request" {
    const Host = struct {
        fn load(_: ?*anyopaque, _: engine_mod.loads.Request) anyerror!engine_mod.engine.loads.Reply {
            return .later;
        }
    };
    var c: Client = try .init(.{ .loader = .{ .load = Host.load } });
    defer c.deinit();
    try c.expect("Page.setLifecycleEventsEnabled {\"enabled\":true}", done);
    _ = try c.heard();
    try c.engine.navigateHtml("https://site.example/", "<img id=a src=a.png><img id=b src=b.png><img id=c src=c.png>");
    try testing.expectEqual(3, c.engine.openLoads());
    _ = try c.engine.tickTimers(2000);
    try c.expectHeard("Page.lifecycleEvent loader-2 init\nPage.lifecycleEvent loader-2 DOMContentLoaded\n");
    var ids: [3]u64 = undefined;
    for (&ids, c.engine.state.loads.items.items) |*id, load| id.* = load.id;
    for (ids) |id| try c.engine.finishLoad(id, null);
    _ = try c.engine.tickTimers(0);
    try c.expectHeard("Page.lifecycleEvent loader-2 load\n");
    // A late request starts the time again, but one alone is almost none.
    _ = try c.engine.tickTimers(400);
    _ = try c.engine.evalJs("document.getElementById('a').src = 'late.png'");
    try testing.expectEqual(1, c.engine.openLoads());
    _ = try c.engine.tickTimers(200);
    try c.expectHeard("Page.lifecycleEvent loader-2 networkAlmostIdle\n");
    try c.engine.finishLoad(c.engine.state.loads.items.items[0].id, null);
    _ = try c.engine.tickTimers(0);
    _ = try c.engine.tickTimers(499);
    try c.expectHeard("");
    _ = try c.engine.tickTimers(1);
    try c.expectHeard("Page.lifecycleEvent loader-2 networkIdle\n");
}

test "a context is gone with its document" {
    var c: Client = try .init(.{});
    defer c.deinit();
    const call = "Runtime.callFunctionOn {\"functionDeclaration\":\"function() { return 1 }\",\"returnByValue\":true,\"executionContextId\":";
    const one = "\"result\":{\"result\":{\"type\":\"number\",\"value\":1}}";
    const gone = "\"error\":{\"code\":-32000,\"message\":\"Cannot find context with specified id\"}";
    try c.expect("Runtime.evaluate {\"expression\":\"1\",\"contextId\":1}", one);
    try c.expect(call ++ "1}", one);
    try c.engine.navigateHtml("https://site.example/", "");
    try c.expect("Runtime.evaluate {\"expression\":\"1\",\"contextId\":1}", gone);
    try c.expect(call ++ "1}", gone);
    try c.expect("Runtime.evaluate {\"expression\":\"1\",\"contextId\":\"2\"}", gone);
    try c.expect("Runtime.evaluate {\"expression\":\"1\",\"contextId\":2}", one);
    try c.expect(call ++ "2}", one);
}

test "scripts for every new document" {
    var c: Client = try .init(.{});
    defer c.deinit();
    const add = "Page.addScriptToEvaluateOnNewDocument ";
    const page = "<body><script>log.push('page'); window.own = log.join()</script>";
    try c.expect(add ++ "{\"source\":\"var log = ['first ' + location.pathname]\"}", "\"result\":{\"identifier\":\"1\"}");
    try c.expect(add ++ "{\"source\":\"throw new Error('mine')\"}", "\"result\":{\"identifier\":\"2\"}");
    try c.expect(add ++ "{\"source\":\"syntax error\"}", "\"result\":{\"identifier\":\"3\"}");
    try c.expect(add ++ "{\"source\":\"log.push('last')\"}", "\"result\":{\"identifier\":\"4\"}");
    try c.expect(add ++ "{\"source\":\"log.push('elsewhere')\",\"worldName\":\"w\"}", "\"result\":{\"identifier\":\"5\"}");
    try c.engine.navigateHtml("https://site.example/a", page);
    try c.value("own", "first /a,last,page");
    // The policy of the page is not for them.
    try c.engine.navigateHtmlWithHeaders("https://site.example/b", page, .{ .content_security_policy = "script-src 'none'" });
    try c.value("log.join() + typeof own", "first /b,lastundefined");
    try c.expect("Page.removeScriptToEvaluateOnNewDocument {\"identifier\":\"4\"}", done);
    try c.expect("Page.removeScriptToEvaluateOnNewDocument {\"identifier\":\"4\"}", "\"error\":{\"code\":-32602,\"message\":\"Script not found\"}");
    try c.expect(add ++ "{\"source\":\"log.push('now')\",\"runImmediately\":true}", "\"result\":{\"identifier\":\"6\"}");
    try c.value("log.join()", "first /b,last,now");
    _ = try c.engine.reload();
    try c.value("log.join()", "first /b,now");
    try c.expect(add ++ "{}", "\"error\":{\"code\":-32602,\"message\":\"source: a string is required\"}");
}

test "the viewport of a client, and that of the host again" {
    var c: Client = try .init(.{ .viewport_width = 500, .viewport_height = 300 });
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/",
        \\<style>div { width: 1px } @media (min-width: 700px) { div { width: 2px } }</style><div id="d"></div><script>
        \\var sizes = []; addEventListener("resize", () => sizes.push([innerWidth, innerHeight, getComputedStyle(d).width].join("x")));
        \\const d = document.getElementById("d");</script>
    );
    const set = "Emulation.setDeviceMetricsOverride ";
    try c.expect(set ++ "{\"width\":800,\"height\":600,\"deviceScaleFactor\":1,\"mobile\":false}", done);
    try c.expect(set ++ "{\"width\":800,\"height\":600,\"deviceScaleFactor\":0,\"mobile\":false}", done);
    try c.expect(set ++ "{\"width\":0,\"height\":700,\"deviceScaleFactor\":1,\"mobile\":false}", done);
    try c.value("sizes.join()", "800x600x2px,500x700x1px");
    for ([_][]const u8{
        "{\"width\":900,\"height\":600,\"deviceScaleFactor\":2,\"mobile\":false}",
        "{\"width\":900,\"height\":600,\"deviceScaleFactor\":1,\"mobile\":true}",
        "{\"width\":900,\"height\":600,\"deviceScaleFactor\":1,\"mobile\":false,\"scale\":0.5}",
        "{\"width\":-1,\"height\":600,\"deviceScaleFactor\":1,\"mobile\":false}",
        "{\"width\":4294967296,\"height\":600,\"deviceScaleFactor\":1,\"mobile\":false}",
        "{\"width\":900}",
        "{}",
    }) |params| {
        const answer = try c.send(try std.mem.concat(c.arena.allocator(), u8, &.{ set, params }));
        try testing.expectStringStartsWith(answer, "\"error\"");
    }
    try c.expect("Emulation.clearDeviceMetricsOverride", done);
    try c.expect("Emulation.clearDeviceMetricsOverride", done);
    try c.value("sizes.join()", "800x600x2px,500x700x1px,500x300x1px");
}

test "the preferences of a client, and those of the host again" {
    var c: Client = try .init(.{ .color_scheme = .dark });
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/",
        \\<style>div { width: 1px; height: 1px } @media (prefers-color-scheme: light) { div { width: 2px } } @media (prefers-reduced-motion: reduce) { div { height: 2px } }</style>
        \\<div id="d"></div><script>const d = document.getElementById("d");
        \\const now = () => [getComputedStyle(d).width, d.offsetHeight, matchMedia("(prefers-color-scheme: light)").matches, matchMedia("(prefers-reduced-motion)").matches].join();</script>
    );
    const set = "Emulation.setEmulatedMedia ";
    try c.value("now()", "1px,1,false,false");
    const seen = try c.engine.documentRevision();
    try c.expect(set ++ "{\"features\":[{\"name\":\"prefers-reduced-motion\",\"value\":\"reduce\"}]}", done);
    try c.value("now()", "1px,2,false,true");
    try testing.expect(try c.engine.documentRevision() != seen);
    try c.expect(set ++ "{\"media\":\"screen\",\"features\":[{\"name\":\"prefers-color-scheme\",\"value\":\"light\"}]}", done);
    try c.value("now()", "2px,1,true,false");
    for ([_][]const u8{
        "{\"media\":\"print\"}",
        "{\"features\":[{\"name\":\"forced-colors\",\"value\":\"active\"}]}",
        "{\"features\":[{\"name\":\"prefers-color-scheme\",\"value\":\"sepia\"}]}",
        "{\"features\":[{\"name\":\"prefers-color-scheme\"}]}",
        "{\"features\":[1]}",
        "{\"features\":1}",
    }) |params| {
        const answer = try c.send(try std.mem.concat(c.arena.allocator(), u8, &.{ set, params }));
        try testing.expectStringStartsWith(answer, "\"error\"");
    }
    try c.value("now()", "2px,1,true,false");
    try c.expect(set ++ "{\"features\":[{\"name\":\"prefers-color-scheme\",\"value\":\"\"}]}", done);
    try c.value("now()", "1px,1,false,false");
    try c.expect("Emulation.setTouchEmulationEnabled {\"enabled\":true}", "\"error\":{\"code\":-32000,\"message\":\"Touch input is not supported\"}");
}

test "every method answers a message without what it needs" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/", "<input>");
    for (engine_mod.devtools.methods.keys()) |method| {
        for ([_][]const u8{ "", " null", " {\"nodeId\":-1,\"contextId\":{},\"enabled\":[],\"source\":1,\"width\":1e300,\"features\":{}}" }) |params| {
            const answer = try c.send(try std.mem.concat(c.arena.allocator(), u8, &.{ method, params }));
            if (!std.mem.startsWith(u8, answer, "\"result\":") and !std.mem.startsWith(u8, answer, "\"error\":")) {
                std.debug.print("{s}{s}: {s}\n", .{ method, params, answer });
                return error.TestUnexpectedAnswer;
            }
        }
    }
    try c.expect("Page.createIsolatedWorld {\"frameId\":\"F1\"}", "\"error\":{\"code\":-32601,\"message\":\"Method not found\"}");
}
