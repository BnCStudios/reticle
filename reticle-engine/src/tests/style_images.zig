//! The images that `background-image` and `content` name.

const std = @import("std");
const engine_mod = @import("engine");
const render_mod = @import("render");

const BrowserEngine = engine_mod.BrowserEngine;
const loads = engine_mod.loads;
const testing = std.testing;

const page_url = "https://site.example/dir/page";
const width = 60;
const height = 40;

const Rgb = [3]u8;
const white: Rgb = .{ 255, 255, 255 };
const red: Rgb = .{ 255, 0, 0 };
const lime: Rgb = .{ 0, 255, 0 };
const blue: Rgb = .{ 0, 0, 255 };

/// Has the file `text` at `path`. A path with `red` or `lime` in it is a PNG of 10 by 10 pixels.
const File = struct { path: []const u8, text: []const u8 };

const Host = struct {
    files: []const File = &.{},
    asked: std.ArrayList(u8) = .empty,
    waiting: [8]u64 = undefined,
    count: usize = 0,
    red: []u8,
    lime: []u8,
    headers: [1]engine_mod.FetchHeader = undefined,

    fn init(files: []const File) !Host {
        const first = try solid(red);
        errdefer testing.allocator.free(first);
        return .{ .files = files, .red = first, .lime = try solid(lime) };
    }

    fn solid(color: Rgb) ![]u8 {
        var pixels: [10 * 10 * 4]u8 = undefined;
        for (0..100) |i| pixels[i * 4 ..][0..4].* = color ++ .{255};
        return render_mod.encodePng(testing.allocator, 10, 10, &pixels);
    }

    fn deinit(self: *Host) void {
        self.asked.deinit(testing.allocator);
        testing.allocator.free(self.red);
        testing.allocator.free(self.lime);
    }

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        const path = request.url[std.mem.findPos(u8, request.url, 8, "/").?..];
        try self.asked.print(testing.allocator, "{s} ", .{path});
        if (std.mem.find(u8, path, "late") != null) {
            self.waiting[self.count] = request.id;
            self.count += 1;
            return .later;
        }
        return .{ .answer = self.answer(path) };
    }

    fn answer(self: *Host, path: []const u8) loads.Answer {
        const is_sheet = std.mem.endsWith(u8, path, ".css");
        self.headers = .{.{ .name = "content-type", .value = if (is_sheet) "text/css" else "image/png" }};
        for (self.files) |file| if (std.mem.eql(u8, file.path, path)) return .{ .headers = &self.headers, .body = file.text };
        if (std.mem.find(u8, path, "red") != null) return .{ .headers = &self.headers, .body = self.red };
        if (std.mem.find(u8, path, "lime") != null) return .{ .headers = &self.headers, .body = self.lime };
        return .{ .status = 404, .headers = &self.headers, .body = "none" };
    }

    fn open(self: *Host, html: []const u8) !BrowserEngine {
        return self.openWith(html, .{}, .{});
    }

    fn openWith(self: *Host, html: []const u8, headers: engine_mod.security.ResponseHeaders, limits: engine_mod.EngineLimits) !BrowserEngine {
        var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = width, .viewport_height = height, .limits = limits, .loader = .{ .ctx = self, .load = load } });
        errdefer engine.deinit();
        try engine.navigateHtmlWithHeaders(page_url, html, headers);
        return engine;
    }

    fn expectAsked(self: *Host, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, std.mem.trimEnd(u8, self.asked.items, " "));
        self.asked.clearRetainingCapacity();
    }
};

fn expectPixels(engine: *BrowserEngine, expected: []const struct { [2]usize, Rgb }) !void {
    const pixels = try engine.renderRgba(testing.allocator);
    defer testing.allocator.free(pixels);
    for (expected) |one| {
        const at = one[0];
        testing.expectEqual(one[1], pixels[(at[1] * width + at[0]) * 4 ..][0..3].*) catch |err| {
            std.debug.print("at {d},{d}\n", .{ at[0], at[1] });
            return err;
        };
    }
}

const start = "<!doctype html><style>body { margin: 0 }</style>";

