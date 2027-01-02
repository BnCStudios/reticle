//! What `<img>`, `<link>`, `<style>` and `<iframe>` elements load, and the events of the window.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const loads = engine_mod.loads;
const testing = std.testing;

const page_url = "https://site.example/dir/page";
const png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";
const svg = "<svg xmlns='http://www.w3.org/2000/svg' width='30' height='20'><rect width='30' height='20' fill='red'/></svg>";

/// Answers by the end of the path: `NAME.css` sets the width of `#NAME`, `.svg` is an image.
const Host = struct {
    waiting: [16]u64 = undefined,
    count: usize = 0,
    asked: std.ArrayList(u8) = .empty,
    buf: [128]u8 = undefined,
    headers: [2]engine_mod.FetchHeader = undefined,

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        const name = request.url[std.mem.lastIndexOfScalar(u8, request.url, '/').? + 1 ..];
        try self.asked.print(testing.allocator, "{s}{s} ", .{ name, if (request.is_blocking) "!" else "" });
        if (std.mem.startsWith(u8, name, "gone")) return .failed;
        if (std.mem.startsWith(u8, name, "late")) {
            self.waiting[self.count] = request.id;
            self.count += 1;
            return .later;
        }
        return .{ .answer = try self.answer(name) };
    }

    fn answer(self: *Host, name: []const u8) !loads.Answer {
        const dot = std.mem.indexOfScalar(u8, name, '.') orelse name.len;
        const end = name[dot..];
        const kind = if (std.mem.eql(u8, end, ".css")) "text/css" else if (std.mem.eql(u8, end, ".svg")) "image/svg+xml" else "text/plain";
        self.headers = .{ .{ .name = "content-type", .value = kind }, .{ .name = "access-control-allow-origin", .value = "https://site.example" } };
        return .{
            .status = if (std.mem.startsWith(u8, name, "404")) 404 else 200,
            .headers = self.headers[0..if (std.mem.startsWith(u8, name, "shared")) 2 else 1],
            .body = if (std.mem.eql(u8, end, ".svg")) svg else try std.fmt.bufPrint(&self.buf, "#{s} {{ width: 77px }}", .{name[0..dot]}),
        };
    }

    fn finish(self: *Host, engine: *BrowserEngine, i: usize, name: ?[]const u8) !void {
        try engine.finishLoad(self.waiting[i], if (name) |known| try self.answer(known) else null);
        _ = try engine.tickTimers(0);
    }

    fn open(self: *Host, html: []const u8) !BrowserEngine {
        return self.openWith(html, .{});
    }

    fn openWith(self: *Host, html: []const u8, headers: engine_mod.security.ResponseHeaders) !BrowserEngine {
        var limits: engine_mod.EngineLimits = .{};
        limits.js.heap.stress = true;
        var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits, .loader = .{ .ctx = self, .load = load } });
        errdefer engine.deinit();
        try engine.navigateHtmlWithHeaders(page_url, html, headers);
        return engine;
    }

    fn expectAsked(self: *Host, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, std.mem.trimEnd(u8, self.asked.items, " "));
        self.asked.clearRetainingCapacity();
    }

    fn deinit(self: *Host) void {
        self.asked.deinit(testing.allocator);
    }
};

fn expectJs(engine: *BrowserEngine, script: []const u8, expected: []const u8) !void {
    const wrapped = try std.fmt.allocPrint(testing.allocator, "String({s})", .{script});
    defer testing.allocator.free(wrapped);
    try testing.expectEqualStrings(expected, (try engine.evalJs(wrapped)).string.bytes);
}

fn run(engine: *BrowserEngine, script: []const u8) !void {
    _ = try engine.evalJs(script);
    _ = try engine.tickTimers(0);
}

