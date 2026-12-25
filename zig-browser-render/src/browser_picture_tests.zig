//! What the browser itself paints on form controls, against pictures that Chrome made of it.

const std = @import("std");
const media = @import("media");
const render = @import("render");

const testing = std.testing;

fn painted(html: []const u8, message: ?[]const u8) !render.Framebuffer {
    var page = try render.buildPage(testing.allocator, html, .{ .viewport_width = 320, .viewport_height = 240 });
    defer page.deinit();
    for (page.fields.items) |*field| field.buttons_shown = true;
    if (message) |text| page.notice = try .init(&page, page.findLayoutNodeById("f").?, .{ 320, 240 }, text, "");
    try page.rebuildRenderList();
    var fb = try render.Framebuffer.init(testing.allocator, 320, 240);
    errdefer fb.deinit();
    try render.rasterize(&page, &fb, .white);
    return fb;
}

/// Counts the pixels of `area` that are more than `slack` away from those of `chrome` at `from`.
fn different(fb: *const render.Framebuffer, area: [4]usize, chrome: anytype, from: [2]usize, slack: u8) usize {
    var count: usize = 0;
    for (0..area[3]) |y| for (0..area[2]) |x| {
        const ours = fb.pixels[((area[1] + y) * fb.width + area[0] + x) * 4 ..][0..3];
        const theirs = chrome.pixels[((from[1] + y) * chrome.width + from[0] + x) * 4 ..][0..3];
        for (ours, theirs) |a, b| if (@max(a, b) - @min(a, b) > slack) {
            count += 1;
            break;
        };
    };
    return count;
}

test "the cross of a search field is scaled as in Chrome" {
    const chrome = try media.decodeImage(testing.allocator, @embedFile("pictures/test_crosses.png"), .{});
    defer testing.allocator.free(chrome.pixels);
    var wrong = false;
    for ([_][]const u8{ "8", "10", "11", "12", "13.3333", "14", "16", "18", "20", "22", "24", "26", "28", "30" }, 0..) |size, i| {
        const html = try std.fmt.allocPrint(testing.allocator, "<body style='margin: 0'><input id=f type=search value=a style='position: absolute; left: 20px; top: 20px; width: 120px; height: 50px; border: 0; padding: 0; font-size: {s}px'>", .{size});
        defer testing.allocator.free(html);
        var fb = try painted(html, null);
        defer fb.deinit();
        const count = different(&fb, .{ 115, 33, 24, 24 }, chrome, .{ 24 * i, 0 }, 0);
        if (count > 0) std.debug.print("{s}px: {d} pixels differ\n", .{ size, count });
        wrong = wrong or count > 0;
    }
    try testing.expect(!wrong);
}

test "the bubble of a message has the shadow, corners, pointer and picture of Chrome's" {
    const chrome = try media.decodeImage(testing.allocator, @embedFile("pictures/test_notices.png"), .{});
    defer testing.allocator.free(chrome.pixels);
    for ([_][3]usize{ .{ 20, 46, 0 }, .{ 150, 82, 73 } }) |case| {
        errdefer std.debug.print("control at {d}\n", .{case[0]});
        const html = try std.fmt.allocPrint(testing.allocator, "<body style='margin: 0'><input id=f style='position: absolute; left: 120px; top: {d}px; width: 80px; height: 30px; border: 0; padding: 0'>", .{case[0]});
        defer testing.allocator.free(html);
        var fb = try painted(html, "Say what it is");
        defer fb.deinit();
        const top = case[1];
        const box: usize = if (case[2] == 0) 58 else 85;
        // All around the text.
        try testing.expectEqual(0, different(&fb, .{ 76, top, 172, box + 10 - top }, chrome, .{ 0, case[2] }, 0));
        try testing.expectEqual(0, different(&fb, .{ 76, box + 10, 40, 34 }, chrome, .{ 0, case[2] + box + 10 - top }, 0));
        try testing.expectEqual(0, different(&fb, .{ 232, box + 10, 16, 34 }, chrome, .{ 156, case[2] + box + 10 - top }, 0));
        try testing.expectEqual(0, different(&fb, .{ 76, box + 44, 172, top + 73 - box - 44 }, chrome, .{ 0, case[2] + box + 44 - top }, 0));
    }
}

test "the corner of a bubble at the edge of the picture is blended as in Chrome" {
    var fb = try painted("<body style='margin: 0'><input id=f style='position: absolute; left: 0; top: 20px; width: 80px; height: 30px; border: 0; padding: 0'>", "Say what it is");
    defer fb.deinit();
    const chrome = [_][5]u8{
        .{ 255, 243, 192, 149, 128 },
        .{ 242, 157, 191, 234, 255 },
        .{ 192, 191, 255, 255, 255 },
        .{ 149, 234, 255, 255, 255 },
        .{ 128, 255, 255, 255, 255 },
    };
    for (chrome, 58..) |row, y| for (row, 0..) |shade, x| {
        errdefer std.debug.print("{d},{d}\n", .{ x, y });
        try testing.expectEqual(shade, fb.pixels[(y * fb.width + x) * 4]);
    };
}
