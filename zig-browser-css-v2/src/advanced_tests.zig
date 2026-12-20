const std = @import("std");
const testing = std.testing;
const css = @import("css_v2");

test "math functions: calc, min, max, clamp with mixed units and nesting" {
    const ctx = css.LengthContext{
        .em_px = 20.0,
        .rem_px = 16.0,
        .viewport_width = 1000.0,
        .viewport_height = 800.0,
        .percent_base = 500.0,
    };

    // min() with mixed units: min(50% = 250px, 200px, 30vw = 300px) == 200px
    const min_l = css.values.parseLength("min(50%, 200px, 30vw)") orelse return error.TestUnexpectedResult;
    try testing.expectApproxEqAbs(@as(f32, 200.0), min_l.toPx(ctx), 0.01);

    // max() with mixed units and expressions: max(2rem + 10px = 42px, 10% = 50px, 2em = 40px) == 50px
    const max_l = css.values.parseLength("max(2rem + 10px, 10%, 2em)") orelse return error.TestUnexpectedResult;
    try testing.expectApproxEqAbs(@as(f32, 50.0), max_l.toPx(ctx), 0.01);

    // clamp(min, val, max) across all three regions
    const clamp_l = css.values.parseLength("clamp(16px, 4vw, 32px)") orelse return error.TestUnexpectedResult;
    try testing.expectApproxEqAbs(@as(f32, 32.0), clamp_l.toPx(ctx), 0.01); // 4vw = 40 -> capped at 32
    try testing.expectApproxEqAbs(@as(f32, 24.0), clamp_l.toPx(.{ .viewport_width = 600.0 }), 0.01); // 4vw = 24
    try testing.expectApproxEqAbs(@as(f32, 16.0), clamp_l.toPx(.{ .viewport_width = 200.0 }), 0.01); // 4vw = 8 -> floored at 16

    // CSS Values 4: when MIN > MAX, clamp(MIN, VAL, MAX) == max(MIN, min(VAL, MAX)) == MIN
    const inverted_clamp = css.values.parseLength("clamp(100px, 50px, 20px)") orelse return error.TestUnexpectedResult;
    try testing.expectApproxEqAbs(@as(f32, 100.0), inverted_clamp.toPx(ctx), 0.01);

    // Nested calc + min + max + clamp + parentheses + scalar arithmetic
    const nested = css.values.parseLength("calc(min(100%, 400px) - clamp(10px, 2rem, 40px) + (10px * 2) / 4)") orelse return error.TestUnexpectedResult;
    // min(500, 400) = 400; clamp(10, 32, 40) = 32; 20 / 4 = 5 => 400 - 32 + 5 = 373
    try testing.expectApproxEqAbs(@as(f32, 373.0), nested.toPx(ctx), 0.01);

    // Unary negation on min/max/clamp
    const neg_min = css.values.parseLength("calc(-min(10px, 20px) + 25px)") orelse return error.TestUnexpectedResult;
    try testing.expectApproxEqAbs(@as(f32, 15.0), neg_min.toPx(ctx), 0.01);

    // Physical units inside min/max
    const phys = css.values.parseLength("max(1in, 72pt, 6pc)") orelse return error.TestUnexpectedResult;
    try testing.expectApproxEqAbs(@as(f32, 96.0), phys.toPx(ctx), 0.01);
}

