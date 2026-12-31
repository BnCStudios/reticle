//! What a page shows of the documents in its frames, and the viewports that these get.

const std = @import("std");
const engine_mod = @import("engine");
const render = @import("render");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

const width = 100;
const height = 60;
const page_start = "<!doctype html><style>body { margin: 0; background: rgb(0, 255, 0) } iframe { display: block; border: 0; width: 40px; height: 20px }</style>";

fn open(allocator: std.mem.Allocator, limits: engine_mod.EngineLimits, body: []const u8) !BrowserEngine {
    var engine = try BrowserEngine.init(allocator, .{ .limits = limits, .viewport_width = width, .viewport_height = height });
    errdefer engine.deinit();
    const html = try std.mem.concat(testing.allocator, u8, &.{ page_start, body });
    defer testing.allocator.free(html);
    try engine.navigateHtml("https://site.example/", html);
    for (0..4) |_| _ = try engine.tickTimers(20);
    return engine;
}

const Spot = struct { usize, usize, [3]u8 };

const red = [3]u8{ 255, 0, 0 };
const blue = [3]u8{ 0, 0, 255 };
const green = [3]u8{ 0, 255, 0 };

fn expectSpots(engine: *BrowserEngine, spots: []const Spot) !void {
    const pixels = try engine.renderRgba(testing.allocator);
    defer testing.allocator.free(pixels);
    for (spots) |spot| {
        const x, const y, const color = spot;
        testing.expectEqualSlices(u8, &color ++ .{255}, pixels[(y * width + x) * 4 ..][0..4]) catch |err| {
            std.debug.print("at {d}, {d}\n", .{ x, y });
            return err;
        };
    }
}

fn expectScript(engine: *BrowserEngine, script: []const u8, expected: []const u8) !void {
    const result = try engine.evalJs(script);
    try testing.expectEqualStrings(expected, result.string.bytes);
}

const small_red = "<iframe srcdoc=\"<body style='margin:0'><div style='width:10px;height:10px;background:red'>\">hidden words</iframe>";

test "the document of a frame is painted into its box, over what is behind it" {
    var engine = try open(testing.allocator, .{}, "<div style='height:7px'></div>" ++ small_red);
    defer engine.deinit();
    try expectSpots(&engine, &.{ .{ 5, 3, green }, .{ 5, 8, red }, .{ 9, 16, red }, .{ 10, 16, green }, .{ 9, 17, green }, .{ 50, 10, green } });
    // Its own background fills the box and nothing more.
    _ = try engine.evalJs("frames[0].document.body.style.background = 'blue'");
    const filled = [_]Spot{ .{ 5, 8, red }, .{ 39, 26, blue }, .{ 40, 26, green }, .{ 39, 27, green }, .{ 0, 6, green } };
    try expectSpots(&engine, &filled);
    // It is no picture that has a size of its own.
    _ = try engine.evalJs("document.querySelector('iframe').style.objectFit = 'none'");
    try expectSpots(&engine, &filled);
}

test "a page of XML shows its frames and pictures, and only where the names are those of HTML" {
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = width, .viewport_height = height });
    defer engine.deinit();
    try engine.navigateHtmlWithHeaders("https://site.example/", "<h:html xmlns:h='http://www.w3.org/1999/xhtml'><h:head><h:style>* { margin: 0 } body { background: rgb(0, 255, 0) } iframe, img { display: block; border: 0; width: 40px; height: 20px }</h:style></h:head>" ++
        "<h:body><h:iframe srcdoc=\"&lt;body style='margin:0;background:blue'>&lt;div style='width:10px;height:10px;background:red'>\"/>" ++
        "<h:img src=\"data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='4' height='2'%3E%3Crect width='4' height='2' fill='red'/%3E%3C/svg%3E\"/>" ++
        "<iframe srcdoc=\"&lt;body style='background:blue'>\"/></h:body></h:html>", .{ .content_type = "application/xhtml+xml" });
    for (0..4) |_| _ = try engine.tickTimers(20);
    try expectSpots(&engine, &.{ .{ 5, 5, red }, .{ 30, 15, blue }, .{ 50, 5, green }, .{ 20, 30, red }, .{ 50, 30, green }, .{ 5, 50, green } });
    try expectScript(&engine, "String(frames.length)", "1");
}

