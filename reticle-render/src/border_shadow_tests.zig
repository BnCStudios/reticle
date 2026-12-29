const std = @import("std");
const render = @import("render");
const layout_mod = @import("layout");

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
    const ctx: @import("css").LengthContext = .{};
    var buf: [render.effects.max_shadows_per_node]render.BoxShadow = undefined;
    try std.testing.expectEqual(@as(usize, 0), render.effects.parseBoxShadow("none", layout_mod.Color.black, ctx, &buf));
    try std.testing.expectEqual(@as(usize, 0), render.effects.parseBoxShadow("4px 4px -2px #000", layout_mod.Color.black, ctx, &buf));
    try std.testing.expectEqual(@as(usize, 0), render.effects.parseBoxShadow("4px", layout_mod.Color.black, ctx, &buf));
    try std.testing.expectEqual(@as(usize, 1), render.effects.parseBoxShadow("99999px -99999px 9999px 9999px #123456", layout_mod.Color.black, ctx, &buf));
    // Only the blur has a limit.
    try std.testing.expectEqual(99999, buf[0].offset_x);
    try std.testing.expectEqual(-99999, buf[0].offset_y);
    try std.testing.expectEqual(render.effects.max_shadow_blur_px, buf[0].blur_radius);
    try std.testing.expectEqual(9999, buf[0].spread_radius);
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

/// Paints what `style` says about a box at `place` on white.
fn paintBox(width: u32, height: u32, place: []const u8, style: []const u8) !render.RenderedPage {
    const html = try std.fmt.allocPrint(std.testing.allocator, "<!doctype html><style>body{{margin:0;background:#fff}}#b{{position:absolute;box-sizing:border-box;{s};{s}}}</style><div id=b></div>", .{ place, style });
    defer std.testing.allocator.free(html);
    return render.renderPage(std.testing.allocator, html, .{ .viewport_width = width, .viewport_height = height });
}

test "a wide spread darkens all around the box, and a far offset moves the shadow all the way" {
    for ([_][]const u8{ "0 0 0 9999px", "0 0 0 1e30px", "0 0 0 3.4e38px", "0 0 4px 9999px" }) |shadow| for ([_][]const u8{ "0", "6px" }) |radius| {
        errdefer std.debug.print("{s}, radius {s}\n", .{ shadow, radius });
        const style = try std.fmt.allocPrint(std.testing.allocator, "background:#fff;border-radius:{s};box-shadow:{s} rgba(0,0,0,.5)", .{ radius, shadow });
        defer std.testing.allocator.free(style);
        var page = try paintBox(900, 40, "left:440px;top:10px;width:20px;height:20px", style);
        defer page.deinit();
        try std.testing.expectEqual(255, page.framebuffer.getPixel(450, 20).r);
        for (0..40) |y| for (0..900) |x| {
            if (x >= 440 and x < 460 and y >= 10 and y < 30) continue;
            try std.testing.expect(@abs(@as(i16, 127) - page.framebuffer.getPixel(@intCast(x), @intCast(y)).r) <= 1);
        };
    };
    var wide = try paintBox(2600, 20, "left:10px;top:5px;width:10px;height:10px", "box-shadow:0 0 0 3000px #000");
    defer wide.deinit();
    for (0..2600) |x| try std.testing.expectEqual(@as(u8, if (x >= 10 and x < 20) 255 else 0), wide.framebuffer.getPixel(@intCast(x), 10).r);
    var far = try paintBox(2600, 20, "left:10px;top:5px;width:10px;height:10px", "box-shadow:2500px 0 #000");
    defer far.deinit();
    for (0..2600) |x| try std.testing.expectEqual(@as(u8, if (x >= 2510 and x < 2520) 0 else 255), far.framebuffer.getPixel(@intCast(x), 10).r);
}