test "math functions: fail-closed on divide-by-zero, NaN, Inf, bad types, and limits" {
    try testing.expect(css.values.parseLength("min()") == null);
    try testing.expect(css.values.parseLength("max()") == null);
    try testing.expect(css.values.parseLength("clamp(10px, 20px)") == null);
    try testing.expect(css.values.parseLength("clamp(10px, 20px, 30px, 40px)") == null);
    try testing.expect(css.values.parseLength("min(10px, 20)") == null);
    try testing.expect(css.values.parseLength("clamp(10px, 20, 30px)") == null);
    try testing.expect(css.values.parseLength("calc(10px / (2 - 2))") == null);
    try testing.expect(css.values.parseLength("calc(10px / min(0, 5))") == null);
    try testing.expect(css.values.parseLength("min(10px, 20px / 0)") == null);
    try testing.expect(css.values.parseLength("min(10px * 2px, 20px)") == null);
    try testing.expect(css.values.parseLength("min(10px+5px, 20px)") == null);
    try testing.expect(css.values.parseLength("min(10px, )") == null);
    try testing.expect(css.values.parseLength("min(10px, 20px) trailing") == null);
    try testing.expect(css.values.parseLength("calc(1e38px * 1e38)") == null);

    // Runtime non-finite context fails closed cleanly (tryToPx -> null, toPx -> 0.0)
    const valid = css.values.parseLength("clamp(10px, 50%, 100px)") orelse return error.TestUnexpectedResult;
    try testing.expect(valid.tryToPx(.{ .percent_base = std.math.nan(f32) }) == null);
    try testing.expectEqual(@as(f32, 0.0), valid.toPx(.{ .percent_base = std.math.nan(f32) }));
    try testing.expect(valid.tryToPx(.{ .percent_base = std.math.inf(f32) }) == null);

    // Excessive nesting depth fails closed
    const deep = "calc(calc(calc(calc(calc(calc(calc(calc(calc(calc(calc(calc(calc(calc(calc(calc(calc(calc(10px))))))))))))))))))";
    try testing.expect(css.values.parseLength(deep) == null);
}

