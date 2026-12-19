//! WPT-style CSS Cascade, Specificity, Selectors & Custom Properties conformance suite.

const std = @import("std");
const css = @import("css_v2");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const expect = runner.expect;
const expectEq = runner.expectEq;
const expectApprox = runner.expectApprox;
const expectStr = runner.expectStr;

fn testSpecificityAndImportance(allocator: std.mem.Allocator) !void {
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

fn testCascadeOriginOrder(allocator: std.mem.Allocator) !void {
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

fn testMediaQueriesViewportAndColorScheme(allocator: std.mem.Allocator) !void {
    const src =
        \\.box { width: 100px; color: black; }
        \\@media screen and (min-width: 768px) { .box { width: 320px; } }
        \\@media (prefers-color-scheme: dark) { .box { color: white; } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const classes = [_][]const u8{"box"};
    const elems = [_]css.Element{.{ .tag = "div", .classes = &classes }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var mobile_light = try css.cascade.computeElementStyle(
        allocator,
        &elems,
        0,
        &sources,
        null,
        null,
        .{ .viewport_width = 375, .viewport_height = 667, .color_scheme = .light },
        .{},
    );
    defer mobile_light.deinit();
    try expectStr("100px", mobile_light.get("width") orelse return error.MissingWidth);
    try expectStr("black", mobile_light.get("color") orelse return error.MissingColor);

    var desktop_dark = try css.cascade.computeElementStyle(
        allocator,
        &elems,
        0,
        &sources,
        null,
        null,
        .{ .viewport_width = 1280, .viewport_height = 800, .color_scheme = .dark },
        .{},
    );
    defer desktop_dark.deinit();
    try expectStr("320px", desktop_dark.get("width") orelse return error.MissingWidth);
    try expectStr("white", desktop_dark.get("color") orelse return error.MissingColor);
}

fn testSelectorsNthChildAndNot(allocator: std.mem.Allocator) !void {
    const cls_skip = [_][]const u8{"skip"};
    const elems = [_]css.Element{
        .{ .tag = "ul", .parent = null },
        .{ .tag = "li", .parent = 0, .prev_sibling = null, .next_sibling = 2 },
        .{ .tag = "li", .parent = 0, .prev_sibling = 1, .next_sibling = 3, .classes = &cls_skip },
        .{ .tag = "li", .parent = 0, .prev_sibling = 2, .next_sibling = 4 },
        .{ .tag = "li", .parent = 0, .prev_sibling = 3, .next_sibling = null },
    };

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const odd_sel = try css.selector.parseSelector(arena.allocator(), "ul > li:nth-child(2n+1)", 4);
    try expect(css.selector.matches(odd_sel, &elems, 1));
    try expect(!css.selector.matches(odd_sel, &elems, 2));
    try expect(css.selector.matches(odd_sel, &elems, 3));
    try expect(!css.selector.matches(odd_sel, &elems, 4));

    const not_sel = try css.selector.parseSelector(arena.allocator(), "li:not(.skip)", 4);
    try expect(css.selector.matches(not_sel, &elems, 1));
    try expect(!css.selector.matches(not_sel, &elems, 2));
    try expect(css.selector.matches(not_sel, &elems, 3));
}

fn testCustomPropertiesAndInheritance(allocator: std.mem.Allocator) !void {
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

fn testShorthandExpansion(allocator: std.mem.Allocator) !void {
    var sheet = try css.parser.parseStylesheet(allocator, ".b { margin: 10px 20px; padding: 4px 8px 12px 16px; border: 2px solid #ef4444; }", .{});
    defer sheet.deinit();

    const classes = [_][]const u8{"b"};
    const elems = [_]css.Element{.{ .tag = "div", .classes = &classes }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var style = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer style.deinit();

    const lctx = css.LengthContext{ .viewport_width = 800, .viewport_height = 600 };
    try expectApprox(10.0, style.getLengthPx("margin-top", lctx) orelse return error.MissingLength, 0.01);
    try expectApprox(20.0, style.getLengthPx("margin-right", lctx) orelse return error.MissingLength, 0.01);
    try expectApprox(4.0, style.getLengthPx("padding-top", lctx) orelse return error.MissingLength, 0.01);
    try expectApprox(16.0, style.getLengthPx("padding-left", lctx) orelse return error.MissingLength, 0.01);
    try expectApprox(2.0, style.getLengthPx("border-width", lctx) orelse return error.MissingLength, 0.01);
    try expectStr("solid", style.get("border-style") orelse return error.MissingBorderStyle);
    try expectStr("#ef4444", style.get("border-color") orelse return error.MissingBorderColor);
}

fn testAtSupportsRule(allocator: std.mem.Allocator) !void {
    const src = "@supports (display: grid) { .g { display: grid; } }";
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    try expect(sheet.rules.len == 1);
}

fn testIsWhereSelectors(allocator: std.mem.Allocator) !void {
    const elems = [_]css.Element{.{ .tag = "h2" }};
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const sel = try css.selector.parseSelector(arena.allocator(), ":is(h1, h2, h3)", 4);
    try expect(css.selector.matches(sel, &elems, 0));
}

fn testRootPseudoClass(allocator: std.mem.Allocator) !void {
    const elems = [_]css.Element{.{ .tag = "html", .parent = null }};
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const sel = try css.selector.parseSelector(arena.allocator(), ":root", 4);
    try expect(css.selector.matches(sel, &elems, 0));
}

fn testCalcLengthEvaluation(_: std.mem.Allocator) !void {
    const len = css.values.parseLength("calc(100px + 20px)") orelse return error.UnsupportedCalc;
    const px = len.toPx(.{ .viewport_width = 800, .viewport_height = 600 });
    try expectApprox(120.0, px, 0.01);
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .css,
        .id = "css/specificity-and-important",
        .name = "Selector specificity (#id > .class > tag) and !important override",
        .run_fn = testSpecificityAndImportance,
    },
    .{
        .subsystem = .css,
        .id = "css/cascade-origin-inline",
        .name = "Cascade origin order (UA < Author < Inline style)",
        .run_fn = testCascadeOriginOrder,
    },
    .{
        .subsystem = .css,
        .id = "css/media-queries",
        .name = "@media viewport min-width and prefers-color-scheme",
        .run_fn = testMediaQueriesViewportAndColorScheme,
    },
    .{
        .subsystem = .css,
        .id = "css/selectors-nth-and-not",
        .name = "Structural :nth-child(2n+1) and :not() selectors",
        .run_fn = testSelectorsNthChildAndNot,
    },
    .{
        .subsystem = .css,
        .id = "css/custom-props-and-inheritance",
        .name = "CSS custom properties (--var), var() fallback, and property inheritance",
        .run_fn = testCustomPropertiesAndInheritance,
    },
    .{
        .subsystem = .css,
        .id = "css/shorthand-expansion",
        .name = "Shorthand expansion for margin, padding, and border",
        .run_fn = testShorthandExpansion,
    },
    .{
        .subsystem = .css,
        .id = "css/selector-root-pseudo",
        .name = "CSS :root pseudo-class matches document root element",
        .expected_xfail = true,
        .xfail_reason = "zig-browser-css-v2 selector matcher does not yet implement :root pseudo-class (repro: :root { color: #111; } on <html>)",
        .run_fn = testRootPseudoClass,
    },
    .{
        .subsystem = .css,
        .id = "css/at-supports",
        .name = "@supports feature query conditional rule",
        .expected_xfail = true,
        .xfail_reason = "zig-browser-css-v2 skips @supports conditional blocks (repro: @supports (display: grid) { .g { display: grid; } })",
        .run_fn = testAtSupportsRule,
    },
    .{
        .subsystem = .css,
        .id = "css/selector-is-where",
        .name = "Selectors Level 4 :is() / :where() selector lists",
        .expected_xfail = true,
        .xfail_reason = "zig-browser-css-v2 does not yet implement :is()/:where() pseudo-classes (repro: :is(h1, h2, h3))",
        .run_fn = testIsWhereSelectors,
    },
    .{
        .subsystem = .css,
        .id = "css/values-calc",
        .name = "CSS Values calc() expression evaluation",
        .expected_xfail = true,
        .xfail_reason = "zig-browser-css-v2 values.parseLength does not yet evaluate calc() expressions (repro: calc(100px + 20px))",
        .run_fn = testCalcLengthEvaluation,
    },
};
