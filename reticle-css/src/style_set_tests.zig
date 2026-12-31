const std = @import("std");
const css = @import("css");

const testing = std.testing;
const Element = css.Element;
const Source = css.StyleCache.Source;

fn widthOf(set: *css.StyleSet, elements: []const Element, index: usize, inline_style: ?[]const u8, parent: ?*const css.StyleSet.Shared) ![]const u8 {
    const shared = try set.styleOf(elements, index, null, inline_style, parent);
    return shared.style.get("width") orelse "none";
}

test "elements share a style only when everything it depends on is the same" {
    const elements = [_]Element{
        .{ .tag = "div", .classes = &.{"a"} },
        .{ .tag = "div", .classes = &.{ "a", "unknown" } },
        .{ .tag = "div", .classes = &.{ "a", "b" } },
        .{ .tag = "p", .classes = &.{"a"} },
        .{ .tag = "html", .classes = &.{"a"} },
    };
    var cache = css.StyleCache.init(testing.allocator);
    defer cache.deinit();
    const set = try cache.begin(&.{.{ .text = ".a { width: 1px } p { color: red } .b { color: blue }" }}, .{}, .{});
    const first = try set.styleOf(&elements, 0, null, null, null);
    try testing.expectEqual(first, try set.styleOf(&elements, 1, null, null, null));
    try testing.expectEqual(first, try set.styleOf(&elements, 0, null, "", null));
    for (2..5) |i| try testing.expect(first != try set.styleOf(&elements, i, null, null, null));
    const other = try set.styleOf(&elements, 0, null, "width: 2px", null);
    try testing.expectEqualStrings("2px", other.style.get("width").?);
    const below = try set.styleOf(&elements, 0, null, null, first);
    try testing.expect(below != first);
    try testing.expect(below != try set.styleOf(&elements, 0, null, null, other));
}

test "display: contents leaves nothing of an element that is more than a box" {
    const elements = [_]Element{ .{ .tag = "div" }, .{ .tag = "button" }, .{ .tag = "canvas" }, .{ .tag = "INPUT" }, .{ .tag = "br" }, .{ .tag = "br", .namespace = "u" } };
    var cache = css.StyleCache.init(testing.allocator);
    defer cache.deinit();
    const set = try cache.begin(&.{.{ .text = "* { display: contents }" }}, .{}, .{});
    for ([_][]const u8{ "contents", "contents", "none", "none", "none", "contents" }, 0..) |display, i| {
        try testing.expectEqualStrings(display, (try set.styleOf(&elements, i, null, null, null)).style.get("display").?);
    }
    try testing.expectEqualStrings("inline", (try set.styleOf(&elements, 2, null, "display: inline", null)).style.get("display").?);
}

test "styles and style sheets stay while a document changes" {
    var elements = [_]Element{.{ .tag = "div", .classes = &.{"a"} }};
    const sheets = [_]Source{ .{ .text = ".a { width: 1px } .b { width: 2px }" }, .{ .text = "@media (min-width: 900px) { .a { width: 3px } }" } };
    var cache = css.StyleCache.init(testing.allocator);
    defer cache.deinit();

    const set = try cache.begin(&sheets, .{ .viewport_width = 800 }, .{});
    const first = try set.styleOf(&elements, 0, null, null, null);
    elements[0].classes = &.{"b"};
    const again = try cache.begin(&sheets, .{ .viewport_width = 800 }, .{});
    try testing.expectEqual(set, again);
    try testing.expectEqualStrings("2px", try widthOf(again, &elements, 0, null, null));
    elements[0].classes = &.{"a"};
    try testing.expectEqual(first, try again.styleOf(&elements, 0, null, null, null));

    const wide = try cache.begin(&sheets, .{ .viewport_width = 1000 }, .{});
    try testing.expectEqualStrings("3px", try widthOf(wide, &elements, 0, null, null));
    const swapped = try cache.begin(&.{ sheets[1], sheets[0] }, .{ .viewport_width = 1000 }, .{});
    try testing.expectEqualStrings("1px", try widthOf(swapped, &elements, 0, null, null));
    try testing.expectEqual(2, cache.sheets.count());
}

