const std = @import("std");
const render = @import("render");

test "2D affine CSS transforms (translate, scale, rotate, skew, matrix, origin) and clipped rasterization" {
    const allocator = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; position: relative; }
        \\  #tr { position: absolute; left: 10px; top: 10px; width: 20px; height: 20px; background-color: #ff0000; transform: translate(30px, 20px); }
        \\  #sc { position: absolute; left: 10px; top: 60px; width: 20px; height: 20px; background-color: #00ff00; transform-origin: 0 0; transform: scale(2, 1.5); }
        \\  #rot { position: absolute; left: 100px; top: 20px; width: 40px; height: 10px; background-color: #0000ff; transform-origin: 0 0; transform: rotate(90deg); }
        \\  #mat { position: absolute; left: 120px; top: 10px; width: 16px; height: 16px; background-color: #ff00ff; transform-origin: 0 0; transform: matrix(1, 0, 0, 1, 10, 50); }
        \\  #skew { position: absolute; left: 160px; top: 20px; width: 20px; height: 20px; background-color: #00ffff; transform-origin: 0 0; transform: skewX(45deg); }
        \\  #clipbox { position: absolute; left: 10px; top: 110px; width: 30px; height: 30px; overflow: hidden; background-color: #eeeeee; }
        \\  #clipchild { width: 40px; height: 40px; background-color: #112233; transform: translate(15px, 15px); }
        \\  #zero { position: absolute; left: 60px; top: 110px; width: 30px; height: 30px; background-color: #ff8800; transform: scale(0); }
        \\</style></head><body>
        \\  <div id="tr"></div>
        \\  <div id="sc"></div>
        \\  <div id="rot"></div>
        \\  <div id="mat"></div>
        \\  <div id="skew"></div>
        \\  <div id="clipbox"><div id="clipchild"></div></div>
        \\  <div id="zero"></div>
        \\</body></html>
    ;

    var rendered = try render.renderPage(allocator, html, .{ .viewport_width = 220, .viewport_height = 160 });
    defer rendered.deinit();

    // 1. translate(30px, 20px): original (15,15) stays white; shifted (45,35) is red.
    try std.testing.expectEqual(@as(u8, 255), rendered.framebuffer.getPixel(15, 15).g);
    const p_tr = rendered.framebuffer.getPixel(45, 35);
    try std.testing.expectEqual(@as(u8, 255), p_tr.r);
    try std.testing.expectEqual(@as(u8, 0), p_tr.g);

    // 2. scale(2, 1.5) around top-left (10,60): spans x=[10..50], y=[60..90].
    const p_sc = rendered.framebuffer.getPixel(45, 85);
    try std.testing.expectEqual(@as(u8, 255), p_sc.g);
    try std.testing.expectEqual(@as(u8, 0), p_sc.r);

    // 3. rotate(90deg) around top-left (100,20): 40x10 horizontal bar rotates clockwise into x=[90..100], y=[20..60].
    const p_rot = rendered.framebuffer.getPixel(95, 50);
    try std.testing.expectEqual(@as(u8, 255), p_rot.b);
    try std.testing.expectEqual(@as(u8, 0), p_rot.r);
    // Unrotated right end (130, 25) stays white.
    try std.testing.expectEqual(@as(u8, 255), rendered.framebuffer.getPixel(130, 25).r);

    // 4. matrix(1, 0, 0, 1, 10, 50): shifts (120,10) -> (130,60).
    const p_mat = rendered.framebuffer.getPixel(138, 68);
    try std.testing.expectEqual(@as(u8, 255), p_mat.r);
    try std.testing.expectEqual(@as(u8, 0), p_mat.g);
    try std.testing.expectEqual(@as(u8, 255), p_mat.b);

    // 5. skewX(45deg) around (160,20): at y=35 (dy=15), x shifts by +15 -> covers [175..195].
    const p_sk = rendered.framebuffer.getPixel(188, 35);
    try std.testing.expectEqual(@as(u8, 0), p_sk.r);
    try std.testing.expectEqual(@as(u8, 255), p_sk.g);
    try std.testing.expectEqual(@as(u8, 255), p_sk.b);

    // 6. Clipped transformed child: inside clipbox (30,130) is #112233; outside clipbox (45,145) stays white.
    const p_clip_in = rendered.framebuffer.getPixel(30, 130);
    try std.testing.expectEqual(@as(u8, 0x11), p_clip_in.r);
    try std.testing.expectEqual(@as(u8, 0x33), p_clip_in.b);
    const p_clip_out = rendered.framebuffer.getPixel(45, 145);
    try std.testing.expectEqual(@as(u8, 255), p_clip_out.r);

    // 7. Singular scale(0) must paint nothing safely.
    const p_zero = rendered.framebuffer.getPixel(75, 125);
    try std.testing.expectEqual(@as(u8, 255), p_zero.r);
    try std.testing.expectEqual(@as(u8, 255), p_zero.g);
    try std.testing.expectEqual(@as(u8, 255), p_zero.b);
}

