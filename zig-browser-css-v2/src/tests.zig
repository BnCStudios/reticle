const std = @import("std");
const css = @import("css_v2");

const testing = std.testing;

test "tokenizer: comments, strings, url escaping, dimensions, at-keywords" {
    const src =
        \\/* leading comment */
        \\@media screen and (min-width: 600px) {
        \\  .hero { background-image: url("img/a\)b.png"); content: "hi \"world\"\n"; width: 12.5rem; opacity: 50%; }
        \\}
    ;
    var tok = try css.Tokenizer.init(src, .{});
    var saw_comment = false;
    var saw_at = false;
    var saw_url = false;
    var saw_str = false;
    var saw_dim = false;
    var saw_pct = false;

    while (true) {
        const t = try tok.next();
        if (t.kind == .eof) break;
        switch (t.kind) {
            .comment => saw_comment = true,
            .at_keyword => {
                if (std.mem.eql(u8, t.text, "@media")) saw_at = true;
            },
            .url => saw_url = true,
            .string => saw_str = true,
            .dimension => {
                if (std.mem.eql(u8, t.text, "12.5rem")) saw_dim = true;
            },
            .percentage => {
                if (std.mem.eql(u8, t.text, "50%")) saw_pct = true;
            },
            else => {},
        }
    }

    try testing.expect(saw_comment);
    try testing.expect(saw_at);
    try testing.expect(saw_url);
    try testing.expect(saw_str);
    try testing.expect(saw_dim);
    try testing.expect(saw_pct);

    const unescaped = try css.parser.unescapeString(testing.allocator, "\"hi \\\"world\\\"\\n\\41 \"");
    defer testing.allocator.free(unescaped);
    try testing.expectEqualStrings("hi \"world\"\nA", unescaped);
}

test "parser: error recovery skips unknown rules and malformed declarations" {
    const src =
        \\@keyframes spin { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }
        \\@import "other.css";
        \\h1, h2 { broken_decl; : no_prop; color: red; margin:; font-size: 20px !IMPORTANT; }
        \\.after { display: block; }
    ;
    var sheet = try css.parser.parseStylesheet(testing.allocator, src, .{});
    defer sheet.deinit();

    try testing.expectEqual(@as(usize, 2), sheet.rules.len);
    try testing.expectEqual(@as(usize, 2), sheet.rules[0].selectors.len);
    try testing.expectEqualStrings("h1", sheet.rules[0].selectors[0]);
    try testing.expectEqualStrings("h2", sheet.rules[0].selectors[1]);
    try testing.expectEqual(@as(usize, 2), sheet.rules[0].declarations.len);
    try testing.expectEqualStrings("color", sheet.rules[0].declarations[0].property);
    try testing.expect(!sheet.rules[0].declarations[0].important);
    try testing.expectEqualStrings("font-size", sheet.rules[0].declarations[1].property);
    try testing.expect(sheet.rules[0].declarations[1].important);
    try testing.expectEqualStrings(".after", sheet.rules[1].selectors[0]);
}

test "selectors: tag, id, class, universal, and all 7 attribute operators" {
    const attrs = [_]css.Attribute{
        .{ .name = "type", .value = "text" },
        .{ .name = "rel", .value = "noopener noreferrer" },
        .{ .name = "lang", .value = "en-US" },
        .{ .name = "href", .value = "https://example.org/docs/guide.html" },
    };
    const classes = [_][]const u8{ "btn", "primary" };
    const elems = [_]css.Element{
        .{ .tag = "a", .id = "cta", .classes = &classes, .attrs = &attrs },
    };

    const cases = [_]struct { sel: []const u8, expect: bool }{
        .{ .sel = "*", .expect = true },
        .{ .sel = "a", .expect = true },
        .{ .sel = "A", .expect = true },
        .{ .sel = "div", .expect = false },
        .{ .sel = "#cta", .expect = true },
        .{ .sel = "#other", .expect = false },
        .{ .sel = ".btn.primary", .expect = true },
        .{ .sel = ".btn.missing", .expect = false },
        .{ .sel = "a#cta.btn[type]", .expect = true },
        .{ .sel = "[missing]", .expect = false },
        .{ .sel = "[type=text]", .expect = true },
        .{ .sel = "[type=\"TEXT\" i]", .expect = true },
        .{ .sel = "[type=password]", .expect = false },
        .{ .sel = "[rel~=noopener]", .expect = true },
        .{ .sel = "[rel~=open]", .expect = false },
        .{ .sel = "[lang|=en]", .expect = true },
        .{ .sel = "[lang|=fr]", .expect = false },
        .{ .sel = "[href^=\"https://\"]", .expect = true },
        .{ .sel = "[href^=\"http://\"]", .expect = false },
        .{ .sel = "[href$=\".html\"]", .expect = true },
        .{ .sel = "[href$=\".pdf\"]", .expect = false },
        .{ .sel = "[href*=\"example.org\"]", .expect = true },
        .{ .sel = "[href*=\"nope\"]", .expect = false },
    };

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    for (cases) |c| {
        const parsed = try css.selector.parseSelector(arena.allocator(), c.sel, 4);
        try testing.expectEqual(c.expect, css.selector.matches(parsed, &elems, 0));
    }
}

