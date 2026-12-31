//! Selectors, rules and conditions as CSS Syntax 3, Selectors 4, Nesting and Media Queries 5 read them.

const std = @import("std");
const css = @import("css");

const testing = std.testing;
const Element = css.Element;

/// The style of `elements[index]` by `text`, with the inline style `own`.
fn styleOf(text: []const u8, elements: []const Element, index: usize, own: ?[]const u8) !css.ComputedStyle {
    var sheet = try css.parser.parseStylesheet(testing.allocator, text, .{});
    defer sheet.deinit();
    const parent: ?css.ComputedStyle = if (elements[index].parent) |p| try styleOf(text, elements, p, null) else null;
    defer if (parent) |p| {
        var style = p;
        style.deinit();
    };
    return css.cascade.computeElementStyle(testing.allocator, elements, index, &.{.{ .sheet = &sheet }}, own, if (parent) |*p| p else null, .{}, .{});
}

fn expectValue(expected: ?[]const u8, text: []const u8, elements: []const Element, index: usize, name: []const u8) !void {
    errdefer std.debug.print("in {s}\n", .{text});
    var style = try styleOf(text, elements, index, null);
    defer style.deinit();
    const actual = style.get(name);
    if (expected) |value| try testing.expectEqualStrings(value, actual orelse return error.NoValue) else try testing.expectEqual(null, actual);
}

fn matchesAt(text: []const u8, elements: []const Element, index: usize) !bool {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    return css.selector.matches(try css.selector.parseSelectorWith(arena.allocator(), text, 4, &.{}), elements, index);
}

test "names in selectors can have escapes" {
    const elements = [_]Element{.{ .tag = "a", .id = "1st", .classes = &.{ "md:flex", "w-1/2", "[&_p]:mt-4", "2xl", "a.b", "é", "x{y" }, .attrs = &.{.{ .name = "data-x", .value = "a\"b" }} }};
    for ([_][]const u8{
        ".md\\:flex",      ".w-1\\/2", ".\\[\\&_p\\]\\:mt-4", ".\\32xl",             ".\\32 xl",
        ".\\000032xl",     ".a\\.b",   ".\\e9",               ".\\E9 ",              "#\\31st",
        "#\\31 st",        "\\61",     "A.md\\:flex",         "[data-x=\"a\\\"b\"]", "[data-x='a\\22 b']",
        "[data-x=a\\\"b]", ".x\\{y",   ":is(.a\\,b, .a\\.b)", ":not(.md\\:flex\\,)", "[data-\\78]",
    }) |text| {
        errdefer std.debug.print("in {s}\n", .{text});
        try testing.expect(try matchesAt(text, &elements, 0));
    }
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ ".2xl", "#1st", ".-1", "[data-x=1]", "[data-x=]", ".\\\n", ".", "#", "a..b", "::hover" }) |text| {
        errdefer std.debug.print("in {s}\n", .{text});
        try testing.expectError(error.InvalidSelector, css.selector.parseSelectorWith(arena.allocator(), text, 4, &.{}));
    }
}

test "escaped names in rules, lists and nested rules" {
    const elements = [_]Element{ .{ .tag = "div", .classes = &.{ "md:a,b", "1" } }, .{ .tag = "p", .classes = &.{"x{y"}, .parent = 0 } };
    try expectValue("flex", ".md\\:a\\,b { display: flex }", &elements, 0, "display");
    try expectValue("flex", ".md\\:a\\,b { & > .x\\{y { display: flex } }", &elements, 1, "display");
    try expectValue("flex", ".no\\}pe { color: red } .x\\{y { display: flex }", &elements, 1, "display");
    // The space after the escape is part of it, and must not join the names.
    try expectValue("flex", ".\\31 { .x\\{y { display: flex } }", &elements, 1, "display");
    try expectValue("flex", ".\\31 { &.md\\:a\\,b { display: flex } }", &elements, 0, "display");
}

test "comments in selectors and values" {
    const elements = [_]Element{.{ .tag = "a", .classes = &.{ "b", "c" } }};
    try expectValue("red", "x, /* one */ .b /* , { */ { color: red }", &elements, 0, "color");
    try expectValue("red", ".b/* and */.c { color: red }", &elements, 0, "color");
    try expectValue("red", "a { color: red /* not blue */ }", &elements, 0, "color");
    try expectValue("2px", "a { margin: 1px /* a */ 2px/**/3px }", &elements, 0, "margin-right");
    try expectValue("url(//x.test/*a)", "a { background-image: url(//x.test/*a) }", &elements, 0, "background-image");
}

