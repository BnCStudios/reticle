//! What Chrome 158.0.8127.107 reads back. The rows of the test data have tabs in between and `⏎` for
//! a line break. sheets.txt: a style sheet, then the interface and the text of each rule, with `|`
//! in between. selectors.txt: a selector, as `selectorText` gives it back, and the same in another
//! style rule; empty when it is not valid. media.txt: a media list and its `mediaText`.

const std = @import("std");
const css = @import("css");
const testing = std.testing;

fn interfaceOf(kind: css.rules.Kind) []const u8 {
    return switch (kind) {
        .style => "CSSStyleRule",
        .import => "CSSImportRule",
        .namespace => "CSSNamespaceRule",
        .media => "CSSMediaRule",
        .supports => "CSSSupportsRule",
        .container => "CSSContainerRule",
        .layer_block => "CSSLayerBlockRule",
        .layer_statement => "CSSLayerStatementRule",
        .scope => "CSSScopeRule",
        .starting_style => "CSSStartingStyleRule",
        .keyframes => "CSSKeyframesRule",
        .font_face => "CSSFontFaceRule",
        .font_feature_values => "CSSFontFeatureValuesRule",
        .font_palette_values => "CSSFontPaletteValuesRule",
        .page => "CSSPageRule",
        .property => "CSSPropertyRule",
        .counter_style => "CSSCounterStyleRule",
        .position_try => "CSSPositionTryRule",
        .view_transition => "CSSViewTransitionRule",
        .declarations, .keyframe, .feature_names, .margin => "?",
    };
}

test "a style sheet has the rules that Chrome finds" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var wrong: usize = 0;
    var count: usize = 0;
    var lines = std.mem.tokenizeScalar(u8, @embedFile("testdata/sheets.txt"), '\n');
    while (lines.next()) |line| {
        defer _ = arena.reset(.retain_capacity);
        const a = arena.allocator();
        count += 1;
        const tab = std.mem.findScalar(u8, line, '\t');
        const expected = if (tab) |at| line[at + 1 ..] else "";
        const rules = try css.rules.parseSheet(a, line[0 .. tab orelse line.len]);
        var texts: std.ArrayList([]const u8) = .empty;
        for (rules) |rule| {
            const shown = try css.rules.fullText(a, rule, .shown);
            try texts.append(a, try std.mem.concat(a, u8, &.{ interfaceOf(rule.head.kind), "|", shown }));
            // The text means the same when it is parsed again.
            var namespaces: css.rules.Namespaces = .{ .has_default = std.mem.find(u8, shown, "*|") != null };
            try namespaces.add(a, "svg");
            const again = try css.rules.parseRule(a, shown, .top, namespaces) orelse {
                std.debug.print("{s} is no rule\n", .{shown});
                wrong += 1;
                continue;
            };
            const same = try css.rules.fullText(a, again, .shown);
            if (!std.mem.eql(u8, shown, same)) {
                std.debug.print("{s} becomes {s}\n", .{ shown, same });
                wrong += 1;
            }
        }
        const got = try std.mem.replaceOwned(u8, a, try std.mem.join(a, "\t", texts.items), "\n", "⏎");
        if (!std.mem.eql(u8, expected, got)) {
            std.debug.print("{s}\n  Chrome: {s}\n  here:   {s}\n", .{ line[0 .. tab orelse line.len], expected, got });
            wrong += 1;
        }
    }
    try testing.expect(count > 100);
    try testing.expectEqual(0, wrong);
}

test "selectors are valid and written as in Chrome" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var wrong: usize = 0;
    var count: usize = 0;
    var lines = std.mem.tokenizeScalar(u8, @embedFile("testdata/selectors.txt"), '\n');
    while (lines.next()) |line| {
        defer _ = arena.reset(.retain_capacity);
        const a = arena.allocator();
        count += 1;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const text = fields.next().?;
        const alone = fields.next().?;
        const nested = fields.next().?;
        const got = try css.rules.selectorList(a, text, .top, .{}) orelse "";
        const sheet = try std.mem.concat(a, u8, &.{ "y{", text, "{}}" });
        const outer = try css.rules.parseSheet(a, sheet);
        const has_inner = outer.len > 0 and outer[0].rules.len > 0 and outer[0].rules[0].head.kind == .style;
        const got_nested = if (has_inner) outer[0].rules[0].head.text else "";
        if (std.mem.eql(u8, got, alone) and std.mem.eql(u8, got_nested, nested)) continue;
        std.debug.print("{s}\n  Chrome: {s} | {s}\n  here:   {s} | {s}\n", .{ text, alone, nested, got, got_nested });
        wrong += 1;
    }
    try testing.expect(count > 250);
    try testing.expectEqual(0, wrong);
}