/// Has `seen`, which takes the name and type of every event of the elements in the document. Those
/// with an id of one letter are globals.
const listening =
    \\<script>var seen = []; const see = (e) => seen.push((e.target.id || e.target.nodeName || 'window') + ' ' + e.type);
    \\for (const to of [document, window]) to.addEventListener('load', see, true);
    \\document.addEventListener('error', see, true);
    \\for (const id of 'abcdefilmnoqrs') Object.defineProperty(window, id, { configurable: true, get: () => document.getElementById(id), set(value) { Object.defineProperty(window, id, { value }) } });
    \\const take = () => seen.splice(0).join();</script>
;

test "the window loads after everything in the document, in the order of HTML" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++
        \\<script>const note = (t) => (e) => seen.push(t + ' ' + document.readyState + (e.persisted ?? ''));
        \\document.onreadystatechange = note('state'); document.addEventListener('DOMContentLoaded', note('content'));
        \\addEventListener('load', note('load')); onpageshow = note('pageshow'); addEventListener('load', () => Promise.resolve().then(() => seen.push('after')));</script>
        \\<link id=l rel=stylesheet href=a.css><style id=s>p{}</style><img id=i src=late.svg><iframe id=f src=x></iframe><p id=a>
    );
    defer engine.deinit();
    try expectJs(&engine, "take()", "state interactive,content interactive,l load,s load,f load");
    try expectJs(&engine, "document.readyState", "interactive");
    try host.finish(&engine, 0, "late.svg");
    try expectJs(&engine, "take()", "i load,state complete,#document load,load complete,after,pageshow completefalse");
}

test "an image tells how loading it went and how large it is" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++ "<img id=a src=late.svg><img id=b src=gone><img id=c src='" ++ png ++ "' width=40><img id=d src=''><img id=e><img id=f src=x.txt><img id=g src=404.svg><template><img src=t.svg></template>");
    defer engine.deinit();
    try host.expectAsked("late.svg gone x.txt 404.svg");
    const facts = "[...document.images].map((i) => [i.id, i.complete, i.naturalWidth, i.naturalHeight, i.width].join(' ')).join()";
    try expectJs(&engine, "take()", "b error,c load,d error,f error,g load");
    try expectJs(&engine, facts, "a false 0 0 0,b true 0 0 0,c true 1 1 40,d true 0 0 0,e true 0 0 0,f true 0 0 0,g true 30 20 30");
    try host.finish(&engine, 0, "late.svg");
    try expectJs(&engine, "[a.complete, a.naturalWidth, a.naturalHeight, a.width, a.offsetHeight, a.currentSrc]", "true,30,20,30,20,https://site.example/dir/late.svg");
    try expectJs(&engine, "[a.src, e.src, d.currentSrc]", "https://site.example/dir/late.svg,,");
}

test "an SVG image without a size, or one that cannot be drawn, still has a natural size" {
    var host: Host = .{};
    defer host.deinit();
    const start = "<img src=\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' ";
    var engine = try host.open("<!doctype html>" ++ start ++ "></svg>\">" ++ start ++ "viewBox='0 0 600 200'></svg>\" style='display: none'>" ++
        start ++ "width='8' height='4'><g id='a'><use href='%23a'/></g></svg>\">");
    defer engine.deinit();
    try expectJs(&engine, "[...document.images].map((i) => [i.naturalWidth, i.naturalHeight, i.width, i.height].join(' ')).join()", "300 150 300 150,300 100 300 100,8 4 8 4");
}

test "an image that gets another address forgets the earlier one" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++ "<img id=a src=late1.svg>");
    defer engine.deinit();
    try run(&engine, "a.src = 'late2.svg'");
    try host.finish(&engine, 0, "late1.svg");
    try expectJs(&engine, "[take(), a.complete]", ",false");
    try host.finish(&engine, 1, null);
    try expectJs(&engine, "[take(), a.complete, a.currentSrc]", "a error,#document load,true,https://site.example/dir/late2.svg");

    // Only the last of several, and nothing for one that has none any more.
    try run(&engine, "a.src = 'x.svg'; a.src = 'gone'; a.src = 'y.svg'");
    try expectJs(&engine, "[take(), a.naturalWidth]", "a load,30");
    try run(&engine, "a.src = 'gone'; a.removeAttribute('src')");
    try expectJs(&engine, "[take(), a.complete, a.naturalWidth, a.width, a.currentSrc]", ",true,0,0,");
    host.asked.clearRetainingCapacity();
    // The document has this one already.
    try expectJs(&engine, "(a.src = 'y.svg', [a.complete, a.naturalWidth, take()])", "true,30,");
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "take()", "a load");
    try run(&engine, "document.body.append(a)");
    try expectJs(&engine, "take()", "");
    try host.expectAsked("");
}

