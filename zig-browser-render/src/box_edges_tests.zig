//! Borders and shadows of boxes, against pictures that Chrome made of them.

const std = @import("std");
const media = @import("media");
const render = @import("render");

const testing = std.testing;

const Sheet = struct {
    picture: []const u8,
    /// Four boxes in a row, 80 pixels apart.
    styles: []const []const u8,
    /// How many pixels of a box are not Chrome's yet, and by how much at most.
    strays: []const struct { box: usize, count: usize, most: u8 } = &.{},
};

const borders: Sheet = .{
    .picture = @embedFile("pictures/test_borders.png"),
    .styles = &.{
        "border:1px solid gray;border-radius:4px",
        "border:1px solid #1a73e8;border-radius:8px;background:#eef",
        "border:1px solid rgba(0,0,0,.12);border-radius:12px",
        "border:1px solid black;border-radius:25px",
        "border:1px solid #c00;border-radius:2px 6px 10px 0",
        "border:2px solid gray;border-radius:4px",
        "border:2px solid #1a73e8;border-radius:12px",
        "border:3px solid #090;border-radius:6px",
        "border:1px solid gray;border-radius:10px/5px",
        "border:2px solid rgba(0,0,0,.3);border-radius:20px",
        "border:4px solid #c60;border-radius:8px",
        "border:1px solid gray;border-radius:1px",
    },
};

const shadows: Sheet = .{
    .picture = @embedFile("pictures/test_shadows.png"),
    .styles = &.{
        "border-radius:4px;box-shadow:0 1px 2px rgba(0,0,0,.3)",
        "background:#fff;border-radius:8px;box-shadow:0 1px 3px rgba(0,0,0,.24)",
        "background:#fff;box-shadow:0 2px 4px rgba(0,0,0,.2)",
        "background:#fff;border-radius:8px;box-shadow:0 4px 12px rgba(0,0,0,.15)",
        "box-shadow:4px 4px 4px rgba(0,0,0,.2)",
        "border-radius:6px;box-shadow:0 0 0 3px rgba(26,115,232,.4)",
        "border-radius:25px;background:#eee;box-shadow:0 2px 6px #888",
        "background:#fff;border-radius:4px;box-shadow:0 1px 3px 1px rgba(60,64,67,.15),0 1px 2px 0 rgba(60,64,67,.3)",
        "border-radius:3px;box-shadow:2px 3px 5px 4px #369",
        "box-shadow:0 0 1px black",
        "background:#fff;box-shadow:0 0 0 1px #ccc",
        "border-radius:10px;box-shadow:3px 3px 0 #f90",
    },
    .strays = &.{
        .{ .box = 7, .count = 1, .most = 1 },
        .{ .box = 8, .count = 6, .most = 1 },
    },
};

const inset_shadows: Sheet = .{
    .picture = @embedFile("pictures/test_inset_shadows.png"),
    .styles = &.{
        "box-shadow:inset 0 1px 2px rgba(0,0,0,.3)",
        "border-radius:4px;box-shadow:inset 0 1px 2px rgba(0,0,0,.3)",
        "border:1px solid #ccc;border-radius:4px;box-shadow:inset 0 1px 3px #ddd",
        "border-radius:8px;box-shadow:inset 0 0 10px #000",
        "box-shadow:inset 0 0 0 2px #1a73e8",
        "border-radius:8px;box-shadow:inset 0 0 0 2px #1a73e8",
        "border-radius:8px;background:#eef;box-shadow:inset 3px 3px 6px 2px rgba(0,0,0,.4)",
        "box-shadow:inset 0 -3px 0 #c00",
        "box-shadow:inset 0 0 6px 3px #393",
        "border-radius:25px;box-shadow:inset 0 2px 4px #555",
        "box-shadow:0 1px 1px rgba(0,0,0,.3)",
        "border-radius:8px;box-shadow:0 10px 20px -8px #000",
    },
    .strays = &.{
        .{ .box = 5, .count = 9, .most = 2 },
        .{ .box = 6, .count = 2, .most = 1 },
    },
};

