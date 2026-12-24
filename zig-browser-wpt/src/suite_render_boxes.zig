const std = @import("std");
const render = @import("render");
const runner = @import("runner.zig");

const expectEq = runner.expectEq;
const expect = runner.expect;

pub fn testBoxesAndBorders(allocator: std.mem.Allocator) !void {
    const src =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #card {
        \\    margin-top: 10px; margin-left: 10px;
        \\    width: 80px; height: 60px;
        \\    background-color: #2563eb;
        \\    border-color: #ef4444; border-style: solid;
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

pub fn testCssBorderRadiusClip(allocator: std.mem.Allocator) !void {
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

pub fn testOverflowHiddenClipping(allocator: std.mem.Allocator) !void {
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

pub fn testBorderRadiusPerCornerAndOverlap(allocator: std.mem.Allocator) !void {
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

pub fn testBorderRadiusOverflowHiddenClip(allocator: std.mem.Allocator) !void {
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

pub fn testBordersDashedAndDotted(allocator: std.mem.Allocator) !void {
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

pub fn testBordersRoundedDashedAndMixedSides(allocator: std.mem.Allocator) !void {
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

pub fn approxPixel(actual: anytype, r: u8, g: u8, b: u8, tol: i16) bool {
    const dr = @abs(@as(i16, actual.r) - @as(i16, r));
    const dg = @abs(@as(i16, actual.g) - @as(i16, g));
    const db = @abs(@as(i16, actual.b) - @as(i16, b));
    return dr <= tol and dg <= tol and db <= tol;
}

pub fn testCssOutlineOffsetRadiusAndHitExclusion(allocator: std.mem.Allocator) !void {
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