test "a frame is painted again when its document changes, also one deeper" {
    var engine = try open(testing.allocator, .{}, "<iframe srcdoc=\"<body style='margin:0'><iframe style='border:0;display:block;width:20px;height:20px' srcdoc='<body>'></iframe>\"></iframe>");
    defer engine.deinit();
    try expectSpots(&engine, &.{.{ 5, 5, green }});
    const steps = [_]struct { []const u8, [3]u8 }{
        .{ "inner = frames[0].frames[0]; inner.document.body.style.background = 'red'", red },
        .{ "inner.document.head.innerHTML = '<style>body { background: blue !important }</style>'", blue },
        .{ "inner.document.styleSheets[0].deleteRule(0)", red },
        .{ "frames[0].document.querySelector('iframe').remove()", green },
        .{ "frames[0].document.body.innerHTML = '<div style=\"height:20px;background:red\"></div><div style=\"height:90px;background:blue\"></div>'", red },
        .{ "frames[0].scrollTo(0, 20)", blue },
        .{ "document.querySelector('iframe').style.visibility = 'hidden'", green },
        .{ "document.querySelector('iframe').style.visibility = ''", blue },
        .{ "document.querySelector('iframe').remove()", green },
    };
    var revision = try engine.documentRevision();
    for (steps) |step| {
        const script, const color = step;
        errdefer std.debug.print("after {s}\n", .{script});
        _ = try engine.evalJs(script);
        const now = try engine.documentRevision();
        try testing.expect(now != revision);
        try expectSpots(&engine, &.{.{ 5, 5, color }});
        // Looking at it changes nothing.
        try testing.expectEqual(now, try engine.documentRevision());
        revision = now;
    }
}

test "the box of a frame is the viewport of its document" {
    var engine = try open(testing.allocator, .{}, "<iframe srcdoc=\"<style>p { width: 50vw; margin: 0 } @media (min-width: 60px) { p { color: rgb(1, 2, 3) } }</style><p>\"></iframe>");
    defer engine.deinit();
    _ = try engine.evalJs(
        \\const f = document.querySelector('iframe'), w = frames[0], p = w.document.querySelector('p');
        \\var told = 0, state = () => [w.innerWidth, w.innerHeight, p.getBoundingClientRect().width, w.getComputedStyle(p).color, w.matchMedia('(min-width: 60px)').matches, w.document.documentElement.clientWidth, told].join();
        \\w.addEventListener('resize', () => told++);
    );
    try expectScript(&engine, "state()", "40,20,20,rgb(0, 0, 0),false,40,0");
    _ = try engine.tickTimers(1);
    try expectScript(&engine, "state()", "40,20,20,rgb(0, 0, 0),false,40,0");
    try expectScript(&engine, "f.style.width = '80px'; f.style.padding = '3px'; state()", "80,20,40,rgb(1, 2, 3),true,80,0");
    _ = try engine.tickTimers(1);
    _ = try engine.tickTimers(1);
    try expectScript(&engine, "state()", "80,20,40,rgb(1, 2, 3),true,80,1");
    // Nobody has asked since.
    _ = try engine.evalJs("f.style.height = '30px'");
    _ = try engine.tickTimers(1);
    try expectScript(&engine, "state()", "80,30,40,rgb(1, 2, 3),true,80,2");
    try expectScript(&engine, "f.style.display = 'none'; [w.innerWidth, w.innerHeight].join()", "0,0");
    try engine.setViewport(90, height);
    try expectScript(&engine, "f.style.display = ''; f.style.width = '50%'; state()", "45,30,22.5,rgb(0, 0, 0),false,45,2");
}

test "a frame is painted whether or not script may look into it" {
    var engine = try open(testing.allocator, .{}, "<iframe sandbox srcdoc=\"<body style='background:red'>\"></iframe>");
    defer engine.deinit();
    try expectScript(&engine, "String(document.querySelector('iframe').contentDocument)", "null");
    try expectSpots(&engine, &.{ .{ 5, 5, red }, .{ 39, 19, red }, .{ 40, 19, green } });
}

