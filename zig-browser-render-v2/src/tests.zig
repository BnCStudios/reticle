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