test "custom properties: computed-value inheritance, cycles, unset, nested fallbacks, shorthands" {
    const src =
        \\.parent {
        \\  --base: 10px;
        \\  --derived: calc(var(--base) + 5px);
        \\  --pad: 8px 16px;
        \\  --keep: blue;
        \\  color: purple;
        \\}
        \\.child {
        \\  --base: 100px;
        \\  --keep: unset;
        \\  --drop: initial;
        \\  --cyc-a: var(--cyc-b);
        \\  --cyc-b: var(--cyc-a);
        \\  --self: var(--self, orange);
        \\  --after-cyc: var(--cyc-a, 24px);
        \\  width: var(--derived);
        \\  height: clamp(10px, var(--after-cyc), 50px);
        \\  color: var(--self, green);
        \\  background-color: var(--cyc-a, var(--keep, black));
        \\  padding: var(--pad);
        \\  padding-top: 2px;
        \\  font-size: var(--definitely-missing);
        \\}
    ;

    var sheet = try css.parser.parseStylesheet(testing.allocator, src, .{});
    defer sheet.deinit();

    const p_cls = [_][]const u8{"parent"};
    const c_cls = [_][]const u8{"child"};
    const elems = [_]css.Element{
        .{ .tag = "div", .classes = &p_cls },
        .{ .tag = "div", .classes = &c_cls, .parent = 0 },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    const styles = try css.cascade.computeStylesForTree(testing.allocator, &elems, &sources, &.{}, .{}, .{});
    defer {
        for (styles) |*s| s.deinit();
        testing.allocator.free(styles);
    }

    // Parent's `--derived` resolved at computed-value time to `calc(10px + 5px)`,
    // so child inherits `calc(10px + 5px)` (15px), NOT `calc(100px + 5px)`.
    try testing.expectEqualStrings("calc(10px + 5px)", styles[0].getCustomProp("--derived").?);
    try testing.expectApproxEqAbs(@as(f32, 15.0), styles[1].getLengthPx("width", .{}).?, 0.01);

    // Cyclic custom properties become guaranteed-invalid and are removed from custom_props.
    try testing.expect(styles[1].getCustomProp("--cyc-a") == null);
    try testing.expect(styles[1].getCustomProp("--cyc-b") == null);
    try testing.expect(styles[1].getCustomProp("--self") == null);

    // Non-cyclic property referencing a cyclic one with fallback succeeds.
    try testing.expectEqualStrings("24px", styles[1].getCustomProp("--after-cyc").?);
    try testing.expectApproxEqAbs(@as(f32, 24.0), styles[1].getLengthPx("height", .{}).?, 0.01);

    // `--self: var(--self, orange)` is cyclic -> guaranteed-invalid -> `color: var(--self, green)` uses `green`.
    try testing.expectEqualStrings("green", styles[1].get("color").?);

    // `--keep: unset` inherits parent's `blue`; nested fallback `var(--cyc-a, var(--keep, black))` -> `blue`.
    try testing.expectEqualStrings("blue", styles[1].get("background-color").?);

    // Shorthand `padding: var(--pad)` expands to 8px / 16px, while later `padding-top: 2px` wins.
    try testing.expectApproxEqAbs(@as(f32, 2.0), styles[1].getLengthPx("padding-top", .{}).?, 0.01);
    try testing.expectApproxEqAbs(@as(f32, 16.0), styles[1].getLengthPx("padding-right", .{}).?, 0.01);
    try testing.expectApproxEqAbs(@as(f32, 8.0), styles[1].getLengthPx("padding-bottom", .{}).?, 0.01);
    try testing.expectApproxEqAbs(@as(f32, 16.0), styles[1].getLengthPx("padding-left", .{}).?, 0.01);

    // `font-size: var(--definitely-missing)` fails -> acts as `unset` (no parent font-size -> initialValue "16px").
    try testing.expectEqualStrings("16px", styles[1].get("font-size").?);
}

test "custom properties: empty fallback and invalid var name syntax" {
    var map = std.StringHashMap([]const u8).init(testing.allocator);
    defer map.deinit();

    const empty_fb = try css.values.resolveVars(testing.allocator, "var(--missing, )", &map, .{});
    defer testing.allocator.free(empty_fb);
    try testing.expectEqualStrings("", empty_fb);

    try testing.expectError(error.InvalidVarSyntax, css.values.resolveVars(testing.allocator, "var(--bad name)", &map, .{}));
    try testing.expectError(error.InvalidVarSyntax, css.values.resolveVars(testing.allocator, "var(--)", &map, .{}));
    try testing.expectError(error.InvalidVarSyntax, css.values.resolveVars(testing.allocator, "var(foo)", &map, .{}));
}

test "selectors: :is, :where, :nth-child(An+B of S) specificity and edge cases" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    // Specificity checks
    const s_where_is = try css.selector.parseSelector(aa, ":where(#hero, :is(#a, .b))", 4);
    try testing.expect(s_where_is.specificity().eql(.{ .a = 0, .b = 0, .c = 0 }));

    const s_is_where = try css.selector.parseSelector(aa, ":is(:where(#hero), .card, div)", 4);
    try testing.expect(s_is_where.specificity().eql(.{ .a = 0, .b = 1, .c = 0 }));

    const s_nth_of = try css.selector.parseSelector(aa, "li:nth-child(2n+1 of #hero, .featured)", 4);
    // li (0,0,1) + :nth-child (0,1,0) + max(#hero, .featured) (1,0,0) = (1,1,1)
    try testing.expect(s_nth_of.specificity().eql(.{ .a = 1, .b = 1, .c = 1 }));

    const s_nth_of_where = try css.selector.parseSelector(aa, "li:nth-child(odd of :where(#hero))", 4);
    // li (0,0,1) + :nth-child (0,1,0) + :where (0,0,0) = (0,1,1)
    try testing.expect(s_nth_of_where.specificity().eql(.{ .a = 0, .b = 1, .c = 1 }));

    // Matching `:nth-child(2n of.featured)` without space between `of` and `.`
    const feat = [_][]const u8{"featured"};
    const plain = [_][]const u8{"plain"};
    const elems = [_]css.Element{
        .{ .tag = "ul" },
        .{ .tag = "li", .classes = &plain, .parent = 0, .next_sibling = 2 },
        .{ .tag = "li", .classes = &feat, .parent = 0, .prev_sibling = 1, .next_sibling = 3 },
        .{ .tag = "li", .classes = &plain, .parent = 0, .prev_sibling = 2, .next_sibling = 4 },
        .{ .tag = "li", .classes = &feat, .parent = 0, .prev_sibling = 3, .next_sibling = 5 },
        .{ .tag = "li", .classes = &feat, .parent = 0, .prev_sibling = 4 },
    };

    const nth_compact = try css.selector.parseSelector(aa, "li:nth-child(2n of.featured)", 4);
    try testing.expect(!css.selector.matches(nth_compact, &elems, 1));
    try testing.expect(!css.selector.matches(nth_compact, &elems, 2)); // 1st featured
    try testing.expect(!css.selector.matches(nth_compact, &elems, 3));
    try testing.expect(css.selector.matches(nth_compact, &elems, 4)); // 2nd featured
    try testing.expect(!css.selector.matches(nth_compact, &elems, 5)); // 3rd featured

    // Invalid type selector after attribute selector must fail
    try testing.expectError(error.InvalidSelector, css.selector.parseSelector(aa, "[data-x]div", 4));

    // Bounded selector part count prevents stack overflow
    var huge_buf: [70 * 4 + 4]u8 = undefined;
    for (0..70) |k| @memcpy(huge_buf[k * 4 .. k * 4 + 4], "div ");
    @memcpy(huge_buf[70 * 4 ..], "span");
    const huge = huge_buf[0..];
    try testing.expectError(error.NestingLimitExceeded, css.selector.parseSelector(aa, huge, 4));
}