test "a lazy image waits for as long as its frame has no box" {
    const image = "data:image/gif;base64,R0lGODlhAQABAIAAAP8AAP///ywAAAAAAQABAAACAkQBADs=";
    var engine = try open(testing.allocator, .{}, "<iframe style='display:none' srcdoc=\"<img loading=lazy src='" ++ image ++ "'>\"></iframe>");
    defer engine.deinit();
    try expectScript(&engine, "var i = frames[0].document.images[0]; [i.complete, i.naturalWidth].join()", "false,0");
    _ = try engine.evalJs("frames[0].frameElement.style.display = ''");
    for (0..3) |_| _ = try engine.tickTimers(1);
    try expectScript(&engine, "[i.complete, i.naturalWidth].join()", "true,1");
}

test "frames inside each other are painted as deep as they go" {
    var engine = try open(testing.allocator, .{}, "");
    defer engine.deinit();
    _ = try engine.evalJs(
        \\let d = document, depth = 0;
        \\for (; depth < 40; depth++) {
        \\  const f = d.createElement('iframe'); f.style.cssText = 'display:block;border:0;width:40px;height:20px';
        \\  d.body.append(f);
        \\  if (!f.contentDocument) break;
        \\  d = f.contentDocument; d.body.style.margin = 0;
        \\}
        \\d.body.style.background = 'red';
    );
    try expectSpots(&engine, &.{ .{ 5, 5, red }, .{ 39, 19, red }, .{ 40, 19, green } });
}

test "the pictures of frames count for the limit of images, and a tall frame is painted whole" {
    var limits: engine_mod.EngineLimits = .{};
    limits.max_image_bytes = 40 * 20 * 4 * 2;
    var engine = try open(testing.allocator, limits, small_red ++ small_red ++ small_red);
    defer engine.deinit();
    for (0..2) |_| try expectSpots(&engine, &.{ .{ 5, 5, red }, .{ 5, 25, red }, .{ 5, 45, green } });

    var tall = try open(testing.allocator, .{}, "<iframe style='height:6000px' srcdoc=\"<body style='margin:0'><div style='height:5000px;background:blue'></div><div style='height:1000px;background:red'>\"></iframe>");
    defer tall.deinit();
    try expectSpots(&tall, &.{ .{ 5, 5, blue }, .{ 5, 59, blue } });
    // Its viewport ends before its box, but all of the box shows and nothing is left to scroll to.
    _ = try tall.evalJs("scrollTo(0, 4980); frames[0].scrollTo(0, 500)");
    for (0..2) |_| try expectSpots(&tall, &.{ .{ 5, 5, blue }, .{ 5, 19, blue }, .{ 5, 20, red }, .{ 5, 59, red } });
}

test "running out of memory while frames are painted leaves the page usable" {
    var failing: testing.FailingAllocator = .init(testing.allocator, .{});
    var engine = try open(failing.allocator(), .{}, "<iframe srcdoc=\"<body style='margin:0'><iframe style='border:0;display:block' srcdoc='<body bgcolor=red style=&quot;background:red&quot;>'></iframe>\"></iframe>");
    defer engine.deinit();
    var step: usize = 0;
    while (true) : (step += 1) {
        // Everything is made anew.
        _ = try engine.evalJs("for (const w of [window, frames[0], frames[0].frames[0]]) w.document.body.append(document.createElement('i'))");
        failing.fail_index = failing.alloc_index + step;
        const made = engine.renderRgba(failing.allocator());
        failing.fail_index = std.math.maxInt(usize);
        if (made) |pixels| {
            failing.allocator().free(pixels);
            if (!failing.has_induced_failure) break;
            failing.has_induced_failure = false;
        } else |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            failing.has_induced_failure = false;
        }
        if (step % 16 == 0) try expectSpots(&engine, &.{ .{ 39, 19, red }, .{ 40, 19, green } });
    }
    // Three layouts and three pictures.
    try testing.expect(step > 60);
}