test "styles and style sheets that nothing uses go away" {
    const elements = [_]Element{.{ .tag = "div" }};
    var cache = css.StyleCache.init(testing.allocator);
    defer cache.deinit();
    var text: [40]u8 = undefined;
    for (0..300) |i| {
        const set = try cache.begin(&.{.{ .text = "div { height: 1px }" }}, .{}, .{});
        const width = try std.fmt.bufPrint(&text, "width: {d}px", .{i});
        try testing.expectEqualStrings(width[7..], try widthOf(set, &elements, 0, width, null));
        try testing.expect(set.styles.count() <= 70);
    }
    for (0..300) |i| {
        const sheet = try std.fmt.bufPrint(&text, "div {{ width: {d}px }}", .{i});
        _ = try cache.begin(&.{.{ .text = sheet }}, .{}, .{});
        try testing.expect(cache.sheets.count() <= 40);
    }
}

test "a style sheet is parsed again for other limits, which the sheet of the browser does not have" {
    const elements = [_]Element{.{ .tag = "div" }};
    const text = "p { width: 1px } div { width: 2px }";
    var cache = css.StyleCache.init(testing.allocator);
    defer cache.deinit();
    const few: css.Limits = .{ .max_rules = 1 };
    for (0..2) |_| {
        try testing.expectEqualStrings("2px", try widthOf(try cache.begin(&.{.{ .text = text }}, .{}, .{}), &elements, 0, null, null));
        try testing.expectEqualStrings("none", try widthOf(try cache.begin(&.{.{ .text = text }}, .{}, few), &elements, 0, null, null));
    }
    const both = try cache.begin(&.{ .{ .text = text, .origin = .user_agent }, .{ .text = text } }, .{}, few);
    try testing.expectEqualStrings("2px", try widthOf(both, &elements, 0, null, null));
}

test "an ancestor filter leaves out only what cannot match" {
    const elements = [_]Element{
        .{ .tag = "main", .id = "Top", .classes = &.{"wide"} },
        .{ .tag = "section", .parent = 0 },
        .{ .tag = "P", .classes = &.{"text"}, .parent = 1 },
        .{ .tag = "p", .classes = &.{"text"}, .parent = 1, .prev_sibling = 2 },
    };
    const cases = [_]struct { []const u8, bool }{
        .{ "main .text", true },             .{ "#Top .text", true },    .{ ".wide > section > p", true },
        .{ "aside .text", false },           .{ "#top .text", false },   .{ "section > main .text", false },
        .{ "main p + .text", true },         .{ ".text ~ .text", true }, .{ "MAIN .text", true },
        .{ "main .text + .text", true },     .{ "p .text", false },      .{ ".none ~ .text", false },
        .{ ":is(main, aside) .text", true }, .{ "* .text", true },       .{ "section:not(.wide) .text", true },
    };
    var filter: css.AncestorFilter = .{};
    for (elements[0..2]) |element| filter = filter.below(element);
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const text = try std.fmt.allocPrint(testing.allocator, "{s} {{ width: 7px }}", .{case[0]});
        defer testing.allocator.free(text);
        var cache = css.StyleCache.init(testing.allocator);
        defer cache.deinit();
        const set = try cache.begin(&.{.{ .text = text }}, .{}, .{});
        for ([_]?*const css.AncestorFilter{ null, &filter }) |ancestors| {
            const shared = try set.styleOf(&elements, 3, ancestors, null, null);
            try testing.expectEqual(case[1], shared.style.get("width") != null);
        }
    }
}

test "a shorthand with var() beats a longhand only where the cascade says so" {
    const elements = [_]Element{.{ .tag = "div", .id = "x" }};
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "div { margin-top: 1px } #x { margin: var(--m) }", "5px" },
        .{ "#x { margin-top: 1px } div { margin: var(--m) }", "1px" },
        .{ "div { margin: var(--m); margin-top: 1px }", "1px" },
        .{ "div { margin-top: 1px; margin: var(--m) }", "5px" },
    };
    for (cases) |case| {
        const text = try std.fmt.allocPrint(testing.allocator, "div {{ --m: 5px }} {s}", .{case[0]});
        defer testing.allocator.free(text);
        var cache = css.StyleCache.init(testing.allocator);
        defer cache.deinit();
        const set = try cache.begin(&.{.{ .text = text }}, .{}, .{});
        const shared = try set.styleOf(&elements, 0, null, null, null);
        try testing.expectEqualStrings(case[1], shared.style.get("margin-top").?);
        try testing.expectEqualStrings("5px", shared.style.get("margin-left").?);
    }
}

