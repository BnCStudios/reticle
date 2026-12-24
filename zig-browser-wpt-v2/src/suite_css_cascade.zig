const std = @import("std");
const css = @import("css_v2");
const runner = @import("runner.zig");

const expectStr = runner.expectStr;

pub fn testSpecificityAndImportance(allocator: std.mem.Allocator) !void {
    const src =
        \\div { color: #111111; background-color: #222222 !important; }
        \\.card { color: #333333; background-color: #444444; }
        \\#hero { color: #555555; }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const classes = [_][]const u8{"card"};
    const elems = [_]css.Element{
        .{ .tag = "div", .id = "hero", .classes = &classes },
    };
    const sources = [_]css.cascade.StyleSheetSource{
        .{ .sheet = &sheet, .origin = .author },
    };

    var style = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer style.deinit();

    // #hero wins color over .card and div; div !important wins background-color over .card.
    try expectStr("#555555", style.get("color") orelse return error.MissingColor);
    try expectStr("#222222", style.get("background-color") orelse return error.MissingBg);
}

pub fn testCascadeOriginOrder(allocator: std.mem.Allocator) !void {
    var ua_sheet = try css.parser.parseStylesheet(allocator, "p { color: black; margin-top: 16px; }", .{});
    defer ua_sheet.deinit();
    var author_sheet = try css.parser.parseStylesheet(allocator, "p { color: navy; }", .{});
    defer author_sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "p" }};
    const sources = [_]css.cascade.StyleSheetSource{
        .{ .sheet = &ua_sheet, .origin = .user_agent },
        .{ .sheet = &author_sheet, .origin = .author },
    };

    var style = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, "margin-top: 4px;", null, .{}, .{});
    defer style.deinit();

    try expectStr("navy", style.get("color") orelse return error.MissingColor);
    try expectStr("4px", style.get("margin-top") orelse return error.MissingMarginTop);
}

pub fn testCustomPropertiesAndInheritance(allocator: std.mem.Allocator) !void {
    const src =
        \\html { --accent: #2563eb; --pad: 12px; color: #0f172a; font-size: 18px; }
        \\button { background-color: var(--accent); padding-left: var(--pad); border-color: var(--missing, #cbd5e1); }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{
        .{ .tag = "html", .parent = null },
        .{ .tag = "button", .parent = 0 },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var root_style = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer root_style.deinit();

    var btn_style = try css.cascade.computeElementStyle(allocator, &elems, 1, &sources, null, &root_style, .{}, .{});
    defer btn_style.deinit();

    // Inherited properties + custom property resolution with fallback.
    try expectStr("#0f172a", btn_style.get("color") orelse return error.MissingColor);
    try expectStr("18px", btn_style.get("font-size") orelse return error.MissingFontSize);
    try expectStr("#2563eb", btn_style.get("background-color") orelse return error.MissingBg);
    try expectStr("12px", btn_style.get("padding-left") orelse return error.MissingPaddingLeft);
    try expectStr("#cbd5e1", btn_style.get("border-color") orelse return error.MissingBorderColor);
}

pub fn testRootCustomPropsAndImportanceLadder(allocator: std.mem.Allocator) !void {
    const elems = [_]css.Element{
        .{ .tag = "html", .parent = null },
        .{ .tag = "body", .parent = 0 },
        .{ .tag = "div", .parent = 1 },
    };

    var ua_sheet = try css.parser.parseStylesheet(allocator, "div { visibility: hidden !important; }", .{});
    defer ua_sheet.deinit();
    var author_sheet = try css.parser.parseStylesheet(allocator,
        \\:root { --brand: #114488; color: var(--brand); }
        \\div { background-color: var(--brand); color: purple !important; visibility: visible; }
    , .{});
    defer author_sheet.deinit();

    const sources = [_]css.cascade.StyleSheetSource{
        .{ .sheet = &ua_sheet, .origin = .user_agent },
        .{ .sheet = &author_sheet, .origin = .author },
    };
    const inlines = [_]?[]const u8{
        null,
        null,
        "color: orange; visibility: visible !important;",
    };

    const styles = try css.cascade.computeStylesForTree(allocator, &elems, &sources, &inlines, .{}, .{});
    defer {
        for (styles) |*st| st.deinit();
        allocator.free(styles);
    }

    try expectStr("#114488", styles[0].getCustomProp("--brand") orelse return error.MissingBrand);
    try expectStr("#114488", styles[2].get("background-color") orelse return error.MissingBg);
    // Author !important beats inline normal; UA !important beats inline !important.
    try expectStr("purple", styles[2].get("color") orelse return error.MissingColor);
    try expectStr("hidden", styles[2].get("visibility") orelse return error.MissingVisibility);
}
