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

fn testCalcMixedUnitsAndNesting(_: std.mem.Allocator) !void {
    const ctx = css.LengthContext{
        .em_px = 20,
        .rem_px = 16,
        .viewport_width = 800,
        .viewport_height = 600,
        .percent_base = 400,
    };

    const mixed = css.values.parseLength("calc(100% - 20px)") orelse return error.UnsupportedCalc;
    try expect(mixed.is_calc);
    try expectApprox(380.0, mixed.toPx(ctx), 0.01);
    try expectApprox(480.0, mixed.toPx(.{ .percent_base = 500 }), 0.01);

    const multi = css.values.parseLength("calc(50vw + 2rem - 10px)") orelse return error.UnsupportedCalc;
    try expectApprox(422.0, multi.toPx(ctx), 0.01);

    const nested = css.values.parseLength("calc((10px + 5px) * 2)") orelse return error.UnsupportedCalc;
    try expectApprox(30.0, nested.toPx(ctx), 0.01);

    const unary = css.values.parseLength("calc(-(10px + 5px) + 25px)") orelse return error.UnsupportedCalc;
    try expectApprox(10.0, unary.toPx(ctx), 0.01);

    // Invalid calc expressions must fail closed.
    try expect(css.values.parseLength("calc()") == null);
    try expect(css.values.parseLength("calc(10px / 0)") == null);
    try expect(css.values.parseLength("calc(10px * 20px)") == null);
    try expect(css.values.parseLength("calc(10px+20px)") == null);
}

fn testAtSupportsCombinatorsAndMedia(allocator: std.mem.Allocator) !void {
    const src =
        \\@supports (display: grid) { .g { display: grid; } }
        \\@supports (display: bogus-layout) { .skip1 { display: block; } }
        \\@supports not (display: bogus-layout) { .ok-not { color: green; } }
        \\@supports (display: flex) and (color: #112233) { .ok-and { display: flex; } }
        \\@supports (display: bogus) or (width: calc(100px + 20px)) { .ok-or { width: calc(100px + 20px); } }
        \\@supports (display: grid) and (display: flex) or (color: red) { .skip-mixed { color: orange; } }
        \\@supports (--theme-gap: 8px) { .ok-var { gap: 8px; } }
        \\@media (min-width: 800px) { @supports (display: grid) { .media-supports { display: grid; } } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    try expectEq(usize, 6, sheet.rules.len);
    try expectStr(".g", sheet.rules[0].selectors[0]);
    try expectStr(".ok-not", sheet.rules[1].selectors[0]);
    try expectStr(".ok-and", sheet.rules[2].selectors[0]);
    try expectStr(".ok-or", sheet.rules[3].selectors[0]);
    try expectStr(".ok-var", sheet.rules[4].selectors[0]);
    try expectStr(".media-supports", sheet.rules[5].selectors[0]);
    try expect(sheet.rules[5].matchesMedia(.{ .viewport_width = 1000 }));
    try expect(!sheet.rules[5].matchesMedia(.{ .viewport_width = 500 }));
}

fn testIsWhereSpecificityAndForgiving(allocator: std.mem.Allocator) !void {
    const elems = [_]css.Element{
        .{ .tag = "article" },
        .{ .tag = "h2", .id = "hero", .classes = &.{"title"}, .parent = 0 },
        .{ .tag = "p", .parent = 0 },
    };

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    // :where() has zero specificity; :is() takes max specificity of its arguments.
    const where_sel = try css.selector.parseSelector(aa, ":where(#hero, .title, h2)", 4);
    try expect(css.selector.matches(where_sel, &elems, 1));
    try expect(where_sel.specificity().eql(.{ .a = 0, .b = 0, .c = 0 }));

    const is_sel = try css.selector.parseSelector(aa, ":is(#hero, .title, h2)", 4);
    try expect(css.selector.matches(is_sel, &elems, 1));
    try expect(is_sel.specificity().eql(.{ .a = 1, .b = 0, .c = 0 }));

    // Forgiving selector list skips unknown pseudo-classes without invalidating the list.
    const forgiving = try css.selector.parseSelector(aa, ":is(h2, :totally-unknown)", 4);
    try expect(css.selector.matches(forgiving, &elems, 1));

    var sheet = try css.parser.parseStylesheet(allocator,
        \\:where(#hero) { color: gray; }
        \\h2 { color: navy; }
        \\:is(#hero, h3) { background-color: gold; }
        \\.title { background-color: silver; }
    , .{});
    defer sheet.deinit();
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet, .origin = .author }};
    var computed = try css.cascade.computeElementStyle(allocator, &elems, 1, &sources, null, null, .{}, .{});
    defer computed.deinit();
    try expectStr("navy", computed.get("color") orelse return error.MissingColor);
    try expectStr("gold", computed.get("background-color") orelse return error.MissingBg);
}

fn testRootCustomPropsAndImportanceLadder(allocator: std.mem.Allocator) !void {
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

fn testAttributeSelectorsAndSiblingCombinators(allocator: std.mem.Allocator) !void {
    const attrs_a = [_]css.Attribute{
        .{ .name = "href", .value = "https://example.com/docs/guide.pdf" },
        .{ .name = "data-role", .value = "primary nav-link" },
        .{ .name = "lang", .value = "en-US" },
    };
    const elems = [_]css.Element{
        .{ .tag = "nav", .parent = null },
        .{ .tag = "h2", .parent = 0, .prev_sibling = null, .next_sibling = 2 },
        .{ .tag = "a", .parent = 0, .prev_sibling = 1, .next_sibling = 3, .attrs = &attrs_a },
        .{ .tag = "span", .parent = 0, .prev_sibling = 2, .next_sibling = null },
    };

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    try expect(css.selector.matches(try css.selector.parseSelector(aa, "a[href^=\"https://\"]", 4), &elems, 2));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "a[href$=\".pdf\"]", 4), &elems, 2));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "a[href*=\"/docs/\"]", 4), &elems, 2));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "a[data-role~=\"nav-link\"]", 4), &elems, 2));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "a[lang|=\"en\"]", 4), &elems, 2));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "h2 + a", 4), &elems, 2));
    try expect(!css.selector.matches(try css.selector.parseSelector(aa, "h2 + span", 4), &elems, 3));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "h2 ~ span", 4), &elems, 3));
}

