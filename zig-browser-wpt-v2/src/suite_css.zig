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
        .run_fn = testRootPseudoClass,
    },
    .{
        .subsystem = .css,
        .id = "css/at-supports",
        .name = "@supports feature query conditional rule",
        .run_fn = testAtSupportsRule,
    },
    .{
        .subsystem = .css,
        .id = "css/selector-is-where",
        .name = "Selectors Level 4 :is() / :where() selector lists",
        .run_fn = testIsWhereSelectors,
    },
    .{
        .subsystem = .css,
        .id = "css/values-calc",
        .name = "CSS Values calc() expression evaluation",
        .run_fn = testCalcLengthEvaluation,
    },
    .{
        .subsystem = .css,
        .id = "css/calc-mixed-units-and-nesting",
        .name = "CSS calc() mixed units (%, vw, rem), nested parens, unary minus, and invalid rejection",
        .run_fn = testCalcMixedUnitsAndNesting,
    },
    .{
        .subsystem = .css,
        .id = "css/at-supports-combinators-and-media",
        .name = "@supports boolean combinators (not/and/or), custom props, and nested @media",
        .run_fn = testAtSupportsCombinatorsAndMedia,
    },
    .{
        .subsystem = .css,
        .id = "css/is-where-specificity-and-forgiving",
        .name = ":is() max specificity, :where() zero specificity, and forgiving selector lists",
        .run_fn = testIsWhereSpecificityAndForgiving,
    },
    .{
        .subsystem = .css,
        .id = "css/root-custom-props-cascade",
        .name = ":root custom property propagation and UA/Author/Inline !important precedence",
        .run_fn = testRootCustomPropsAndImportanceLadder,
    },
    .{
        .subsystem = .css,
        .id = "css/attribute-selectors-and-siblings",
        .name = "Attribute selectors (^=, $=, *=, ~=, |=) and sibling combinators (+, ~)",
        .run_fn = testAttributeSelectorsAndSiblingCombinators,
    },
    .{
        .subsystem = .css,
        .id = "css/first-last-child-and-state-pseudos",
        .name = ":first-child, :last-child, :focus, :checked, :disabled, and :hover matching",
        .run_fn = testFirstLastChildAndStatePseudos,
    },
    .{
        .subsystem = .css,
        .id = "css/var-nested-fallback-and-cycle-guard",
        .name = "Chained var() nested fallbacks and cyclic custom property termination",
        .run_fn = testVarNestedFallbackAndCycleGuard,
    },
};
