const std = @import("std");
const render = @import("render");
const layout_mod = @import("layout");
const test_support = @import("test_support.zig");

const makeChecker2x2Png = test_support.makeChecker2x2Png;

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
    const ctx: @import("css").LengthContext = .{};
    const diag = render.gradient.parseLinearGradient("linear-gradient(to top right, #ff0000 30%, #00ff00 10%, #0000ff)", layout_mod.Color.black, ctx) orelse return error.TestUnexpectedResult;
    var stops_buf: [render.gradient.max_stops]render.gradient.ResolvedStop = undefined;
    const n = diag.resolveStops(100.0, &stops_buf);
    try std.testing.expectEqual(@as(usize, 3), n);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), stops_buf[0].t, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), stops_buf[1].t, 1e-4); // clamped up to 0.3
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), stops_buf[2].t, 1e-4);

    try std.testing.expect(render.gradient.parseLinearGradient("linear-gradient(#ff0000)", layout_mod.Color.black, ctx) == null);
    try std.testing.expect(render.gradient.parseLinearGradient("linear-gradient(90deg, notacolor, #000)", layout_mod.Color.black, ctx) == null);
    try std.testing.expect(render.gradient.parseLinearGradient("linear-gradient(unclosed", layout_mod.Color.black, ctx) == null);
}

test "a gradient repeats in the size that it is given" {
    const html =
        \\<body style="margin:0"><div style="width:40px;height:20px;background:linear-gradient(blue,blue) no-repeat 10px 5px/10px 10px"></div>
        \\<div style="width:40px;height:20px;background:linear-gradient(90deg,blue 50%,red 50%) repeat-x 0 0/20px 50%"></div>
    ;
    var page = try render.renderPage(std.testing.allocator, html, .{ .viewport_width = 40, .viewport_height = 40 });
    defer page.deinit();
    const blue: [3]u8 = .{ 0, 0, 255 };
    const red: [3]u8 = .{ 255, 0, 0 };
    const none: [3]u8 = .{ 255, 255, 255 };
    for ([_]struct { u32, u32, [3]u8 }{
        .{ 9, 6, none },
        .{ 10, 5, blue },
        .{ 19, 14, blue },
        .{ 20, 14, none },
        .{ 15, 15, none },
        .{ 5, 21, blue },
        .{ 15, 21, red },
        .{ 25, 29, blue },
        .{ 35, 29, red },
        .{ 5, 31, none },
    }) |case| {
        const pixel = page.framebuffer.getPixel(case[0], case[1]);
        try std.testing.expectEqual(case[2], [3]u8{ pixel.r, pixel.g, pixel.b });
    }
}

test "copies of a gradient leave the round corners of their box free" {
    const html =
        \\<body style="margin:0"><div style="width:40px;height:40px;border-radius:10px;background:linear-gradient(90deg,blue 50%,red 50%) 0 0/4px 4px"></div>
        \\<div style="width:40px;height:40px;background:linear-gradient(90deg,blue 50%,red 50%) 0 0/4px 4px"></div>
    ;
    var page = try render.renderPage(std.testing.allocator, html, .{ .viewport_width = 40, .viewport_height = 80 });
    defer page.deinit();
    for ([_][2]u32{ .{ 0, 0 }, .{ 39, 0 }, .{ 0, 39 }, .{ 39, 39 } }) |corner| {
        try std.testing.expectEqual(255, page.framebuffer.getPixel(corner[0], corner[1]).g);
    }
    for (0..40) |y| for (0..40) |x| {
        if ((x < 10 or x >= 30) and (y < 10 or y >= 30)) continue;
        try std.testing.expectEqual(page.framebuffer.getPixel(@intCast(x), @intCast(y + 40)), page.framebuffer.getPixel(@intCast(x), @intCast(y)));
    };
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

test "CSS background-image (url + data: URI, repeat, size, position, rounded clip)" {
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

test "a background repeats along each axis on its own" {
    const allocator = std.testing.allocator;
    const png = try makeChecker2x2Png(allocator);
    defer allocator.free(png);
    const encoded = try allocator.alloc(u8, std.base64.standard.Encoder.calcSize(png.len));
    defer allocator.free(encoded);
    _ = std.base64.standard.Encoder.encode(encoded, png);

    const cases = [_]struct { repeat: []const u8, right: bool, below: bool }{
        .{ .repeat = "no-repeat no-repeat", .right = false, .below = false },
        .{ .repeat = "repeat no-repeat", .right = true, .below = false },
        .{ .repeat = "no-repeat repeat", .right = false, .below = true },
        .{ .repeat = "repeat repeat", .right = true, .below = true },
    };
    for (cases) |c| {
        const html = try std.fmt.allocPrint(allocator, "<body style='margin:0;background:#fff'><div style='width:20px;height:20px;background:url(data:image/png;base64,{s}) {s}'></div>", .{ encoded, c.repeat });
        defer allocator.free(html);
        var page = try render.renderPage(allocator, html, .{ .viewport_width = 24, .viewport_height = 24 });
        defer page.deinit();
        try std.testing.expectEqual(0, page.framebuffer.getPixel(0, 0).g);
        try std.testing.expectEqual(@as(u8, if (c.right) 0 else 255), page.framebuffer.getPixel(12, 0).g);
        try std.testing.expectEqual(@as(u8, if (c.below) 0 else 255), page.framebuffer.getPixel(0, 12).g);
    }
}
