//! WPT-style SVG & Render Pipeline pixel assertion conformance suite.

const std = @import("std");
const svg = @import("svg_v1");
const render = @import("render_v2");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const expect = runner.expect;
const expectEq = runner.expectEq;

fn testBoxesAndBorders(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #card {
        \\    margin-top: 10px; margin-left: 10px;
        \\    width: 80px; height: 60px;
        \\    background-color: #2563eb;
        \\    border-color: #ef4444;
        \\    border-top-width: 4px; border-right-width: 4px;
        \\    border-bottom-width: 4px; border-left-width: 4px;
        \\  }
        \\</style></head><body><div id="card"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 120, .viewport_height = 100 });
    defer page.deinit();

    // Interior center of #card is blue (#2563eb).
    const center = page.framebuffer.getPixel(50, 40);
    try expectEq(u8, 0x25, center.r);
    try expectEq(u8, 0x63, center.g);
    try expectEq(u8, 0xeb, center.b);

    // Top border pixel of #card at (50, 11) is red (#ef4444).
    const border_px = page.framebuffer.getPixel(50, 11);
    try expectEq(u8, 0xef, border_px.r);
    try expectEq(u8, 0x44, border_px.g);
    try expectEq(u8, 0x44, border_px.b);

    // Outside #card at (4, 4) remains white page background.
    const bg = page.framebuffer.getPixel(4, 4);
    try expectEq(u8, 0xff, bg.r);
    try expectEq(u8, 0xff, bg.g);
    try expectEq(u8, 0xff, bg.b);
}

fn testCssBorderRadiusClip(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #card {
        \\    margin-top: 10px; margin-left: 10px;
        \\    width: 80px; height: 60px;
        \\    background-color: #2563eb;
        \\    border-radius: 14px;
        \\  }
        \\</style></head><body><div id="card"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 120, .viewport_height = 100 });
    defer page.deinit();

    // Outer corner of #card bounding box (10, 10) should be clipped by border-radius -> white background.
    const corner = page.framebuffer.getPixel(10, 10);
    try expectEq(u8, 0xff, corner.r);
    try expectEq(u8, 0xff, corner.g);
    try expectEq(u8, 0xff, corner.b);
}

fn testOpacityAlphaBlending(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #000000; }
        \\  #overlay { width: 60px; height: 60px; background-color: #ff0000; opacity: 0.5; }
        \\</style></head><body><div id="overlay"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 80, .viewport_height = 80 });
    defer page.deinit();

    const px = page.framebuffer.getPixel(30, 30);
    // 50% red over black -> R near 127..128, G=0, B=0.
    try expect(px.r >= 120 and px.r <= 136);
    try expectEq(u8, 0, px.g);
    try expectEq(u8, 0, px.b);
}

fn testOverflowHiddenClipping(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #clip { width: 40px; height: 40px; overflow-x: hidden; overflow-y: hidden; background-color: #10b981; }
        \\  #child { width: 90px; height: 90px; background-color: #dc2626; }
        \\</style></head><body><div id="clip"><div id="child"></div></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 100, .viewport_height = 100 });
    defer page.deinit();

    // Inside clip (20, 20): red child.
    const inside = page.framebuffer.getPixel(20, 20);
    try expectEq(u8, 0xdc, inside.r);
    try expectEq(u8, 0x26, inside.g);

    // Outside clip (60, 60): remains white page background.
    const outside = page.framebuffer.getPixel(60, 60);
    try expectEq(u8, 0xff, outside.r);
    try expectEq(u8, 0xff, outside.g);
    try expectEq(u8, 0xff, outside.b);
}

fn testSvgPrimitivesGradientsAndTransforms(allocator: std.mem.Allocator) !void {
    const svg_src =
        \\<svg viewBox="0 0 80 40" width="80" height="40">
        \\  <defs>
        \\    <linearGradient id="g" x1="0%" y1="0%" x2="100%" y2="0%">
        \\      <stop offset="0%" stop-color="#ff0000"/>
        \\      <stop offset="100%" stop-color="#0000ff"/>
        \\    </linearGradient>
        \\  </defs>
        \\  <rect x="0" y="0" width="80" height="40" fill="url(#g)"/>
        \\  <g transform="translate(40, 20)">
        \\    <circle cx="0" cy="0" r="10" fill="#00ff00"/>
        \\  </g>
        \\</svg>
    ;
    var img = try svg.renderSvg(allocator, svg_src, null, null, .{});
    defer img.deinit();

    const left = img.getPixel(4, 20);
    const right = img.getPixel(75, 20);
    const center = img.getPixel(40, 20);

    // Left of linear gradient is predominantly red; right is predominantly blue.
    try expect(left.r > 200 and left.b < 60);
    try expect(right.b > 200 and right.r < 60);
    // Translated green circle sits at (40, 20).
    try expectEq(u8, 0, center.r);
    try expectEq(u8, 255, center.g);
    try expectEq(u8, 0, center.b);
}

