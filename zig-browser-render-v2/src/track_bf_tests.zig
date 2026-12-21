const std = @import("std");
const testing = std.testing;
const render = @import("render_v2");
const layout_v2 = @import("layout_v2");
const css_v2 = @import("css_v2");

fn approxColor(actual: layout_v2.Color, r: u8, g: u8, b: u8, tol: i16) bool {
    const dr = @abs(@as(i16, actual.r) - @as(i16, r));
    const dg = @abs(@as(i16, actual.g) - @as(i16, g));
    const db = @abs(@as(i16, actual.b) - @as(i16, b));
    return dr <= tol and dg <= tol and db <= tol;
}

fn makeSolidPng(allocator: std.mem.Allocator, w: u32, h: u32, c: layout_v2.Color) ![]u8 {
    var fb = try render.Framebuffer.init(allocator, w, h);
    defer fb.deinit();
    fb.clear(c);
    return try render.encodePng(allocator, fb.width, fb.height, fb.pixels);
}

test "track-bf: layout_v2.Length intrinsic keywords in background-size and layout" {
    const allocator = testing.allocator;

    // 20x10 solid red PNG used as a background-image tile.
    const red_png = try makeSolidPng(allocator, 20, 10, .{ .r = 255, .g = 0, .b = 0, .a = 255 });
    defer allocator.free(red_png);

    const resources = [_]render.ResourceEntry{
        .{ .url = "tile.png", .bytes = red_png },
    };

    // Unit-level parseBackgroundSize checks for min-content / max-content / fit-content.
    const len_ctx: css_v2.LengthContext = .{};
    const sz_min = render.compositing.parseBackgroundSize("min-content", len_ctx);
    try testing.expect(sz_min == .explicit);
    try testing.expect(sz_min.explicit.w == .min_content);
    try testing.expect(sz_min.explicit.h == .auto);

    const sz_max = render.compositing.parseBackgroundSize("max-content min-content", len_ctx);
    try testing.expect(sz_max == .explicit);
    try testing.expect(sz_max.explicit.w == .max_content);
    try testing.expect(sz_max.explicit.h == .min_content);

    const sz_fit = render.compositing.parseBackgroundSize("fit-content(12px)", len_ctx);
    try testing.expect(sz_fit == .explicit);
    try testing.expect(sz_fit.explicit.w == .fit_content);
    try testing.expectApproxEqAbs(@as(f32, 12.0), sz_fit.explicit.w.fit_content, 0.01);

    // End-to-end rasterization of background-size: min-content, max-content, fit-content(12px),
    // and fit-content(50px), plus layout width: fit-content(80px).
    const html =
        \\<style>
        \\  body { margin: 0; background: #ffffff; }
        \\  .tile {
        \\    position: absolute; width: 60px; height: 40px;
        \\    background-color: #eeeeee;
        \\    background-image: url("tile.png");
        \\    background-repeat: no-repeat;
        \\  }
        \\  #b-min { left: 0px; top: 0px; background-size: min-content; }
        \\  #b-max { left: 70px; top: 0px; background-size: max-content; }
        \\  #b-fit12 { left: 140px; top: 0px; background-size: fit-content(12px); }
        \\  #b-fit50 { left: 0px; top: 50px; background-size: fit-content(50px); }
        \\  #b-layout {
        \\    position: absolute; left: 70px; top: 50px;
        \\    width: fit-content(80px); height: 20px;
        \\    background-color: #00aa00;
        \\  }
        \\</style>
        \\<div id="b-min" class="tile"></div>
        \\<div id="b-max" class="tile"></div>
        \\<div id="b-fit12" class="tile"></div>
        \\<div id="b-fit50" class="tile"></div>
        \\<div id="b-layout">hi</div>
    ;

    var rendered = try render.renderPage(allocator, html, .{
        .viewport_width = 220,
        .viewport_height = 100,
        .resources = &resources,
    });
    defer rendered.deinit();

    // #b-min: intrinsic 20x10 at (0, 0).
    try testing.expect(approxColor(rendered.framebuffer.getPixel(10, 5), 255, 0, 0, 4));
    try testing.expect(approxColor(rendered.framebuffer.getPixel(25, 5), 0xee, 0xee, 0xee, 4));
    try testing.expect(approxColor(rendered.framebuffer.getPixel(10, 15), 0xee, 0xee, 0xee, 4));

    // #b-max: intrinsic 20x10 at (70, 0).
    try testing.expect(approxColor(rendered.framebuffer.getPixel(80, 5), 255, 0, 0, 4));
    try testing.expect(approxColor(rendered.framebuffer.getPixel(95, 5), 0xee, 0xee, 0xee, 4));

    // #b-fit12: fit-content(12px) clamps 20px width to 12px, proportional height = 6px, at (140, 0).
    try testing.expect(approxColor(rendered.framebuffer.getPixel(146, 3), 255, 0, 0, 4));
    try testing.expect(approxColor(rendered.framebuffer.getPixel(155, 3), 0xee, 0xee, 0xee, 4));
    try testing.expect(approxColor(rendered.framebuffer.getPixel(146, 9), 0xee, 0xee, 0xee, 4));

    // #b-fit50: min(20, min(60, 50)) = 20px width, 10px height, at (0, 50).
    try testing.expect(approxColor(rendered.framebuffer.getPixel(15, 55), 255, 0, 0, 4));
    try testing.expect(approxColor(rendered.framebuffer.getPixel(25, 55), 0xee, 0xee, 0xee, 4));

    // #b-layout: fit-content(80px) parsed into layout_v2.Length.fit_content.
    const lay_id = rendered.page.findLayoutNodeById("b-layout").?;
    try testing.expect(rendered.page.tree.nodes.items[lay_id].style.width == .fit_content);
}