fn testFirstLastChildAndStatePseudos(allocator: std.mem.Allocator) !void {
    const elems = [_]css.Element{
        .{ .tag = "form", .parent = null },
        .{ .tag = "input", .parent = 0, .prev_sibling = null, .next_sibling = 2, .state = .{ .focus = true, .checked = true } },
        .{ .tag = "button", .parent = 0, .prev_sibling = 1, .next_sibling = null, .state = .{ .disabled = true, .hover = true } },
    };

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    try expect(css.selector.matches(try css.selector.parseSelector(aa, "input:first-child:focus:checked", 4), &elems, 1));
    try expect(!css.selector.matches(try css.selector.parseSelector(aa, "input:last-child", 4), &elems, 1));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "button:last-child:disabled:hover", 4), &elems, 2));
    try expect(!css.selector.matches(try css.selector.parseSelector(aa, "button:first-child", 4), &elems, 2));
}

fn testVarNestedFallbackAndCycleGuard(allocator: std.mem.Allocator) !void {
    const src =
        \\html { --a: var(--b); --b: var(--a); --ok: #00aa55; }
        \\div { color: var(--missing1, var(--missing2, var(--ok))); background-color: var(--a, #cccccc); }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{
        .{ .tag = "html", .parent = null },
        .{ .tag = "div", .parent = 0 },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var root_style = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer root_style.deinit();
    var div_style = try css.cascade.computeElementStyle(allocator, &elems, 1, &sources, null, &root_style, .{}, .{});
    defer div_style.deinit();

    try expectStr("#00aa55", div_style.get("color") orelse return error.MissingColor);
    // Cycle guard terminates without infinite recursion and resolves cleanly.
    try expect(div_style.get("background-color") != null);
}

fn testNthChildOfSelectorAndSpecificity(allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const elems = [_]css.Element{
        .{ .tag = "ul", .parent = null },
        .{ .tag = "li", .parent = 0, .prev_sibling = null, .next_sibling = 2, .classes = &.{"item"} },
        .{ .tag = "li", .parent = 0, .prev_sibling = 1, .next_sibling = 3, .classes = &.{ "item", "hi" } },
        .{ .tag = "span", .parent = 0, .prev_sibling = 2, .next_sibling = 4, .classes = &.{"hi"} },
        .{ .tag = "li", .parent = 0, .prev_sibling = 3, .next_sibling = 5, .classes = &.{"item"} },
        .{ .tag = "li", .parent = 0, .prev_sibling = 4, .next_sibling = 6, .classes = &.{ "item", "hi" } },
        .{ .tag = "p", .parent = 0, .prev_sibling = 5, .next_sibling = null },
    };

    // Negative An+B (-n+3 matches positions 1, 2, 3)
    const first_three = try css.selector.parseSelector(aa, ":nth-child(-n+3)", 4);
    try expect(css.selector.matches(first_three, &elems, 1));
    try expect(css.selector.matches(first_three, &elems, 3));
    try expect(!css.selector.matches(first_three, &elems, 4));

    // :nth-child(2n+1 of .hi): matching .hi children are indices 2 (#1), 3 (#2), 5 (#3) -> odd matches 2 and 5
    const nth_of = try css.selector.parseSelector(aa, ":nth-child(2n+1 of .hi)", 4);
    try expect(!css.selector.matches(nth_of, &elems, 1));
    try expect(css.selector.matches(nth_of, &elems, 2));
    try expect(!css.selector.matches(nth_of, &elems, 3));
    try expect(css.selector.matches(nth_of, &elems, 5));
    try expect(nth_of.specificity().eql(.{ .a = 0, .b = 2, .c = 0 }));

    // :nth-last-child(1 of li.hi): last li.hi is index 5, specificity = (0, 2, 1)
    const nth_last_of = try css.selector.parseSelector(aa, ":nth-last-child(1 of li.hi)", 4);
    try expect(!css.selector.matches(nth_last_of, &elems, 2));
    try expect(css.selector.matches(nth_last_of, &elems, 5));
    try expect(nth_last_of.specificity().eql(.{ .a = 0, .b = 2, .c = 1 }));
}

fn testOfTypeAndOnlyChildPseudos(allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const elems = [_]css.Element{
        .{ .tag = "section", .parent = null },
        .{ .tag = "li", .parent = 0, .prev_sibling = null, .next_sibling = 2 },
        .{ .tag = "li", .parent = 0, .prev_sibling = 1, .next_sibling = 3 },
        .{ .tag = "span", .parent = 0, .prev_sibling = 2, .next_sibling = 4 },
        .{ .tag = "li", .parent = 0, .prev_sibling = 3, .next_sibling = 5 },
        .{ .tag = "li", .parent = 0, .prev_sibling = 4, .next_sibling = null },
        .{ .tag = "div", .parent = null },
        .{ .tag = "em", .parent = 6, .prev_sibling = null, .next_sibling = null },
    };

    try expect(css.selector.matches(try css.selector.parseSelector(aa, "li:first-of-type", 4), &elems, 1));
    try expect(!css.selector.matches(try css.selector.parseSelector(aa, "li:first-of-type", 4), &elems, 2));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "li:last-of-type", 4), &elems, 5));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "li:nth-of-type(even)", 4), &elems, 2));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "li:nth-of-type(even)", 4), &elems, 5));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "li:nth-last-of-type(2)", 4), &elems, 4));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "span:only-of-type", 4), &elems, 3));
    try expect(!css.selector.matches(try css.selector.parseSelector(aa, "span:only-child", 4), &elems, 3));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "em:only-child", 4), &elems, 7));
}

