//! Custom properties, `@property`, `all`, and values that need more than one property.

const std = @import("std");
const css = @import("css");

const testing = std.testing;

const elements = [_]css.Element{ .{ .tag = "html" }, .{ .tag = "div", .parent = 0 }, .{ .tag = "p", .parent = 1 } };

/// What each of the three elements in each other has for `name`. Null for none.
fn expectValues(expected: [3]?[]const u8, text: []const u8, name: []const u8) !void {
    errdefer std.debug.print("{s} in {s}\n", .{ name, text });
    var sheet = try css.parser.parseStylesheet(testing.allocator, text, .{});
    defer sheet.deinit();
    const styles = try css.cascade.computeStylesForTree(testing.allocator, &elements, &.{.{ .sheet = &sheet }}, &.{}, .{ .viewport_width = 1000, .viewport_height = 500 }, .{});
    defer {
        for (styles) |*style| style.deinit();
        testing.allocator.free(styles);
    }
    for (expected, styles) |want, *style| {
        const value = style.get(name);
        if (want) |wanted| try testing.expectEqualStrings(wanted, value orelse return error.NoValue) else try testing.expectEqual(null, value);
    }
}

test "a custom property can be empty" {
    try expectValues(.{ "", "", "" }, "html { --x: ; }", "--x");
    try expectValues(.{ "", "", "" }, "html { --x:; }", "--x");
    try expectValues(.{ "", "", "" }, "html { --x: !important; --x: 1 }", "--x");
    try expectValues(.{ " 0 0 1px red", null, null }, "html { --x: ; box-shadow: var(--x) 0 0 1px red }", "box-shadow");
    try expectValues(.{ "black", "black", "black" }, "html { --x: ; color: var(--x) }", "color");
    // Others can not.
    try expectValues(.{ "red", "red", "red" }, "html { color: red; color: ; }", "color");
}

test "a custom property can have braces" {
    try expectValues(.{ "{ a: b; c: d }", "{ a: b; c: d }", "{ a: b; c: d }" }, "html { --x: { a: b; c: d }; color: red }", "--x");
    try expectValues(.{ "red", "red", "red" }, "html { --x: { a: b; c: d }; color: red }", "color");
}

test "@property says whether a custom property is inherited and what it is at first" {
    const rule = "@property --x { syntax: '<length>'; inherits: false; initial-value: 4px } ";
    try expectValues(.{ "4px", "4px", "4px" }, rule, "--x");
    try expectValues(.{ "4px", "7px", "4px" }, rule ++ "div { --x: 7px }", "--x");
    try expectValues(.{ "4px", "7px", "7px" }, rule ++ "div { --x: 7px } p { --x: inherit }", "--x");
    try expectValues(.{ "4px", "7px", "4px" }, rule ++ "div { --x: 7px } p { --x: unset }", "--x");
    try expectValues(.{ "4px", "4px", "4px" }, rule ++ "div { --x: 7px; --x: initial }", "--x");
    // A value of another type is as if there were none, also for who uses it.
    try expectValues(.{ "4px", "4px", "4px" }, rule ++ "div { --x: red }", "--x");
    try expectValues(.{ null, "4px", null }, rule ++ "div { --x: red; width: var(--x) }", "width");
    try expectValues(.{ null, "4px", null }, rule ++ "div { width: var(--x, 9px) }", "width");
    const inherited = "@property --x { syntax: '<color>'; inherits: true; initial-value: red } ";
    try expectValues(.{ "red", "blue", "blue" }, inherited ++ "div { --x: blue } p { --x: 7px }", "--x");
    try expectValues(.{ "red", "blue", "red" }, inherited ++ "div { --x: blue } p { --x: initial }", "--x");
    try expectValues(.{ null, null, null }, "@property --x { syntax: '*'; inherits: false }", "--x");
    try expectValues(.{ null, "1 a", null }, "@property --x { syntax: '*'; inherits: false } div { --x: 1 a }", "--x");
}

test "the last @property that applies counts" {
    const first = "@property --x { syntax: '*'; inherits: true; initial-value: a } ";
    try expectValues(.{ "b", "b", "b" }, first ++ "@property --x { syntax: '*'; inherits: true; initial-value: b }", "--x");
    try expectValues(.{ "b", "b", "b" }, first ++ "@media (width) { @property --x { syntax: '*'; inherits: true; initial-value: b } }", "--x");
    try expectValues(.{ "a", "a", "a" }, first ++ "@media print { @property --x { syntax: '*'; inherits: true; initial-value: b } }", "--x");
}

