const std = @import("std");
const svg = @import("svg_v1");
const render = @import("render_v2");
const runner = @import("runner.zig");
const suite_render_boxes = @import("suite_render_boxes.zig");

const expect = runner.expect;
const expectEq = runner.expectEq;
const approxPixel = suite_render_boxes.approxPixel;

pub fn testSvgPrimitivesGradientsAndTransforms(allocator: std.mem.Allocator) !void {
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

pub fn testSvgEvenoddDonutHole(allocator: std.mem.Allocator) !void {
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

pub fn testSvgPaintDeterminismAndHitTest(allocator: std.mem.Allocator) !void {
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

pub fn testInlineSvgPrimitivesViewBoxAndPaths(allocator: std.mem.Allocator) !void {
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
