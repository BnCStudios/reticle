const std = @import("std");
const render = @import("render_v2");
const runner = @import("runner.zig");

const expect = runner.expect;
const expectEq = runner.expectEq;

pub fn testCssLinearGradientBackground(allocator: std.mem.Allocator) !void {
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

pub fn testLinearGradientKeywordsAndRepeating(allocator: std.mem.Allocator) !void {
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

pub fn testRadialGradientCircleAndSymmetry(allocator: std.mem.Allocator) !void {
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

pub fn testRadialGradientEllipsePositionAndDegenerate(allocator: std.mem.Allocator) !void {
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

pub fn testRepeatingRadialGradientRings(allocator: std.mem.Allocator) !void {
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