fn testComplexNotSelectorAndStrictness(allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const elems = [_]css.Element{
        .{ .tag = "nav", .parent = null },
        .{ .tag = "a", .parent = 0, .classes = &.{"primary"} },
        .{ .tag = "main", .parent = null },
        .{ .tag = "a", .parent = 2, .classes = &.{"secondary"} },
    };

    const not_nav_a = try css.selector.parseSelector(aa, "a:not(nav > a)", 4);
    try expect(!css.selector.matches(not_nav_a, &elems, 1));
    try expect(css.selector.matches(not_nav_a, &elems, 3));
    try expect(not_nav_a.specificity().eql(.{ .a = 0, .b = 0, .c = 3 }));

    // Strict :not() must reject invalid selector list arguments.
    try expect(if (css.selector.parseSelector(aa, "a:not(.ok, :bogus-pseudo)", 4)) |_| false else |err| err == error.InvalidSelector);
    try expect(if (css.selector.parseSelector(aa, "a:not()", 4)) |_| false else |err| err == error.InvalidSelector);
}

fn testForgivingIsWhereComplexAndDepth(allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const elems = [_]css.Element{
        .{ .tag = "nav", .parent = null },
        .{ .tag = "a", .id = "cta", .parent = 0, .classes = &.{"primary"} },
    };

    const is_forgiving = try css.selector.parseSelector(aa, ":is(:unknown-pseudo, nav > a.primary)", 4);
    try expect(css.selector.matches(is_forgiving, &elems, 1));
    try expect(is_forgiving.specificity().eql(.{ .a = 0, .b = 1, .c = 2 }));

    const where_zero = try css.selector.parseSelector(aa, ":where(#cta, nav > a.primary, :unknown-pseudo)", 4);
    try expect(css.selector.matches(where_zero, &elems, 1));
    try expect(where_zero.specificity().eql(.{ .a = 0, .b = 0, .c = 0 }));

    // Recursion depth limit is strictly enforced.
    try expect(if (css.selector.parseSelector(aa, ":is(:not(:where(:is(div))))", 3)) |_| false else |err| err == error.NestingLimitExceeded);
}