test "track-bf: CSS Color 4/5 and color-scheme parity across fills, borders, outlines, gradients, shadows, and filters" {
    const allocator = testing.allocator;
    const html =
        \\<style>
        \\  body { margin: 0; background: #ffffff; }
        \\  #card {
        \\    position: absolute; left: 10px; top: 10px; width: 40px; height: 40px;
        \\    background-color: light-dark(#ff0000, #0000ff);
        \\    border: 4px solid light-dark(#00ff00, #ffff00);
        \\    outline: 4px solid light-dark(#ff00ff, #00ffff);
        \\    outline-offset: 2px;
        \\    box-shadow: 0px 14px 0px 0px light-dark(#222222, #dddddd);
        \\  }
        \\  #grad {
        \\    position: absolute; left: 80px; top: 10px; width: 60px; height: 40px;
        \\    background-image: linear-gradient(to right, light-dark(#ff0000, #00ff00), light-dark(#ff0000, #00ff00));
        \\  }
        \\  #forced-dark {
        \\    position: absolute; left: 10px; top: 80px; width: 120px; height: 40px;
        \\    color-scheme: dark;
        \\  }
        \\  #inherited-child {
        \\    position: absolute; left: 0px; top: 0px; width: 40px; height: 40px;
        \\    background-color: light-dark(#ff0000, #0000ff);
        \\  }
        \\  #back-to-pref {
        \\    position: absolute; left: 50px; top: 0px; width: 40px; height: 40px;
        \\    color-scheme: light dark;
        \\    background-color: light-dark(#ff0000, #0000ff);
        \\  }
        \\  #color4 {
        \\    position: absolute; left: 150px; top: 10px; width: 40px; height: 40px;
        \\    background-color: color-mix(in srgb, #ff0000 50%, #0000ff);
        \\  }
        \\  #hwb {
        \\    position: absolute; left: 150px; top: 80px; width: 40px; height: 40px;
        \\    background-color: hwb(120 0% 0%);
        \\  }
        \\</style>
        \\<div id="card"></div>
        \\<div id="grad"></div>
        \\<div id="forced-dark">
        \\  <div id="inherited-child"></div>
        \\  <div id="back-to-pref"></div>
        \\</div>
        \\<div id="color4"></div>
        \\<div id="hwb"></div>
    ;

    var light_frame = try render.renderPage(allocator, html, .{
        .viewport_width = 210,
        .viewport_height = 140,
        .color_scheme = .light,
    });
    defer light_frame.deinit();

    var dark_frame = try render.renderPage(allocator, html, .{
        .viewport_width = 210,
        .viewport_height = 140,
        .color_scheme = .dark,
    });
    defer dark_frame.deinit();

    // #card fill flips red (light) <-> blue (dark).
    try testing.expect(approxColor(light_frame.framebuffer.getPixel(30, 30), 255, 0, 0, 4));
    try testing.expect(approxColor(dark_frame.framebuffer.getPixel(30, 30), 0, 0, 255, 4));

    // #card border flips green (light) <-> yellow (dark).
    try testing.expect(approxColor(light_frame.framebuffer.getPixel(30, 12), 0, 255, 0, 4));
    try testing.expect(approxColor(dark_frame.framebuffer.getPixel(30, 12), 255, 255, 0, 4));

    // #card outline (at y = 10 - 2 - 2 = 6) flips magenta (light) <-> cyan (dark).
    try testing.expect(approxColor(light_frame.framebuffer.getPixel(30, 6), 255, 0, 255, 6));
    try testing.expect(approxColor(dark_frame.framebuffer.getPixel(30, 6), 0, 255, 255, 6));

    // #card box-shadow (offset_y = 14px below border bottom y=58 -> y=68) flips dark gray <-> light gray.
    try testing.expect(approxColor(light_frame.framebuffer.getPixel(30, 68), 0x22, 0x22, 0x22, 6));
    try testing.expect(approxColor(dark_frame.framebuffer.getPixel(30, 68), 0xdd, 0xdd, 0xdd, 6));

    // #grad linear-gradient flips red (light) <-> green (dark).
    try testing.expect(approxColor(light_frame.framebuffer.getPixel(110, 30), 255, 0, 0, 4));
    try testing.expect(approxColor(dark_frame.framebuffer.getPixel(110, 30), 0, 255, 0, 4));

    // #inherited-child inherits `color-scheme: dark` from #forced-dark even on a .light page -> blue!
    try testing.expect(approxColor(light_frame.framebuffer.getPixel(30, 100), 0, 0, 255, 4));
    try testing.expect(approxColor(dark_frame.framebuffer.getPixel(30, 100), 0, 0, 255, 4));

    // #back-to-pref specifies `color-scheme: light dark` -> follows page preferred scheme (red on light, blue on dark).
    try testing.expect(approxColor(light_frame.framebuffer.getPixel(80, 100), 255, 0, 0, 4));
    try testing.expect(approxColor(dark_frame.framebuffer.getPixel(80, 100), 0, 0, 255, 4));

    // CSS Color 4/5: color-mix(in srgb, red 50%, blue) -> purple (~128, 0, 128); hwb(120 0% 0%) -> pure green.
    try testing.expect(approxColor(light_frame.framebuffer.getPixel(170, 30), 128, 0, 128, 4));
    try testing.expect(approxColor(light_frame.framebuffer.getPixel(170, 100), 0, 255, 0, 4));

    // Direct parser *WithScheme checks for drop-shadow, text-decoration, and text-shadow.
    const len_ctx: css_v2.LengthContext = .{};
    const flt_light = render.compositing.parseFilterWithScheme(
        "drop-shadow(2px 2px 0px light-dark(#ff0000, #0000ff))",
        layout_v2.Color.black,
        len_ctx,
        .light,
    );
    const flt_dark = render.compositing.parseFilterWithScheme(
        "drop-shadow(2px 2px 0px light-dark(#ff0000, #0000ff))",
        layout_v2.Color.black,
        len_ctx,
        .dark,
    );
    try testing.expectEqual(@as(u8, 1), flt_light.len);
    try testing.expectEqual(@as(u8, 1), flt_dark.len);
    try testing.expectEqual(@as(u8, 255), flt_light.ops[0].drop_shadow.color.r);
    try testing.expectEqual(@as(u8, 255), flt_dark.ops[0].drop_shadow.color.b);

    const td_dark = render.compositing.parseTextDecorationWithScheme(
        "underline light-dark(#112233, #445566)",
        layout_v2.Color.black,
        len_ctx,
        .{},
        .dark,
    );
    try testing.expect(td_dark.underline);
    try testing.expectEqual(@as(u8, 0x44), td_dark.color.?.r);
    try testing.expectEqual(@as(u8, 0x66), td_dark.color.?.b);

    var ts_buf: [4]render.compositing.TextShadow = undefined;
    const ts_n = render.compositing.parseTextShadowWithScheme(
        "1px 2px 0px light-dark(#102030, #abcdef)",
        layout_v2.Color.black,
        len_ctx,
        &ts_buf,
        .dark,
    );
    try testing.expectEqual(@as(usize, 1), ts_n);
    try testing.expectEqual(@as(u8, 0xab), ts_buf[0].color.r);
    try testing.expectEqual(@as(u8, 0xef), ts_buf[0].color.b);
}

test "track-bf: incremental dirty-rect parity for background-size, background-position, and color-scheme changes" {
    const allocator = testing.allocator;

    const blue_png = try makeSolidPng(allocator, 20, 10, .{ .r = 0, .g = 0, .b = 255, .a = 255 });
    defer allocator.free(blue_png);
    const resources = [_]render.ResourceEntry{
        .{ .url = "tile.png", .bytes = blue_png },
    };

    const html_a =
        \\<style>
        \\  body { margin: 0; background: #ffffff; }
        \\  #box {
        \\    position: absolute; left: 10px; top: 10px; width: 80px; height: 40px;
        \\    background-color: #eeeeee;
        \\    background-image: url("tile.png");
        \\    background-repeat: no-repeat;
        \\    background-size: fit-content(10px);
        \\    background-position: 0px 0px;
        \\  }
        \\</style>
        \\<div id="box"></div>
    ;
    const html_b =
        \\<style>
        \\  body { margin: 0; background: #ffffff; }
        \\  #box {
        \\    position: absolute; left: 10px; top: 10px; width: 80px; height: 40px;
        \\    background-color: #eeeeee;
        \\    background-image: url("tile.png");
        \\    background-repeat: no-repeat;
        \\    background-size: max-content;
        \\    background-position: 20px 10px;
        \\  }
        \\</style>
        \\<div id="box"></div>
    ;

    const opts: render.RenderOptions = .{
        .viewport_width = 120,
        .viewport_height = 80,
        .resources = &resources,
    };

    var page_a = try render.buildPage(allocator, html_a, opts);
    defer page_a.deinit();
    var page_b = try render.buildPage(allocator, html_b, opts);
    defer page_b.deinit();

    const diff_res = try render.diffDisplayLists(allocator, &page_a, &page_b, 120, 80);

    // background-size / background-position changes must NOT be skipped as unchanged.
    try testing.expect(diff_res.hasChanges());
    try testing.expect(!diff_res.dirty.isEmpty());

    var fb_inc = try render.Framebuffer.init(allocator, 120, 80);
    defer fb_inc.deinit();
    try render.rasterize(&page_a, &fb_inc, opts.background);
    try render.rasterizeDirty(&page_b, &fb_inc, opts.background, &diff_res.dirty);

    var fb_full = try render.Framebuffer.init(allocator, 120, 80);
    defer fb_full.deinit();
    try render.rasterize(&page_b, &fb_full, opts.background);

    try testing.expectEqualSlices(u8, fb_full.pixels, fb_inc.pixels);
}

test "track-bf: FailingAllocator OOM sweep across color-scheme, Color 4/5, intrinsic background-size, and diffing" {
    const allocator = testing.allocator;
    const png = try makeSolidPng(allocator, 8, 8, .{ .r = 255, .g = 128, .b = 0, .a = 255 });
    defer allocator.free(png);

    const html =
        \\<style>
        \\  body { margin: 0; color-scheme: dark; background: light-dark(#fff, #111); }
        \\  #card {
        \\    width: fit-content(60px); height: 30px;
        \\    background-image: linear-gradient(45deg, light-dark(#f00, #00f), color-mix(in srgb, #0f0 50%, #ff0));
        \\    outline: 2px solid light-dark(#000, #0ff);
        \\    box-shadow: 2px 2px 2px light-dark(#333, #ccc);
        \\  }
        \\  #bg {
        \\    width: 32px; height: 20px;
        \\    background-image: url("a.png");
        \\    background-repeat: no-repeat;
        \\    background-size: fit-content(6px);
        \\  }
        \\</style>
        \\<div id="card"></div>
        \\<div id="bg"></div>
    ;

    const OomCtx = struct {
        html: []const u8,
        png: []const u8,

        fn run(alloc: std.mem.Allocator, ctx: @This()) anyerror!void {
            const resources = [_]render.ResourceEntry{
                .{ .url = "a.png", .bytes = ctx.png },
            };
            var rendered = try render.renderPage(alloc, ctx.html, .{
                .viewport_width = 80,
                .viewport_height = 64,
                .resources = &resources,
                .color_scheme = .dark,
            });
            defer rendered.deinit();
        }
    };

    try testing.checkAllAllocationFailures(
        allocator,
        OomCtx.run,
        .{OomCtx{ .html = html, .png = png }},
    );
}
