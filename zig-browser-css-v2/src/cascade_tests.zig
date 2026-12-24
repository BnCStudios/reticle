const std = @import("std");
const css = @import("css_v2");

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