test "an @property that is wrong says nothing" {
    for ([_][]const u8{
        "@property --x { inherits: false; initial-value: a }",
        "@property --x { syntax: '*'; initial-value: a }",
        "@property --x { syntax: '<length>'; inherits: false }",
        "@property --x { syntax: '<length>'; inherits: false; initial-value: red }",
        "@property --x { syntax: '<length>'; inherits: false; initial-value: 1em }",
        "@property --x { syntax: '*'; inherits: false; initial-value: var(--y) }",
        "@property --x { syntax: '<nope>'; inherits: false; initial-value: a }",
        "@property --x { syntax: ''; inherits: false; initial-value: a }",
        "@property --x { syntax: 'a |'; inherits: false; initial-value: a }",
        "@property --x { syntax: '<transform-list>+'; inherits: false; initial-value: scale(1) }",
        "@property x { syntax: '*'; inherits: false; initial-value: a }",
        "@property --x, --y { syntax: '*'; inherits: false; initial-value: a }",
    }) |text| try expectValues(.{ null, null, null }, text, "--x");
}

test "types of @property" {
    const cases = [_]struct { []const u8, []const u8, bool }{
        .{ "<length>+", "1px 2px", true },                  .{ "<length>+", "1px, 2px", false },
        .{ "<length>#", "1px, 2px", true },                 .{ "<length>#", "1px 2px", false },
        .{ "<length>#", "1px,", false },                    .{ "<length>", "1px 2px", false },
        .{ "small | <percentage>", "small", true },         .{ "small | <percentage>", "5%", true },
        .{ "small | <percentage>", "SMALL", false },        .{ "<length-percentage>", "calc(1px + 2%)", true },
        .{ "<integer>", "1.5", false },                     .{ "<number>", "1.5", true },
        .{ "<angle>", "1turn", true },                      .{ "<time>", "1px", false },
        .{ "<transform-function>", "scale(2)", true },      .{ "<transform-list>", "scale(2) rotate(1deg)", true },
        .{ "<transform-function>", "red", false },          .{ "<custom-ident>", "abc", true },
        .{ "<image>", "linear-gradient(red, blue)", true }, .{ "<url>", "url(a)", true },
    };
    for (cases) |case| {
        const text = try std.fmt.allocPrint(testing.allocator, "@property --x {{ syntax: '{s}'; inherits: false; initial-value: {s} }}", .{ case[0], case[1] });
        defer testing.allocator.free(text);
        const expected = if (case[2]) case[1] else null;
        try expectValues(.{ expected, expected, expected }, text, "--x");
    }
}

test "all sets everything but the direction and custom properties" {
    const outer = "div { color: red; margin-left: 1px; border-style: solid; --x: 1; direction: rtl } ";
    try expectValues(.{ null, "red", "black" }, outer ++ "p { all: initial }", "color");
    try expectValues(.{ null, "red", "red" }, outer ++ "p { color: blue; all: unset }", "color");
    try expectValues(.{ null, "1px", "1px" }, outer ++ "p { all: inherit }", "margin-left");
    try expectValues(.{ null, "1", "1" }, outer ++ "p { all: initial }", "--x");
    try expectValues(.{ null, "rtl", "rtl" }, outer ++ "p { all: initial }", "direction");
    // What comes later counts more, and what is more specific too.
    try expectValues(.{ null, "red", "blue" }, outer ++ "p { all: initial; color: blue }", "color");
    try expectValues(.{ null, "red", "black" }, outer ++ "p { all: initial !important; color: blue }", "color");
    try expectValues(.{ null, "1px", "5px" }, outer ++ "p { all: unset; margin-inline-end: 5px }", "margin-left");
    try expectValues(.{ null, "red", "green" }, outer ++ "@layer a, b; @layer a { p { color: green } } @layer b { p { color: blue; all: revert-layer } }", "color");
    try expectValues(.{ null, "red", "black" }, outer ++ "p { --k: initial; color: blue } p { --k: ; all: var(--no, initial) }", "color");
    // It has no values of its own.
    try expectValues(.{ null, "red", "blue" }, outer ++ "p { color: blue; all: 0 }", "color");
}