test "a background is relative to the sheet that names it, and loads once for all elements" {
    var host: Host = try .init(&.{
        .{ .path = "/css/a.css", .text = "@import 'sub/b.css'; .a { height: 1px; background: url(../img/red.png) }" },
        .{ .path = "/css/sub/b.css", .text = ".b { height: 1px; background-image: url('lime.png#x') }" },
    });
    defer host.deinit();
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    try html.appendSlice(testing.allocator, start ++ "<link rel=stylesheet href=/css/a.css><style>.c { background: url(red.png) }</style>");
    for (0..500) |i| try html.print(testing.allocator, "<div class=a style='width: {d}px'></div>", .{1 + i % 50});
    try html.appendSlice(testing.allocator, "<div style='position: absolute; top: 30px; width: 60px' class=b>");
    var engine = try host.open(html.items);
    defer engine.deinit();
    // What no element shows is not asked for.
    try host.expectAsked("/css/a.css /css/sub/b.css /img/red.png /css/sub/lime.png");
    try expectPixels(&engine, &.{ .{ .{ 0, 0 }, red }, .{ .{ 9, 9 }, red }, .{ .{ 55, 9 }, white }, .{ .{ 5, 30 }, lime }, .{ .{ 59, 30 }, lime } });
    try testing.expectEqual(2, engine.state.files.pictures.known.count());
    try testing.expectEqual(2, (try engine.ensureLayout()).images.items.len);
    try testing.expectEqualStrings("url(\"https://site.example/img/red.png\") url(\"../img/red.png\")", (try engine.evalJs(
        "const a = document.querySelector('.a'); getComputedStyle(a).backgroundImage + ' ' + document.querySelector('link').sheet.cssRules[1].style.backgroundImage",
    )).string.bytes);

    _ = try engine.evalJs("document.body.append(document.querySelector('.a').cloneNode())");
    _ = try engine.tickTimers(100);
    _ = try engine.ensureLayout();
    try host.expectAsked("");
}

test "a background of the document is relative to its base" {
    var host: Host = try .init(&.{});
    defer host.deinit();
    var engine = try host.open(start ++ "<div style='height: 20px; background: url(red.png) no-repeat'></div>");
    defer engine.deinit();
    try host.expectAsked("/dir/red.png");
    try expectPixels(&engine, &.{ .{ .{ 9, 9 }, red }, .{ .{ 10, 9 }, white }, .{ .{ 9, 10 }, white } });

    var other = try host.open("<base href=/else/>" ++ start ++ "<style>div { height: 20px; background: url(lime.png) }</style><div>");
    defer other.deinit();
    try host.expectAsked("/else/lime.png");
    try expectPixels(&other, &.{.{ .{ 9, 9 }, lime }});
}

test "content shows images beside text and in place of an element" {
    var host: Host = try .init(&.{});
    defer host.deinit();
    var engine = try host.open(start ++
        \\<style>#a::before { content: url(red.png); } #a { height: 20px; line-height: 0 }
        \\#b { content: url(lime.png) } #c::after { content: url(none.png) 'x' / 'alt'; } #c { position: absolute; top: 30px; font: 10px/10px monospace }</style>
        \\<div id=a></div><div id=b>not shown<i id=i></i></div><div id=c></div>
    );
    defer engine.deinit();
    try host.expectAsked("/dir/red.png /dir/lime.png /dir/none.png");
    try expectPixels(&engine, &.{ .{ .{ 9, 9 }, red }, .{ .{ 10, 9 }, white }, .{ .{ 9, 29 }, lime }, .{ .{ 9, 20 }, lime }, .{ .{ 9, 31 }, white } });
    try testing.expectEqualStrings("10 0", (try engine.evalJs("[document.getElementById('b').offsetHeight, document.getElementById('i').offsetWidth].join(' ')")).string.bytes);
    try testing.expect((try engine.evalJs("document.getElementById('c').offsetWidth > 0")).bool_val);
}

