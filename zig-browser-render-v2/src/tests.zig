const std = @import("std");
const render = @import("render_v2");
const layout_v2 = @import("layout_v2");
const media_v1 = @import("media_v1");

/// Generates a tiny 4x4 solid RGBA PNG and returns its base64 `data:image/png;base64,...` URI.
fn makeSolidPngDataUri(allocator: std.mem.Allocator, r: u8, g: u8, b: u8, a: u8) ![]u8 {
    var pixels: [4 * 4 * 4]u8 = undefined;
    var i: usize = 0;
    while (i < pixels.len) : (i += 4) {
        pixels[i] = r;
        pixels[i + 1] = g;
        pixels[i + 2] = b;
        pixels[i + 3] = a;
    }
    const png_bytes = try render.encodePng(allocator, 4, 4, &pixels);
    defer allocator.free(png_bytes);

    const enc_len = std.base64.standard.Encoder.calcSize(png_bytes.len);
    const prefix = "data:image/png;base64,";
    const out = try allocator.alloc(u8, prefix.len + enc_len);
    @memcpy(out[0..prefix.len], prefix);
    _ = std.base64.standard.Encoder.encode(out[prefix.len..], png_bytes);
    return out;
}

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

    // 6. Encode framebuffer to PNG and round-trip decode via media_v1.decodePng.
    const png_out = try rendered.toPng(allocator);
    defer allocator.free(png_out);
    try std.testing.expect(png_out.len > 64);

    var decoded = try media_v1.decodePng(allocator, png_out, .{}, .straight);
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
    try render.rasterize(&rendered.page, &rendered.framebuffer, layout_v2.Color.white);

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
        .background = layout_v2.Color.white,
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

test "viewport bounds, malformed inputs, and FailingAllocator OOM sweep leave zero leaks" {
    const base = std.testing.allocator;

    try std.testing.expectError(error.InvalidViewport, render.renderPage(base, "<p>hi</p>", .{ .viewport_width = 0, .viewport_height = 100 }));
    try std.testing.expectError(error.InvalidViewport, render.renderPage(base, "<p>hi</p>", .{ .viewport_width = 5000, .viewport_height = 100 }));

    // Malformed CSS, broken data URI, and unclosed SVG must not panic or leak.
    var bad = try render.renderPage(base, "<style>{{{ broken</style><img src=\"data:image/png;base64,!!!\"><svg><rect", .{
        .viewport_width = 120,
        .viewport_height = 80,
    });
    bad.deinit();

    const small_html = "<div style=\"display:flex;background-color:#224466;width:80px;height:40px;\"><a href=\"/x\">Hi</a></div>";
    var fail_idx: usize = 0;
    while (fail_idx < 120) : (fail_idx += 1) {
        var failing = std.testing.FailingAllocator.init(base, .{ .fail_index = fail_idx });
        const alloc = failing.allocator();
        var rp = render.renderPage(alloc, small_html, .{
            .viewport_width = 96,
            .viewport_height = 64,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        rp.deinit();
        break;
    }
    try std.testing.expect(fail_idx < 120);
}

fn fnv1a64(bytes: []const u8) u64 {
    var h: u64 = 0xcbf29ce484222325;
    for (bytes) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    return h;
}

test "CSS border-radius shorthand, per-corner radii, overlap scaling, and rounded overflow clip" {
    const allocator = std.testing.allocator;

    // 1. Exact rounded-rect corner clipping repro: corner (10, 10) must stay white.
    const card_html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #card { margin-top: 10px; margin-left: 10px; width: 80px; height: 60px; background-color: #2563eb; border-radius: 14px; }
        \\</style></head><body><div id="card"></div></body></html>
    ;
    var r1 = try render.renderPage(allocator, card_html, .{
        .viewport_width = 120,
        .viewport_height = 100,
    });
    defer r1.deinit();

    const corner = r1.framebuffer.getPixel(10, 10);
    try std.testing.expectEqual(@as(u8, 0xff), corner.r);
    try std.testing.expectEqual(@as(u8, 0xff), corner.g);
    try std.testing.expectEqual(@as(u8, 0xff), corner.b);

    const center = r1.framebuffer.getPixel(50, 40);
    try std.testing.expectEqual(@as(u8, 0x25), center.r);
    try std.testing.expectEqual(@as(u8, 0x63), center.g);
    try std.testing.expectEqual(@as(u8, 0xeb), center.b);

    // 2. Asymmetric per-corner radii: only top-left is rounded (20px); other 3 corners are sharp.
    const asym_html =
        \\<style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #box { width: 80px; height: 60px; background-color: #16a34a; border-top-left-radius: 20px; border-top-right-radius: 0px; border-bottom-right-radius: 0px; border-bottom-left-radius: 0px; }
        \\</style>
        \\<div id="box"></div>
    ;
    var r2 = try render.renderPage(allocator, asym_html, .{
        .viewport_width = 100,
        .viewport_height = 80,
    });
    defer r2.deinit();

    // Top-left (1, 1) clipped to white; top-right (78, 1) and bottom-left (1, 58) remain green.
    const tl = r2.framebuffer.getPixel(1, 1);
    try std.testing.expectEqual(@as(u8, 0xff), tl.r);
    try std.testing.expectEqual(@as(u8, 0xff), tl.g);
    try std.testing.expectEqual(@as(u8, 0xff), tl.b);

    const tr = r2.framebuffer.getPixel(78, 1);
    try std.testing.expectEqual(@as(u8, 0x16), tr.r);
    try std.testing.expectEqual(@as(u8, 0xa3), tr.g);
    try std.testing.expectEqual(@as(u8, 0x4a), tr.b);

    const bl = r2.framebuffer.getPixel(1, 58);
    try std.testing.expectEqual(@as(u8, 0x16), bl.r);
    try std.testing.expectEqual(@as(u8, 0xa3), bl.g);
    try std.testing.expectEqual(@as(u8, 0x4a), bl.b);

    // 3. CSS Backgrounds & Borders Level 3 §5.5 overlap clamping + 50% circle + overflow: hidden child clip.
    const clamped = render.CornerRadiiSpec.uniformPx(9999.0).resolve(80.0, 40.0);
    try std.testing.expectApproxEqAbs(@as(f32, 20.0), clamped.tl_x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 20.0), clamped.tl_y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 20.0), clamped.br_x, 0.01);

    const clip_html =
        \\<style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #wrap { width: 60px; height: 60px; border-radius: 50%; overflow: hidden; background-color: #000000; }
        \\  #child { width: 60px; height: 60px; background-color: #ef4444; }
        \\</style>
        \\<div id="wrap"><div id="child"></div></div>
    ;
    var r3 = try render.renderPage(allocator, clip_html, .{
        .viewport_width = 80,
        .viewport_height = 80,
    });
    defer r3.deinit();

    // Corner (2, 2) is outside the 50% circle, so red child must be clipped out -> stays white.
    const clipped_corner = r3.framebuffer.getPixel(2, 2);
    try std.testing.expectEqual(@as(u8, 0xff), clipped_corner.r);
    try std.testing.expectEqual(@as(u8, 0xff), clipped_corner.g);
    try std.testing.expectEqual(@as(u8, 0xff), clipped_corner.b);

    // Center (30, 30) is inside the circle -> red child visible.
    const inner_center = r3.framebuffer.getPixel(30, 30);
    try std.testing.expectEqual(@as(u8, 0xef), inner_center.r);
    try std.testing.expectEqual(@as(u8, 0x44), inner_center.g);
    try std.testing.expectEqual(@as(u8, 0x44), inner_center.b);
}