test "new Image loads outside the document and nobody has to keep it" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening);
    defer engine.deinit();
    _ = try engine.evalJs("take()");
    try expectJs(&engine, "(() => { const i = new Image(30, -1); return [i instanceof HTMLImageElement, i.constructor.name, i.outerHTML, i.width, i.height, Image.prototype === HTMLImageElement.prototype, i.isConnected] })()", "true,HTMLImageElement,<img width=\"30\" height=\"0\">,30,0,true,false");
    try expectJs(&engine, "(() => { try { Image() } catch (e) { return e } })()", "TypeError: Failed to construct 'Image': Please use the 'new' operator, this DOM object constructor cannot be called as a function.");
    try expectJs(&engine, "(() => { class Mine extends Image { name2 = 1 } const i = new Mine(5); return [i instanceof Mine, i.name2, i.width] })()", "true,1,5");
    _ = try engine.evalJs("(() => { const i = new Image(); i.onload = () => seen.push('loaded ' + i.naturalWidth); i.src = 'late.svg' })(); (() => { const i = new Image(); i.onerror = () => seen.push('failed'); i.src = 'gone' })()");
    _ = try engine.tickTimers(0);
    try host.finish(&engine, 0, "late.svg");
    try expectJs(&engine, "take()", "failed,loaded 30");
}

test "decode waits for the image" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++ "<img id=a src=late.svg><img id=b src=late2.svg><img id=c src=gone><img id=d>");
    defer engine.deinit();
    try run(&engine, "take(); for (const i of document.images) i.decode().then((v) => seen.push(i.id + v), (e) => seen.push(i.id + ' ' + e.name + (e instanceof DOMException)))");
    try expectJs(&engine, "take()", "c EncodingErrortrue,d EncodingErrortrue");
    try host.finish(&engine, 0, "late.svg");
    try expectJs(&engine, "take()", "a load,aundefined");
    try expectJs(&engine, "(() => { try { b.src = { toString() { throw 7 } } } catch (e) { return e } })()", "7");
    try expectJs(&engine, "b.src = 'late3.svg'", "late3.svg");
    try expectJs(&engine, "take()", "b EncodingErrortrue");
    try expectJs(&engine, "(() => { try { HTMLImageElement.prototype.decode.call(document.body) } catch (e) { return e } })()", "TypeError: Illegal invocation");
}

test "a lazy image after an overflowing grid still loads" {
    var host: Host = .{};
    defer host.deinit();
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    try html.appendSlice(testing.allocator, "<!doctype html><div style='display:grid'>");
    for (0..66) |_| try html.appendSlice(testing.allocator, "<i style=\"grid-row:span 1000\"></i>");
    try html.appendSlice(testing.allocator, "</div><img loading=lazy src=x.png>");
    var engine = try host.open(html.items);
    defer engine.deinit();
    try host.expectAsked("x.png");
}

test "a lazy image loads when it is near the screen and does not hold up the window" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++ "<img id=a loading=lazy src=late.svg><div style='height: 5000px'></div><img id=b loading=lazy src=b.svg>");
    defer engine.deinit();
    try host.expectAsked("late.svg");
    try expectJs(&engine, "[take(), b.complete, b.loading, a.decoding]", "#document load,false,lazy,auto");
    try run(&engine, "scrollTo(0, 4500)");
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "[take(), b.complete]", "b load,true");
    try run(&engine, "b.src = 'c.svg'; b.hidden = true");
    _ = try engine.tickTimers(0);
    try host.expectAsked("b.svg");
    try run(&engine, "b.loading = 'eager'");
    try host.expectAsked("c.svg");
}

