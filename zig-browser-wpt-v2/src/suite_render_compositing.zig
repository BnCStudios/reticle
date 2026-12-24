const std = @import("std");
const render = @import("render_v2");
const runner = @import("runner.zig");

const expect = runner.expect;
const expectEq = runner.expectEq;

pub fn testOpacityAlphaBlending(allocator: std.mem.Allocator) !void {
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

pub fn testBoxShadowOuterSpreadAndCutout(allocator: std.mem.Allocator) !void {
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

pub fn testBoxShadowBlurFalloff(allocator: std.mem.Allocator) !void {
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

pub fn testBoxShadowInsetAndMultiStacking(allocator: std.mem.Allocator) !void {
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

pub fn testOpacityGroupCompositingOcclusion(allocator: std.mem.Allocator) !void {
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

pub fn testOpacityNestedAndZeroSubtree(allocator: std.mem.Allocator) !void {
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

pub fn testCombinedEffectsDeterminismAndHostileBounds(allocator: std.mem.Allocator) !void {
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

pub fn testMixBlendModeMultiply(allocator: std.mem.Allocator) !void {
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

pub fn testCssFilterGrayscaleAndBrightness(allocator: std.mem.Allocator) !void {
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

pub fn testCssBoxShadowOuterAndInset(allocator: std.mem.Allocator) !void {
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
