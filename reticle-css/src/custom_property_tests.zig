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

/// What `raw` comes to with `properties`, each a name and a value.
fn expectResolved(expected: anyerror![]const u8, raw: []const u8, properties: []const [2][]const u8) !void {
    errdefer std.debug.print("{s}\n", .{raw});
    var map: std.StringHashMap([]const u8) = .init(testing.allocator);
    defer map.deinit();
    for (properties) |property| try map.put(property[0], property[1]);
    const text = css.values.resolveVars(testing.allocator, raw, &map, .{});
    defer if (text) |known| testing.allocator.free(known) else |_| {};
    if (expected) |wanted| try testing.expectEqualStrings(wanted, try text) else |err| try testing.expectError(err, text);
}

test "properties that each name the next one four times take one step each" {
    // All ways through them are 4^15, which would not end.
    const steps = 15;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const four = [_][]const u8{ "var(--v{d})", "var(--v{d},1px)", "var(--none,var(--v{d}))" };
    inline for (four) |reference| {
        for ([_][2][]const u8{ .{ "", "" }, .{ "var(--none,)", "" }, .{ "var(--none)", "7px" }, .{ "var(--v0)", "7px" } }) |last| {
            var properties: [steps + 1][2][]const u8 = undefined;
            var sheet: std.ArrayList(u8) = .empty;
            try sheet.appendSlice(a, "html {");
            for (&properties, 0..) |*property, i| {
                const one = try std.fmt.allocPrint(a, reference, .{i + 1});
                const text = if (i == steps) last[0] else try std.mem.concat(a, u8, &.{ one, one, one, one });
                property.* = .{ try std.fmt.allocPrint(a, "--v{d}", .{i}), text };
                try sheet.print(a, "{s}:{s};", .{ property[0], text });
            }
            try sheet.appendSlice(a, "--end: var(--v0, 7px) }");
            // The fallbacks in between are used first where the last one has no value.
            if (last[1].len > 0 and comptime !std.mem.eql(u8, reference, four[0])) continue;
            // Fallbacks count for the depth too. In the cascade each property starts again.
            const is_deep = (comptime std.mem.eql(u8, reference, four[2])) or std.mem.eql(u8, last[0], "var(--none,)");
            try expectResolved(if (is_deep) error.VarDepthExceeded else last[1], "var(--v0, 7px)", &properties);
            try expectValues(@splat(last[1]), sheet.items, "--end");
        }
    }
    // Values that are not empty stop at the limit for bytes: 4^5 characters fit, 4^7 do not.
    var properties: [8][2][]const u8 = undefined;
    for (&properties, 0..) |*property, i| {
        const one = try std.fmt.allocPrint(a, "var(--v{d})", .{i + 1});
        property.* = .{ try std.fmt.allocPrint(a, "--v{d}", .{i}), if (i == 7) "x" else try std.mem.concat(a, u8, &.{ one, one, one, one }) };
    }
    const many: [1024]u8 = @splat('x');
    try expectResolved(@as([]const u8, &many), "var(--v2)", &properties);
    try expectResolved(error.VarOutputTooLarge, "var(--v0, 7px)", &properties);
}

test "a value that is known is as deep as it was" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // The 16 of them are as deep as it can be.
    for ([_][]const u8{ "1px", "var(--none)" }) |last| {
        var properties: [18][2][]const u8 = undefined;
        for (properties[0..16], 0..) |*property, i| property.* = .{
            try std.fmt.allocPrint(a, "--v{d}", .{i}),
            if (i == 15) last else try std.fmt.allocPrint(a, "var(--v{d})", .{i + 1}),
        };
        properties[16] = .{ "--over", "var(--v0, 2px)" };
        properties[17] = .{ "--under", "var(--v2, 2px)" };
        const has_value = last[0] == '1';
        try expectResolved(if (has_value) "1px" else "2px", "var(--v0, 2px)", &properties);
        for ([_][]const u8{ "var(--over, 3px)", "var(--v0, 3px)var(--over, 3px)", "var(--over, 3px)var(--v0, 3px)" }) |raw| {
            try expectResolved(error.VarDepthExceeded, raw, &properties);
        }
        try expectResolved(if (has_value) "1px1px" else "3px2px", "var(--v2, 3px)var(--under, 3px)", &properties);
        try expectResolved(if (has_value) "1px1px" else "2px3px", "var(--under, 3px)var(--v2, 3px)", &properties);
    }
}