test "selectors: combinators (descendant, child, adjacent, general sibling)" {
    const elems = [_]css.Element{
        .{ .tag = "main", .id = "root" },
        .{ .tag = "section", .parent = 0, .next_sibling = 2 },
        .{ .tag = "div", .parent = 0, .prev_sibling = 1 },
        .{ .tag = "h2", .parent = 2, .next_sibling = 4 },
        .{ .tag = "p", .classes = &.{"lead"}, .parent = 2, .prev_sibling = 3, .next_sibling = 5 },
        .{ .tag = "span", .parent = 2, .prev_sibling = 4, .next_sibling = 6 },
        .{ .tag = "p", .classes = &.{"tail"}, .parent = 2, .prev_sibling = 5 },
    };

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const desc = try css.selector.parseSelector(aa, "main p", 4);
    try testing.expect(css.selector.matches(desc, &elems, 4));
    try testing.expect(css.selector.matches(desc, &elems, 6));
    try testing.expect(!css.selector.matches(desc, &elems, 5));

    const child = try css.selector.parseSelector(aa, "main > p", 4);
    try testing.expect(!css.selector.matches(child, &elems, 4));
    const direct_child = try css.selector.parseSelector(aa, "div > p", 4);
    try testing.expect(css.selector.matches(direct_child, &elems, 4));

    const adj = try css.selector.parseSelector(aa, "h2 + p", 4);
    try testing.expect(css.selector.matches(adj, &elems, 4));
    try testing.expect(!css.selector.matches(adj, &elems, 6));

    const gen = try css.selector.parseSelector(aa, "h2 ~ p", 4);
    try testing.expect(css.selector.matches(gen, &elems, 4));
    try testing.expect(css.selector.matches(gen, &elems, 6));
    try testing.expect(!css.selector.matches(gen, &elems, 3));
}

test "selectors: pseudo-classes (:first-child, :last-child, :nth-child, :not, states)" {
    const elems = [_]css.Element{
        .{ .tag = "ul" },
        .{ .tag = "li", .parent = 0, .next_sibling = 2, .state = .{ .hover = true } },
        .{ .tag = "li", .classes = &.{"skip"}, .parent = 0, .prev_sibling = 1, .next_sibling = 3, .state = .{ .disabled = true } },
        .{ .tag = "li", .parent = 0, .prev_sibling = 2, .next_sibling = 4, .state = .{ .focus = true, .checked = true } },
        .{ .tag = "li", .parent = 0, .prev_sibling = 3 },
    };

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    try testing.expect(css.selector.matches(try css.selector.parseSelector(aa, "li:first-child", 4), &elems, 1));
    try testing.expect(!css.selector.matches(try css.selector.parseSelector(aa, "li:first-child", 4), &elems, 2));
    try testing.expect(css.selector.matches(try css.selector.parseSelector(aa, "li:last-child", 4), &elems, 4));
    try testing.expect(!css.selector.matches(try css.selector.parseSelector(aa, "li:last-child", 4), &elems, 3));

    const odd = try css.selector.parseSelector(aa, "li:nth-child(odd)", 4);
    try testing.expect(css.selector.matches(odd, &elems, 1));
    try testing.expect(!css.selector.matches(odd, &elems, 2));
    try testing.expect(css.selector.matches(odd, &elems, 3));

    const even = try css.selector.parseSelector(aa, "li:nth-child(even)", 4);
    try testing.expect(css.selector.matches(even, &elems, 2));
    try testing.expect(css.selector.matches(even, &elems, 4));

    const formula = try css.selector.parseSelector(aa, "li:nth-child(2n+1)", 4);
    try testing.expect(css.selector.matches(formula, &elems, 1));
    try testing.expect(css.selector.matches(formula, &elems, 3));
    try testing.expect(!css.selector.matches(formula, &elems, 2));

    const neg = try css.selector.parseSelector(aa, "li:nth-child(-n+2)", 4);
    try testing.expect(css.selector.matches(neg, &elems, 1));
    try testing.expect(css.selector.matches(neg, &elems, 2));
    try testing.expect(!css.selector.matches(neg, &elems, 3));

    const not_skip = try css.selector.parseSelector(aa, "li:not(.skip)", 4);
    try testing.expect(css.selector.matches(not_skip, &elems, 1));
    try testing.expect(!css.selector.matches(not_skip, &elems, 2));

    try testing.expect(css.selector.matches(try css.selector.parseSelector(aa, "li:hover", 4), &elems, 1));
    try testing.expect(css.selector.matches(try css.selector.parseSelector(aa, "li:disabled", 4), &elems, 2));
    try testing.expect(css.selector.matches(try css.selector.parseSelector(aa, "li:focus:checked", 4), &elems, 3));
}

test "specificity: exact (a, b, c) and :not() contribution" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const s_univ = (try css.selector.parseSelector(aa, "*", 4)).specificity();
    try testing.expect(s_univ.eql(.{ .a = 0, .b = 0, .c = 0 }));

    const s_tag = (try css.selector.parseSelector(aa, "div > p", 4)).specificity();
    try testing.expect(s_tag.eql(.{ .a = 0, .b = 0, .c = 2 }));

    const s_cls = (try css.selector.parseSelector(aa, "a.btn[href]:hover", 4)).specificity();
    try testing.expect(s_cls.eql(.{ .a = 0, .b = 3, .c = 1 }));

    const s_id = (try css.selector.parseSelector(aa, "#nav ul li.active", 4)).specificity();
    try testing.expect(s_id.eql(.{ .a = 1, .b = 1, .c = 2 }));
    try testing.expectEqual(std.math.Order.gt, s_id.order(s_cls));

    const s_not = (try css.selector.parseSelector(aa, "li:not(#home, .skip)", 4)).specificity();
    try testing.expect(s_not.eql(.{ .a = 1, .b = 0, .c = 1 }));
}

