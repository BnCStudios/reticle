//! Pictures of a part of a document.

const std = @import("std");
const render = @import("render");
const testing = std.testing;

const options: render.RenderOptions = .{ .viewport_width = 40, .viewport_height = 30 };
const page_html =
    \\<!doctype html><style>html,body{margin:0}div{position:absolute}</style>
    \\<div style="left:0;top:0;width:10px;height:10px;background-color:red"></div>
    \\<div style="left:30px;top:20px;width:20px;height:40px;background-color:rgba(0,0,255,.5)"></div>
    \\<div style="left:0;top:90px;width:10px;height:10px;transform:translate(5px,0);background-color:lime"></div>
;

fn colorAt(pixels: []const u8, width: usize, x: usize, y: usize) ![]const u8 {
    const p = pixels[(y * width + x) * 4 ..][0..4];
    const names = [_]struct { [4]u8, []const u8 }{
        .{ .{ 255, 0, 0, 255 }, "red" },
        .{ .{ 0, 255, 0, 255 }, "lime" },
        .{ .{ 255, 255, 255, 255 }, "white" },
    };
    for (names) |name| if (std.mem.eql(u8, &name[0], p)) return name[1];
    return if (p[2] == 255 and p[0] == p[1]) "blue" else "other";
}

test "a picture of a part has the pixels of the whole" {
    var page = try render.renderPage(testing.allocator, page_html, options);
    defer page.deinit();
    const part = try render.picture.paint(testing.allocator, &page.page, .{ .x = 25, .y = 15, .width = 15, .height = 15 }, options.background);
    defer testing.allocator.free(part);
    for (0..15) |y| {
        const whole = page.framebuffer.pixels[((15 + y) * 40 + 25) * 4 ..][0 .. 15 * 4];
        try testing.expectEqualSlices(u8, whole, part[y * 15 * 4 ..][0 .. 15 * 4]);
    }
}

test "a picture of a document shows what the window does not" {
    var page = try render.renderPage(testing.allocator, page_html, options);
    defer page.deinit();
    const all = try render.picture.paintDocument(testing.allocator, &page.page, .{ .x = 0, .y = 0, .width = 60, .height = 100 }, options.background);
    defer testing.allocator.free(all);
    try testing.expectEqualStrings("red", try colorAt(all, 60, 5, 5));
    try testing.expectEqualStrings("blue", try colorAt(all, 60, 45, 55));
    try testing.expectEqualStrings("lime", try colorAt(all, 60, 10, 95));
    try testing.expectEqualStrings("white", try colorAt(all, 60, 2, 95));

    // The window shows what it did.
    const window = try render.picture.paint(testing.allocator, &page.page, .{ .x = 0, .y = 0, .width = 40, .height = 30 }, options.background);
    defer testing.allocator.free(window);
    try testing.expectEqualSlices(u8, page.framebuffer.pixels, window);
}

test "a picture of a document whose window does not scroll" {
    var page = try render.renderPage(testing.allocator, "<style>html{overflow:hidden}</style>" ++ page_html, options);
    defer page.deinit();
    const all = try render.picture.paintDocument(testing.allocator, &page.page, .{ .x = 0, .y = 0, .width = 60, .height = 100 }, options.background);
    defer testing.allocator.free(all);
    try testing.expectEqualStrings("blue", try colorAt(all, 60, 45, 55));
    try testing.expectEqualStrings("lime", try colorAt(all, 60, 10, 95));
}

test "a picture larger than a tile has no seams" {
    const wide = "<!doctype html><style>html,body{margin:0}</style><div style=\"width:4110px;height:4px;background-color:red\"></div>";
    var page = try render.renderPage(testing.allocator, wide, options);
    defer page.deinit();
    const all = try render.picture.paintDocument(testing.allocator, &page.page, .{ .x = 0, .y = 0, .width = 4120, .height = 4 }, options.background);
    defer testing.allocator.free(all);
    for (4090..4110) |x| try testing.expectEqualStrings("red", try colorAt(all, 4120, x, 3));
    try testing.expectEqualStrings("white", try colorAt(all, 4120, 4110, 3));
}

test "a picture that would be too large is refused" {
    var page = try render.renderPage(testing.allocator, page_html, options);
    defer page.deinit();
    for ([_][2]u32{ .{ 0, 1 }, .{ 1, 0 }, .{ 16385, 1 }, .{ 1, 16385 }, .{ 8192, 4097 } }) |size| {
        try testing.expectError(error.InvalidDimensions, render.picture.paint(testing.allocator, &page.page, .{ .x = 0, .y = 0, .width = size[0], .height = size[1] }, options.background));
    }
}

test "visible pair skips duplicate pictures and respects nested clips" {
    var handles: [3]u8 = .{ 0, 1, 2 };
    var pictures: [3]render.Picture = undefined;
    for (&pictures, &handles) |*image, *handle| image.* = .{ .later = .{
        .width = 512,
        .height = 512,
        .picture = .{ .handle = handle, .hash = handle.* },
    } };
    var page = try render.buildPage(testing.allocator,
        \\<style>body{margin:0}img{width:8px;height:8px;display:block}
        \\div{width:5px;height:5px;overflow:hidden}div img{margin-left:10px}</style>
        \\<img data-p=0><img data-p=0 style="width:17px"><div><img data-p=1></div><img data-p=2 style="width:12px;object-fit:cover">
    , .{ .viewport_width = 40, .viewport_height = 30, .pictures = .{ .attribute = "data-p", .items = &pictures } });
    defer page.deinit();
    var part: render.picture.Part = .{ .x = 0, .y = 0, .width = 40, .height = 30 };
    const pair = render.picture.visiblePair(&page, part, 512 * 512) orelse return error.NoPair;
    try testing.expect(pair[0].handle == @as(*anyopaque, &handles[0]));
    try testing.expect(pair[1].handle == @as(*anyopaque, &handles[2]));
    try testing.expectEqual(render.Loader.Size{ .width = 8, .height = 8 }, pair[0].size);
    try testing.expectEqual(render.Loader.Size{ .width = 12, .height = 12 }, pair[1].size);
    try testing.expect(render.picture.visiblePair(&page, part, 512 * 512 + 1) == null);
    part.height = 21;
    try testing.expect(render.picture.visiblePair(&page, part, 1) == null);
    part.height = 30;
    part.y = 1;
    try testing.expect(render.picture.visiblePair(&page, part, 1) == null);
}
