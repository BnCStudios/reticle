const std = @import("std");
const css = @import("css");
const runner = @import("runner.zig");

const expect = runner.expect;
const expectStr = runner.expectStr;

pub fn testSelectorsNthChildAndNot(allocator: std.mem.Allocator) !void {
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

pub fn testIsWhereSelectors(allocator: std.mem.Allocator) !void {
    const elems = [_]css.Element{.{ .tag = "h2" }};
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const sel = try css.selector.parseSelector(arena.allocator(), ":is(h1, h2, h3)", 4);
    try expect(css.selector.matches(sel, &elems, 0));
}

pub fn testRootPseudoClass(allocator: std.mem.Allocator) !void {
    const elems = [_]css.Element{.{ .tag = "html", .parent = null }};
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const sel = try css.selector.parseSelector(arena.allocator(), ":root", 4);
    try expect(css.selector.matches(sel, &elems, 0));
}

pub fn testIsWhereSpecificityAndForgiving(allocator: std.mem.Allocator) !void {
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

pub fn testAttributeSelectorsAndSiblingCombinators(allocator: std.mem.Allocator) !void {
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

pub fn testFirstLastChildAndStatePseudos(allocator: std.mem.Allocator) !void {
    const elems = [_]css.Element{
        .{ .tag = "form", .parent = null },
        .{ .tag = "input", .parent = 0, .prev_sibling = null, .next_sibling = 2, .state = .{ .focus = true, .checked = true } },
        .{ .tag = "button", .parent = 0, .prev_sibling = 1, .next_sibling = null, .state = .{ .ability = .disabled, .hover = true } },
    };

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    try expect(css.selector.matches(try css.selector.parseSelector(aa, "input:first-child:focus:checked", 4), &elems, 1));
    try expect(!css.selector.matches(try css.selector.parseSelector(aa, "input:last-child", 4), &elems, 1));
    try expect(css.selector.matches(try css.selector.parseSelector(aa, "button:last-child:disabled:hover", 4), &elems, 2));
    try expect(!css.selector.matches(try css.selector.parseSelector(aa, "button:first-child", 4), &elems, 2));
}

pub fn testNthChildOfSelectorAndSpecificity(allocator: std.mem.Allocator) !void {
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

pub fn testOfTypeAndOnlyChildPseudos(allocator: std.mem.Allocator) !void {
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

pub fn testComplexNotSelectorAndStrictness(allocator: std.mem.Allocator) !void {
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

pub fn testForgivingIsWhereComplexAndDepth(allocator: std.mem.Allocator) !void {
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

pub fn testSelectorNthOfTypeAndEmpty(allocator: std.mem.Allocator) !void {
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