fn testMediaRangeSyntaxSingleAndDouble(allocator: std.mem.Allocator) !void {
    const src =
        \\.box { display: block; color: black; margin-top: 0px; }
        \\@media (width >= 768px) { .box { display: flex; } }
        \\@media (400px <= width <= 1024px) { .box { color: blue; } }
        \\@media (min-height: 600px) and (max-height: 900px) { .box { margin-top: 12px; } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"box"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var mid = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 800,
        .viewport_height = 750,
    }, .{});
    defer mid.deinit();
    try expectStr("flex", mid.get("display") orelse return error.MissingDisplay);
    try expectStr("blue", mid.get("color") orelse return error.MissingColor);
    try expectStr("12px", mid.get("margin-top") orelse return error.MissingMarginTop);

    var wide = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 1280,
        .viewport_height = 950,
    }, .{});
    defer wide.deinit();
    try expectStr("flex", wide.get("display") orelse return error.MissingDisplay);
    try expectStr("black", wide.get("color") orelse return error.MissingColor);
    try expectStr("0px", wide.get("margin-top") orelse return error.MissingMarginTop);
}

fn testMediaPrefersColorSchemeAndReducedMotion(allocator: std.mem.Allocator) !void {
    const src =
        \\.card { background-color: white; animation: spin 1s; transition: none; }
        \\@media (prefers-color-scheme: dark) { .card { background-color: #111111; } }
        \\@media (prefers-reduced-motion: reduce) { .card { animation: none; } }
        \\@media not (prefers-reduced-motion: reduce) { .card { transition: opacity 0.2s; } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"card"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var dark_reduced = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{
        .color_scheme = .dark,
        .reduced_motion = .reduce,
    }, .{});
    defer dark_reduced.deinit();
    try expectStr("#111111", dark_reduced.get("background-color") orelse return error.MissingBg);
    try expectStr("none", dark_reduced.get("animation") orelse return error.MissingAnimation);
    try expectStr("none", dark_reduced.get("transition") orelse return error.MissingTransition);

    var light_normal = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{
        .color_scheme = .light,
        .reduced_motion = .no_preference,
    }, .{});
    defer light_normal.deinit();
    try expectStr("white", light_normal.get("background-color") orelse return error.MissingBg);
    try expectStr("spin 1s", light_normal.get("animation") orelse return error.MissingAnimation);
    try expectStr("opacity 0.2s", light_normal.get("transition") orelse return error.MissingTransition);
}

fn testMediaOrientationAndBooleanCombinators(allocator: std.mem.Allocator) !void {
    const src =
        \\.view { padding-top: 8px; border-color: gray; max-width: 800px; }
        \\@media (orientation: portrait) { .view { padding-top: 4px; } }
        \\@media (width < 500px), (orientation: landscape) { .view { border-color: gold; } }
        \\@media ((width > 1200px) or (height >= 1000px)) { .view { max-width: 1400px; } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"view"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    // Portrait tall tablet (800x1024)
    var portrait = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 800,
        .viewport_height = 1024,
    }, .{});
    defer portrait.deinit();
    try expectStr("4px", portrait.get("padding-top") orelse return error.MissingPadding);
    try expectStr("gray", portrait.get("border-color") orelse return error.MissingBorder);
    try expectStr("1400px", portrait.get("max-width") orelse return error.MissingMaxWidth);

    // Landscape desktop (1280x720)
    var landscape = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 1280,
        .viewport_height = 720,
    }, .{});
    defer landscape.deinit();
    try expectStr("8px", landscape.get("padding-top") orelse return error.MissingPadding);
    try expectStr("gold", landscape.get("border-color") orelse return error.MissingBorder);
    try expectStr("1400px", landscape.get("max-width") orelse return error.MissingMaxWidth);
}

fn testMediaMalformedFailClosed(allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const bad_queries = [_][]const u8{
        "(400px <= width >= 1024px)",
        "(width == 800px)",
        "(width >= NaNpx)",
        "(unknown-feature: 10px)",
        "bogus and (width >= 100px)",
        "(width >= 100px",
        "()",
        "not",
        "(width >= 100px) and",
        "((((((((((((((((((width >= 1px))))))))))))))))))",
    };
    const ctx = css.MediaContext{ .viewport_width = 800, .viewport_height = 600 };
    for (bad_queries) |q| {
        const mq = try css.parser.parseMediaQuery(aa, q);
        try expect(!mq.matches(ctx));
    }
}

fn testShorthandInsetAndLonghandOverride(allocator: std.mem.Allocator) !void {
    const src =
        \\.overlay {
        \\  inset: 10px 20px 30px;
        \\  left: 44px;
        \\}
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"overlay"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var st = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer st.deinit();

    try expectStr("10px", st.get("top") orelse return error.MissingTop);
    try expectStr("20px", st.get("right") orelse return error.MissingRight);
    try expectStr("30px", st.get("bottom") orelse return error.MissingBottom);
    try expectStr("44px", st.get("left") orelse return error.MissingLeft);
    try expect(css.parser.evalSupportsCondition("(inset: 10px 20px)"));
}

