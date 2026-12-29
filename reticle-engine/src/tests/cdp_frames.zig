//! What clients of DevTools hear of frames, and which frame and document a request belongs to.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const ObjectMap = std.json.ObjectMap;
const Value = std.json.Value;
const loads = engine_mod.loads;
const testing = std.testing;

const site = "https://site.example/";
const main = "main-frame";

fn load(_: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
    const files = [_][2][]const u8{
        .{ site ++ "outer", "<iframe src=inner></iframe><script>fetch('/of-outer').catch(() => 0)</script>" },
        .{ site ++ "inner", "<script>fetch('/of-inner').catch(() => 0)</script>" },
        .{ site ++ "next", "<img src=picture>" },
        .{ "https://other.example/", "<script>fetch('/of-other')</script>" },
    };
    for (files) |file| if (std.mem.eql(u8, file[0], request.url)) return .{ .answer = .{ .body = file[1] } };
    if (std.mem.endsWith(u8, request.url, "/denied")) return .{ .answer = .{ .body = "", .headers = &.{.{ .name = "x-frame-options", .value = "DENY" }} } };
    return .failed;
}

const World = struct {
    engine: BrowserEngine,
    arena: std.heap.ArenaAllocator,
    events: std.ArrayList(ObjectMap) = .empty,

    fn init(self: *World, markup: []const u8) !void {
        self.* = .{
            .engine = try .init(testing.allocator, .{ .loader = .{ .load = load } }),
            .arena = .init(testing.allocator),
        };
        errdefer self.deinit();
        for ([_][2][]const u8{ .{ "Page.enable", "{}" }, .{ "Network.enable", "{}" }, .{ "Page.setLifecycleEventsEnabled", "{\"enabled\":true}" } }) |one| _ = try self.call(one[0], one[1]);
        while (self.engine.popDevToolsEvent()) |text| testing.allocator.free(text);
        try self.engine.navigateHtml(site, markup);
        try self.rest();
    }

    fn deinit(self: *World) void {
        self.arena.deinit();
        self.engine.deinit();
    }

    /// Lets everything load, and collects what clients hear of it.
    fn rest(self: *World) !void {
        for (0..4) |_| _ = try self.engine.tickTimers(10);
        const arena = self.arena.allocator();
        while (self.engine.popDevToolsEvent()) |text| {
            defer testing.allocator.free(text);
            try self.events.append(arena, (try std.json.parseFromSliceLeaky(Value, arena, text, .{ .allocate = .alloc_always })).object);
        }
    }

    fn run(self: *World, source: []const u8) !void {
        self.events.clearRetainingCapacity();
        _ = try self.engine.evalJs(source);
        try self.rest();
    }

    fn call(self: *World, method: []const u8, params: []const u8) !ObjectMap {
        const arena = self.arena.allocator();
        const text = try self.engine.devtoolsDispatch(arena, try std.fmt.allocPrint(arena, "{{\"id\":1,\"method\":\"{s}\",\"params\":{s}}}", .{ method, params }));
        return (try std.json.parseFromSliceLeaky(Value, arena, text, .{})).object.get("result").?.object;
    }

    /// Sends a frame to an address. The client has no answer yet.
    fn go(self: *World, frame: []const u8, url: []const u8) !void {
        self.events.clearRetainingCapacity();
        const arena = self.arena.allocator();
        const text = try self.engine.devtoolsDispatch(arena, try std.fmt.allocPrint(arena, "{{\"id\":7,\"method\":\"Page.navigate\",\"params\":{{\"frameId\":\"{s}\",\"url\":\"{s}\"}}}}", .{ frame, url }));
        try testing.expectEqualStrings("", text);
    }

    fn refusal(self: *World, frame: []const u8, url: []const u8) ![]const u8 {
        const arena = self.arena.allocator();
        const text = try self.engine.devtoolsDispatch(arena, try std.fmt.allocPrint(arena, "{{\"id\":7,\"method\":\"Page.navigate\",\"params\":{{\"frameId\":\"{s}\",\"url\":\"{s}\"}}}}", .{ frame, url }));
        const given = try std.json.parseFromSliceLeaky(Value, arena, text, .{});
        return given.object.get("error").?.object.get("message").?.string;
    }

    /// The only answer that came later.
    fn answer(self: *World) !ObjectMap {
        try self.rest();
        var found: ?ObjectMap = null;
        for (self.events.items) |event| if (event.get("id")) |id| {
            try testing.expectEqual(7, id.integer);
            try testing.expect(found == null);
            found = event.get("result").?.object;
        };
        return found orelse error.NoAnswer;
    }

    /// The parameters of the only event of that name that has `text` somewhere.
    fn only(self: *World, method: []const u8, text: []const u8) !ObjectMap {
        var found: ?ObjectMap = null;
        for (self.events.items) |event| {
            const params = event.get("params") orelse continue;
            if (!std.mem.eql(u8, event.get("method").?.string, method)) continue;
            if (std.mem.indexOf(u8, try std.json.Stringify.valueAlloc(self.arena.allocator(), params, .{}), text) == null) continue;
            if (found != null) return error.MoreThanOne;
            found = params.object;
        }
        return found orelse {
            for (self.events.items) |event| std.debug.print("{f}\n", .{std.json.fmt(Value{ .object = event }, .{})});
            std.debug.print("no {s} with {s}\n", .{ method, text });
            return error.NoEvent;
        };
    }

    fn count(self: *const World, method: []const u8) usize {
        var n: usize = 0;
        for (self.events.items) |event| if (event.get("method")) |name| {
            n += @intFromBool(std.mem.eql(u8, name.string, method));
        };
        return n;
    }

    /// The members of the frame tree of the page.
    fn tree(self: *World) !ObjectMap {
        return (try self.call("Page.getFrameTree", "{}")).get("frameTree").?.object;
    }
};