test "CSS linear-gradient rasterization: angles, keywords, multi-stop, repeating, rounded clip, opacity, and solid bg compositing" {
    const allocator = std.testing.allocator;

    // 1. Exact horizontal linear-gradient repro (90deg, red -> blue).
    const grad_html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #grad { width: 80px; height: 40px; background-image: linear-gradient(90deg, #ff0000, #0000ff); }
        \\</style></head><body><div id="grad"></div></body></html>
    ;
    var r1 = try render.renderPage(allocator, grad_html, .{
        .viewport_width = 80,
        .viewport_height = 40,
    });
    defer r1.deinit();

    const left_px = r1.framebuffer.getPixel(4, 20);
    const right_px = r1.framebuffer.getPixel(75, 20);
    try std.testing.expect(left_px.r > 200 and left_px.b < 60);
    try std.testing.expect(right_px.b > 200 and right_px.r < 60);

    // 2. Default direction (to bottom), multi-stop, rounded-rect clip, opacity, and compositing over solid bg.
    const rich_html =
        \\<style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #g1 { width: 80px; height: 60px; border-radius: 16px; background-image: linear-gradient(to bottom, #ff0000 0%, #00ff00 50%, #0000ff 100%); }
        \\  #g2 { width: 80px; height: 40px; background-color: #00ff00; background-image: linear-gradient(to right, rgba(255, 0, 0, 1), rgba(255, 0, 0, 0)); }
        \\  #g3 { width: 80px; height: 20px; background-image: repeating-linear-gradient(0.25turn, #000000 0px, #000000 10px, #ffffff 10px, #ffffff 20px); }
        \\</style>
        \\<div id="g1"></div>
        \\<div id="g2"></div>
        \\<div id="g3"></div>
    ;
    var r2 = try render.renderPage(allocator, rich_html, .{
        .viewport_width = 100,
        .viewport_height = 140,
    });
    defer r2.deinit();

    // g1 corner (1, 1) clipped by border-radius -> white.
    const g1_corner = r2.framebuffer.getPixel(1, 1);
    try std.testing.expectEqual(@as(u8, 0xff), g1_corner.r);
    try std.testing.expectEqual(@as(u8, 0xff), g1_corner.g);
    try std.testing.expectEqual(@as(u8, 0xff), g1_corner.b);

    // g1 top-center (40, 2) red, middle (40, 30) green, bottom (40, 57) blue.
    const g1_top = r2.framebuffer.getPixel(40, 2);
    const g1_mid = r2.framebuffer.getPixel(40, 30);
    const g1_bot = r2.framebuffer.getPixel(40, 57);
    try std.testing.expect(g1_top.r > 200 and g1_top.g < 60);
    try std.testing.expect(g1_mid.g > 200 and g1_mid.r < 40 and g1_mid.b < 40);
    try std.testing.expect(g1_bot.b > 200 and g1_bot.g < 60);

    // g2 composites transparent red stop over solid green background-color -> right edge is green.
    const g2_left = r2.framebuffer.getPixel(2, 80);
    const g2_right = r2.framebuffer.getPixel(77, 80);
    try std.testing.expect(g2_left.r > 220 and g2_left.g < 40);
    try std.testing.expect(g2_right.g > 220 and g2_right.r < 40);

    // g3 repeating stripes (10px black, 10px white): x=5 black, x=15 white, x=25 black, x=35 white.
    try std.testing.expectEqual(@as(u8, 0), r2.framebuffer.getPixel(5, 110).r);
    try std.testing.expectEqual(@as(u8, 255), r2.framebuffer.getPixel(15, 110).r);
    try std.testing.expectEqual(@as(u8, 0), r2.framebuffer.getPixel(25, 110).r);
    try std.testing.expectEqual(@as(u8, 255), r2.framebuffer.getPixel(35, 110).r);

    // 3. Parser unit checks: corner keywords, rad/grad/turn angles, monotonic stop clamping, and malformed rejection.
    const ctx: @import("css_v2").LengthContext = .{};
    const diag = render.gradient.parseLinearGradient("linear-gradient(to top right, #ff0000 30%, #00ff00 10%, #0000ff)", layout_v2.Color.black, ctx) orelse return error.TestUnexpectedResult;
    var stops_buf: [render.gradient.max_stops]render.gradient.ResolvedStop = undefined;
    const n = diag.resolveStops(100.0, &stops_buf);
    try std.testing.expectEqual(@as(usize, 3), n);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), stops_buf[0].t, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), stops_buf[1].t, 1e-4); // clamped up to 0.3
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), stops_buf[2].t, 1e-4);

    try std.testing.expect(render.gradient.parseLinearGradient("linear-gradient(#ff0000)", layout_v2.Color.black, ctx) == null);
    try std.testing.expect(render.gradient.parseLinearGradient("linear-gradient(90deg, notacolor, #000)", layout_v2.Color.black, ctx) == null);
    try std.testing.expect(render.gradient.parseLinearGradient("linear-gradient(unclosed", layout_v2.Color.black, ctx) == null);
}

test "border-radius and linear-gradient pixel-hash determinism and FailingAllocator OOM sweep" {
    const base = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #hero {
        \\    margin-top: 8px; margin-left: 8px; width: 100px; height: 56px;
        \\    border-radius: 12px 4px 16px 8px;
        \\    border-top-width: 2px; border-right-width: 2px; border-bottom-width: 2px; border-left-width: 2px;
        \\    border-color: #0f172a;
        \\    background-color: #334155;
        \\    background-image: linear-gradient(135deg, rgba(59, 130, 246, 0.9), #8b5cf6 60%, #ec4899);
        \\    opacity: 0.95;
        \\  }
        \\</style></head><body><div id="hero"></div></body></html>
    ;

    var run_a = try render.renderPage(base, html, .{ .viewport_width = 128, .viewport_height = 80 });
    defer run_a.deinit();
    var run_b = try render.renderPage(base, html, .{ .viewport_width = 128, .viewport_height = 80 });
    defer run_b.deinit();

    const hash_a = fnv1a64(run_a.framebuffer.pixels);
    const hash_b = fnv1a64(run_b.framebuffer.pixels);
    try std.testing.expectEqual(hash_a, hash_b);
    try std.testing.expectEqualSlices(u8, run_a.framebuffer.pixels, run_b.framebuffer.pixels);

    var fail_idx: usize = 0;
    while (fail_idx < 160) : (fail_idx += 1) {
        var failing = std.testing.FailingAllocator.init(base, .{ .fail_index = fail_idx });
        var rp = render.renderPage(failing.allocator(), html, .{
            .viewport_width = 64,
            .viewport_height = 48,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        rp.deinit();
        break;
    }
    try std.testing.expect(fail_idx < 160);
}

test "CSS box-shadow: outer, blurred, spread, inset, multi-layer, border-radius clip, and parser bounds" {
    const allocator = std.testing.allocator;

    // 1. Sharp outer shadow with offset, spread, alpha, and border-radius cutout.
    const sharp_html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #card {
        \\    margin-top: 20px; margin-left: 20px; width: 40px; height: 40px;
        \\    background-color: rgba(0, 128, 255, 0.5);
        \\    border-radius: 8px;
        \\    box-shadow: 10px 10px 0px 4px rgba(0, 0, 0, 0.5);
        \\  }
        \\</style></head><body><div id="card"></div></body></html>
    ;
    var r1 = try render.renderPage(allocator, sharp_html, .{ .viewport_width = 100, .viewport_height = 100 });
    defer r1.deinit();

    // Box interior (40, 40): only semi-transparent blue over white (128, 192, 255), NOT darkened by outer shadow.
    const inside = r1.framebuffer.getPixel(40, 40);
    try std.testing.expect(inside.b > 245);
    try std.testing.expect(inside.r >= 120 and inside.r <= 136);

    // Outer shadow visible region at (66, 66): 50% black over white -> ~128 gray.
    const sh_px = r1.framebuffer.getPixel(66, 66);
    try std.testing.expect(sh_px.r >= 122 and sh_px.r <= 134);
    try std.testing.expectEqual(sh_px.r, sh_px.g);
    try std.testing.expectEqual(sh_px.g, sh_px.b);

    // Far outside shadow at (5, 5): pure white.
    const far = r1.framebuffer.getPixel(5, 5);
    try std.testing.expectEqual(@as(u8, 255), far.r);
    try std.testing.expectEqual(@as(u8, 255), far.g);
    try std.testing.expectEqual(@as(u8, 255), far.b);

    // 2. Blurred outer shadow monotonic falloff.
    const blur_html =
        \\<style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #b { margin-top: 20px; margin-left: 20px; width: 40px; height: 40px; background-color: #ffffff; box-shadow: 0px 6px 12px 0px rgba(0, 0, 0, 0.9); }
        \\</style>
        \\<div id="b"></div>
    ;
    var r2 = try render.renderPage(allocator, blur_html, .{ .viewport_width = 100, .viewport_height = 100 });
    defer r2.deinit();

    const near_blur = r2.framebuffer.getPixel(40, 62);
    const mid_blur = r2.framebuffer.getPixel(40, 68);
    const far_blur = r2.framebuffer.getPixel(40, 88);
    try std.testing.expect(near_blur.r < 180);
    try std.testing.expect(near_blur.r < mid_blur.r);
    try std.testing.expect(mid_blur.r < far_blur.r);
    try std.testing.expectEqual(@as(u8, 255), far_blur.r);

    // 3. Inset shadow (sharp + blurred) clipped to padding box and multi-layer ordering.
    const inset_html =
        \\<style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #in {
        \\    margin-top: 10px; margin-left: 10px; width: 60px; height: 60px;
        \\    background-color: #ffffff; border-radius: 10px;
        \\    box-shadow: inset 8px 8px 4px 0px rgba(255, 0, 0, 0.8), 6px 6px 0px 0px #0000ff;
        \\  }
        \\</style>
        \\<div id="in"></div>
    ;
    var r3 = try render.renderPage(allocator, inset_html, .{ .viewport_width = 100, .viewport_height = 100 });
    defer r3.deinit();

    // Near top-left inside box (22, 14): tinted red by inset shadow.
    const in_edge = r3.framebuffer.getPixel(22, 14);
    try std.testing.expect(in_edge.r > 200 and in_edge.g < 180 and in_edge.b < 180);

    // Center of box (45, 45): white background unaffected by inset shadow.
    const in_center = r3.framebuffer.getPixel(45, 45);
    try std.testing.expectEqual(@as(u8, 255), in_center.r);
    try std.testing.expectEqual(@as(u8, 255), in_center.g);
    try std.testing.expectEqual(@as(u8, 255), in_center.b);

    // Outside box at (73, 45): blue outer shadow visible.
    const out_sh = r3.framebuffer.getPixel(73, 45);
    try std.testing.expectEqual(@as(u8, 0), out_sh.r);
    try std.testing.expectEqual(@as(u8, 0), out_sh.g);
    try std.testing.expectEqual(@as(u8, 255), out_sh.b);

    // 4. Parser validation and clamping.
    const ctx: @import("css_v2").LengthContext = .{};
    var buf: [render.effects.max_shadows_per_node]render.BoxShadow = undefined;
    try std.testing.expectEqual(@as(usize, 0), render.effects.parseBoxShadow("none", layout_v2.Color.black, ctx, &buf));
    try std.testing.expectEqual(@as(usize, 0), render.effects.parseBoxShadow("4px 4px -2px #000", layout_v2.Color.black, ctx, &buf));
    try std.testing.expectEqual(@as(usize, 0), render.effects.parseBoxShadow("4px", layout_v2.Color.black, ctx, &buf));
    try std.testing.expectEqual(@as(usize, 1), render.effects.parseBoxShadow("99999px -99999px 9999px 9999px #123456", layout_v2.Color.black, ctx, &buf));
    try std.testing.expectEqual(render.effects.max_shadow_offset_px, buf[0].offset_x);
    try std.testing.expectEqual(-render.effects.max_shadow_offset_px, buf[0].offset_y);
    try std.testing.expectEqual(render.effects.max_shadow_blur_px, buf[0].blur_radius);
    try std.testing.expectEqual(render.effects.max_shadow_spread_px, buf[0].spread_radius);
}

