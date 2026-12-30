//! Vertical text and text from right to left, from the style sheet to the picture.

const std = @import("std");
const font = @import("font");
const render = @import("render");
const expectBoxes = @import("flex_grid_tests.zig").expectBoxes;
const testing = std.testing;

test "writing modes and directions of a document" {
    try expectBoxes(
        \\<div dir="rtl" style="width:100px;height:20px"><div id="a" style="width:30px;height:20px"></div></div>
        \\<div style="direction:rtl;width:100px;height:20px"><div style="float:inline-start;width:10px;height:5px" id="b"></div></div>
        \\<div style="writing-mode:vertical-rl;width:100px;height:40px"><div id="c" style="width:30px"></div><div id="d" style="inline-size:15px;block-size:5px"></div></div>
        \\<div style="writing-mode:tb-rl;width:100px;height:40px"><div id="e" style="width:30px;margin-block-start:7px;margin-inline-start:3px"></div></div>
        \\<div style="writing-mode:sideways-lr;width:100px;height:40px"><div id="f" style="width:30px;height:10px"></div></div>
        \\<div style="writing-mode:vertical-lr;display:flex;width:100px;height:40px;align-content:end;flex-wrap:wrap-reverse"><div id="g" style="width:30px;height:10px"></div></div>
    , &.{
        .{ "a", .{ 70, 0, 30, 20 } },
        .{ "b", .{ 90, 20, 10, 5 } },
        .{ "c", .{ 70, 40, 30, 40 } },
        .{ "d", .{ 65, 40, 5, 15 } },
        .{ "e", .{ 63, 83, 30, 37 } },
        .{ "f", .{ 0, 150, 30, 10 } },
        .{ "g", .{ 70, 160, 30, 10 } },
    });
}

test "dir=auto goes by the first letter" {
    const box = "<div id=x style='width:10px;height:10px'></div>";
    for ([_][]const u8{
        "<div dir=auto>12 \u{5d0}bc" ++ box ++ "</div>",
        "<div dir=auto><bdi>a</bdi><i dir=ltr>a</i><script>a</script><b><i></i></b><b>\u{627}</b>" ++ box ++ "</div>",
        "<div dir=RTL><div>abc" ++ box ++ "</div></div>",
        "<bdi style='display:block'>\u{5d0}" ++ box ++ "</bdi>",
        "<div dir=ltr><textarea dir=auto style='display:block;width:20px;margin-inline:10px 0;padding:0;border:0' id=x>\u{5d0}</textarea></div>",
        "<div dir=ltr><input dir=auto value=\u{5d0} style='display:block;width:20px;margin-inline:10px 0;padding:0;border:0' id=x></div>",
        "<div dir=rtl><div dir=auto>a\u{5d0}" ++ box ++ "</div></div>",
        "<div dir=rtl><div dir=auto>12<b></b>" ++ box ++ "</div></div>",
        "<div dir=rtl><div dir=auto><b dir=rtl>\u{5d0}</b>" ++ box ++ "</div></div>",
    }, [_]f32{ 90, 90, 90, 90, 0, 0, 0, 0, 0 }) |html, x| {
        const body = try std.mem.concat(testing.allocator, u8, &.{ "<!doctype html><body style='margin:0;width:100px'>", html });
        defer testing.allocator.free(body);
        var page = try render.buildPage(testing.allocator, body, .{ .viewport_width = 320, .viewport_height = 240 });
        defer page.deinit();
        try testing.expectEqual(x, page.tree.nodes.items[page.findLayoutNodeById("x").?].geom.border.x);
    }
}

test "the writing mode of the body is that of the page" {
    var page = try render.buildPage(testing.allocator, "<body style='margin:0;writing-mode:vertical-rl;direction:rtl'><div id=a style='width:20px;height:30px'></div>", .{ .viewport_width = 320, .viewport_height = 240 });
    defer page.deinit();
    const box = page.tree.nodes.items[page.findLayoutNodeById("a").?].geom.border;
    try testing.expectEqual([4]f32{ 300, 210, 20, 30 }, .{ box.x, box.y, box.w, box.h });
}

/// Where a page with the simple shapes of the font has something black.
const Ink = struct {
    left: usize,
    top: usize,
    right: usize,
    bottom: usize,

    fn of(html: []const u8) !Ink {
        const bytes = try font.synthetic.build(testing.allocator, .{ .capitals = true });
        defer testing.allocator.free(bytes);
        var library: font.Library = .init(testing.allocator, .{});
        defer library.deinit();
        try library.addBytes(bytes);
        const body = try std.mem.concat(testing.allocator, u8, &.{ "<!doctype html><style>html,body{margin:0}div{font:40px Shapes;line-height:40px;width:100px;height:100px}</style>", html });
        defer testing.allocator.free(body);
        var page = try render.renderPage(testing.allocator, body, .{ .viewport_width = 100, .viewport_height = 100, .fonts = &library });
        defer page.deinit();
        var ink: Ink = .{ .left = 100, .top = 100, .right = 0, .bottom = 0 };
        for (0..100) |y| for (0..100) |x| {
            if (page.framebuffer.pixels[(y * 100 + x) * 4] > 127) continue;
            ink = .{ .left = @min(ink.left, x), .top = @min(ink.top, y), .right = @max(ink.right, x + 1), .bottom = @max(ink.bottom, y + 1) };
        };
        return ink;
    }

    fn width(self: Ink) usize {
        return self.right - self.left;
    }

    fn height(self: Ink) usize {
        return self.bottom - self.top;
    }
};