/// Run both layout paths on the same live nodes. These trees need no HTML
/// parser repairs and use names that are already in their canonical case.
fn compareProjection(engine: *BrowserEngine) !void {
    const allocator = testing.allocator;
    const expected = try engine.renderRgba(allocator);
    defer allocator.free(expected);
    const st = engine.state;
    var reference = st.cached_page.?;
    st.cached_page = null;
    defer reference.deinit();

    // Select render_document.make without reparsing the source as XML.
    st.dom.page_type = .xhtml;
    defer st.dom.page_type = .html;
    const actual = try engine.renderRgba(allocator);
    defer allocator.free(actual);
    const direct = &st.cached_page.?;
    try testing.expect(!reference.doc.has_exact_names);
    try testing.expect(direct.doc.has_exact_names);
    try testing.expectEqual(reference.doc.html_id, direct.doc.html_id);
    try testing.expectEqual(reference.doc.head_id, direct.doc.head_id);
    try testing.expectEqual(reference.doc.body_id, direct.doc.body_id);
    // The parser leaves the `<template>` of a shadow root behind, outside of the tree.
    if (reference.doc.findFirst("template") == null) {
        try testing.expectEqualDeep(reference.doc.nodes.items, direct.doc.nodes.items);
        try testing.expectEqualSlices(u32, reference.layout_to_dom.items, direct.layout_to_dom.items);
    }
    try testing.expectEqual(reference.flat.roots.len, direct.flat.roots.len);
    try testing.expectEqual(reference.tree.nodes.items.len, direct.tree.nodes.items.len);
    try testing.expectEqual(reference.boxes.count(), direct.boxes.count());
    var boxes = reference.boxes.iterator();
    while (boxes.next()) |entry| try testing.expectEqual(entry.value_ptr.*, direct.boxes.get(entry.key_ptr.*).?);
    for (reference.tree.nodes.items, direct.tree.nodes.items) |a, b| try testing.expectEqualDeep(a.geom, b.geom);
    try testing.expectEqualSlices(u8, expected, actual);
}

fn projectionPage(body: []const u8) !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 200 });
    errdefer engine.deinit();
    try engine.navigateHtml("https://site.example/", body);
    return engine;
}

test "render projection preserves element identity, whitespace and live control values" {
    var engine = try projectionPage(
        \\<pre>
        \\
        \\a&amp;b<!-- hidden -->cd</pre>
        \\<input id=i value="&quot;&amp;" data-zbe-nid=99><input type=checkbox id=c checked>
        \\<textarea id=t>old</textarea>
    );
    defer engine.deinit();
    _ = try engine.evalJs(
        \\document.getElementById('i').value = 'a&<"';
        \\document.getElementById('c').checked = false;
        \\document.getElementById('t').value = '\n&lt;\n';
    );
    try compareProjection(&engine);
}

test "render projection preserves HTML and foreign names and shadow hosts" {
    var engine = try projectionPage(
        \\<div><template shadowrootmode=open><style>:host { color: red } b { color: blue }</style><b>in</b><slot></slot></template> light</div>
        \\<div><template shadowrootmode=open><slot name=data>own</slot></template><script type="application/json" slot=data>{}</script></div>
        \\<svg viewBox="0 0 15 15"><linearGradient id=g></linearGradient><foreignObject><b>HI</b></foreignObject></svg>
        \\<math><mi>x</mi></math>
    );
    defer engine.deinit();
    try compareProjection(&engine);
}

// A 512 by 512 greyscale JPEG. After the first DC difference, each
// eight-by-eight block repeats the same value (zero difference and EOB).
const Grey = struct {
    const header = "\xff\xd8" ++
        "\xff\xdb\x00\x43\x00" ++ @as([64]u8, @splat(1)) ++
        "\xff\xc0\x00\x0b\x08\x02\x00\x02\x00\x01\x01\x11\x00" ++
        "\xff\xc4\x00\x27\x00\x01\x01" ++ @as([14]u8, @splat(0)) ++ "\x00\x0a" ++
        "\x10\x01" ++ @as([16]u8, @splat(0)) ++
        "\xff\xda\x00\x08\x01\x01\x00\x00\x3f\x00";
    const middle = header ++ @as([1024]u8, @splat(0)) ++ "\xff\xd9";
    const light = header ++ "\xa0" ++ @as([1024]u8, @splat(0)) ++ "\x07\xff\xd9";

    fn load(_: ?*anyopaque, request: engine_mod.loads.Request) anyerror!engine_mod.loads.Reply {
        return .{ .answer = .{ .body = if (std.mem.endsWith(u8, request.url, "light")) light else middle } };
    }
};

