const std = @import("std");
const css = @import("css");

const testing = std.testing;

test "controls share the first legend lookup only within a pass" {
    const Tree = struct {
        visits: usize = 0,
        first_legend: u32 = 1001,

        pub fn tagOf(self: *@This(), id: u32) []const u8 {
            if (id == 0) return "fieldset";
            if (id == self.first_legend or id == 1002) return "legend";
            return if (id > 1002) "input" else "b";
        }
        pub fn marked(_: *@This(), id: u32) bool {
            return id == 0;
        }
        pub fn parent(_: *@This(), id: u32) ?u32 {
            if (id == 0) return null;
            if (id <= 1002) return 0;
            return if (id == 1003) 1002 else 1001;
        }
        pub fn first(self: *@This(), _: u32) ?u32 {
            self.visits += 1;
            return 1;
        }
        pub fn next(_: *@This(), id: u32) ?u32 {
            return if (id == 1002) null else id + 1;
        }
    };
    var tree: Tree = .{};
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var cache: css.Ability.Legends = .{ .arena = arena.allocator() };
    try testing.expectEqual(.disabled, try css.Ability.inPass(&tree, 1003, &cache));
    for (1004..2004) |id| try testing.expectEqual(.enabled, try css.Ability.inPass(&tree, @intCast(id), &cache));
    try testing.expectEqual(1, tree.visits);
    tree.first_legend = 1002;
    var next: css.Ability.Legends = .{ .arena = arena.allocator() };
    try testing.expectEqual(.enabled, try css.Ability.inPass(&tree, 1003, &next));
    try testing.expectEqual(2, tree.visits);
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
        .{ .tag = "li", .classes = &.{"skip"}, .parent = 0, .prev_sibling = 1, .next_sibling = 3, .state = .{ .ability = .disabled } },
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

test "selectors: :dir() is that of the nearest element with a direction" {
    const elems = [_]css.Element{
        .{ .tag = "div" },
        .{ .tag = "div", .parent = 0, .direction = .rtl },
        .{ .tag = "p", .parent = 1 },
        .{ .tag = "p", .parent = 1, .prev_sibling = 2, .direction = .ltr },
    };
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ ":dir(ltr)", ":dir( RTL )", ":dir(up)" }, [_][4]bool{
        .{ true, false, false, true }, .{ false, true, true, false }, @splat(false),
    }) |text, expected| {
        const parsed = try css.selector.parseSelectorWith(arena.allocator(), text, 4, &.{});
        for (expected, 0..) |matches, i| try testing.expectEqual(matches, css.selector.matches(parsed, &elems, i));
    }
    for ([_][]const u8{ ":dir", ":dir()", ":dir(ltr rtl)", ":dir('ltr')" }) |text| {
        try testing.expectError(error.InvalidSelector, css.selector.parseSelectorWith(arena.allocator(), text, 4, &.{}));
    }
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

test "rules of every kind of selector reach the element that they match" {
    const elems = [_]css.Element{
        .{ .tag = "main", .id = "Top" },
        .{ .tag = "P", .id = "x", .classes = &.{ "One", "two" }, .parent = 0 },
    };
    const cases = [_]struct { []const u8, bool }{
        .{ "p", true },              .{ "i, b, P", true },   .{ "#x", true },           .{ "#X", false },
        .{ ".two", true },           .{ ".One.two", true },  .{ ".one", false },        .{ "p#x.two", true },
        .{ "#Top > p", true },       .{ "#Top", false },     .{ "main .two", true },    .{ "div .two", false },
        .{ "*", true },              .{ "main *", true },    .{ ":first-child", true }, .{ "i, :not(i)", true },
        .{ ":is(#x, .none)", true }, .{ "main > b", false },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const text = try std.fmt.allocPrint(testing.allocator, "{s} {{ width: 7px }}", .{case[0]});
        defer testing.allocator.free(text);
        var sheet = try css.parser.parseStylesheet(testing.allocator, text, .{});
        defer sheet.deinit();
        var style = try css.cascade.computeElementStyle(testing.allocator, &elems, 1, &.{.{ .sheet = &sheet }}, null, null, .{}, .{});
        defer style.deinit();
        try testing.expectEqual(case[1], style.get("width") != null);
    }
}

test "selectors: letter case counts in the names of an XML document" {
    const Case = struct { sel: []const u8, in_html: bool, in_xml: bool };
    const cases = [_]Case{
        .{ .sel = "Item", .in_html = true, .in_xml = true },
        .{ .sel = "item", .in_html = true, .in_xml = false },
        .{ .sel = "[Size]", .in_html = true, .in_xml = true },
        .{ .sel = "[size]", .in_html = true, .in_xml = false },
        .{ .sel = "Item:first-of-type", .in_html = false, .in_xml = true },
        .{ .sel = "Item:only-of-type", .in_html = false, .in_xml = true },
    };
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    for (cases) |c| {
        const parsed = try css.selector.parseSelector(arena.allocator(), c.sel, 4);
        for ([_]bool{ false, true }, [_]bool{ c.in_html, c.in_xml }) |is_xml, expected| {
            const elems = [_]css.Element{
                .{ .tag = "list", .has_exact_names = is_xml },
                .{ .tag = "item", .has_exact_names = is_xml, .parent = 0, .next_sibling = 2 },
                .{ .tag = "Item", .has_exact_names = is_xml, .attrs = &.{.{ .name = "Size", .value = "1" }}, .parent = 0, .prev_sibling = 1 },
            };
            try testing.expectEqual(expected, css.selector.matches(parsed, &elems, 2));
        }
    }
}

