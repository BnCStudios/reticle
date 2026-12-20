const std = @import("std");
const testing = std.testing;
const render = @import("render_v2");
const layout_v2 = @import("layout_v2");

fn approxColor(actual: layout_v2.Color, r: u8, g: u8, b: u8, tol: i16) bool {
    const dr = @abs(@as(i16, actual.r) - @as(i16, r));
    const dg = @abs(@as(i16, actual.g) - @as(i16, g));
    const db = @abs(@as(i16, actual.b) - @as(i16, b));
    return dr <= tol and dg <= tol and db <= tol;
}

test "track-bb: CSS outline renders outside border box with offset, radius, dashed/dotted, and zero layout impact" {
    const allocator = testing.allocator;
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

    // Layout dimensions of #box must remain 80x60 at (40, 40) despite outline.
    const box_id = rendered.page.findLayoutNodeById("box").?;
    const br = rendered.page.tree.nodes.items[box_id].geom.border;
    try testing.expectApproxEqAbs(@as(f32, 40.0), br.x, 0.5);
    try testing.expectApproxEqAbs(@as(f32, 40.0), br.y, 0.5);
    try testing.expectApproxEqAbs(@as(f32, 80.0), br.w, 0.5);
    try testing.expectApproxEqAbs(@as(f32, 60.0), br.h, 0.5);

    // Inside #box is blue.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(80, 70), 0, 0, 255, 2));
    // Gap between border (y=40) and outline (y=34) is white background.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(80, 37), 255, 255, 255, 2));
    // Outline band (y in [30, 34)) is red.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(80, 32), 255, 0, 0, 4));
    // Outside outline (y=28) is white.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(80, 28), 255, 255, 255, 2));

    // Outline must NOT participate in hit-testing: (80, 32) hits body, not #box.
    const hit_on_outline = render.hitTestPage(&rendered.page, 80.0, 32.0);
    try testing.expect(hit_on_outline != null);
    try testing.expect(!std.mem.eql(u8, hit_on_outline.?.id orelse "", "box"));
    // Inside #box still hits #box.
    const hit_inside = render.hitTestPage(&rendered.page, 80.0, 70.0);
    try testing.expect(hit_inside != null);
    try testing.expectEqualStrings("box", hit_inside.?.id.?);

    // #rounded: top-middle of outline (x=190, y=34) is magenta; far outer corner (x=154, y=34) is white due to rounded corner.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(190, 34), 255, 0, 255, 8));
    try testing.expect(approxColor(rendered.framebuffer.getPixel(154, 34), 255, 255, 255, 8));

    // #dashed: along top outline edge (y=126, x in [40..140]), must have both green dashes and white gaps.
    var green_px: usize = 0;
    var white_px: usize = 0;
    var x: u32 = 42;
    while (x < 138) : (x += 1) {
        const c = rendered.framebuffer.getPixel(x, 126);
        if (c.g > 100 and c.r < 60) green_px += 1;
        if (c.r > 240 and c.g > 240 and c.b > 240) white_px += 1;
    }
    try testing.expect(green_px > 10);
    try testing.expect(white_px > 10);

    // #nonebox: outline-style: none suppresses outline.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(180, 127), 255, 255, 255, 2));
}

test "track-bb: inline SVG viewBox and all geometric primitives + path commands (abs and rel)" {
    const allocator = testing.allocator;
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

    // viewBox 0..100 maps 2x to 0..200.
    // <rect> (5..25, 5..25) -> (10..50, 10..50): center (30, 30) is red.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(30, 30), 255, 0, 0, 4));
    // <circle> cx=45, cy=15 -> (90, 30) is green.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(90, 30), 0, 255, 0, 4));
    // <ellipse> cx=80, cy=15 -> (160, 30) is blue.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(160, 30), 0, 0, 255, 4));
    // <line> y=40 -> y=80 is magenta.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(100, 80), 255, 0, 255, 8));
    // <polyline> horizontal segment at y=55 -> y=110, x=35 is teal.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(35, 110), 0, 170, 170, 10));
    // <polygon> triangle centroid (60, 56) -> (120, 112) is orange.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(120, 112), 255, 170, 0, 8));
    // Absolute <path> M/L/H/V/Z interior (20, 88) -> (40, 176) is purple.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(40, 176), 136, 0, 255, 8));
    // Relative <path> m/l/h/v/c/z interior (58, 88) -> (116, 176) is sky blue.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(116, 176), 0, 136, 255, 8));
    // Quadratic <path> M/Q/L/Z interior (85, 88) -> (170, 176) is forest green.
    try testing.expect(approxColor(rendered.framebuffer.getPixel(170, 176), 34, 136, 34, 8));
}