const widths = "[...document.querySelectorAll('p')].map((p) => p.id + ' ' + getComputedStyle(p).width + ' ' + p.offsetWidth).join()";

test "a linked style sheet applies at its place once it has come" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++
        \\<style>p { width: 10px } #a { width: 1px }</style><link id=l rel="x StyleSheet" href=a.css><style>#b { width: 2px !important }</style>
        \\<link id=m rel=stylesheet href=b.css media=print><link id=n rel=stylesheet href=c.css type=text/plain><link id=o rel=stylesheet href=404.css>
        \\<link id=q rel=stylesheet href=e.txt><link id=r rel='alternate stylesheet' title=x href=c.css><link rel=icon href=i>
        \\<script>seen.push('script')</script>
        \\<p id=a><p id=b><p id=c><p id=e><style>#b { }</style>
    );
    defer engine.deinit();
    try host.expectAsked("a.css! b.css! 404.css! e.txt! c.css!");
    try expectJs(&engine, widths, "a 77px 77,b 2px 2,c 10px 10,e 10px 10");
    try expectJs(&engine, "take().replace(/.*script,/, '')", "STYLE load,l load,STYLE load,m load,o error,q error,r load,STYLE load,#document load");

    try run(&engine, "m.media = 'screen'; b.parentNode.append(l)");
    try expectJs(&engine, widths, "a 77px 77,b 2px 2,c 10px 10,e 10px 10");
    try host.expectAsked("a.css");
    try expectJs(&engine, "take()", "l load");
    try run(&engine, "l.remove(); r.rel = 'stylesheet'");
    try expectJs(&engine, widths, "a 1px 1,b 2px 2,c 77px 77,e 10px 10");
    try run(&engine, "r.href = 'late.css'");
    try expectJs(&engine, widths, "a 1px 1,b 2px 2,c 77px 77,e 10px 10");
    try host.finish(&engine, 0, "e.css");
    try expectJs(&engine, widths, "a 1px 1,b 2px 2,c 10px 10,e 77px 77");
    try run(&engine, "r.disabled = true");
    try expectJs(&engine, widths, "a 1px 1,b 2px 2,c 10px 10,e 10px 10");
}

test "the sheet of a link comes and goes with what the link says" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++ "<link id=l rel=stylesheet href=a.css><p id=a><p id=b>");
    defer engine.deinit();
    _ = try engine.evalJs("l = document.getElementById('l')");
    const state = "[a.offsetWidth === 77, b.offsetWidth === 77, l.sheet && l.sheet.href.slice(-5), document.styleSheets.length]";
    try expectJs(&engine, state, "true,false,a.css,1");
    try expectJs(&engine, "[l.sheet.ownerNode === l, l.sheet.cssRules[0].cssText, document.styleSheets[0] === l.sheet]", "true,#a { width: 77px; },true");
    _ = try engine.evalJs("var first = l.sheet; first.cssRules[0].style.width = '12px'; l.media = 'print'");
    try expectJs(&engine, "[a.offsetWidth, l.sheet === first]", "784,true");
    try expectJs(&engine, "(l.media = 'screen', a.offsetWidth)", "12");

    // The old one stays until the new one is there.
    _ = try engine.evalJs("l.href = 'b.css'");
    try expectJs(&engine, "[a.offsetWidth, l.sheet === first]", "12,true");
    _ = try engine.tickTimers(0);
    try expectJs(&engine, state, "false,true,b.css,1");
    try expectJs(&engine, "[l.sheet === first, first.ownerNode]", "false,");
    try run(&engine, "l.href = 'gone.css'");
    try expectJs(&engine, state, "false,false,,0");

    try run(&engine, "l.href = 'a.css'");
    try expectJs(&engine, state, "true,false,a.css,1");
    for ([_][2][]const u8{ .{ "l.rel = 'icon'", "l.rel = 'stylesheet'" }, .{ "l.disabled = true", "l.disabled = false" }, .{ "l.type = 'x'", "l.type = 'text/css'" }, .{ "l.remove()", "document.head.append(l)" }, .{ "l.removeAttribute('href')", "l.href = 'a.css'" } }) |change| {
        _ = try engine.evalJs(change[0]);
        try expectJs(&engine, state, "false,false,,0");
        _ = try engine.tickTimers(0);
        try expectJs(&engine, state, "false,false,,0");
        // Not the old one again.
        _ = try engine.evalJs(change[1]);
        try expectJs(&engine, state, "false,false,,0");
        _ = try engine.tickTimers(0);
        try expectJs(&engine, state, "true,false,a.css,1");
    }
    try run(&engine, "l.rel = 'alternate stylesheet'");
    try expectJs(&engine, state, "false,false,a.css,1");
}

