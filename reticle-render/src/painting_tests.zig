//! Pixels as the pinned Chrome paints them. The expected values were read from
//! its screenshots of the same boxes.

const std = @import("std");
const render = @import("render");
const testing = std.testing;

const Rgb = [3]u8;

/// Sixteen pixels wide, over the whole height each.
const backdrop =
    \\<div style="left:0;top:0;width:16px;height:240px;background-color:rgb(0,255,0)"></div>
    \\<div style="left:16px;top:0;width:16px;height:240px;background-color:rgb(91,164,125)"></div>
    \\<div style="left:32px;top:0;width:16px;height:240px;background-color:rgb(247,8,193)"></div>
;

fn paint(comptime body: []const u8) !render.RenderedPage {
    return render.renderPage(testing.allocator, "<!doctype html><style>html,body{margin:0}div{position:absolute}</style>" ++ body, .{
        .viewport_width = 320,
        .viewport_height = 240,
    });
}

fn at(fb: *const render.Framebuffer, x: u32, y: u32) Rgb {
    const c = fb.getPixel(x, y);
    return .{ c.r, c.g, c.b };
}

fn expectRed(fb: *const render.Framebuffer, x: u32, y: u32, expected: []const u8) !void {
    var actual: [64]u8 = undefined;
    for (expected, 0..) |_, i| actual[i] = fb.getPixel(x + @as(u32, @intCast(i)), y).r;
    try testing.expectEqualSlices(u8, expected, actual[0..expected.len]);
}

