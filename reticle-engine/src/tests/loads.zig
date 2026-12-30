//! Files that a page asks its host for.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const loads = engine_mod.loads;
const testing = std.testing;

const page_url = "https://site.example/dir/page?q#f";

/// Answers with the address that was asked for. The path says how.
const Host = struct {
    waiting: [8]u64 = undefined,
    count: usize = 0,
    blocking: usize = 0,
    asked: usize = 0,
    /// Of the last answer, which the engine copies after `load`.
    header: engine_mod.FetchHeader = undefined,

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        self.asked += 1;
        if (request.is_blocking) self.blocking += 1;
        if (std.mem.indexOf(u8, request.url, "gone") != null) return error.NotFound;
        if (std.mem.indexOf(u8, request.url, "late") != null) {
            self.waiting[self.count] = request.id;
            self.count += 1;
            return .later;
        }
        self.header = .{ .name = "X-Kind", .value = @tagName(request.kind) };
        return .{ .answer = .{ .body = request.url, .headers = (&self.header)[0..1] } };
    }

    fn open(self: *Host, html: []const u8) !BrowserEngine {
        var limits: engine_mod.EngineLimits = .{};
        limits.js.heap.stress = true;
        var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits, .loader = .{ .ctx = self, .load = load } });
        errdefer engine.deinit();
        try engine.navigateHtml(page_url, html);
        return engine;
    }
};

/// Tells the element, whose `alt` becomes what came.
fn show(engine: *BrowserEngine, load: *loads.Load) anyerror!void {
    const response = load.response orelse return engine.fireAt(load.node, .@"error");
    const text = try std.mem.concat(testing.allocator, u8, &.{ response.header("x-kind") orelse "", " ", response.body });
    defer testing.allocator.free(text);
    try engine.dom().setAttribute(load.node, "alt", text);
    try engine.fireAt(load.node, .load);
}

fn ask(engine: *BrowserEngine, id: []const u8, raw: []const u8) !u64 {
    const node = engine.dom().getElementById(id).?;
    const url = (try engine.resolveUrl(raw)).?;
    defer testing.allocator.free(url);
    return engine.requestLoad(.{ .kind = .image, .node = node, .url = url, .rules = null, .finish = show });
}

fn expectJs(engine: *BrowserEngine, script: []const u8, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, (try engine.evalJs(script)).string.bytes);
}

const page =
    \\<!doctype html><head><base href="/base/x"></head><img id=a><img id=b><img id=c><img id=d>
    \\<script>var seen = []; for (const i of document.images) i.onload = i.onerror = (e) => seen.push(i.id + ' ' + e.type + ' ' + (i.getAttribute('alt') || '') + e.bubbles + e.isTrusted)</script>
;

test "what follows from a file runs in the order of the requests, unless one is late" {
    var host: Host = .{};
    var engine = try host.open(page);
    defer engine.deinit();
    _ = try ask(&engine, "a", "one#f");
    _ = try ask(&engine, "b", "/late");
    _ = try ask(&engine, "c", "gone");
    _ = try ask(&engine, "d", "data:text/plain,two");
    try testing.expectEqual(4, engine.openLoads());
    try expectJs(&engine, "seen.join()", "");
    try testing.expectEqual(3, try engine.tickTimers(0));
    try expectJs(&engine, "seen.join()", "a load image https://site.example/base/onefalsetrue,c error falsetrue,d load  twofalsetrue");
    try testing.expectEqual(1, engine.openLoads());

    try testing.expectEqual(0, try engine.tickTimers(100));
    try engine.finishLoad(host.waiting[0] + 100, null);
    try engine.finishLoad(host.waiting[0], .{ .body = "three" });
    try engine.finishLoad(host.waiting[0], .{ .body = "four" });
    try expectJs(&engine, "seen.length + ''", "3");
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "seen[3]", "b load  threefalsetrue");
    try testing.expectEqual(3, host.asked);
}