test "all in a cycle have no value, wherever it is entered" {
    const Case = struct { []const [2][]const u8, []const u8, []const u8 };
    for ([_]Case{
        // The properties, those in a cycle as single letters, and those with a value.
        .{ &.{ .{ "--a", "var(--b)" }, .{ "--b", "var(--a)" } }, "ab", "" },
        .{ &.{ .{ "--a", "var(--b, 1)" }, .{ "--b", "var(--a, 2)" } }, "ab", "" },
        .{ &.{.{ "--a", "var(--a, 1)" }}, "a", "" },
        .{ &.{ .{ "--a", "var(--b, ok)" }, .{ "--b", "var(--c, 1)" }, .{ "--c", "var(--b, 2)" } }, "bc", "a" },
        .{ &.{ .{ "--a", "var(--b)" }, .{ "--b", "var(--c, 1)" }, .{ "--c", "var(--b, 2)" }, .{ "--d", "var(--a, ok)" } }, "abc", "d" },
        // Two that share one.
        .{ &.{ .{ "--a", "var(--b, 1)var(--c, 2)" }, .{ "--b", "var(--a, 3)" }, .{ "--c", "var(--a, 4)" }, .{ "--d", "var(--c, ok)" } }, "abc", "d" },
        .{ &.{ .{ "--a", "var(--b, 1)" }, .{ "--b", "var(--c, 2)var(--a, 3)" }, .{ "--c", "var(--b, 4)" } }, "abc", "" },
        // Through a fallback that is used, and not through one that is not.
        .{ &.{ .{ "--a", "var(--no, var(--b, 1))" }, .{ "--b", "var(--a, 2)" } }, "ab", "" },
        .{ &.{ .{ "--a", "var(--b, var(--a))" }, .{ "--b", "ok" } }, "", "ab" },
        .{ &.{ .{ "--a", "var(--b, var(--c, 1))" }, .{ "--b", "var(--b)" }, .{ "--c", "ok" } }, "b", "ac" },
    }) |case| {
        const properties, const invalid, const valid = case;
        for ([_][]const u8{ invalid, valid }, [_][]const u8{ "", "ok" }) |names, value| for (names) |name| {
            // Alone, and after each of the others.
            for (properties) |other| {
                var buffer: [64]u8 = undefined;
                const raw = try std.fmt.bufPrint(&buffer, "var({s}, x)|var(--{c}, none)", .{ other[0], name });
                const first: []const u8 = if (std.mem.findScalar(u8, valid, other[0][2]) != null) "ok" else "x";
                const wanted = try std.mem.concat(testing.allocator, u8, &.{ first, "|", if (value.len > 0) value else "none" });
                defer testing.allocator.free(wanted);
                try expectResolved(wanted, raw, properties);
            }
            var buffer: [16]u8 = undefined;
            const raw = try std.fmt.bufPrint(&buffer, "var(--{c})", .{name});
            try expectResolved(if (value.len > 0) value else error.VarCycle, raw, properties);
            // The cascade says the same.
            var sheet: std.ArrayList(u8) = .empty;
            defer sheet.deinit(testing.allocator);
            try sheet.appendSlice(testing.allocator, "html {");
            for (properties) |property| try sheet.print(testing.allocator, "{s}:{s};", .{ property[0], property[1] });
            try sheet.appendSlice(testing.allocator, "}");
            try expectValues(@splat(if (value.len > 0) value else null), sheet.items, raw[4 .. raw.len - 1]);
        };
    }
}

const Properties = []const [2][]const u8;

/// Checks that what two references come to next to each other is what they come to on their own.
fn expectAsAlone(properties: Properties, one: []const u8, other: []const u8, limits: css.Limits) !void {
    errdefer std.debug.print("{s}{s} at {d}\n", .{ one, other, limits.max_var_depth });
    var map: std.StringHashMap([]const u8) = .init(testing.allocator);
    defer map.deinit();
    for (properties) |property| try map.put(property[0], property[1]);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const first = css.values.resolveVars(a, one, &map, limits);
    const second = css.values.resolveVars(a, other, &map, limits);
    const both = css.values.resolveVars(a, try std.mem.concat(a, u8, &.{ one, other }), &map, limits);
    // The first error ends the whole.
    const left = first catch |err| return testing.expectError(err, both);
    const right = second catch |err| return testing.expectError(err, both);
    try testing.expectEqualStrings(try std.mem.concat(a, u8, &.{ left, right }), try both);
}

fn expectAt(max_depth: u8, expected: anyerror![]const u8, raw: []const u8, properties: Properties) !void {
    errdefer std.debug.print("{s} at {d}\n", .{ raw, max_depth });
    var map: std.StringHashMap([]const u8) = .init(testing.allocator);
    defer map.deinit();
    for (properties) |property| try map.put(property[0], property[1]);
    const text = css.values.resolveVars(testing.allocator, raw, &map, .{ .max_var_depth = max_depth });
    defer if (text) |known| testing.allocator.free(known) else |_| {};
    if (expected) |wanted| try testing.expectEqualStrings(wanted, try text) else |err| try testing.expectError(err, text);
}

