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

test "registered properties get their values in the order of what they need" {
    const rules = "@property --a { syntax: '<length>'; inherits: false; initial-value: 1px } @property --b { syntax: '<length>'; inherits: false; initial-value: 2px } @property --c { syntax: '<length>'; inherits: false; initial-value: 3px } ";
    try expectValues(.{ null, "2px", null }, rules ++ "div { --a: var(--b); --b: red; width: var(--a) }", "width");
    try expectValues(.{ null, "2px", null }, rules ++ "div { --b: red; --a: var(--b); width: var(--a) }", "width");
    // All in a cycle have their own initial value, whatever their fallbacks are, and who needs them has it too.
    for ([_][]const u8{
        "div { --a: var(--b); --b: var(--a) }",
        "div { --b: var(--a, 8px); --a: var(--b, 9px) }",
        "div { --a: var(--b); --b: var(--c); --c: var(--a) }",
        "div { --a: var(--c, 7px) var(--b); --b: var(--a, 1px); --c: var(--a, 5px) }",
        "div { --a: var(--a, var(--c)); --c: var(--a, 5px); --b: red }",
    }) |cycle| {
        inline for (.{ "--a", "--b" }, .{ "1px", "2px" }) |name, initial| {
            const text = try std.mem.concat(testing.allocator, u8, &.{ rules, cycle, " div { width: var(" ++ name ++ ") }" });
            defer testing.allocator.free(text);
            try expectValues(.{ initial, initial, initial }, text, name);
            try expectValues(.{ null, initial, null }, text, "width");
        }
    }
    try expectValues(.{ "3px", "3px", "3px" }, rules ++ "div { --a: var(--a, var(--c)); --c: var(--a, 5px) }", "--c");
    // A fallback that is not used makes no cycle, and one outside of a cycle is used.
    try expectValues(.{ "1px", "3px", "1px" }, rules ++ "div { --a: var(--c, var(--a)) }", "--a");
    try expectValues(.{ null, "6px", null }, "div { --p: var(--q); --q: var(--p); --r: var(--p, 6px); width: var(--r) }", "width");
    // The type does not matter for what a cycle leaves.
    try expectValues(.{ "x", "x", "x" }, "@property --u { syntax: '*'; inherits: false; initial-value: x } div { --u: var(--u) }", "--u");
    // One that is inherited has that of the parent.
    try expectValues(.{ "0px", "5px", "5px" }, "@property --i { syntax: '<length>'; inherits: true; initial-value: 0px } div { --i: 5px } p { --i: var(--i); width: var(--i) }", "--i");
}

test "a long chain of custom properties needs no stack" {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(testing.allocator);
    try text.appendSlice(testing.allocator, "html {");
    for (0..8000) |i| try text.print(testing.allocator, "--v{d}: var(--v{d});", .{ i, i + 1 });
    try text.appendSlice(testing.allocator, "--v8000: 5px; width: var(--v0) }");
    try expectValues(.{ "5px", null, null }, text.items, "width");
    // Values that double each time stop at the limit.
    text.clearRetainingCapacity();
    try text.appendSlice(testing.allocator, "html { --w0: 1234567890;");
    for (0..64) |i| try text.print(testing.allocator, "--w{d}: var(--w{d}) var(--w{d});", .{ i + 1, i, i });
    try text.appendSlice(testing.allocator, "}");
    try expectValues(.{ null, null, null }, text.items, "--w64");
}

test "lengths of registered properties are in pixels before they are inherited" {
    const rule = "@property --x { syntax: '<length>'; inherits: true; initial-value: 0px } html { font-size: 10px } ";
    const own = rule ++ "div { font-size: 10px; --x: 2em } p { font-size: 20px; width: var(--x) }";
    try expectValues(.{ "0px", "20px", "20px" }, own, "--x");
    try expectValues(.{ null, null, "20px" }, own, "width");
    // Without a type it stays as it is written.
    try expectValues(.{ null, null, "2em" }, "div { --y: 2em } p { width: var(--y) }", "width");
    try expectValues(.{ "0px", "60px", "60px" }, rule ++ "div { font-size: 2em; --y: 3em; --x: var(--y) }", "--x");
    try expectValues(.{ "0px", "25px", "25px" }, rule ++ "div { --s: 20px; font-size: var(--s); --x: calc(1em + 5px) }", "--x");
    try expectValues(.{ "0px", "30px", "30px" }, rule ++ "div { font-size: 20px; line-height: 1.5; --x: 1lh }", "--x");
    try expectValues(.{ "0px", "20px", "20px" }, rule ++ "div { font-size: 20px; --x: 2rem }", "--x");
    try expectValues(.{ "20px", "20px", "20px" }, rule ++ "html { --x: 2rem }", "--x");
    try expectValues(.{ "0px", "100px", "100px" }, rule ++ "div { --x: 10vw }", "--x");
    try expectValues(.{ "0px", "96px", "96px" }, rule ++ "div { --x: 1in }", "--x");
    const more = "@property --l { syntax: '<length-percentage>#'; inherits: false; initial-value: 0px } @property --n { syntax: '<integer>'; inherits: false; initial-value: 0 } ";
    try expectValues(.{ "0px", "20px, 5%, 30px", "0px" }, more ++ "div { font-size: 10px; --l: 2em, 5%, calc(3em) }", "--l");
    try expectValues(.{ "0", "3", "0" }, more ++ "div { --n: calc(1 + 2) }", "--n");
}