// The first load comes after preparePair. Check again before light can be
// decoded on demand, since the allocator could reuse an evicted buffer.
const WatchLight = struct {
    loader: render.Loader,
    surface: *const ?render.Pixels,
    before: ?[*]const u8 = null,
    after_middle: ?[*]const u8 = null,
    first: bool = true,

    fn pointer(self: *const WatchLight) ?[*]const u8 {
        return if (self.surface.*) |pixels| pixels.bytes.ptr else null;
    }

    fn load(ctx: *anyopaque, handle: *anyopaque) error{OutOfMemory}!?render.Pixels {
        const self: *WatchLight = @ptrCast(@alignCast(ctx));
        return self.loader.load(self.loader.ctx, handle);
    }

    fn loadSized(ctx: *anyopaque, handle: *anyopaque, size: render.Loader.Size) error{OutOfMemory}!?render.Pixels {
        const self: *WatchLight = @ptrCast(@alignCast(ctx));
        if (!self.first) return self.loader.loadFor(handle, size);
        self.first = false;
        self.before = self.pointer();
        const pixels = try self.loader.loadFor(handle, size);
        self.after_middle = self.pointer();
        return pixels;
    }
};

test "visible JPEGs retain separate pixels and pay the painting budget in order" {
    const size = 64 * 64 * 4;
    for ([_]usize{ size, 2 * size, 3 * size }) |budget| {
        var engine = try BrowserEngine.init(testing.allocator, .{
            .viewport_width = width,
            .viewport_height = height,
            .limits = .{ .max_image_bytes = budget },
            .loader = .{ .load = Grey.load },
        });
        defer engine.deinit();
        try engine.navigateHtml("https://site.example/",
            \\<style>body{margin:0}img{display:block;width:20px;height:12px}</style>
            \\<img src=middle><img src=middle><img id=light src=light><img style="position:absolute;top:100px" src=far>
        );
        const pictures = &engine.state.files.pictures;
        const page = try engine.ensureLayout();
        try testing.expectEqual(0, pictures.pixel_bytes);
        const light = engine.state.files.images.get(engine.dom().getElementById("light").?).?.picture.?;
        var watch: WatchLight = .{ .loader = page.loader.?, .surface = &light.surfaces.getPtr(.eighth).surface };
        page.loader = .{ .ctx = &watch, .load = WatchLight.load, .loadSized = WatchLight.loadSized };
        const used = @min(budget, 2 * size);
        for (0..2) |_| {
            const last: u8 = if (budget == size) 255 else 192;
            try expectSpots(&engine, &.{ .{ 10, 6, @splat(128) }, .{ 10, 18, @splat(128) }, .{ 10, 30, @splat(last) } });
            try testing.expectEqual(used, pictures.painted_bytes);
            try testing.expectEqual(used, pictures.pixel_bytes);
            try testing.expectEqual(budget >= 2 * size, watch.before != null);
            try testing.expectEqual(watch.before, watch.after_middle);
            try testing.expectEqual(watch.before, watch.pointer());
        }
    }
}

test "a scalable JPEG over the full-size pixel budget still paints at a smaller size on the same page" {
    // Enlarge Grey.middle to 8193 by 8192, four grey blocks per byte.
    const photo = try testing.allocator.alloc(u8, Grey.header.len + 1025 * 1024 / 4 + 2);
    defer testing.allocator.free(photo);
    @memcpy(photo[0..Grey.header.len], Grey.header);
    const sof = std.mem.find(u8, Grey.header, "\xff\xc0").?;
    @memcpy(photo[sof + 5 ..][0..4], "\x20\x00\x20\x01");
    @memset(photo[Grey.header.len .. photo.len - 2], 0);
    @memcpy(photo[photo.len - 2 ..], "\xff\xd9");

    for ([_]bool{ true, false }) |scalable| {
        photo[sof + 1] = if (scalable) 0xc0 else 0xc1; // Baseline or extended sequential.
        var engine = try BrowserEngine.init(testing.allocator, .{
            .viewport_width = width,
            .viewport_height = height,
            .limits = .{ .max_image_bytes = 8193 * 8192 * 4 }, // Only the pixel limit rules out full size.
            .resources = &.{.{ .url = "photo.jpg", .bytes = photo }},
        });
        defer engine.deinit();
        try engine.navigateHtml("https://site.example/",
            \\<style>body{margin:0}img{display:block;height:12px}</style>
            \\<img src=photo.jpg style="width:8193px"><img src=photo.jpg style="width:20px">
        );
        const small: u8 = if (scalable) 128 else 255;
        for (0..2) |_| try expectSpots(&engine, &.{ .{ 10, 6, @splat(255) }, .{ 10, 18, @splat(small) } });
        const images = engine.state.files.images.values();
        try testing.expectEqual(2, images.len);
        try testing.expectEqual(images[0].picture, images[1].picture);
        try testing.expectEqual(!scalable, images[0].picture.?.is_broken);
        try testing.expectEqual(1, engine.state.console.len());
    }
}

