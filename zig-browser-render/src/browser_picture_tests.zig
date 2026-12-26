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

test "the pictures on controls with extreme sizes and places are left out or painted" {
    for ([_][]const u8{
        "font-size: 0",
        "font-size: 1e-30px",
        "font-size: 1e38px",
        "font-size: 1e60px",
        "margin: 1e38px",
        "margin: -1e38px",
        "margin: -1e60px 0 0 1e60px",
        "position: absolute; left: 1e60px; top: -1e60px",
        "position: absolute; right: 1e38px; bottom: 3e38px",
        "position: absolute; left: 1e9px; top: 16777217px",
        "position: absolute; left: 33554431.5px; top: 5px",
        "position: absolute; left: 3e38px; margin-left: 3e38px; padding-left: 3e38px",
        "position: absolute; left: -3e38px; margin-left: -3e38px; width: 3e38px; height: 3e38px",
        "width: 1e60px; height: 1e60px",
        "padding: 1e38px; border: 1e38px solid",
        "transform: translate(1e38px, -1e38px) scale(1e30)",
    }) |style| {
        errdefer std.debug.print("{s}\n", .{style});
        // A search field has a cross, a number field two arrows.
        for ([_][]const u8{ "search", "number" }) |kind| {
            const html = try std.fmt.allocPrint(testing.allocator, "<body><input id=f type={s} value=1 style='{s}'>", .{ kind, style });
            defer testing.allocator.free(html);
            var fb = try painted(html, "Say what it is");
            fb.deinit();
        }
    }
}

test "the arrows of a very tall field have no more rows than a viewport" {
    var page = try render.buildPage(testing.allocator, "<input type=number value=1 style='font-size: 100000px'>", .{ .viewport_width = 320, .viewport_height = 240 });
    defer page.deinit();
    for (page.fields.items) |*field| field.buttons_shown = true;
    try page.rebuildRenderList();
    try testing.expect(page.render_list.commands.items.len < 10_000);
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
