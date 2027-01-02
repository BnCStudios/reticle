//! What a page can make the engine do again and again, or keep, and where that ends.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const loads = engine_mod.loads;
const testing = std.testing;

const page_url = "https://site.example/dir/page";

fn open(limits: engine_mod.EngineLimits, html: []const u8) !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 40, .viewport_height = 40, .limits = limits });
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, html);
    _ = try engine.evalJs(names);
    return engine;
}

const names = "for (const named of document.querySelectorAll('[id]')) window[named.id] = named;";

/// How often script can do it before its budget ends.
fn rounds(engine: *BrowserEngine, comptime body: []const u8) !f64 {
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("window.n = 0; for (;;) { " ++ body ++ "; n++ }"));
    return (try engine.evalJs("n")).number;
}

test "reading a text costs what its length says" {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.max_instructions = 200_000;
    var engine = try open(limits, "<!doctype html><head><base id=b></head><body><img id=i><link id=l><input id=f><textarea id=x></textarea><script id=s type=x></script>" ++
        "<script>var t = 'abcdefgh'.repeat(400000);</script>");
    defer engine.deinit();
    _ = try engine.evalJs("var own = document.createAttribute('w'); own.value = t; l.setAttributeNode(own)");
    inline for (.{
        .{ "i.alt = t", "i.alt" },
        .{ "l.href = t", "l.href" },
        .{ "l.href = 'data:,' + t", "l.href" },
        .{ "f.defaultValue = t", "f.defaultValue" },
        .{ "x.defaultValue = t", "x.defaultValue" },
        .{ "s.text = t", "s.text" },
        .{ "l.nonce = t", "s.nonce = t; s.nonce" },
        .{ "l.className = t", "l.className" },
        .{ "", "own.value" },
        .{ "l.setAttribute('href', 'x'); b.setAttribute('href', 'https://x.example/' + t)", "l.href" },
    }) |case| {
        _ = try engine.evalJs(case[0]);
        const n = try rounds(&engine, case[1]);
        errdefer std.debug.print("{s}: {d} times\n", .{ case[1], n });
        try testing.expect(n < 40);
    }
}

test "a style sheet that did not change costs a changed document nothing" {
    const change = "e.id = 'e' + n; getComputedStyle(e).color";
    const html = "<!doctype html><style id=s>p { color: red }</style><p id=e>x";
    const adopt = "var made = new CSSStyleSheet(); made.replaceSync('p { color: green }' + (window.more || '')); document.adoptedStyleSheets = [made];";
    var limits: engine_mod.EngineLimits = .{};
    limits.js.max_instructions = 1_000_000;
    var few = try open(limits, html);
    defer few.deinit();
    var many = try open(limits, html);
    defer many.deinit();
    _ = try few.evalJs(adopt);
    _ = try many.evalJs("var more = '/*' + 'x'.repeat(500000) + '*/'; s.append(more)");
    _ = try many.evalJs(adopt);
    for ([_]*BrowserEngine{ &few, &many }) |engine| _ = try engine.evalJs("getComputedStyle(e).color");
    const least = try rounds(&few, change);
    try testing.expect(least > 100);
    try testing.expect(try rounds(&many, change) > 0.9 * least);
}

test "script pays for finding out who observes a change" {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.max_instructions = 300_000;
    const change = "p.append(e); e.remove()";
    for ([_][]const u8{
        "for (var i = 0; i < 200; i++) new MutationObserver(() => {}).observe(document, { attributes: true, subtree: true })",
        "for (var i = 0; i < 200; i++) { (window.all ??= []).push(document.createNodeIterator(document)); while (all[i].nextNode()); }",
    }) |many| {
        var engine = try open(limits, "<!doctype html><p id=p><b id=e></b></p>");
        defer engine.deinit();
        const before = try rounds(&engine, change);
        _ = try engine.evalJs(many);
        const after = try rounds(&engine, change);
        errdefer std.debug.print("{s}: {d} and {d} times\n", .{ many, before, after });
        try testing.expect(before > 1000 and after < before / 5);
    }
}