fn testSvgEvenoddDonutHole(allocator: std.mem.Allocator) !void {
    const svg_src =
        \\<svg viewBox="0 0 40 40" width="40" height="40">
        \\  <path fill="#f59e0b" fill-rule="evenodd" d="M 4 4 H 36 V 36 H 4 Z M 14 14 H 26 V 26 H 14 Z"/>
        \\</svg>
    ;
    var img = try svg.renderSvg(allocator, svg_src, null, null, .{});
    defer img.deinit();

    const ring = img.getPixel(8, 20);
    try expectEq(u8, 0xf5, ring.r);
    try expectEq(u8, 255, ring.a);

    const hole = img.getPixel(20, 20);
    try expectEq(u8, 0, hole.a);
}

fn testDeterministicPngEncoding(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #0f172a; }
        \\  .row { display: flex; column-gap: 8px; padding-top: 8px; padding-left: 8px; }
        \\  .box { width: 32px; height: 32px; background-color: #38bdf8; border-radius: 6px; }
        \\</style></head><body>
        \\  <div class="row">
        \\    <div class="box"></div>
        \\    <svg width="32" height="32" viewBox="0 0 32 32"><circle cx="16" cy="16" r="14" fill="#a855f7"/></svg>
        \\  </div>
        \\</body></html>
    ;
    var p1 = try render.renderPage(allocator, src, .{ .viewport_width = 96, .viewport_height = 48 });
    defer p1.deinit();
    const png1 = try p1.toPng(allocator);
    defer allocator.free(png1);

    var p2 = try render.renderPage(allocator, src, .{ .viewport_width = 96, .viewport_height = 48 });
    defer p2.deinit();
    const png2 = try p2.toPng(allocator);
    defer allocator.free(png2);

    // Valid PNG magic header & exact byte-for-byte determinism.
    const png_sig = [_]u8{ 0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a };
    try expect(png1.len > 32);
    try expect(std.mem.eql(u8, &png_sig, png1[0..8]));
    try expect(std.mem.eql(u8, png1, png2));
}

fn testCssLinearGradientBackground(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #grad { width: 80px; height: 40px; background-image: linear-gradient(90deg, #ff0000, #0000ff); }
        \\</style></head><body><div id="grad"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 80, .viewport_height = 40 });
    defer page.deinit();

    const left = page.framebuffer.getPixel(4, 20);
    const right = page.framebuffer.getPixel(75, 20);
    try expect(left.r > 200 and left.b < 60);
    try expect(right.b > 200 and right.r < 60);
}

fn testBorderRadiusPerCornerAndOverlap(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #asym {
        \\    width: 60px; height: 40px;
        \\    background-color: #16a34a;
        \\    border-top-left-radius: 16px;
        \\    border-top-right-radius: 0px;
        \\    border-bottom-right-radius: 16px;
        \\    border-bottom-left-radius: 0px;
        \\  }
        \\</style></head><body><div id="asym"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 80, .viewport_height = 60 });
    defer page.deinit();

    // Top-left (1, 1) and bottom-right (58, 38) are rounded -> clipped to white background.
    const tl = page.framebuffer.getPixel(1, 1);
    try expectEq(u8, 0xff, tl.r);
    try expectEq(u8, 0xff, tl.g);
    const br = page.framebuffer.getPixel(58, 38);
    try expectEq(u8, 0xff, br.r);
    try expectEq(u8, 0xff, br.g);

    // Top-right (58, 1) and bottom-left (1, 38) are sharp -> green box fill (#16a34a).
    const tr = page.framebuffer.getPixel(58, 1);
    try expectEq(u8, 0x16, tr.r);
    try expectEq(u8, 0xa3, tr.g);
    const bl = page.framebuffer.getPixel(1, 38);
    try expectEq(u8, 0x16, bl.r);
    try expectEq(u8, 0xa3, bl.g);
}

fn testBorderRadiusOverflowHiddenClip(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #clip {
        \\    width: 60px; height: 60px;
        \\    border-radius: 20px;
        \\    overflow-x: hidden; overflow-y: hidden;
        \\    background-color: #10b981;
        \\  }
        \\  #child { width: 60px; height: 60px; background-color: #dc2626; }
        \\</style></head><body><div id="clip"><div id="child"></div></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 80, .viewport_height = 80 });
    defer page.deinit();

    // Outer corner (1, 1) of child must be clipped by parent's rounded overflow clip -> white.
    const corner = page.framebuffer.getPixel(1, 1);
    try expectEq(u8, 0xff, corner.r);
    try expectEq(u8, 0xff, corner.g);
    try expectEq(u8, 0xff, corner.b);

    // Center (30, 30) shows red child (#dc2626).
    const center = page.framebuffer.getPixel(30, 30);
    try expectEq(u8, 0xdc, center.r);
    try expectEq(u8, 0x26, center.g);
}

