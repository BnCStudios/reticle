const std = @import("std");
const layout = @import("root.zig");
const testing = std.testing;

/// Every character is 10 pixels wide. `levels` has a digit for each character
/// of all the text in a block.
const Script = struct {
    levels: []const u8,

    const letters: layout.FallbackMeasurer = .{ .advance_ratio = 0.625 };

    fn measurer(self: *const Script) layout.TextMeasurer {
        return .{ .ctx = self, .measure_fn = measure, .cluster_fn = cluster, .levels_fn = levelsOf };
    }

    fn measure(_: *const anyopaque, text: []const u8, font: layout.TextFont) layout.TextMetrics {
        return letters.measurer().measure(text, font);
    }

    fn cluster(_: *const anyopaque, text: []const u8, font: layout.TextFont, query: layout.ClusterQuery) layout.ClusterPosition {
        const m = letters.measurer();
        return m.cluster_fn(m.ctx, text, font, query);
    }

    fn levelsOf(ctx: *const anyopaque, allocator: std.mem.Allocator, text: []const u8, _: bool) error{OutOfMemory}!?[]u8 {
        const self: *const Script = @ptrCast(@alignCast(ctx));
        const out = try allocator.alloc(u8, text.len);
        var count: usize = 0;
        for (text, out) |b, *level| {
            if (b & 0xC0 != 0x80) count += 1;
            level.* = self.levels[count - 1] - '0';
        }
        std.debug.assert(count == self.levels.len);
        return out;
    }
};

const Run = struct { text: []const u8, x: f32, y: f32 = 0, rtl: bool = false };

fn expectRuns(width: f32, style: layout.LayoutStyle, texts: []const []const u8, levels: []const u8, expected: []const Run) !void {
    var tree: layout.LayoutTree = .init(testing.allocator, width, 400);
    defer tree.deinit();
    const root = try tree.addNode(.document, style);
    for (texts) |text| {
        const child = if (text.len == 0)
            try tree.addNode(.element, .{ .display = .inline_block, .width = .{ .px = 7 }, .height = .{ .px = 5 } })
        else
            try tree.addText(text, style);
        try tree.appendChild(root, child);
    }
    const script: Script = .{ .levels = levels };
    try layout.layoutTree(&tree, script.measurer());
    errdefer for (tree.line_runs.items) |run| std.debug.print("\"{s}\" at {d},{d} {}\n", .{ run.text, run.x, run.y, run.font.rtl });
    try testing.expectEqual(expected.len, tree.line_runs.items.len);
    for (expected, tree.line_runs.items) |want, run| {
        try testing.expectEqualStrings(want.text, run.text);
        try testing.expectEqual(want.x, run.x);
        try testing.expectEqual(want.y, @floor(run.y / 20));
        try testing.expectEqual(want.rtl, run.font.rtl);
    }
}

test "the parts of a line stand in the order in which they are seen" {
    try expectRuns(300, .{}, &.{"ab אב 12 ג, c"}, "0001112211000", &.{
        .{ .text = "ab ", .x = 0 },
        .{ .text = " ג", .x = 30, .rtl = true },
        .{ .text = "12", .x = 50 },
        .{ .text = "אב ", .x = 70, .rtl = true },
        .{ .text = ", c", .x = 100 },
    });
}

test "text of several elements and a box between them" {
    try expectRuns(300, .{}, &.{ "אב", "", "גד", "e" }, "111110", &.{
        .{ .text = "גד", .x = 0, .rtl = true },
        .{ .text = "אב", .x = 27, .rtl = true },
        .{ .text = "e", .x = 47 },
    });
}

test "a word of both directions stays in one piece" {
    const expected = [_]Run{ .{ .text = "a", .x = 0 }, .{ .text = "bc", .x = 0, .y = 1 }, .{ .text = "אב", .x = 20, .y = 1, .rtl = true } };
    try expectRuns(50, .{}, &.{"a bcאב"}, "000011", &expected);
    // It would fit alone without the last letters.
    try expectRuns(45, .{}, &.{"a bcאב"}, "000011", &expected);
}

test "white space at the end of a line stays at its end" {
    try expectRuns(300, .{ .white_space = .pre }, &.{"אב \nג"}, "11101", &.{
        .{ .text = "אב", .x = 0, .rtl = true },
        .{ .text = " ", .x = 20 },
        .{ .text = "ג", .x = 0, .y = 1, .rtl = true },
    });
}