test "a changed style sheet counts at once" {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.heap.stress = true;
    const html = "<!doctype html><style id=s>p { width: 1px }</style><p id=e>x";
    var engine = try open(limits, html);
    defer engine.deinit();
    const width = "[getComputedStyle(e).width, e.offsetWidth].join()";
    inline for (.{
        .{ "", "1px,1" },
        .{ "s.firstChild.data = 'p { width: 2px }'", "2px,2" },
        .{ "s.sheet.insertRule('p { width: 3px }', 1)", "3px,3" },
        .{ "s.sheet.cssRules[1].style.width = '4px'", "4px,4" },
        .{ "s.textContent = 'p { width: 5px }'", "5px,5" },
        .{ "var made = new CSSStyleSheet(); made.replaceSync('p { width: 6px }'); document.adoptedStyleSheets = [made]", "6px,6" },
        .{ "made.replaceSync('p { width: 7px }')", "7px,7" },
        .{ "var other = new CSSStyleSheet(); other.replaceSync('p { width: 8px }'); document.adoptedStyleSheets = [other]", "8px,8" },
    }) |step| {
        _ = try engine.evalJs(step[0]);
        try testing.expectEqualStrings(step[1], (try engine.evalJs(width)).string.bytes);
    }
    // The elements of the next document have the same numbers.
    for ([_][2][]const u8{
        .{ "<!doctype html><style id=s>p { width: 9px }</style><p id=e>x", "9px,9" },
        .{ "<!doctype html><style id=s>p { width: 10px }</style><p id=e>x", "10px,10" },
    }) |next| {
        try engine.navigateHtml(page_url, next[0]);
        _ = try engine.evalJs(names);
        try testing.expectEqualStrings(next[1], (try engine.evalJs(width)).string.bytes);
    }
}

test "the texts of a document have a limit together" {
    var limits: engine_mod.EngineLimits = .{};
    limits.dom.max_text_bytes = 1 << 20;
    var engine = try open(limits, "<!doctype html><p id=e><script>var t = 'x'.repeat(100000), keep = [];</script>");
    defer engine.deinit();
    // What was replaced or is gone does not count.
    _ = try engine.evalJs("for (var i = 0; i < 100; i++) { e.title = t; e.textContent = t + i; }");
    const caught = "var seen; try { for (var i = 0; i < 100; i++) e.setAttribute('a' + i, t); } catch (error) { seen = String(error); } seen";
    try testing.expect(std.mem.indexOf(u8, (try engine.evalJs(caught)).string.bytes, "TextLimitExceeded") != null);
    try testing.expectEqual(8, (try engine.evalJs("e.attributes.length - 2")).number);
    _ = try engine.evalJs("while (e.attributes.length) e.removeAttribute(e.attributes[0].name); e.title = 'small'");
    try testing.expectEqualStrings("small", (try engine.evalJs("e.title")).string.bytes);
}

const png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";
const png_scratch = 13 + 6; // IDAT and one filtered row with a spare byte.

const Host = struct {
    file: []const u8,

    /// The same image, each time as another one.
    fn load(ctx: ?*anyopaque, _: loads.Request) anyerror!loads.Reply {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        return .{ .answer = .{ .body = self.file } };
    }
};

fn isWhite(pixels: []const u8, x: usize, y: usize) bool {
    return std.mem.eql(u8, pixels[4 * (y * 40 + x) ..][0..3], &.{ 255, 255, 255 });
}

test "images are decoded when they are painted, and only as many as fit" {
    var file: [70]u8 = undefined;
    const encoded = png["data:image/png;base64,".len..];
    try std.base64.standard.Decoder.decode(file[0..try std.base64.standard.Decoder.calcSizeForSlice(encoded)], encoded);
    var host: Host = .{ .file = file[0..try std.base64.standard.Decoder.calcSizeForSlice(encoded)] };
    var limits: engine_mod.EngineLimits = .{};
    // The files themselves need no more than 10 times 70 bytes.
    limits.max_image_bytes = 700;
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 40, .viewport_height = 40, .limits = limits, .loader = .{ .ctx = &host, .load = Host.load } });
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><style>body { margin: 0 } img { display: block; width: 40px; height: 4px } .far { position: absolute; top: 100px }</style>" ++
        "<img class=far src=4><img src=0><img src=1><img src=2><img src=3><img src=2#a>");
    const pictures = &engine.state.files.pictures;
    try testing.expectEqual(5, pictures.known.count());
    _ = try engine.ensureLayout();
    try testing.expectEqual(0, pictures.pixel_bytes);
    // Three pixels and one decoder's scratch fit together.
    engine.state.options.limits.max_image_bytes = 12 + png_scratch;
    for (0..2) |_| {
        const pixels = try engine.renderRgba(testing.allocator);
        defer testing.allocator.free(pixels);
        for ([_]bool{ false, false, false, true, false, true }, 0..) |expected, i| {
            errdefer std.debug.print("image {d}\n", .{i});
            try testing.expectEqual(expected, isWhite(pixels, 20, 4 * i + 2));
        }
        try testing.expectEqual(12, pictures.pixel_bytes);
        try testing.expectEqual(12, pictures.painted_bytes);
    }
    try testing.expectEqual(1, engine.state.console.len());
    // Those that come into view take the place of those that left it.
    _ = try engine.evalJs("scrollTo(0, 1000)");
    const pixels = try engine.renderRgba(testing.allocator);
    defer testing.allocator.free(pixels);
    try testing.expect(!isWhite(pixels, 20, 38));
    try testing.expect(pictures.pixel_bytes <= 12);
}