test "a data address needs no host" {
    const base64 = std.base64.standard.Encoder;
    const png = try Host.solid(lime);
    defer testing.allocator.free(png);
    const text = try testing.allocator.alloc(u8, base64.calcSize(png.len));
    defer testing.allocator.free(text);
    const html = try std.mem.concat(testing.allocator, u8, &.{
        start,
        "<div style='height: 20px; background: url(data:image/png;base64,",
        base64.encode(text, png),
        ")'></div><p style=\"margin: 0; height: 20px; background: url(&quot;data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='5' height='5'><rect width='5' height='5' fill='red'/></svg>&quot;)\">",
    });
    defer testing.allocator.free(html);
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = width, .viewport_height = height });
    defer engine.deinit();
    try engine.navigateHtml(page_url, html);
    try expectPixels(&engine, &.{ .{ .{ 30, 19 }, lime }, .{ .{ 30, 25 }, red } });
}

test "an image that does not come leaves the other layers and the page alone" {
    var host: Host = try .init(&.{});
    defer host.deinit();
    var engine = try host.open("<!doctype html><script>onload = () => { done = 1 }</script>" ++ start ++
        "<div style='height: 20px; background: url(404.png), url(red.png) no-repeat, blue'></div><p style='margin: 0; height: 10px; background: lime url(http://[x)'>");
    defer engine.deinit();
    try host.expectAsked("/dir/404.png /dir/red.png");
    try testing.expectEqual(1, (try engine.evalJs("done")).number);
    try expectPixels(&engine, &.{ .{ .{ 9, 9 }, red }, .{ .{ 10, 9 }, blue }, .{ .{ 30, 25 }, lime } });
    _ = try engine.evalJs("document.body.append('x')");
    _ = try engine.tickTimers(100);
    try host.expectAsked("");
}

test "layers lie on each other, each with its own place" {
    var host: Host = try .init(&.{});
    defer host.deinit();
    var engine = try host.open(start ++ "<div style='height: 20px; background-color: blue; background-image: url(red.png), linear-gradient(white, white), url(lime.png); background-repeat: no-repeat, no-repeat, repeat; background-size: auto, 20px 20px'>");
    defer engine.deinit();
    try expectPixels(&engine, &.{ .{ .{ 9, 9 }, red }, .{ .{ 10, 9 }, white }, .{ .{ 9, 10 }, white }, .{ .{ 21, 9 }, lime }, .{ .{ 59, 19 }, lime }, .{ .{ 5, 20 }, white } });
}

test "the window waits for the images of its styles, and they show once they are there" {
    var host: Host = try .init(&.{.{ .path = "/dir/late.css", .text = "div { background: url(late-red.png) }" }});
    defer host.deinit();
    var engine = try host.open("<!doctype html><script>done = 0; onload = () => { done = 1 }</script>" ++ start ++
        "<link rel=stylesheet href=late.css media=print onload=\"this.media = 'all'\"><div style='height: 20px'>");
    defer engine.deinit();
    try host.expectAsked("/dir/late.css");
    try engine.finishLoad(host.waiting[0], host.answer("/dir/late.css"));
    _ = try engine.tickTimers(0);
    try host.expectAsked("/dir/late-red.png");
    try testing.expectEqual(0, (try engine.evalJs("done")).number);
    try expectPixels(&engine, &.{.{ .{ 9, 9 }, white }});
    try engine.finishLoad(host.waiting[1], host.answer("/dir/late-red.png"));
    _ = try engine.tickTimers(0);
    try testing.expectEqual(1, (try engine.evalJs("done")).number);
    try expectPixels(&engine, &.{.{ .{ 9, 9 }, red }});
}