fn eql(expected: []const u8, map: ObjectMap, name: []const u8) !void {
    errdefer std.debug.print("{s} in {f}\n", .{ name, std.json.fmt(Value{ .object = map }, .{}) });
    const found = map.get(name) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(expected, found.string);
}

test "each request has the frame and the loader of its document" {
    var world: World = undefined;
    try world.init("<iframe src=outer name=first></iframe><script>fetch('/of-page').catch(() => 0)</script>");
    defer world.deinit();
    const outer = (try world.only("Page.frameAttached", "\"parentFrameId\":\"" ++ main ++ "\"")).get("frameId").?.string;
    const inner = (try world.only("Page.frameAttached", try std.fmt.allocPrint(world.arena.allocator(), "\"parentFrameId\":\"{s}\"", .{outer}))).get("frameId").?.string;
    try testing.expect(!std.mem.eql(u8, outer, inner));

    for ([_]struct { []const u8, []const u8, []const u8, []const u8 }{
        .{ "outer", outer, main, "of-outer" },
        .{ "inner", inner, outer, "of-inner" },
    }) |case| {
        const name, const frame, const parent, const own = case;
        const url = try std.mem.concat(world.arena.allocator(), u8, &.{ site, name });
        const quoted = try std.fmt.allocPrint(world.arena.allocator(), "\"url\":\"{s}\"", .{url});
        const asked = try world.only("Network.requestWillBeSent", quoted);
        const loader = asked.get("loaderId").?.string;
        try eql("Document", asked, "type");
        try eql(frame, asked, "frameId");
        try eql(url, asked, "documentURL");
        // By that clients know the request of a document.
        try eql(loader, asked, "requestId");
        const came = try world.only("Network.responseReceived", quoted);
        try eql(frame, came, "frameId");
        try eql(loader, came, "loaderId");
        const shown = (try world.only("Page.frameNavigated", quoted)).get("frame").?.object;
        try eql(frame, shown, "id");
        try eql(parent, shown, "parentId");
        try eql(loader, shown, "loaderId");
        const other = try world.only("Network.requestWillBeSent", try std.mem.concat(world.arena.allocator(), u8, &.{ site, own }));
        try eql("Fetch", other, "type");
        try eql(frame, other, "frameId");
        try eql(loader, other, "loaderId");
        try eql(url, other, "documentURL");
        const step = try std.fmt.allocPrint(world.arena.allocator(), "\"frameId\":\"{s}\",\"loaderId\":\"{s}\",\"name\":\"load\"", .{ frame, loader });
        _ = try world.only("Page.lifecycleEvent", step);
        _ = try world.only("Page.frameStoppedLoading", frame);
    }
    const own = try world.only("Network.requestWillBeSent", "of-page");
    try eql(main, own, "frameId");
    try eql("loader-2", own, "loaderId");
    const page = (try world.only("Page.frameNavigated", "\"id\":\"" ++ main ++ "\"")).get("frame").?.object;
    try testing.expect(page.get("parentId") == null);
    try testing.expect(page.get("name") == null);
    try eql("first", (try world.only("Page.frameNavigated", "/outer")).get("frame").?.object, "name");

    const tree = try world.tree();
    try eql(main, tree.get("frame").?.object, "id");
    const first = tree.get("childFrames").?.array.items;
    try testing.expectEqual(1, first.len);
    try eql(outer, first[0].object.get("frame").?.object, "id");
    try eql("first", first[0].object.get("frame").?.object, "name");
    const second = first[0].object.get("childFrames").?.array.items;
    try testing.expectEqual(1, second.len);
    try eql(inner, second[0].object.get("frame").?.object, "id");
    try eql(site ++ "inner", second[0].object.get("frame").?.object, "url");
    try testing.expect(second[0].object.get("childFrames") == null);
}