test "script reads the rules of another origin only if that shares them" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++ "<link id=l rel=stylesheet href=https://other.example/a.css><link id=m rel=stylesheet href='data:text/css,%23b{width:77px}'><link id=n rel=stylesheet crossorigin href=https://other.example/shared.css><link id=o rel=stylesheet crossorigin href=https://other.example/a.css><p id=a><p id=b>");
    defer engine.deinit();
    try expectJs(&engine, "[l, m, n].map((e) => { try { return e.sheet.cssRules.length } catch (x) { return x.name } }).concat(o.sheet, a.offsetWidth, b.offsetWidth)", "SecurityError,1,1,,77,77");
}

test "a link that script makes loads later, and none that went in the meantime" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++ "<p id=a>");
    defer engine.deinit();
    try run(&engine, "take(); var l = document.createElement('link'); l.id = 'l'; l.rel = 'stylesheet'; l.href = 'a.css'");
    try host.expectAsked("");
    _ = try engine.evalJs("document.head.append(l)");
    try expectJs(&engine, widths, "a 784px 784");
    _ = try engine.tickTimers(0);
    try expectJs(&engine, widths, "a 77px 77");
    try expectJs(&engine, "take()", "l load");
    try run(&engine, "l.href = 'late.css'; l.remove()");
    try host.finish(&engine, 0, "a.css");
    try expectJs(&engine, "[take(), a.offsetWidth]", ",784");
    try run(&engine, "for (const [as, rel] of [['image', 'preload'], ['nothing', 'preload'], ['', 'prefetch']]) { const p = document.createElement('link'); p.id = rel + as; p.rel = rel; p.as = as; p.href = 'p.svg'; document.head.append(p) }");
    try expectJs(&engine, "take()", "preloadimage load,prefetch load");
}

test "a style element tells of its text, however often that changed" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening);
    defer engine.deinit();
    try run(&engine, "take(); var s = document.createElement('style'); s.id = 's'; s.textContent = 'p{}'");
    try expectJs(&engine, "take()", "");
    try run(&engine, "document.head.append(s); s.append('a{}'); s.firstChild.data = 'b{}'");
    try expectJs(&engine, "take()", "s load");
    try run(&engine, "s.type = 'text/plain'; s.append('c{}')");
    try expectJs(&engine, "take()", "");
    try run(&engine, "s.type = 'TEXT/CSS'; s.remove()");
    try expectJs(&engine, "take()", "");
}

test "policies stop files before the host hears of them" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.openWith("<!doctype html>" ++ listening ++ "<link id=l rel=stylesheet href=a.css><style id=s>p{}</style><img id=i src=i.svg><p id=a>", .{
        .content_security_policy = "script-src 'unsafe-inline'; style-src 'none'; img-src https://other.example",
    });
    defer engine.deinit();
    try host.expectAsked("");
    try expectJs(&engine, "take()", "l error,s error,i error,#document load");
    try testing.expectEqual(3, engine.cspViolations().len);
    try run(&engine, "i.src = 'https://other.example/x.svg'; l.href = 'b.css'");
    try expectJs(&engine, "take()", "i load,l error");
    try host.expectAsked("x.svg");
    try testing.expectEqual(4, engine.cspViolations().len);

    // Of a data: URL only the scheme is told.
    testing.allocator.free(try engine.devtoolsDispatch(testing.allocator, "{\"id\":1,\"method\":\"Security.enable\"}"));
    try run(&engine, "i.src = 'data:image/png;base64,' + 'A'.repeat(100000)");
    try testing.expectEqualStrings("data", engine.cspViolations()[4].blocked_uri);
    var has_event = false;
    while (engine.popDevToolsEvent()) |event| {
        defer testing.allocator.free(event);
        if (std.mem.indexOf(u8, event, "Security.cspViolation") == null) continue;
        has_event = true;
        try testing.expect(std.mem.indexOf(u8, event, "\"blockedUri\":\"data\"") != null);
    }
    try testing.expect(has_event);
}

