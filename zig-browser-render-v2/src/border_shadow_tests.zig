const std = @import("std");
const render = @import("render_v2");
const layout_v2 = @import("layout_v2");

test "CSS box-shadow: outer, blurred, spread, inset, multi-layer, border-radius clip, and parser bounds" {
    const allocator = std.testing.allocator;

    // 1. Sharp outer shadow with offset, spread, alpha, and border-radius cutout.
    const sharp_html =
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
    var r1 = try render.renderPage(allocator, sharp_html, .{ .viewport_width = 100, .viewport_height = 100 });
    defer r1.deinit();

    // Box interior (40, 40): only semi-transparent blue over white (128, 192, 255), NOT darkened by outer shadow.
    const inside = r1.framebuffer.getPixel(40, 40);
    try std.testing.expect(inside.b > 245);
    try std.testing.expect(inside.r >= 120 and inside.r <= 136);

    // Outer shadow visible region at (66, 66): 50% black over white -> ~128 gray.
    const sh_px = r1.framebuffer.getPixel(66, 66);
    try std.testing.expect(sh_px.r >= 122 and sh_px.r <= 134);
    try std.testing.expectEqual(sh_px.r, sh_px.g);
    try std.testing.expectEqual(sh_px.g, sh_px.b);

    // Far outside shadow at (5, 5): pure white.
    const far = r1.framebuffer.getPixel(5, 5);
    try std.testing.expectEqual(@as(u8, 255), far.r);
    try std.testing.expectEqual(@as(u8, 255), far.g);
    try std.testing.expectEqual(@as(u8, 255), far.b);

    // 2. Blurred outer shadow monotonic falloff.
    const blur_html =
        \\<style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #b { margin-top: 20px; margin-left: 20px; width: 40px; height: 40px; background-color: #ffffff; box-shadow: 0px 6px 12px 0px rgba(0, 0, 0, 0.9); }
        \\</style>
        \\<div id="b"></div>
    ;
    var r2 = try render.renderPage(allocator, blur_html, .{ .viewport_width = 100, .viewport_height = 100 });
    defer r2.deinit();

    const near_blur = r2.framebuffer.getPixel(40, 62);
    const mid_blur = r2.framebuffer.getPixel(40, 68);
    const far_blur = r2.framebuffer.getPixel(40, 88);
    try std.testing.expect(near_blur.r < 180);
    try std.testing.expect(near_blur.r < mid_blur.r);
    try std.testing.expect(mid_blur.r < far_blur.r);
    try std.testing.expectEqual(@as(u8, 255), far_blur.r);

    // 3. Inset shadow (sharp + blurred) clipped to padding box and multi-layer ordering.
    const inset_html =
        \\<style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #in {
        \\    margin-top: 10px; margin-left: 10px; width: 60px; height: 60px;
        \\    background-color: #ffffff; border-radius: 10px;
        \\    box-shadow: inset 8px 8px 4px 0px rgba(255, 0, 0, 0.8), 6px 6px 0px 0px #0000ff;
        \\  }
        \\</style>
        \\<div id="in"></div>
    ;
    var r3 = try render.renderPage(allocator, inset_html, .{ .viewport_width = 100, .viewport_height = 100 });
    defer r3.deinit();

    // Near top-left inside box (22, 14): tinted red by inset shadow.
    const in_edge = r3.framebuffer.getPixel(22, 14);
    try std.testing.expect(in_edge.r > 200 and in_edge.g < 180 and in_edge.b < 180);

    // Center of box (45, 45): white background unaffected by inset shadow.
    const in_center = r3.framebuffer.getPixel(45, 45);
    try std.testing.expectEqual(@as(u8, 255), in_center.r);
    try std.testing.expectEqual(@as(u8, 255), in_center.g);
    try std.testing.expectEqual(@as(u8, 255), in_center.b);

    // Outside box at (73, 45): blue outer shadow visible.
    const out_sh = r3.framebuffer.getPixel(73, 45);
    try std.testing.expectEqual(@as(u8, 0), out_sh.r);
    try std.testing.expectEqual(@as(u8, 0), out_sh.g);
    try std.testing.expectEqual(@as(u8, 255), out_sh.b);

    // 4. Parser validation and clamping.
    const ctx: @import("css_v2").LengthContext = .{};
    var buf: [render.effects.max_shadows_per_node]render.BoxShadow = undefined;
    try std.testing.expectEqual(@as(usize, 0), render.effects.parseBoxShadow("none", layout_v2.Color.black, ctx, &buf));
    try std.testing.expectEqual(@as(usize, 0), render.effects.parseBoxShadow("4px 4px -2px #000", layout_v2.Color.black, ctx, &buf));
    try std.testing.expectEqual(@as(usize, 0), render.effects.parseBoxShadow("4px", layout_v2.Color.black, ctx, &buf));
    try std.testing.expectEqual(@as(usize, 1), render.effects.parseBoxShadow("99999px -99999px 9999px 9999px #123456", layout_v2.Color.black, ctx, &buf));
    try std.testing.expectEqual(render.effects.max_shadow_offset_px, buf[0].offset_x);
    try std.testing.expectEqual(-render.effects.max_shadow_offset_px, buf[0].offset_y);
    try std.testing.expectEqual(render.effects.max_shadow_blur_px, buf[0].blur_radius);
    try std.testing.expectEqual(render.effects.max_shadow_spread_px, buf[0].spread_radius);
}