test "a frame keeps its name when it shows something else, and is gone with its element" {
    var world: World = undefined;
    try world.init("<iframe src=outer></iframe>");
    defer world.deinit();
    const outer = (try world.only("Page.frameAttached", "\"parentFrameId\":\"" ++ main ++ "\"")).get("frameId").?.string;
    const loader = (try world.only("Network.requestWillBeSent", "\"url\":\"" ++ site ++ "outer\"")).get("loaderId").?.string;

    try world.run("frames[0].location.hash = 'here'");
    const moved = try world.only("Page.navigatedWithinDocument", "here");
    try eql(outer, moved, "frameId");
    try eql(site ++ "outer#here", moved, "url");

    try world.run("frames[0].location = '/next'");
    // The frame in it has gone, not this one.
    try testing.expectEqual(1, world.count("Page.frameDetached"));
    try testing.expect(!std.mem.eql(u8, outer, (try world.only("Page.frameDetached", "")).get("frameId").?.string));
    const shown = (try world.only("Page.frameNavigated", site ++ "next")).get("frame").?.object;
    try eql(outer, shown, "id");
    try testing.expect(!std.mem.eql(u8, loader, shown.get("loaderId").?.string));
    const picture = try world.only("Network.requestWillBeSent", site ++ "picture");
    try eql("Image", picture, "type");
    try eql(outer, picture, "frameId");
    try eql(shown.get("loaderId").?.string, picture, "loaderId");

    try world.run("document.querySelector('iframe').remove()");
    try testing.expectEqual(1, world.count("Page.frameDetached"));
    try eql(outer, try world.only("Page.frameDetached", ""), "frameId");
    try testing.expect((try world.tree()).get("childFrames") == null);
}

test "a frame that comes in markup is attached once and asks once" {
    var world: World = undefined;
    try world.init("<iframe src=next></iframe>");
    defer world.deinit();
    for ([_][]const u8{
        "document.body.innerHTML = '<iframe src=next></iframe>'",
        "document.body.firstChild.outerHTML = '<iframe src=next></iframe>'",
        "document.body.insertAdjacentHTML('beforeend', '<iframe src=next></iframe>')",
    }, [_]usize{ 1, 1, 0 }) |source, gone| {
        try world.run(source);
        try testing.expectEqual(gone, world.count("Page.frameDetached"));
        const frame = (try world.only("Page.frameAttached", "")).get("frameId").?.string;
        try eql(frame, try world.only("Network.requestWillBeSent", "\"Document\""), "frameId");
    }
}