test "media queries: viewport width and prefers-color-scheme toggling" {
    const src =
        \\body { color: black; background-color: white; }
        \\@media (max-width: 640px) { body { font-size: 14px; } }
        \\@media (min-width: 641px) { body { font-size: 18px; } }
        \\@media (prefers-color-scheme: dark) { body { color: white; background-color: #111; } }
        \\@media screen and (min-width: 800px) and (prefers-color-scheme: dark) { body { line-height: 1.6; } }
    ;
    var sheet = try css.parser.parseStylesheet(testing.allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "body" }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet, .origin = .author }};

    var mobile_light = try css.cascade.computeElementStyle(testing.allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 390,
        .color_scheme = .light,
    }, .{});
    defer mobile_light.deinit();
    try testing.expectEqualStrings("14px", mobile_light.get("font-size").?);
    try testing.expectEqualStrings("black", mobile_light.get("color").?);
    try testing.expect(mobile_light.get("line-height") == null);

    var desktop_dark = try css.cascade.computeElementStyle(testing.allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 1440,
        .color_scheme = .dark,
    }, .{});
    defer desktop_dark.deinit();
    try testing.expectEqualStrings("18px", desktop_dark.get("font-size").?);
    try testing.expectEqualStrings("white", desktop_dark.get("color").?);
    try testing.expectEqualStrings("1.6", desktop_dark.get("line-height").?);
}

test "values: colors (#rgb, #rgba, #rrggbb, #rrggbbaa, rgb, rgba, hsl, hsla, keywords)" {
    try testing.expect(css.values.parseColor("#f0a").?.rgba.eql(.{ .r = 255, .g = 0, .b = 170, .a = 255 }));
    try testing.expect(css.values.parseColor("#f0a8").?.rgba.eql(.{ .r = 255, .g = 0, .b = 170, .a = 136 }));
    try testing.expect(css.values.parseColor("#112233").?.rgba.eql(.{ .r = 0x11, .g = 0x22, .b = 0x33, .a = 255 }));
    try testing.expect(css.values.parseColor("#11223380").?.rgba.eql(.{ .r = 0x11, .g = 0x22, .b = 0x33, .a = 0x80 }));
    try testing.expect(css.values.parseColor("rgb(255, 128, 0)").?.rgba.eql(.{ .r = 255, .g = 128, .b = 0, .a = 255 }));
    try testing.expect(css.values.parseColor("rgba(0, 0, 255, 0.5)").?.rgba.eql(.{ .r = 0, .g = 0, .b = 255, .a = 128 }));
    try testing.expect(css.values.parseColor("rgb(100% 0% 50% / 50%)").?.rgba.eql(.{ .r = 255, .g = 0, .b = 128, .a = 128 }));
    try testing.expect(css.values.parseColor("hsl(0, 100%, 50%)").?.rgba.eql(.{ .r = 255, .g = 0, .b = 0, .a = 255 }));
    try testing.expect(css.values.parseColor("hsla(120deg, 100%, 50%, 0.5)").?.rgba.eql(.{ .r = 0, .g = 255, .b = 0, .a = 128 }));
    try testing.expect(css.values.parseColor("transparent").? == .transparent);
    try testing.expect(css.values.parseColor("currentColor").? == .current_color);
    try testing.expect(css.values.parseColor("rebeccapurple").?.rgba.eql(.{ .r = 102, .g = 51, .b = 153, .a = 255 }));
}

test "values: lengths (px, em, rem, %, vh, vw, pt, 0)" {
    const ctx = css.LengthContext{
        .em_px = 20,
        .rem_px = 16,
        .viewport_width = 1000,
        .viewport_height = 800,
        .percent_base = 500,
    };
    try testing.expectApproxEqAbs(@as(f32, 0), css.values.parseLength("0").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 24), css.values.parseLength("24px").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 30), css.values.parseLength("1.5em").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 32), css.values.parseLength("2rem").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 125), css.values.parseLength("25%").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 400), css.values.parseLength("50vh").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 100), css.values.parseLength("10vw").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 16), css.values.parseLength("12pt").?.toPx(ctx), 0.01);
}

test "values: custom properties var() fallback and cycle rejection" {
    var map = std.StringHashMap([]const u8).init(testing.allocator);
    defer map.deinit();
    try map.put("--fg", "#222");
    try map.put("--self", "var(--self)");
    try map.put("--a", "var(--b)");
    try map.put("--b", "var(--a)");

    const ok = try css.values.resolveVars(testing.allocator, "var(--fg)", &map, .{});
    defer testing.allocator.free(ok);
    try testing.expectEqualStrings("#222", ok);

    const fb = try css.values.resolveVars(testing.allocator, "var(--missing, var(--fg))", &map, .{});
    defer testing.allocator.free(fb);
    try testing.expectEqualStrings("#222", fb);

    try testing.expectError(error.VarCycle, css.values.resolveVars(testing.allocator, "var(--self)", &map, .{}));
    try testing.expectError(error.VarCycle, css.values.resolveVars(testing.allocator, "var(--a)", &map, .{}));

    const cycle_fb = try css.values.resolveVars(testing.allocator, "var(--self, blue)", &map, .{});
    defer testing.allocator.free(cycle_fb);
    try testing.expectEqualStrings("blue", cycle_fb);
}

