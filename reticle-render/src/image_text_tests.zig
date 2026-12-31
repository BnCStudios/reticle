const std = @import("std");
const render = @import("render");
const test_support = @import("test_support.zig");

const makeChecker2x2Png = test_support.makeChecker2x2Png;
const makeWide4x2Png = test_support.makeWide4x2Png;

test "elements show the pictures that the caller numbered" {
    const html =
        \\<!doctype html><style>body { margin: 0 } img { display: block } #c { width: 10px; height: 10px }</style>
        \\<img id=a x-picture=0><img id=b x-picture=1><img id=c x-picture="" src="checker.png">
    ;
    const checker_png = try makeChecker2x2Png(std.testing.allocator);
    defer std.testing.allocator.free(checker_png);
    const blue: [12][4]u8 = @splat(.{ 0, 0, 255, 255 });
    var rendered = try render.renderPage(std.testing.allocator, html, .{
        .viewport_width = 40,
        .viewport_height = 40,
        .resources = &.{.{ .url = "checker.png", .bytes = checker_png }},
        .pictures = .{ .attribute = "x-picture", .items = &.{
            .{ .pixels = .{ .width = 4, .height = 3, .bytes = @ptrCast(&blue) } },
            .{ .svg = "<svg xmlns='http://www.w3.org/2000/svg' width='8' height='8'><rect width='8' height='8' fill='#ff0000'/></svg>" },
        } },
    });
    defer rendered.deinit();
    for ([_]struct { u32, u32, [3]u8 }{
        .{ 3, 2, .{ 0, 0, 255 } },
        .{ 4, 2, .{ 255, 255, 255 } },
        .{ 7, 4, .{ 255, 0, 0 } },
        .{ 8, 4, .{ 255, 255, 255 } },
        .{ 2, 10, .{ 255, 0, 0 } },
        .{ 2, 13, .{ 255, 255, 255 } },
    }) |spot| {
        const pixel = rendered.framebuffer.getPixel(spot[0], spot[1]);
        try std.testing.expectEqual(spot[2], .{ pixel.r, pixel.g, pixel.b });
    }
}

/// A picture is one colour, four pixels wide.
const Lazy = struct {
    asked: usize = 0,
    pixels: [4][4]u8 = undefined,

    fn load(ctx: *anyopaque, handle: *anyopaque) error{OutOfMemory}!?render.Pixels {
        const self: *Lazy = @ptrCast(@alignCast(ctx));
        const color: *const [4]u8 = @ptrCast(handle);
        self.asked += 1;
        if (color[3] == 0) return null;
        self.pixels = @splat(color.*);
        return .{ .width = 4, .height = 1, .bytes = @ptrCast(&self.pixels) };
    }
};

test "the pixels of a picture are made when it is painted" {
    const html = "<!doctype html><style>body { margin: 0 } img { display: block }</style><img x-picture=0><img x-picture=1><img x-picture=2><p style='height:40px'><img x-picture=0>";
    var colors: [4][4]u8 = .{ .{ 255, 0, 0, 255 }, .{ 0, 0, 255, 255 }, .{ 0, 0, 0, 0 }, .{ 0, 255, 0, 255 } };
    var lazy: Lazy = .{};
    var pages: [2]render.PageContext = undefined;
    for (&pages, [2]usize{ 0, 3 }) |*page, first| {
        var items: [3]render.Picture = undefined;
        for (&items, [_]usize{ first, 1, 2 }) |*item, i| item.* = .{ .later = .{ .width = 8, .height = 2, .picture = .{ .handle = &colors[i], .hash = i } } };
        page.* = try render.buildPage(std.testing.allocator, html, .{
            .viewport_width = 20,
            .viewport_height = 20,
            .pictures = .{ .attribute = "x-picture", .items = &items, .loader = .{ .ctx = &lazy, .load = Lazy.load } },
        });
    }
    defer for (&pages) |*page| page.deinit();
    try std.testing.expectEqual(0, lazy.asked);
    var fb = try render.Framebuffer.init(std.testing.allocator, 20, 20);
    defer fb.deinit();
    try render.rasterize(&pages[0], &fb, .white);
    // Not for the one below the screen.
    try std.testing.expectEqual(3, lazy.asked);
    for ([_]struct { u32, u32, [3]u8 }{ .{ 7, 1, .{ 255, 0, 0 } }, .{ 8, 1, .{ 255, 255, 255 } }, .{ 7, 3, .{ 0, 0, 255 } }, .{ 7, 5, .{ 255, 255, 255 } } }) |spot| {
        const pixel = fb.getPixel(spot[0], spot[1]);
        try std.testing.expectEqual(spot[2], .{ pixel.r, pixel.g, pixel.b });
    }
    // Another picture of the same size is a change.
    const diff = try render.diffDisplayLists(std.testing.allocator, &pages[0], &pages[1], 20, 20);
    try render.rasterizeDirty(&pages[1], &fb, .white, &diff.dirty);
    const pixel = fb.getPixel(7, 1);
    try std.testing.expectEqual([3]u8{ 0, 255, 0 }, .{ pixel.r, pixel.g, pixel.b });
}