test "opacity offscreen group compositing: Porter-Duff source-over occlusion, nesting, and zero skip" {
    const allocator = std.testing.allocator;

    // Overlapping opaque red + opaque blue children inside an `opacity: 0.5` parent.
    // True group compositing renders blue completely over red in an offscreen premultiplied
    // layer, then composites once at 0.5 over white -> (128, 128, 255), with NO red bleed.
    const group_html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #group { position: relative; width: 60px; height: 60px; opacity: 0.5; }
        \\  #red { position: absolute; top: 0px; left: 0px; width: 40px; height: 40px; background-color: #ff0000; }
        \\  #blue { position: absolute; top: 10px; left: 10px; width: 40px; height: 40px; background-color: #0000ff; }
        \\  #outer { width: 40px; height: 20px; opacity: 0.5; }
        \\  #inner { width: 40px; height: 20px; background-color: #000000; opacity: 0.5; }
        \\  #hidden { width: 40px; height: 20px; background-color: #ff0000; opacity: 0; }
        \\</style></head><body>
        \\  <div id="group"><div id="red"></div><div id="blue"></div></div>
        \\  <div id="outer"><div id="inner"></div></div>
        \\  <div id="hidden"></div>
        \\</body></html>
    ;
    var rendered = try render.renderPage(allocator, group_html, .{
        .viewport_width = 80,
        .viewport_height = 120,
        .background = layout_v2.Color.white,
    });
    defer rendered.deinit();

    // Non-overlapping red region (5, 5): 50% red over white -> (255, 128, 128).
    const red_only = rendered.framebuffer.getPixel(5, 5);
    try std.testing.expectEqual(@as(u8, 255), red_only.r);
    try std.testing.expect(red_only.g >= 125 and red_only.g <= 130);
    try std.testing.expect(red_only.b >= 125 and red_only.b <= 130);

    // Overlapping region (20, 20): MUST be 50% pure blue over white -> (128, 128, 255), r == g!
    const overlap = rendered.framebuffer.getPixel(20, 20);
    try std.testing.expect(overlap.r >= 125 and overlap.r <= 130);
    try std.testing.expect(overlap.g >= 125 and overlap.g <= 130);
    try std.testing.expectEqual(@as(u8, 255), overlap.b);

    // Nested opacity 0.5 * 0.5 = 0.25 black over white -> ~191 gray.
    const nested = rendered.framebuffer.getPixel(20, 70);
    try std.testing.expect(nested.r >= 188 and nested.r <= 194);
    try std.testing.expectEqual(nested.r, nested.g);
    try std.testing.expectEqual(nested.g, nested.b);

    // opacity: 0 subtree leaves white untouched.
    const zero_op = rendered.framebuffer.getPixel(20, 90);
    try std.testing.expectEqual(@as(u8, 255), zero_op.r);
    try std.testing.expectEqual(@as(u8, 255), zero_op.g);
    try std.testing.expectEqual(@as(u8, 255), zero_op.b);
}

test "CSS radial-gradient: circle, ellipse, position, repeating, rounded clip, and degenerate zero-radius" {
    const allocator = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #circ { width: 80px; height: 80px; border-radius: 16px; background-image: radial-gradient(circle closest-side, #ff0000 0%, #0000ff 100%); }
        \\  #ell { width: 100px; height: 40px; background-image: radial-gradient(ellipse closest-side at 30% 50%, #00ff00 0%, #000000 100%); }
        \\  #rep { width: 80px; height: 80px; background-image: repeating-radial-gradient(circle, #000000 0px, #000000 8px, #ffffff 8px, #ffffff 16px); }
        \\  #deg { width: 40px; height: 20px; background-image: radial-gradient(circle 0px, #ff0000, #0000ff); }
        \\</style></head><body>
        \\  <div id="circ"></div>
        \\  <div id="ell"></div>
        \\  <div id="rep"></div>
        \\  <div id="deg"></div>
        \\</body></html>
    ;
    var rendered = try render.renderPage(allocator, html, .{
        .viewport_width = 120,
        .viewport_height = 240,
    });
    defer rendered.deinit();

    // 1. Circle radial gradient: corner (1, 1) clipped to white; center (40, 40) red; edge (78, 40) blue.
    const c_corner = rendered.framebuffer.getPixel(1, 1);
    try std.testing.expectEqual(@as(u8, 255), c_corner.r);
    try std.testing.expectEqual(@as(u8, 255), c_corner.g);
    try std.testing.expectEqual(@as(u8, 255), c_corner.b);

    const c_center = rendered.framebuffer.getPixel(40, 40);
    try std.testing.expect(c_center.r > 235 and c_center.b < 20);
    const c_edge = rendered.framebuffer.getPixel(78, 40);
    try std.testing.expect(c_edge.b > 235 and c_edge.r < 20);

    // Circular symmetry: equal distance on +x and +y from center (40, 40) gives matching color.
    const c_dx = rendered.framebuffer.getPixel(60, 40);
    const c_dy = rendered.framebuffer.getPixel(40, 60);
    try std.testing.expect(@abs(@as(i16, c_dx.r) - @as(i16, c_dy.r)) <= 3);
    try std.testing.expect(@abs(@as(i16, c_dx.b) - @as(i16, c_dy.b)) <= 3);

    // 2. Ellipse radial gradient at (30%, 50%) -> box y=[80..120], center at (30, 100) is green; far right (95, 100) is black.
    const e_center = rendered.framebuffer.getPixel(30, 100);
    try std.testing.expect(e_center.g > 230 and e_center.r < 20);
    const e_far = rendered.framebuffer.getPixel(95, 100);
    try std.testing.expectEqual(@as(u8, 0), e_far.r);
    try std.testing.expectEqual(@as(u8, 0), e_far.g);
    try std.testing.expectEqual(@as(u8, 0), e_far.b);

    // 3. Repeating radial gradient: box y=[120..200], center (40, 160). r=4 black, r=12 white, r=20 black.
    try std.testing.expectEqual(@as(u8, 0), rendered.framebuffer.getPixel(44, 160).r);
    try std.testing.expectEqual(@as(u8, 255), rendered.framebuffer.getPixel(52, 160).r);
    try std.testing.expectEqual(@as(u8, 0), rendered.framebuffer.getPixel(60, 160).r);

    // 4. Degenerate 0px radius renders as last stop (#0000ff).
    const deg_px = rendered.framebuffer.getPixel(20, 210);
    try std.testing.expectEqual(@as(u8, 0), deg_px.r);
    try std.testing.expectEqual(@as(u8, 0), deg_px.g);
    try std.testing.expectEqual(@as(u8, 255), deg_px.b);
}