fn testShorthandEllipticalBorderRadiusAndFlexInitial(allocator: std.mem.Allocator) !void {
    const src =
        \\.chip {
        \\  border-radius: 8px 16px / 4px 12px;
        \\  border-bottom-left-radius: 2px;
        \\  flex: initial;
        \\  flex-grow: 3;
        \\  gap: 12px 24px;
        \\  row-gap: 6px;
        \\}
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"chip"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var st = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer st.deinit();

    try expectStr("8px", st.get("border-top-left-radius") orelse return error.MissingRadius);
    try expectStr("16px", st.get("border-top-right-radius") orelse return error.MissingRadius);
    try expectStr("8px", st.get("border-bottom-right-radius") orelse return error.MissingRadius);
    try expectStr("2px", st.get("border-bottom-left-radius") orelse return error.MissingRadius);
    try expectStr("3", st.get("flex-grow") orelse return error.MissingFlex);
    try expectStr("1", st.get("flex-shrink") orelse return error.MissingFlex);
    try expectStr("auto", st.get("flex-basis") orelse return error.MissingFlex);
    try expectStr("6px", st.get("row-gap") orelse return error.MissingGap);
    try expectStr("24px", st.get("column-gap") orelse return error.MissingGap);
}

fn testAbsoluteUnitsAndCalcHardening(_: std.mem.Allocator) !void {
    const lctx = css.LengthContext{
        .em_px = 16,
        .rem_px = 16,
        .viewport_width = 800,
        .viewport_height = 600,
        .percent_base = 200,
    };

    try expectApprox(96.0, (css.values.parseLength("1in") orelse return error.InvalidLen).toPx(lctx), 0.01);
    try expectApprox(32.0, (css.values.parseLength("2pc") orelse return error.InvalidLen).toPx(lctx), 0.01);
    try expectApprox(96.0 / 2.54, (css.values.parseLength("1cm") orelse return error.InvalidLen).toPx(lctx), 0.05);
    try expectApprox(96.0 / 25.4, (css.values.parseLength("1mm") orelse return error.InvalidLen).toPx(lctx), 0.05);
    try expectApprox(80.0, (css.values.parseLength("calc(1in - 16px)") orelse return error.InvalidLen).toPx(lctx), 0.01);
    try expectApprox(100.0 + 96.0 / 2.54, (css.values.parseLength("calc(50% + 1cm)") orelse return error.InvalidLen).toPx(lctx), 0.05);
    try expectApprox(0.0, (css.values.parseLength("calc(0px + 0%)") orelse return error.InvalidLen).toPx(lctx), 0.01);

    // Invalid / overflow / unitless addition in calc() must fail closed.
    try expect(css.values.parseLength("calc(0 + 10px)") == null);
    try expect(css.values.parseLength("calc(1e38px * 10)") == null);
    try expect(css.values.parseLength("calc(10px / (2 - 2))") == null);
}

fn testMinMaxClampMathFunctions(_: std.mem.Allocator) !void {
    const ctx_narrow = css.LengthContext{ .viewport_width = 300, .viewport_height = 600, .percent_base = 200 };
    const ctx_wide = css.LengthContext{ .viewport_width = 1200, .viewport_height = 800, .percent_base = 1000 };

    const mn = css.values.parseLength("min(50vw, 400px)") orelse return error.UnsupportedMin;
    try expectApprox(150.0, mn.toPx(ctx_narrow), 0.01);
    try expectApprox(400.0, mn.toPx(ctx_wide), 0.01);

    const mx = css.values.parseLength("max(100px, 20%)") orelse return error.UnsupportedMax;
    try expectApprox(100.0, mx.toPx(ctx_narrow), 0.01);
    try expectApprox(200.0, mx.toPx(ctx_wide), 0.01);

    const cl = css.values.parseLength("clamp(120px, 50%, 360px)") orelse return error.UnsupportedClamp;
    try expectApprox(120.0, cl.toPx(ctx_narrow), 0.01);
    try expectApprox(360.0, cl.toPx(ctx_wide), 0.01);
    try expectApprox(250.0, cl.toPx(.{ .percent_base = 500 }), 0.01);

    // Invalid clamp argument counts must fail closed.
    try expect(css.values.parseLength("clamp(10px, 20px)") == null);
    try expect(css.values.parseLength("min()") == null);
}

