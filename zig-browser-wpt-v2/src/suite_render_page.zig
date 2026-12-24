const std = @import("std");
const render = @import("render_v2");
const runner = @import("runner.zig");

const expect = runner.expect;
const expectEq = runner.expectEq;

pub fn testDeterministicPngEncoding(allocator: std.mem.Allocator) !void {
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

pub fn testCss2dTransformAndInverseHitTest(allocator: std.mem.Allocator) !void {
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

pub fn testStackingContextIsolationZIndex(allocator: std.mem.Allocator) !void {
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

pub fn testIncrementalDirtyRectPixelParity(allocator: std.mem.Allocator) !void {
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

pub fn testHitTestTransformsStackingClipAndPointerEvents(allocator: std.mem.Allocator) !void {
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