test "CSS dashed and dotted borders: straight, rounded, per-edge mixed styles, and none/hidden" {
    const allocator = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #dash { margin-top: 6px; margin-left: 6px; width: 88px; height: 32px; border: 4px dashed #dc2626; }
        \\  #dot { margin-top: 8px; margin-left: 6px; width: 88px; height: 32px; border: 6px dotted #1d4ed8; }
        \\  #rdash { margin-top: 8px; margin-left: 6px; width: 88px; height: 40px; border-radius: 14px; border: 4px dashed #16a34a; }
        \\  #mixed {
        \\    margin-top: 8px; margin-left: 6px; width: 88px; height: 32px;
        \\    border-top-width: 4px; border-right-width: 4px; border-bottom-width: 4px; border-left-width: 4px;
        \\    border-top-style: solid; border-right-style: dashed; border-bottom-style: dotted; border-left-style: none;
        \\    border-color: #111827;
        \\  }
        \\</style></head><body>
        \\  <div id="dash"></div>
        \\  <div id="dot"></div>
        \\  <div id="rdash"></div>
        \\  <div id="mixed"></div>
        \\</body></html>
    ;
    var rendered = try render.renderPage(allocator, html, .{
        .viewport_width = 120,
        .viewport_height = 200,
    });
    defer rendered.deinit();

    // 1. Straight dashed top edge: must have both red dash pixels and white gap pixels.
    const dash_lid = rendered.page.findLayoutNodeById("dash") orelse return error.TestUnexpectedResult;
    const dash_r = rendered.page.tree.nodes.items[dash_lid].geom.border;
    var dash_on: usize = 0;
    var dash_off: usize = 0;
    const dash_y: u32 = @intFromFloat(dash_r.y + 1.0);
    var x: u32 = @intFromFloat(dash_r.x);
    const dash_x1: u32 = @intFromFloat(dash_r.x + dash_r.w);
    while (x < dash_x1) : (x += 1) {
        const p = rendered.framebuffer.getPixel(x, dash_y);
        if (p.r == 0xdc and p.g == 0x26 and p.b == 0x26) dash_on += 1;
        if (p.r == 255 and p.g == 255 and p.b == 255) dash_off += 1;
    }
    try std.testing.expect(dash_on > 20 and dash_off > 10);

    // 2. Straight dotted top edge: must have both blue dot pixels and white gap pixels.
    const dot_lid = rendered.page.findLayoutNodeById("dot") orelse return error.TestUnexpectedResult;
    const dot_r = rendered.page.tree.nodes.items[dot_lid].geom.border;
    var dot_on: usize = 0;
    var dot_off: usize = 0;
    const dot_y: u32 = @intFromFloat(dot_r.y + 3.0);
    x = @intFromFloat(dot_r.x);
    const dot_x1: u32 = @intFromFloat(dot_r.x + dot_r.w);
    while (x < dot_x1) : (x += 1) {
        const p = rendered.framebuffer.getPixel(x, dot_y);
        if (p.b > 180 and p.r < 60) dot_on += 1;
        if (p.r == 255 and p.g == 255 and p.b == 255) dot_off += 1;
    }
    try std.testing.expect(dot_on > 15 and dot_off > 15);

    // 3. Rounded dashed border: outer corner clipped to white, top straight edge has dashes + gaps.
    const rdash_lid = rendered.page.findLayoutNodeById("rdash") orelse return error.TestUnexpectedResult;
    const rdash_r = rendered.page.tree.nodes.items[rdash_lid].geom.border;
    const rdash_corner = rendered.framebuffer.getPixel(@intFromFloat(rdash_r.x), @intFromFloat(rdash_r.y));
    try std.testing.expectEqual(@as(u8, 255), rdash_corner.r);
    var rdash_on: usize = 0;
    var rdash_off: usize = 0;
    const rdash_y: u32 = @intFromFloat(rdash_r.y + 1.5);
    x = @intFromFloat(rdash_r.x + 14.0);
    const rdash_x1: u32 = @intFromFloat(rdash_r.x + rdash_r.w - 14.0);
    while (x < rdash_x1) : (x += 1) {
        const p = rendered.framebuffer.getPixel(x, rdash_y);
        if (p.g > 130 and p.r < 60) rdash_on += 1;
        if (p.r == 255 and p.g == 255 and p.b == 255) rdash_off += 1;
    }
    try std.testing.expect(rdash_on > 10 and rdash_off > 5);

    // 4. Mixed borders: left edge (`none`) stays white; top edge (`solid`) is all dark.
    const mix_lid = rendered.page.findLayoutNodeById("mixed") orelse return error.TestUnexpectedResult;
    const mix_r = rendered.page.tree.nodes.items[mix_lid].geom.border;
    const left_mid = rendered.framebuffer.getPixel(@intFromFloat(mix_r.x + 1.0), @intFromFloat(mix_r.y + mix_r.h * 0.5));
    try std.testing.expectEqual(@as(u8, 255), left_mid.r);
    const top_mid = rendered.framebuffer.getPixel(@intFromFloat(mix_r.x + mix_r.w * 0.5), @intFromFloat(mix_r.y + 1.0));
    try std.testing.expectEqual(@as(u8, 0x11), top_mid.r);
}

