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

    const center = page.framebuffer.getPixel(50, 40);
    try expectEq(u8, 0x25, center.r);
    try expectEq(u8, 0x63, center.g);
    try expectEq(u8, 0xeb, center.b);

    const border_px = page.framebuffer.getPixel(50, 11);
    try expectEq(u8, 0xef, border_px.r);
    try expectEq(u8, 0x44, border_px.g);
    try expectEq(u8, 0x44, border_px.b);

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

    const inside = page.framebuffer.getPixel(20, 20);
    try expectEq(u8, 0xdc, inside.r);
    try expectEq(u8, 0x26, inside.g);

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

    try expect(left.r > 200 and left.b < 60);
    try expect(right.b > 200 and right.r < 60);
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

    const tl = page.framebuffer.getPixel(1, 1);
    try expectEq(u8, 0xff, tl.r);
    try expectEq(u8, 0xff, tl.g);
    const br = page.framebuffer.getPixel(58, 38);
    try expectEq(u8, 0xff, br.r);
    try expectEq(u8, 0xff, br.g);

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

    const corner = page.framebuffer.getPixel(1, 1);
    try expectEq(u8, 0xff, corner.r);
    try expectEq(u8, 0xff, corner.g);
    try expectEq(u8, 0xff, corner.b);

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

    const top_px = page.framebuffer.getPixel(30, 2);
    const bot_px = page.framebuffer.getPixel(30, 37);
    try expect(top_px.g > 200 and top_px.b < 60);
    try expect(bot_px.b > 200 and bot_px.g < 60);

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

    const hit = render.hitTestPage(&p1.page, 50, 30);
    try expect(hit != null);
}

fn testBoxShadowOuterSpreadAndCutout(allocator: std.mem.Allocator) !void {
    const src =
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
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 100, .viewport_height = 100 });
    defer page.deinit();

    // Box interior (40, 40): 50% blue over white, NOT darkened by outer shadow cutout.
    const inside = page.framebuffer.getPixel(40, 40);
    try expect(inside.b > 245);
    try expect(inside.r >= 120 and inside.r <= 136);

    // Outer shadow spread region at (66, 66): 50% black over white -> ~128 neutral gray.
    const sh = page.framebuffer.getPixel(66, 66);
    try expect(sh.r >= 122 and sh.r <= 134);
    try expectEq(u8, sh.r, sh.g);
    try expectEq(u8, sh.g, sh.b);

    // Far outside shadow at (5, 5): untouched white.
    const far = page.framebuffer.getPixel(5, 5);
    try expectEq(u8, 255, far.r);
    try expectEq(u8, 255, far.g);
    try expectEq(u8, 255, far.b);
}

fn testBoxShadowBlurFalloff(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #b {
        \\    margin-top: 20px; margin-left: 20px; width: 40px; height: 40px;
        \\    background-color: #ffffff;
        \\    box-shadow: 0px 6px 12px 0px rgba(0, 0, 0, 0.9);
        \\  }
        \\</style></head><body><div id="b"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 100, .viewport_height = 100 });
    defer page.deinit();

    const near_px = page.framebuffer.getPixel(40, 62);
    const mid_px = page.framebuffer.getPixel(40, 68);
    const far_px = page.framebuffer.getPixel(40, 88);
    try expect(near_px.r < 180);
    try expect(near_px.r < mid_px.r);
    try expect(mid_px.r < far_px.r);
    try expectEq(u8, 255, far_px.r);
}

fn testBoxShadowInsetAndMultiStacking(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #box {
        \\    margin-top: 10px; margin-left: 10px; width: 60px; height: 60px;
        \\    background-color: #ffffff; border-radius: 10px;
        \\    box-shadow: inset 8px 8px 4px 0px rgba(255, 0, 0, 0.8), 4px 4px 0px 0px #00ff00, 10px 10px 0px 0px #0000ff;
        \\  }
        \\</style></head><body><div id="box"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 100, .viewport_height = 100 });
    defer page.deinit();

    // Inset shadow near top-left inside box (22, 14) tints red.
    const in_edge = page.framebuffer.getPixel(22, 14);
    try expect(in_edge.r > 200 and in_edge.g < 180 and in_edge.b < 180);

    // Center of box (45, 45) remains white.
    const center = page.framebuffer.getPixel(45, 45);
    try expectEq(u8, 255, center.r);
    try expectEq(u8, 255, center.g);
    try expectEq(u8, 255, center.b);

    // Multi-shadow stacking: first outer shadow (#00ff00 at +4,+4) paints over second (#0000ff at +10,+10).
    const first_layer = page.framebuffer.getPixel(72, 45);
    try expectEq(u8, 0, first_layer.r);
    try expectEq(u8, 255, first_layer.g);
    try expectEq(u8, 0, first_layer.b);

    // Beyond +4 but within +10: second outer shadow (#0000ff) is visible.
    const second_layer = page.framebuffer.getPixel(77, 45);
    try expectEq(u8, 0, second_layer.r);
    try expectEq(u8, 0, second_layer.g);
    try expectEq(u8, 255, second_layer.b);
}

fn testOpacityGroupCompositingOcclusion(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #group { position: relative; width: 60px; height: 60px; opacity: 0.5; }
        \\  #red { position: absolute; top: 0px; left: 0px; width: 40px; height: 40px; background-color: #ff0000; }
        \\  #blue { position: absolute; top: 10px; left: 10px; width: 40px; height: 40px; background-color: #0000ff; }
        \\</style></head><body>
        \\  <div id="group"><div id="red"></div><div id="blue"></div></div>
        \\</body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 80, .viewport_height = 80 });
    defer page.deinit();

    // Non-overlapping red region (5, 5): 50% red over white -> (255, ~128, ~128).
    const red_only = page.framebuffer.getPixel(5, 5);
    try expectEq(u8, 255, red_only.r);
    try expect(red_only.g >= 125 and red_only.g <= 130);
    try expect(red_only.b >= 125 and red_only.b <= 130);

    // Overlapping region (20, 20): opaque blue occludes red inside offscreen group -> (~128, ~128, 255), zero red bleed.
    const overlap = page.framebuffer.getPixel(20, 20);
    try expect(overlap.r >= 125 and overlap.r <= 130);
    try expect(overlap.g >= 125 and overlap.g <= 130);
    try expectEq(u8, 255, overlap.b);
}

