const std = @import("std");
const render = @import("render_v2");
const layout_v2 = @import("layout_v2");

test "opacity offscreen group compositing: Porter-Duff source-over occlusion, nesting, and zero skip" {
    const allocator = std.testing.allocator;

    // Overlapping opaque red + opaque blue children inside an `opacity: 0.5` parent.
    // True group compositing renders blue completely over red in an offscreen premultiplied
    // layer, then composites once at 0.5 over white -> (128, 128, 255), with NO red bleed.
    const group_html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #group { position: relative; width: 60px; height: 60px; opacity: 0.5; }
        \\  #red { position: absolute; top: 0px; left: 0px; width: 40px; height: 40px; background-color: #ff0000; }
        \\  #blue { position: absolute; top: 10px; left: 10px; width: 40px; height: 40px; background-color: #0000ff; }
        \\  #outer { width: 40px; height: 20px; opacity: 0.5; }
        \\  #inner { width: 40px; height: 20px; background-color: #000000; opacity: 0.5; }
        \\  #hidden { width: 40px; height: 20px; background-color: #ff0000; opacity: 0; }
        \\</style></head><body>
        \\  <div id="group"><div id="red"></div><div id="blue"></div></div>
        \\  <div id="outer"><div id="inner"></div></div>
        \\  <div id="hidden"></div>
        \\</body></html>
    ;
    var rendered = try render.renderPage(allocator, group_html, .{
        .viewport_width = 80,
        .viewport_height = 120,
        .background = layout_v2.Color.white,
    });
    defer rendered.deinit();

    // Non-overlapping red region (5, 5): 50% red over white -> (255, 128, 128).
    const red_only = rendered.framebuffer.getPixel(5, 5);
    try std.testing.expectEqual(@as(u8, 255), red_only.r);
    try std.testing.expect(red_only.g >= 125 and red_only.g <= 130);
    try std.testing.expect(red_only.b >= 125 and red_only.b <= 130);

    // Overlapping region (20, 20): MUST be 50% pure blue over white -> (128, 128, 255), r == g!
    const overlap = rendered.framebuffer.getPixel(20, 20);
    try std.testing.expect(overlap.r >= 125 and overlap.r <= 130);
    try std.testing.expect(overlap.g >= 125 and overlap.g <= 130);
    try std.testing.expectEqual(@as(u8, 255), overlap.b);

    // Nested opacity 0.5 * 0.5 = 0.25 black over white -> ~191 gray.
    const nested = rendered.framebuffer.getPixel(20, 70);
    try std.testing.expect(nested.r >= 188 and nested.r <= 194);
    try std.testing.expectEqual(nested.r, nested.g);
    try std.testing.expectEqual(nested.g, nested.b);

    // opacity: 0 subtree leaves white untouched.
    const zero_op = rendered.framebuffer.getPixel(20, 90);
    try std.testing.expectEqual(@as(u8, 255), zero_op.r);
    try std.testing.expectEqual(@as(u8, 255), zero_op.g);
    try std.testing.expectEqual(@as(u8, 255), zero_op.b);
}