test "a cycle is as deep as it is from where it is entered" {
    const two = [_][2][]const u8{ .{ "--a", "var(--b)" }, .{ "--b", "var(--a, x)" }, .{ "--u", "var(--b, U)" }, .{ "--w", "var(--a, W)var(--b, W)" } };
    const too_deep = error.VarDepthExceeded;
    // The fallback of `--b` is one step further down from `--a`.
    try expectAt(1, too_deep, "var(--b, B)", &two);
    try expectAt(2, "B", "var(--b, B)", &two);
    try expectAt(2, too_deep, "var(--a, A)", &two);
    try expectAt(2, too_deep, "var(--b, B)var(--a, A)", &two);
    try expectAt(2, too_deep, "var(--a, A)var(--b, B)", &two);
    try expectAt(3, "BA", "var(--b, B)var(--a, A)", &two);
    try expectAt(3, "AB", "var(--a, A)var(--b, B)", &two);
    try expectAt(2, too_deep, "var(--u)", &two);
    try expectAt(3, "AU", "var(--a, A)var(--u)", &two);
    try expectAt(3, "UA", "var(--u)var(--a, A)", &two);
    // Also inside of another property.
    try expectAt(3, too_deep, "var(--b, B)var(--w)", &two);
    try expectAt(4, "BWW", "var(--b, B)var(--w)", &two);

    // Two cycles, the second of which is entered at two places of the first.
    const nested = [_][2][]const u8{ .{ "--a", "var(--b)var(--c, 1)" }, .{ "--b", "var(--a, 2)var(--d, 3)" }, .{ "--c", "var(--d)" }, .{ "--d", "var(--c, 4)" }, .{ "--e", "var(--d, 5)var(--b, 6)" } };
    for ([_]Properties{ &two, &nested }) |properties| for (1..9) |max_depth| for (properties) |one| for (properties) |other| {
        var buffers: [2][16]u8 = undefined;
        const first = try std.fmt.bufPrint(&buffers[0], "var({s}, F)", .{one[0]});
        const second = try std.fmt.bufPrint(&buffers[1], "var({s}, S)", .{other[0]});
        try expectAsAlone(properties, first, second, .{ .max_var_depth = @intCast(max_depth) });
    };
}

test "a long cycle can be entered anywhere at the default limit" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqual(16, (css.Limits{}).max_var_depth);
    for (13..18) |length| {
        // Each names the next one, and only the last has a fallback. From `--v0` that is the longest way.
        const properties = try a.alloc([2][]const u8, length + 1);
        for (properties[0..length], 0..) |*property, i| property.* = .{
            try std.fmt.allocPrint(a, "--v{d}", .{i}),
            try std.fmt.allocPrint(a, "var(--v{d}{s})", .{ (i + 1) % length, if (i + 1 == length) ", x" else "" }),
        };
        properties[length] = .{ "--u", "var(--v1, U)" };
        try expectResolved(if (length < 16) "A" else error.VarDepthExceeded, "var(--v0, A)", properties);
        try expectResolved(if (length < 17) "B" else error.VarDepthExceeded, "var(--v1, B)", properties);
        try expectResolved(if (length < 16) "BA" else error.VarDepthExceeded, "var(--v1, B)var(--v0, A)", properties);
        try expectResolved(if (length < 16) "AU" else error.VarDepthExceeded, "var(--v0, A)var(--u)", properties);
        for (properties) |one| for (properties) |other| {
            const first = try std.fmt.allocPrint(a, "var({s}, F)", .{one[0]});
            const second = try std.fmt.allocPrint(a, "var({s}, S)", .{other[0]});
            try expectAsAlone(properties, first, second, .{});
        };
    }
}