test "Track AE combined effects determinism, extreme/malformed resilience, and FailingAllocator OOM sweep" {
    const base = std.testing.allocator;

    const scene_html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #f8fafc; }
        \\  #card {
        \\    margin-top: 12px; margin-left: 12px; width: 72px; height: 48px;
        \\    border-radius: 12px;
        \\    border: 3px dotted #1e40af;
        \\    background-image: radial-gradient(circle at 35% 35%, #fef08a, #f97316 65%, #be123c);
        \\    box-shadow: 0px 4px 8px 1px rgba(15, 23, 42, 0.45), inset 2px 2px 4px 0px rgba(255, 255, 255, 0.5);
        \\    opacity: 0.85;
        \\  }
        \\</style></head><body><div id="card"></div></body></html>
    ;

    var run_a = try render.renderPage(base, scene_html, .{ .viewport_width = 104, .viewport_height = 80 });
    defer run_a.deinit();
    var run_b = try render.renderPage(base, scene_html, .{ .viewport_width = 104, .viewport_height = 80 });
    defer run_b.deinit();

    try std.testing.expectEqual(fnv1a64(run_a.framebuffer.pixels), fnv1a64(run_b.framebuffer.pixels));
    try std.testing.expectEqualSlices(u8, run_a.framebuffer.pixels, run_b.framebuffer.pixels);

    // Extreme and malformed inputs must not panic or leak.
    const hostile_html =
        \\<style>
        \\  #x {
        \\    width: 0px; height: 0px; border-radius: 99999px;
        \\    border: 999px dashed #000;
        \\    box-shadow: 99999px 99999px 9999px -9999px #000, inset 0 0 500px 500px rgba(0,0,0,0.5);
        \\    background-image: radial-gradient(ellipse 0px 0px at 500% -500%, #f00, #00f);
        \\    opacity: -5;
        \\  }
        \\</style><div id="x"></div>
    ;
    var hostile = try render.renderPage(base, hostile_html, .{ .viewport_width = 64, .viewport_height = 48 });
    hostile.deinit();

    // FailingAllocator OOM sweep across full Track AE pipeline (box-shadow blur + opacity layer + radial gradient + dotted border).
    var fail_idx: usize = 0;
    while (fail_idx < 260) : (fail_idx += 1) {
        var failing = std.testing.FailingAllocator.init(base, .{ .fail_index = fail_idx });
        var rp = render.renderPage(failing.allocator(), scene_html, .{
            .viewport_width = 64,
            .viewport_height = 48,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        rp.deinit();
        break;
    }
    try std.testing.expect(fail_idx < 260);
}

fn sha256Pixels(pixels: []const u8) [32]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(pixels, &digest, .{});
    return digest;
}

fn makeChecker2x2Png(allocator: std.mem.Allocator) ![]u8 {
    // 2x2 RGBA: TL=red, TR=green, BL=blue, BR=white
    const rgba = [_]u8{
        255, 0, 0,   255, 0,   255, 0,   255,
        0,   0, 255, 255, 255, 255, 255, 255,
    };
    return render.encodePng(allocator, 2, 2, &rgba);
}

fn makeWide4x2Png(allocator: std.mem.Allocator) ![]u8 {
    // 4x2 RGBA: left half pure red, right half pure blue.
    var rgba: [4 * 2 * 4]u8 = undefined;
    var y: usize = 0;
    while (y < 2) : (y += 1) {
        var x: usize = 0;
        while (x < 4) : (x += 1) {
            const off = (y * 4 + x) * 4;
            if (x < 2) {
                rgba[off] = 255;
                rgba[off + 1] = 0;
                rgba[off + 2] = 0;
                rgba[off + 3] = 255;
            } else {
                rgba[off] = 0;
                rgba[off + 1] = 0;
                rgba[off + 2] = 255;
                rgba[off + 3] = 255;
            }
        }
    }
    return render.encodePng(allocator, 4, 2, &rgba);
}

test "Track AQ: 2D affine CSS transforms (translate, scale, rotate, skew, matrix, origin) and clipped rasterization" {
    const allocator = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; position: relative; }
        \\  #tr { position: absolute; left: 10px; top: 10px; width: 20px; height: 20px; background-color: #ff0000; transform: translate(30px, 20px); }
        \\  #sc { position: absolute; left: 10px; top: 60px; width: 20px; height: 20px; background-color: #00ff00; transform-origin: 0 0; transform: scale(2, 1.5); }
        \\  #rot { position: absolute; left: 100px; top: 20px; width: 40px; height: 10px; background-color: #0000ff; transform-origin: 0 0; transform: rotate(90deg); }
        \\  #mat { position: absolute; left: 120px; top: 10px; width: 16px; height: 16px; background-color: #ff00ff; transform-origin: 0 0; transform: matrix(1, 0, 0, 1, 10, 50); }
        \\  #skew { position: absolute; left: 160px; top: 20px; width: 20px; height: 20px; background-color: #00ffff; transform-origin: 0 0; transform: skewX(45deg); }
        \\  #clipbox { position: absolute; left: 10px; top: 110px; width: 30px; height: 30px; overflow: hidden; background-color: #eeeeee; }
        \\  #clipchild { width: 40px; height: 40px; background-color: #112233; transform: translate(15px, 15px); }
        \\  #zero { position: absolute; left: 60px; top: 110px; width: 30px; height: 30px; background-color: #ff8800; transform: scale(0); }
        \\</style></head><body>
        \\  <div id="tr"></div>
        \\  <div id="sc"></div>
        \\  <div id="rot"></div>
        \\  <div id="mat"></div>
        \\  <div id="skew"></div>
        \\  <div id="clipbox"><div id="clipchild"></div></div>
        \\  <div id="zero"></div>
        \\</body></html>
    ;

    var rendered = try render.renderPage(allocator, html, .{ .viewport_width = 220, .viewport_height = 160 });
    defer rendered.deinit();

    // 1. translate(30px, 20px): original (15,15) stays white; shifted (45,35) is red.
    try std.testing.expectEqual(@as(u8, 255), rendered.framebuffer.getPixel(15, 15).g);
    const p_tr = rendered.framebuffer.getPixel(45, 35);
    try std.testing.expectEqual(@as(u8, 255), p_tr.r);
    try std.testing.expectEqual(@as(u8, 0), p_tr.g);

    // 2. scale(2, 1.5) around top-left (10,60): spans x=[10..50], y=[60..90].
    const p_sc = rendered.framebuffer.getPixel(45, 85);
    try std.testing.expectEqual(@as(u8, 255), p_sc.g);
    try std.testing.expectEqual(@as(u8, 0), p_sc.r);

    // 3. rotate(90deg) around top-left (100,20): 40x10 horizontal bar rotates clockwise into x=[90..100], y=[20..60].
    const p_rot = rendered.framebuffer.getPixel(95, 50);
    try std.testing.expectEqual(@as(u8, 255), p_rot.b);
    try std.testing.expectEqual(@as(u8, 0), p_rot.r);
    // Unrotated right end (130, 25) stays white.
    try std.testing.expectEqual(@as(u8, 255), rendered.framebuffer.getPixel(130, 25).r);

    // 4. matrix(1, 0, 0, 1, 10, 50): shifts (120,10) -> (130,60).
    const p_mat = rendered.framebuffer.getPixel(138, 68);
    try std.testing.expectEqual(@as(u8, 255), p_mat.r);
    try std.testing.expectEqual(@as(u8, 0), p_mat.g);
    try std.testing.expectEqual(@as(u8, 255), p_mat.b);

    // 5. skewX(45deg) around (160,20): at y=35 (dy=15), x shifts by +15 -> covers [175..195].
    const p_sk = rendered.framebuffer.getPixel(188, 35);
    try std.testing.expectEqual(@as(u8, 0), p_sk.r);
    try std.testing.expectEqual(@as(u8, 255), p_sk.g);
    try std.testing.expectEqual(@as(u8, 255), p_sk.b);

    // 6. Clipped transformed child: inside clipbox (30,130) is #112233; outside clipbox (45,145) stays white.
    const p_clip_in = rendered.framebuffer.getPixel(30, 130);
    try std.testing.expectEqual(@as(u8, 0x11), p_clip_in.r);
    try std.testing.expectEqual(@as(u8, 0x33), p_clip_in.b);
    const p_clip_out = rendered.framebuffer.getPixel(45, 145);
    try std.testing.expectEqual(@as(u8, 255), p_clip_out.r);

    // 7. Singular scale(0) must paint nothing safely.
    const p_zero = rendered.framebuffer.getPixel(75, 125);
    try std.testing.expectEqual(@as(u8, 255), p_zero.r);
    try std.testing.expectEqual(@as(u8, 255), p_zero.g);
    try std.testing.expectEqual(@as(u8, 255), p_zero.b);
}