test "deferred images request the transformed fitted size and keep their intrinsic aspect ratio" {
    const Size = render.Loader.Size;
    const Source = struct {
        fn load(_: *anyopaque, _: *anyopaque) error{OutOfMemory}!?render.Pixels {
            return null;
        }

        fn loadSized(_: *anyopaque, handle: *anyopaque, size: Size) error{OutOfMemory}!?render.Pixels {
            const asked: *Size = @ptrCast(@alignCast(handle));
            asked.* = size;
            return .{ .width = 1, .height = 1, .bytes = &.{ 0, 255, 0, 255 } };
        }
    };
    var asked: [2]Size = @splat(.{ .width = 0, .height = 0 });
    var pictures: [2]render.Picture = undefined;
    for (&pictures, &asked, 0..) |*image, *size, i| image.* = .{ .later = .{
        .width = 200,
        .height = 100,
        .picture = .{ .handle = size, .hash = i },
    } };
    // The SVG wraps the loader. The first picture extends outside the viewport.
    var shown = try render.renderPage(std.testing.allocator,
        \\<style>body{margin:0}img{position:absolute;left:0;top:0;width:16px;height:16px}</style>
        \\<img x-picture=0 style="object-fit:contain;transform-origin:0 0;transform:scale(2, 1.5)">
        \\<img x-picture=1 style="top:25px;image-rendering:pixelated">
        \\<svg width="1" height="1"></svg>
    , .{
        .viewport_width = 20,
        .viewport_height = 40,
        .pictures = .{ .attribute = "x-picture", .items = &pictures, .loader = .{ .ctx = &asked, .load = Source.load, .loadSized = Source.loadSized } },
    });
    defer shown.deinit();
    try std.testing.expectEqual(Size{ .width = 32, .height = 12 }, asked[0]);
    try std.testing.expectEqual(Size{ .width = 200, .height = 100 }, asked[1]);
    // The decoded square still occupies the middle half of the box.
    try std.testing.expectEqual(255, shown.framebuffer.getPixel(10, 5).r);
    try std.testing.expectEqual(0, shown.framebuffer.getPixel(10, 6).r);
}

test "the corners of a picture are smoothed as in Chrome" {
    const html =
        \\<!doctype html><style>body { margin: 0 } img { position: absolute; top: 10px; width: 60px; height: 60px; border-radius: 12px }</style>
        \\<img style="left: 10px" x-picture=0><img style="left: 80px; transform: translate(10px, 0)" x-picture=0>
    ;
    const black: [4][4]u8 = @splat(.{ 0, 0, 0, 255 });
    var rendered = try render.renderPage(std.testing.allocator, html, .{
        .viewport_width = 160,
        .viewport_height = 80,
        .pictures = .{ .attribute = "x-picture", .items = &.{.{ .pixels = .{ .width = 2, .height = 2, .bytes = @ptrCast(&black) } }} },
    });
    defer rendered.deinit();
    const expected = [_][10]u8{
        .{ 255, 255, 255, 255, 255, 255, 255, 240, 161, 79 },
        .{ 255, 255, 255, 255, 255, 232, 110, 8, 0, 0 },
        .{ 255, 255, 255, 255, 179, 14, 0, 0, 0, 0 },
        .{ 255, 255, 254, 127, 1, 0, 0, 0, 0, 0 },
        .{ 255, 255, 163, 0, 0, 0, 0, 0, 0, 0 },
    };
    for ([_]u32{ 10, 90 }) |left| for (expected, 10..) |row, y| for (row, left..) |level, x| {
        const pixel = rendered.framebuffer.getPixel(@intCast(x), @intCast(y));
        std.testing.expectEqual([3]u8{ level, level, level }, .{ pixel.r, pixel.g, pixel.b }) catch |err| {
            std.debug.print("at {d}, {d}\n", .{ x, y });
            return err;
        };
    };
}