test "a cycle is found behind a reference that has no value" {
    const Case = struct { Properties, []const u8 };
    for ([_]Case{
        // The properties, and the single letters of those in a cycle.
        .{ &.{ .{ "--a", "var(--missing) var(--c)" }, .{ "--c", "var(--a, ok)" } }, "ac" },
        .{ &.{ .{ "--a", "var(--c) var(--missing)" }, .{ "--c", "var(--a, ok)" } }, "ac" },
        .{ &.{ .{ "--a", "var(--missing, var(--missing) var(--c))" }, .{ "--c", "var(--a, ok)" } }, "ac" },
        .{ &.{ .{ "--a", "var(--b)var(--c)" }, .{ "--b", "var(--b)" }, .{ "--c", "var(--a, ok)" } }, "abc" },
        .{ &.{ .{ "--a", "var(--missing)var(--missing, var(--c))" }, .{ "--c", "var(--a, ok)" } }, "ac" },
        // Not through a fallback that is not used.
        .{ &.{ .{ "--a", "var(--missing)var(--b, var(--c))" }, .{ "--b", "1" }, .{ "--c", "var(--a, ok)" } }, "" },
        // One that is not valid has no value either, but what it names counts.
        .{ &.{ .{ "--a", "var(--missing)var(--b, var(--c))" }, .{ "--b", "var(--)" }, .{ "--c", "var(--a, ok)" } }, "ac" },
        .{ &.{ .{ "--a", "var(--missing)var(--b)" }, .{ "--b", "var(--c)var(--)" }, .{ "--c", "var(--a, ok)" } }, "ac" },
        .{ &.{ .{ "--a", "var(--missing)var(--)var(--c)" }, .{ "--c", "var(--a, ok)" } }, "" },
    }) |case| {
        const properties, const invalid = case;
        const is_invalid = std.mem.findScalar(u8, invalid, 'c') != null;
        try expectResolved(if (is_invalid) "F" else "ok", "var(--c, F)", properties);
        try expectResolved("F", "var(--a, F)", properties);
        try expectResolved(if (is_invalid) "FG" else "Fok", "var(--a, F)var(--c, G)", properties);
        try expectResolved(if (is_invalid) "GF" else "okF", "var(--c, G)var(--a, F)", properties);
        // The cascade says the same.
        var sheet: std.ArrayList(u8) = .empty;
        defer sheet.deinit(testing.allocator);
        try sheet.appendSlice(testing.allocator, "html {");
        for (properties) |property| try sheet.print(testing.allocator, "{s}:{s};", .{ property[0], property[1] });
        try sheet.appendSlice(testing.allocator, "}");
        try expectValues(@splat(if (is_invalid) null else "ok"), sheet.items, "--c");
        try expectValues(@splat(null), sheet.items, "--a");
    }
    // Without a fallback, the first error is the one that counts.
    const long: [4097]u8 = @splat('x');
    try expectResolved(error.VarOutputTooLarge, "var(--p, 1)", &.{.{ "--p", &long ++ "var(--missing)" }});
    try expectResolved("1", "var(--p, 1)", &.{.{ "--p", "var(--missing)" ++ &long }});
    try expectResolved(error.VarNotFound, "var(--missing)var(--)", &.{});
    try expectResolved(error.InvalidVarSyntax, "var(--)var(--missing)", &.{});
}

test "the highest limit for the depth is a limit" {
    for ([_]usize{ 254, 255, 256, 300 }) |steps| {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(testing.allocator);
        try text.appendSlice(testing.allocator, "html { --x: ");
        const start = text.items.len;
        for (0..steps) |_| try text.appendSlice(testing.allocator, "var(--no,");
        try text.appendSlice(testing.allocator, "1");
        for (0..steps) |_| try text.appendSlice(testing.allocator, ")");
        const fits = steps <= 255;
        try expectAt(255, if (fits) "1" else error.VarDepthExceeded, text.items[start..], &.{});
        try text.appendSlice(testing.allocator, "; --y: var(--x, 2) }");

        var sheet = try css.parser.parseStylesheet(testing.allocator, text.items, .{});
        defer sheet.deinit();
        const styles = try css.cascade.computeStylesForTree(testing.allocator, elements[0..1], &.{.{ .sheet = &sheet }}, &.{}, .{}, .{ .max_var_depth = 255 });
        defer {
            for (styles) |*style| style.deinit();
            testing.allocator.free(styles);
        }
        try testing.expectEqualStrings(if (fits) "1" else "2", styles[0].getCustomProp("--y").?);
        try testing.expectEqual(fits, styles[0].getCustomProp("--x") != null);
    }
}

/// Counts the bytes that are in use. Nothing can be resized, so what grows is there twice for a moment.
const Counting = struct {
    of: std.mem.Allocator,
    used: usize = 0,
    most: usize = 0,

    fn allocator(self: *Counting) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = std.mem.Allocator.noResize, .remap = std.mem.Allocator.noRemap, .free = free } };
    }

    fn alloc(context: *anyopaque, len: usize, alignment: std.mem.Alignment, return_address: usize) ?[*]u8 {
        const self: *Counting = @ptrCast(@alignCast(context));
        const memory = self.of.rawAlloc(len, alignment, return_address) orelse return null;
        self.used += len;
        self.most = @max(self.most, self.used);
        return memory;
    }

    fn free(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, return_address: usize) void {
        const self: *Counting = @ptrCast(@alignCast(context));
        self.used -= memory.len;
        self.of.rawFree(memory, alignment, return_address);
    }
};

test "a fallback that is not used takes no memory" {
    const count = 1024;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const large: [4096]u8 = @splat('x');
    // Quick to do again, or not, as it is long or needs another one with variables.
    for ([_][]const u8{ "", "var(--no," ++ &@as([64]u8, @splat(' ')) ++ ")", "var(--other)" }, [_]usize{ 16 << 10, 384 << 10, 384 << 10 }) |more, most| {
        var map: std.StringHashMap([]const u8) = .init(a);
        try map.put("--large", &large);
        try map.put("--other", "var(--no,)");
        var raw: std.ArrayList(u8) = .empty;
        for (0..count) |i| {
            const text = try std.mem.concat(a, u8, &.{ "var(--no,var(--large))", more, "var(--absent)" });
            try map.put(try std.fmt.allocPrint(a, "--p{d}", .{i}), text);
            try raw.print(a, "var(--p{d},)", .{i});
        }
        var counting: Counting = .{ .of = testing.allocator };
        const text = try css.values.resolveVars(counting.allocator(), raw.items, &map, .{});
        try testing.expectEqualStrings("", text);
        counting.allocator().free(text);
        try testing.expectEqual(0, counting.used);
        errdefer std.debug.print("{d} bytes\n", .{counting.most});
        try testing.expect(counting.most <= most);
    }
}