test "files that are wanted in order wait for each other only" {
    var host: Host = .{};
    var engine = try host.open(page);
    defer engine.deinit();
    for ([_]struct { []const u8, []const u8, bool }{ .{ "a", "https://a/late", true }, .{ "b", "https://a/2", true }, .{ "c", "", false }, .{ "d", "https://a/4", true } }) |wanted| {
        const id, const url, const in_order = wanted;
        _ = try engine.requestLoad(.{ .kind = .script, .node = engine.dom().getElementById(id).?, .url = url, .in_order = in_order, .rules = null, .finish = show });
    }
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "seen.join()", "c error falsetrue");
    try engine.finishLoad(host.waiting[0], null);
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "seen.map((s) => s[0]).join()", "c,a,b,d");
}

test "a request that is cancelled or whose page has gone is not answered" {
    var host: Host = .{};
    var engine = try host.open(page);
    defer engine.deinit();
    const first = try ask(&engine, "a", "one");
    _ = try ask(&engine, "b", "late");
    engine.cancelLoad(first);
    engine.cancelLoad(first);
    try testing.expectEqual(0, try engine.tickTimers(0));
    try testing.expectEqual(1, host.count);
    try engine.navigateHtml(page_url, page);
    try testing.expectEqual(0, engine.openLoads());
    try engine.finishLoad(host.waiting[0], .{ .body = "one" });
    try testing.expectEqual(0, try engine.tickTimers(0));
    try expectJs(&engine, "seen.join()", "");
}

test "an element that only its request leads to stays until the end" {
    var host: Host = .{};
    var engine = try host.open("<!doctype html><script>var seen = ''; (() => { const i = document.createElement('img'); i.id = 'x'; document.body.append(i); i.onload = () => { seen = i.getAttribute('alt'); const more = {}; for (let n = 0; n < 9; n++) more[n] = [n]; } })()</script>");
    defer engine.deinit();
    _ = try ask(&engine, "x", "late");
    _ = try engine.evalJs("document.images[0].remove()");
    _ = try engine.tickTimers(0);
    _ = try engine.evalJs("for (let n = 0; n < 9; n++) ({ n }); 1");
    try engine.finishLoad(host.waiting[0], .{ .body = "came" });
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "seen", " came");
}

test "the parser gets a file at once or not at all" {
    var host: Host = .{};
    var engine = try host.open(page);
    defer engine.deinit();
    var response = (try engine.loadNow(.script, "https://site.example/s#f", .none, null)).?;
    defer response.deinit(testing.allocator);
    try testing.expectEqualStrings("https://site.example/s", response.body);
    try testing.expectEqualStrings("script", response.header("x-kind").?);
    try testing.expectEqual(null, try engine.loadNow(.script, "https://site.example/late", .none, null));
    try testing.expectEqual(null, try engine.loadNow(.script, "https://site.example/gone", .none, null));
    try testing.expectEqual(3, host.blocking);
}

test "without a loader every request fails" {
    var engine = try BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    _ = try ask(&engine, "a", "one");
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "seen.join()", "a error falsetrue");
}

test "removing the last waiting image completes the window once" {
    var host: Host = .{};
    var engine = try host.open("<!doctype html><img src=late><script>var n=0; onload=()=>n++</script>");
    defer engine.deinit();
    try testing.expectEqual(1, host.count);
    try expectJs(&engine, "[document.readyState,n].join()", "interactive,0");
    _ = try engine.evalJs("document.images[0].remove()");
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "[document.readyState,n].join()", "complete,1");
    try engine.finishLoad(host.waiting[0], .{ .body = "late" });
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "[document.readyState,n].join()", "complete,1");
}

test "cancelling a delaying load wakes the page without a reply" {
    var host: Host = .{};
    var engine = try host.open("<!doctype html><img src=late><script>var n=0; onload=()=>n++</script>");
    defer engine.deinit();
    try testing.expectEqual(1, host.count);
    engine.cancelLoad(host.waiting[0]);
    engine.cancelLoad(host.waiting[0]);
    try testing.expectEqual(0, engine.nextDueMs().?);
    _ = try engine.tickTimers(0);
    try engine.finishLoad(host.waiting[0], null);
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "[document.readyState,n].join()", "complete,1");
}