test "track-bb: hostile inline SVG and degenerate CSS transform budgets fail safely with zero leaks" {
    const allocator = testing.allocator;

    // 1. Degenerate viewBox + <use> cycle + singular CSS transforms.
    const hostile_html =
        \\<style>
        \\  .zero { transform: scale(0, 0); width: 50px; height: 50px; background: #ff0000; }
        \\  .singular { transform: matrix(0, 0, 0, 0, 10, 10); width: 50px; height: 50px; background: #00ff00; }
        \\</style>
        \\<div class="zero"></div>
        \\<div class="singular"></div>
        \\<svg width="100" height="100" viewBox="0 0 999999999 999999999">
        \\  <rect x="0" y="0" width="10" height="10" fill="#ff0000" />
        \\</svg>
        \\<svg width="100" height="100" viewBox="0 0 -10 0">
        \\  <circle cx="5" cy="5" r="5" fill="#00ff00" />
        \\</svg>
        \\<svg width="100" height="100" viewBox="0 0 100 100">
        \\  <defs>
        \\    <g id="a"><use href="#b" /></g>
        \\    <g id="b"><use href="#a" /></g>
        \\  </defs>
        \\  <use href="#a" />
        \\</svg>
    ;

    var rendered = try render.renderPage(allocator, hostile_html, .{ .viewport_width = 128, .viewport_height = 128 });
    defer rendered.deinit();

    // Singular transforms must not hit-test.
    const hit_zero = render.hitTestPage(&rendered.page, 10.0, 10.0);
    if (hit_zero) |h| {
        try testing.expect(!std.mem.eql(u8, h.tag, "div"));
    }

    // 2. Hostile path with huge segment count exceeding budget.
    var path_html: std.ArrayList(u8) = .empty;
    defer path_html.deinit(allocator);
    try path_html.appendSlice(allocator, "<svg width=\"64\" height=\"64\" viewBox=\"0 0 64 64\"><path d=\"M 0 0");
    var i: usize = 0;
    while (i < 4000) : (i += 1) {
        try path_html.appendSlice(allocator, " C 10 20 30 40 50 60");
    }
    try path_html.appendSlice(allocator, "\" fill=\"#ff0000\"/></svg>");

    var rendered2 = try render.renderPage(allocator, path_html.items, .{ .viewport_width = 64, .viewport_height = 64 });
    defer rendered2.deinit();
}

test "track-bb: incremental paint diffing and rasterizeDirty match full rasterize bit-for-bit" {
    const allocator = testing.allocator;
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

    // 1. Identical frames -> zero dirty rects.
    var p1 = try render.buildPage(allocator, html_v1, opts);
    defer p1.deinit();
    var p1_copy = try render.buildPage(allocator, html_v1, opts);
    defer p1_copy.deinit();

    const same_diff = try render.diffDisplayLists(allocator, &p1, &p1_copy, opts.viewport_width, opts.viewport_height);
    try testing.expect(!same_diff.hasChanges());
    try testing.expect(same_diff.dirty.isEmpty());

    // Render v1 into our incremental framebuffer.
    var inc_fb = try render.Framebuffer.init(allocator, opts.viewport_width, opts.viewport_height);
    defer inc_fb.deinit();
    try render.rasterize(&p1, &inc_fb, opts.background);

    // 2. Mutate #card2 color + add outline + move #card3.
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
    try testing.expect(diff12.hasChanges());
    try testing.expect(!diff12.dirty.isEmpty());
    // Must stay localized (not full repaint).
    try testing.expect(!diff12.dirty.full_repaint);
    try testing.expect(diff12.dirty.totalArea() < @as(u64, opts.viewport_width) * @as(u64, opts.viewport_height) / 2);

    // Incrementally repaint only dirty rects onto inc_fb.
    try render.rasterizeDirty(&p2, &inc_fb, opts.background, &diff12.dirty);

    // Full reference rasterize of v2 must be bit-exact with inc_fb!
    var full_fb = try render.Framebuffer.init(allocator, opts.viewport_width, opts.viewport_height);
    defer full_fb.deinit();
    try render.rasterize(&p2, &full_fb, opts.background);

    try testing.expectEqualSlices(u8, full_fb.pixels, inc_fb.pixels);

    // 3. Remove #card3 and verify bit-exact erasure.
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
    try testing.expect(diff23.removed_commands >= 1);
    try render.rasterizeDirty(&p3, &inc_fb, opts.background, &diff23.dirty);

    try render.rasterize(&p3, &full_fb, opts.background);
    try testing.expectEqualSlices(u8, full_fb.pixels, inc_fb.pixels);
}

test "track-bb: DirtyRegion coalesces >16 disjoint rects deterministically" {
    var reg: render.DirtyRegion = .{};
    const vp = render.DirtyRect.full(500, 500);
    var i: i32 = 0;
    while (i < 24) : (i += 1) {
        const x = i * 20;
        reg.addRect(.{ .x0 = x, .y0 = 10, .x1 = x + 10, .y1 = 20 }, vp);
    }
    try testing.expect(reg.len <= render.diff.max_dirty_rects);
    try testing.expect(reg.len > 0);
    // Every original rect must be covered by the bounding union.
    const b = reg.boundingRect();
    try testing.expectEqual(@as(i32, 0), b.x0);
    try testing.expectEqual(@as(i32, 470), b.x1);
    // All resulting rects must be pairwise disjoint.
    for (reg.slice(), 0..) |r1, a| {
        for (reg.slice()[a + 1 ..]) |r2| {
            try testing.expect(!r1.intersectsOrTouches(r2));
        }
    }
}

test "track-bb: hit-test parity across border-radius corners, overflow:hidden clips, and pointer-events inheritance" {
    const allocator = testing.allocator;
    const html =
        \\<style>
        \\  body { margin: 0; background: #ffffff; }
        \\  #under { position: absolute; left: 0px; top: 0px; width: 300px; height: 200px; background: #eeeeee; }
        \\  #pill {
        \\    position: absolute; left: 10px; top: 10px; width: 60px; height: 60px;
        \\    background: #3366cc; border: 4px solid #112244; border-radius: 30px;
        \\  }
        \\  #clipbox {
        \\    position: absolute; left: 90px; top: 10px; width: 60px; height: 60px;
        \\    overflow: hidden; border-radius: 20px; background: #dddddd;
        \\  }
        \\  #clipped_child {
        \\    position: absolute; left: 0px; top: 0px; width: 100px; height: 100px;
        \\    background: #cc3366;
        \\  }
        \\  #pe_parent {
        \\    position: absolute; left: 170px; top: 10px; width: 100px; height: 80px;
        \\    background: #33aa33; pointer-events: none;
        \\  }
        \\  #pe_inherited_child {
        \\    position: absolute; left: 5px; top: 5px; width: 40px; height: 70px;
        \\    background: #227722;
        \\  }
        \\  #pe_override_child {
        \\    position: absolute; left: 55px; top: 5px; width: 40px; height: 70px;
        \\    background: #115511; pointer-events: auto;
        \\  }
        \\</style>
        \\<div id="under"></div>
        \\<div id="pill"></div>
        \\<div id="clipbox"><div id="clipped_child"></div></div>
        \\<div id="pe_parent">
        \\  <div id="pe_inherited_child"></div>
        \\  <div id="pe_override_child"></div>
        \\</div>
    ;

    var page = try render.buildPage(allocator, html, .{ .viewport_width = 300, .viewport_height = 200 });
    defer page.deinit();

    // 1. Border-radius on bordered box (#pill at 10..78, 10..78):
    // Center hits #pill.
    const pill_center = render.hitTestPage(&page, 44.0, 44.0).?;
    try testing.expectEqualStrings("pill", pill_center.id.?);
    // Top-left corner (12, 12) is outside the 30px radius curve -> must hit #under, NOT #pill!
    const pill_corner = render.hitTestPage(&page, 12.0, 12.0).?;
    try testing.expectEqualStrings("under", pill_corner.id.?);

    // 2. overflow: hidden + border-radius clip (#clipbox at 90..150, 10..70):
    // Inside clip center hits #clipped_child.
    const clip_in = render.hitTestPage(&page, 120.0, 40.0).?;
    try testing.expectEqualStrings("clipped_child", clip_in.id.?);
    // Outside clip right edge (160, 40) hits #under, not #clipped_child.
    const clip_out = render.hitTestPage(&page, 160.0, 40.0).?;
    try testing.expectEqualStrings("under", clip_out.id.?);
    // Outside rounded corner of #clipbox (92, 12) hits #under, not #clipped_child.
    const clip_corner = render.hitTestPage(&page, 92.0, 12.0).?;
    try testing.expectEqualStrings("under", clip_corner.id.?);

    // 3. pointer-events: none + inheritance + child pointer-events: auto override:
    // #pe_inherited_child inherits pointer-events: none -> click passes through to #under!
    const pe_inh = render.hitTestPage(&page, 190.0, 40.0).?;
    try testing.expectEqualStrings("under", pe_inh.id.?);
    // #pe_override_child sets pointer-events: auto -> click hits #pe_override_child!
    const pe_ovr = render.hitTestPage(&page, 240.0, 40.0).?;
    try testing.expectEqualStrings("pe_override_child", pe_ovr.id.?);
}