fn testMediaKleeneRangeAndUnknownLogic(allocator: std.mem.Allocator) !void {
    const src =
        \\@media (400px <= width <= 800px) { .range { width: 500px; } }
        \\@media not ((unknown-feature: 1) or (min-width: 1200px)) { .kleene-not { color: red; } }
        \\@media (unknown-feature: 1) or (min-width: 600px) { .kleene-or { color: green; } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const cls_range = [_][]const u8{"range"};
    const cls_not = [_][]const u8{"kleene-not"};
    const cls_or = [_][]const u8{"kleene-or"};
    const elems = [_]css.Element{
        .{ .tag = "div", .classes = &cls_range },
        .{ .tag = "div", .classes = &cls_not },
        .{ .tag = "div", .classes = &cls_or },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    // Range syntax matches at 600px, fails at 900px.
    var st_mid = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{ .viewport_width = 600 }, .{});
    defer st_mid.deinit();
    try expectStr("500px", st_mid.get("width") orelse return error.MissingRangeWidth);

    var st_wide = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{ .viewport_width = 900 }, .{});
    defer st_wide.deinit();
    try expect(st_wide.get("width") == null);

    // Kleene 3-valued logic: not(unknown or false) == not(unknown) == unknown -> does not match.
    var st_not = try css.cascade.computeElementStyle(allocator, &elems, 1, &sources, null, null, .{ .viewport_width = 600 }, .{});
    defer st_not.deinit();
    try expect(st_not.get("color") == null);

    // Kleene 3-valued logic: unknown or true == true -> matches.
    var st_or = try css.cascade.computeElementStyle(allocator, &elems, 2, &sources, null, null, .{ .viewport_width = 600 }, .{});
    defer st_or.deinit();
    try expectStr("green", st_or.get("color") orelse return error.MissingKleeneOr);
}