test "one wrong selector takes the whole rule with it, and one that is only not known here does not" {
    const elements = [_]Element{ .{ .tag = "a" }, .{ .tag = "b", .parent = 0 } };
    for ([_][]const u8{ "a, :nope", "a, .1", "a, ::nope", "a,, b", "a, ", ", a", "a, b >", "a, no|b", "a, b:not()", "a, [x=1]", "a, &b" }) |list| {
        const text = try std.fmt.allocPrint(testing.allocator, "{s} {{ color: red }}", .{list});
        defer testing.allocator.free(text);
        try expectValue(null, text, &elements, 0, "color");
    }
    for ([_][]const u8{ "a, ::placeholder", "a, a::backdrop", "a, :empty", "a, ::-webkit-anything", "a, b:invalid" }) |list| {
        const text = try std.fmt.allocPrint(testing.allocator, "{s} {{ color: red }}", .{list});
        defer testing.allocator.free(text);
        try expectValue("red", text, &elements, 0, "color");
    }
    // With the rules in it, but not those after it.
    try expectValue("red", "a { color: red; b, :nope { color: blue; } } a, :nope { b { color: green } }", &elements, 1, "color");
    try expectValue("blue", "a { :nope {} b { color: blue } }", &elements, 1, "color");
}

test "& outside of rules, before a type and without a parent" {
    const elements = [_]Element{ .{ .tag = "html" }, .{ .tag = "div", .classes = &.{"a"}, .parent = 0 }, .{ .tag = "p", .classes = &.{ "b", "ap" }, .parent = 1 } };
    try expectValue("red", "& { color: red }", &elements, 0, "color");
    try expectValue("red", "& > .a { display: red; color: red }", &elements, 1, "color");
    try expectValue("red", ".a { color: red; &p { color: blue } }", &elements, 2, "color");
    try expectValue("blue", ".b { color: red; p& { color: blue } }", &elements, 2, "color");
    // The root of the scope, without weight.
    try expectValue("blue", "@scope (.a) { > .b { color: blue } .b { color: red } > .b { color: blue } }", &elements, 2, "color");
    try expectValue("red", "@scope (.a) { & { color: red } }", &elements, 1, "color");
    try expectValue(null, "> .a { color: red }", &elements, 1, "color");
}

test "nesting that multiplies stops at a limit" {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(testing.allocator);
    for (0..8) |_| {
        for (0..40) |i| try text.print(testing.allocator, "{s}&.c{d} &", .{ if (i > 0) "," else "", i });
        try text.append(testing.allocator, '{');
    }
    try testing.expectError(error.RuleLimitExceeded, css.parser.parseStylesheet(testing.allocator, text.items, .{}));
    // Also in one selector.
    text.clearRetainingCapacity();
    for (0..4000) |i| try text.print(testing.allocator, "{s}.class{d}", .{ if (i > 0) "," else "", i });
    try text.append(testing.allocator, '{');
    for (0..1000) |_| try text.append(testing.allocator, '&');
    try text.append(testing.allocator, '{');
    try testing.expectError(error.RuleLimitExceeded, css.parser.parseStylesheet(testing.allocator, text.items, .{}));
}

test "long lists of selectors and declarations are read to the end" {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(testing.allocator);
    for (0..200) |i| try text.print(testing.allocator, "x{d},", .{i});
    try text.appendSlice(testing.allocator, "a{");
    for (0..1000) |i| try text.print(testing.allocator, "--v{d}:{d};", .{ i, i });
    try text.appendSlice(testing.allocator, "color:red}");
    try expectValue("red", text.items, &.{.{ .tag = "a" }}, 0, "color");
    try expectValue("999", text.items, &.{.{ .tag = "a" }}, 0, "--v999");
}