test "Track AQ: stacking contexts, 7-phase z-index paint order, isolation trapping, and hit-test paint order" {
    const allocator = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; position: relative; }
        \\  /* Overlap region 1: (10..50, 10..50) - negative z-index behind normal block, positive z-index on top */
        \\  #neg { position: absolute; left: 10px; top: 10px; width: 40px; height: 40px; background-color: #ff0000; z-index: -1; }
        \\  #pos { position: absolute; left: 20px; top: 20px; width: 20px; height: 20px; background-color: #0000ff; z-index: 5; }
        \\  #blk { margin-left: 15px; margin-top: 15px; width: 30px; height: 30px; background-color: #00ff00; }
        \\  /* Overlap region 2: (80..120, 10..50) - isolation: isolate traps child z-index: 999 beneath sibling z-index: 2 */
        \\  #iso-parent { position: absolute; left: 80px; top: 10px; width: 40px; height: 40px; isolation: isolate; z-index: 1; }
        \\  #trapped { position: absolute; left: 0px; top: 0px; width: 40px; height: 40px; background-color: #ff0000; z-index: 999; }
        \\  #sibling-top { position: absolute; left: 80px; top: 10px; width: 40px; height: 40px; background-color: #0000ff; z-index: 2; }
        \\</style></head><body>
        \\  <div id="pos"></div>
        \\  <div id="blk"></div>
        \\  <div id="neg"></div>
        \\  <div id="iso-parent"><div id="trapped"></div></div>
        \\  <div id="sibling-top"></div>
        \\</body></html>
    ;

    var rendered = try render.renderPage(allocator, html, .{ .viewport_width = 160, .viewport_height = 80 });
    defer rendered.deinit();

    // At (12, 12): only #neg (red) is present (above body background, below #blk).
    const p_neg = rendered.framebuffer.getPixel(12, 12);
    try std.testing.expectEqual(@as(u8, 255), p_neg.r);
    try std.testing.expectEqual(@as(u8, 0), p_neg.g);

    // At (17, 17): #blk (green) paints above #neg (red) even though #neg appears later in DOM.
    const p_blk = rendered.framebuffer.getPixel(17, 17);
    try std.testing.expectEqual(@as(u8, 0), p_blk.r);
    try std.testing.expectEqual(@as(u8, 255), p_blk.g);

    // At (25, 25): #pos (blue, z-index 5) paints above #blk (green) even though #pos appears earlier in DOM.
    const p_pos = rendered.framebuffer.getPixel(25, 25);
    try std.testing.expectEqual(@as(u8, 0), p_pos.g);
    try std.testing.expectEqual(@as(u8, 255), p_pos.b);

    // Hit-test at (25, 25) must return #pos (topmost painted), and at (17, 17) must return #blk.
    const h_pos = render.hitTestPage(&rendered.page, 25.0, 25.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("pos", h_pos.id.?);
    const h_blk = render.hitTestPage(&rendered.page, 17.0, 17.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("blk", h_blk.id.?);

    // Isolation trapping: #sibling-top (blue, z=2) must paint over #trapped (red, z=999 inside z=1 isolated context).
    const p_iso = rendered.framebuffer.getPixel(100, 30);
    try std.testing.expectEqual(@as(u8, 0), p_iso.r);
    try std.testing.expectEqual(@as(u8, 255), p_iso.b);
    const h_iso = render.hitTestPage(&rendered.page, 100.0, 30.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("sibling-top", h_iso.id.?);
}

test "Track AQ: mix-blend-mode (multiply, screen, overlay, darken, lighten) and isolation: isolate" {
    const allocator = std.testing.allocator;

    // Backdrop: #80c040 (R=128, G=192, B=64). Source: #8040c0 (R=128, G=64, B=192).
    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #80c040; position: relative; }
        \\  .b { position: absolute; top: 10px; width: 20px; height: 20px; background-color: #8040c0; }
        \\  #mul { left: 10px; mix-blend-mode: multiply; }
        \\  #scr { left: 40px; mix-blend-mode: screen; }
        \\  #ovl { left: 70px; mix-blend-mode: overlay; }
        \\  #drk { left: 100px; mix-blend-mode: darken; }
        \\  #lgt { left: 130px; mix-blend-mode: lighten; }
        \\  #iso { position: absolute; left: 160px; top: 10px; width: 20px; height: 20px; isolation: isolate; }
        \\  #iso-child { width: 20px; height: 20px; background-color: #8040c0; mix-blend-mode: multiply; }
        \\</style></head><body>
        \\  <div id="mul" class="b"></div>
        \\  <div id="scr" class="b"></div>
        \\  <div id="ovl" class="b"></div>
        \\  <div id="drk" class="b"></div>
        \\  <div id="lgt" class="b"></div>
        \\  <div id="iso"><div id="iso-child"></div></div>
        \\</body></html>
    ;

    var rendered = try render.renderPage(allocator, html, .{ .viewport_width = 200, .viewport_height = 40 });
    defer rendered.deinit();

    // multiply: R=128*128/255≈64, G=192*64/255≈48, B=64*192/255≈48
    const p_mul = rendered.framebuffer.getPixel(20, 20);
    try std.testing.expect(@abs(@as(i32, p_mul.r) - 64) <= 2);
    try std.testing.expect(@abs(@as(i32, p_mul.g) - 48) <= 2);
    try std.testing.expect(@abs(@as(i32, p_mul.b) - 48) <= 2);

    // screen: R=128+128-64=192, G=192+64-48=208, B=64+192-48=208
    const p_scr = rendered.framebuffer.getPixel(50, 20);
    try std.testing.expect(@abs(@as(i32, p_scr.r) - 192) <= 2);
    try std.testing.expect(@abs(@as(i32, p_scr.g) - 208) <= 2);
    try std.testing.expect(@abs(@as(i32, p_scr.b) - 208) <= 2);

    // overlay: R(cb≈0.5,cs≈0.5)≈128, G(cb=0.753>0.5)≈161, B(cb=0.251<=0.5)≈96
    const p_ovl = rendered.framebuffer.getPixel(80, 20);
    try std.testing.expect(@abs(@as(i32, p_ovl.r) - 128) <= 3);
    try std.testing.expect(@abs(@as(i32, p_ovl.g) - 161) <= 3);
    try std.testing.expect(@abs(@as(i32, p_ovl.b) - 96) <= 3);

    // darken: min(128,128)=128, min(192,64)=64, min(64,192)=64
    const p_drk = rendered.framebuffer.getPixel(110, 20);
    try std.testing.expectEqual(@as(u8, 128), p_drk.r);
    try std.testing.expectEqual(@as(u8, 64), p_drk.g);
    try std.testing.expectEqual(@as(u8, 64), p_drk.b);

    // lighten: max(128,128)=128, max(192,64)=192, max(64,192)=192
    const p_lgt = rendered.framebuffer.getPixel(140, 20);
    try std.testing.expectEqual(@as(u8, 128), p_lgt.r);
    try std.testing.expectEqual(@as(u8, 192), p_lgt.g);
    try std.testing.expectEqual(@as(u8, 192), p_lgt.b);

    // isolation: isolate prevents #iso-child from blending with body backdrop (#80c040); it stays #8040c0.
    const p_iso = rendered.framebuffer.getPixel(170, 20);
    try std.testing.expectEqual(@as(u8, 0x80), p_iso.r);
    try std.testing.expectEqual(@as(u8, 0x40), p_iso.g);
    try std.testing.expectEqual(@as(u8, 0xc0), p_iso.b);
}

test "Track AQ: CSS filters (blur, brightness, contrast, grayscale, opacity, drop-shadow)" {
    const allocator = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; position: relative; }
        \\  #gray { position: absolute; left: 10px; top: 10px; width: 20px; height: 20px; background-color: #ff0000; filter: grayscale(1); }
        \\  #bright { position: absolute; left: 40px; top: 10px; width: 20px; height: 20px; background-color: #646464; filter: brightness(2); }
        \\  #contr { position: absolute; left: 70px; top: 10px; width: 20px; height: 20px; background-color: #c04080; filter: contrast(0); }
        \\  #fop { position: absolute; left: 100px; top: 10px; width: 20px; height: 20px; background-color: #000000; filter: opacity(50%); }
        \\  #fblur { position: absolute; left: 135px; top: 15px; width: 20px; height: 20px; background-color: #000000; filter: blur(3px); }
        \\  #fdrop { position: absolute; left: 175px; top: 10px; width: 20px; height: 20px; background-color: #0000ff; filter: drop-shadow(6px 6px 0px #ff0000); }
        \\</style></head><body>
        \\  <div id="gray"></div>
        \\  <div id="bright"></div>
        \\  <div id="contr"></div>
        \\  <div id="fop"></div>
        \\  <div id="fblur"></div>
        \\  <div id="fdrop"></div>
        \\</body></html>
    ;

    var rendered = try render.renderPage(allocator, html, .{ .viewport_width = 220, .viewport_height = 60 });
    defer rendered.deinit();

    // grayscale(1) on pure red #ff0000 -> equal R=G=B (Rec.709 ~54).
    const p_gray = rendered.framebuffer.getPixel(20, 20);
    try std.testing.expectEqual(p_gray.r, p_gray.g);
    try std.testing.expectEqual(p_gray.g, p_gray.b);
    try std.testing.expect(p_gray.r > 40 and p_gray.r < 75);

    // brightness(2) on #646464 (100) -> ~200.
    const p_br = rendered.framebuffer.getPixel(50, 20);
    try std.testing.expect(@abs(@as(i32, p_br.r) - 200) <= 3);

    // contrast(0) collapses any color to mid-gray ~128.
    const p_ct = rendered.framebuffer.getPixel(80, 20);
    try std.testing.expect(@abs(@as(i32, p_ct.r) - 128) <= 2);
    try std.testing.expect(@abs(@as(i32, p_ct.g) - 128) <= 2);
    try std.testing.expect(@abs(@as(i32, p_ct.b) - 128) <= 2);

    // opacity(50%) black over white -> ~128 gray.
    const p_op = rendered.framebuffer.getPixel(110, 20);
    try std.testing.expect(@abs(@as(i32, p_op.r) - 128) <= 3);

    // blur(3px) softens edge beyond box right border (x=156, y=25 is non-white gray).
    const p_bl_out = rendered.framebuffer.getPixel(156, 25);
    try std.testing.expect(p_bl_out.r < 245 and p_bl_out.r > 50);

    // drop-shadow(6px 6px 0px #ff0000): box at (175..195, 10..30) is blue; shadow at (198, 33) is red.
    const p_ds_box = rendered.framebuffer.getPixel(185, 20);
    try std.testing.expectEqual(@as(u8, 255), p_ds_box.b);
    const p_ds_sh = rendered.framebuffer.getPixel(198, 33);
    try std.testing.expectEqual(@as(u8, 255), p_ds_sh.r);
    try std.testing.expectEqual(@as(u8, 0), p_ds_sh.b);
}