test "a picture ends at the inner side of a round border and of the padding" {
    const html =
        \\<!doctype html><style>body { margin: 0 } img { position: absolute; top: 10px; width: 60px; height: 60px; border-radius: 12px; box-sizing: border-box }</style>
        \\<img style="left: 10px; border: 3px solid #f00" x-picture=0><img style="left: 80px; padding: 3px; background: #f00" x-picture=0><img style="left: 150px; padding: 12px; background: #f00" x-picture=0>
    ;
    const black: [4][4]u8 = @splat(.{ 0, 0, 0, 255 });
    var rendered = try render.renderPage(std.testing.allocator, html, .{
        .viewport_width = 220,
        .viewport_height = 80,
        .pictures = .{ .attribute = "x-picture", .items = &.{.{ .pixels = .{ .width = 2, .height = 2, .bytes = @ptrCast(&black) } }} },
    });
    defer rendered.deinit();
    // Red up to the inner side, and black from there on. With the corners of the outer side, white shows between.
    for ([_]u32{ 10, 80 }) |left| for ([_][2]u32{ .{ 8, 3 }, .{ 6, 4 }, .{ 5, 5 }, .{ 4, 7 }, .{ 7, 7 } }, [_]u8{ 255, 255, 230, 140, 0 }, [_]u8{ 160, 200, 160, 70, 0 }) |at, most, least| {
        const pixel = rendered.framebuffer.getPixel(@intCast(left + at[0]), @intCast(10 + at[1]));
        try std.testing.expect(pixel.g < 90 and pixel.r <= most and pixel.r >= least);
    };
    // Nothing is left of the corners inside so much padding.
    const corner = rendered.framebuffer.getPixel(162, 22);
    try std.testing.expectEqual([3]u8{ 0, 0, 0 }, .{ corner.r, corner.g, corner.b });
}

test "image resampling (nearest vs bilinear), object-fit, object-position, and rounded-corner image clipping" {
    const allocator = std.testing.allocator;
    const checker_png = try makeChecker2x2Png(allocator);
    defer allocator.free(checker_png);
    const wide_png = try makeWide4x2Png(allocator);
    defer allocator.free(wide_png);

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; position: relative; }
        \\  #near { position: absolute; left: 10px; top: 10px; width: 40px; height: 40px; image-rendering: pixelated; }
        \\  #bilerp { position: absolute; left: 60px; top: 10px; width: 40px; height: 40px; image-rendering: auto; }
        \\  #contain { position: absolute; left: 110px; top: 10px; width: 40px; height: 40px; object-fit: contain; object-position: center; background-color: #dddddd; }
        \\  #cover { position: absolute; left: 160px; top: 10px; width: 20px; height: 40px; object-fit: cover; object-position: left center; }
        \\  #roundimg { position: absolute; left: 10px; top: 60px; width: 40px; height: 40px; border-radius: 20px; image-rendering: pixelated; }
        \\</style></head><body>
        \\  <img id="near" src="checker.png" />
        \\  <img id="bilerp" src="checker.png" />
        \\  <img id="contain" src="wide.png" />
        \\  <img id="cover" src="wide.png" />
        \\  <img id="roundimg" src="checker.png" />
        \\</body></html>
    ;

    const resources = [_]render.ResourceEntry{
        .{ .url = "checker.png", .bytes = checker_png },
        .{ .url = "wide.png", .bytes = wide_png },
    };

    var rendered = try render.renderPage(allocator, html, .{
        .viewport_width = 200,
        .viewport_height = 120,
        .resources = &resources,
    });
    defer rendered.deinit();

    // Nearest (pixelated): pixel right next to center seam (29, 20) is pure red (255,0,0), no blending.
    const p_near = rendered.framebuffer.getPixel(29, 20);
    try std.testing.expectEqual(@as(u8, 255), p_near.r);
    try std.testing.expectEqual(@as(u8, 0), p_near.g);

    // Bilinear (auto): pixel right next to center seam (79, 20) blends red & green -> both R and G > 80.
    const p_bi = rendered.framebuffer.getPixel(79, 20);
    try std.testing.expect(p_bi.r > 80 and p_bi.g > 80);

    // object-fit: contain on 4x2 image in 40x40 box -> centered 40x20 band (y=20..40); top letterbox (130, 12) stays #dddddd.
    const p_lb = rendered.framebuffer.getPixel(130, 12);
    try std.testing.expectEqual(@as(u8, 0xdd), p_lb.r);
    const p_in = rendered.framebuffer.getPixel(120, 30);
    try std.testing.expectEqual(@as(u8, 255), p_in.r);

    // object-fit: cover with object-position: left center on 4x2 in 20x40 -> scaled to 80x40 aligned left -> visible [0..20] is all red!
    const p_cov = rendered.framebuffer.getPixel(175, 30);
    try std.testing.expectEqual(@as(u8, 255), p_cov.r);
    try std.testing.expectEqual(@as(u8, 0), p_cov.b);

    // Rounded-corner image clipping: top-left corner (11, 61) outside circle radius 20 stays white; center-left (20, 70) is red.
    const p_rc_out = rendered.framebuffer.getPixel(11, 61);
    try std.testing.expectEqual(@as(u8, 255), p_rc_out.r);
    try std.testing.expectEqual(@as(u8, 255), p_rc_out.g);
    const p_rc_in = rendered.framebuffer.getPixel(20, 70);
    try std.testing.expectEqual(@as(u8, 255), p_rc_in.r);
    try std.testing.expectEqual(@as(u8, 0), p_rc_in.g);
}