test "policies stop what is loaded in advance too" {
    const policy = "default-src 'self'; script-src 'unsafe-inline'; img-src https://other.example";
    for ([_]struct { []const u8, []const u8, []const u8 }{
        .{ policy, "rel=preload as=image", "" },
        .{ policy, "rel=preload as=script", "" },
        .{ policy, "rel=preload as=style", "" },
        .{ policy, "rel=preload as=font", "" },
        .{ policy, "rel=preload as=fetch", "" },
        .{ policy, "rel=preload as=track", "" },
        .{ policy, "rel=prefetch", "" },
        .{ policy, "rel='preload prefetch' as=image", "" },
        .{ "script-src 'unsafe-inline' https://evil.example/f", "rel=preload as=script", "f" },
        .{ "script-src 'nonce-n'", "rel=preload as=script nonce=n", "f" },
        .{ "default-src 'none'; font-src https://evil.example", "rel=preload as=font crossorigin", "f" },
        .{ "default-src 'none'; font-src https://evil.example", "rel=preload as=image", "" },
        .{ "default-src 'none'; font-src https://evil.example", "rel=prefetch", "f" },
        .{ "img-src 'none'", "rel=prefetch", "f" },
    }) |case| {
        errdefer std.debug.print("{s} with {s}\n", .{ case[1], case[0] });
        var host: Host = .{};
        defer host.deinit();
        const html = try std.fmt.allocPrint(testing.allocator, "<!doctype html><link {s} href=https://evil.example/f>", .{case[1]});
        defer testing.allocator.free(html);
        var engine = try host.openWith(html, .{ .content_security_policy = case[0] });
        defer engine.deinit();
        try host.expectAsked(case[2]);
        try testing.expectEqual(@intFromBool(case[2].len == 0), engine.cspViolations().len);
    }

    // From script, as the review had it, and the element hears that it failed.
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.openWith("<!doctype html>" ++ listening, .{ .content_security_policy = "default-src 'self'; script-src 'unsafe-inline'" });
    defer engine.deinit();
    try run(&engine, "take(); for (const rel of ['preload', 'prefetch']) { const l = document.createElement('link'); l.id = rel; l.rel = rel; l.as = 'image'; l.href = 'https://evil.example/?' + encodeURIComponent('a secret'); document.head.append(l); }");
    try host.expectAsked("");
    try expectJs(&engine, "take()", "preload error,prefetch error");
    try testing.expectEqual(2, engine.cspViolations().len);
}

test "a background shows a file that the host gave in advance only if the policies allow it" {
    for ([_]struct { []const u8, u8 }{ .{ "img-src 'self'", 0 }, .{ "img-src 'none'", 255 } }) |case| {
        const policy, const green = case;
        var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 40, .viewport_height = 30, .resources = &.{.{ .url = "x.svg", .bytes = svg }} });
        defer engine.deinit();
        try engine.navigateHtmlWithHeaders(page_url, "<!doctype html><body style='margin: 0'><div style='height: 20px; background: url(x.svg)'>", .{ .content_security_policy = policy });
        const pixels = try engine.renderRgba(testing.allocator);
        defer testing.allocator.free(pixels);
        try testing.expectEqualSlices(u8, &.{ 255, green, green, 255 }, pixels[0..4]);
    }
}

