const std = @import("std");
const css = @import("css");

const testing = std.testing;

test "cascade: origin, !important, inline, specificity, source order, and inheritance" {
    var ua_sheet = try css.parser.parseStylesheet(testing.allocator,
        \\p { color: gray; font-size: 16px; visibility: visible; }
        \\p.ua-lock { visibility: hidden !important; }
    , .{});
    defer ua_sheet.deinit();

    var author_sheet = try css.parser.parseStylesheet(testing.allocator,
        \\div { --accent: navy; color: var(--accent); line-height: 1.4; text-align: center; margin: 12px; }
        \\p { color: red; }
        \\p.hi { color: green; }
        \\p.hi { color: blue; }
        \\p.imp { color: purple !important; }
    , .{});
    defer author_sheet.deinit();

    const elems = [_]css.Element{
        .{ .tag = "div" },
        .{ .tag = "p", .classes = &.{"hi"}, .parent = 0 },
        .{ .tag = "p", .classes = &.{ "hi", "imp" }, .parent = 0 },
        .{ .tag = "p", .classes = &.{"ua-lock"}, .parent = 0 },
    };
    const sources = [_]css.cascade.StyleSheetSource{
        .{ .sheet = &ua_sheet, .origin = .user_agent },
        .{ .sheet = &author_sheet, .origin = .author },
    };
    const inlines = [_]?[]const u8{
        null,
        "color: orange;",
        "color: orange;",
        "visibility: visible !important;",
    };

    const styles = try css.cascade.computeStylesForTree(testing.allocator, &elems, &sources, &inlines, .{}, .{});
    defer {
        for (styles) |*s| s.deinit();
        testing.allocator.free(styles);
    }

    try testing.expectEqualStrings("navy", styles[0].getCustomProp("--accent").?);
    try testing.expectEqualStrings("navy", styles[1].getCustomProp("--accent").?);
    try testing.expectEqualStrings("1.4", styles[1].get("line-height").?);
    try testing.expectEqualStrings("center", styles[1].get("text-align").?);
    try testing.expect(styles[1].get("margin-top") == null);

    // Inline normal beats author normal
    try testing.expectEqualStrings("orange", styles[1].get("color").?);
    // Author !important beats inline normal
    try testing.expectEqualStrings("purple", styles[2].get("color").?);
    // UA !important beats inline !important
    try testing.expectEqualStrings("hidden", styles[3].get("visibility").?);
}

fn expectStyle(text: []const u8, property: []const u8, expected: ?[]const u8) !void {
    const parent = try std.fmt.allocPrint(testing.allocator, "div {{ --less: -20px; --word: nonsense; color: navy }} p {{ {s} }}", .{text});
    defer testing.allocator.free(parent);
    var sheet = try css.parser.parseStylesheet(testing.allocator, parent, .{});
    defer sheet.deinit();
    var plain = try css.parser.parseStylesheet(testing.allocator, "div { --less: -20px; --word: nonsense; color: navy }", .{});
    defer plain.deinit();
    const elems = [_]css.Element{ .{ .tag = "div" }, .{ .tag = "p", .parent = 0 } };
    // The same in a style sheet and in a style attribute.
    for ([_]*const css.StyleSheet{ &sheet, &plain }, [_]?[]const u8{ null, text }) |of, own| {
        const styles = try css.cascade.computeStylesForTree(testing.allocator, &elems, &.{.{ .sheet = of }}, &.{ null, own }, .{}, .{});
        defer {
            for (styles) |*s| s.deinit();
            testing.allocator.free(styles);
        }
        const value = styles[1].getOrInitial(property);
        errdefer std.debug.print("{s}: {s}\n", .{ text, value });
        try testing.expectEqualStrings(expected orelse "", value);
    }
}

test "a declaration that is not valid does not beat an earlier one" {
    try expectStyle("width: 50px; width: -20px", "width", "50px");
    try expectStyle("width: 50px; width: 20", "width", "50px");
    try expectStyle("width: 50px !important; width: -1px !important", "width", "50px");
    try expectStyle("color: green; color: notacolour", "color", "green");
    try expectStyle("margin: 3px; margin: 4px nonsense", "margin-top", "3px");
    try expectStyle("margin: 2px; margin: 1px 2px 3px 4px 5px", "margin-left", "2px");
    try expectStyle("padding-left: 7px; padding-left: -2px", "padding-left", "7px");
    try expectStyle("display: inline-block; display: blok", "display", "inline-block");
    try expectStyle("font-size: 20px; font-size: -3px", "font-size", "20px");
    try expectStyle("opacity: .5; opacity: x", "opacity", ".5");
    try expectStyle("border: 2px solid; border: 2px solidd", "border-top-style", "solid");
    try expectStyle("height: 12px; height: calc(3 * 5)", "height", "12px");
    try expectStyle("position: relative; z-index: 3; z-index: 1.5", "z-index", "3");
    try expectStyle("line-height: 20px; line-height: -1", "line-height", "20px");
    try expectStyle("margin-left: 1px; margin-left: auto auto", "margin-left", "1px");
}

test "a value that variables make invalid counts as unset, not as an earlier one" {
    try expectStyle("width: 50px; width: var(--less)", "width", "auto");
    try expectStyle("width: 50px; width: var(--none)", "width", "auto");
    try expectStyle("margin: 3px; margin: var(--less) var(--word)", "margin-top", "0px");
    try expectStyle("color: green; color: var(--less)", "color", "navy");
}