test "media queries: Kleene 3-valued logic, ranges, aspect-ratio, boolean features, NaN guards" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const desktop = css.MediaContext{
        .viewport_width = 1280.0,
        .viewport_height = 720.0,
        .color_scheme = .dark,
        .reduced_motion = .reduce,
    };

    // Known false (`print`) negates to true; unknown feature negates to false (fail-closed)
    const not_print = try css.parser.parseMediaQuery(aa, "not print");
    try testing.expect(not_print.matches(desktop));

    const not_unknown = try css.parser.parseMediaQuery(aa, "not (unknown-feature: foo)");
    try testing.expect(!not_unknown.matches(desktop));

    // `true or unknown` == true; `true and unknown` == false
    const true_or_unk = try css.parser.parseMediaQuery(aa, "(width >= 1000px) or (unknown-feature: foo)");
    try testing.expect(true_or_unk.matches(desktop));
    const true_and_unk = try css.parser.parseMediaQuery(aa, "(width >= 1000px) and (unknown-feature: foo)");
    try testing.expect(!true_and_unk.matches(desktop));

    // Compact `)or (` without space before `or`
    const compact_or = try css.parser.parseMediaQuery(aa, "(width < 500px)or (prefers-color-scheme: dark)");
    try testing.expect(compact_or.matches(desktop));

    // Double-bounded range & aspect-ratio range
    const double_range = try css.parser.parseMediaQuery(aa, "(600px <= width <= 1400px) and (aspect-ratio >= 16/9)");
    try testing.expect(double_range.matches(desktop));
    try testing.expect(!double_range.matches(.{ .viewport_width = 800.0, .viewport_height = 800.0 }));

    // Boolean features
    const bool_q = try css.parser.parseMediaQuery(aa, "(width) and (height) and (prefers-reduced-motion)");
    try testing.expect(bool_q.matches(desktop));
    try testing.expect(!bool_q.matches(.{ .viewport_width = 0.0, .viewport_height = 720.0, .reduced_motion = .reduce }));

    // Non-finite MediaContext fails closed even when negated
    const not_min_w = try css.parser.parseMediaQuery(aa, "not (min-width: 600px)");
    try testing.expect(!not_min_w.matches(.{ .viewport_width = std.math.nan(f32), .viewport_height = 720.0 }));
}

test "OOM sweep: FailingAllocator across parser, cascade, vars, selectors, media" {
    const css_src =
        \\@media (600px <= width <= 1600px) and (prefers-color-scheme: dark) {
        \\  .parent { --base: 12px; --derived: calc(var(--base) + 4px); --pad: 6px 12px; }
        \\  .child:is(.active, :where(#hero)) {
        \\    width: clamp(10px, var(--derived), 40px);
        \\    padding: var(--pad);
        \\    color: var(--missing, #112233);
        \\  }
        \\}
    ;

    const p_cls = [_][]const u8{"parent"};
    const c_cls = [_][]const u8{ "child", "active" };
    const elems = [_]css.Element{
        .{ .tag = "div", .classes = &p_cls },
        .{ .tag = "div", .classes = &c_cls, .parent = 0 },
    };
    const mctx = css.MediaContext{ .viewport_width = 1280.0, .viewport_height = 720.0, .color_scheme = .dark };

    var fail_idx: usize = 0;
    while (fail_idx < 256) : (fail_idx += 1) {
        var fa = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = fail_idx });
        const alloc = fa.allocator();

        var sheet = css.parser.parseStylesheet(alloc, css_src, .{}) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        defer sheet.deinit();

        const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};
        const styles = css.cascade.computeStylesForTree(alloc, &elems, &sources, &.{}, mctx, .{}) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        defer {
            for (styles) |*s| s.deinit();
            alloc.free(styles);
        }

        try testing.expectApproxEqAbs(@as(f32, 16.0), styles[1].getLengthPx("width", .{}).?, 0.01);
        try testing.expectApproxEqAbs(@as(f32, 6.0), styles[1].getLengthPx("padding-top", .{}).?, 0.01);
        break;
    }
    try testing.expect(fail_idx < 256);
}