/// What `raw` comes to, and the most bytes that were in use for it.
fn expectBytes(most: usize, expected: anyerror![]const u8, raw: []const u8, map: *const std.StringHashMap([]const u8)) !void {
    var counting: Counting = .{ .of = testing.allocator };
    const text = css.values.resolveVars(counting.allocator(), raw, map, .{});
    defer if (text) |known| counting.allocator().free(known) else |_| {};
    if (expected) |wanted| try testing.expectEqualStrings(wanted, try text) else |err| try testing.expectError(err, text);
    errdefer std.debug.print("{d} bytes\n", .{counting.most});
    try testing.expect(counting.most <= most);
    try testing.expectEqual(if (text) |known| known.len else |_| 0, counting.used);
}

test "a wide cycle that is entered everywhere ends" {
    // All name one that names all, so each way around goes through all of them.
    for ([_]usize{ 100, 2048 }) |count| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var map: std.StringHashMap([]const u8) = .init(a);
        var all: std.ArrayList(u8) = .empty;
        for (0..count) |i| {
            const name = try std.fmt.allocPrint(a, "--l{d}", .{i});
            try map.put(name, "var(--h)");
            try all.print(a, "var({s},)", .{name});
        }
        try map.put("--h", all.items);
        const expected: anyerror![]const u8 = if (count == 100) "" else error.VarCycleTooLarge;
        for ([_][]const u8{ "", "var(--h,)", "var(--l7,)" }) |first| {
            const raw = try std.mem.concat(a, u8, &.{ first, all.items });
            try expectBytes(1 << 20, expected, raw, &map);
        }
        // Each is fine alone and after another one, and as deep as it is from there.
        for ([_][]const u8{ "var(--h,H)", "var(--l7,L)", "var(--h,H)var(--l7,L)", "var(--l7,L)var(--h,H)", "var(--l7,L)var(--l8,L)" }, [_][]const u8{ "H", "L", "HL", "LH", "LL" }, [_]u8{ 2, 3, 3, 3, 3 }) |raw, text, depth| {
            try testing.expectError(error.VarDepthExceeded, css.values.resolveVars(a, raw, &map, .{ .max_var_depth = depth - 1 }));
            try testing.expectEqualStrings(text, try css.values.resolveVars(a, raw, &map, .{ .max_var_depth = depth }));
        }
    }
}

test "a fallback that is not used is not read" {
    const count = 2048;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var map: std.StringHashMap([]const u8) = .init(a);
    // Were it read, none of these would be short enough to be read again each time instead of kept.
    try map.put("--big", try std.mem.concat(a, u8, &.{ &@as([2 * count]u8, @bitCast(@as([count][2]u8, @splat("()".*)))), "var(--big)" }));
    try map.put("--empty", "");
    try map.put("--x", "var(--empty,var(--big))");
    var one: std.ArrayList(u8) = .empty;
    var each: std.ArrayList(u8) = .empty;
    for (0..count) |i| {
        try one.appendSlice(a, "var(--x)");
        try map.put(try std.fmt.allocPrint(a, "--x{d}", .{i}), "var(--empty,var(--big))");
        try each.print(a, "var(--x{d})", .{i});
    }
    try expectBytes(16 << 10, "", one.items, &map);
    try expectBytes(16 << 10, "", each.items, &map);
    // So it is no cycle, but it is when it is used. Also behind so many that short ones are not kept any more.
    const properties = [_][2][]const u8{ .{ "--a", "var(--b, var(--a))" }, .{ "--b", "ok" }, .{ "--c", "var(--no, var(--c))" }, .{ "--d", "var(--b, var(--))" } };
    for (properties) |property| try map.put(property[0], property[1]);
    for ([_][]const u8{ "", each.items }) |before| {
        const raw = try std.mem.concat(a, u8, &.{ before, "var(--a, 1) var(--a, 2) var(--c, 3) var(--d, 4)" });
        try testing.expectEqualStrings("ok ok 3 ok", try css.values.resolveVars(a, raw, &map, .{}));
    }
}