test "vertical cluster queries preserve shaping across a long stretch" {
    const bytes = try font.synthetic.build(testing.allocator, .{ .capitals = true });
    defer testing.allocator.free(bytes);
    var library: font.Library = .init(testing.allocator, .{});
    defer library.deinit();
    try library.addBytes(bytes);
    var page = try render.buildPage(testing.allocator, "<body></body>", .{ .fonts = &library });
    defer page.deinit();
    const measurer = page.textMeasurer();
    const id = try library.select("Shapes", 400, false);
    var word: [4096]u8 = @splat('A');
    word[64] = 'B';
    for ([_]usize{ 1, 63, 64, 65, 129, 4096 }) |i| {
        const x = measurer.clusterX(&word, i, .{ .id = id });
        try testing.expectEqual(x, measurer.clusterX(&word, i, .{ .id = id, .letters = .mixed }));
        try testing.expectEqual(measurer.clusterBefore(&word, x, .{ .id = id }), measurer.clusterBefore(&word, x, .{ .id = id, .letters = .mixed }));
    }
    for (0..word.len) |i| {
        try testing.expectEqual(0, measurer.clusterBefore(word[i..], 1, .{ .id = id, .letters = .mixed }));
        try testing.expectEqual(0, measurer.clusterBefore(word[i..], 1, .{ .id = id, .letters = .upright }));
    }
}

test "letters in vertical lines lie on their side or stand" {
    // The box is from 4 to 24 along the line and 28 high.
    const lying: Ink = try .of("<div>A</div>");
    try testing.expectEqual([3]usize{ 4, 20, 28 }, .{ lying.left, lying.width(), lying.height() });

    const turned: Ink = try .of("<div style='writing-mode:vertical-rl'>A</div>");
    try testing.expectEqual([3]usize{ 4, 28, 20 }, .{ turned.top, turned.width(), turned.height() });
    try testing.expect(turned.left >= 60);

    const upwards: Ink = try .of("<div style='writing-mode:sideways-lr'>A</div>");
    try testing.expectEqual([3]usize{ 96, 28, 20 }, .{ upwards.bottom, upwards.width(), upwards.height() });
    // The top of the letter is where the line before it would be.
    try testing.expectEqual(lying.top, upwards.left);

    const upright: Ink = try .of("<div style='writing-mode:vertical-lr;text-orientation:upright'>A</div>");
    try testing.expectEqual([2]usize{ 20, 28 }, .{ upright.width(), upright.height() });
    try testing.expect(upright.right <= 40);
}

test "lines below and over vertical text run beside it" {
    const plain: Ink = try .of("<div style='writing-mode:vertical-rl'>A</div>");
    const lined: Ink = try .of("<div style='writing-mode:vertical-rl;text-decoration:underline'>A</div>");
    try testing.expect(lined.left < plain.left);
    try testing.expectEqual(@as(usize, 0), lined.top);
    try testing.expectEqual(plain.right, lined.right);
}

test "a line below text belongs to the box that has it" {
    const lined = "color:#fff;text-decoration:underline #000";
    const plain: Ink = try .of("<div style='" ++ lined ++ "'>A</div>");
    const around: Ink = try .of("<div style='" ++ lined ++ "'><span style='vertical-align:10px'>A</span></div>");
    const inside: Ink = try .of("<div><span style='vertical-align:10px;" ++ lined ++ "'>A</span></div>");
    try testing.expectEqual(plain.top + 10, around.top);
    try testing.expectEqual(plain.top, inside.top);
}

test "the rectangles of vertical lines" {
    var page = try render.buildPage(testing.allocator, "<body style='margin:0'><div style='writing-mode:vertical-rl;width:200px;height:200px;line-height:50px'><span id=a>ab<br>c</span></div>", .{ .viewport_width = 320, .viewport_height = 240 });
    defer page.deinit();
    const rects = try render.client_rects.ofBox(testing.allocator, &page, page.findLayoutNodeById("a").?, .document);
    defer testing.allocator.free(rects);
    try testing.expectEqual(@as(usize, 2), rects.len);
    try testing.expectEqual(rects[0].x - 50, rects[1].x);
    try testing.expectEqual(rects[0].w, rects[1].w);
    // Both are in units of a 64th.
    try testing.expectApproxEqAbs(rects[0].h, 2 * rects[1].h, 1.0 / 32.0);
}