test "a shadow that is out of sight paints nothing, and an inset one without a hole in sight all" {
    for ([_]struct { []const u8, u8 }{
        .{ "9999px 0 #000", 255 },         .{ "0 -1e9px 3px #000", 255 },      .{ "3.4e38px 0 #000", 255 },
        .{ "0 0 0 -9999px #000", 255 },    .{ "0 0 3px -3.4e38px #000", 255 }, .{ "inset 0 0 0 -9999px #000", 255 },
        .{ "inset 9999px 0 #000", 0 },     .{ "inset 0 -1e9px #000", 0 },      .{ "inset -3.4e38px -20000001px #000", 0 },
        .{ "inset 1e30px 0 3px #000", 0 }, .{ "inset 0 0 0 9999px #000", 0 },  .{ "inset 0 0 0 3.4e38px #000", 0 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const style = try std.fmt.allocPrint(std.testing.allocator, "box-shadow:{s}", .{case[0]});
        defer std.testing.allocator.free(style);
        var page = try paintBox(40, 30, "left:5px;top:5px;width:30px;height:20px", style);
        defer page.deinit();
        for (0..30) |y| for (0..40) |x| {
            const in = x >= 5 and x < 35 and y >= 5 and y < 25;
            try std.testing.expectEqual(if (in) case[1] else 255, page.framebuffer.getPixel(@intCast(x), @intCast(y)).r);
        };
    }
}

test "a corner that is round in one direction only is sharp" {
    // Less than the distance from 10 to the next number, so that the corner has no width or no height.
    for ([_][]const u8{ "1e-7px/20px", "20px/1e-7px", "1e-7px/7px", "7px/1e-7px", "1e-7px" }) |radius| {
        errdefer std.debug.print("{s}\n", .{radius});
        const style = try std.fmt.allocPrint(std.testing.allocator, "background:#000;border-radius:{s}", .{radius});
        defer std.testing.allocator.free(style);
        var page = try paintBox(40, 40, "left:10px;top:10px;width:20px;height:20px", style);
        defer page.deinit();
        for (0..40) |y| for (0..40) |x| {
            const in = x >= 10 and x < 30 and y >= 10 and y < 30;
            try std.testing.expectEqual(@as(u8, if (in) 0 else 255), page.framebuffer.getPixel(@intCast(x), @intCast(y)).r);
        };
    }
}

test "a page may have borders of boxes that are almost nothing" {
    for ([_][]const u8{ "border:.0001px solid;width:.0003px;height:.0003px;border-radius:.0002px", "border:.001px solid;border-radius:1px;width:0;height:0", "border:1px solid;border-radius:1px;width:0;height:0;zoom:.0001" }) |style| {
        var page = try paintBox(5, 5, "left:1.5px;top:1.5px;box-sizing:content-box", style);
        page.deinit();
    }
}

test "hard stops along the sides do not tilt" {
    // The middle of the only row or column is at the stop. Chrome paints all of these blue.
    for ([_]struct { []const u8, []const u8 }{
        .{ "180deg", "width:100px;height:1px" }, .{ "0deg", "width:100px;height:1px" },   .{ "900deg", "width:100px;height:1px" },
        .{ "90deg", "width:1px;height:100px" },  .{ "-90deg", "width:1px;height:100px" }, .{ "to left", "width:1px;height:100px" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const style = try std.fmt.allocPrint(std.testing.allocator, "{s};background:linear-gradient({s},red 50%,blue 50%)", .{ case[1], case[0] });
        defer std.testing.allocator.free(style);
        var page = try paintBox(100, 100, "left:0;top:0", style);
        defer page.deinit();
        for (0..100) |i| {
            const at: [2]u32 = if (std.mem.endsWith(u8, case[1], "height:1px")) .{ @intCast(i), 0 } else .{ 0, @intCast(i) };
            const p = page.framebuffer.getPixel(at[0], at[1]);
            try std.testing.expectEqual([3]u8{ 0, 0, 255 }, .{ p.r, p.g, p.b });
        }
    }
}