test "what is found out after a failure takes no memory" {
    const count = 1024;
    const large: [4096]u8 = @splat('x');
    for ([_][2][]const u8{ .{ "var(--missing)", "" }, .{ "", "var(--missing)" } }) |around| {
        // Short ones, and long ones that are kept, but without their text.
        for ([_][]const u8{ "", &@as([64]u8, @splat(' ')) }, [_]usize{ 16 << 10, 640 << 10 }) |space, most| {
            var arena: std.heap.ArenaAllocator = .init(testing.allocator);
            defer arena.deinit();
            const a = arena.allocator();
            var map: std.StringHashMap([]const u8) = .init(a);
            try map.put("--large", &large);
            try map.put("--via", "var(--large)");
            var raw: std.ArrayList(u8) = .empty;
            for (0..count) |i| {
                try map.put(try std.fmt.allocPrint(a, "--v{d}", .{i}), try std.mem.concat(a, u8, &.{ "var(--via", space, ")" }));
                try map.put(try std.fmt.allocPrint(a, "--p{d}", .{i}), try std.fmt.allocPrint(a, "{s}var(--no,var(--v{d})){s}", .{ around[0], i, around[1] }));
                try raw.print(a, "var(--p{d},)", .{i});
            }
            try expectBytes(most, "", raw.items, &map);
            // The text is there when it is needed after all.
            try raw.appendSlice(a, "var(--v7)");
            try expectBytes(most + large.len, &large, raw.items, &map);
        }
    }
}

test "nothing is looked up behind a text that is too long" {
    const long: [4097]u8 = @splat(' ');
    var map: std.StringHashMap([]const u8) = .init(testing.allocator);
    defer map.deinit();
    try map.put("--large", long[0..4096]);
    try map.put("--p", "var(--large)" ++ &@as([64]u8, @splat(' ')) ++ "var(--large)");
    try expectBytes(0, error.VarOutputTooLarge, &long ++ "var(--p)", &map);
    try expectBytes(0, error.VarOutputTooLarge, "var(--large) var(--p)", &map);
    try expectBytes(0, error.VarOutputTooLarge, "var(--no,x" ++ &long ++ "var(--p))", &map);
    try testing.expectError(error.VarOutputTooLarge, css.values.resolveVars(testing.failing_allocator, &long ++ "var(--p)", &map, .{}));
}

test "a length over the highest limit does not wrap" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text = "0123456789abcdef";
    var map: std.StringHashMap([]const u8) = .init(a);
    // Each is 16 times as long as the one before, so `--v14` has 2^60 bytes and `--v15` has 2^64.
    try map.put("--v0", text);
    for (1..16) |i| {
        const reference = try std.fmt.allocPrint(a, "var(--v{d})", .{i - 1});
        const all = try a.alloc([]const u8, 16);
        @memset(all, reference);
        try map.put(try std.fmt.allocPrint(a, "--v{d}", .{i}), try std.mem.concat(a, u8, all));
    }
    const half: [8][]const u8 = @splat("var(--v14)");
    try map.put("--half", try std.mem.concat(a, u8, &half));
    const max = std.math.maxInt(usize);
    for ([_]usize{ 4096, max / 2, max / 2 + 1, max - 1, max }) |limit| {
        for ([_][]const u8{ "var(--v15)" ++ text, "var(--half)var(--half)" ++ text }) |raw| {
            errdefer std.debug.print("{s} at {d}\n", .{ raw, limit });
            try testing.expectError(error.VarOutputTooLarge, css.values.resolveVars(testing.allocator, raw, &map, .{ .max_var_bytes = limit }));
        }
    }
    // What fits is there at any limit, and up to the last byte.
    for ([_]usize{ 256, max / 2 + 1, max }) |limit| {
        const all = try css.values.resolveVars(a, "var(--v1)", &map, .{ .max_var_bytes = limit });
        try testing.expectEqualStrings(&@as([256]u8, @bitCast(@as([16][16]u8, @splat(text.*)))), all);
    }
    try testing.expectError(error.VarOutputTooLarge, css.values.resolveVars(a, "var(--v1)", &map, .{ .max_var_bytes = 255 }));
}

test "a long value that is slow to read is read once" {
    const count = 16_384;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var map: std.StringHashMap([]const u8) = .init(a);
    const uses = try a.alloc([8]u8, count);
    @memset(uses, "var(--b)".*);
    try map.put("--p", try std.mem.concat(a, u8, &.{ "var(--missing)", @ptrCast(uses) }));
    // Read at each use, the longer ones would be 16 GiB.
    for ([_]usize{ 4096, 1 << 20 }) |len| for ([_][]const u8{ "", "var(--)", "var(--b" }) |end| {
        const value = try a.alloc(u8, len);
        for (value, 0..) |*c, i| c.* = "()"[i % 2];
        @memcpy(value[len - end.len ..], end);
        if (end.len % 2 == 1) value[len - end.len - 1] = ' ';
        try map.put("--b", value);
        for ([_][]const u8{ "var(--p,F)", "var(--p,F)var(--p,F)" }, [_][]const u8{ "F", "FF" }) |raw, expected| {
            try testing.expectEqualStrings(expected, try css.values.resolveVars(a, raw, &map, .{ .max_var_bytes = len }));
        }
        try testing.expectError(error.VarNotFound, css.values.resolveVars(a, "var(--p)", &map, .{ .max_var_bytes = len }));
    };
}