test "a style cache is usable after every failed allocation" {
    const elements = [_]Element{ .{ .tag = "div", .id = "x" }, .{ .tag = "p", .classes = &.{"a"}, .parent = 0 } };
    const sheets = [_]Source{ .{ .text = "div { color: red; --w: 3px }" }, .{ .text = "@layer l { .a { width: var(--w) } } div > .a { margin: 1px }" } };
    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = fail_index });
        var cache = css.StyleCache.init(failing.allocator());
        defer cache.deinit();
        for (0..2) |_| {
            const set = cache.begin(&sheets, .{}, .{}) catch continue;
            const parent = set.styleOf(&elements, 0, null, "height: 2px", null) catch continue;
            const child = set.styleOf(&elements, 1, null, null, parent) catch continue;
            try testing.expectEqualStrings("3px", child.style.get("width").?);
        }
        if (!failing.has_induced_failure) break;
        failing.fail_index = std.math.maxInt(usize);
        const set = try cache.begin(&sheets, .{}, .{});
        const parent = try set.styleOf(&elements, 0, null, "height: 2px", null);
        try testing.expectEqualStrings("3px", try widthOf(set, &elements, 1, null, parent));
    }
    try testing.expect(fail_index > 20);
}

test "numbered siblings match like counted ones" {
    var elements: [6]Element = undefined;
    for (&elements, 0..) |*element, i| element.* = .{
        .tag = if (i % 2 == 0) "p" else "b",
        .prev_sibling = if (i == 0) null else i - 1,
        .next_sibling = if (i == 5) null else i + 1,
    };
    var numbered = elements;
    var positions = std.heap.ArenaAllocator.init(testing.allocator);
    defer positions.deinit();
    try css.selector.numberSiblings(positions.allocator(), &numbered);
    for ([_][]const u8{ ":nth-child(2n+1)", ":nth-last-child(2)", ":nth-child(-n+3)", ":nth-last-child(n+4)", "b:nth-of-type(2)", ":nth-last-of-type(1)" }) |text| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const parsed = try css.selector.parseSelector(arena.allocator(), text, 4);
        var some = false;
        for (0..6) |i| {
            const counted = css.selector.matches(parsed, &elements, i);
            try testing.expectEqual(counted, css.selector.matches(parsed, &numbered, i));
            some = some or counted;
        }
        try testing.expect(some);
    }
    try testing.expectEqual(6, numbered[0].position_from_end);
    try testing.expectEqual(6, numbered[5].position);
}

test "large sibling lists have exact type and filtered positions at both ends" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const elements = try a.alloc(Element, 6000);
    for (elements, 0..) |*element, i| element.* = .{
        .tag = if (i % 3 == 0) "b" else "B",
        .namespace = if (i % 3 == 2) "other" else "same",
        .classes = if (i % 2 == 0) &.{"x"} else &.{},
        .prev_sibling = if (i == 0) null else i - 1,
        .next_sibling = if (i + 1 == elements.len) null else i + 1,
    };
    const last = try css.selector.parseSelector(a, ":nth-of-type(4000)", 4);
    const first = try css.selector.parseSelector(a, ":nth-last-of-type(4000)", 4);
    const forward = try css.selector.parseSelector(a, ":nth-child(3000 of .x)", 4);
    const backward = try css.selector.parseSelector(a, ":nth-last-child(3000 of .x)", 4);
    for ([_]css.ComplexSelector{ last, forward }) |sel| try testing.expect(!css.selector.matchesWithBudget(sel, elements, 5998, 10));
    for ([_]css.ComplexSelector{ first, backward }) |sel| try testing.expect(!css.selector.matchesWithBudget(sel, elements, 0, 10));
    try css.selector.numberSiblings(a, elements);
    Element.predecessor_visits = 0;
    for (0..elements.len) |i| {
        try testing.expectEqual(i == 5998, css.selector.matches(last, elements, i));
        try testing.expectEqual(i == 0, css.selector.matches(first, elements, i));
        try testing.expectEqual(i == 5998, css.selector.matches(forward, elements, i));
        try testing.expectEqual(i == 0, css.selector.matches(backward, elements, i));
    }
    try testing.expectEqual(0, Element.predecessor_visits);
}