test "states that follow from attributes" {
    const elements = [_]Element{
        .{ .tag = "a", .attrs = &.{.{ .name = "href", .value = "" }} },
        .{ .tag = "a" },
        .{ .tag = "input", .attrs = &.{ .{ .name = "required", .value = "" }, .{ .name = "placeholder", .value = "x" } }, .state = .{ .ability = .enabled } },
        .{ .tag = "input", .attrs = &.{ .{ .name = "placeholder", .value = "x" }, .{ .name = "value", .value = "1" }, .{ .name = "readonly", .value = "" } } },
        .{ .tag = "input", .attrs = &.{.{ .name = "type", .value = "CheckBox" }} },
        .{ .tag = "textarea", .state = .{ .ability = .disabled } },
        .{ .tag = "div", .attrs = &.{.{ .name = "contenteditable", .value = "" }} },
        .{ .tag = "progress" },
        .{ .tag = "details", .attrs = &.{.{ .name = "open", .value = "" }} },
        .{ .tag = "b", .state = .{ .focus = true } },
        .{ .tag = "a", .namespace = "urn:x", .attrs = &.{.{ .name = "href", .value = "" }} },
    };
    const cases = [_]struct { []const u8, []const usize }{
        .{ ":link", &.{0} },
        .{ ":any-link", &.{0} },
        .{ "a:not(:-webkit-any-link)", &.{ 1, 10 } },
        .{ ":required", &.{2} },
        .{ ":optional", &.{ 3, 4, 5 } },
        .{ ":placeholder-shown", &.{2} },
        .{ ":read-write", &.{ 2, 6 } },
        .{ "input:READ-ONLY", &.{ 3, 4 } },
        .{ ":indeterminate", &.{7} },
        .{ ":open", &.{8} },
        .{ ":focus-visible", &.{9} },
        .{ "a:defined", &.{ 0, 1, 10 } },
        .{ ":visited", &.{} },
        .{ "a:not(:visited, :active, :target)", &.{ 0, 1, 10 } },
        .{ ":is(:modal, :popover-open, :fullscreen, :autofill)", &.{} },
        .{ ":-webkit-any(b, :link)", &.{ 0, 9 } },
        .{ ":is()", &.{} },
        .{ "b:not(:is())", &.{9} },
        .{ "[type=checkbox]", &.{4} },
        .{ "[type=checkbox s]", &.{} },
        .{ "[type=checkbox i]", &.{4} },
        .{ "[placeholder=X]", &.{} },
        .{ "[placeholder=X i]", &.{ 2, 3 } },
    };
    for (cases) |case| for (0..elements.len) |i| {
        errdefer std.debug.print("in {s} at {d}\n", .{ case[0], i });
        try testing.expectEqual(std.mem.findScalar(usize, case[1], i) != null, try matchesAt(case[0], &elements, i));
    };
}

test ":lang() takes ranges" {
    const elements = [_]Element{
        .{ .tag = "html", .attrs = &.{.{ .name = "lang", .value = "de-Latn-CH" }} },
        .{ .tag = "p", .parent = 0 },
        .{ .tag = "p", .parent = 0, .attrs = &.{.{ .name = "lang", .value = "" }} },
        .{ .tag = "p" },
    };
    for ([_][]const u8{ ":lang(de)", ":lang(DE-ch)", ":lang(\"*-CH\")", ":lang(fr, de)", ":lang('de-Latn')", ":lang(\\*-ch)" }) |text| {
        errdefer std.debug.print("in {s}\n", .{text});
        for ([_]bool{ true, true, false, false }, 0..) |expected, i| try testing.expectEqual(expected, try matchesAt(text, &elements, i));
    }
    try testing.expect(!try matchesAt(":lang(d)", &elements, 1));
    try testing.expect(!try matchesAt(":lang(de-AT)", &elements, 1));
    try testing.expect(try matchesAt(":lang('')", &elements, 2));
    for ([_][]const u8{ ":lang()", ":lang(de fr)", ":lang(de,)", ":lang(1)", ":lang" }) |text| {
        try testing.expectError(error.InvalidSelector, matchesAt(text, &elements, 0));
    }
}

