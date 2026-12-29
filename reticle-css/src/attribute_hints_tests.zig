const std = @import("std");
const css = @import("css");
const attribute_hints = css.attribute_hints;

const testing = std.testing;
const Attribute = css.Attribute;

fn expectHints(tag: []const u8, attrs: []const Attribute, expected: []const u8) !void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    try attribute_hints.write(testing.allocator, &out, &.{.{ .tag = tag, .attrs = attrs }}, 0);
    try testing.expectEqualStrings(expected, out.items);
}

test "sizes, colours and places in attributes are declarations" {
    try expectHints("table", &.{ .{ .name = "cellspacing", .value = "0" }, .{ .name = "width", .value = " 50%" }, .{ .name = "height", .value = "0" }, .{ .name = "align", .value = "Center" } }, "border-spacing:0px;width:50%;margin-left:auto;margin-right:auto;");
    try expectHints("td", &.{ .{ .name = "width", .value = "12.5em" }, .{ .name = "bgcolor", .value = "#F00" }, .{ .name = "valign", .value = "top" }, .{ .name = "nowrap", .value = "" } }, "width:12.5px;background-color:rgb(255,0,0);vertical-align:top;white-space:nowrap;");
    try expectHints("font", &.{ .{ .name = "size", .value = "+2" }, .{ .name = "color", .value = "red" }, .{ .name = "face", .value = "Arial, serif" } }, "font-size:x-large;color:rgb(255,0,0);font-family:Arial, serif;");
    try expectHints("font", &.{.{ .name = "size", .value = "-99999999999" }}, "font-size:x-small;");
    try expectHints("hr", &.{.{ .name = "size", .value = "10" }}, "height:8px;");
    try expectHints("ol", &.{.{ .name = "type", .value = "A" }}, "list-style-type:upper-alpha;");
    try expectHints("div", &.{ .{ .name = "width", .value = "10" }, .{ .name = "bgcolor", .value = "red" } }, "");
}

test "an attribute can not add declarations" {
    try expectHints("font", &.{.{ .name = "face", .value = "a;color:red" }}, "");
    try expectHints("td", &.{ .{ .name = "width", .value = "1;color:red" }, .{ .name = "background", .value = " a\");color:red\\ " } }, "width:1px;background-image:url(\"a\\22 );color:red\\5c \");");
    try expectHints("table", &.{.{ .name = "width", .value = "99999999999999999999999999999999999999999999999999" }}, "width:33554428px;");
}

test "legacy colours" {
    const cases = [_]struct { []const u8, ?[3]u8 }{
        .{ "chucknorris", .{ 0xc0, 0, 0 } }, .{ "#123456", .{ 0x12, 0x34, 0x56 } }, .{ "123456789abc", .{ 0x12, 0x56, 0x9a } },
        .{ " ", .{ 0, 0, 0 } },              .{ "", null },                         .{ "transparent", null },
        .{ "f", .{ 0xf, 0, 0 } },            .{ "#fgf", .{ 0xf, 0, 0xf } },         .{ "Teal", .{ 0, 128, 128 } },
        .{ "\u{1F600}", .{ 0, 0, 0 } },      .{ "0000000001ff", .{ 0, 0, 0x1f } },
    };
    for (cases) |case| {
        const found: ?[3]u8 = if (attribute_hints.legacyColor(case[0])) |c| .{ c.r, c.g, c.b } else null;
        testing.expectEqual(case[1], found) catch |err| {
            std.debug.print("{s}\n", .{case[0]});
            return err;
        };
    }
}

test "attributes lose to every rule of the page, win over the browser and are gone with revert" {
    var ua = try css.parser.parseStylesheet(testing.allocator, "td { padding-left: 1px; width: 1px }", .{});
    defer ua.deinit();
    var page = try css.parser.parseStylesheet(testing.allocator, "@layer a { * { height: 5px; width: revert-layer } } .r { width: revert }", .{});
    defer page.deinit();
    const elements = [_]css.Element{
        .{ .tag = "table", .attrs = &.{.{ .name = "cellpadding", .value = "7" }} },
        .{ .tag = "tr", .parent = 0 },
        .{ .tag = "td", .parent = 1, .attrs = &.{ .{ .name = "width", .value = "30" }, .{ .name = "height", .value = "30" } } },
        .{ .tag = "td", .parent = 1, .classes = &.{"r"}, .attrs = &.{.{ .name = "width", .value = "30" }} },
    };
    const sheets = [_]css.cascade.StyleSheetSource{ .{ .sheet = &ua, .origin = .user_agent }, .{ .sheet = &page } };
    var cell = try css.cascade.computeElementStyle(testing.allocator, &elements, 2, &sheets, null, null, .{}, .{});
    defer cell.deinit();
    try testing.expectEqualStrings("7px", cell.get("padding-left").?);
    try testing.expectEqualStrings("30px", cell.get("width").?);
    try testing.expectEqualStrings("5px", cell.get("height").?);
    var reverted = try css.cascade.computeElementStyle(testing.allocator, &elements, 3, &sheets, null, null, .{}, .{});
    defer reverted.deinit();
    try testing.expectEqualStrings("1px", reverted.get("width").?);
}

test "elements that differ in what attributes say of them have styles of their own" {
    var set: css.StyleSet = .init(testing.allocator, try .init(testing.allocator, &.{}, .{}, .{}));
    defer set.deinit();
    const elements = [_]css.Element{
        .{ .tag = "table", .attrs = &.{.{ .name = "width", .value = "1" }} },
        .{ .tag = "table", .attrs = &.{.{ .name = "width", .value = "2" }} },
    };
    try set.beginPass();
    try testing.expectEqualStrings("1px", (try set.styleOf(&elements, 0, null, null, null)).style.get("width").?);
    try testing.expectEqualStrings("2px", (try set.styleOf(&elements, 1, null, null, null)).style.get("width").?);
}