test "a registered length and the font can be a cycle" {
    const rule = "@property --x { syntax: '<length>'; inherits: false; initial-value: 7px } html { font-size: 10px } ";
    const size = rule ++ "div { --x: 2em; font-size: var(--x) }";
    try expectValues(.{ "10px", "10px", "10px" }, size, "font-size");
    try expectValues(.{ "7px", "7px", "7px" }, size, "--x");
    // Also through others, a fallback and a shorthand.
    try expectValues(.{ "10px", "10px", "10px" }, rule ++ "div { --y: 2em; --x: var(--y); --z: var(--x); font-size: var(--z, 30px) }", "font-size");
    try expectValues(.{ "10px", "10px", "10px" }, rule ++ "div { --x: 2em; font: var(--x) a }", "font-size");
    const line = rule ++ "html { line-height: 15px } div { --x: 2lh; line-height: var(--x) }";
    try expectValues(.{ "15px", "15px", "15px" }, line, "line-height");
    try expectValues(.{ "7px", "7px", "7px" }, line, "--x");
    // Not without units of the font, or when the root has its own.
    try expectValues(.{ "10px", "30px", "30px" }, rule ++ "div { --x: 30px; font-size: var(--x) }", "font-size");
    try expectValues(.{ "10px", "20px", "20px" }, rule ++ "div { --x: 2rem; font-size: var(--x) }", "font-size");
    try expectValues(.{ "16px", "16px", "16px" }, rule ++ "html { --x: 2rem; font-size: var(--x) }", "font-size");
    try expectValues(.{ null, "40px", "40px" }, rule ++ "div { --x: 2em; line-height: var(--x); font-size: 20px }", "line-height");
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

test "colours made from currentcolor do not grow with the depth of the tree" {
    var deep: [40]css.Element = @splat(.{ .tag = "div" });
    for (deep[1..], 0..) |*element, i| element.parent = i;
    const cases = [_][]const u8{
        "div { color: light-dark(color-mix(in srgb, currentcolor, currentcolor), color-mix(in srgb, currentcolor, currentcolor)) }",
        "div { color: light-dark(currentcolor, light-dark(currentcolor, currentcolor)) }",
        "div { color: rgb(from color-mix(in srgb, currentcolor, currentcolor) calc(r * 2) g b) }",
        "div { color: color-mix(in srgb, currentcolor, light-dark(red, blue)) }",
    };
    for (cases) |text| {
        errdefer std.debug.print("in {s}\n", .{text});
        var sheet = try css.parser.parseStylesheet(testing.allocator, text, .{});
        defer sheet.deinit();
        const styles = try css.cascade.computeStylesForTree(testing.allocator, &deep, &.{.{ .sheet = &sheet }}, &.{}, .{}, .{});
        defer {
            for (styles) |*style| style.deinit();
            testing.allocator.free(styles);
        }
        for (styles) |*style| {
            try testing.expect(style.get("color").?.len <= 220);
            try testing.expect(style.getColorForScheme("color", .light) != null and style.getColorForScheme("color", .dark) != null);
        }
    }
    // Both schemes stay.
    try expectValues(.{ "light-dark(#fe0000, #0000fe)", "light-dark(#7f0000ff, #00007fff)", "black" }, "html { color: light-dark(#fe0000, #0000fe) } div { color: color-mix(in srgb, currentcolor, black) } p { all: initial }", "color");
}

test "a value that currentcolor makes too long is left out" {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(testing.allocator);
    try text.appendSlice(testing.allocator, "html { color: light-dark(#123456, #654321); background-image: linear-gradient(red");
    for (0..20_000) |_| try text.appendSlice(testing.allocator, ",light-dark(currentcolor,currentcolor)");
    try text.appendSlice(testing.allocator, ") }");
    try expectValues(.{ "none", null, null }, text.items, "background-image");
}

test "who inherits a colour made from currentcolor has its own in it" {
    const outer = "div { color: red; border-top-color: color-mix(in srgb, currentcolor, green); caret-color: color-mix(in srgb, currentcolor, blue) } p { color: green; border-top-color: inherit }";
    try expectValues(.{ null, "color-mix(in srgb, red, green)", "color-mix(in srgb, green, green)" }, outer, "border-top-color");
    try expectValues(.{ null, "color-mix(in srgb, red, blue)", "color-mix(in srgb, green, blue)" }, outer, "caret-color");
    // Also two levels down, and next to lengths, which are those of the parent.
    const shadow = "html { color: red; font-size: 10px; box-shadow: calc(1em + 1px) 0 color-mix(in srgb, currentcolor, blue) } div { font-size: 20px; box-shadow: inherit } p { color: green; box-shadow: inherit }";
    try expectValues(.{ "11px 0 color-mix(in srgb, red, blue)", "11px 0 color-mix(in srgb, red, blue)", "11px 0 color-mix(in srgb, green, blue)" }, shadow, "box-shadow");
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