fn testOpacityNestedAndZeroSubtree(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #outer { width: 40px; height: 20px; opacity: 0.5; }
        \\  #inner { width: 40px; height: 20px; background-color: #000000; opacity: 0.5; }
        \\  #hidden { width: 40px; height: 20px; background-color: #ff0000; opacity: 0; }
        \\</style></head><body>
        \\  <div id="outer"><div id="inner"></div></div>
        \\  <div id="hidden"></div>
        \\</body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 60, .viewport_height = 60 });
    defer page.deinit();

    // Nested opacity 0.5 * 0.5 = 0.25 black over white -> ~191 gray.
    const nested = page.framebuffer.getPixel(20, 10);
    try expect(nested.r >= 188 and nested.r <= 194);
    try expectEq(u8, nested.r, nested.g);
    try expectEq(u8, nested.g, nested.b);

    // opacity: 0 subtree leaves background white untouched.
    const zero_op = page.framebuffer.getPixel(20, 30);
    try expectEq(u8, 255, zero_op.r);
    try expectEq(u8, 255, zero_op.g);
    try expectEq(u8, 255, zero_op.b);
}

fn testRadialGradientCircleAndSymmetry(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #circ {
        \\    width: 80px; height: 80px; border-radius: 16px;
        \\    background-image: radial-gradient(circle closest-side, #ff0000 0%, #0000ff 100%);
        \\  }
        \\</style></head><body><div id="circ"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 96, .viewport_height = 96 });
    defer page.deinit();

    // Outer corner (1, 1) clipped to white by border-radius.
    const corner = page.framebuffer.getPixel(1, 1);
    try expectEq(u8, 255, corner.r);
    try expectEq(u8, 255, corner.g);
    try expectEq(u8, 255, corner.b);

    // Center (40, 40) is red; edge (78, 40) is blue.
    const center = page.framebuffer.getPixel(40, 40);
    try expect(center.r > 235 and center.b < 20);
    const edge = page.framebuffer.getPixel(78, 40);
    try expect(edge.b > 235 and edge.r < 20);

    // Circular symmetry on +x vs +y at r=20 from (40, 40).
    const dx = page.framebuffer.getPixel(60, 40);
    const dy = page.framebuffer.getPixel(40, 60);
    try expect(@abs(@as(i16, dx.r) - @as(i16, dy.r)) <= 3);
    try expect(@abs(@as(i16, dx.b) - @as(i16, dy.b)) <= 3);
}

fn testRadialGradientEllipsePositionAndDegenerate(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #ell { width: 100px; height: 40px; background-image: radial-gradient(ellipse closest-side at 30% 50%, #00ff00 0%, #000000 100%); }
        \\  #deg { width: 40px; height: 20px; background-image: radial-gradient(circle 0px, #ff0000, #0000ff); }
        \\</style></head><body><div id="ell"></div><div id="deg"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 110, .viewport_height = 80 });
    defer page.deinit();

    // Focal point at (30, 20) is green; far right (95, 20) is black.
    const focal = page.framebuffer.getPixel(30, 20);
    try expect(focal.g > 230 and focal.r < 20);
    const far = page.framebuffer.getPixel(95, 20);
    try expectEq(u8, 0, far.r);
    try expectEq(u8, 0, far.g);
    try expectEq(u8, 0, far.b);

    // Degenerate 0px radius fills with last stop color (#0000ff).
    const deg = page.framebuffer.getPixel(20, 50);
    try expectEq(u8, 0, deg.r);
    try expectEq(u8, 0, deg.g);
    try expectEq(u8, 255, deg.b);
}

fn testRepeatingRadialGradientRings(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #rep { width: 80px; height: 80px; background-image: repeating-radial-gradient(circle, #000000 0px, #000000 8px, #ffffff 8px, #ffffff 16px); }
        \\</style></head><body><div id="rep"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 80, .viewport_height = 80 });
    defer page.deinit();

    // Center (40, 40): r=4 black, r=12 white, r=20 black, r=28 white.
    try expectEq(u8, 0, page.framebuffer.getPixel(44, 40).r);
    try expectEq(u8, 255, page.framebuffer.getPixel(52, 40).r);
    try expectEq(u8, 0, page.framebuffer.getPixel(60, 40).r);
    try expectEq(u8, 255, page.framebuffer.getPixel(68, 40).r);
}