test "an exhausted sibling walk never supplies a partial position" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var elements: [20]Element = undefined;
    for (&elements, 0..) |*element, i| element.* = .{
        .tag = "b",
        .prev_sibling = if (i == 0) null else i - 1,
        .next_sibling = if (i == 19) null else i + 1,
    };
    for ([_][]const u8{ ":nth-child(n of b)", ":nth-last-child(n of b)", ":nth-of-type(n)", ":nth-last-of-type(n)" }) |text| {
        const parsed = try css.selector.parseSelector(arena.allocator(), text, 4);
        try testing.expect(!css.selector.matchesWithBudget(parsed, &elements, 10, 6));
        try testing.expect(css.selector.matches(parsed, &elements, 10));
    }
}

test "style sheets over a limit have no rules and are told of once" {
    var cache = css.StyleCache.init(testing.allocator);
    defer cache.deinit();
    const limits: css.Limits = .{ .max_input_bytes = 40, .max_rules = 2, .max_selectors = 3 };
    const texts = [_][]const u8{ "a { color: red }", "b { color: red } b { color: red } b { color: red }", "a{x:y}b{x:y}c{x:y}", "a,b,c,d { x: y }", "a,b,c { x: y }" };
    for (0..2) |round| {
        var sheets: [texts.len]*css.StyleCache.Sheet = undefined;
        for (&sheets, texts) |*sheet, text| sheet.* = try cache.acquire(text, limits);
        for (sheets, [_]usize{ 1, 0, 0, 0, 1 }) |sheet, rules| try testing.expectEqual(rules, sheet.sheet.rules.len);
        for (sheets) |sheet| cache.release(sheet);
        const news = cache.takeNews();
        try testing.expectEqual(if (round == 0) @as(usize, 3) else 0, news.refused);
        try testing.expectEqual(round == 0, news.parsed > 0);
    }
}

test "the style sheets of a document have a limit together" {
    const text = try testing.allocator.alloc(u8, css.StyleCache.max_total_bytes / 4);
    defer testing.allocator.free(text);
    @memset(text, ' ');
    var cache = css.StyleCache.init(testing.allocator);
    defer cache.deinit();
    const media: css.MediaContext = .{ .viewport_width = 100, .viewport_height = 100 };
    const sources = [_]Source{ .{ .text = text }, .{ .text = text }, .{ .text = text }, .{ .text = text[1..] }, .{ .text = "a { color: red }" }, .{ .text = "b { color: red }" } };
    _ = try cache.begin(&sources, media, .{});
    try testing.expectEqual(2, cache.takeNews().refused);
    _ = try cache.begin(&sources, media, .{});
    try testing.expectEqual(0, cache.takeNews().refused);
    _ = try cache.begin(sources[3..], media, .{});
    try testing.expectEqual(0, cache.takeNews().refused);
}

test "rules of the user agent are only for HTML elements" {
    const elements = [_]Element{ .{ .tag = "p" }, .{ .tag = "p", .namespace = "" }, .{ .tag = "p", .id = "a", .classes = &.{"b"}, .namespace = "" } };
    var cache = css.StyleCache.init(testing.allocator);
    defer cache.deinit();
    const set = try cache.begin(&.{
        .{ .text = "p { width: 1px } * { height: 1px } #a { height: 2px } .b { height: 3px }", .origin = .user_agent },
        .{ .text = "p { color: red }" },
    }, .{}, .{});
    for (elements, 0..) |element, i| {
        const style = &(try set.styleOf(&elements, i, null, null, null)).style;
        try testing.expectEqualStrings("red", style.get("color").?);
        try testing.expectEqual(element.isHtml(), style.get("width") != null);
        try testing.expectEqual(element.isHtml(), style.get("height") != null);
    }
}