test "selectors: elements of HTML and of another namespace are of different types" {
    const elems = [_]css.Element{
        .{ .tag = "div" },
        .{ .tag = "a", .namespace = "urn:x", .parent = 0, .next_sibling = 2 },
        .{ .tag = "a", .parent = 0, .prev_sibling = 1 },
    };
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const parsed = try css.selector.parseSelector(arena.allocator(), "a:only-of-type", 4);
    for (1..3) |i| try testing.expect(css.selector.matches(parsed, &elems, i));
}

test "selectors: namespaces of elements and attributes" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const elems = [_]css.Element{
        .{ .tag = "e", .attrs = &.{.{ .name = "k", .value = "1" }} },
        .{ .tag = "e", .namespace = "urn:p", .attrs = &.{ .{ .name = "k", .namespace = "urn:q", .value = "2" }, .{ .name = "k", .namespace = "urn:p", .value = "3" } } },
        .{ .tag = "e", .namespace = "" },
    };
    const Case = struct { sel: []const u8, with_default: bool = false, expected: ?[3]u1 };
    for ([_]Case{
        .{ .sel = "e", .expected = .{ 1, 1, 1 } },
        .{ .sel = "p|e", .expected = .{ 0, 1, 0 } },
        .{ .sel = "p|*", .expected = .{ 0, 1, 0 } },
        .{ .sel = "*|e", .with_default = true, .expected = .{ 1, 1, 1 } },
        .{ .sel = "|e", .expected = .{ 0, 0, 1 } },
        .{ .sel = "|*", .expected = .{ 0, 0, 1 } },
        .{ .sel = "e", .with_default = true, .expected = .{ 0, 1, 0 } },
        .{ .sel = "*", .with_default = true, .expected = .{ 0, 1, 0 } },
        .{ .sel = ":not(b)", .with_default = true, .expected = .{ 0, 1, 0 } },
        .{ .sel = "*|*:not(e)", .with_default = true, .expected = .{ 1, 0, 1 } },
        .{ .sel = "*|*:not([k])", .with_default = true, .expected = .{ 0, 1, 1 } },
        .{ .sel = "[k]", .expected = .{ 1, 0, 0 } },
        .{ .sel = "[|k]", .expected = .{ 1, 0, 0 } },
        .{ .sel = "[*|k]", .expected = .{ 1, 1, 0 } },
        .{ .sel = "[*|k='3']", .expected = .{ 0, 1, 0 } },
        .{ .sel = "[p|k|='3']", .expected = .{ 0, 1, 0 } },
        .{ .sel = "[p|k='2']", .expected = .{ 0, 0, 0 } },
        .{ .sel = "[k|='1']", .expected = .{ 1, 0, 0 } },
        .{ .sel = ":is(z|e, p|e)", .expected = .{ 0, 1, 0 } },
        .{ .sel = "z|e", .expected = null },
        .{ .sel = "[z|k]", .expected = null },
        .{ .sel = ":not(z|e)", .expected = null },
        .{ .sel = "p|", .expected = null },
        .{ .sel = "p||e", .expected = null },
        .{ .sel = "a p|e|f", .expected = null },
        .{ .sel = "|", .expected = null },
    }) |case| {
        errdefer std.debug.print("in {s}\n", .{case.sel});
        var namespaces: css.selector.Namespaces = .{ .default = if (case.with_default) "urn:p" else null };
        try namespaces.prefixes.put(a, "p", "urn:p");
        const parsed = css.selector.parseSelectorWith(a, case.sel, 4, &namespaces) catch |err| {
            try testing.expect(err == error.InvalidSelector or err == error.UnknownPrefix);
            try testing.expectEqual(null, case.expected);
            continue;
        };
        for (0..3) |i| try testing.expectEqual(case.expected.?[i] == 1, css.selector.matches(parsed, &elems, i));
    }
}

test "@namespace counts at the start of a style sheet" {
    const elements = [_]css.Element{.{ .tag = "e", .namespace = "urn:p" }};
    for ([_]struct { []const u8, bool }{
        .{ "@namespace p 'urn:p'; p|e { color: red }", true },
        .{ "@charset 'x'; @import 'y'; @layer z; @NAMESPACE p url(urn:p); p|e { color: red }", true },
        .{ "@namespace p 'urn:x'; @namespace p 'urn:p'; p|e { color: red }", true },
        .{ "@namespace P 'urn:p'; p|e { color: red }", false },
        .{ "a {} @namespace p 'urn:p'; p|e { color: red }", false },
        .{ "@media all {} @namespace p 'urn:p'; p|e { color: red }", false },
        .{ "@namespace p {} @namespace p 'urn:p' x; p|e { color: red }", false },
        .{ "@namespace p 'urn:p'; e, z|e { color: red }", false },
        .{ "@namespace 'urn:x'; e { color: red }", false },
        .{ "@namespace 'urn:p'; e { color: red }", true },
    }) |case| {
        errdefer std.debug.print("in {s}\n", .{case[0]});
        var cache = css.StyleCache.init(testing.allocator);
        defer cache.deinit();
        const set = try cache.begin(&.{.{ .text = case[0] }}, .{}, .{});
        const style = &(try set.styleOf(&elements, 0, null, null, null)).style;
        try testing.expectEqual(case[1], style.get("color") != null);
    }
}