fn testLinearGradientKeywordsAndRepeating(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #vert { width: 60px; height: 40px; background-image: linear-gradient(to bottom, #00ff00, #0000ff); }
        \\  #rep { width: 80px; height: 20px; background-image: repeating-linear-gradient(90deg, #ff0000 0px, #ff0000 10px, #0000ff 10px, #0000ff 20px); }
        \\</style></head><body><div id="vert"></div><div id="rep"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 80, .viewport_height = 60 });
    defer page.deinit();

    // Vertical gradient: top is green, bottom is blue.
    const top_px = page.framebuffer.getPixel(30, 2);
    const bot_px = page.framebuffer.getPixel(30, 37);
    try expect(top_px.g > 200 and top_px.b < 60);
    try expect(bot_px.b > 200 and bot_px.g < 60);

    // Repeating stripes on #rep (y=50): x=5 red, x=15 blue, x=25 red, x=35 blue.
    const s0 = page.framebuffer.getPixel(5, 50);
    const s1 = page.framebuffer.getPixel(15, 50);
    const s2 = page.framebuffer.getPixel(25, 50);
    const s3 = page.framebuffer.getPixel(35, 50);
    try expect(s0.r > 200 and s0.b < 60);
    try expect(s1.b > 200 and s1.r < 60);
    try expect(s2.r > 200 and s2.b < 60);
    try expect(s3.b > 200 and s3.r < 60);
}

fn testSvgPaintDeterminismAndHitTest(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #0f172a; }
        \\  #hero {
        \\    width: 100px; height: 60px;
        \\    border-radius: 12px;
        \\    background-image: linear-gradient(to bottom right, #2563eb, #9333ea);
        \\  }
        \\</style></head><body>
        \\  <div id="hero">
        \\    <svg width="40" height="40" viewBox="0 0 40 40"><circle cx="20" cy="20" r="14" fill="#facc15"/></svg>
        \\  </div>
        \\</body></html>
    ;
    var p1 = try render.renderPage(allocator, src, .{ .viewport_width = 120, .viewport_height = 80 });
    defer p1.deinit();
    var p2 = try render.renderPage(allocator, src, .{ .viewport_width = 120, .viewport_height = 80 });
    defer p2.deinit();

    const h1 = runner.fnv1a64(p1.framebuffer.pixels);
    const h2 = runner.fnv1a64(p2.framebuffer.pixels);
    try expectEq(u64, h1, h2);

    // Hit-test inside #hero returns a valid layout node.
    const hit = render.hitTestPage(&p1.page, 50, 30);
    try expect(hit != null);
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .svg_render,
        .id = "render/boxes-and-borders",
        .name = "Box background fill, 4-sided borders, and page background pixel checks",
        .run_fn = testBoxesAndBorders,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/css-border-radius-clip",
        .name = "CSS border-radius clips outer corner pixels on HTML boxes",
        .run_fn = testCssBorderRadiusClip,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/opacity-blending",
        .name = "Alpha opacity blending over opaque background",
        .run_fn = testOpacityAlphaBlending,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/overflow-hidden-clip",
        .name = "overflow: hidden clips overflowing child pixels",
        .run_fn = testOverflowHiddenClipping,
    },
    .{
        .subsystem = .svg_render,
        .id = "svg/primitives-gradient-transform",
        .name = "SVG linearGradient, transform translate, and circle/rect rasterization",
        .run_fn = testSvgPrimitivesGradientsAndTransforms,
    },
    .{
        .subsystem = .svg_render,
        .id = "svg/evenodd-donut-hole",
        .name = "SVG path fill-rule='evenodd' concentric cutout",
        .run_fn = testSvgEvenoddDonutHole,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/deterministic-png",
        .name = "End-to-end HTML+CSS+SVG render produces byte-for-byte deterministic PNG",
        .run_fn = testDeterministicPngEncoding,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/css-linear-gradient",
        .name = "CSS background-image: linear-gradient(...) rasterization",
        .run_fn = testCssLinearGradientBackground,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/border-radius-per-corner-and-overlap",
        .name = "Per-corner border-radius longhands (asymmetric rounded vs sharp corners)",
        .run_fn = testBorderRadiusPerCornerAndOverlap,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/border-radius-overflow-hidden-clip",
        .name = "Rounded overflow: hidden clips child pixels outside corner arcs",
        .run_fn = testBorderRadiusOverflowHiddenClip,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/linear-gradient-keywords-and-repeating",
        .name = "CSS linear-gradient(to bottom) and repeating-linear-gradient() tiling",
        .run_fn = testLinearGradientKeywordsAndRepeating,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/svg-paint-determinism-and-hit-test",
        .name = "Combined CSS gradient + border-radius + inline SVG pixel determinism and hit-test",
        .run_fn = testSvgPaintDeterminismAndHitTest,
    },
};