test "currentcolor inside other colours is the colour of the element" {
    try expectValues(.{ null, "color-mix(in srgb, red 50%, transparent)", null }, "div { color: red; background-color: color-mix(in srgb, currentcolor 50%, transparent) }", "background-color");
    try expectValues(.{ null, "currentColor", null }, "div { color: red; border-top-color: currentColor }", "border-top-color");
    try expectValues(.{ null, "0 0 1px currentcolor", null }, "div { box-shadow: 0 0 1px currentcolor }", "box-shadow");
    // In `color` it is that of the parent, and the text does not grow.
    try expectValues(.{ "red", "red", "red" }, "html { color: red } div { color: currentcolor }", "color");
    try expectValues(.{ "#ff0000", "#ff000080", "#ff000040" }, "html { color: #ff0000 } div, p { color: color-mix(in srgb, currentcolor 50%, transparent) }", "color");
}

test "units of lines, capitals and containers" {
    try expectValues(.{ null, "60px", null }, "div { line-height: 30px; height: 2lh }", "height");
    try expectValues(.{ null, "60px", null }, "div { font-size: 20px; line-height: 1.5; height: 2lh }", "height");
    try expectValues(.{ null, "40px", null }, "html { line-height: 20px } div { line-height: 50px; height: 2rlh }", "height");
    // In `line-height` itself it is that of the parent.
    try expectValues(.{ "20px", "40px", "40px" }, "html { line-height: 20px } div { line-height: 2lh }", "line-height");
    try expectValues(.{ null, "14px", null }, "div { font-size: 20px; width: 1cap }", "width");
    // Without a container they are of the viewport.
    try expectValues(.{ null, "100px", null }, "div { width: 10cqw }", "width");
    try expectValues(.{ null, "50px", null }, "div { width: 10cqmin }", "width");
    try expectValues(.{ null, "300px", "30px" }, "div { container-type: inline-size; width: 300px } p { width: 10cqi }", "width");
    try expectValues(.{ null, null, "30px" }, "div { container-type: inline-size; width: 300px } p { font-size: 10cqi }", "font-size");
    try expectValues(.{ null, null, null }, "div { width: 1cqz }", "width");
}

test "shorthands take everything that their longhands take" {
    const cases = [_]struct { []const u8, []const u8, []const u8 }{
        .{ "border: 1vmin solid", "border-top-width", "5px" },
        .{ "border: solid calc(1px + 1px) color-mix(in srgb, red, blue)", "border-left-width", "2px" },
        .{ "outline: 1cqw dotted canvastext", "outline-color", "canvastext" },
        .{ "font: 16px / 1.5 a, b", "line-height", "1.5" },
        .{ "font: 350 calc(8px * 2)/calc(1 + 1) a", "font-weight", "350" },
        .{ "font: 350 calc(8px * 2)/calc(1 + 1) a", "line-height", "2" },
        .{ "font: italic small-caps 1dvw a", "font-size", "10px" },
        .{ "background: canvas url(a) 1dvw 0 / 1svh", "background-color", "canvas" },
    };
    for (cases) |case| {
        errdefer std.debug.print("in {s}\n", .{case[0]});
        const text = try std.fmt.allocPrint(testing.allocator, "p {{ {s} }}", .{case[0]});
        defer testing.allocator.free(text);
        try expectValues(.{ null, null, case[2] }, text, case[1]);
    }
    try expectValues(.{ null, null, "1px" }, "p { border: 1px solid; border: 1foo solid }", "border-top-width");
}

test "nothing leaks when memory runs out" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(a: std.mem.Allocator) !void {
            var sheet = try css.parser.parseStylesheet(a,
                \\@property --x { syntax: "<length>"; inherits: false; initial-value: 1px }
                \\.a\:b, :nope { color: red }
                \\p { --x: red; --y: ; all: unset; color: color-mix(in oklab, currentcolor, red); border: 1vmin solid; & > .x\/y { width: var(--x) } }
            , .{});
            defer sheet.deinit();
            const styles = try css.cascade.computeStylesForTree(a, &elements, &.{.{ .sheet = &sheet }}, &.{}, .{}, .{});
            for (styles) |*style| style.deinit();
            a.free(styles);
        }
    }.run, .{});
}