test "text polish (text-decoration, sharp & blurred text-shadow, text-overflow: ellipsis)" {
    const allocator = std.testing.allocator;

    const html_dec =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #u { margin-left: 10px; margin-top: 10px; font-size: 20px; color: #000000; text-decoration: underline line-through #ff0000 2px; }
        \\  #sh { margin-left: 10px; margin-top: 10px; font-size: 20px; color: #000000; text-shadow: 0px 8px 0px #0000ff, 0px 12px 3px rgba(0, 200, 0, 0.8); }
        \\</style></head><body>
        \\  <div id="u">HELLO</div>
        \\  <div id="sh">HI</div>
        \\</body></html>
    ;

    var rendered = try render.renderPage(allocator, html_dec, .{ .viewport_width = 160, .viewport_height = 100 });
    defer rendered.deinit();

    // Count red decoration pixels (underline + line-through) and blue/green shadow pixels.
    var red_px: usize = 0;
    var blue_px: usize = 0;
    var green_px: usize = 0;
    var y: u32 = 0;
    while (y < rendered.framebuffer.height) : (y += 1) {
        var x: u32 = 0;
        while (x < rendered.framebuffer.width) : (x += 1) {
            const c = rendered.framebuffer.getPixel(x, y);
            if (c.r > 200 and c.g < 40 and c.b < 40) red_px += 1;
            if (c.b > 200 and c.r < 40 and c.g < 40) blue_px += 1;
            if (c.g > 100 and @as(u16, c.g) > @as(u16, c.r) + 30 and @as(u16, c.g) > @as(u16, c.b) + 30) green_px += 1;
        }
    }
    try std.testing.expect(red_px >= 40);
    try std.testing.expect(blue_px >= 10);
    try std.testing.expect(green_px >= 10);

    // text-overflow: ellipsis must differ from text-overflow: clip when overflowing a narrow box.
    const html_clip =
        \\<style>body{margin:0;background:#fff} #t{width:48px;overflow:hidden;white-space:nowrap;text-overflow:clip;font-size:16px;color:#000}</style>
        \\<div id="t">ABCDEFGHIJKLMNOP</div>
    ;
    const html_ell =
        \\<style>body{margin:0;background:#fff} #t{width:48px;overflow:hidden;white-space:nowrap;text-overflow:ellipsis;font-size:16px;color:#000}</style>
        \\<div id="t">ABCDEFGHIJKLMNOP</div>
    ;
    var r_clip = try render.renderPage(allocator, html_clip, .{ .viewport_width = 80, .viewport_height = 40 });
    defer r_clip.deinit();
    var r_ell = try render.renderPage(allocator, html_ell, .{ .viewport_width = 80, .viewport_height = 40 });
    defer r_ell.deinit();

    try std.testing.expect(!std.mem.eql(u8, r_clip.framebuffer.pixels, r_ell.framebuffer.pixels));
}

test "an SVG image has the size it says, or the one that fits 300 by 150" {
    const a = std.testing.allocator;
    for ([_]struct { []const u8, ?[2]u32 }{
        .{ "<svg/>", .{ 300, 150 } },
        .{ "<svg width='400%' height='10%'/>", .{ 300, 150 } },
        .{ "<svg width='60'/>", .{ 60, 150 } },
        .{ "<svg height='60'/>", .{ 300, 60 } },
        .{ "<svg viewBox='0 0 600 200'/>", .{ 300, 100 } },
        .{ "<svg viewBox='0 0 200 600'/>", .{ 50, 150 } },
        .{ "<svg width='60' viewBox='0 0 600 200'/>", .{ 60, 20 } },
        .{ "<svg height='60' viewBox='0 0 600 200'/>", .{ 180, 60 } },
        .{ "<svg width='60' height='40' viewBox='0 0 600 200'/>", .{ 60, 40 } },
        // Too large to draw, and a drawing that fails.
        .{ "<svg width='100000' height='90000'/>", .{ 100000, 90000 } },
        .{ "<svg width='8' height='4'><g id='a'><use href='#a'/></g></svg>", .{ 8, 4 } },
        .{ "<html/>", null },
    }) |case| try std.testing.expectEqual(case[1], try render.svgSize(a, case[0]));
}