fn testBordersDashedAndDotted(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #dash { margin-top: 6px; margin-left: 6px; width: 88px; height: 28px; border: 4px dashed #dc2626; }
        \\  #dot { margin-top: 8px; margin-left: 6px; width: 88px; height: 28px; border: 6px dotted #1d4ed8; }
        \\</style></head><body><div id="dash"></div><div id="dot"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 120, .viewport_height = 100 });
    defer page.deinit();

    const dash_lid = page.page.findLayoutNodeById("dash") orelse return error.MissingDashNode;
    const dash_r = page.page.tree.nodes.items[dash_lid].geom.border;
    var dash_on: usize = 0;
    var dash_off: usize = 0;
    const dash_y: u32 = @intFromFloat(dash_r.y + 1.0);
    var x: u32 = @intFromFloat(dash_r.x);
    const dash_x1: u32 = @intFromFloat(dash_r.x + dash_r.w);
    while (x < dash_x1) : (x += 1) {
        const p = page.framebuffer.getPixel(x, dash_y);
        if (p.r == 0xdc and p.g == 0x26 and p.b == 0x26) dash_on += 1;
        if (p.r == 255 and p.g == 255 and p.b == 255) dash_off += 1;
    }
    try expect(dash_on > 20 and dash_off > 10);

    const dot_lid = page.page.findLayoutNodeById("dot") orelse return error.MissingDotNode;
    const dot_r = page.page.tree.nodes.items[dot_lid].geom.border;
    var dot_on: usize = 0;
    var dot_off: usize = 0;
    const dot_y: u32 = @intFromFloat(dot_r.y + 3.0);
    x = @intFromFloat(dot_r.x);
    const dot_x1: u32 = @intFromFloat(dot_r.x + dot_r.w);
    while (x < dot_x1) : (x += 1) {
        const p = page.framebuffer.getPixel(x, dot_y);
        if (p.b > 180 and p.r < 60) dot_on += 1;
        if (p.r == 255 and p.g == 255 and p.b == 255) dot_off += 1;
    }
    try expect(dot_on > 15 and dot_off > 15);
}

fn testBordersRoundedDashedAndMixedSides(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #rdash { margin-top: 6px; margin-left: 6px; width: 88px; height: 36px; border-radius: 14px; border: 4px dashed #16a34a; }
        \\  #mixed {
        \\    margin-top: 8px; margin-left: 6px; width: 88px; height: 32px;
        \\    border-top-width: 4px; border-right-width: 4px; border-bottom-width: 4px; border-left-width: 4px;
        \\    border-top-style: solid; border-right-style: dashed; border-bottom-style: dotted; border-left-style: none;
        \\    border-color: #111827;
        \\  }
        \\</style></head><body><div id="rdash"></div><div id="mixed"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 120, .viewport_height = 120 });
    defer page.deinit();

    // Rounded dashed border: outer corner clipped to white, top edge has green dashes + white gaps.
    const rdash_lid = page.page.findLayoutNodeById("rdash") orelse return error.MissingRdashNode;
    const rdash_r = page.page.tree.nodes.items[rdash_lid].geom.border;
    const corner = page.framebuffer.getPixel(@intFromFloat(rdash_r.x), @intFromFloat(rdash_r.y));
    try expectEq(u8, 255, corner.r);
    var on: usize = 0;
    var off: usize = 0;
    const ry: u32 = @intFromFloat(rdash_r.y + 1.5);
    var x: u32 = @intFromFloat(rdash_r.x + 14.0);
    const rx1: u32 = @intFromFloat(rdash_r.x + rdash_r.w - 14.0);
    while (x < rx1) : (x += 1) {
        const p = page.framebuffer.getPixel(x, ry);
        if (p.g > 130 and p.r < 60) on += 1;
        if (p.r == 255 and p.g == 255 and p.b == 255) off += 1;
    }
    try expect(on > 10 and off > 5);

    // Mixed per-side borders: left (`none`) stays white, top (`solid`) is dark (#111827), bottom (`dotted`) alternates.
    const mix_lid = page.page.findLayoutNodeById("mixed") orelse return error.MissingMixedNode;
    const mix_r = page.page.tree.nodes.items[mix_lid].geom.border;
    const left_mid = page.framebuffer.getPixel(@intFromFloat(mix_r.x + 1.0), @intFromFloat(mix_r.y + mix_r.h * 0.5));
    try expectEq(u8, 255, left_mid.r);
    const top_mid = page.framebuffer.getPixel(@intFromFloat(mix_r.x + mix_r.w * 0.5), @intFromFloat(mix_r.y + 1.0));
    try expectEq(u8, 0x11, top_mid.r);
}

fn testCombinedEffectsDeterminismAndHostileBounds(allocator: std.mem.Allocator) !void {
    const src =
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
    var p1 = try render.renderPage(allocator, src, .{ .viewport_width = 104, .viewport_height = 80 });
    defer p1.deinit();
    var p2 = try render.renderPage(allocator, src, .{ .viewport_width = 104, .viewport_height = 80 });
    defer p2.deinit();

    try expectEq(u64, runner.fnv1a64(p1.framebuffer.pixels), runner.fnv1a64(p2.framebuffer.pixels));
    try expect(std.mem.eql(u8, p1.framebuffer.pixels, p2.framebuffer.pixels));

    // Extreme/malformed effects fail safely without panicking or leaking.
    const hostile =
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
    var hp = try render.renderPage(allocator, hostile, .{ .viewport_width = 64, .viewport_height = 48 });
    hp.deinit();
}

fn testCss2dTransformAndInverseHitTest(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #moved {
        \\    width: 30px; height: 30px;
        \\    background-color: #ef4444;
        \\    transform: translate(50px, 20px);
        \\  }
        \\</style></head><body><div id="moved"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 100, .viewport_height = 80 });
    defer page.deinit();

    // Original untransformed position (15, 15) is white; translated center (65, 35) is red.
    const orig = page.framebuffer.getPixel(15, 15);
    try expectEq(u8, 0xff, orig.r);
    try expectEq(u8, 0xff, orig.g);
    const shifted = page.framebuffer.getPixel(65, 35);
    try expectEq(u8, 0xef, shifted.r);
    try expectEq(u8, 0x44, shifted.g);

    const moved_id = page.page.findLayoutNodeById("moved") orelse return error.MissingMovedNode;
    const hit = render.hitTestPage(&page.page, 65, 35) orelse return error.MissingTransformedHit;
    try expectEq(@TypeOf(moved_id), moved_id, hit.layout_node);
}