test "a frame without a document of a server" {
    var world: World = undefined;
    try world.init("<iframe></iframe>");
    defer world.deinit();
    const blank = (try world.only("Page.frameAttached", "")).get("frameId").?.string;
    const shown = (try world.only("Page.frameNavigated", "about:blank")).get("frame").?.object;
    try eql(blank, shown, "id");
    try testing.expectEqual(1, world.count("Network.requestWillBeSent"));
    // Its scripts are those of the page, and its requests are its own.
    try world.run("frames[0].fetch('/of-blank').catch(() => 0)");
    const asked = try world.only("Network.requestWillBeSent", "of-blank");
    try eql(blank, asked, "frameId");
    try eql(shown.get("loaderId").?.string, asked, "loaderId");

    // Of one that scripts of the page may not look into clients hear the same.
    try world.run("document.body.append(Object.assign(document.createElement('iframe'), { src: 'https://other.example/', name: 'far' }))");
    const hidden = (try world.only("Page.frameAttached", "")).get("frameId").?.string;
    try eql(hidden, try world.only("Network.requestWillBeSent", "\"Document\""), "frameId");
    const far = (try world.only("Page.frameNavigated", "")).get("frame").?.object;
    try eql(hidden, far, "id");
    try eql("https://other.example/", far, "url");
    const own = try world.only("Network.requestWillBeSent", "of-other");
    try eql(hidden, own, "frameId");
    try eql(far.get("loaderId").?.string, own, "loaderId");
    const children = (try world.tree()).get("childFrames").?.array.items;
    try testing.expectEqual(2, children.len);
    try eql(hidden, children[1].object.get("frame").?.object, "id");
    try eql("far", children[1].object.get("frame").?.object, "name");
}

test "a client sends a frame to another address" {
    var world: World = undefined;
    try world.init("<iframe src=outer></iframe>");
    defer world.deinit();
    const outer = (try world.only("Page.frameAttached", "\"parentFrameId\":\"" ++ main ++ "\"")).get("frameId").?.string;
    const inner = (try world.only("Page.frameAttached", try std.fmt.allocPrint(world.arena.allocator(), "\"parentFrameId\":\"{s}\"", .{outer}))).get("frameId").?.string;

    try world.go(outer, site ++ "next");
    const there = try world.answer();
    try eql(outer, there, "frameId");
    try testing.expect(there.get("errorText") == null);
    const shown = (try world.only("Page.frameNavigated", site ++ "next")).get("frame").?.object;
    try eql(there.get("loaderId").?.string, shown, "loaderId");
    try eql(site, (try world.tree()).get("frame").?.object, "url");

    // Within the document.
    world.events.clearRetainingCapacity();
    const moved = try world.call("Page.navigate", try std.fmt.allocPrint(world.arena.allocator(), "{{\"frameId\":\"{s}\",\"url\":\"" ++ site ++ "next#a\"}}", .{outer}));
    try eql(outer, moved, "frameId");
    try testing.expect(moved.get("loaderId") == null);
    try world.rest();
    try eql(outer, try world.only("Page.navigatedWithinDocument", "next#a"), "frameId");

    for ([_][2][]const u8{
        .{ site ++ "missing", "net::ERR_FAILED" },
        .{ site ++ "denied", "net::ERR_BLOCKED_BY_RESPONSE" },
        .{ "https://other.example/denied", "net::ERR_BLOCKED_BY_RESPONSE" },
    }) |case| {
        try world.go(outer, case[0]);
        const failed = try world.answer();
        try eql(case[1], failed, "errorText");
        try testing.expect(failed.get("loaderId") == null);
        // It is still there, and can go on.
        try world.go(outer, "about:blank");
        try testing.expect((try world.answer()).get("errorText") == null);
        try eql(outer, (try world.only("Page.frameNavigated", "about:blank")).get("frame").?.object, "id");
    }

    // What takes the frame along, or lets it show something else.
    for ([_][]const u8{ "frames[0].location = '/next'", "document.querySelector('iframe').src = 'next'", "document.querySelector('iframe').remove()" }) |source| {
        errdefer std.debug.print("{s}\n", .{source});
        try world.go(outer, site ++ "outer");
        _ = try world.engine.evalJs(source);
        try eql("net::ERR_ABORTED", try world.answer(), "errorText");
    }
    for ([_][]const u8{ outer, inner, main ++ "-99" }) |gone| try testing.expectEqualStrings("No frame with given id found", try world.refusal(gone, site));
}

