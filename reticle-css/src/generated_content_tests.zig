const std = @import("std");
const css = @import("css");
const content = css.generated_content;

test "items of content" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqual(null, try content.itemsOf(a, "none"));
    try std.testing.expectEqual(null, try content.itemsOf(a, "normal"));
    try std.testing.expectEqualDeep(&[_]content.Item{
        .{ .text = "a\"b" },
        .{ .attribute = .{ .name = "Title", .lower_name = "title" } },
        .{ .attribute = .{ .name = "data-x", .lower_name = "data-x", .fallback = "none" } },
    }, (try content.itemsOf(a, "\"a\\\"b\" attr(Title) attr(data-x, \"none\") / \"read\"")).?);
    try std.testing.expectEqualDeep(&[_]content.Item{
        .{ .counter = .{ .name = "c" } },
        .{ .counter = .{ .name = "C", .separator = ".", .style = "lower-roman" } },
        .{ .quote = .open },
        .{ .quote = .no_close },
    }, (try content.itemsOf(a, "counter(c) counters(C, \".\", lower-roman) open-quote no-close-quote")).?);
    try std.testing.expectEqualDeep(&[_]content.Change{ .{ .name = "a", .by = 1 }, .{ .name = "b", .by = -5 } }, try content.changesOf(a, "a b -5", 1));
    try std.testing.expectEqualDeep(&[_][2][]const u8{.{ "<", ">" }}, try content.marksOf(a, "\"<\" \">\""));
    try std.testing.expectEqual(0, (try content.marksOf(a, "none")).len);
}

test "counters in the styles of lists" {
    for ([_]struct { i32, []const u8, []const u8 }{
        .{ 12, "decimal", "12" },                              .{ -3, "decimal-leading-zero", "-03" },                             .{ 10, "decimal-leading-zero", "10" },
        .{ 1994, "lower-roman", "mcmxciv" },                   .{ 4000, "upper-roman", "4000" },                                   .{ 0, "lower-roman", "0" },
        .{ 26, "lower-alpha", "z" },                           .{ 703, "upper-latin", "AAA" },                                     .{ 18, "lower-greek", "\u{3C3}" },
        .{ 25, "lower-greek", "\u{3B1}\u{3B1}" },              .{ 1, "disc", "\u{2022}" },                                         .{ 5, "none", "" },
        .{ 1992, "armenian", "\u{54C}\u{54B}\u{542}\u{532}" }, .{ 19999, "georgian", "\u{10F5}\u{10F0}\u{10E8}\u{10DF}\u{10D7}" }, .{ std.math.maxInt(i32), "lower-alpha", "fxshrxw" },
        .{ std.math.minInt(i32), "nothing", "-2147483648" },
    }) |case| {
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(std.testing.allocator);
        try css.counter_text.append(std.testing.allocator, &out, case[0], case[1]);
        try std.testing.expectEqualStrings(case[2], out.items);
    }
}

test "pseudo-elements are the end of a selector, and only in style sheets" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]struct { []const u8, ?css.PseudoElement, u32 }{
        .{ "::before", .before, 1 }, .{ "p:AFTER", .after, 2 }, .{ ".a > b::before", .before, 2 }, .{ "before", null, 1 },
    }) |case| {
        const parsed = try css.selector.parseSelectorWith(a, case[0], 4, &.{});
        try std.testing.expectEqual(case[1], parsed.pseudoElement());
        try std.testing.expectEqual(case[2], parsed.specificity().c);
    }
    for ([_][]const u8{ "a::before b", "::before::after", "::before.x", ":not(::before)", "::befor" }) |wrong| {
        try std.testing.expectError(error.InvalidSelector, css.selector.parseSelectorWith(a, wrong, 4, &.{}));
    }
    try std.testing.expectError(error.InvalidSelector, css.selector.parseSelector(a, "a::before", 4));
}