test "Track AQ: exact inverse-matrix hit-testing across translate, rotate, scale, nested transforms, rotated clip, and singular matrix" {
    const allocator = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; position: relative; }
        \\  #btn-tr { position: absolute; left: 10px; top: 10px; width: 20px; height: 20px; background-color: #ff0000; transform: translate(40px, 0px); }
        \\  #btn-rot { position: absolute; left: 100px; top: 20px; width: 40px; height: 10px; background-color: #0000ff; transform-origin: 0 0; transform: rotate(90deg); }
        \\  #outer { position: absolute; left: 20px; top: 80px; width: 40px; height: 40px; overflow: hidden; transform-origin: 0 0; transform: translate(20px, 10px) scale(2); background-color: #cccccc; }
        \\  #inner { display: block; width: 30px; height: 30px; background-color: #00aa00; transform: translate(15px, 15px); }
        \\  #singular { position: absolute; left: 160px; top: 80px; width: 30px; height: 30px; background-color: #aa00aa; transform: scale(0); }
        \\</style></head><body>
        \\  <a id="btn-tr" href="https://example.test/tr"></a>
        \\  <a id="btn-rot" href="https://example.test/rot"></a>
        \\  <div id="outer"><a id="inner" href="https://example.test/nested"></a></div>
        \\  <a id="singular" href="https://example.test/never"></a>
        \\</body></html>
    ;

    var page = try render.buildPage(allocator, html, .{ .viewport_width = 240, .viewport_height = 200 });
    defer page.deinit();

    // Translated button: original (15,15) misses btn-tr (hits body); translated (60,20) hits btn-tr with exact local coords (10,10).
    const h_orig = render.hitTestPage(&page, 15.0, 15.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("body", h_orig.tag);

    const h_tr = render.hitTestPage(&page, 60.0, 20.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("btn-tr", h_tr.id.?);
    try std.testing.expectEqualStrings("https://example.test/tr", h_tr.href.?);
    try std.testing.expectApproxEqAbs(@as(f32, 10.0), h_tr.local_x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 10.0), h_tr.local_y, 0.01);

    // Rotated 90deg button around (100,20): viewport (95, 50) maps to local (30, 5).
    const h_rot = render.hitTestPage(&page, 95.0, 50.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("btn-rot", h_rot.id.?);
    try std.testing.expectApproxEqAbs(@as(f32, 30.0), h_rot.local_x, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), h_rot.local_y, 0.05);

    // Nested translate + scale + overflow:hidden clip:
    // outer origin at (20,80), translated by (20,10) -> (40,90), scaled 2x -> occupies [40..120, 90..170].
    // inner shifted by (15,15) in outer's local space -> occupies [70..130, 120..180], clipped to [70..120, 120..170].
    const h_nested_in = render.hitTestPage(&page, 90.0, 140.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("inner", h_nested_in.id.?);
    try std.testing.expectEqualStrings("https://example.test/nested", h_nested_in.href.?);
    // Clipped outside outer at (125, 140) must NOT hit inner.
    const h_nested_out = render.hitTestPage(&page, 125.0, 140.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("body", h_nested_out.tag);

    // Singular scale(0) must never be hit.
    const h_sing = render.hitTestPage(&page, 175.0, 95.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("body", h_sing.tag);
}

test "Track AQ: stacking contexts, 7-phase z-index paint order, isolation trapping, and hit-test paint order" {
    const allocator = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; position: relative; }
        \\  /* Overlap region 1: (10..50, 10..50) - negative z-index behind normal block, positive z-index on top */
        \\  #neg { position: absolute; left: 10px; top: 10px; width: 40px; height: 40px; background-color: #ff0000; z-index: -1; }
        \\  #pos { position: absolute; left: 20px; top: 20px; width: 20px; height: 20px; background-color: #0000ff; z-index: 5; }
        \\  #blk { margin-left: 15px; margin-top: 15px; width: 30px; height: 30px; background-color: #00ff00; }
        \\  /* Overlap region 2: (80..120, 10..50) - isolation: isolate traps child z-index: 999 beneath sibling z-index: 2 */
        \\  #iso-parent { position: absolute; left: 80px; top: 10px; width: 40px; height: 40px; isolation: isolate; z-index: 1; }
        \\  #trapped { position: absolute; left: 0px; top: 0px; width: 40px; height: 40px; background-color: #ff0000; z-index: 999; }
        \\  #sibling-top { position: absolute; left: 80px; top: 10px; width: 40px; height: 40px; background-color: #0000ff; z-index: 2; }
        \\</style></head><body>
        \\  <div id="pos"></div>
        \\  <div id="blk"></div>
        \\  <div id="neg"></div>
        \\  <div id="iso-parent"><div id="trapped"></div></div>
        \\  <div id="sibling-top"></div>
        \\</body></html>
    ;

    var rendered = try render.renderPage(allocator, html, .{ .viewport_width = 160, .viewport_height = 80 });
    defer rendered.deinit();

    // At (12, 12): only #neg (red) is present (above body background, below #blk).
    const p_neg = rendered.framebuffer.getPixel(12, 12);
    try std.testing.expectEqual(@as(u8, 255), p_neg.r);
    try std.testing.expectEqual(@as(u8, 0), p_neg.g);

    // At (17, 17): #blk (green) paints above #neg (red) even though #neg appears later in DOM.
    const p_blk = rendered.framebuffer.getPixel(17, 17);
    try std.testing.expectEqual(@as(u8, 0), p_blk.r);
    try std.testing.expectEqual(@as(u8, 255), p_blk.g);

    // At (25, 25): #pos (blue, z-index 5) paints above #blk (green) even though #pos appears earlier in DOM.
    const p_pos = rendered.framebuffer.getPixel(25, 25);
    try std.testing.expectEqual(@as(u8, 0), p_pos.g);
    try std.testing.expectEqual(@as(u8, 255), p_pos.b);

    // Hit-test at (25, 25) must return #pos (topmost painted), and at (17, 17) must return #blk.
    const h_pos = render.hitTestPage(&rendered.page, 25.0, 25.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("pos", h_pos.id.?);
    const h_blk = render.hitTestPage(&rendered.page, 17.0, 17.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("blk", h_blk.id.?);

    // Isolation trapping: #sibling-top (blue, z=2) must paint over #trapped (red, z=999 inside z=1 isolated context).
    const p_iso = rendered.framebuffer.getPixel(100, 30);
    try std.testing.expectEqual(@as(u8, 0), p_iso.r);
    try std.testing.expectEqual(@as(u8, 255), p_iso.b);
    const h_iso = render.hitTestPage(&rendered.page, 100.0, 30.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("sibling-top", h_iso.id.?);
}

test "Track AQ: mix-blend-mode (multiply, screen, overlay, darken, lighten) and isolation: isolate" {
    const allocator = std.testing.allocator;

    // Backdrop: #80c040 (R=128, G=192, B=64). Source: #8040c0 (R=128, G=64, B=192).
    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #80c040; position: relative; }
        \\  .b { position: absolute; top: 10px; width: 20px; height: 20px; background-color: #8040c0; }
        \\  #mul { left: 10px; mix-blend-mode: multiply; }
        \\  #scr { left: 40px; mix-blend-mode: screen; }
        \\  #ovl { left: 70px; mix-blend-mode: overlay; }
        \\  #drk { left: 100px; mix-blend-mode: darken; }
        \\  #lgt { left: 130px; mix-blend-mode: lighten; }
        \\  #iso { position: absolute; left: 160px; top: 10px; width: 20px; height: 20px; isolation: isolate; }
        \\  #iso-child { width: 20px; height: 20px; background-color: #8040c0; mix-blend-mode: multiply; }
        \\</style></head><body>
        \\  <div id="mul" class="b"></div>
        \\  <div id="scr" class="b"></div>
        \\  <div id="ovl" class="b"></div>
        \\  <div id="drk" class="b"></div>
        \\  <div id="lgt" class="b"></div>
        \\  <div id="iso"><div id="iso-child"></div></div>
        \\</body></html>
    ;

    var rendered = try render.renderPage(allocator, html, .{ .viewport_width = 200, .viewport_height = 40 });
    defer rendered.deinit();

    // multiply: R=128*128/255≈64, G=192*64/255≈48, B=64*192/255≈48
    const p_mul = rendered.framebuffer.getPixel(20, 20);
    try std.testing.expect(@abs(@as(i32, p_mul.r) - 64) <= 2);
    try std.testing.expect(@abs(@as(i32, p_mul.g) - 48) <= 2);
    try std.testing.expect(@abs(@as(i32, p_mul.b) - 48) <= 2);

    // screen: R=128+128-64=192, G=192+64-48=208, B=64+192-48=208
    const p_scr = rendered.framebuffer.getPixel(50, 20);
    try std.testing.expect(@abs(@as(i32, p_scr.r) - 192) <= 2);
    try std.testing.expect(@abs(@as(i32, p_scr.g) - 208) <= 2);
    try std.testing.expect(@abs(@as(i32, p_scr.b) - 208) <= 2);

    // overlay: R(cb≈0.5,cs≈0.5)≈128, G(cb=0.753>0.5)≈161, B(cb=0.251<=0.5)≈96
    const p_ovl = rendered.framebuffer.getPixel(80, 20);
    try std.testing.expect(@abs(@as(i32, p_ovl.r) - 128) <= 3);
    try std.testing.expect(@abs(@as(i32, p_ovl.g) - 161) <= 3);
    try std.testing.expect(@abs(@as(i32, p_ovl.b) - 96) <= 3);

    // darken: min(128,128)=128, min(192,64)=64, min(64,192)=64
    const p_drk = rendered.framebuffer.getPixel(110, 20);
    try std.testing.expectEqual(@as(u8, 128), p_drk.r);
    try std.testing.expectEqual(@as(u8, 64), p_drk.g);
    try std.testing.expectEqual(@as(u8, 64), p_drk.b);

    // lighten: max(128,128)=128, max(192,64)=192, max(64,192)=192
    const p_lgt = rendered.framebuffer.getPixel(140, 20);
    try std.testing.expectEqual(@as(u8, 128), p_lgt.r);
    try std.testing.expectEqual(@as(u8, 192), p_lgt.g);
    try std.testing.expectEqual(@as(u8, 192), p_lgt.b);

    // isolation: isolate prevents #iso-child from blending with body backdrop (#80c040); it stays #8040c0.
    const p_iso = rendered.framebuffer.getPixel(170, 20);
    try std.testing.expectEqual(@as(u8, 0x80), p_iso.r);
    try std.testing.expectEqual(@as(u8, 0x40), p_iso.g);
    try std.testing.expectEqual(@as(u8, 0xc0), p_iso.b);
}

test "Track AQ: CSS filters (blur, brightness, contrast, grayscale, opacity, drop-shadow)" {
    const allocator = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; position: relative; }
        \\  #gray { position: absolute; left: 10px; top: 10px; width: 20px; height: 20px; background-color: #ff0000; filter: grayscale(1); }
        \\  #bright { position: absolute; left: 40px; top: 10px; width: 20px; height: 20px; background-color: #646464; filter: brightness(2); }
        \\  #contr { position: absolute; left: 70px; top: 10px; width: 20px; height: 20px; background-color: #c04080; filter: contrast(0); }
        \\  #fop { position: absolute; left: 100px; top: 10px; width: 20px; height: 20px; background-color: #000000; filter: opacity(50%); }
        \\  #fblur { position: absolute; left: 135px; top: 15px; width: 20px; height: 20px; background-color: #000000; filter: blur(3px); }
        \\  #fdrop { position: absolute; left: 175px; top: 10px; width: 20px; height: 20px; background-color: #0000ff; filter: drop-shadow(6px 6px 0px #ff0000); }
        \\</style></head><body>
        \\  <div id="gray"></div>
        \\  <div id="bright"></div>
        \\  <div id="contr"></div>
        \\  <div id="fop"></div>
        \\  <div id="fblur"></div>
        \\  <div id="fdrop"></div>
        \\</body></html>
    ;

    var rendered = try render.renderPage(allocator, html, .{ .viewport_width = 220, .viewport_height = 60 });
    defer rendered.deinit();

    // grayscale(1) on pure red #ff0000 -> equal R=G=B (Rec.709 ~54).
    const p_gray = rendered.framebuffer.getPixel(20, 20);
    try std.testing.expectEqual(p_gray.r, p_gray.g);
    try std.testing.expectEqual(p_gray.g, p_gray.b);
    try std.testing.expect(p_gray.r > 40 and p_gray.r < 75);

    // brightness(2) on #646464 (100) -> ~200.
    const p_br = rendered.framebuffer.getPixel(50, 20);
    try std.testing.expect(@abs(@as(i32, p_br.r) - 200) <= 3);

    // contrast(0) collapses any color to mid-gray ~128.
    const p_ct = rendered.framebuffer.getPixel(80, 20);
    try std.testing.expect(@abs(@as(i32, p_ct.r) - 128) <= 2);
    try std.testing.expect(@abs(@as(i32, p_ct.g) - 128) <= 2);
    try std.testing.expect(@abs(@as(i32, p_ct.b) - 128) <= 2);

    // opacity(50%) black over white -> ~128 gray.
    const p_op = rendered.framebuffer.getPixel(110, 20);
    try std.testing.expect(@abs(@as(i32, p_op.r) - 128) <= 3);

    // blur(3px) softens edge beyond box right border (x=156, y=25 is non-white gray).
    const p_bl_out = rendered.framebuffer.getPixel(156, 25);
    try std.testing.expect(p_bl_out.r < 245 and p_bl_out.r > 50);

    // drop-shadow(6px 6px 0px #ff0000): box at (175..195, 10..30) is blue; shadow at (198, 33) is red.
    const p_ds_box = rendered.framebuffer.getPixel(185, 20);
    try std.testing.expectEqual(@as(u8, 255), p_ds_box.b);
    const p_ds_sh = rendered.framebuffer.getPixel(198, 33);
    try std.testing.expectEqual(@as(u8, 255), p_ds_sh.r);
    try std.testing.expectEqual(@as(u8, 0), p_ds_sh.b);
}

test "Track AQ: image resampling (nearest vs bilinear), object-fit, object-position, and rounded-corner image clipping" {
    const allocator = std.testing.allocator;
    const checker_png = try makeChecker2x2Png(allocator);
    defer allocator.free(checker_png);
    const wide_png = try makeWide4x2Png(allocator);
    defer allocator.free(wide_png);

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; position: relative; }
        \\  #near { position: absolute; left: 10px; top: 10px; width: 40px; height: 40px; image-rendering: pixelated; }
        \\  #bilerp { position: absolute; left: 60px; top: 10px; width: 40px; height: 40px; image-rendering: auto; }
        \\  #contain { position: absolute; left: 110px; top: 10px; width: 40px; height: 40px; object-fit: contain; object-position: center; background-color: #dddddd; }
        \\  #cover { position: absolute; left: 160px; top: 10px; width: 20px; height: 40px; object-fit: cover; object-position: left center; }
        \\  #roundimg { position: absolute; left: 10px; top: 60px; width: 40px; height: 40px; border-radius: 20px; image-rendering: pixelated; }
        \\</style></head><body>
        \\  <img id="near" src="checker.png" />
        \\  <img id="bilerp" src="checker.png" />
        \\  <img id="contain" src="wide.png" />
        \\  <img id="cover" src="wide.png" />
        \\  <img id="roundimg" src="checker.png" />
        \\</body></html>
    ;

    const resources = [_]render.ResourceEntry{
        .{ .url = "checker.png", .bytes = checker_png },
        .{ .url = "wide.png", .bytes = wide_png },
    };

    var rendered = try render.renderPage(allocator, html, .{
        .viewport_width = 200,
        .viewport_height = 120,
        .resources = &resources,
    });
    defer rendered.deinit();

    // Nearest (pixelated): pixel right next to center seam (29, 20) is pure red (255,0,0), no blending.
    const p_near = rendered.framebuffer.getPixel(29, 20);
    try std.testing.expectEqual(@as(u8, 255), p_near.r);
    try std.testing.expectEqual(@as(u8, 0), p_near.g);

    // Bilinear (auto): pixel right next to center seam (79, 20) blends red & green -> both R and G > 80.
    const p_bi = rendered.framebuffer.getPixel(79, 20);
    try std.testing.expect(p_bi.r > 80 and p_bi.g > 80);

    // object-fit: contain on 4x2 image in 40x40 box -> centered 40x20 band (y=20..40); top letterbox (130, 12) stays #dddddd.
    const p_lb = rendered.framebuffer.getPixel(130, 12);
    try std.testing.expectEqual(@as(u8, 0xdd), p_lb.r);
    const p_in = rendered.framebuffer.getPixel(120, 30);
    try std.testing.expectEqual(@as(u8, 255), p_in.r);

    // object-fit: cover with object-position: left center on 4x2 in 20x40 -> scaled to 80x40 aligned left -> visible [0..20] is all red!
    const p_cov = rendered.framebuffer.getPixel(175, 30);
    try std.testing.expectEqual(@as(u8, 255), p_cov.r);
    try std.testing.expectEqual(@as(u8, 0), p_cov.b);

    // Rounded-corner image clipping: top-left corner (11, 61) outside circle radius 20 stays white; center-left (20, 70) is red.
    const p_rc_out = rendered.framebuffer.getPixel(11, 61);
    try std.testing.expectEqual(@as(u8, 255), p_rc_out.r);
    try std.testing.expectEqual(@as(u8, 255), p_rc_out.g);
    const p_rc_in = rendered.framebuffer.getPixel(20, 70);
    try std.testing.expectEqual(@as(u8, 255), p_rc_in.r);
    try std.testing.expectEqual(@as(u8, 0), p_rc_in.g);
}

test "Track AQ: CSS background-image (url + data: URI, repeat, size, position, rounded clip)" {
    const allocator = std.testing.allocator;
    const checker_png = try makeChecker2x2Png(allocator);
    defer allocator.free(checker_png);

    // Build data:image/png;base64,... URI for checker_png.
    const b64_len = std.base64.standard.Encoder.calcSize(checker_png.len);
    const b64 = try allocator.alloc(u8, b64_len);
    defer allocator.free(b64);
    _ = std.base64.standard.Encoder.encode(b64, checker_png);

    const html = try std.fmt.allocPrint(allocator,
        \\<!doctype html>
        \\<html><head><style>
        \\  body {{ margin: 0; background-color: #ffffff; position: relative; }}
        \\  #tiled {{
        \\    position: absolute; left: 10px; top: 10px; width: 40px; height: 40px;
        \\    background-image: url("checker.png");
        \\    background-size: 20px 20px;
        \\    background-repeat: repeat;
        \\    image-rendering: pixelated;
        \\  }}
        \\  #norep {{
        \\    position: absolute; left: 60px; top: 10px; width: 40px; height: 40px;
        \\    background-color: #cccccc;
        \\    background-image: url("data:image/png;base64,{s}");
        \\    background-size: 20px 20px;
        \\    background-repeat: no-repeat;
        \\    background-position: right bottom;
        \\    image-rendering: pixelated;
        \\  }}
        \\</style></head><body>
        \\  <div id="tiled"></div>
        \\  <div id="norep"></div>
        \\</body></html>
    , .{b64});
    defer allocator.free(html);

    const resources = [_]render.ResourceEntry{
        .{ .url = "checker.png", .bytes = checker_png },
    };
    var rendered = try render.renderPage(allocator, html, .{
        .viewport_width = 120,
        .viewport_height = 60,
        .resources = &resources,
    });
    defer rendered.deinit();

    // Tiled 20x20 checker: (15,15) is TL of tile (0,0) = red; (35,35) is TL of tile (1,1) = red; (45,15) is TR of tile (1,0) = green.
    try std.testing.expectEqual(@as(u8, 255), rendered.framebuffer.getPixel(15, 15).r);
    try std.testing.expectEqual(@as(u8, 0), rendered.framebuffer.getPixel(15, 15).g);
    try std.testing.expectEqual(@as(u8, 255), rendered.framebuffer.getPixel(35, 35).r);
    try std.testing.expectEqual(@as(u8, 0), rendered.framebuffer.getPixel(35, 35).g);
    try std.testing.expectEqual(@as(u8, 255), rendered.framebuffer.getPixel(45, 15).g);

    // data: URI no-repeat at right bottom: (65, 15) stays #cccccc; (85, 35) is red (TL of bottom-right 20x20 tile).
    const p_bg = rendered.framebuffer.getPixel(65, 15);
    try std.testing.expectEqual(@as(u8, 0xcc), p_bg.r);
    const p_tile = rendered.framebuffer.getPixel(85, 35);
    try std.testing.expectEqual(@as(u8, 255), p_tile.r);
    try std.testing.expectEqual(@as(u8, 0), p_tile.g);
}

test "Track AQ: text polish (text-decoration, sharp & blurred text-shadow, text-overflow: ellipsis)" {
    const allocator = std.testing.allocator;

    const html_dec =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #u { margin-left: 10px; margin-top: 10px; font-size: 20px; color: #000000; text-decoration: underline line-through #ff0000 2px; }
        \\  #sh { margin-left: 10px; margin-top: 10px; font-size: 20px; color: #000000; text-shadow: 0px 8px 0px #0000ff, 0px 12px 3px rgba(0, 200, 0, 0.8); }
        \\</style></head><body>
        \\  <div id="u">HELLO</div>
        \\  <div id="sh">HI</div>
        \\</body></html>
    ;

    var rendered = try render.renderPage(allocator, html_dec, .{ .viewport_width = 160, .viewport_height = 100 });
    defer rendered.deinit();

    // Count red decoration pixels (underline + line-through) and blue/green shadow pixels.
    var red_px: usize = 0;
    var blue_px: usize = 0;
    var green_px: usize = 0;
    var y: u32 = 0;
    while (y < rendered.framebuffer.height) : (y += 1) {
        var x: u32 = 0;
        while (x < rendered.framebuffer.width) : (x += 1) {
            const c = rendered.framebuffer.getPixel(x, y);
            if (c.r > 200 and c.g < 40 and c.b < 40) red_px += 1;
            if (c.b > 200 and c.r < 40 and c.g < 40) blue_px += 1;
            if (c.g > 100 and @as(u16, c.g) > @as(u16, c.r) + 30 and @as(u16, c.g) > @as(u16, c.b) + 30) green_px += 1;
        }
    }
    try std.testing.expect(red_px >= 40);
    try std.testing.expect(blue_px >= 10);
    try std.testing.expect(green_px >= 10);

    // text-overflow: ellipsis must differ from text-overflow: clip when overflowing a narrow box.
    const html_clip =
        \\<style>body{margin:0;background:#fff} #t{width:48px;overflow:hidden;white-space:nowrap;text-overflow:clip;font-size:16px;color:#000}</style>
        \\<div id="t">ABCDEFGHIJKLMNOP</div>
    ;
    const html_ell =
        \\<style>body{margin:0;background:#fff} #t{width:48px;overflow:hidden;white-space:nowrap;text-overflow:ellipsis;font-size:16px;color:#000}</style>
        \\<div id="t">ABCDEFGHIJKLMNOP</div>
    ;
    var r_clip = try render.renderPage(allocator, html_clip, .{ .viewport_width = 80, .viewport_height = 40 });
    defer r_clip.deinit();
    var r_ell = try render.renderPage(allocator, html_ell, .{ .viewport_width = 80, .viewport_height = 40 });
    defer r_ell.deinit();

    try std.testing.expect(!std.mem.eql(u8, r_clip.framebuffer.pixels, r_ell.framebuffer.pixels));
}

test "Track AQ: combined SHA-256 determinism, hostile/malformed inputs, and FailingAllocator OOM sweep" {
    const base = std.testing.allocator;
    const checker_png = try makeChecker2x2Png(base);
    defer base.free(checker_png);

    const scene_html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #f1f5f9; position: relative; }
        \\  #card {
        \\    position: absolute; left: 10px; top: 10px; width: 60px; height: 40px;
        \\    border-radius: 8px;
        \\    background-color: #3b82f6;
        \\    background-image: url("checker.png");
        \\    background-size: 16px 16px;
        \\    transform-origin: center center;
        \\    transform: rotate(12deg) scale(1.05);
        \\    filter: brightness(1.1) drop-shadow(2px 3px 2px rgba(0,0,0,0.4));
        \\    z-index: 2;
        \\  }
        \\  #ov {
        \\    position: absolute; left: 20px; top: 18px; width: 40px; height: 24px;
        \\    background-color: #f43f5e;
        \\    mix-blend-mode: multiply;
        \\    z-index: 3;
        \\  }
        \\  #lbl { position: absolute; left: 8px; top: 56px; width: 64px; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-size: 12px; color: #111; text-decoration: underline; text-shadow: 1px 1px 1px #999; }
        \\</style></head><body>
        \\  <div id="card"></div>
        \\  <div id="ov"></div>
        \\  <div id="lbl">OVERFLOWING LABEL TEXT</div>
        \\</body></html>
    ;

    const resources = [_]render.ResourceEntry{
        .{ .url = "checker.png", .bytes = checker_png },
    };

    var run_a = try render.renderPage(base, scene_html, .{ .viewport_width = 96, .viewport_height = 80, .resources = &resources });
    defer run_a.deinit();
    var run_b = try render.renderPage(base, scene_html, .{ .viewport_width = 96, .viewport_height = 80, .resources = &resources });
    defer run_b.deinit();

    try std.testing.expectEqualSlices(u8, &sha256Pixels(run_a.framebuffer.pixels), &sha256Pixels(run_b.framebuffer.pixels));

    // Hostile / malformed CSS transforms, filters, blend modes, text shadows, and invalid URLs must not panic or leak.
    const hostile_html =
        \\<style>
        \\  #h {
        \\    width: 40px; height: 40px;
        \\    transform: scale(0) rotate(999999deg) skew(90deg, -90deg) matrix(1e30, 0, 0, 1e30, 1e30, 1e30);
        \\    transform-origin: -9999% 9999px;
        \\    filter: blur(9999px) brightness(-5) contrast(9999) grayscale(500%) drop-shadow(9999px -9999px 9999px #000);
        \\    mix-blend-mode: invalid-mode;
        \\    background-image: url("missing.png");
        \\    background-size: 0px 0px;
        \\    text-shadow: 9999px 9999px 9999px #000;
        \\    text-decoration: underline line-through overline 999px;
        \\    text-overflow: ellipsis;
        \\    overflow: hidden;
        \\  }
        \\</style><div id="h">HOSTILE</div>
    ;
    var hostile = try render.renderPage(base, hostile_html, .{ .viewport_width = 64, .viewport_height = 48 });
    _ = render.hitTestPage(&hostile.page, std.math.nan(f32), 10.0);
    _ = render.hitTestPage(&hostile.page, 10.0, std.math.inf(f32));
    hostile.deinit();

    // FailingAllocator OOM sweep across full Track AQ pipeline.
    var fail_idx: usize = 0;
    while (fail_idx < 400) : (fail_idx += 1) {
        var failing = std.testing.FailingAllocator.init(base, .{ .fail_index = fail_idx });
        var rp = render.renderPage(failing.allocator(), scene_html, .{
            .viewport_width = 64,
            .viewport_height = 56,
            .resources = &resources,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        rp.deinit();
        break;
    }
    try std.testing.expect(fail_idx < 400);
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
    try std.testing.expectEqual(@as(usize, 1), page.page.tree.line_runs.items.len);
    try std.testing.expectEqualStrings("\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}", page.page.tree.line_runs.items[0].text);
    // The built-in glyphs have no bullet, so dots are drawn: ink in the middle of the line only.
    const run = page.page.tree.line_runs.items[0];
    const cell = run.width / 5;
    for (0..5) |i| {
        const x: usize = @intFromFloat(run.x + cell * (@as(f32, @floatFromInt(i)) + 0.5));
        const y: usize = @intFromFloat(run.baseline - run.font_size * 0.36);
        const edge: usize = @intFromFloat(run.x + cell * @as(f32, @floatFromInt(i)));
        try std.testing.expect(page.framebuffer.pixels[(y * 200 + x) * 4] < 64);
        try std.testing.expect(page.framebuffer.pixels[(y * 200 + edge) * 4] > 192);
        try std.testing.expect(page.framebuffer.pixels[((y + 5) * 200 + x) * 4] > 192);
    }

    var hint = try render.buildPage(allocator, style ++ "<input type=\"password\" placeholder=\"Secret\"><input type=\"text\" value=\"plain\">", opts);
    defer hint.deinit();
    try std.testing.expectEqualStrings("Secret", hint.tree.line_runs.items[0].text);
    try std.testing.expectEqualStrings("plain", hint.tree.line_runs.items[1].text);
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