test "what script changes loads without a painting" {
    var host: Host = try .init(&.{});
    defer host.deinit();
    var engine = try host.open(start ++ "<style>.a { background: url(red.png) } @media print { .a { background: url(lime2.png) } }</style><div style='height: 20px'>");
    defer engine.deinit();
    try host.expectAsked("");
    try testing.expectEqual(null, engine.nextDueMs());
    _ = try engine.evalJs("document.querySelector('div').className = 'a'");
    const due = engine.nextDueMs().?;
    try testing.expect(due <= 16);
    _ = try engine.tickTimers(due);
    try host.expectAsked("/dir/red.png");
    try testing.expectEqual(null, engine.nextDueMs());
    try expectPixels(&engine, &.{.{ .{ 9, 9 }, red }});

    var wanted = engine.preferences();
    wanted.medium = .print;
    engine.setPreferences(wanted);
    _ = try engine.tickTimers(100);
    try host.expectAsked("/dir/lime2.png");

    // The host lays out first, and learns that there is something to do.
    _ = try engine.evalJs("document.querySelector('div').style.backgroundImage = 'url(lime.png)'");
    try expectPixels(&engine, &.{.{ .{ 9, 9 }, white }});
    try testing.expectEqual(0, engine.nextDueMs());
    _ = try engine.tickTimers(0);
    try host.expectAsked("/dir/lime.png");
    try expectPixels(&engine, &.{.{ .{ 9, 9 }, lime }});
}

test "the policies of the page decide about each image once" {
    var host: Host = try .init(&.{});
    defer host.deinit();
    var engine = try host.openWith(start ++ "<div style='height: 10px; background: url(red.png)'></div><div style='height: 10px; background: url(https://other.example/lime.png)'></div><div style='height: 10px; background: url(https://other.example/lime.png)'>", .{ .content_security_policy = "default-src 'self' 'unsafe-inline'" }, .{});
    defer engine.deinit();
    try host.expectAsked("/dir/red.png");
    _ = try engine.evalJs("document.body.append('x')");
    try expectPixels(&engine, &.{ .{ .{ 9, 9 }, red }, .{ .{ 9, 19 }, white } });
    try testing.expectEqual(1, engine.cspViolations().len);
}

test "an img and a style share a picture, also in a frame" {
    var host: Host = try .init(&.{});
    defer host.deinit();
    var engine = try host.open(start ++ "<img src=red.png style='display: block'><div style='height: 10px; background: url(red.png)'></div>" ++
        "<iframe style='border: 0; display: block; width: 60px; height: 10px' srcdoc=\"<body style='margin: 0; background: url(lime.png)'>\">");
    defer engine.deinit();
    try host.expectAsked("/dir/red.png /dir/lime.png");
    try expectPixels(&engine, &.{ .{ .{ 9, 9 }, red }, .{ .{ 30, 19 }, red }, .{ .{ 30, 25 }, lime } });
}

test "all that wait for a picture get it from one request" {
    var host: Host = try .init(&.{});
    defer host.deinit();
    var engine = try host.open("<!doctype html><script>n = 0; note = () => { n++ }</script>" ++ start ++ "<div style='height: 10px; background: url(late-red.png)'></div><img src=late-red.png onload=note() style='display: block'><img src=late-red.png#x onload=note()>");
    defer engine.deinit();
    try host.expectAsked("/dir/late-red.png");
    try engine.finishLoad(host.waiting[0], host.answer("/dir/late-red.png"));
    _ = try engine.tickTimers(0);
    try host.expectAsked("");
    try testing.expectEqual(2, (try engine.evalJs("n")).number);
    try expectPixels(&engine, &.{ .{ .{ 9, 9 }, red }, .{ .{ 9, 19 }, red }, .{ .{ 9, 29 }, red } });

    // One that is no longer wanted leaves the others to ask for themselves.
    _ = try engine.evalJs("document.images[0].src = 'late-lime.png'");
    _ = try engine.tickTimers(0);
    _ = try engine.evalJs("document.images[1].src = 'late-lime.png'");
    _ = try engine.tickTimers(0);
    try host.expectAsked("/dir/late-lime.png");
    _ = try engine.evalJs("document.images[0].src = ''");
    _ = try engine.tickTimers(0);
    try host.expectAsked("/dir/late-lime.png");
    try engine.finishLoad(host.waiting[2], host.answer("/dir/late-lime.png"));
    _ = try engine.tickTimers(0);
    try testing.expectEqual(3, (try engine.evalJs("n")).number);
}