test "media features of a window with a mouse" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const media: css.MediaContext = .{ .viewport_width = 1000, .viewport_height = 500 };
    for ([_][]const u8{
        "(hover: hover)",                                "(hover)",                           "(any-hover: hover) and (pointer: fine)",
        "not (pointer: coarse)",                         "(prefers-contrast: no-preference)", "not (prefers-contrast)",
        "(forced-colors: none)",                         "not (forced-colors: active)",       "(min-resolution: 1dppx)",
        "(max-resolution: 96dpi)",                       "(resolution >= 1x)",                "not all and (min-resolution: 2dppx)",
        "(-webkit-max-device-pixel-ratio: 1)",           "(min-color: 8)",                    "(color)",
        "not (monochrome)",                              "(color-gamut: srgb)",               "(scripting: enabled)",
        "(display-mode: browser)",                       "(update: fast)",                    "(device-width: 1000px)",
        "(orientation)",                                 "(min-aspect-ratio: 2/1)",           "(min-width: calc(50em + 200px))",
        "(calc(10px * 3) < width < calc(1000px + 1px))", "not (grid)",                        "(prefers-reduced-transparency: no-preference)",
    }) |text| {
        errdefer std.debug.print("in {s}\n", .{text});
        try testing.expect((try css.parser.parseMediaQuery(arena.allocator(), text)).matches(media));
    }
    // What is not known is neither true nor false.
    for ([_][]const u8{
        "(hover: none)",   "(hover: 1)",        "not (hover: 1)",           "(min-hover: hover)",         "(-webkit-min-device-pixel-ratio: 1.5)",
        "(monochrome)",    "(min-color: 9)",    "(resolution: 1)",          "(min-width: calc(1px + 1))", "(-webkit-min-width: 1px)",
        "(pointer: none)", "(scripting: none)", "(min-resolution: 192dpi)", "(min-width: calc(1001px))",  "not (min-foo: 1px)",
    }) |text| {
        errdefer std.debug.print("in {s}\n", .{text});
        try testing.expect(!(try css.parser.parseMediaQuery(arena.allocator(), text)).matches(media));
    }
    const dense: css.MediaContext = .{ .pixel_ratio = 2 };
    try testing.expect((try css.parser.parseMediaQuery(arena.allocator(), "(-webkit-min-device-pixel-ratio: 1.5), (min-resolution: 144dpi)")).matches(dense));
}

test "@supports knows less common units, variables and functions that it does not know" {
    for ([_][]const u8{
        "(height: 100dvh)",                     "(width: 1cqw)",           "(height: 1lh)",               "(all: unset)",                          "(color: var(--x))",
        "(display: inherit)",                   "(width: max(1svh, 1px))", "not font-tech(color-COLRv1)", "(display: grid) or font-format(woff2)", "(color: oklch(from red l c h))",
        "(color: color-mix(in lab, red, red))", "selector(.a\\:b)",        "selector(:focus-visible)",
    }) |text| {
        errdefer std.debug.print("in {s}\n", .{text});
        try testing.expect(css.evalSupportsCondition(text));
    }
    for ([_][]const u8{ "(height: 100foo)", "(all: red)", "(color: 1dvh)", "font-tech(variations)", "(no-such: var(--x))", "(color: var(x))", "selector(.1)", "nope" }) |text| {
        errdefer std.debug.print("in {s}\n", .{text});
        try testing.expect(!css.evalSupportsCondition(text));
    }
}

test "a comment does not join the names around it" {
    const elements = [_]Element{ .{ .tag = "p", .classes = &.{ "xy", "x", "z" }, .attrs = &.{.{ .name = "a", .value = "B" }} }, .{ .tag = "b", .parent = 0 } };
    for ([_][]const u8{ "p,.x/**/y", "p, .x/**//**/y", "p, x/**/y", "p, #/**/x", "p, .x/**/1", "p, :is/**/(p)", "@scope (p, .x/**/y) { p" }) |list| {
        const text = try std.fmt.allocPrint(testing.allocator, "{s} {{ color: red }}", .{list});
        defer testing.allocator.free(text);
        try expectValue(null, text, &elements, 0, "color");
    }
    for ([_][]const u8{ "p/**/.x", ".x/* */.z", "/**/p", "p/**/", "[a=b/**/i]", ":is(x/**/y, p)", "p/**/:is(.x/**/.z)", ".\\78/**/.z" }) |list| {
        const text = try std.fmt.allocPrint(testing.allocator, "{s} {{ color: red }}", .{list});
        defer testing.allocator.free(text);
        try expectValue("red", text, &elements, 0, "color");
    }
    try expectValue("red", ".\\78/**/ b { color: red }", &elements, 1, "color");
    try expectValue("green", "p { color: green; b,.x/**/y { color: red } }", &elements, 1, "color");
}

test "many selectors that are not known here are looked at once" {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(testing.allocator);
    // One pass over this for each selector would be hundreds of millions of bytes.
    for (0..4_000) |_| try text.appendSlice(testing.allocator, "a:valid,");
    try text.appendSlice(testing.allocator, "a{color:red}");
    var failing: std.testing.FailingAllocator = .init(testing.allocator, .{});
    var sheet = try css.parser.parseStylesheet(failing.allocator(), text.items, .{});
    defer sheet.deinit();
    try testing.expectEqual(1, sheet.rules[0].parsed_selectors.len);
    try testing.expect(failing.allocated_bytes < 64 << 20);
}