test "a style sheet with the wrong digest does not apply" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++ "<link id=l rel=stylesheet href=a.css integrity='sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='><p id=a>");
    defer engine.deinit();
    try expectJs(&engine, "[take(), a.offsetWidth]", "l error,#document load,784");
}

test "a page cannot give itself the image of another element" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html><img src=x.svg><img id=b src=gone data-zbe-image=0>" ++ listening);
    defer engine.deinit();
    const page = try engine.ensureLayout();
    try testing.expectEqual(1, page.images.items.len);
    try expectJs(&engine, "b.offsetWidth", "0");
}

test "a page that asks for images without end stays usable" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++ "<img id=a>");
    defer engine.deinit();
    engine.state.js.inner.heap.limits.stress = false;
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("for (;;) a.src = 'gone'"));
    try expectJs(&engine, "a.complete", "false");
    try expectJs(&engine, "(() => { for (let i = 0; i < 1500; i++) new Image().src = 'gone' + i })()", "undefined");
    for (0..100) |_| _ = try engine.tickTimers(0);
    try testing.expectEqual(0, engine.openLoads());
}

/// Every turn of it collects.
const churning = "<script>var churn = () => { for (let i = 0; i < 4; i++) ({ i }); };</script>";

test "an image that nothing leads to goes, but not before it has told" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++ churning ++ "<div id=a><img src=x.svg></div>");
    defer engine.deinit();
    _ = try engine.evalJs("take(); churn()");
    const nodes = engine.state.dom.nodes.count;
    _ = try engine.evalJs(
        \\(() => { const i = new Image(); i.onload = () => { churn(); seen.push('image ' + i.naturalWidth); }; i.src = 'late.svg'; })();
        \\(() => { const copy = a.cloneNode(true); copy.firstChild.src = 'late2.svg'; copy.firstChild.onload = (e) => { churn(); seen.push('copy ' + e.target.parentNode.id); }; })();
        \\(() => { const i = new Image(); i.src = 'late3.svg'; i.decode().then(() => { churn(); seen.push('decoded'); }); })();
        \\(() => { const l = document.createElement('link'); l.rel = 'stylesheet'; l.href = 'late.css'; document.head.append(l); l.remove(); })();
        \\churn();
    );
    _ = try engine.tickTimers(0);
    _ = try engine.evalJs("churn()");
    try testing.expectEqual(4, host.count);
    for (0..4) |i| try host.finish(&engine, i, if (i < 3) "late.svg" else "a.css");
    try expectJs(&engine, "take()", "image 30,copy a,decoded");
    _ = try engine.evalJs("churn()");
    try testing.expectEqual(nodes, engine.state.dom.nodes.count);
    try testing.expectEqual(1, engine.state.files.images.count());
    try testing.expectEqual(0, engine.state.files.open.count());
    // The page has the picture still.
    try expectJs(&engine, "(() => { const i = new Image(); i.src = 'late.svg'; return i.naturalWidth; })()", "30");
}

test "a promise of an image that waits keeps the image" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++ churning);
    defer engine.deinit();
    _ = try engine.evalJs("(() => { const i = new Image(); i.loading = 'lazy'; i.src = 'late.svg'; i.decode(); })(); churn(); churn()");
    try testing.expectEqual(1, engine.state.bridge.decodes.items.len);
    try testing.expect(engine.state.dom.get(engine.state.bridge.decodes.items[0].node) != null);
    try testing.expectEqual(1, engine.state.files.images.count());
}

test "what an earlier script dropped does not load" {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open("<!doctype html>" ++ listening ++ churning ++
        \\<script>for (const id of ['x', 'y', 'z']) document.getElementById(id).remove(); churn(); churn();</script>
        \\<img id=x src=x.svg><link id=y rel=stylesheet href=y.css><script>churn()</script><img id=i src=i.svg><style id=z></style>
    );
    defer engine.deinit();
    try host.expectAsked("i.svg");
    try expectJs(&engine, "take()", "i load,#document load");
}