fn compare(sheet: Sheet) !void {
    const chrome = try media.decodeImage(testing.allocator, sheet.picture, .{});
    defer testing.allocator.free(chrome.pixels);
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    try html.appendSlice(testing.allocator, "<body style='margin: 0; background: #fff'>");
    for (sheet.styles, 0..) |style, i| {
        try html.print(testing.allocator, "<div style='box-sizing: border-box; position: absolute; left: {d}px; top: {d}px; width: 56px; height: 50px; {s}'></div>", .{ 10 + 80 * (i % 4), 10 + 80 * (i / 4), style });
    }
    var fb = try render.renderPage(testing.allocator, html.items, .{ .viewport_width = 320, .viewport_height = 240 });
    defer fb.deinit();
    var wrong = false;
    for (sheet.styles, 0..) |style, i| {
        var count: usize = 0;
        var most: u8 = 0;
        for (0..80) |dy| for (0..80) |dx| {
            const at = ((80 * (i / 4) + dy) * 320 + 80 * (i % 4) + dx) * 4;
            var by: u8 = 0;
            for (fb.framebuffer.pixels[at..][0..3], chrome.pixels[at..][0..3]) |a, b| by = @max(by, @max(a, b) - @min(a, b));
            if (by > 0) count += 1;
            most = @max(most, by);
        };
        const known = for (sheet.strays) |s| {
            if (s.box == i) break .{ s.count, s.most };
        } else .{ 0, 0 };
        if (count <= known[0] and most <= known[1]) continue;
        std.debug.print("{s}: {d} pixels differ by up to {d}\n", .{ style, count, most });
        wrong = true;
    }
    try testing.expect(!wrong);
}

test "borders with round corners" {
    try compare(borders);
}

test "nothing of a background shows outside of an opaque round border" {
    for ([_][]const u8{ "#000", "linear-gradient(#000, #000)" }) |background| {
        const html = try std.fmt.allocPrint(testing.allocator, "<body style='margin: 0; background: #fff'><div style='box-sizing: border-box; width: 56px; height: 50px; border: 2px solid #ccc; border-radius: 12px; background: {s}'></div>", .{background});
        defer testing.allocator.free(html);
        var page = try render.renderPage(testing.allocator, html, .{ .viewport_width = 60, .viewport_height = 60 });
        defer page.deinit();
        var inside: usize = 0;
        for (0..60) |y| {
            var x: usize = 0;
            // From the left up to the first pixel that is all border.
            while (x < 60) : (x += 1) {
                const shade = page.framebuffer.pixels[(y * 60 + x) * 4];
                if (shade == 0xcc) break;
                try testing.expect(shade > 0xcc);
            }
            if (page.framebuffer.pixels[(y * 60 + 28) * 4] == 0) inside += 1;
        }
        try testing.expectEqual(46, inside);
    }
}

test "a gradient under a round border ends where the border starts" {
    const html = "<body style='margin: 0; background: #fff'><div style='box-sizing: border-box; position: absolute; left: 90px; top: 90px; width: 56px; height: 50px; border: 1px solid #ccc; border-radius: 6px; background: linear-gradient(#fff, #eee)'></div>";
    var page = try render.renderPage(testing.allocator, html, .{ .viewport_width = 160, .viewport_height = 160 });
    defer page.deinit();
    // The left corner at the bottom, as Chrome paints it.
    const chrome = [_][8]u8{
        .{ 204, 240, 240, 240, 240, 240, 240, 240 },
        .{ 208, 236, 239, 240, 239, 240, 239, 240 },
        .{ 218, 229, 239, 239, 239, 239, 239, 239 },
        .{ 237, 218, 238, 239, 239, 239, 238, 239 },
        .{ 255, 224, 220, 238, 239, 239, 239, 238 },
        .{ 255, 255, 223, 217, 228, 235, 238, 239 },
        .{ 255, 255, 255, 237, 218, 208, 204, 204 },
        .{ 255, 255, 255, 255, 255, 255, 255, 255 },
    };
    for (chrome, 133..) |row, y| {
        var ours: [8]u8 = undefined;
        for (&ours, 90..) |*shade, x| shade.* = page.framebuffer.pixels[(y * 160 + x) * 4];
        errdefer std.debug.print("row {d}\n", .{y});
        try testing.expectEqualSlices(u8, &row, &ours);
    }
}

test "shadows around boxes" {
    try compare(shadows);
}

test "shadows inside of boxes" {
    try compare(inset_shadows);
}

test "edges of boxes that are larger than any number of pixels" {
    for ([_][]const u8{
        "width:1e10px;height:50px;border-radius:3e9px;box-shadow:0 0 5px #000;border:2px solid red",
        "width:3e9px;height:3e9px;border-radius:50%;box-shadow:0 0 5px #000,inset 0 0 5px #000;border:1px solid red",
        "width:800px;height:800px;border-radius:50%;box-shadow:0 0 5px 3000000000px #000",
        "width:800px;height:800px;border-radius:50%;box-shadow:inset 0 0 5px 3000000000px #000",
        "width:4000px;height:4000px;border-radius:50%;border:3px solid red;box-shadow:0 0 3000000000px #000",
    }) |style| {
        errdefer std.debug.print("{s}\n", .{style});
        const html = try std.fmt.allocPrint(testing.allocator, "<div style='{s}'></div>", .{style});
        defer testing.allocator.free(html);
        var page = try render.renderPage(testing.allocator, html, .{ .viewport_width = 320, .viewport_height = 240 });
        page.deinit();
    }
}
