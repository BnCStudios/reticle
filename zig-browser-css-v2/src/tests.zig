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