/// Two images and a style want `name`, and each image notes its events.
fn openThree(host: *Host, name: []const u8) !BrowserEngine {
    const html = try std.mem.replaceOwned(u8, testing.allocator, "<!doctype html><script>seen = ''; onload = () => { seen += 'window ' }; note = (e) => { seen += e.target.id + ':' + e.type + ' ' }</script>" ++ start ++
        "<img id=a src=@ onload=note(event) onerror=note(event)><img id=b src=@#x onload=note(event) onerror=note(event)><div style='height: 10px; background: url(@)'></div>", "@", name);
    defer testing.allocator.free(html);
    return host.open(html);
}

fn expectSeen(engine: *BrowserEngine, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, std.mem.trimEnd(u8, (try engine.evalJs("seen")).string.bytes, " "));
}

test "a late answer without a picture is the answer for all that wait" {
    for ([_]enum { missing, none }{ .missing, .none }) |kind| {
        var host: Host = try .init(&.{});
        defer host.deinit();
        var engine = try openThree(&host, "late-gone.png");
        defer engine.deinit();
        try host.expectAsked("/dir/late-gone.png");
        try expectSeen(&engine, "");
        try engine.finishLoad(host.waiting[0], if (kind == .missing) host.answer("/dir/late-gone.png") else null);
        _ = try engine.tickTimers(0);
        try expectSeen(&engine, "a:error b:error window");
        _ = try engine.evalJs("document.body.append('x')");
        _ = try engine.tickTimers(100);
        try host.expectAsked("");
    }
}

test "an answer at once without a picture is also the answer for all that wait" {
    var host: Host = try .init(&.{});
    defer host.deinit();
    var engine = try openThree(&host, "gone.png");
    defer engine.deinit();
    try expectSeen(&engine, "a:error b:error window");
    try host.expectAsked("/dir/gone.png");
}

test "a request that is given up is given up for all that wait, and script can ask again" {
    var host: Host = try .init(&.{});
    defer host.deinit();
    var engine = try openThree(&host, "late-red.png");
    defer engine.deinit();
    try host.expectAsked("/dir/late-red.png");
    _ = try engine.evalJs("a.onerror = () => { a.onerror = null; a.src = 'late-red.png' }");
    try engine.failLoad(host.waiting[0], "net::ERR_ABORTED");
    _ = try engine.tickTimers(0);
    // What was asked for when the others heard of it is a new request.
    try host.expectAsked("/dir/late-red.png");
    try expectSeen(&engine, "b:error");
    try engine.finishLoad(host.waiting[1], host.answer("/dir/late-red.png"));
    _ = try engine.tickTimers(0);
    try expectSeen(&engine, "b:error a:load window");
    try host.expectAsked("");
}

test "the next one takes over when the element that asked is gone" {
    // Without an answer yet, that one asks.
    {
        var host: Host = try .init(&.{});
        defer host.deinit();
        var engine = try openThree(&host, "late-red.png");
        defer engine.deinit();
        try host.expectAsked("/dir/late-red.png");
        _ = try engine.evalJs("a.remove()");
        _ = try engine.tickTimers(0);
        try host.expectAsked("/dir/late-red.png");
        try engine.finishLoad(host.waiting[1], host.answer("/dir/late-red.png"));
        _ = try engine.tickTimers(0);
        try expectSeen(&engine, "b:load window");
        try host.expectAsked("");
    }
    // What the host has answered already is for the others, whatever it is.
    for ([_][]const u8{ "late-red.png", "late-gone.png" }, [_][]const u8{ "b:load window", "b:error window" }) |name, seen| {
        for ([_][]const u8{ "a.remove()", "a.src = ''; a.remove()" }) |script| {
            var host: Host = try .init(&.{});
            defer host.deinit();
            var engine = try openThree(&host, name);
            defer engine.deinit();
            host.asked.clearRetainingCapacity();
            const path = try std.mem.concat(testing.allocator, u8, &.{ "/dir/", name });
            defer testing.allocator.free(path);
            try engine.finishLoad(host.waiting[0], host.answer(path));
            _ = try engine.evalJs("a.onerror = null");
            _ = try engine.evalJs(script);
            _ = try engine.tickTimers(0);
            try expectSeen(&engine, seen);
            try host.expectAsked("");
        }
    }
}