test "track-bb: FailingAllocator OOM sweep across outline, gradients, shadows, SVG, and incremental diff" {
    const html_a =
        \\<style>
        \\  body { margin: 0; background: #ffffff; }
        \\  #a { width: 40px; height: 30px; background: linear-gradient(90deg, #ff0000, #0000ff); border-radius: 6px; outline: 2px solid #000000; outline-offset: 2px; box-shadow: 1px 1px 2px rgba(0,0,0,0.3); opacity: 0.8; }
        \\</style>
        \\<div id="a"></div>
        \\<svg width="24" height="24" viewBox="0 0 24 24"><circle cx="12" cy="12" r="8" fill="#00aa00"/></svg>
    ;
    const html_b =
        \\<style>
        \\  body { margin: 0; background: #ffffff; }
        \\  #a { width: 40px; height: 30px; background: radial-gradient(circle, #00ff00, #0000ff); border-radius: 6px; outline: 2px dashed #ff0000; outline-offset: 3px; opacity: 0.9; }
        \\</style>
        \\<div id="a"></div>
        \\<svg width="24" height="24" viewBox="0 0 24 24"><rect x="4" y="4" width="16" height="16" fill="#ffaa00"/></svg>
    ;

    const OomCtx = struct {
        a: []const u8,
        b: []const u8,

        fn run(allocator: std.mem.Allocator, ctx: @This()) !void {
            const opts: render.RenderOptions = .{ .viewport_width = 64, .viewport_height = 64 };
            var pa = try render.buildPage(allocator, ctx.a, opts);
            defer pa.deinit();
            var pb = try render.buildPage(allocator, ctx.b, opts);
            defer pb.deinit();

            var fb = try render.Framebuffer.init(allocator, opts.viewport_width, opts.viewport_height);
            defer fb.deinit();
            try render.rasterize(&pa, &fb, opts.background);

            const d = try render.diffDisplayLists(allocator, &pa, &pb, opts.viewport_width, opts.viewport_height);
            try render.rasterizeDirty(&pb, &fb, opts.background, &d.dirty);
        }
    };

    try testing.checkAllAllocationFailures(testing.allocator, OomCtx.run, .{OomCtx{ .a = html_a, .b = html_b }});
}
