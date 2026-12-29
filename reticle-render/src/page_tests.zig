const std = @import("std");
const render = @import("render");
const media_mod = @import("media");
const layout_mod = @import("layout");
const test_support = @import("test_support.zig");

const makeSolidPngDataUri = test_support.makeSolidPngDataUri;

test "end-to-end real-web page render: navbar, flex cards, grid, inline svg, data-uri img, form, scrollbox, and PNG roundtrip" {
    const allocator = std.testing.allocator;

    const img_uri = try makeSolidPngDataUri(allocator, 220, 40, 60, 255);
    defer allocator.free(img_uri);

    const html = try std.fmt.allocPrint(allocator,
        \\<!doctype html>
        \\<html>
        \\<head>
        \\  <title>Real Web Test</title>
        \\  <style>
        \\    body {{ background-color: #f8fafc; margin: 0; font-size: 16px; }}
        \\    .navbar {{ display: flex; justify-content: space-between; align-items: center; background-color: #1e293b; height: 48px; padding-left: 16px; padding-right: 16px; }}
        \\    .nav-link {{ color: #ffffff; }}
        \\    .cards {{ display: flex; column-gap: 12px; padding-top: 12px; padding-left: 16px; padding-right: 16px; }}
        \\    .card {{ flex-grow: 1; height: 72px; background-color: #3b82f6; border-radius: 8px; border-color: #1d4ed8; border-top-width: 2px; border-right-width: 2px; border-bottom-width: 2px; border-left-width: 2px; }}
        \\    .card.alt {{ background-color: #10b981; }}
        \\    .grid-sec {{ display: grid; grid-template-columns: 64px 64px 1fr; column-gap: 10px; padding-top: 12px; padding-left: 16px; padding-right: 16px; }}
        \\    .media-row {{ display: flex; column-gap: 12px; padding-top: 12px; padding-left: 16px; }}
        \\    .scroll-box {{ overflow-y: scroll; width: 200px; height: 60px; background-color: #e2e8f0; margin-left: 16px; margin-top: 12px; }}
        \\    .scroll-inner {{ height: 180px; background-color: #f59e0b; }}
        \\  </style>
        \\</head>
        \\<body>
        \\  <header class="navbar" id="hdr">
        \\    <a id="docs-link" class="nav-link" href="/docs">Docs</a>
        \\    <form id="search-form">
        \\      <input id="q-input" name="q" type="search" value="zig">
        \\      <button id="go-btn" name="go" type="submit">Go</button>
        \\    </form>
        \\  </header>
        \\  <section class="cards">
        \\    <div id="card-1" class="card">Card One</div>
        \\    <div id="card-2" class="card alt">Card Two</div>
        \\  </section>
        \\  <section class="grid-sec">
        \\    <svg id="icon-svg" width="48" height="48" viewBox="0 0 48 48"><rect x="0" y="0" width="48" height="48" fill="#8b5cf6"/></svg>
        \\    <img id="pic-img" width="48" height="48" src="{s}">
        \\    <div id="grid-text" style="background-color: #0ea5e9; height: 48px;">Grid Panel</div>
        \\  </section>
        \\  <div id="scroller" class="scroll-box">
        \\    <div id="scroll-child" class="scroll-inner">Tall content</div>
        \\  </div>
        \\</body>
        \\</html>
    , .{img_uri});
    defer allocator.free(html);

    var rendered = try render.renderPage(allocator, html, .{
        .viewport_width = 480,
        .viewport_height = 320,
    });
    defer rendered.deinit();

    // 1. Navbar pixel should be #1e293b (30, 41, 59) at top-left (x=4, y=4).
    const hdr_px = rendered.framebuffer.getPixel(4, 4);
    try std.testing.expectEqual(@as(u8, 0x1e), hdr_px.r);
    try std.testing.expectEqual(@as(u8, 0x29), hdr_px.g);
    try std.testing.expectEqual(@as(u8, 0x3b), hdr_px.b);

    // 2. Card 1 center should be #3b82f6 (59, 130, 246) or text over it; check interior corner of card 1.
    const card1_lid = rendered.page.findLayoutNodeById("card-1") orelse return error.TestUnexpectedResult;
    const c1_rect = rendered.page.tree.nodes.items[card1_lid].geom.border;
    const c1_px = rendered.framebuffer.getPixel(@intFromFloat(c1_rect.x + c1_rect.w - 10), @intFromFloat(c1_rect.y + c1_rect.h - 10));
    try std.testing.expectEqual(@as(u8, 0x3b), c1_px.r);
    try std.testing.expectEqual(@as(u8, 0x82), c1_px.g);
    try std.testing.expectEqual(@as(u8, 0xf6), c1_px.b);

    // 3. Inline <svg> icon center should be purple #8b5cf6 (139, 92, 246).
    const svg_lid = rendered.page.findLayoutNodeById("icon-svg") orelse return error.TestUnexpectedResult;
    const svg_rect = rendered.page.tree.nodes.items[svg_lid].geom.content;
    const svg_px = rendered.framebuffer.getPixel(@intFromFloat(svg_rect.x + 24), @intFromFloat(svg_rect.y + 24));
    try std.testing.expectEqual(@as(u8, 0x8b), svg_px.r);
    try std.testing.expectEqual(@as(u8, 0x5c), svg_px.g);
    try std.testing.expectEqual(@as(u8, 0xf6), svg_px.b);

    // 4. Data-URI PNG <img> center should be crimson (220, 40, 60).
    const img_lid = rendered.page.findLayoutNodeById("pic-img") orelse return error.TestUnexpectedResult;
    const img_rect = rendered.page.tree.nodes.items[img_lid].geom.content;
    const img_px = rendered.framebuffer.getPixel(@intFromFloat(img_rect.x + 24), @intFromFloat(img_rect.y + 24));
    try std.testing.expectEqual(@as(u8, 220), img_px.r);
    try std.testing.expectEqual(@as(u8, 40), img_px.g);
    try std.testing.expectEqual(@as(u8, 60), img_px.b);

    // 5. Scroll box clips child beyond 60px height: below scroll-box bottom should be body background #f8fafc.
    const scr_lid = rendered.page.findLayoutNodeById("scroller") orelse return error.TestUnexpectedResult;
    const scr_rect = rendered.page.tree.nodes.items[scr_lid].geom.border;
    const below_y: u32 = @intFromFloat(scr_rect.bottom() + 10);
    const below_px = rendered.framebuffer.getPixel(@intFromFloat(scr_rect.x + 20), below_y);
    try std.testing.expectEqual(@as(u8, 0xf8), below_px.r);
    try std.testing.expectEqual(@as(u8, 0xfa), below_px.g);
    try std.testing.expectEqual(@as(u8, 0xfc), below_px.b);

    // 6. Encode framebuffer to PNG and round-trip decode via media_mod.decodePng.
    const png_out = try rendered.toPng(allocator);
    defer allocator.free(png_out);
    try std.testing.expect(png_out.len > 64);

    var decoded = try media_mod.decodePng(allocator, png_out, .{}, .straight);
    defer decoded.deinit(allocator);
    try std.testing.expectEqual(@as(u32, 480), decoded.width);
    try std.testing.expectEqual(@as(u32, 320), decoded.height);
    try std.testing.expectEqualSlices(u8, rendered.framebuffer.pixels, decoded.pixels);
}

test "hit-test inspection bridge: ancestor link href, form controls, and scrollPage update" {
    const allocator = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html>
        \\<body style="margin: 0; background-color: #ffffff;">
        \\  <div style="padding-top: 10px; padding-left: 10px;">
        \\    <a id="nav-a" href="https://example.com/guide" style="display: inline-block; width: 120px; height: 32px; background-color: #2563eb; color: #ffffff;">
        \\      <span>Read Guide</span>
        \\    </a>
        \\  </div>
        \\  <div style="padding-top: 10px; padding-left: 10px;">
        \\    <input id="email-in" name="email" type="email" value="a@b.c">
        \\    <button id="sub-btn" name="submit_form" type="submit">Send</button>
        \\  </div>
        \\  <div id="box" style="overflow-y: scroll; width: 120px; height: 40px; margin-left: 10px; margin-top: 10px;">
        \\    <div id="top-item" style="height: 40px; background-color: #ef4444;">Top</div>
        \\    <div id="bot-item" style="height: 40px; background-color: #22c55e;">Bottom</div>
        \\  </div>
        \\</body>
        \\</html>
    ;

    var rendered = try render.renderPage(allocator, html, .{
        .viewport_width = 400,
        .viewport_height = 240,
    });
    defer rendered.deinit();

    // Hit the link box.
    const a_lid = rendered.page.findLayoutNodeById("nav-a") orelse return error.TestUnexpectedResult;
    const a_rect = rendered.page.tree.nodes.items[a_lid].geom.border;
    const hit_a = render.hitTestPage(&rendered.page, a_rect.x + 10, a_rect.y + 10) orelse return error.TestUnexpectedResult;
    try std.testing.expect(hit_a.interactive);
    try std.testing.expectEqualStrings("https://example.com/guide", hit_a.href orelse return error.TestUnexpectedResult);

    // Hit the email input.
    const in_lid = rendered.page.findLayoutNodeById("email-in") orelse return error.TestUnexpectedResult;
    const in_rect = rendered.page.tree.nodes.items[in_lid].geom.border;
    const hit_in = render.hitTestPage(&rendered.page, in_rect.x + 12, in_rect.y + 12) orelse return error.TestUnexpectedResult;
    try std.testing.expect(hit_in.interactive);
    try std.testing.expectEqualStrings("email", hit_in.control_name orelse return error.TestUnexpectedResult);
    try std.testing.expectEqualStrings("email", hit_in.control_type orelse return error.TestUnexpectedResult);

    // Hit the submit button.
    const btn_lid = rendered.page.findLayoutNodeById("sub-btn") orelse return error.TestUnexpectedResult;
    const btn_rect = rendered.page.tree.nodes.items[btn_lid].geom.border;
    const hit_btn = render.hitTestPage(&rendered.page, btn_rect.x + 8, btn_rect.y + 8) orelse return error.TestUnexpectedResult;
    try std.testing.expect(hit_btn.interactive);
    try std.testing.expectEqualStrings("submit_form", hit_btn.control_name orelse return error.TestUnexpectedResult);

    // Scroll the scroll-box down by 40px so `bot-item` (green) moves into view and replaces `top-item` (red).
    const box_lid = rendered.page.findLayoutNodeById("box") orelse return error.TestUnexpectedResult;
    const box_rect = rendered.page.tree.nodes.items[box_lid].geom.border;
    const hit_before = render.hitTestPage(&rendered.page, box_rect.x + 10, box_rect.y + 10) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("top-item", hit_before.id orelse return error.TestUnexpectedResult);

    try std.testing.expect(try render.scrollPage(&rendered.page, box_lid, 0, 40));
    try render.rasterize(&rendered.page, &rendered.framebuffer, layout_mod.Color.white);

    const hit_after = render.hitTestPage(&rendered.page, box_rect.x + 10, box_rect.y + 10) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("bot-item", hit_after.id orelse return error.TestUnexpectedResult);
    const scrolled_px = rendered.framebuffer.getPixel(@intFromFloat(box_rect.x + 80), @intFromFloat(box_rect.y + 20));
    try std.testing.expectEqual(@as(u8, 0x22), scrolled_px.r);
    try std.testing.expectEqual(@as(u8, 0xc5), scrolled_px.g);
    try std.testing.expectEqual(@as(u8, 0x5e), scrolled_px.b);
}

test "external stylesheet, CSS custom properties, media queries, and inline style precedence" {
    const allocator = std.testing.allocator;

    const ext_css =
        \\body { --accent: #ff5500; }
        \\#hero { width: 200px; height: 50px; background-color: #111111; }
        \\@media (min-width: 300px) {
        \\  #hero { background-color: var(--accent); }
        \\}
        \\#over { width: 100px; height: 40px; background-color: #00ff00; }
    ;
    const html =
        \\<div id="hero"></div>
        \\<div id="over" style="background-color: #0000ff;"></div>
    ;

    var rendered = try render.renderPage(allocator, html, .{
        .viewport_width = 320,
        .viewport_height = 160,
        .external_stylesheets = &.{ext_css},
    });
    defer rendered.deinit();

    // #hero matched @media (min-width: 300px) + var(--accent) -> #ff5500.
    const hero_px = rendered.framebuffer.getPixel(10, 10);
    try std.testing.expectEqual(@as(u8, 0xff), hero_px.r);
    try std.testing.expectEqual(@as(u8, 0x55), hero_px.g);
    try std.testing.expectEqual(@as(u8, 0x00), hero_px.b);

    // #over inline style overrides external stylesheet -> #0000ff.
    const over_px = rendered.framebuffer.getPixel(10, 60);
    try std.testing.expectEqual(@as(u8, 0x00), over_px.r);
    try std.testing.expectEqual(@as(u8, 0x00), over_px.g);
    try std.testing.expectEqual(@as(u8, 0xff), over_px.b);
}

test "the text of style elements counts only where it is wanted" {
    for ([_]bool{ true, false }) |reads| {
        var page = try render.buildPage(std.testing.allocator, "<style>p { width: 30px }</style><p id=p>x</p>", .{
            .external_stylesheets = &.{"p { width: 20px }"},
            .reads_style_elements = reads,
        });
        defer page.deinit();
        const box = page.tree.nodes.items[page.findLayoutNodeById("p").?].geom.border;
        try std.testing.expectEqual(@as(f32, if (reads) 30 else 20), box.w);
    }
}

test "preloaded resource map (PNG + SVG) and opacity compositing" {
    const allocator = std.testing.allocator;

    // 2x2 solid green PNG bytes.
    const green_pixels = [_]u8{
        0, 200, 0, 255, 0, 200, 0, 255,
        0, 200, 0, 255, 0, 200, 0, 255,
    };
    const png_bytes = try render.encodePng(allocator, 2, 2, &green_pixels);
    defer allocator.free(png_bytes);

    const svg_bytes = "<svg width=\"32\" height=\"32\" viewBox=\"0 0 32 32\"><rect x=\"0\" y=\"0\" width=\"32\" height=\"32\" fill=\"#ff00ff\"/></svg>";

    const html =
        \\<div style="display: flex; column-gap: 8px;">
        \\  <img id="res-png" width="32" height="32" src="/assets/logo.png">
        \\  <img id="res-svg" width="32" height="32" src="/assets/badge.svg">
        \\  <div id="half" style="width: 32px; height: 32px; background-color: #000000; opacity: 0.5;"></div>
        \\</div>
    ;

    var rendered = try render.renderPage(allocator, html, .{
        .viewport_width = 200,
        .viewport_height = 80,
        .resources = &.{
            .{ .url = "/assets/logo.png", .bytes = png_bytes },
            .{ .url = "/assets/badge.svg", .bytes = svg_bytes },
        },
        .background = layout_mod.Color.white,
    });
    defer rendered.deinit();

    const p1 = rendered.framebuffer.getPixel(16, 16);
    try std.testing.expectEqual(@as(u8, 0), p1.r);
    try std.testing.expectEqual(@as(u8, 200), p1.g);
    try std.testing.expectEqual(@as(u8, 0), p1.b);

    const p2 = rendered.framebuffer.getPixel(56, 16);
    try std.testing.expectEqual(@as(u8, 255), p2.r);
    try std.testing.expectEqual(@as(u8, 0), p2.g);
    try std.testing.expectEqual(@as(u8, 255), p2.b);

    // 50% black over white background -> ~128 gray.
    const p3 = rendered.framebuffer.getPixel(96, 16);
    try std.testing.expect(p3.r >= 125 and p3.r <= 130);
    try std.testing.expect(p3.g >= 125 and p3.g <= 130);
    try std.testing.expect(p3.b >= 125 and p3.b <= 130);
}

test "options.focused gives one element its :focus style" {
    const html =
        \\<html><head><style>body { margin: 0; } p { margin: 0; height: 20px; background: #ff0000; } p:focus { background: #0000ff; }</style></head>
        \\<body><p key="1"></p><p key="2"></p></body></html>
    ;
    const red = [3]u8{ 255, 0, 0 };
    const blue = [3]u8{ 0, 0, 255 };
    const Case = struct { focused: ?[]const u8, colors: [2][3]u8 };
    for ([_]Case{
        .{ .focused = null, .colors = .{ red, red } },
        .{ .focused = "2", .colors = .{ red, blue } },
        .{ .focused = "3", .colors = .{ red, red } },
    }) |case| {
        var result = try render.renderPage(std.testing.allocator, html, .{
            .viewport_width = 40,
            .viewport_height = 40,
            .focused = if (case.focused) |value| .{ .name = "key", .value = value } else null,
        });
        defer result.deinit();
        for (case.colors, 0..) |color, row| {
            const px = result.framebuffer.getPixel(20, @intCast(row * 20 + 10));
            try std.testing.expectEqual(color, [3]u8{ px.r, px.g, px.b });
        }
    }
}

test "a password shows one bullet for each character and a placeholder stays readable" {
    const allocator = std.testing.allocator;
    const style = "<style>body { margin: 0; } input { display: block; color: #000000; }</style>";
    const opts: render.RenderOptions = .{ .viewport_width = 200, .viewport_height = 40 };
    var page = try render.renderPage(allocator, style ++ "<input type=\"PassWord\" value=\"a\u{e9}\u{1f600} b\">", opts);
    defer page.deinit();
    try std.testing.expectEqual(@as(usize, 1), countText(&page.page));
    const run = firstText(&page.page);
    try std.testing.expectEqualStrings("\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}", run.text);
    // The built-in glyphs have no bullet, so dots are drawn: ink in the middle of the line only.
    const cell = run.rect.w / 5;
    for (0..5) |i| {
        const x: usize = @intFromFloat(run.rect.x + cell * (@as(f32, @floatFromInt(i)) + 0.5));
        const y: usize = @intFromFloat(run.baseline - run.font.size * 0.36);
        const edge: usize = @intFromFloat(run.rect.x + cell * @as(f32, @floatFromInt(i)));
        try std.testing.expect(page.framebuffer.pixels[(y * 200 + x) * 4] < 64);
        try std.testing.expect(page.framebuffer.pixels[(y * 200 + edge) * 4] > 192);
        try std.testing.expect(page.framebuffer.pixels[((y + 5) * 200 + x) * 4] > 192);
    }

    var hint = try render.buildPage(allocator, style ++ "<input type=\"password\" placeholder=\"Secret\">", opts);
    defer hint.deinit();
    try std.testing.expectEqualStrings("Secret", firstText(&hint).text);
}

fn countText(page: *const render.PageContext) usize {
    var count: usize = 0;
    for (page.render_list.commands.items) |cmd| count += @intFromBool(cmd.kind == .draw_text);
    return count;
}

fn firstText(page: *const render.PageContext) @TypeOf(page.render_list.commands.items[0]) {
    for (page.render_list.commands.items) |cmd| if (cmd.kind == .draw_text) return cmd;
    unreachable;
}

test "a box without paint can be hit but changes no pixel" {
    const allocator = std.testing.allocator;
    const opts: render.RenderOptions = .{ .viewport_width = 100, .viewport_height = 100 };
    const style = "<style>body { margin: 0; } div { width: 40px; height: 40px; border-radius: 20px; }</style>";
    var bare = try render.renderPage(allocator, style, opts);
    defer bare.deinit();
    var boxed = try render.renderPage(allocator, style ++ "<div id=\"a\" style=\"transform: translate(50px, 0)\"></div>", opts);
    defer boxed.deinit();
    try std.testing.expectEqualStrings("a", render.hitTestPage(&boxed.page, 70, 20).?.id orelse "");
    try std.testing.expect(!std.mem.eql(u8, "a", render.hitTestPage(&boxed.page, 51, 1).?.id orelse ""));
    try std.testing.expect(!std.mem.eql(u8, "a", render.hitTestPage(&boxed.page, 20, 20).?.id orelse ""));
    try std.testing.expectEqualSlices(u8, bare.framebuffer.pixels, boxed.framebuffer.pixels);
    const d = try render.diffDisplayLists(allocator, &bare.page, &boxed.page, opts.viewport_width, opts.viewport_height);
    try std.testing.expect(d.dirty.isEmpty());
}

test "an attribute that the options name says what the style attribute beside it sets" {
    const html = "<!doctype html><html><body><p style='color:#f00' over='color:#00f'>a</p><p style='color:#f00'>b</p>" ++
        "<svg width='2' height='2'><rect width='2' height='2' style='fill:#f00' over='fill:#00f'/></svg></body></html>";
    const red: layout_mod.Color = .{ .r = 255, .g = 0, .b = 0, .a = 255 };
    const blue: layout_mod.Color = .{ .r = 0, .g = 0, .b = 255, .a = 255 };
    for ([_]?[]const u8{ null, "over" }, [_]layout_mod.Color{ red, blue }) |name, first| {
        var page = try render.buildPage(std.testing.allocator, html, .{ .style_override = name });
        defer page.deinit();
        var colors: [2]layout_mod.Color = undefined;
        var count: usize = 0;
        for (page.tree.nodes.items) |n| if (n.kind == .text and n.text.len == 1) {
            colors[count] = page.tree.nodes.items[n.parent].style.color;
            count += 1;
        };
        try std.testing.expectEqual([2]layout_mod.Color{ first, red }, colors);
        try std.testing.expectEqualSlices(u8, &.{ first.r, first.g, first.b, 255 }, page.images.items[0].pixels[0..4]);
    }
}