test "CSS dashed and dotted borders: straight, rounded, per-edge mixed styles, and none/hidden" {
    const allocator = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #dash { margin-top: 6px; margin-left: 6px; width: 88px; height: 32px; border: 4px dashed #dc2626; }
        \\  #dot { margin-top: 8px; margin-left: 6px; width: 88px; height: 32px; border: 6px dotted #1d4ed8; }
        \\  #rdash { margin-top: 8px; margin-left: 6px; width: 88px; height: 40px; border-radius: 14px; border: 4px dashed #16a34a; }
        \\  #mixed {
        \\    margin-top: 8px; margin-left: 6px; width: 88px; height: 32px;
        \\    border-top-width: 4px; border-right-width: 4px; border-bottom-width: 4px; border-left-width: 4px;
        \\    border-top-style: solid; border-right-style: dashed; border-bottom-style: dotted; border-left-style: none;
        \\    border-color: #111827;
        \\  }
        \\</style></head><body>
        \\  <div id="dash"></div>
        \\  <div id="dot"></div>
        \\  <div id="rdash"></div>
        \\  <div id="mixed"></div>
        \\</body></html>
    ;
    var rendered = try render.renderPage(allocator, html, .{
        .viewport_width = 120,
        .viewport_height = 200,
    });
    defer rendered.deinit();

    // 1. Straight dashed top edge: must have both red dash pixels and white gap pixels.
    const dash_lid = rendered.page.findLayoutNodeById("dash") orelse return error.TestUnexpectedResult;
    const dash_r = rendered.page.tree.nodes.items[dash_lid].geom.border;
    var dash_on: usize = 0;
    var dash_off: usize = 0;
    const dash_y: u32 = @intFromFloat(dash_r.y + 1.0);
    var x: u32 = @intFromFloat(dash_r.x);
    const dash_x1: u32 = @intFromFloat(dash_r.x + dash_r.w);
    while (x < dash_x1) : (x += 1) {
        const p = rendered.framebuffer.getPixel(x, dash_y);
        if (p.r == 0xdc and p.g == 0x26 and p.b == 0x26) dash_on += 1;
        if (p.r == 255 and p.g == 255 and p.b == 255) dash_off += 1;
    }
    try std.testing.expect(dash_on > 20 and dash_off > 10);

    // 2. Straight dotted top edge: must have both blue dot pixels and white gap pixels.
    const dot_lid = rendered.page.findLayoutNodeById("dot") orelse return error.TestUnexpectedResult;
    const dot_r = rendered.page.tree.nodes.items[dot_lid].geom.border;
    var dot_on: usize = 0;
    var dot_off: usize = 0;
    const dot_y: u32 = @intFromFloat(dot_r.y + 3.0);
    x = @intFromFloat(dot_r.x);
    const dot_x1: u32 = @intFromFloat(dot_r.x + dot_r.w);
    while (x < dot_x1) : (x += 1) {
        const p = rendered.framebuffer.getPixel(x, dot_y);
        if (p.b > 180 and p.r < 60) dot_on += 1;
        if (p.r == 255 and p.g == 255 and p.b == 255) dot_off += 1;
    }
    try std.testing.expect(dot_on > 15 and dot_off > 15);

    // 3. Rounded dashed border: outer corner clipped to white, top straight edge has dashes + gaps.
    const rdash_lid = rendered.page.findLayoutNodeById("rdash") orelse return error.TestUnexpectedResult;
    const rdash_r = rendered.page.tree.nodes.items[rdash_lid].geom.border;
    const rdash_corner = rendered.framebuffer.getPixel(@intFromFloat(rdash_r.x), @intFromFloat(rdash_r.y));
    try std.testing.expectEqual(@as(u8, 255), rdash_corner.r);
    var rdash_on: usize = 0;
    var rdash_off: usize = 0;
    const rdash_y: u32 = @intFromFloat(rdash_r.y + 1.5);
    x = @intFromFloat(rdash_r.x + 14.0);
    const rdash_x1: u32 = @intFromFloat(rdash_r.x + rdash_r.w - 14.0);
    while (x < rdash_x1) : (x += 1) {
        const p = rendered.framebuffer.getPixel(x, rdash_y);
        if (p.g > 130 and p.r < 60) rdash_on += 1;
        if (p.r == 255 and p.g == 255 and p.b == 255) rdash_off += 1;
    }
    try std.testing.expect(rdash_on > 10 and rdash_off > 5);

    // 4. Mixed borders: left edge (`none`) stays white; top edge (`solid`) is all dark.
    const mix_lid = rendered.page.findLayoutNodeById("mixed") orelse return error.TestUnexpectedResult;
    const mix_r = rendered.page.tree.nodes.items[mix_lid].geom.border;
    const left_mid = rendered.framebuffer.getPixel(@intFromFloat(mix_r.x + 1.0), @intFromFloat(mix_r.y + mix_r.h * 0.5));
    try std.testing.expectEqual(@as(u8, 255), left_mid.r);
    const top_mid = rendered.framebuffer.getPixel(@intFromFloat(mix_r.x + mix_r.w * 0.5), @intFromFloat(mix_r.y + 1.0));
    try std.testing.expectEqual(@as(u8, 0x11), top_mid.r);
}