test "the same JPEG can paint at two scales and grow past the viewport" {
    const small = 64 * 64 * 4;
    const budget = small + 512 * 512 * 4;
    var engine = try BrowserEngine.init(testing.allocator, .{
        .viewport_width = width,
        .viewport_height = height,
        .limits = .{ .max_image_bytes = budget },
        .loader = .{ .load = Grey.load },
    });
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/",
        \\<style>body{margin:0}img{display:block;width:64px;height:12px}</style>
        \\<img src=light><img id=grow src=light style="width:65px">
    );
    const spots = [_]Spot{ .{ 63, 6, @splat(192) }, .{ 64, 18, @splat(192) } };
    try expectSpots(&engine, &spots);
    const pictures = &engine.state.files.pictures;
    const picture = engine.state.files.images.get(engine.dom().getElementById("grow").?).?.picture.?;
    const cached = &picture.surfaces;
    const thumb = cached.getPtr(.eighth).surface.?.bytes.ptr;
    const quarter = cached.getPtr(.quarter).surface.?.bytes.ptr;
    try expectSpots(&engine, &spots);
    try testing.expectEqual(thumb, cached.getPtr(.eighth).surface.?.bytes.ptr);
    try testing.expectEqual(quarter, cached.getPtr(.quarter).surface.?.bytes.ptr);
    try testing.expectEqual(small + 128 * 128 * 4, pictures.painted_bytes);

    // Even the clipped part counts when choosing the resolution.
    _ = try engine.evalJs("var img = document.getElementById('grow'); img.style.width = '129px'");
    try expectSpots(&engine, &spots);
    try testing.expectEqual(256, cached.getPtr(.half).surface.?.width);
    _ = try engine.evalJs("img.style.width = '257px'");
    try expectSpots(&engine, &spots);
    try expectScript(&engine, "[img.naturalWidth, img.naturalHeight].join()", "512,512");
    try testing.expectEqual(512, cached.getPtr(.full).surface.?.width);
    try testing.expectEqual(thumb, cached.getPtr(.eighth).surface.?.bytes.ptr);
    try testing.expect(cached.getPtr(.quarter).surface == null);
    try testing.expect(cached.getPtr(.half).surface == null);
    try testing.expectEqual(budget, pictures.pixel_bytes);
    try testing.expectEqual(budget, pictures.painted_bytes);
}

fn expectViewport(engine: *BrowserEngine) !void {
    const allocator = testing.allocator;
    const png = try engine.renderPng(allocator);
    defer allocator.free(png);
    const decoded = try @import("media").decodeImage(allocator, png, .{});
    defer allocator.free(decoded.pixels);
    const fresh = try engine.renderRgba(allocator);
    defer allocator.free(fresh);
    try testing.expectEqual(engine.state.options.viewport_width, decoded.width);
    try testing.expectEqual(engine.state.options.viewport_height, decoded.height);
    try testing.expectEqualSlices(u8, fresh, decoded.pixels);
}

test "viewport PNG repaints reused storage and releases it on navigation" {
    var engine = try open(testing.allocator, .{}, "<div style='background:red;height:20px'></div>");
    defer engine.deinit();
    const pictures = &engine.state.files.pictures;
    try expectViewport(&engine);
    const before = pictures.viewport.?.pixels.ptr;
    _ = try engine.evalJs("document.querySelector('div').remove()");
    try expectViewport(&engine);
    try testing.expectEqual(before, pictures.viewport.?.pixels.ptr);
    try engine.setViewport(70, 90);
    try expectViewport(&engine);
    try engine.navigateHtml("https://site.example/next", "<body>next</body>");
    try testing.expect(pictures.viewport == null);
}