fn testCustomPropIacvtAndFallback(allocator: std.mem.Allocator) !void {
    const src =
        \\html { --missing-chain: var(--never-defined); color: #123456; }
        \\p { color: #ff0000; color: var(--missing-chain); }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{
        .{ .tag = "html", .parent = null },
        .{ .tag = "p", .parent = 0 },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var root_style = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer root_style.deinit();
    var p_style = try css.cascade.computeElementStyle(allocator, &elems, 1, &sources, null, &root_style, .{}, .{});
    defer p_style.deinit();

    // Per CSS Variables Level 1, IACVT on an inherited property (`color`) falls back
    // to the inherited value (#123456), NOT the earlier author declaration (#ff0000).
    try expectStr("#123456", p_style.get("color") orelse return error.MissingIacvtInheritedColor);
}

fn testSelectorNthOfTypeAndEmpty(allocator: std.mem.Allocator) !void {
    const elems = [_]css.Element{
        .{ .tag = "section", .parent = null },
        .{ .tag = "h1", .parent = 0, .prev_sibling = null, .next_sibling = 2 },
        .{ .tag = "p", .parent = 0, .prev_sibling = 1, .next_sibling = 3 },
        .{ .tag = "p", .parent = 0, .prev_sibling = 2, .next_sibling = null },
    };

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const second_p = try css.selector.parseSelector(aa, "p:nth-of-type(2)", 4);
    try expect(!css.selector.matches(second_p, &elems, 2));
    try expect(css.selector.matches(second_p, &elems, 3));

    const first_p = try css.selector.parseSelector(aa, "p:first-of-type", 4);
    try expect(css.selector.matches(first_p, &elems, 2));
    try expect(!css.selector.matches(first_p, &elems, 3));
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .css,
        .id = "css/specificity-and-important",
        .name = "Selector specificity (#id > .class > tag) and !important override",
        .upstream_path = "wpt/css/css-cascade/important-prop.html",
        .source_suite = .wpt,
        .run_fn = testSpecificityAndImportance,
    },
    .{
        .subsystem = .css,
        .id = "css/cascade-origin-inline",
        .name = "Cascade origin order (UA < Author < Inline style)",
        .upstream_path = "wpt/css/css-cascade/cascade-origin-inline.html",
        .source_suite = .wpt,
        .run_fn = testCascadeOriginOrder,
    },
    .{
        .subsystem = .css,
        .id = "css/media-queries",
        .name = "@media viewport min-width and prefers-color-scheme",
        .upstream_path = "wpt/css/mediaqueries/prefers-color-scheme.html",
        .source_suite = .wpt,
        .run_fn = testMediaQueriesViewportAndColorScheme,
    },
    .{
        .subsystem = .css,
        .id = "css/selectors-nth-and-not",
        .name = "Structural :nth-child(2n+1) and :not() selectors",
        .upstream_path = "wpt/css/selectors/nth-child-basic.html",
        .source_suite = .wpt,
        .run_fn = testSelectorsNthChildAndNot,
    },
    .{
        .subsystem = .css,
        .id = "css/custom-props-and-inheritance",
        .name = "CSS custom properties (--var), var() fallback, and property inheritance",
        .upstream_path = "wpt/css/css-variables/variable-substitution-basic.html",
        .source_suite = .wpt,
        .run_fn = testCustomPropertiesAndInheritance,
    },
    .{
        .subsystem = .css,
        .id = "css/shorthand-expansion",
        .name = "Shorthand expansion for margin, padding, and border",
        .upstream_path = "wpt/css/css-box/margin-shorthand.html",
        .source_suite = .wpt,
        .run_fn = testShorthandExpansion,
    },
    .{
        .subsystem = .css,
        .id = "css/selector-root-pseudo",
        .name = "CSS :root pseudo-class matches document root element",
        .upstream_path = "wpt/css/selectors/root-pseudo.html",
        .source_suite = .wpt,
        .run_fn = testRootPseudoClass,
    },
    .{
        .subsystem = .css,
        .id = "css/at-supports",
        .name = "@supports feature query conditional rule",
        .upstream_path = "wpt/css/css-conditional/at-supports-001.html",
        .source_suite = .wpt,
        .run_fn = testAtSupportsRule,
    },
    .{
        .subsystem = .css,
        .id = "css/selector-is-where",
        .name = "Selectors Level 4 :is() / :where() selector lists",
        .upstream_path = "wpt/css/selectors/is-where-basic.html",
        .source_suite = .wpt,
        .run_fn = testIsWhereSelectors,
    },
    .{
        .subsystem = .css,
        .id = "css/values-calc",
        .name = "CSS Values calc() expression evaluation",
        .upstream_path = "wpt/css/css-values/calc-length-basic.html",
        .source_suite = .wpt,
        .run_fn = testCalcLengthEvaluation,
    },
    .{
        .subsystem = .css,
        .id = "css/calc-mixed-units-and-nesting",
        .name = "CSS calc() mixed units (%, vw, rem), nested parens, unary minus, and invalid rejection",
        .upstream_path = "wpt/css/css-values/calc-nesting-001.html",
        .source_suite = .wpt,
        .run_fn = testCalcMixedUnitsAndNesting,
    },
    .{
        .subsystem = .css,
        .id = "css/at-supports-combinators-and-media",
        .name = "@supports boolean combinators (not/and/or), custom props, and nested @media",
        .upstream_path = "wpt/css/css-conditional/at-supports-040.html",
        .source_suite = .wpt,
        .run_fn = testAtSupportsCombinatorsAndMedia,
    },
    .{
        .subsystem = .css,
        .id = "css/is-where-specificity-and-forgiving",
        .name = ":is() max specificity, :where() zero specificity, and forgiving selector lists",
        .upstream_path = "wpt/css/selectors/is-specificity.html",
        .source_suite = .wpt,
        .run_fn = testIsWhereSpecificityAndForgiving,
    },
    .{
        .subsystem = .css,
        .id = "css/root-custom-props-cascade",
        .name = ":root custom property propagation and UA/Author/Inline !important precedence",
        .upstream_path = "wpt/css/css-cascade/important-origin-precedence.html",
        .source_suite = .wpt,
        .run_fn = testRootCustomPropsAndImportanceLadder,
    },
    .{
        .subsystem = .css,
        .id = "css/attribute-selectors-and-siblings",
        .name = "Attribute selectors (^=, $=, *=, ~=, |=) and sibling combinators (+, ~)",
        .upstream_path = "wpt/css/selectors/attribute-selectors-basic.html",
        .source_suite = .wpt,
        .run_fn = testAttributeSelectorsAndSiblingCombinators,
    },
    .{
        .subsystem = .css,
        .id = "css/first-last-child-and-state-pseudos",
        .name = ":first-child, :last-child, :focus, :checked, :disabled, and :hover matching",
        .upstream_path = "wpt/css/selectors/user-action-pseudos.html",
        .source_suite = .wpt,
        .run_fn = testFirstLastChildAndStatePseudos,
    },
    .{
        .subsystem = .css,
        .id = "css/var-nested-fallback-and-cycle-guard",
        .name = "Chained var() nested fallbacks and cyclic custom property termination",
        .upstream_path = "wpt/css/css-variables/variable-cycles.html",
        .source_suite = .wpt,
        .run_fn = testVarNestedFallbackAndCycleGuard,
    },
    .{
        .subsystem = .css,
        .id = "css/nth-child-of-selector-and-specificity",
        .name = "Selectors L4 :nth-child / :nth-last-child(An+B of S), negative step, and specificity",
        .upstream_path = "wpt/css/selectors/nth-child-of-s.html",
        .source_suite = .wpt,
        .run_fn = testNthChildOfSelectorAndSpecificity,
    },
    .{
        .subsystem = .css,
        .id = "css/of-type-and-only-child-pseudos",
        .name = "Structural :first-of-type, :last-of-type, :nth-of-type, :only-of-type, and :only-child",
        .upstream_path = "wpt/css/selectors/of-type-selectors.html",
        .source_suite = .wpt,
        .run_fn = testOfTypeAndOnlyChildPseudos,
    },
    .{
        .subsystem = .css,
        .id = "css/complex-not-selector-and-strictness",
        .name = "Complex selector inside :not(), specificity accumulation, and strict error rejection",
        .upstream_path = "wpt/css/selectors/not-complex.html",
        .source_suite = .wpt,
        .run_fn = testComplexNotSelectorAndStrictness,
    },
    .{
        .subsystem = .css,
        .id = "css/forgiving-is-where-complex-and-depth",
        .name = "Forgiving complex :is()/:where() lists, zero specificity, and depth bounds",
        .upstream_path = "wpt/css/selectors/is-where-parsing.html",
        .source_suite = .wpt,
        .run_fn = testForgivingIsWhereComplexAndDepth,
    },
    .{
        .subsystem = .css,
        .id = "css/media-range-syntax-single-and-double",
        .name = "@media L4 single/double range syntax (width >=, 400px <= width <= 1024px) and height",
        .upstream_path = "wpt/css/mediaqueries/mq-range-001.html",
        .source_suite = .wpt,
        .run_fn = testMediaRangeSyntaxSingleAndDouble,
    },
    .{
        .subsystem = .css,
        .id = "css/media-prefers-color-scheme-and-reduced-motion",
        .name = "@media prefers-color-scheme and prefers-reduced-motion (including negation)",
        .upstream_path = "wpt/css/mediaqueries/prefers-reduced-motion.html",
        .source_suite = .wpt,
        .run_fn = testMediaPrefersColorSchemeAndReducedMotion,
    },
    .{
        .subsystem = .css,
        .id = "css/media-orientation-and-boolean-combinators",
        .name = "@media orientation (portrait/landscape) with parenthesized or/comma boolean logic",
        .upstream_path = "wpt/css/mediaqueries/orientation.html",
        .source_suite = .wpt,
        .run_fn = testMediaOrientationAndBooleanCombinators,
    },
    .{
        .subsystem = .css,
        .id = "css/media-malformed-fail-closed",
        .name = "Malformed, unknown, and deeply nested @media queries fail closed without panic",
        .upstream_path = "wpt/css/mediaqueries/mq-invalid-media-type-layer-001.html",
        .source_suite = .wpt,
        .run_fn = testMediaMalformedFailClosed,
    },
    .{
        .subsystem = .css,
        .id = "css/shorthand-inset-and-longhand-override",
        .name = "CSS inset 1-4 value shorthand expansion, longhand override, and @supports check",
        .upstream_path = "wpt/css/css-logical/logical-box-inset.html",
        .source_suite = .wpt,
        .run_fn = testShorthandInsetAndLonghandOverride,
    },
    .{
        .subsystem = .css,
        .id = "css/shorthand-elliptical-border-radius-and-flex-initial",
        .name = "Elliptical border-radius (/), flex: initial, and gap longhand cascade overrides",
        .upstream_path = "wpt/css/css-backgrounds/border-radius-shorthand-001.html",
        .source_suite = .wpt,
        .run_fn = testShorthandEllipticalBorderRadiusAndFlexInitial,
    },
    .{
        .subsystem = .css,
        .id = "css/absolute-units-and-calc-hardening",
        .name = "Absolute CSS units (in, pc, cm, mm) in calc() and overflow/div-by-zero rejection",
        .upstream_path = "wpt/css/css-values/absolute-length-units-001.html",
        .source_suite = .wpt,
        .run_fn = testAbsoluteUnitsAndCalcHardening,
    },
    .{
        .subsystem = .css,
        .id = "css/values-min-max-clamp",
        .name = "CSS Values Level 4 min(), max(), and clamp() mixed-unit evaluation",
        .upstream_path = "wpt/css/css-values/minmax-length-percent-serialize.html",
        .source_suite = .wpt,
        .run_fn = testMinMaxClampMathFunctions,
    },
    .{
        .subsystem = .css,
        .id = "css/media-kleene-three-valued-logic",
        .name = "Media Queries Level 4 range syntax and Kleene 3-valued unknown logic",
        .upstream_path = "wpt/css/mediaqueries/test_media_queries.html",
        .source_suite = .wpt,
        .run_fn = testMediaKleeneRangeAndUnknownLogic,
    },
    .{
        .subsystem = .css,
        .id = "css/custom-props-iacvt-inheritance",
        .name = "CSS Variables Level 1 IACVT falls back to inherited value on inherited properties",
        .upstream_path = "wpt/css/css-variables/variable-invalid-at-computed-value-time.html",
        .source_suite = .wpt,
        .run_fn = testCustomPropIacvtAndFallback,
    },
    .{
        .subsystem = .css,
        .id = "css/selector-nth-of-type",
        .name = "Structural :nth-of-type() and :first-of-type sibling matching",
        .upstream_path = "wpt/css/selectors/nth-of-type-basic.html",
        .source_suite = .wpt,
        .run_fn = testSelectorNthOfTypeAndEmpty,
    },
};