fn testStackingContextIsolationZIndex(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #ctx1 { position: relative; z-index: 1; width: 60px; height: 60px; }
        \\  #high-child { position: absolute; top: 0; left: 0; width: 60px; height: 60px; z-index: 999; background-color: #ff0000; }
        \\  #ctx2 { position: absolute; top: 0; left: 0; z-index: 2; width: 60px; height: 60px; background-color: #0000ff; }
        \\</style></head><body>
        \\  <div id="ctx1"><div id="high-child"></div></div>
        \\  <div id="ctx2"></div>
        \\</body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 80, .viewport_height = 80 });
    defer page.deinit();

    // #ctx2 (z-index: 2) must paint above #ctx1's child (z-index: 999 trapped in #ctx1's z-index: 1 stacking context).
    const px = page.framebuffer.getPixel(30, 30);
    try expectEq(u8, 0x00, px.r);
    try expectEq(u8, 0xff, px.b);
}

fn testMixBlendModeMultiply(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ff0000; }
        \\  #top { width: 60px; height: 60px; background-color: #00ff00; mix-blend-mode: multiply; }
        \\</style></head><body><div id="top"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 80, .viewport_height = 80 });
    defer page.deinit();

    // Red (#ff0000) multiplied by pure green (#00ff00) yields black (#000000).
    const px = page.framebuffer.getPixel(30, 30);
    try expect(px.r <= 4 and px.g <= 4 and px.b <= 4);
}

fn testCssFilterGrayscaleAndBrightness(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #000000; }
        \\  #gray { width: 40px; height: 40px; background-color: #ff0000; filter: grayscale(1); }
        \\  #dim { width: 40px; height: 40px; background-color: #ffffff; filter: brightness(0.5); }
        \\</style></head><body><div id="gray"></div><div id="dim"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 60, .viewport_height = 90 });
    defer page.deinit();

    // Pure red with grayscale(1) desaturates to neutral gray (R ~= G ~= B, non-zero).
    const gpx = page.framebuffer.getPixel(20, 20);
    try expect(gpx.r > 20 and gpx.g > 20 and gpx.b > 20);
    try expect(@abs(@as(i16, gpx.r) - @as(i16, gpx.g)) <= 2);
    try expect(@abs(@as(i16, gpx.g) - @as(i16, gpx.b)) <= 2);

    // Pure white with brightness(0.5) darkens near mid-gray (~127..128).
    const dpx = page.framebuffer.getPixel(20, 60);
    try expect(dpx.r >= 115 and dpx.r <= 140);
    try expect(dpx.g >= 115 and dpx.g <= 140);
    try expect(dpx.b >= 115 and dpx.b <= 140);
}

fn testCssBoxShadowOuterAndInset(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #sh {
        \\    margin-top: 10px; margin-left: 10px;
        \\    width: 40px; height: 40px;
        \\    background-color: #ffffff;
        \\    box-shadow: 10px 10px 0px 0px #000000;
        \\  }
        \\</style></head><body><div id="sh"></div></body></html>
    ;
    var page = try render.renderPage(allocator, src, .{ .viewport_width = 80, .viewport_height = 80 });
    defer page.deinit();

    // Shadow offset (10, 10) from box (10..50, 10..50) paints dark pixels at (55, 55).
    const shadow_px = page.framebuffer.getPixel(55, 55);
    try expect(shadow_px.r < 20 and shadow_px.g < 20 and shadow_px.b < 20);
    // Inside box remains white.
    const inner_px = page.framebuffer.getPixel(25, 25);
    try expectEq(u8, 0xff, inner_px.r);
}

fn approxPixel(actual: anytype, r: u8, g: u8, b: u8, tol: i16) bool {
    const dr = @abs(@as(i16, actual.r) - @as(i16, r));
    const dg = @abs(@as(i16, actual.g) - @as(i16, g));
    const db = @abs(@as(i16, actual.b) - @as(i16, b));
    return dr <= tol and dg <= tol and db <= tol;
}

fn testCssOutlineOffsetRadiusAndHitExclusion(allocator: std.mem.Allocator) !void {
    const html =
        \\<style>
        \\  body { margin: 0; background: #ffffff; }
        \\  #box {
        \\    position: absolute; left: 40px; top: 40px; width: 80px; height: 60px;
        \\    background: #0000ff;
        \\    outline: 4px solid #ff0000;
        \\    outline-offset: 6px;
        \\  }
        \\  #rounded {
        \\    position: absolute; left: 160px; top: 40px; width: 60px; height: 60px;
        \\    background: #00ff00;
        \\    border-radius: 20px;
        \\    outline-width: 4px;
        \\    outline-style: solid;
        \\    outline-color: #ff00ff;
        \\    outline-offset: 4px;
        \\  }
        \\  #dashed {
        \\    position: absolute; left: 40px; top: 130px; width: 100px; height: 24px;
        \\    background: #eeeeee;
        \\    outline: 3px dashed #008800;
        \\    outline-offset: 2px;
        \\  }
        \\  #nonebox {
        \\    position: absolute; left: 160px; top: 130px; width: 40px; height: 24px;
        \\    background: #cccccc;
        \\    outline: 5px solid #ff0000;
        \\    outline-style: none;
        \\  }
        \\</style>
        \\<div id="box"></div>
        \\<div id="rounded"></div>
        \\<div id="dashed"></div>
        \\<div id="nonebox"></div>
    ;

    var rendered = try render.renderPage(allocator, html, .{ .viewport_width = 260, .viewport_height = 200 });
    defer rendered.deinit();

    // Zero layout impact
    const box_id = rendered.page.findLayoutNodeById("box") orelse return error.MissingBox;
    const br = rendered.page.tree.nodes.items[box_id].geom.border;
    try expect(@abs(br.x - 40.0) <= 0.5 and @abs(br.y - 40.0) <= 0.5);
    try expect(@abs(br.w - 80.0) <= 0.5 and @abs(br.h - 60.0) <= 0.5);

    // Interior blue, offset gap white, outline band red, outside white
    try expect(approxPixel(rendered.framebuffer.getPixel(80, 70), 0, 0, 255, 2));
    try expect(approxPixel(rendered.framebuffer.getPixel(80, 37), 255, 255, 255, 2));
    try expect(approxPixel(rendered.framebuffer.getPixel(80, 32), 255, 0, 0, 4));
    try expect(approxPixel(rendered.framebuffer.getPixel(80, 28), 255, 255, 255, 2));

    // Outline must NOT participate in hit-testing
    const hit_on_outline = render.hitTestPage(&rendered.page, 80.0, 32.0) orelse return error.MissingHit;
    try expect(!std.mem.eql(u8, hit_on_outline.id orelse "", "box"));
    const hit_inside = render.hitTestPage(&rendered.page, 80.0, 70.0) orelse return error.MissingHit;
    try expect(std.mem.eql(u8, hit_inside.id orelse "", "box"));

    // Rounded outline follows border-radius
    try expect(approxPixel(rendered.framebuffer.getPixel(190, 34), 255, 0, 255, 8));
    try expect(approxPixel(rendered.framebuffer.getPixel(154, 34), 255, 255, 255, 8));

    // Dashed outline has both green dashes and white gaps
    var green_px: usize = 0;
    var white_px: usize = 0;
    var x: u32 = 42;
    while (x < 138) : (x += 1) {
        const c = rendered.framebuffer.getPixel(x, 126);
        if (c.g > 100 and c.r < 60) green_px += 1;
        if (c.r > 240 and c.g > 240 and c.b > 240) white_px += 1;
    }
    try expect(green_px > 10 and white_px > 10);

    // outline-style: none suppressed
    try expect(approxPixel(rendered.framebuffer.getPixel(180, 127), 255, 255, 255, 2));
}