test "values: shorthand expansion (margin, padding, border, border-radius, background, flex, gap, font)" {
    const m = (try css.values.expandShorthand(testing.allocator, "margin", "10px 20px")).?;
    defer testing.allocator.free(m);
    try testing.expectEqual(@as(usize, 4), m.len);
    try testing.expectEqualStrings("10px", m[0].value);
    try testing.expectEqualStrings("20px", m[1].value);
    try testing.expectEqualStrings("10px", m[2].value);
    try testing.expectEqualStrings("20px", m[3].value);

    const p = (try css.values.expandShorthand(testing.allocator, "padding", "1px 2px 3px 4px")).?;
    defer testing.allocator.free(p);
    try testing.expectEqualStrings("3px", p[2].value);
    try testing.expectEqualStrings("4px", p[3].value);

    const b = (try css.values.expandShorthand(testing.allocator, "border", "2px solid #000")).?;
    defer testing.allocator.free(b);
    try testing.expectEqualStrings("2px", b[0].value);
    try testing.expectEqualStrings("solid", b[1].value);
    try testing.expectEqualStrings("#000", b[2].value);

    const br = (try css.values.expandShorthand(testing.allocator, "border-radius", "8px")).?;
    defer testing.allocator.free(br);
    try testing.expectEqualStrings("8px", br[3].value);

    const bg = (try css.values.expandShorthand(testing.allocator, "background", "#fff url(a.png)")).?;
    defer testing.allocator.free(bg);
    try testing.expectEqualStrings("#fff", bg[0].value);
    try testing.expectEqualStrings("url(a.png)", bg[1].value);

    const fl = (try css.values.expandShorthand(testing.allocator, "flex", "1")).?;
    defer testing.allocator.free(fl);
    try testing.expectEqualStrings("1", fl[0].value);
    try testing.expectEqualStrings("1", fl[1].value);
    try testing.expectEqualStrings("0%", fl[2].value);

    const g = (try css.values.expandShorthand(testing.allocator, "gap", "8px 16px")).?;
    defer testing.allocator.free(g);
    try testing.expectEqualStrings("8px", g[0].value);
    try testing.expectEqualStrings("16px", g[1].value);

    const f = (try css.values.expandShorthand(testing.allocator, "font", "italic 700 14px/1.5 Inter, sans-serif")).?;
    defer testing.allocator.free(f);
    try testing.expectEqualStrings("italic", f[0].value);
    try testing.expectEqualStrings("700", f[1].value);
    try testing.expectEqualStrings("14px", f[2].value);
    try testing.expectEqualStrings("1.5", f[3].value);
    try testing.expectEqualStrings("Inter, sans-serif", f[4].value);
}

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