test "painting: rounded corners have Chrome's coverage" {
    var page = try paint(
        \\<div style="left:20px;top:20px;width:120px;height:80px;border-radius:16px;background-color:#000"></div>
        \\<div style="left:160px;top:20px;width:100px;height:100px;border-radius:50%;background-color:#000"></div>
        \\<div style="left:130px;top:130px;width:150px;height:80px;border-radius:50%;background-color:#000"></div>
    );
    defer page.deinit();
    const fb = &page.framebuffer;
    const corner = [_][]const u8{
        &.{ 255, 255, 255, 255, 255, 255, 255, 255, 255, 177, 92, 49, 29, 9 },
        &.{ 255, 255, 255, 255, 255, 255, 238, 116, 12, 0, 0, 0, 0, 0 },
        &.{ 255, 255, 255, 255, 249, 141, 17, 0, 0, 0, 0, 0, 0, 0 },
        &.{ 255, 255, 255, 241, 66, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
        &.{ 255, 255, 216, 39, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
        &.{ 255, 235, 37, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
        &.{ 250, 57, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    };
    for (corner, 20..) |row, y| try expectRed(fb, 22, @intCast(y), row);
    // The other corners are no exact mirror images in Chrome either.
    try expectRed(fb, 124, 20, &.{ 10, 30, 50, 92, 178, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 });
    try expectRed(fb, 124, 21, &.{ 0, 0, 0, 0, 0, 15, 116, 238, 255, 255, 255, 255, 255, 255, 255, 255 });
    try expectRed(fb, 124, 98, &.{ 0, 0, 0, 0, 0, 15, 119, 242, 255, 255, 255, 255, 255, 255, 255, 255 });
    try expectRed(fb, 124, 99, &.{ 9, 29, 49, 92, 177, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255 });
    try expectRed(fb, 199, 20, &.{ 255, 246, 204, 165, 125, 86, 61, 45, 32, 19, 0 });
    try expectRed(fb, 195, 21, &.{ 255, 245, 184, 117, 50, 2, 0 });
    try expectRed(fb, 188, 130, &.{ 255, 226, 192, 177, 163, 150, 137, 124, 111, 98, 85, 72, 59, 45, 32, 19, 0 });
    try expectRed(fb, 181, 131, &.{ 255, 252, 217, 176, 135, 94, 53, 13, 0 });
}

test "painting: a small rounded box is blended through a mask" {
    var page = try paint(
        \\<div style="left:5px;top:5px;width:25px;height:25px;border-radius:5px;background-color:#000"></div>
        \\<div style="left:5px;top:50px;width:25px;height:25px;border-radius:2.5px;background-color:#000"></div>
        \\<div style="left:100px;top:0;width:60px;height:60px;background-color:rgb(221,34,11)"></div>
        \\<div style="left:105px;top:5px;width:25px;height:25px;border-radius:5px;background-color:rgba(200,30,70,.5)"></div>
        \\<div style="left:100px;top:100px;width:60px;height:60px;background-color:rgb(221,34,11)"></div>
        \\<div style="left:105px;top:105px;width:25px;height:25px;border-radius:5px;background-color:rgb(40,110,170)"></div>
    );
    defer page.deinit();
    const fb = &page.framebuffer;
    for ([_]Rgb{ .{ 168, 55, 56 }, .{ 76, 94, 138 } }, 107..) |expected, x| {
        try testing.expectEqual(expected, at(fb, @intCast(x), 105));
    }
    try testing.expectEqual(Rgb{ 126, 74, 94 }, at(fb, 106, 106));
    try testing.expectEqual(Rgb{ 40, 109, 169 }, at(fb, 107, 106));
    try expectRed(fb, 5, 5, &.{ 255, 255, 182, 50, 16, 0 });
    try expectRed(fb, 5, 6, &.{ 252, 121, 1, 0 });
    try expectRed(fb, 5, 7, &.{ 190, 0, 0 });
    try expectRed(fb, 5, 8, &.{ 71, 0 });
    // A larger box would round this to full coverage.
    try expectRed(fb, 7, 50, &.{ 6, 0 });
    try testing.expectEqual(Rgb{ 217, 33, 19 }, at(fb, 107, 5));
    try testing.expectEqual(Rgb{ 212, 32, 34 }, at(fb, 108, 5));
    try testing.expectEqual(Rgb{ 215, 32, 26 }, at(fb, 106, 6));
    try testing.expectEqual(Rgb{ 210, 32, 40 }, at(fb, 107, 7));
}

test "painting: translucent fills, and opacity on a single fill, round like Chrome" {
    var page = try paint(backdrop ++
        \\<div style="left:0;top:30px;width:48px;height:15px;background-color:rgba(74,182,223,.15625)"></div>
        \\<div style="left:0;top:90px;width:48px;height:15px;background-color:rgba(222,34,159,.40625)"></div>
        \\<div style="left:0;top:165px;width:48px;height:15px;background-color:rgba(151,233,79,.71875)"></div>
        \\<div style="left:0;top:50px;width:48px;height:15px;opacity:.15625;background-color:rgb(74,182,223)"></div>
        \\<div style="left:0;top:110px;width:48px;height:15px;opacity:.40625;background-color:rgb(222,34,159)"></div>
        \\<div style="left:0;top:185px;width:48px;height:15px;opacity:.71875;background-color:rgb(151,233,79)"></div>
    );
    defer page.deinit();
    const rows = [_]struct { y: u32, expected: [3]Rgb }{
        .{ .y = 35, .expected = .{ .{ 12, 244, 35 }, .{ 88, 167, 140 }, .{ 220, 35, 197 } } },
        .{ .y = 95, .expected = .{ .{ 91, 165, 65 }, .{ 145, 111, 139 }, .{ 237, 18, 179 } } },
        .{ .y = 170, .expected = .{ .{ 108, 239, 57 }, .{ 133, 213, 92 }, .{ 178, 169, 112 } } },
    };
    for (rows) |row| for (row.expected, 0..) |expected, i| {
        const x: u32 = @intCast(i * 16 + 8);
        try testing.expectEqual(expected, at(&page.framebuffer, x, row.y));
        try testing.expectEqual(expected, at(&page.framebuffer, x, row.y + 20));
    };
}

test "painting: groups and blend modes round like Chrome" {
    var page = try paint(
        \\<div style="left:0;top:0;width:16px;height:240px;background-color:rgb(39,216,17)"></div>
        \\<div style="left:16px;top:0;width:16px;height:240px;background-color:rgb(117,138,51)"></div>
        \\<div style="left:0;top:30px;width:32px;height:15px;opacity:.15625;background-color:rgb(74,182,223)"><div style="left:0;top:3px;width:32px;height:9px;background-color:rgba(10,200,90,.6)"></div></div>
        \\<div style="left:0;top:165px;width:32px;height:15px;opacity:.71875;background-color:rgb(151,233,79)"><div style="left:0;top:3px;width:32px;height:9px;background-color:rgba(10,200,90,.6)"></div></div>
        \\<div style="left:100px;top:0;width:16px;height:240px;background-color:rgb(91,164,125)"></div>
        \\<div style="left:100px;top:0;width:16px;height:48px;mix-blend-mode:multiply;background-color:rgba(200,90,30,.7)"></div>
        \\<div style="left:100px;top:48px;width:16px;height:48px;mix-blend-mode:screen;background-color:rgba(200,90,30,.7)"></div>
        \\<div style="left:100px;top:96px;width:16px;height:48px;mix-blend-mode:overlay;background-color:rgba(200,90,30,.7)"></div>
        \\<div style="left:100px;top:144px;width:16px;height:48px;mix-blend-mode:darken;background-color:rgba(200,90,30,.7)"></div>
        \\<div style="left:100px;top:192px;width:16px;height:48px;mix-blend-mode:lighten;background-color:rgba(200,90,30,.7)"></div>
    );
    defer page.deinit();
    const fb = &page.framebuffer;
    try testing.expectEqual(Rgb{ 44, 210, 49 }, at(fb, 8, 31));
    try testing.expectEqual(Rgb{ 38, 212, 37 }, at(fb, 8, 37));
    try testing.expectEqual(Rgb{ 110, 145, 78 }, at(fb, 24, 31));
    try testing.expectEqual(Rgb{ 103, 146, 65 }, at(fb, 24, 37));
    try testing.expectEqual(Rgb{ 119, 228, 61 }, at(fb, 8, 166));
    try testing.expectEqual(Rgb{ 58, 213, 65 }, at(fb, 8, 172));
    try testing.expectEqual(Rgb{ 80, 191, 75 }, at(fb, 24, 172));
    const blended = [_]Rgb{ .{ 77, 90, 48 }, .{ 181, 186, 136 }, .{ 127, 145, 58 }, .{ 91, 112, 58 }, .{ 167, 164, 125 } };
    for (blended, 0..) |expected, i| try testing.expectEqual(expected, at(fb, 108, @intCast(i * 48 + 20)));
}

test "painting: blending does not see the canvas below the page" {
    var page = try paint(
        \\<div style="left:0;top:0;width:60px;height:40px;opacity:.25;background-color:rgb(74,182,223)"><div style="left:0;top:0;width:10px;height:10px;background-color:#000"></div></div>
        \\<div style="left:100px;top:0;width:20px;height:40px;mix-blend-mode:screen;background-color:rgb(200,90,30)"></div>
    );
    defer page.deinit();
    try testing.expectEqual(Rgb{ 209, 237, 247 }, at(&page.framebuffer, 30, 10));
    try testing.expectEqual(Rgb{ 200, 90, 30 }, at(&page.framebuffer, 110, 10));

    // A background on the page is part of the root group.
    var filled = try paint(
        \\<style>body{background-color:#fff}</style>
        \\<div style="left:100px;top:0;width:20px;height:40px;mix-blend-mode:screen;background-color:rgb(200,90,30)"></div>
    );
    defer filled.deinit();
    try testing.expectEqual(Rgb{ 255, 255, 255 }, at(&filled.framebuffer, 110, 10));
}

test "painting: gradients are dithered like Chrome's" {
    var page = try paint("<div style=\"left:0;top:60px;width:320px;height:60px;background-image:linear-gradient(to right,rgb(255,0,40),rgb(0,130,250))\"></div>");
    defer page.deinit();
    const expected = [_][8]Rgb{
        .{ .{ 174, 40, 105 }, .{ 174, 42, 107 }, .{ 173, 41, 107 }, .{ 173, 43, 108 }, .{ 171, 42, 108 }, .{ 171, 43, 110 }, .{ 170, 43, 110 }, .{ 170, 44, 111 } },
        .{ .{ 175, 41, 106 }, .{ 174, 41, 106 }, .{ 174, 42, 107 }, .{ 172, 42, 108 }, .{ 172, 42, 109 }, .{ 171, 43, 109 }, .{ 170, 43, 110 }, .{ 169, 44, 111 } },
        .{ .{ 175, 41, 106 }, .{ 175, 42, 107 }, .{ 173, 41, 107 }, .{ 173, 42, 108 }, .{ 171, 42, 108 }, .{ 171, 43, 110 }, .{ 170, 43, 109 }, .{ 170, 44, 111 } },
    };
    for (expected, [_]u32{ 60, 61, 66 }) |row, y| {
        for (row, 100..) |v, x| try testing.expectEqual(v, at(&page.framebuffer, @intCast(x), y));
    }
}

test "painting: boxes snap to whole pixels and thin ones keep one" {
    var page = try paint(
        \\<div style="left:10.5px;top:10.25px;width:100px;height:50px;background-color:#000"></div>
        \\<div style="left:10px;top:80.5px;width:200px;height:.6px;background-color:#000"></div>
        \\<div style="left:230.4px;top:20px;width:1.2px;height:100px;background-color:#000"></div>
    );
    defer page.deinit();
    const fb = &page.framebuffer;
    try expectRed(fb, 10, 10, &.{ 255, 0 });
    try expectRed(fb, 109, 59, &.{ 0, 0, 255 });
    try expectRed(fb, 50, 60, &.{255});
    try expectRed(fb, 50, 9, &.{255});
    try expectRed(fb, 50, 80, &.{255});
    try expectRed(fb, 50, 81, &.{0});
    try expectRed(fb, 50, 82, &.{255});
    try expectRed(fb, 229, 50, &.{ 255, 0, 0, 255 });
}

test "painting: a rounded clip follows the inner side of the border" {
    var page = try paint(
        \\<div style="left:20px;top:20px;width:120px;height:80px;border-radius:16px;overflow:hidden"><div style="left:0;top:0;width:120px;height:80px;background-color:#000"></div></div>
        \\<div style="left:160px;top:20px;width:80px;height:80px;border:20px solid #0c0;border-radius:20px;overflow:hidden"><div style="left:0;top:0;width:80px;height:80px;background-color:#000"></div></div>
    );
    defer page.deinit();
    const fb = &page.framebuffer;
    try expectRed(fb, 29, 20, &.{ 255, 255, 177, 92, 49, 29, 9, 0 });
    // The border is as wide as the corner is round, so its inner side is square.
    try testing.expectEqual(Rgb{ 0, 0, 0 }, at(fb, 180, 40));
    try testing.expectEqual(Rgb{ 0, 204, 0 }, at(fb, 179, 40));
}

const mixed =
    \\<style>html,body{margin:0}div{position:absolute}</style>
    \\<div style="left:20px;top:20px;width:120px;height:80px;border-radius:16px;overflow:hidden;background-image:linear-gradient(30deg,red,blue)"><div style="left:10px;top:-10px;width:200px;height:60px;border-radius:20px;opacity:.5;background-color:#0c0"></div></div>
    \\<div style="left:90px;top:60px;width:100px;height:100px;border:6px solid rgba(0,0,0,.5);border-radius:50%;background-color:rgba(200,30,70,.5)"></div>
    \\<div style="left:150px;top:10px;width:20px;height:20px;border-radius:7px;background-color:#069"></div>
;

test "painting: a repainted rectangle equals the same part of a full repaint" {
    const options: render.RenderOptions = .{ .viewport_width = 220, .viewport_height = 180 };
    var page = try render.renderPage(testing.allocator, mixed, options);
    defer page.deinit();
    var again: render.Framebuffer = try .init(testing.allocator, 220, 180);
    defer again.deinit();
    try render.rasterize(&page.page, &again, options.background);
    for ([_][4]u32{ .{ 17, 17, 38, 26 }, .{ 100, 63, 113, 103 }, .{ 31, 95, 131, 102 }, .{ 155, 9, 158, 39 } }) |r| {
        for (r[1]..r[3]) |y| for (r[0]..r[2]) |x| {
            again.pixels[(y * 220 + x) * 4] ^= 0x55;
        };
        var region: render.DirtyRegion = .{};
        region.addRect(.{ .x0 = @intCast(r[0]), .y0 = @intCast(r[1]), .x1 = @intCast(r[2]), .y1 = @intCast(r[3]) }, .full(220, 180));
        try render.rasterizeDirty(&page.page, &again, options.background, &region);
        try testing.expectEqualSlices(u8, page.framebuffer.pixels, again.pixels);
    }
}

test "painting: running out of memory frees clips and borders" {
    var page = try render.renderPage(testing.allocator, mixed, .{ .viewport_width = 220, .viewport_height = 180 });
    defer page.deinit();
    const Case = struct {
        fn run(allocator: std.mem.Allocator, built: *const render.PageContext) !void {
            var fb: render.Framebuffer = try .init(allocator, 220, 180);
            defer fb.deinit();
            try render.rasterize(built, &fb, .{ .r = 255, .g = 255, .b = 255, .a = 255 });
        }
    };
    try testing.checkAllAllocationFailures(testing.allocator, Case.run, .{&page.page});
}

test "painting: extreme boxes stay inside the picture" {
    var page = try paint(
        \\<div style="left:-1e30px;top:5px;width:1e30px;height:20px;border-radius:9px;background-color:#000"></div>
        \\<div style="left:-9000px;top:30px;width:20000px;height:20px;border-radius:9px;background-color:#000"></div>
        \\<div style="left:20px;top:-7000px;width:3000px;height:7100px;border-radius:50%;overflow:hidden;border:1px solid #000"><div style="left:0;top:0;width:9e9px;height:9e9px;background-color:#111"></div></div>
        \\<div style="left:0;top:0;width:30px;height:30px;transform:translate(1e30px,-1e30px);border-radius:9px;background-color:#000"></div>
        \\<div style="left:200px;top:200px;width:1px;height:1px;border-radius:9e9px;background-color:#000"></div>
        \\<div style="left:60px;top:200px;width:2px;height:30px;border-radius:.01px 1px 9px 0;background-color:#000"></div>
    );
    defer page.deinit();
    try expectRed(&page.framebuffer, 50, 40, &.{ 0, 0, 0 });
    try expectRed(&page.framebuffer, 5, 100, &.{ 255, 255, 255 });
}

test "painting: a transparent gradient leaves the picture alone" {
    const nearly_clear: render.RenderOptions = .{ .viewport_width = 100, .viewport_height = 60, .background = .{ .r = 100, .g = 0, .b = 0, .a = 1 } };
    var page = try render.renderPage(testing.allocator,
        \\<style>html,body{margin:0}div{position:absolute;left:5px;width:20px;height:20px;background-image:linear-gradient(transparent,transparent)}</style>
        \\<div style="top:5px"></div><div style="top:30px;transform:rotate(9deg)"></div><div style="top:5px;left:40px;border-radius:8px"></div>
    , nearly_clear);
    defer page.deinit();
    var blank: render.Framebuffer = try .init(testing.allocator, 100, 60);
    defer blank.deinit();
    blank.clear(nearly_clear.background);
    try testing.expectEqualSlices(u8, blank.pixels, page.framebuffer.pixels);
}

test "painting: a group without a surface does not isolate from the canvas" {
    const red: render.RenderOptions = .{ .viewport_width = 60, .viewport_height = 40, .background = .{ .r = 200, .g = 0, .b = 0, .a = 255 } };
    var page = try render.renderPage(testing.allocator,
        \\<style>html,body{margin:0}div{width:40px;height:20px;mix-blend-mode:multiply;background-color:#0f0}</style><div></div>
    , red);
    defer page.deinit();
    try testing.expectEqual(Rgb{ 0, 255, 0 }, at(&page.framebuffer, 10, 10));
    const commands = &page.page.render_list.commands;
    var push = for (commands.items) |cmd| {
        if (cmd.kind == .push_layer) break cmd;
    } else return error.NoLayer;
    push.blend_mode = .normal;
    var pop = push;
    pop.kind = .pop_layer;
    try commands.insert(testing.allocator, 0, push);
    try commands.append(testing.allocator, pop);
    try render.rasterize(&page.page, &page.framebuffer, red.background);
    try testing.expectEqual(Rgb{ 0, 255, 0 }, at(&page.framebuffer, 10, 10));
}