test "nested selectors are counted before there is memory for them" {
    const limit = 4 << 20;
    const a = testing.allocator;
    // With and without `&`, a list that would be much larger than the limit.
    for ([_][]const u8{ "", "&", "> " }) |before| {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(a);
        try text.append(a, '.');
        try text.appendNTimes(a, 'x', 1 << 20);
        try text.append(a, '{');
        for (0..4_000) |i| try text.print(a, "{s}{s}.c", .{ if (i > 0) "," else "", before });
        try text.appendSlice(a, "{color:red}}");
        var failing: std.testing.FailingAllocator = .init(a, .{});
        try testing.expectError(error.RuleLimitExceeded, css.parser.parseStylesheet(failing.allocator(), text.items, .{}));
        try testing.expect(failing.allocated_bytes < 5 * limit);
    }
    // To the byte: `.xx…` and ` .c` for each of four.
    for ([_]usize{ 0, 1 }) |over| {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(a);
        try text.append(a, '.');
        try text.appendNTimes(a, 'x', (1 << 20) - 4);
        try text.appendSlice(a, "{.c,.c,.c,.c");
        try text.appendNTimes(a, 'c', over);
        try text.appendSlice(a, "{color:red}}");
        const result = css.parser.parseStylesheet(a, text.items, .{ .max_input_bytes = 8 << 20 });
        if (over > 0) {
            try testing.expectError(error.RuleLimitExceeded, result);
        } else {
            var sheet = try result;
            sheet.deinit();
        }
    }
}

test "selectors in @scope begin at its root" {
    const elements = [_]Element{
        .{ .tag = "html" },
        .{ .tag = "div", .parent = 0 },
        .{ .tag = "p", .parent = 1 },
        .{ .tag = "b", .parent = 2 },
        .{ .tag = "p", .parent = 3 },
    };
    try expectValue("red", "@scope (div) { > :is(&, p) { color: red } }", &elements, 2, "color");
    try expectValue(null, "@scope (b) { > :is(&, html) { color: red } }", &elements, 2, "color");
    try expectValue("red", "@scope (div) { p { color: red } }", &elements, 4, "color");
    // The end of a scope, by `&`, `:scope` or a combinator.
    for ([_][]const u8{ "& > p", "> p", ":scope > p", "> :is(&, p)" }) |end| {
        const text = try std.fmt.allocPrint(testing.allocator, "@scope (div) to ({s}) {{ div, p, b {{ order: 1 }} }}", .{end});
        defer testing.allocator.free(text);
        errdefer std.debug.print("in {s}\n", .{text});
        try expectValue("1", text, &elements, 1, "order");
        try expectValue(null, text, &elements, 2, "order");
        try expectValue(null, text, &elements, 3, "order");
    }
    // One in another, and one in a style rule, where `&` is what that is for.
    try expectValue("1", "@scope (div) { @scope (> p) { b { order: 1 } } }", &elements, 3, "order");
    try expectValue(null, "@scope (html) { @scope (> p) { b { order: 1 } } }", &elements, 3, "order");
    try expectValue("1", "div { @scope (& > p) { b { order: 1 } } }", &elements, 3, "order");
    try expectValue(null, "html { @scope (& > p) { b { order: 1 } } }", &elements, 3, "order");
    // One wrong selector is enough, but not one that is only not known here.
    for ([_][]const u8{ "(div, :nope)", "(div,)", "()", "(> div)", "(div) to (p, :nope)", "(div) to ()", "(div) (p)", "(div) to (p) x" }) |prelude| {
        const text = try std.fmt.allocPrint(testing.allocator, "@scope {s} {{ div {{ order: 1 }} }}", .{prelude});
        defer testing.allocator.free(text);
        errdefer std.debug.print("in {s}\n", .{text});
        try expectValue(null, text, &elements, 1, "order");
    }
    try expectValue("1", "@scope (div, :valid) to (:valid) { div { order: 1 } }", &elements, 1, "order");
    try expectValue(null, "@scope (div::before) { div { order: 1 } }", &elements, 1, "order");
    try expectValue("1", "@scope /* a */ (/* b */ div) /* c */ to (p) { div { order: 1 } }", &elements, 1, "order");
}

test "@supports knows all like a declaration does" {
    for ([_][]const u8{ "(all: var(--reset, initial))", "(ALL: revert-layer)", "(all: var(--x))" }) |text| {
        errdefer std.debug.print("in {s}\n", .{text});
        try testing.expect(css.evalSupportsCondition(text));
    }
    for ([_][]const u8{ "(all: 0)", "(all: initial unset)", "(all: var(x))" }) |text| {
        errdefer std.debug.print("in {s}\n", .{text});
        try testing.expect(!css.evalSupportsCondition(text));
    }
}