test "all that is read again for a cycle counts" {
    const count = 10_000;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var map: std.StringHashMap([]const u8) = .init(a);
    const uses = try a.alloc([8]u8, count);
    @memset(uses, "var(--s)".*);
    try map.put("--a", try std.mem.concat(a, u8, &.{ "var(--missing)var(--b,x)", @ptrCast(uses) }));
    try map.put("--b", "var(--a,y)");
    const brackets: [4096]u8 = @bitCast(@as([2048][2]u8, @splat("()".*)));
    // Short ones are read at each use, whether they are valid or not. Long ones are only read the first time.
    for ([_][]const u8{ brackets[0..64], brackets[0..56] ++ " var(--)", &brackets, brackets[0..4088] ++ " var(--)" }) |value| {
        try map.put("--s", value);
        for ([_][]const u8{ "var(--a,A)", "var(--b,B)" }, [_][]const u8{ "A", "B" }) |raw, expected| {
            try testing.expectEqualStrings(expected, try css.values.resolveVars(a, raw, &map, .{}));
        }
        const both = css.values.resolveVars(a, "var(--a,A)var(--b,B)", &map, .{});
        errdefer std.debug.print("{d} bytes\n", .{value.len});
        if (value.len == 64) try testing.expectError(error.VarCycleTooLarge, both) else try testing.expectEqualStrings("AB", try both);
    }
}

test "custom properties without a value take no memory in a style" {
    const count = 4096;
    var definitions: std.ArrayList(u8) = .empty;
    defer definitions.deinit(testing.allocator);
    for (0..count) |i| try definitions.print(testing.allocator, "@property --p{d} {{ syntax: '*'; inherits: false }}", .{i});
    var resets: std.ArrayList(u8) = .empty;
    defer resets.deinit(testing.allocator);
    try resets.appendSlice(testing.allocator, "html, div, p {");
    for (0..count) |i| try resets.print(testing.allocator, "--p{d}: initial;", .{i});
    try resets.appendSlice(testing.allocator, "}");
    var used: [3]usize = undefined;
    for ([_][]const u8{ "", definitions.items, resets.items }, 0..) |text, which| {
        var sheet = try css.parser.parseStylesheet(testing.allocator, text, .{});
        defer sheet.deinit();
        try testing.expectEqual(@as(usize, if (which == 1) count else 0), sheet.registrations.len);
        const styles = try css.cascade.computeStylesForTree(testing.allocator, &elements, &.{.{ .sheet = &sheet }}, &.{}, .{}, .{});
        defer {
            for (styles) |*style| style.deinit();
            testing.allocator.free(styles);
        }
        for (styles, 0..) |*style, i| {
            try testing.expectEqual(0, style.custom_props.count());
            try testing.expectEqual(0, style.custom_props.capacity());
            const bytes = style.arena.queryCapacity();
            if (which == 0) used[i] = bytes else try testing.expectEqual(used[i], bytes);
        }
    }
}

test "a shadow tree adds its registered properties to the inherited ones" {
    const count = 1000;
    var texts: [2]std.ArrayList(u8) = @splat(.empty);
    defer for (&texts) |*text| text.deinit(testing.allocator);
    try texts[0].appendSlice(testing.allocator, "html {");
    for (0..count) |i| {
        try texts[0].print(testing.allocator, "--outer{d}: {d};", .{ i, i });
        // Every second one has no value.
        try texts[1].print(testing.allocator, "@property --inner{d} {{ syntax: '*'; inherits: false; {s} }}", .{ i, if (i % 2 == 0) "initial-value: x" else "" });
    }
    try texts[0].appendSlice(testing.allocator, "}");
    // One that both have counts once, and one that is not inherited stays behind.
    try texts[1].appendSlice(testing.allocator, "@property --outer0 { syntax: '*'; inherits: true; initial-value: y } @property --outer1 { syntax: '*'; inherits: false }");

    var outer = try css.parser.parseStylesheet(testing.allocator, texts[0].items, .{});
    defer outer.deinit();
    var inner = try css.parser.parseStylesheet(testing.allocator, texts[1].items, .{});
    defer inner.deinit();
    var styles: css.StyleSet = .init(testing.allocator, try .init(testing.allocator, &.{.{ .sheet = &outer }}, .{}, .{}));
    defer styles.deinit();
    var tree: css.StyleSet.Tree = .{ .cascade = try .init(testing.allocator, &.{.{ .sheet = &inner }}, .{}, .{}), .id = 1 };
    defer tree.cascade.deinit();
    try styles.beginPass();
    const host = try styles.styleOf(elements[0..1], 0, null, null, null);
    const inside = try styles.styleIn(.{ .tree = &tree }, &.{.{ .tag = "div" }}, 0, null, null, host);
    const custom_props = &inside.style.custom_props;
    try testing.expectEqual(count - 1 + count / 2, custom_props.count());
    try testing.expectEqualStrings("0", custom_props.get("--outer0").?);
    try testing.expectEqual(null, custom_props.get("--outer1"));
    try testing.expectEqualStrings("999", custom_props.get("--outer999").?);
    try testing.expectEqualStrings("x", custom_props.get("--inner998").?);
    try testing.expectEqual(null, custom_props.get("--inner999"));
    // There is room for these and no more.
    var exact: std.StringHashMapUnmanaged(void) = .empty;
    defer exact.deinit(testing.allocator);
    try exact.ensureTotalCapacity(testing.allocator, custom_props.count());
    try testing.expectEqual(exact.capacity(), custom_props.capacity());
}