test "media lists are written as in Chrome" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var wrong: usize = 0;
    var count: usize = 0;
    var lines = std.mem.tokenizeScalar(u8, @embedFile("testdata/media.txt"), '\n');
    while (lines.next()) |line| {
        defer _ = arena.reset(.retain_capacity);
        const a = arena.allocator();
        count += 1;
        const tab = std.mem.findScalar(u8, line, '\t').?;
        const got = try std.mem.join(a, ", ", try css.rules.mediaList(a, line[0..tab]));
        if (std.mem.eql(u8, line[tab + 1 ..], got)) continue;
        std.debug.print("{s}\n  Chrome: {s}\n  here:   {s}\n", .{ line[0..tab], line[tab + 1 ..], got });
        wrong += 1;
    }
    try testing.expect(count > 80);
    try testing.expectEqual(0, wrong);
}

test "the declarations of a rule change by what the rule can have" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const items = css.rules.items;
    const Step = struct { []const u8, []const u8 };
    // What the block says, what is set in it, and what it says then. Without a value a name is removed.
    for ([_]struct { css.rules.Kind, []const u8, Step, []const u8 }{
        .{ .style, "top: 1px; left: 2px", .{ "top", "3px" }, "top: 3px; left: 2px;" },
        .{ .style, "top: 1px", .{ "src", "url(a)" }, "" },
        .{ .font_face, "font-family: a; src: url(a)", .{ "Font-Family", "b" }, "font-family: b; src: url(\"a\");" },
        .{ .font_face, "font-family: a", .{ "src", "local(x)" }, "font-family: a; src: local(\"x\");" },
        .{ .font_face, "font-family: a; src: url(a)", .{ "font-family", "" }, "src: url(\"a\");" },
        .{ .font_face, "font-family: a", .{ "color", "red" }, "" },
        .{ .page, "size: a4; margin: 1px", .{ "size", "a3" }, "size: a3; margin: 1px;" },
        .{ .page, "size: a4", .{ "margin", "2px" }, "size: a4; margin: 2px;" },
        .{ .keyframe, "top: 1px", .{ "top", "" }, "" },
    }) |case| {
        const kind, const text, const step, const expected = case;
        errdefer std.debug.print("{t} {s}: {s}\n", .{ kind, text, step[0] });
        const before = try items.parse(a, kind, text);
        const after = if (step[1].len > 0) try items.set(a, kind, before, step[0], step[1], false) else try items.remove(a, kind, before, step[0]);
        try testing.expectEqualStrings(expected, if (after) |changed| try css.block.serialize(a, changed) else "");
        if (step[1].len > 0) if (after) |changed| try testing.expect((try items.get(a, kind, changed, step[0])).len > 0);
    }
    // Keyframes have nothing important.
    try testing.expectEqual(1, (try items.parse(a, .keyframe, "top: 1px; left: 2px !important")).len);
    try testing.expect(!(try items.set(a, .keyframe, &.{}, "top", "1px", true)).?[0].important);
}

test "rules too deep in others are left out" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var text: std.ArrayList(u8) = .empty;
    for (0..5000) |_| try text.appendSlice(a, "a{");
    try text.appendSlice(a, "top:0");
    const rules = try css.rules.parseSheet(a, text.items);
    try testing.expectEqual(1, rules.len);
    try testing.expectEqual(css.rules.max_depth, css.rules.depthOf(rules[0]));
}

test "reading a style sheet uses no more time for text that is broken" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // Each of these would be read again from every start if a declaration could go on to the end.
    for ([_][]const u8{ "b:x{}", "--x:){}", "@x{}", "color:red{}", "b{}" }) |piece| {
        defer _ = arena.reset(.retain_capacity);
        const a = arena.allocator();
        var text: std.ArrayList(u8) = .empty;
        try text.appendSlice(a, "a{");
        while (text.items.len < 400_000) try text.appendSlice(a, piece);
        for ([_][]const u8{ "", "@page{", "@media print{", "@font-face{" }) |start| {
            _ = try css.rules.parseSheet(a, try std.mem.concat(a, u8, &.{ start, text.items }));
        }
    }
}

test "running out of memory loses nothing" {
    const text = "@import 'a' layer(b) supports(top:0) print;@media print{a:is(b, c){margin:1px;d{top:var(--x)}left:0}}@font-face{src:url(a),local(b)}";
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(backing: std.mem.Allocator) !void {
            var arena: std.heap.ArenaAllocator = .init(backing);
            defer arena.deinit();
            const rules = try css.rules.parseSheet(arena.allocator(), text);
            for (rules) |rule| _ = try css.rules.fullText(arena.allocator(), rule, .effective);
        }
    }.run, .{});
}