test "a PNG allocation failure skips just that image and releases its charge" {
    var failing: testing.FailingAllocator = .init(testing.allocator, .{});
    var engine = try BrowserEngine.init(failing.allocator(), .{ .viewport_width = 40, .viewport_height = 40 });
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><body style='margin:0'><img width=40 height=40 src='" ++ png ++ "'>");
    _ = try engine.ensureLayout();
    const pictures = &engine.state.files.pictures;
    // Fail after the decoder has allocated its first scratch buffer.
    failing.fail_index = failing.alloc_index + 1;
    const skipped = try engine.renderRgba(testing.allocator);
    defer testing.allocator.free(skipped);
    failing.fail_index = std.math.maxInt(usize);
    try testing.expect(failing.has_induced_failure);
    try testing.expect(isWhite(skipped, 20, 20));
    try testing.expectEqual(0, pictures.painted_bytes);
    try testing.expectEqual(0, pictures.pixel_bytes);
    const retried = try engine.renderRgba(testing.allocator);
    defer testing.allocator.free(retried);
    try testing.expect(!isWhite(retried, 20, 20));
    try testing.expectEqual(4, pictures.painted_bytes);
}

test "the files of images have a limit together, whatever window shows them" {
    var file: [70]u8 = undefined;
    const encoded = png["data:image/png;base64,".len..];
    try std.base64.standard.Decoder.decode(file[0..try std.base64.standard.Decoder.calcSizeForSlice(encoded)], encoded);
    var host: Host = .{ .file = file[0..try std.base64.standard.Decoder.calcSizeForSlice(encoded)] };
    var limits: engine_mod.EngineLimits = .{};
    limits.max_image_bytes = 2 * host.file.len;
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits, .loader = .{ .ctx = &host, .load = Host.load } });
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><img src=0><iframe srcdoc='<img src=1><img src=2>'></iframe><script>var sizes = () => [document.images[0], ...frames[0].document.images].map(i => i.naturalWidth).join()</script>");
    for (0..4) |_| _ = try engine.tickTimers(10);
    try testing.expectEqualStrings("1,1,0", (try engine.evalJs("sizes()")).string.bytes);
}

test "one address with many fragments is one image" {
    var engine = try open(.{}, "<!doctype html><script>for (var i = 0; i < 50; i++) { var m = new Image(); m.src = '" ++ png ++ "#' + i; document.documentElement.append(m); }</script>");
    defer engine.deinit();
    _ = try engine.tickTimers(0);
    try testing.expectEqual(1, engine.state.files.pictures.known.count());
    try testing.expectEqual(50, (try engine.evalJs("[...document.images].filter((i) => i.complete && i.naturalWidth === 1).length")).number);
    try testing.expectEqualStrings("49", (try engine.evalJs("document.images[49].currentSrc.split('#')[1]")).string.bytes);
}

test "style sheet images share a byte limit and reuse decoded URLs at the limit" {
    const payload = png["data:image/png;".len..];
    var engine = try open(.{}, "<!doctype html><style>body { margin: 0 } p { margin: 0; height: 4px; background-image: url(" ++ png ++ ") }" ++
        ".second { background-image: url(data:image/png;name=b;" ++ payload ++ ") }" ++
        ".third { background-image: url(data:image/png;name=c;" ++ payload ++ ") }</style>" ++
        "<p><p class=second><p class=third><p style='top: 4px'>");
    defer engine.deinit();
    const page = try engine.ensureLayout();
    try testing.expectEqual(3, page.images.items.len);
    const pictures = &engine.state.files.pictures;
    try testing.expectEqual(3, pictures.known.count());
    try testing.expectEqual(0, pictures.pixel_bytes);
    // Two pixels and the scratch of one decoder.
    engine.state.options.limits.max_image_bytes = 8 + png_scratch;
    const pixels = try engine.renderRgba(testing.allocator);
    defer testing.allocator.free(pixels);
    try testing.expectEqual(8, pictures.pixel_bytes);
    for ([_]bool{ false, false, true, false }, 0..) |expected, i| try testing.expectEqual(expected, isWhite(pixels, 20, 4 * i + 2));
}