test "the root element of a document has any name" {
    const elements = [_]Element{ .{ .tag = "page", .is_document_element = true }, .{ .tag = "page" } };
    try testing.expect(css.cascade.isRoot(elements[0]));
    try testing.expect(!css.cascade.isRoot(elements[1]));
}

test "a style sheet with a name is not read again" {
    const text = "a { color: red }";
    var cache = css.StyleCache.init(testing.allocator);
    defer cache.deinit();
    var total: usize = 0;
    const sheet = (try cache.acquireNext(text, .{}, &total)).?;
    try cache.giveName(.{ .owner = 1, .version = 1 }, .{}, sheet);
    try testing.expectEqual(text.len, cache.takeNews().read);
    try testing.expectEqual(sheet, cache.acquireNamed(.{ .owner = 1, .version = 1 }, .{}, &total).?);
    try testing.expectEqual(2 * text.len, total);
    try testing.expectEqual(0, cache.takeNews().read);
    try testing.expectEqual(null, cache.acquireNamed(.{ .owner = 1, .version = 2 }, .{}, &total));
    try testing.expectEqual(null, cache.acquireNamed(.{ .owner = 2, .version = 1 }, .{}, &total));
    try testing.expectEqual(null, cache.acquireNamed(.{ .owner = 1, .version = 1 }, .{ .max_rules = 7 }, &total));
    total = css.StyleCache.max_total_bytes - 1;
    try testing.expectEqual(null, cache.acquireNamed(.{ .owner = 1, .version = 1 }, .{}, &total));
    for (0..2) |_| cache.release(sheet);
    // A name goes with its style sheet when there are too many without a use.
    for (0..40) |i| {
        var other: [32]u8 = undefined;
        cache.release(try cache.acquire(try std.fmt.bufPrint(&other, "b {{ top: {d}px }}", .{i}), .{}));
    }
    try testing.expectEqual(0, cache.names.count());
}

/// The width of a host and of what is at the top of its shadow tree.
fn widthsIn(cache: *css.StyleCache, page: []const u8, shadow: []const u8) ![2][]const u8 {
    const elements = [_]Element{ .{ .tag = "x-a" }, .{ .tag = "p", .shadow_host = 0 } };
    const set = try cache.begin(&.{ .{ .text = "p { width: 1px }", .origin = .user_agent }, .{ .text = page } }, .{}, .{});
    const tree = try cache.treeOf(&.{.{ .text = shadow }});
    try testing.expectEqual(tree, try cache.treeOf(&.{.{ .text = shadow }}));
    const host = try set.styleIn(.{ .own = tree }, &elements, 0, null, null, null);
    const inside = try set.styleIn(.{ .tree = tree }, &elements, 1, null, null, host);
    return .{ host.style.get("width") orelse "none", inside.style.get("width").? };
}

test "a style cache keeps the rules of shadow trees apart, also after every failed allocation" {
    const cases = [_]struct { page: []const u8, shadow: []const u8, widths: [2][]const u8 }{
        .{ .page = "p { width: 2px }", .shadow = "", .widths = .{ "none", "1px" } },
        .{ .page = "p { width: 2px }", .shadow = "p { width: 3px } :host { width: 4px }", .widths = .{ "4px", "3px" } },
        .{ .page = "p { width: 2px }", .shadow = "p { width: 5px } :host { width: 6px }", .widths = .{ "6px", "5px" } },
        .{ .page = "* { width: 2px }", .shadow = "p { width: 3px } :host { width: 4px }", .widths = .{ "2px", "3px" } },
    };
    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = fail_index });
        var cache = css.StyleCache.init(failing.allocator());
        defer cache.deinit();
        for (cases) |case| _ = widthsIn(&cache, case.page, case.shadow) catch |err| switch (err) {
            error.OutOfMemory => {},
            else => return err,
        };
        const is_done = !failing.has_induced_failure;
        failing.fail_index = std.math.maxInt(usize);
        for (0..2) |_| for (cases) |case| {
            for (case.widths, try widthsIn(&cache, case.page, case.shadow)) |expected, actual| try testing.expectEqualStrings(expected, actual);
        };
        if (is_done) break;
    }
    try testing.expect(fail_index > 20);
}