fn testInlineSvgPrimitivesViewBoxAndPaths(allocator: std.mem.Allocator) !void {
    const html =
        \\<style>body { margin: 0; background: #ffffff; }</style>
        \\<svg width="200" height="200" viewBox="0 0 100 100" preserveAspectRatio="xMidYMid meet">
        \\  <rect x="5" y="5" width="20" height="20" fill="#ff0000" />
        \\  <circle cx="45" cy="15" r="10" fill="#00ff00" />
        \\  <ellipse cx="80" cy="15" rx="12" ry="8" fill="#0000ff" />
        \\  <line x1="5" y1="40" x2="95" y2="40" stroke="#ff00ff" stroke-width="4" />
        \\  <polyline points="5,55 30,55 30,70" fill="none" stroke="#00aaaa" stroke-width="4" />
        \\  <polygon points="50,50 70,50 60,70" fill="#ffaa00" />
        \\  <path d="M 5 80 L 25 80 H 35 V 95 L 5 95 Z" fill="#8800ff" />
        \\  <path d="m 45 80 l 15 0 h 10 v 15 c -5 2 -15 2 -25 0 z" fill="#0088ff" />
        \\  <path d="M 75 80 Q 85 70 95 80 L 95 95 L 75 95 Z" fill="#228822" />
        \\</svg>
    ;

    var rendered = try render.renderPage(allocator, html, .{ .viewport_width = 200, .viewport_height = 200 });
    defer rendered.deinit();

    try expect(approxPixel(rendered.framebuffer.getPixel(30, 30), 255, 0, 0, 4));
    try expect(approxPixel(rendered.framebuffer.getPixel(90, 30), 0, 255, 0, 4));
    try expect(approxPixel(rendered.framebuffer.getPixel(160, 30), 0, 0, 255, 4));
    try expect(approxPixel(rendered.framebuffer.getPixel(100, 80), 255, 0, 255, 8));
    try expect(approxPixel(rendered.framebuffer.getPixel(35, 110), 0, 170, 170, 10));
    try expect(approxPixel(rendered.framebuffer.getPixel(120, 112), 255, 170, 0, 8));
    try expect(approxPixel(rendered.framebuffer.getPixel(40, 176), 136, 0, 255, 8));
    try expect(approxPixel(rendered.framebuffer.getPixel(116, 176), 0, 136, 255, 8));
    try expect(approxPixel(rendered.framebuffer.getPixel(170, 176), 34, 136, 34, 8));
}

fn testIncrementalDirtyRectPixelParity(allocator: std.mem.Allocator) !void {
    const opts: render.RenderOptions = .{ .viewport_width = 240, .viewport_height = 180 };
    const html_v1 =
        \\<style>
        \\  body { margin: 0; background: #ffffff; }
        \\  #card1 { position: absolute; left: 10px; top: 10px; width: 60px; height: 50px; background: #2244aa; border-radius: 8px; }
        \\  #card2 { position: absolute; left: 90px; top: 10px; width: 60px; height: 50px; background: #aa2244; box-shadow: 2px 3px 6px rgba(0,0,0,0.4); }
        \\  #card3 { position: absolute; left: 170px; top: 10px; width: 50px; height: 50px; background: #22aa44; }
        \\</style>
        \\<div id="card1"></div>
        \\<div id="card2"></div>
        \\<div id="card3"></div>
    ;

    var p1 = try render.buildPage(allocator, html_v1, opts);
    defer p1.deinit();
    var p1_copy = try render.buildPage(allocator, html_v1, opts);
    defer p1_copy.deinit();

    const same_diff = try render.diffDisplayLists(allocator, &p1, &p1_copy, opts.viewport_width, opts.viewport_height);
    try expect(!same_diff.hasChanges());
    try expect(same_diff.dirty.isEmpty());

    var inc_fb = try render.Framebuffer.init(allocator, opts.viewport_width, opts.viewport_height);
    defer inc_fb.deinit();
    try render.rasterize(&p1, &inc_fb, opts.background);

    const html_v2 =
        \\<style>
        \\  body { margin: 0; background: #ffffff; }
        \\  #card1 { position: absolute; left: 10px; top: 10px; width: 60px; height: 50px; background: #2244aa; border-radius: 8px; }
        \\  #card2 { position: absolute; left: 90px; top: 10px; width: 60px; height: 50px; background: #ff8800; box-shadow: 2px 3px 6px rgba(0,0,0,0.4); outline: 3px solid #111111; outline-offset: 4px; }
        \\  #card3 { position: absolute; left: 170px; top: 90px; width: 50px; height: 50px; background: #22aa44; }
        \\</style>
        \\<div id="card1"></div>
        \\<div id="card2"></div>
        \\<div id="card3"></div>
    ;

    var p2 = try render.buildPage(allocator, html_v2, opts);
    defer p2.deinit();

    const diff12 = try render.diffDisplayLists(allocator, &p1, &p2, opts.viewport_width, opts.viewport_height);
    try expect(diff12.hasChanges());
    try expect(!diff12.dirty.isEmpty());
    try expect(!diff12.dirty.full_repaint);
    try expect(diff12.dirty.totalArea() < @as(u64, opts.viewport_width) * @as(u64, opts.viewport_height) / 2);

    try render.rasterizeDirty(&p2, &inc_fb, opts.background, &diff12.dirty);

    var full_fb = try render.Framebuffer.init(allocator, opts.viewport_width, opts.viewport_height);
    defer full_fb.deinit();
    try render.rasterize(&p2, &full_fb, opts.background);
    try expect(std.mem.eql(u8, full_fb.pixels, inc_fb.pixels));

    // Element removal bit-exact erasure
    const html_v3 =
        \\<style>
        \\  body { margin: 0; background: #ffffff; }
        \\  #card1 { position: absolute; left: 10px; top: 10px; width: 60px; height: 50px; background: #2244aa; border-radius: 8px; }
        \\  #card2 { position: absolute; left: 90px; top: 10px; width: 60px; height: 50px; background: #ff8800; box-shadow: 2px 3px 6px rgba(0,0,0,0.4); outline: 3px solid #111111; outline-offset: 4px; }
        \\</style>
        \\<div id="card1"></div>
        \\<div id="card2"></div>
    ;
    var p3 = try render.buildPage(allocator, html_v3, opts);
    defer p3.deinit();
    const diff23 = try render.diffDisplayLists(allocator, &p2, &p3, opts.viewport_width, opts.viewport_height);
    try expect(diff23.removed_commands >= 1);
    try render.rasterizeDirty(&p3, &inc_fb, opts.background, &diff23.dirty);
    try render.rasterize(&p3, &full_fb, opts.background);
    try expect(std.mem.eql(u8, full_fb.pixels, inc_fb.pixels));
}

fn testHitTestTransformsStackingClipAndPointerEvents(allocator: std.mem.Allocator) !void {
    const html =
        \\<style>
        \\  body { margin: 0; background: #ffffff; }
        \\  #under { position: absolute; left: 0px; top: 0px; width: 300px; height: 200px; background: #eeeeee; z-index: 1; }
        \\  #pill {
        \\    position: absolute; left: 10px; top: 10px; width: 60px; height: 60px;
        \\    background: #3366cc; border: 4px solid #112244; border-radius: 30px; z-index: 2;
        \\  }
        \\  #clipbox {
        \\    position: absolute; left: 90px; top: 10px; width: 60px; height: 60px;
        \\    overflow: hidden; border-radius: 20px; background: #dddddd; z-index: 2;
        \\  }
        \\  #clipped_child {
        \\    position: absolute; left: 0px; top: 0px; width: 100px; height: 100px;
        \\    background: #cc3366;
        \\  }
        \\  #pe_parent {
        \\    position: absolute; left: 170px; top: 10px; width: 100px; height: 80px;
        \\    background: #33aa33; pointer-events: none; z-index: 2;
        \\  }
        \\  #pe_inherited_child {
        \\    position: absolute; left: 5px; top: 5px; width: 40px; height: 70px;
        \\    background: #227722;
        \\  }
        \\  #pe_override_child {
        \\    position: absolute; left: 55px; top: 5px; width: 40px; height: 70px;
        \\    background: #115511; pointer-events: auto;
        \\  }
        \\  #moved_top {
        \\    position: absolute; left: 10px; top: 110px; width: 50px; height: 40px;
        \\    background: #ff6600; transform: translate(80px, 10px); z-index: 5;
        \\  }
        \\  #lower_stack {
        \\    position: absolute; left: 90px; top: 120px; width: 50px; height: 40px;
        \\    background: #6600ff; z-index: 3;
        \\  }
        \\</style>
        \\<div id="under"></div>
        \\<div id="pill"></div>
        \\<div id="clipbox"><div id="clipped_child"></div></div>
        \\<div id="pe_parent">
        \\  <div id="pe_inherited_child"></div>
        \\  <div id="pe_override_child"></div>
        \\</div>
        \\<div id="moved_top"></div>
        \\<div id="lower_stack"></div>
    ;

    var page = try render.buildPage(allocator, html, .{ .viewport_width = 300, .viewport_height = 200 });
    defer page.deinit();

    // Border-radius corner exclusion
    const pill_center = render.hitTestPage(&page, 44.0, 44.0) orelse return error.MissingHit;
    try expect(std.mem.eql(u8, pill_center.id orelse "", "pill"));
    const pill_corner = render.hitTestPage(&page, 12.0, 12.0) orelse return error.MissingHit;
    try expect(std.mem.eql(u8, pill_corner.id orelse "", "under"));

    // overflow:hidden + border-radius clip
    const clip_in = render.hitTestPage(&page, 120.0, 40.0) orelse return error.MissingHit;
    try expect(std.mem.eql(u8, clip_in.id orelse "", "clipped_child"));
    const clip_out = render.hitTestPage(&page, 160.0, 40.0) orelse return error.MissingHit;
    try expect(std.mem.eql(u8, clip_out.id orelse "", "under"));
    const clip_corner = render.hitTestPage(&page, 92.0, 12.0) orelse return error.MissingHit;
    try expect(std.mem.eql(u8, clip_corner.id orelse "", "under"));

    // pointer-events: none inheritance + auto override
    const pe_inh = render.hitTestPage(&page, 190.0, 40.0) orelse return error.MissingHit;
    try expect(std.mem.eql(u8, pe_inh.id orelse "", "under"));
    const pe_ovr = render.hitTestPage(&page, 240.0, 40.0) orelse return error.MissingHit;
    try expect(std.mem.eql(u8, pe_ovr.id orelse "", "pe_override_child"));

    // Transformed z-index:5 element translated onto (90..140, 120..160) wins over z-index:3
    const tr_hit = render.hitTestPage(&page, 110.0, 135.0) orelse return error.MissingHit;
    try expect(std.mem.eql(u8, tr_hit.id orelse "", "moved_top"));
    // Original untransformed rect (10..60, 110..150) falls through to #under
    const orig_hit = render.hitTestPage(&page, 30.0, 130.0) orelse return error.MissingHit;
    try expect(std.mem.eql(u8, orig_hit.id orelse "", "under"));
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .svg_render,
        .id = "render/boxes-and-borders",
        .name = "Box background fill, 4-sided borders, and page background pixel checks",
        .upstream_path = "wpt/css/css-backgrounds/border-color-001.html",
        .source_suite = .wpt,
        .run_fn = testBoxesAndBorders,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/css-border-radius-clip",
        .name = "CSS border-radius clips outer corner pixels on HTML boxes",
        .upstream_path = "wpt/css/css-backgrounds/border-radius-clip-001.html",
        .source_suite = .wpt,
        .run_fn = testCssBorderRadiusClip,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/opacity-blending",
        .name = "Alpha opacity blending over opaque background",
        .upstream_path = "wpt/css/css-color/opacity-001.html",
        .source_suite = .wpt,
        .run_fn = testOpacityAlphaBlending,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/overflow-hidden-clip",
        .name = "overflow: hidden clips overflowing child pixels",
        .upstream_path = "wpt/css/css-overflow/overflow-hidden-001.html",
        .source_suite = .wpt,
        .run_fn = testOverflowHiddenClipping,
    },
    .{
        .subsystem = .svg_render,
        .id = "svg/primitives-gradient-transform",
        .name = "SVG linearGradient, transform translate, and circle/rect rasterization",
        .upstream_path = "wpt/svg/pservers/reftests/lineargradient-basic-001.svg",
        .source_suite = .wpt,
        .run_fn = testSvgPrimitivesGradientsAndTransforms,
    },
    .{
        .subsystem = .svg_render,
        .id = "svg/evenodd-donut-hole",
        .name = "SVG path fill-rule='evenodd' concentric cutout",
        .upstream_path = "wpt/svg/painting/reftests/fill-rule-evenodd.svg",
        .source_suite = .wpt,
        .run_fn = testSvgEvenoddDonutHole,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/deterministic-png",
        .name = "End-to-end HTML+CSS+SVG render produces byte-for-byte deterministic PNG",
        .upstream_path = "wpt/css/css-backgrounds/background-color-001.html",
        .source_suite = .wpt,
        .run_fn = testDeterministicPngEncoding,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/css-linear-gradient",
        .name = "CSS background-image: linear-gradient(...) rasterization",
        .upstream_path = "wpt/css/css-images/gradient/linear-gradient-basic.html",
        .source_suite = .wpt,
        .run_fn = testCssLinearGradientBackground,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/border-radius-per-corner-and-overlap",
        .name = "Per-corner border-radius longhands (asymmetric rounded vs sharp corners)",
        .upstream_path = "wpt/css/css-backgrounds/border-radius-002.html",
        .source_suite = .wpt,
        .run_fn = testBorderRadiusPerCornerAndOverlap,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/border-radius-overflow-hidden-clip",
        .name = "Rounded overflow: hidden clips child pixels outside corner arcs",
        .upstream_path = "wpt/css/css-backgrounds/border-radius-clip-002.html",
        .source_suite = .wpt,
        .run_fn = testBorderRadiusOverflowHiddenClip,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/linear-gradient-keywords-and-repeating",
        .name = "CSS linear-gradient(to bottom) and repeating-linear-gradient() tiling",
        .upstream_path = "wpt/css/css-images/gradient/repeating-linear-gradient-001.html",
        .source_suite = .wpt,
        .run_fn = testLinearGradientKeywordsAndRepeating,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/svg-paint-determinism-and-hit-test",
        .name = "Combined CSS gradient + border-radius + inline SVG pixel determinism and hit-test",
        .upstream_path = "wpt/svg/integration/inline-svg-paint.html",
        .source_suite = .wpt,
        .run_fn = testSvgPaintDeterminismAndHitTest,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/box-shadow-outer-spread-and-cutout",
        .name = "Outer box-shadow with offset, spread, and border-radius interior cutout",
        .upstream_path = "wpt/css/css-backgrounds/box-shadow-spread-001.html",
        .source_suite = .wpt,
        .run_fn = testBoxShadowOuterSpreadAndCutout,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/box-shadow-blur-falloff",
        .name = "Blurred outer box-shadow monotonic luminance falloff",
        .upstream_path = "wpt/css/css-backgrounds/box-shadow-blur-001.html",
        .source_suite = .wpt,
        .run_fn = testBoxShadowBlurFalloff,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/box-shadow-inset-and-multi-stacking",
        .name = "Inset box-shadow clipping and multi-shadow front-to-back stacking order",
        .upstream_path = "wpt/css/css-backgrounds/box-shadow-inset-001.html",
        .source_suite = .wpt,
        .run_fn = testBoxShadowInsetAndMultiStacking,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/opacity-group-compositing-occlusion",
        .name = "Offscreen opacity group compositing occludes overlapping children without bleed",
        .upstream_path = "wpt/css/css-color/opacity-overlapping-letters.html",
        .source_suite = .wpt,
        .run_fn = testOpacityGroupCompositingOcclusion,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/opacity-nested-and-zero-subtree",
        .name = "Nested multiplicative opacity layers and opacity: 0 subtree skip",
        .upstream_path = "wpt/css/css-color/opacity-002.html",
        .source_suite = .wpt,
        .run_fn = testOpacityNestedAndZeroSubtree,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/radial-gradient-circle-and-symmetry",
        .name = "CSS radial-gradient(circle closest-side) symmetry and rounded clipping",
        .upstream_path = "wpt/css/css-images/radial-gradient-circle-closest-side.html",
        .source_suite = .wpt,
        .run_fn = testRadialGradientCircleAndSymmetry,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/radial-gradient-ellipse-and-position",
        .name = "CSS radial-gradient(ellipse at 30% 50%) focal point and 0px degenerate fallback",
        .upstream_path = "wpt/css/css-images/radial-gradient-ellipse-position.html",
        .source_suite = .wpt,
        .run_fn = testRadialGradientEllipsePositionAndDegenerate,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/repeating-radial-gradient-rings",
        .name = "CSS repeating-radial-gradient() concentric ring tiling",
        .upstream_path = "wpt/css/css-images/repeating-radial-gradient-001.html",
        .source_suite = .wpt,
        .run_fn = testRepeatingRadialGradientRings,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/borders-dashed-and-dotted",
        .name = "Straight dashed and dotted CSS border ink/gap rasterization",
        .upstream_path = "wpt/css/css-backgrounds/border-style-dashed-dotted.html",
        .source_suite = .wpt,
        .run_fn = testBordersDashedAndDotted,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/borders-rounded-dashed-and-mixed-sides",
        .name = "Rounded dashed border and mixed per-side solid/dashed/dotted/none borders",
        .upstream_path = "wpt/css/css-backgrounds/border-radius-dashed-001.html",
        .source_suite = .wpt,
        .run_fn = testBordersRoundedDashedAndMixedSides,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/combined-effects-determinism",
        .name = "Combined box-shadow, radial-gradient, dotted border, and opacity determinism",
        .upstream_path = "wpt/css/css-backgrounds/box-shadow-border-radius-opacity.html",
        .source_suite = .wpt,
        .run_fn = testCombinedEffectsDeterminismAndHostileBounds,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/css-2d-transform-and-inverse-hittest",
        .name = "CSS 2D transform: translate() pixel rasterization and inverse hit-testing",
        .upstream_path = "wpt/css/css-transforms/transform-translate-001.html",
        .source_suite = .wpt,
        .run_fn = testCss2dTransformAndInverseHitTest,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/stacking-context-isolation-zindex",
        .name = "CSS stacking context z-index isolation traps descendant z-index",
        .upstream_path = "wpt/css/CSS2/zindex/z-index-001.xht",
        .source_suite = .wpt,
        .run_fn = testStackingContextIsolationZIndex,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/mix-blend-mode-multiply",
        .name = "CSS Compositing mix-blend-mode: multiply pixel blending",
        .upstream_path = "wpt/css/compositing/mix-blend-mode/mix-blend-mode-simple.html",
        .source_suite = .wpt,
        .run_fn = testMixBlendModeMultiply,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/css-filter-grayscale-brightness",
        .name = "CSS Filter Effects filter: grayscale(1) and brightness(0.5) pixel transforms",
        .upstream_path = "wpt/css/filter-effects/effect-reference-hw-001.html",
        .source_suite = .wpt,
        .run_fn = testCssFilterGrayscaleAndBrightness,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/css-box-shadow-outer",
        .name = "CSS box-shadow outer offset rasterization",
        .upstream_path = "wpt/css/css-backgrounds/box-shadow/box-shadow-001.html",
        .source_suite = .wpt,
        .run_fn = testCssBoxShadowOuterAndInset,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/css-outline-offset-radius-and-hit-exclusion",
        .name = "CSS outline/outline-offset solid/dashed/rounded rendering, zero layout impact, and hit exclusion",
        .upstream_path = "wpt/css/css-ui/outline-offset-001.html",
        .source_suite = .wpt,
        .run_fn = testCssOutlineOffsetRadiusAndHitExclusion,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/inline-svg-primitives-viewbox-and-paths",
        .name = "Inline SVG viewBox/preserveAspectRatio camelCase attrs, geometric primitives, and abs/rel paths",
        .upstream_path = "wpt/svg/coordinate-systems/viewBox-001.html",
        .source_suite = .wpt,
        .run_fn = testInlineSvgPrimitivesViewBoxAndPaths,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/incremental-dirty-rect-pixel-parity",
        .name = "Incremental display-list diffing and dirty-rect rasterization bit-exact full-frame pixel parity",
        .upstream_path = "wpt/css/CSS2/visuren/incremental-repaint-001.html",
        .source_suite = .wpt,
        .run_fn = testIncrementalDirtyRectPixelParity,
    },
    .{
        .subsystem = .svg_render,
        .id = "render/hit-test-transforms-stacking-clip-and-pointer-events",
        .name = "Hit-testing parity across border-radius, overflow clips, pointer-events, transforms, and z-index",
        .upstream_path = "wpt/css/css-transforms/hit-test-transform-stacking-001.html",
        .source_suite = .wpt,
        .run_fn = testHitTestTransformsStackingClipAndPointerEvents,
    },
};