test "addresses in a sheet that has no room for longer ones are still relative to it" {
    const rules = "@import 'sub/b.css'; .a { height: 10px; background: url(img/red.png); mask-image: url(m.png); --own: 1px url(n.png) }";
    const inner = ".b { height: 10px; background: url('lime.png') }";
    // As long as a sheet may be.
    const long = try testing.allocator.alloc([4 << 20]u8, 2);
    defer testing.allocator.free(long);
    for (long, [_][]const u8{ rules, inner }) |*to, text| {
        @memset(to, ' ');
        @memcpy(to[to.len - text.len ..], text);
    }

    var host: Host = try .init(&.{ .{ .path = "/css/a.css", .text = &long[0] }, .{ .path = "/css/sub/b.css", .text = &long[1] } });
    defer host.deinit();
    var engine = try host.open(start ++ "<link rel=stylesheet href=/css/a.css><div class=a></div><div class=b>");
    defer engine.deinit();
    try host.expectAsked("/css/a.css /css/sub/b.css /css/img/red.png /css/sub/lime.png");
    try expectPixels(&engine, &.{ .{ .{ 9, 9 }, red }, .{ .{ 9, 19 }, lime } });
    try testing.expectEqualStrings("url(\"https://site.example/css/img/red.png\")", (try engine.evalJs("getComputedStyle(document.querySelector('.a')).backgroundImage")).string.bytes);
    try testing.expectEqualStrings("1px url(\"https://site.example/css/n.png\")", (try engine.evalJs("getComputedStyle(document.querySelector('.a')).getPropertyValue('--own')")).string.bytes);
}

test "pictures that no style shows any more make room, and load again when one does" {
    var host: Host = try .init(&.{});
    defer host.deinit();
    // Room for the file of one image.
    var bodies: [2][1500]u8 = @splat(@splat(0));
    @memcpy(bodies[0][0..host.red.len], host.red);
    @memcpy(bodies[1][0..host.lime.len], host.lime);
    host.files = &.{ .{ .path = "/dir/red.png", .text = &bodies[0] }, .{ .path = "/dir/lime.png", .text = &bodies[1] }, .{ .path = "/dir/red2.png", .text = &bodies[0] } };
    var engine = try host.openWith(start ++ "<style>.a { background: url(red.png) } .b { background: url(lime.png) } .c { background: url(red2.png) }</style><div class=a style='height: 20px'>", .{}, .{ .max_image_bytes = 2000 });
    defer engine.deinit();
    for ([_][]const u8{ "b", "c", "a", "b", "c" }) |name| {
        const script = try std.fmt.allocPrint(testing.allocator, "document.querySelector('div').className = '{s}'", .{name});
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        _ = try engine.tickTimers(100);
        try expectPixels(&engine, &.{.{ .{ 9, 9 }, if (name[0] == 'b') lime else red }});
        try testing.expect(engine.state.files.pictures.body_bytes <= 2000);
    }
}

test "a printer gets the pixels of backgrounds with the page" {
    const Printer = struct {
        pub const Options = struct {};
        pub const Result = usize;

        pub fn write(_: std.mem.Allocator, page: *const render_mod.PageContext, _: Options, _: *std.Io.Writer) !Result {
            var bytes: usize = 0;
            for (page.images.items) |image| bytes += image.pixels.len;
            return bytes;
        }
    };
    var host: Host = try .init(&.{});
    defer host.deinit();
    var engine = try host.open(start ++ "<p style='background: url(red.png), url(lime.png)'><p style='background: url(none.png)'>");
    defer engine.deinit();
    var out: std.Io.Writer.Discarding = .init(&.{});
    try testing.expectEqual(2 * 400, try engine.printPdf(Printer, testing.allocator, .{}, &out.writer));
    for ((try engine.ensureLayout()).images.items) |image| try testing.expectEqual(0, image.pixels.len);
}