test "the second address that a client sends a frame to is the one it gets" {
    var world: World = undefined;
    try world.init("<iframe></iframe>");
    defer world.deinit();
    const frame = (try world.only("Page.frameAttached", "")).get("frameId").?.string;
    try world.go(frame, site ++ "outer");
    try world.go(frame, site ++ "next");
    try world.rest();
    var answers: [2]ObjectMap = undefined;
    var count: usize = 0;
    for (world.events.items) |event| if (event.get("result")) |result| {
        try testing.expect(count < answers.len);
        answers[count] = result.object;
        count += 1;
    };
    try testing.expectEqual(2, count);
    try eql("net::ERR_ABORTED", answers[0], "errorText");
    try testing.expect(answers[1].get("errorText") == null);
    const shown = (try world.only("Page.frameNavigated", "")).get("frame").?.object;
    try eql(site ++ "next", shown, "url");
    try eql(answers[1].get("loaderId").?.string, shown, "loaderId");
}

test "a client cannot send a frame where the page itself cannot go" {
    var world: World = undefined;
    try world.init("<iframe></iframe>");
    defer world.deinit();
    const frame = (try world.only("Page.frameAttached", "")).get("frameId").?.string;
    world.engine.setSsrfMode(.public_web);
    world.events.clearRetainingCapacity();
    for ([_][]const u8{ "http://127.0.0.1/", "http://169.254.169.254/latest", "file:///etc/hostname" }) |url| {
        errdefer std.debug.print("{s}\n", .{url});
        try testing.expectEqualStrings("Navigation blocked by SSRF policy", try world.refusal(frame, url));
    }
    try world.rest();
    try testing.expectEqual(0, world.count("Network.requestWillBeSent"));
}

test "a client that sends a frame somewhere hears when the page goes" {
    var world: World = undefined;
    try world.init("<iframe></iframe><iframe></iframe>");
    defer world.deinit();
    const children = (try world.tree()).get("childFrames").?.array.items;
    for (children) |child| try world.go(child.object.get("frame").?.object.get("id").?.string, site ++ "outer");
    try world.engine.navigateHtml(site, "");
    try world.rest();
    var count: usize = 0;
    for (world.events.items) |event| if (event.get("result")) |result| {
        try eql("net::ERR_ABORTED", result.object, "errorText");
        count += 1;
    };
    try testing.expectEqual(2, count);
}

test "a client cannot send a frame where the policy of the page does not let it" {
    var world: World = undefined;
    try world.init("<meta http-equiv=content-security-policy content=\"frame-src https://site.example/next\"><iframe></iframe>");
    defer world.deinit();
    const frame = (try world.only("Page.frameAttached", "")).get("frameId").?.string;
    try world.go(frame, site ++ "outer");
    try eql("net::ERR_FAILED", try world.answer(), "errorText");
    try testing.expectEqual(0, world.count("Network.responseReceived"));
    try world.go(frame, site ++ "next");
    try testing.expect((try world.answer()).get("errorText") == null);
}

test "a frame with a script for an address has navigated nowhere" {
    var world: World = undefined;
    try world.init("<iframe src=' JavaScript:void(0)'></iframe>");
    defer world.deinit();
    const frame = (try world.only("Page.frameAttached", "")).get("frameId").?.string;
    const step = try std.fmt.allocPrint(world.arena.allocator(), "\"frameId\":\"{s}\"", .{frame});
    _ = try world.only("Page.lifecycleEvent", try std.fmt.allocPrint(world.arena.allocator(), "{s},\"loaderId\":\"{s}\",\"name\":\"load\"", .{ step, (try world.tree()).get("childFrames").?.array.items[0].object.get("frame").?.object.get("loaderId").?.string }));
    // Only the page.
    try testing.expectEqual(1, world.count("Page.frameNavigated"));
    try world.run("document.querySelector('iframe').srcdoc = '<p>new'");
    try eql("about:srcdoc", (try world.only("Page.frameNavigated", "")).get("frame").?.object, "url");
}

test "no event about a frame is lost, however many there are" {
    var world: World = undefined;
    try world.init("");
    defer world.deinit();
    try world.run("for (let i = 0; i < 1500; i++) { const f = document.createElement('iframe'); f.sandbox = ''; document.body.append(f); f.remove() }");
    try testing.expectEqual(1500, world.count("Page.frameAttached"));
    try testing.expectEqual(1500, world.count("Page.frameDetached"));
}