test "exact inverse-matrix hit-testing across translate, rotate, scale, nested transforms, rotated clip, and singular matrix" {
    const allocator = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; position: relative; }
        \\  #btn-tr { position: absolute; left: 10px; top: 10px; width: 20px; height: 20px; background-color: #ff0000; transform: translate(40px, 0px); }
        \\  #btn-rot { position: absolute; left: 100px; top: 20px; width: 40px; height: 10px; background-color: #0000ff; transform-origin: 0 0; transform: rotate(90deg); }
        \\  #outer { position: absolute; left: 20px; top: 80px; width: 40px; height: 40px; overflow: hidden; transform-origin: 0 0; transform: translate(20px, 10px) scale(2); background-color: #cccccc; }
        \\  #inner { display: block; width: 30px; height: 30px; background-color: #00aa00; transform: translate(15px, 15px); }
        \\  #singular { position: absolute; left: 160px; top: 80px; width: 30px; height: 30px; background-color: #aa00aa; transform: scale(0); }
        \\</style></head><body>
        \\  <a id="btn-tr" href="https://example.test/tr"></a>
        \\  <a id="btn-rot" href="https://example.test/rot"></a>
        \\  <div id="outer"><a id="inner" href="https://example.test/nested"></a></div>
        \\  <a id="singular" href="https://example.test/never"></a>
        \\</body></html>
    ;

    var page = try render.buildPage(allocator, html, .{ .viewport_width = 240, .viewport_height = 200 });
    defer page.deinit();

    // Translated button: original (15,15) misses btn-tr (hits html, as the body has no height); translated (60,20) hits btn-tr with exact local coords (10,10).
    const h_orig = render.hitTestPage(&page, 15.0, 15.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("html", h_orig.tag);

    const h_tr = render.hitTestPage(&page, 60.0, 20.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("btn-tr", h_tr.id.?);
    try std.testing.expectEqualStrings("https://example.test/tr", h_tr.href.?);
    try std.testing.expectApproxEqAbs(@as(f32, 10.0), h_tr.local_x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 10.0), h_tr.local_y, 0.01);

    // Rotated 90deg button around (100,20): viewport (95, 50) maps to local (30, 5).
    const h_rot = render.hitTestPage(&page, 95.0, 50.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("btn-rot", h_rot.id.?);
    try std.testing.expectApproxEqAbs(@as(f32, 30.0), h_rot.local_x, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), h_rot.local_y, 0.05);

    // Nested translate + scale + overflow:hidden clip:
    // outer origin at (20,80), translated by (20,10) -> (40,90), scaled 2x -> occupies [40..120, 90..170].
    // inner shifted by (15,15) in outer's local space -> occupies [70..130, 120..180], clipped to [70..120, 120..170].
    const h_nested_in = render.hitTestPage(&page, 90.0, 140.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("inner", h_nested_in.id.?);
    try std.testing.expectEqualStrings("https://example.test/nested", h_nested_in.href.?);
    // Clipped outside outer at (125, 140) must NOT hit inner.
    const h_nested_out = render.hitTestPage(&page, 125.0, 140.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("html", h_nested_out.tag);

    // Singular scale(0) must never be hit.
    const h_sing = render.hitTestPage(&page, 175.0, 95.0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("html", h_sing.tag);
}

test "translate, rotate and scale come before transform, in this order" {
    const cases = [_][2][]const u8{
        .{ "translate: 10px calc(50% + 0px); rotate: 90deg; scale: 2 3; transform: translate(1px, 2px)", "transform: translate(10px, 50%) rotate(90deg) scale(2, 3) translate(1px, 2px)" },
        .{ "translate: calc(50% - 5px); rotate: z 45deg; scale: 50%", "transform: translate(5px) rotate(45deg) scale(0.5)" },
        .{ "rotate: 0 0 2 30deg; translate: calc(2 * 3px) 4px 9px", "transform: translate(6px, 4px) rotate(30deg)" },
        .{ "rotate: 30deg 0 0 -1", "transform: rotate(-30deg)" },
        .{ "rotate: x 90deg; translate: none; scale: 1px", "transform: none" },
    };
    for (cases) |case| {
        var pages: [2]render.RenderedPage = undefined;
        var count: usize = 0;
        defer for (pages[0..count]) |*page| page.deinit();
        for (&pages, case) |*page, style| {
            const html = try std.mem.concat(std.testing.allocator, u8, &.{ "<!doctype html><div style='position: absolute; left: 60px; top: 60px; width: 20px; height: 10px; background: linear-gradient(red, blue); ", style, "'></div>" });
            defer std.testing.allocator.free(html);
            page.* = try render.renderPage(std.testing.allocator, html, .{ .viewport_width = 160, .viewport_height = 160 });
            count += 1;
        }
        try std.testing.expectEqualSlices(u8, pages[1].framebuffer.pixels, pages[0].framebuffer.pixels);
    }
}