test "an empty value is not a missing one" {
    const properties = [_][2][]const u8{ .{ "--empty", "" }, .{ "--also", "var(--empty)" }, .{ "--none", "var(--no)" }, .{ "--inner", "var(--no, var(--none, var(--also, 1)))" } };
    try expectResolved("", "var(--empty, 1)", &properties);
    try expectResolved("[][]", "[var(--also, 1)][var(--also, 2)]", &properties);
    try expectResolved("1 2", "var(--none, 1) var(--none, 2)", &properties);
    try expectResolved("[]", "[var(--inner, 2)]", &properties);
    try expectResolved("3", "var(--no, var(--none, 3))", &properties);
    try expectResolved(error.VarNotFound, "var(--also)var(--none)", &properties);
    try expectValues(.{ "[]", "[]", "[]" }, "html { --empty: ; --also: var(--empty); --x: [var(--also, 1)] }", "--x");
}

test "ten thousand custom properties are inherited and can be changed" {
    const count = 10_000;
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(testing.allocator);
    for (0..count) |i| {
        if (i % 1000 == 0) try text.appendSlice(testing.allocator, if (i == 0) ":root {" else "} :root {");
        if (i % 2 == 0) try text.print(testing.allocator, "--p{d}:{d}px;", .{ i, i }) else try text.print(testing.allocator, "--p{d}:var(--p{d});", .{ i, i - 1 });
    }
    try text.appendSlice(testing.allocator, "} div { --p2: changed; --p3: initial; --new: var(--p9999) } p { width: var(--p9999) }");
    var sheet = try css.parser.parseStylesheet(testing.allocator, text.items, .{});
    defer sheet.deinit();
    const styles = try css.cascade.computeStylesForTree(testing.allocator, &elements, &.{.{ .sheet = &sheet }}, &.{}, .{}, .{});
    defer {
        for (styles) |*style| style.deinit();
        testing.allocator.free(styles);
    }
    for (styles, [_]u32{ count, count, count }) |*style, wanted| try testing.expectEqual(wanted, style.custom_props.count());
    for (0..count) |i| {
        var name_buffer: [16]u8 = undefined;
        var value_buffer: [16]u8 = undefined;
        const name = try std.fmt.bufPrint(&name_buffer, "--p{d}", .{i});
        const value = try std.fmt.bufPrint(&value_buffer, "{d}px", .{i - i % 2});
        try testing.expectEqualStrings(value, styles[0].getCustomProp(name).?);
        for (styles[1..]) |*style| {
            const wanted: ?[]const u8 = if (i == 2) "changed" else if (i == 3) null else value;
            if (wanted) |known| try testing.expectEqualStrings(known, style.getCustomProp(name).?) else try testing.expectEqual(null, style.getCustomProp(name));
        }
    }
    try testing.expectEqualStrings("9998px", styles[2].getCustomProp("--new").?);
    try testing.expectEqualStrings("9998px", styles[2].get("width").?);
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

test "nothing leaks when memory runs out between variables" {
    const large: [300]u8 = @splat('x');
    var map: std.StringHashMap([]const u8) = .init(testing.allocator);
    defer map.deinit();
    for ([_][2][]const u8{
        .{ "--large", &large },
        .{ "--copy", "[var(--large)]" },
        .{ "--twice", "var(--copy)var(--copy)" },
        .{ "--lost", "var(--no, var(--twice))var(--absent)" },
        .{ "--a", "var(--b)" },
        .{ "--b", "var(--lost, var(--c))var(--a, x)" },
        .{ "--c", "var(--lost)var(--b, y)" },
    }) |property| try map.put(property[0], property[1]);
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(a: std.mem.Allocator, properties: *const std.StringHashMap([]const u8)) !void {
            const text = try css.values.resolveVars(a, "var(--twice)var(--lost, 1)var(--a, 2)var(--b, 3)var(--c, 4)", properties, .{});
            defer a.free(text);
            try testing.expectEqual(2 * (large.len + 2) + 4, text.len);
            try testing.expectEqualStrings("1234", text[text.len - 4 ..]);
            // An error takes the same way out.
            const none = css.values.resolveVars(a, "var(--twice)var(--absent)", properties, .{}) catch |err| return if (err == error.VarNotFound) {} else err;
            a.free(none);
            return error.TestExpectedError;
        }
    }.run, .{&map});
}