test "bounds and malformed input: zero panics, zero leaks" {
    const limits = css.Limits{
        .max_input_bytes = 64,
        .max_tokens = 12,
    };
    const big = "a { color: red; } a { color: red; } a { color: red; } a { color: red; }";
    try testing.expectError(error.InputTooLarge, css.parser.parseStylesheet(testing.allocator, big, limits));

    const many_toks = "a b c d e f g h i j k l m n o p";
    try testing.expectError(error.TokenLimitExceeded, css.parser.parseStylesheet(testing.allocator, many_toks, .{
        .max_input_bytes = 1024,
        .max_tokens = 8,
    }));

    const malformed =
        \\/* unterminated comment
        \\div { color: "unclosed string
        \\}}} {{{ @unknown { [ { (
    ;
    var sheet = try css.parser.parseStylesheet(testing.allocator, malformed, .{});
    defer sheet.deinit();
}

test "selectors: :root pseudo-class matching, specificity, and cascade custom properties" {
    const elems = [_]css.Element{
        .{ .tag = "html", .parent = null },
        .{ .tag = "body", .parent = 0 },
        .{ .tag = "div", .parent = 1 },
    };

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const root_sel = try css.selector.parseSelector(aa, ":root", 4);
    try testing.expect(css.selector.matches(root_sel, &elems, 0));
    try testing.expect(!css.selector.matches(root_sel, &elems, 1));
    try testing.expect(!css.selector.matches(root_sel, &elems, 2));
    try testing.expect(root_sel.specificity().eql(.{ .a = 0, .b = 1, .c = 0 }));

    const html_root = try css.selector.parseSelector(aa, "html:root", 4);
    try testing.expect(css.selector.matches(html_root, &elems, 0));
    try testing.expect(html_root.specificity().eql(.{ .a = 0, .b = 1, .c = 1 }));

    var sheet = try css.parser.parseStylesheet(testing.allocator,
        \\:root { --brand: #114488; color: var(--brand); }
        \\div { background-color: var(--brand); }
    , .{});
    defer sheet.deinit();
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet, .origin = .author }};
    const inlines = [_]?[]const u8{ null, null, null };

    const styles = try css.cascade.computeStylesForTree(testing.allocator, &elems, &sources, &inlines, .{}, .{});
    defer {
        for (styles) |*s| s.deinit();
        testing.allocator.free(styles);
    }
    try testing.expectEqualStrings("#114488", styles[0].getCustomProp("--brand").?);
    try testing.expectEqualStrings("#114488", styles[2].get("background-color").?);
}

test "selectors: :is() and :where() matching, forgiving lists, specificity, and cascade" {
    const elems = [_]css.Element{
        .{ .tag = "article" },
        .{ .tag = "h2", .id = "hero", .classes = &.{"title"}, .parent = 0 },
        .{ .tag = "p", .parent = 0 },
    };

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const is_sel = try css.selector.parseSelector(aa, ":is(h1, h2, h3)", 4);
    try testing.expect(css.selector.matches(is_sel, &elems, 1));
    try testing.expect(!css.selector.matches(is_sel, &elems, 2));
    try testing.expect(is_sel.specificity().eql(.{ .a = 0, .b = 0, .c = 1 }));

    const where_sel = try css.selector.parseSelector(aa, ":where(#hero, .title, h2)", 4);
    try testing.expect(css.selector.matches(where_sel, &elems, 1));
    try testing.expect(where_sel.specificity().eql(.{ .a = 0, .b = 0, .c = 0 }));

    const is_max_spec = try css.selector.parseSelector(aa, ":is(#hero, .title, h2)", 4);
    try testing.expect(is_max_spec.specificity().eql(.{ .a = 1, .b = 0, .c = 0 }));

    // Complex selectors inside :is()
    const complex_is = try css.selector.parseSelector(aa, ":is(section > h2, article > h2)", 4);
    try testing.expect(css.selector.matches(complex_is, &elems, 1));
    try testing.expect(complex_is.specificity().eql(.{ .a = 0, .b = 0, .c = 2 }));

    // Forgiving selector list skips unknown pseudo-classes without invalidating the whole list
    const forgiving = try css.selector.parseSelector(aa, ":is(h2, :totally-unknown)", 4);
    try testing.expect(css.selector.matches(forgiving, &elems, 1));

    const all_unknown = try css.selector.parseSelector(aa, ":where(:totally-unknown)", 4);
    try testing.expect(!css.selector.matches(all_unknown, &elems, 1));

    // Nesting limit enforcement
    try testing.expectError(
        error.NestingLimitExceeded,
        css.selector.parseSelector(aa, ":is(:is(:is(h2)))", 2),
    );

    // Cascade specificity proof: :where(#hero) loses to h2, :is(#hero, h2) beats .title
    var sheet = try css.parser.parseStylesheet(testing.allocator,
        \\:where(#hero) { color: gray; }
        \\h2 { color: navy; }
        \\:is(#hero, h3) { background-color: gold; }
        \\.title { background-color: silver; }
    , .{});
    defer sheet.deinit();
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet, .origin = .author }};
    var computed = try css.cascade.computeElementStyle(testing.allocator, &elems, 1, &sources, null, null, .{}, .{});
    defer computed.deinit();
    try testing.expectEqualStrings("navy", computed.get("color").?);
    try testing.expectEqualStrings("gold", computed.get("background-color").?);
}

test "parser: @supports conditional rules, boolean combinators, and @media nesting" {
    const src =
        \\@supports (display: grid) {
        \\  .g { display: grid; }
        \\}
        \\@supports (display: bogus-layout) {
        \\  .skip1 { display: block; }
        \\}
        \\@supports (nonexistent-prop: 123) {
        \\  .skip2 { color: red; }
        \\}
        \\@supports not (display: bogus-layout) {
        \\  .ok-not { color: green; }
        \\}
        \\@supports (display: flex) and (color: #112233) {
        \\  .ok-and { display: flex; }
        \\}
        \\@supports (display: bogus) or (width: calc(100px + 20px)) {
        \\  .ok-or { width: calc(100px + 20px); }
        \\}
        \\@supports ((display: grid) and (not (fake-prop: 1))) {
        \\  .ok-nested { opacity: 0.9; }
        \\}
        \\@supports (display: grid) and (display: flex) or (color: red) {
        \\  .skip-mixed { color: orange; }
        \\}
        \\@supports (--theme-gap: 8px) {
        \\  .ok-var { gap: 8px; }
        \\}
        \\@media (min-width: 800px) {
        \\  @supports (display: grid) {
        \\    .media-supports { display: grid; }
        \\  }
        \\}
    ;

    var sheet = try css.parser.parseStylesheet(testing.allocator, src, .{});
    defer sheet.deinit();

    try testing.expectEqual(@as(usize, 7), sheet.rules.len);
    try testing.expectEqualStrings(".g", sheet.rules[0].selectors[0]);
    try testing.expectEqualStrings(".ok-not", sheet.rules[1].selectors[0]);
    try testing.expectEqualStrings(".ok-and", sheet.rules[2].selectors[0]);
    try testing.expectEqualStrings(".ok-or", sheet.rules[3].selectors[0]);
    try testing.expectEqualStrings(".ok-nested", sheet.rules[4].selectors[0]);
    try testing.expectEqualStrings(".ok-var", sheet.rules[5].selectors[0]);
    try testing.expectEqualStrings(".media-supports", sheet.rules[6].selectors[0]);
    try testing.expect(sheet.rules[6].matchesMedia(.{ .viewport_width = 1000 }));
    try testing.expect(!sheet.rules[6].matchesMedia(.{ .viewport_width = 500 }));
}

test "values: calc() length evaluation, mixed units, nesting, and error rejection" {
    const ctx = css.LengthContext{
        .em_px = 20,
        .rem_px = 16,
        .viewport_width = 800,
        .viewport_height = 600,
        .percent_base = 400,
    };

    const add_px = css.values.parseLength("calc(100px + 20px)").?;
    try testing.expect(!add_px.is_calc);
    try testing.expectEqual(css.LengthUnit.px, add_px.unit);
    try testing.expectApproxEqAbs(@as(f32, 120.0), add_px.toPx(ctx), 0.01);

    try testing.expectApproxEqAbs(@as(f32, 80.0), css.values.parseLength("calc(100px - 20px)").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 30.0), css.values.parseLength("calc(2 * 15px)").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 30.0), css.values.parseLength("calc(15px * 2)").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 25.0), css.values.parseLength("calc(100px / 4)").?.toPx(ctx), 0.01);

    // Mixed units preserved for context-dependent evaluation
    const mixed = css.values.parseLength("calc(100% - 20px)").?;
    try testing.expect(mixed.is_calc);
    try testing.expectApproxEqAbs(@as(f32, 380.0), mixed.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 480.0), mixed.toPx(.{ .percent_base = 500 }), 0.01);

    // Multi-unit expression with vw, rem, em, pt
    try testing.expectApproxEqAbs(
        @as(f32, 400.0 + 32.0 - 10.0),
        css.values.parseLength("calc(50vw + 2rem - 10px)").?.toPx(ctx),
        0.01,
    );
    try testing.expectApproxEqAbs(
        @as(f32, 40.0 + 16.0),
        css.values.parseLength("calc(2em + 12pt)").?.toPx(ctx),
        0.01,
    );

    // Nested parens, nested calc(), and unary signs
    try testing.expectApproxEqAbs(@as(f32, 30.0), css.values.parseLength("calc((10px + 5px) * 2)").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 20.0), css.values.parseLength("calc(calc(10px + 5px) + 5px)").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 20.0), css.values.parseLength("calc(-10px + 30px)").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 10.0), css.values.parseLength("calc(-(10px + 5px) + 25px)").?.toPx(ctx), 0.01);

    // Invalid calc expressions must return null
    try testing.expect(css.values.parseLength("calc()") == null);
    try testing.expect(css.values.parseLength("calc(10px / 0)") == null);
    try testing.expect(css.values.parseLength("calc(10px * 20px)") == null);
    try testing.expect(css.values.parseLength("calc(10px / 2px)") == null);
    try testing.expect(css.values.parseLength("calc(10px + 5)") == null);
    try testing.expect(css.values.parseLength("calc(10 + 20)") == null);
    try testing.expect(css.values.parseLength("calc(10px+20px)") == null);
    try testing.expect(css.values.parseLength("calc(10px) + calc(20px)") == null);
    try testing.expect(css.values.parseLength("calc((((((((((((((((((10px))))))))))))))))))") == null);
}

test "oom: zero leaks on allocation failure across parser, selectors, and cascade" {
    const OomCtx = struct {
        fn run(allocator: std.mem.Allocator) !void {
            const src =
                \\:root { --pad: 12px; }
                \\@supports (display: grid) {
                \\  :is(h1, h2, .lead) { display: grid; width: calc(100% - 20px); }
                \\  :where(h2) { color: blue; }
                \\}
            ;
            var sheet = try css.parser.parseStylesheet(allocator, src, .{});
            defer sheet.deinit();

            const elems = [_]css.Element{
                .{ .tag = "html" },
                .{ .tag = "h2", .classes = &.{"lead"}, .parent = 0 },
            };
            const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet, .origin = .author }};
            const inlines = [_]?[]const u8{ null, null };

            const styles = try css.cascade.computeStylesForTree(allocator, &elems, &sources, &inlines, .{}, .{});
            defer {
                for (styles) |*s| s.deinit();
                allocator.free(styles);
            }
        }
    };
    try testing.checkAllAllocationFailures(testing.allocator, OomCtx.run, .{});
}

test "selectors level 4: nth-child, nth-last-child, An+B of S, and of-type pseudos" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    // Parent <ul> with 6 children: li.item, li.item.hi, span.hi, li.item, li.item.hi, p
    const elems = [_]css.Element{
        .{ .tag = "ul", .parent = null },
        .{ .tag = "li", .parent = 0, .prev_sibling = null, .next_sibling = 2, .classes = &.{"item"} },
        .{ .tag = "li", .parent = 0, .prev_sibling = 1, .next_sibling = 3, .classes = &.{ "item", "hi" } },
        .{ .tag = "span", .parent = 0, .prev_sibling = 2, .next_sibling = 4, .classes = &.{"hi"} },
        .{ .tag = "li", .parent = 0, .prev_sibling = 3, .next_sibling = 5, .classes = &.{"item"} },
        .{ .tag = "li", .parent = 0, .prev_sibling = 4, .next_sibling = 6, .classes = &.{ "item", "hi" } },
        .{ .tag = "p", .parent = 0, .prev_sibling = 5, .next_sibling = null },
    };

    // Negative A (-n+3 matches first 3 children: indices 1, 2, 3)
    const first_three = try css.selector.parseSelector(aa, ":nth-child(-n+3)", 4);
    try std.testing.expect(css.selector.matches(first_three, &elems, 1));
    try std.testing.expect(css.selector.matches(first_three, &elems, 2));
    try std.testing.expect(css.selector.matches(first_three, &elems, 3));
    try std.testing.expect(!css.selector.matches(first_three, &elems, 4));

    // -2n+6 matches positions 6, 4, 2
    const neg_step = try css.selector.parseSelector(aa, ":nth-child(-2n + 6)", 4);
    try std.testing.expect(!css.selector.matches(neg_step, &elems, 1));
    try std.testing.expect(css.selector.matches(neg_step, &elems, 2));
    try std.testing.expect(!css.selector.matches(neg_step, &elems, 3));
    try std.testing.expect(css.selector.matches(neg_step, &elems, 4));
    try std.testing.expect(!css.selector.matches(neg_step, &elems, 5));
    try std.testing.expect(css.selector.matches(neg_step, &elems, 6));

    // :nth-last-child(odd) matches from end: pos 6(1), 4(3), 2(5)
    const last_odd = try css.selector.parseSelector(aa, ":nth-last-child(odd)", 4);
    try std.testing.expect(css.selector.matches(last_odd, &elems, 6));
    try std.testing.expect(!css.selector.matches(last_odd, &elems, 5));
    try std.testing.expect(css.selector.matches(last_odd, &elems, 4));
    try std.testing.expect(css.selector.matches(last_odd, &elems, 2));

    // :nth-child(2n+1 of .hi): matching .hi children are indices 2 (#1), 3 (#2), 5 (#3) -> odd matches 2 and 5
    const nth_of = try css.selector.parseSelector(aa, ":nth-child(2n+1 of .hi)", 4);
    try std.testing.expect(!css.selector.matches(nth_of, &elems, 1));
    try std.testing.expect(css.selector.matches(nth_of, &elems, 2));
    try std.testing.expect(!css.selector.matches(nth_of, &elems, 3));
    try std.testing.expect(css.selector.matches(nth_of, &elems, 5));
    // Specificity of :nth-child(An+B of .hi) = (0, 1, 0) + (0, 1, 0) = (0, 2, 0)
    try std.testing.expect(nth_of.specificity().eql(.{ .a = 0, .b = 2, .c = 0 }));

    // :nth-last-child(1 of li.hi): last li.hi is index 5
    const nth_last_of = try css.selector.parseSelector(aa, ":nth-last-child(1 of li.hi)", 4);
    try std.testing.expect(!css.selector.matches(nth_last_of, &elems, 2));
    try std.testing.expect(css.selector.matches(nth_last_of, &elems, 5));
    try std.testing.expect(nth_last_of.specificity().eql(.{ .a = 0, .b = 2, .c = 1 }));

    // :nth-of-type / :first-of-type / :last-of-type / :only-of-type / :only-child
    try std.testing.expect(css.selector.matches(try css.selector.parseSelector(aa, "li:first-of-type", 4), &elems, 1));
    try std.testing.expect(css.selector.matches(try css.selector.parseSelector(aa, "li:last-of-type", 4), &elems, 5));
    try std.testing.expect(css.selector.matches(try css.selector.parseSelector(aa, "li:nth-of-type(even)", 4), &elems, 2));
    try std.testing.expect(css.selector.matches(try css.selector.parseSelector(aa, "li:nth-last-of-type(2)", 4), &elems, 4));
    try std.testing.expect(css.selector.matches(try css.selector.parseSelector(aa, "p:only-of-type", 4), &elems, 6));
    try std.testing.expect(!css.selector.matches(try css.selector.parseSelector(aa, "p:only-child", 4), &elems, 6));

    // NthExpr integer overflow safety
    const extreme = css.NthExpr{ .a = -1, .b = std.math.minInt(i32) };
    try std.testing.expect(!extreme.matches(0));
    try std.testing.expect(!extreme.matches(1));
}

test "selectors level 4: complex :not(), forgiving :is()/:where(), depth limits, and malformed inputs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const elems = [_]css.Element{
        .{ .tag = "nav", .parent = null },
        .{ .tag = "a", .parent = 0, .classes = &.{"primary"} },
        .{ .tag = "main", .parent = null },
        .{ .tag = "a", .parent = 2, .classes = &.{"secondary"} },
    };

    // Complex selector inside :not()
    const not_nav_a = try css.selector.parseSelector(aa, "a:not(nav > a)", 4);
    try std.testing.expect(!css.selector.matches(not_nav_a, &elems, 1));
    try std.testing.expect(css.selector.matches(not_nav_a, &elems, 3));
    // Specificity of a:not(nav > a) = (0,0,1) + (0,0,2) = (0,0,3)
    try std.testing.expect(not_nav_a.specificity().eql(.{ .a = 0, .b = 0, .c = 3 }));

    // Strict :not() rejects invalid selector arguments
    try std.testing.expectError(error.InvalidSelector, css.selector.parseSelector(aa, "a:not(.ok, :bogus-pseudo)", 4));
    try std.testing.expectError(error.InvalidSelector, css.selector.parseSelector(aa, "a:not()", 4));

    // Forgiving :is() and :where() skip invalid items while keeping valid ones
    const is_forgiving = try css.selector.parseSelector(aa, ":is(:unknown, nav > a.primary)", 4);
    try std.testing.expect(css.selector.matches(is_forgiving, &elems, 1));
    try std.testing.expect(is_forgiving.specificity().eql(.{ .a = 0, .b = 1, .c = 2 }));

    const where_zero = try css.selector.parseSelector(aa, ":where(#hero, nav > a.primary, :unknown)", 4);
    try std.testing.expect(css.selector.matches(where_zero, &elems, 1));
    try std.testing.expect(where_zero.specificity().eql(.{ .a = 0, .b = 0, .c = 0 }));

    // Strict recursion depth limit
    try std.testing.expectError(
        error.NestingLimitExceeded,
        css.selector.parseSelector(aa, ":is(:not(:where(:is(div))))", 3),
    );
    try std.testing.expectError(
        error.NestingLimitExceeded,
        css.selector.parseSelector(aa, ":nth-child(1 of :nth-child(1 of div))", 1),
    );

    // Malformed An+B and adversarial selector syntax
    try std.testing.expect(css.selector.parseNthExpr("2n 1") == null);
    try std.testing.expect(css.selector.parseNthExpr("2 n+1") == null);
    try std.testing.expect(css.selector.parseNthExpr("2n+-1") == null);
    try std.testing.expect(css.selector.parseNthExpr("2n+") == null);
    try std.testing.expect(css.selector.parseNthExpr("1.5n") == null);
    try std.testing.expect(css.selector.parseNthExpr("") == null);

    const bad_sels = [_][]const u8{
        "",
        "> div",
        "div >",
        "div >> p",
        "div:nth-child()",
        "div:nth-child(2n 1)",
        "div:nth-child(1 of )",
        "div[attr=",
        "div:is(",
    };
    for (bad_sels) |bad| {
        try std.testing.expectError(error.InvalidSelector, css.selector.parseSelector(aa, bad, 4));
    }

    // Out-of-bounds parent/sibling indices must not panic
    const corrupted = [_]css.Element{
        .{ .tag = "div", .parent = 999, .prev_sibling = 999, .next_sibling = 999 },
    };
    const child_sel = try css.selector.parseSelector(aa, "section > div", 4);
    try std.testing.expect(!css.selector.matches(child_sel, &corrupted, 0));
    try std.testing.expect(css.selector.matches(try css.selector.parseSelector(aa, "div:nth-child(1)", 4), &corrupted, 0));
}

test "media queries level 4: range syntax, height, reduced-motion, orientation, and boolean logic" {
    const src =
        \\.box { display: block; color: black; animation: spin 1s; padding: 8px; }
        \\@media (width >= 768px) { .box { display: flex; } }
        \\@media (400px <= width <= 1024px) { .box { color: blue; } }
        \\@media (min-height: 600px) and (max-height: 900px) { .box { margin-top: 12px; } }
        \\@media (prefers-reduced-motion: reduce) { .box { animation: none; } }
        \\@media (orientation: portrait) { .box { padding: 4px; } }
        \\@media (orientation: landscape) and (prefers-color-scheme: dark) { .box { background-color: #111111; } }
        \\@media (width < 500px), (prefers-color-scheme: dark) { .box { border-color: gold; } }
        \\@media not (prefers-reduced-motion: reduce) { .box { transition: opacity 0.2s; } }
        \\@media ((width > 1200px) or (height >= 1000px)) { .box { max-width: 1400px; } }
    ;
    var sheet = try css.parser.parseStylesheet(std.testing.allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"box"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    // Tablet portrait, dark, reduced-motion: 800x900
    var tablet = try css.cascade.computeElementStyle(std.testing.allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 800,
        .viewport_height = 900,
        .color_scheme = .dark,
        .reduced_motion = .reduce,
    }, .{});
    defer tablet.deinit();

    try std.testing.expectEqualStrings("flex", tablet.get("display").?);
    try std.testing.expectEqualStrings("blue", tablet.get("color").?);
    try std.testing.expectEqualStrings("12px", tablet.get("margin-top").?);
    try std.testing.expectEqualStrings("none", tablet.get("animation").?);
    try std.testing.expectEqualStrings("4px", tablet.get("padding-top").?);
    try std.testing.expect(tablet.get("background-color") == null);
    try std.testing.expectEqualStrings("gold", tablet.get("border-color").?);
    try std.testing.expect(tablet.get("transition") == null);
    try std.testing.expect(tablet.get("max-width") == null);

    // Wide desktop landscape, dark, normal motion: 1280x720
    var desktop = try css.cascade.computeElementStyle(std.testing.allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 1280,
        .viewport_height = 720,
        .color_scheme = .dark,
        .reduced_motion = .no_preference,
    }, .{});
    defer desktop.deinit();

    try std.testing.expectEqualStrings("flex", desktop.get("display").?);
    try std.testing.expectEqualStrings("black", desktop.get("color").?); // 1280 > 1024
    try std.testing.expectEqualStrings("#111111", desktop.get("background-color").?);
    try std.testing.expectEqualStrings("opacity 0.2s", desktop.get("transition").?);
    try std.testing.expectEqualStrings("1400px", desktop.get("max-width").?);

    // Adversarial & malformed @media queries fail closed without panicking
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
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
    for (bad_queries) |bq| {
        const mq = try css.parser.parseMediaQuery(aa, bq);
        try std.testing.expect(!mq.matches(ctx));
    }
}

test "shorthands (inset, border-radius, flex, gap, margin/padding) and calc() unit edge cases" {
    const src =
        \\.panel {
        \\  inset: 10px 20px 30px;
        \\  left: 44px;
        \\  border-radius: 8px 16px / 4px 12px;
        \\  border-bottom-left-radius: 2px;
        \\  flex: initial;
        \\  flex-grow: 3;
        \\  gap: 12px 24px;
        \\  row-gap: 6px;
        \\  margin: 1in 2pc;
        \\  padding: calc(1in - 16px) calc(2cm + 0mm);
        \\}
    ;
    var sheet = try css.parser.parseStylesheet(std.testing.allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"panel"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var st = try css.cascade.computeElementStyle(std.testing.allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer st.deinit();

    // inset + left override
    try std.testing.expectEqualStrings("10px", st.get("top").?);
    try std.testing.expectEqualStrings("20px", st.get("right").?);
    try std.testing.expectEqualStrings("30px", st.get("bottom").?);
    try std.testing.expectEqualStrings("44px", st.get("left").?);

    // elliptical border-radius + corner longhand override
    try std.testing.expectEqualStrings("8px", st.get("border-top-left-radius").?);
    try std.testing.expectEqualStrings("16px", st.get("border-top-right-radius").?);
    try std.testing.expectEqualStrings("8px", st.get("border-bottom-right-radius").?);
    try std.testing.expectEqualStrings("2px", st.get("border-bottom-left-radius").?);

    // flex: initial + flex-grow override
    try std.testing.expectEqualStrings("3", st.get("flex-grow").?);
    try std.testing.expectEqualStrings("1", st.get("flex-shrink").?);
    try std.testing.expectEqualStrings("auto", st.get("flex-basis").?);

    // gap + row-gap override
    try std.testing.expectEqualStrings("6px", st.get("row-gap").?);
    try std.testing.expectEqualStrings("24px", st.get("column-gap").?);

    // Absolute units and calc() edge cases
    const lctx = css.LengthContext{};
    try std.testing.expectApproxEqAbs(@as(f32, 96.0), st.getLengthPx("margin-top", lctx).?, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 32.0), st.getLengthPx("margin-right", lctx).?, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 80.0), st.getLengthPx("padding-top", lctx).?, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0 * (96.0 / 2.54)), st.getLengthPx("padding-right", lctx).?, 0.1);

    // calc() invalid / overflow rejection
    try std.testing.expect(css.values.parseLength("calc(0 + 10px)") == null);
    try std.testing.expect(css.values.parseLength("calc(1e38px * 10)") == null);
    try std.testing.expect(css.values.parseLength("calc(10px / (2 - 2))") == null);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), css.values.parseLength("calc(0px + 0%)").?.toPx(lctx), 0.01);
    try std.testing.expect(css.parser.evalSupportsCondition("(inset: 10px 20px)"));
}

fn oomCssFullPipelineWorkload(allocator: std.mem.Allocator) anyerror!void {
    const src =
        \\:root { --accent: #2563eb; }
        \\@media (400px <= width <= 1280px) and (prefers-color-scheme: dark) {
        \\  ul > li:nth-child(2n+1 of .active):not(.disabled) {
        \\    inset: 4px 8px;
        \\    border-radius: 6px / 3px;
        \\    flex: initial;
        \\    color: var(--accent, #000000);
        \\    width: calc(50% - 10px);
        \\  }
        \\}
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{
        .{ .tag = "ul", .parent = null },
        .{ .tag = "li", .parent = 0, .prev_sibling = null, .next_sibling = 2, .classes = &.{"active"} },
        .{ .tag = "li", .parent = 0, .prev_sibling = 1, .next_sibling = null, .classes = &.{ "active", "disabled" } },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};
    const inlines = [_]?[]const u8{ null, "left: 12px;", null };

    const styles = try css.cascade.computeStylesForTree(
        allocator,
        &elems,
        &sources,
        &inlines,
        .{ .viewport_width = 800, .viewport_height = 600, .color_scheme = .dark },
        .{},
    );
    defer {
        for (styles) |*st| st.deinit();
        allocator.free(styles);
    }
}

test "FailingAllocator OOM sweep across stylesheet parse, selectors, media queries, and cascade" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomCssFullPipelineWorkload, .{});
}
