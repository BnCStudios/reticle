const std = @import("std");
const testing = std.testing;
const css = @import("css");

test "cascade layers: statement order, unlayered precedence, dotted sublayers, anonymous layers, !important inversion" {
    const src =
        \\@layer reset, base, theme.light, theme.dark, utilities;
        \\
        \\@layer utilities {
        \\  .btn { color: green; background-color: yellow !important; }
        \\}
        \\@layer reset {
        \\  #hero.btn { color: red; background-color: purple !important; border-color: orange !important; }
        \\}
        \\@layer theme {
        \\  .btn { font-size: 20px; }
        \\  @layer light {
        \\    .btn { font-size: 12px; }
        \\  }
        \\}
        \\@layer {
        \\  .btn { margin-top: 8px; }
        \\}
        \\@layer {
        \\  .btn { margin-top: 16px; }
        \\}
        \\/* Unlayered beats all layered normal rules, but loses to layered !important */
        \\.btn {
        \\  padding-top: 4px;
        \\  border-color: black !important;
        \\}
        \\@layer utilities {
        \\  #hero.btn { padding-top: 99px; }
        \\}
    ;

    var sheet = try css.parser.parseStylesheet(testing.allocator, src, .{});
    defer sheet.deinit();

    const cls = [_][]const u8{"btn"};
    const elems = [_]css.Element{
        .{ .tag = "button", .id = "hero", .classes = &cls },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var style = try css.cascade.computeElementStyle(testing.allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer style.deinit();

    // `utilities` is declared after `reset`, so `utilities` wins for normal `color` despite lower specificity.
    try testing.expectEqualStrings("green", style.get("color").?);

    // `!important` inverts layer order: `reset` (earlier) beats `utilities` (later).
    try testing.expectEqualStrings("purple", style.get("background-color").?);

    // Layered `!important` (`reset`) beats unlayered `!important` (`.btn`).
    try testing.expectEqualStrings("orange", style.get("border-color").?);

    // Unlayered normal (`.btn`) beats layered normal (`utilities` `#hero.btn`) regardless of specificity.
    try testing.expectEqualStrings("4px", style.get("padding-top").?);

    // Sublayer `theme.light` ranks BEFORE unlayered rules inside `theme`, so `theme` (`20px`) wins.
    try testing.expectEqualStrings("20px", style.get("font-size").?);

    // Two anonymous layers are distinct; the second anonymous layer wins over the first.
    try testing.expectEqualStrings("16px", style.get("margin-top").?);
}

test "cascade layers: cross-stylesheet layer merging and distinct anonymous layers" {
    const s1_src =
        \\@layer base, components;
        \\@layer components { .card { color: navy; } }
        \\@layer { .card { padding-left: 10px; } }
    ;
    const s2_src =
        \\@layer base { #c.card { color: crimson; } }
        \\@layer { .card { padding-left: 20px; } }
    ;

    var s1 = try css.parser.parseStylesheet(testing.allocator, s1_src, .{});
    defer s1.deinit();
    var s2 = try css.parser.parseStylesheet(testing.allocator, s2_src, .{});
    defer s2.deinit();

    const cls = [_][]const u8{"card"};
    const elems = [_]css.Element{.{ .tag = "div", .id = "c", .classes = &cls }};
    const sources = [_]css.cascade.StyleSheetSource{
        .{ .sheet = &s1 },
        .{ .sheet = &s2 },
    };

    var style = try css.cascade.computeElementStyle(testing.allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer style.deinit();

    // `components` was ordered after `base` in sheet 1, so sheet 1's `components` beats sheet 2's `base`.
    try testing.expectEqualStrings("navy", style.get("color").?);
    // Anonymous layer in sheet 2 comes after anonymous layer in sheet 1.
    try testing.expectEqualStrings("20px", style.get("padding-left").?);
}

test "@supports: property:value, not/and/or, selector() queries" {
    try testing.expect(css.evalSupportsCondition("(display: grid)"));
    try testing.expect(css.evalSupportsCondition("selector(.a > .b)"));
    try testing.expect(css.evalSupportsCondition("selector(:has(> img))"));
    try testing.expect(css.evalSupportsCondition("selector(:is(.a, .b))"));
    try testing.expect(css.evalSupportsCondition("not selector(:definitely-unknown-pseudo)"));
    try testing.expect(!css.evalSupportsCondition("selector(:has(:has(a)))"));
    try testing.expect(!css.evalSupportsCondition("selector(.a, .b)"));
    try testing.expect(css.evalSupportsCondition("(display: flex) and selector(:has(+ p))"));
    try testing.expect(css.evalSupportsCondition("(display: bogus) or selector(:where(#x))"));
    try testing.expect(css.evalSupportsCondition("not ((display: bogus) and selector(.a))"));
    try testing.expect(css.evalSupportsCondition("(animation-duration: 300ms) and (transition-timing-function: ease-in)"));

    const src =
        \\@supports selector(:has(> span)) and (display: grid) {
        \\  .box { color: teal; }
        \\}
        \\@supports selector(:not-a-real-pseudo) {
        \\  .box { color: red; }
        \\}
        \\@supports not selector(:not-a-real-pseudo) {
        \\  .box { background-color: ivory; }
        \\}
    ;

    var sheet = try css.parser.parseStylesheet(testing.allocator, src, .{});
    defer sheet.deinit();

    const cls = [_][]const u8{"box"};
    const elems = [_]css.Element{.{ .tag = "div", .classes = &cls }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var style = try css.cascade.computeElementStyle(testing.allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer style.deinit();

    try testing.expectEqualStrings("teal", style.get("color").?);
    try testing.expectEqualStrings("ivory", style.get("background-color").?);
}

test "CSS nesting: & parent resolution, implicit combinators, parent selector lists, nested at-rules" {
    const src =
        \\.card {
        \\  color: black;
        \\  &.active {
        \\    color: blue;
        \\  }
        \\  &:hover {
        \\    border-color: gold;
        \\  }
        \\  > .title {
        \\    font-size: 24px;
        \\    .badge {
        \\      color: white;
        \\    }
        \\  }
        \\  + p {
        \\    margin-top: 12px;
        \\  }
        \\  .dark & {
        \\    background-color: #111111;
        \\  }
        \\  @media (min-width: 800px) {
        \\    padding-top: 32px;
        \\    &.active {
        \\      padding-bottom: 40px;
        \\    }
        \\  }
        \\  @supports selector(:has(> .title)) {
        \\    margin-left: 6px;
        \\  }
        \\}
        \\h1, h2 {
        \\  &.lead {
        \\    font-weight: bold;
        \\  }
        \\}
    ;

    var sheet = try css.parser.parseStylesheet(testing.allocator, src, .{});
    defer sheet.deinit();

    const dark_cls = [_][]const u8{"dark"};
    const card_cls = [_][]const u8{ "card", "active" };
    const title_cls = [_][]const u8{"title"};
    const badge_cls = [_][]const u8{"badge"};
    const lead_cls = [_][]const u8{"lead"};

    const elems = [_]css.Element{
        .{ .tag = "body", .classes = &dark_cls },
        .{ .tag = "div", .classes = &card_cls, .state = .{ .hover = true }, .parent = 0, .next_sibling = 4 },
        .{ .tag = "div", .classes = &title_cls, .parent = 1 },
        .{ .tag = "span", .classes = &badge_cls, .parent = 2 },
        .{ .tag = "p", .parent = 0, .prev_sibling = 1, .next_sibling = 5 },
        .{ .tag = "h2", .classes = &lead_cls, .parent = 0, .prev_sibling = 4 },
    };

    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};
    const mctx = css.MediaContext{ .viewport_width = 1024.0 };
    const styles = try css.cascade.computeStylesForTree(testing.allocator, &elems, &sources, &.{}, mctx, .{});
    defer {
        for (styles) |*s| s.deinit();
        testing.allocator.free(styles);
    }

    // `.card.active`
    try testing.expectEqualStrings("blue", styles[1].get("color").?);
    try testing.expectEqualStrings("gold", styles[1].get("border-color").?);
    try testing.expectEqualStrings("#111111", styles[1].get("background-color").?);
    try testing.expectEqualStrings("32px", styles[1].get("padding-top").?);
    try testing.expectEqualStrings("40px", styles[1].get("padding-bottom").?);
    try testing.expectEqualStrings("6px", styles[1].get("margin-left").?);

    // `.card > .title` and `.card > .title .badge`
    try testing.expectEqualStrings("24px", styles[2].get("font-size").?);
    try testing.expectEqualStrings("white", styles[3].get("color").?);

    // `.card + p`
    try testing.expectEqualStrings("12px", styles[4].get("margin-top").?);

    // `h1, h2 { &.lead { ... } }` -> `:is(h1, h2).lead`
    try testing.expectEqualStrings("bold", styles[5].get("font-weight").?);
}

test "relational & forgiving selectors: :is, :where, :not(list), bounded :has()" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    // Forgiving `:is()` and `:where()` ignore invalid entries; `:not()` is strict.
    const is_forgiving = try css.selector.parseSelector(aa, ":is(.card, :invalid-pseudo, #hero)", 4);
    try testing.expect(is_forgiving.specificity().eql(.{ .a = 1, .b = 0, .c = 0 }));

    const where_forgiving = try css.selector.parseSelector(aa, ":where(#hero, :invalid-pseudo, .card)", 4);
    try testing.expect(where_forgiving.specificity().eql(.{ .a = 0, .b = 0, .c = 0 }));

    try testing.expectError(error.InvalidSelector, css.selector.parseSelector(aa, ":not(.a, :invalid-pseudo)", 4));

    const not_list = try css.selector.parseSelector(aa, "div:not(.hidden, #skip)", 4);
    try testing.expect(not_list.specificity().eql(.{ .a = 1, .b = 0, .c = 1 }));

    // `:has()` specificity = max argument specificity, nested `:has()` rejected.
    const has_spec = try css.selector.parseSelector(aa, "section:has(> #lead, .item)", 4);
    try testing.expect(has_spec.specificity().eql(.{ .a = 1, .b = 0, .c = 1 }));
    try testing.expectError(error.InvalidSelector, css.selector.parseSelector(aa, "div:has(:has(span))", 4));
    try testing.expectError(error.InvalidSelector, css.selector.parseSelector(aa, "div:has()", 4));

    // Tree:
    // 0: section.wrap
    //   1: div.card (next_sibling=4)
    //     2: ul
    //       3: li.active
    //   4: h2 (prev_sibling=1, next_sibling=5)
    //   5: p.note (prev_sibling=4)
    const wrap_cls = [_][]const u8{"wrap"};
    const card_cls = [_][]const u8{"card"};
    const act_cls = [_][]const u8{"active"};
    const note_cls = [_][]const u8{"note"};
    const elems = [_]css.Element{
        .{ .tag = "section", .classes = &wrap_cls },
        .{ .tag = "div", .classes = &card_cls, .parent = 0, .next_sibling = 4 },
        .{ .tag = "ul", .parent = 1 },
        .{ .tag = "li", .classes = &act_cls, .parent = 2 },
        .{ .tag = "h2", .parent = 0, .prev_sibling = 1, .next_sibling = 5 },
        .{ .tag = "p", .classes = &note_cls, .parent = 0, .prev_sibling = 4 },
    };

    // Descendant `:has(li.active)`
    const has_desc = try css.selector.parseSelector(aa, "div:has(li.active)", 4);
    try testing.expect(css.selector.matches(has_desc, &elems, 1));
    try testing.expect(!css.selector.matches(has_desc, &elems, 0));

    // Direct child multi-part `:has(> ul > li.active)`
    const has_child_chain = try css.selector.parseSelector(aa, "div:has(> ul > li.active)", 4);
    try testing.expect(css.selector.matches(has_child_chain, &elems, 1));
    const has_direct_li = try css.selector.parseSelector(aa, "div:has(> li.active)", 4);
    try testing.expect(!css.selector.matches(has_direct_li, &elems, 1));

    // Sibling `:has(+ h2 + p.note)` and `:has(~ p.note)`
    const has_adj = try css.selector.parseSelector(aa, "div:has(+ h2 + p.note)", 4);
    try testing.expect(css.selector.matches(has_adj, &elems, 1));
    const has_gen = try css.selector.parseSelector(aa, "div:has(~ p.note)", 4);
    try testing.expect(css.selector.matches(has_gen, &elems, 1));

    // Bounded work cap fails closed deterministically when budget is tiny.
    try testing.expect(!css.selector.matchesWithBudget(has_desc, &elems, 1, 2));
}

test "@keyframes, animation/transition descriptors, and deterministic interpolation" {
    const src =
        \\@keyframes slide-fade {
        \\  from { opacity: 0; width: 100px; color: #000000; visibility: hidden; }
        \\  50% { opacity: 0.5; opacity: 0.9 !important; }
        \\  to { opacity: 1; width: 300px; color: #ffffff; visibility: visible; }
        \\}
        \\.box {
        \\  animation: slide-fade 1000ms linear 200ms 2 alternate forwards;
        \\  transition: width 400ms ease-in-out 100ms, opacity 200ms linear;
        \\}
        \\.override {
        \\  animation-name: slide-fade, pulse;
        \\  animation-duration: 500ms;
        \\  animation-iteration-count: infinite;
        \\  animation-timing-function: steps(4, end);
        \\}
    ;

    var sheet = try css.parser.parseStylesheet(testing.allocator, src, .{});
    defer sheet.deinit();

    const kf = sheet.findKeyframes("slide-fade", .{}) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 3), kf.stops.len);

    const box_cls = [_][]const u8{"box"};
    const ov_cls = [_][]const u8{"override"};
    const elems = [_]css.Element{
        .{ .tag = "div", .classes = &box_cls },
        .{ .tag = "div", .classes = &ov_cls },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    const styles = try css.cascade.computeStylesForTree(testing.allocator, &elems, &sources, &.{}, .{}, .{});
    defer {
        for (styles) |*s| s.deinit();
        testing.allocator.free(styles);
    }

    // Resolve `animation` shorthand
    const anims = try styles[0].getAnimations(testing.allocator);
    defer testing.allocator.free(anims);
    try testing.expectEqual(@as(usize, 1), anims.len);
    const anim = anims[0];
    try testing.expectEqualStrings("slide-fade", anim.name);
    try testing.expectApproxEqAbs(@as(f32, 1000.0), anim.duration_ms, 0.01);
    try testing.expectApproxEqAbs(@as(f32, 200.0), anim.delay_ms, 0.01);
    try testing.expectEqual(css.AnimationDirection.alternate, anim.direction);
    try testing.expectEqual(css.AnimationFillMode.forwards, anim.fill_mode);

    // Before delay without backwards fill -> null
    try testing.expect(css.animation.sampleKeyframeProperty(kf, anim, "opacity", 100.0, .{}) == null);

    // At 700ms (local 500ms -> t=0.5): `!important` in 50% stop was ignored so opacity == 0.5
    const op_mid = css.animation.sampleKeyframeProperty(kf, anim, "opacity", 700.0, .{}).?;
    try testing.expectApproxEqAbs(@as(f32, 0.5), op_mid.number, 0.01);

    // Width interpolated between 0% (100px) and 100% (300px) at t=0.5 -> 200px
    const w_mid = css.animation.sampleKeyframeProperty(kf, anim, "width", 700.0, .{}).?;
    try testing.expectApproxEqAbs(@as(f32, 200.0), w_mid.length_px, 0.01);

    // Color interpolated between #000000 and #ffffff at t=0.5 -> ~(128, 128, 128, 255)
    const c_mid = css.animation.sampleKeyframeProperty(kf, anim, "color", 700.0, .{}).?;
    try testing.expectEqual(@as(u8, 128), c_mid.color.r);
    try testing.expectEqual(@as(u8, 128), c_mid.color.g);
    try testing.expectEqual(@as(u8, 128), c_mid.color.b);

    // Discrete property flips at 50%
    const vis_before = css.animation.sampleKeyframeProperty(kf, anim, "visibility", 600.0, .{}).?;
    try testing.expectEqualStrings("hidden", vis_before.discrete);
    const vis_after = css.animation.sampleKeyframeProperty(kf, anim, "visibility", 800.0, .{}).?;
    try testing.expectEqualStrings("visible", vis_after.discrete);

    // 2nd iteration (alternate): at 1700ms (local 1500ms -> iter 1, t=0.5 reversed -> 0.5),
    // and after end (2500ms, 2 iterations alternate + forwards) -> ends back at 0.0!
    const w_end = css.animation.sampleKeyframeProperty(kf, anim, "width", 2500.0, .{}).?;
    try testing.expectApproxEqAbs(@as(f32, 100.0), w_end.length_px, 0.01);

    // Resolve `transition` shorthand list & sample transition
    const trans = try styles[0].getTransitions(testing.allocator);
    defer testing.allocator.free(trans);
    try testing.expectEqual(@as(usize, 2), trans.len);
    try testing.expectEqualStrings("width", trans[0].property);
    try testing.expectApproxEqAbs(@as(f32, 400.0), trans[0].duration_ms, 0.01);
    try testing.expectApproxEqAbs(@as(f32, 100.0), trans[0].delay_ms, 0.01);
    try testing.expectEqualStrings("opacity", trans[1].property);
    try testing.expectApproxEqAbs(@as(f32, 200.0), trans[1].duration_ms, 0.01);

    const tr_mid = css.animation.sampleTransitionValue("0", "1", trans[1], 100.0, .{}).?;
    try testing.expectApproxEqAbs(@as(f32, 0.5), tr_mid.number, 0.01);

    // Longhand list cycling: 2 names with 1 duration -> both get 500ms & infinite & steps(4, end)
    const ov_anims = try styles[1].getAnimations(testing.allocator);
    defer testing.allocator.free(ov_anims);
    try testing.expectEqual(@as(usize, 2), ov_anims.len);
    try testing.expectEqualStrings("pulse", ov_anims[1].name);
    try testing.expectApproxEqAbs(@as(f32, 500.0), ov_anims[1].duration_ms, 0.01);
    try testing.expectEqual(css.IterationCount.infinite, ov_anims[1].iteration_count);
    try testing.expectApproxEqAbs(@as(f32, 0.5), ov_anims[1].timing_function.sample(0.6), 0.01);
}

test "hostile CSS limits and FailingAllocator OOM sweep across layers, nesting and animation" {
    // Deeply nested rules exceed max_nesting_depth without crashing
    const hostile_nest = ".a { .b { .c { .d { .e { color: red; } } } } }";
    var limited_sheet = try css.parser.parseStylesheet(testing.allocator, hostile_nest, .{ .max_nesting_depth = 2 });
    defer limited_sheet.deinit();

    // Malformed @layer and @keyframes fail closed cleanly
    const hostile_at =
        \\@layer a..b, ;
        \\@layer bad name { .x { color: red; } }
        \\@keyframes none { from { opacity: 0; } }
        \\@keyframes bad-pct { -10% { opacity: 0; } 150% { opacity: 1; } 50% { opacity: 0.5; } }
    ;
    var at_sheet = try css.parser.parseStylesheet(testing.allocator, hostile_at, .{});
    defer at_sheet.deinit();
    try testing.expectEqual(@as(usize, 0), at_sheet.rules.len);
    const bp = at_sheet.findKeyframes("bad-pct", .{}) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 1), bp.stops.len);

    // Full OOM sweep across @layer, @supports selector(), CSS nesting, :has(), and @keyframes
    const full_src =
        \\@layer base, theme;
        \\@keyframes fade { from { opacity: 0; } to { opacity: 1; } }
        \\@layer base {
        \\  @supports selector(:has(> span)) and (display: grid) {
        \\    .card {
        \\      color: red;
        \\      &:has(> span) { color: blue; animation: fade 500ms linear forwards; }
        \\    }
        \\  }
        \\}
        \\@layer theme {
        \\  .card { transition: color 200ms ease; }
        \\}
    ;

    const card_cls = [_][]const u8{"card"};
    const elems = [_]css.Element{
        .{ .tag = "div", .classes = &card_cls },
        .{ .tag = "span", .parent = 0 },
    };

    var fail_idx: usize = 0;
    while (fail_idx < 512) : (fail_idx += 1) {
        var fa = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = fail_idx });
        const alloc = fa.allocator();

        var sheet = css.parser.parseStylesheet(alloc, full_src, .{}) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        defer sheet.deinit();

        const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};
        const styles = css.cascade.computeStylesForTree(alloc, &elems, &sources, &.{}, .{}, .{}) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        defer {
            for (styles) |*s| s.deinit();
            alloc.free(styles);
        }

        const anims = styles[0].getAnimations(alloc) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        defer alloc.free(anims);

        const trans = styles[0].getTransitions(alloc) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        defer alloc.free(trans);

        try testing.expectEqualStrings("blue", styles[0].get("color").?);
        try testing.expectEqual(@as(usize, 1), anims.len);
        try testing.expectEqual(@as(usize, 1), trans.len);
        break;
    }
    try testing.expect(fail_idx < 512);
}

test "a style sheet that only names layers sets their order for the others" {
    const elems = [_]css.Element{.{ .tag = "div" }};
    var order = try css.parser.parseStylesheet(testing.allocator, "@layer late, early;", .{});
    defer order.deinit();
    var rules = try css.parser.parseStylesheet(testing.allocator, "@layer early { div { width: 1px } } @layer late { div { width: 2px } }", .{});
    defer rules.deinit();
    var ordered = try css.cascade.computeElementStyle(testing.allocator, &elems, 0, &.{ .{ .sheet = &order }, .{ .sheet = &rules } }, null, null, .{}, .{});
    defer ordered.deinit();
    try testing.expectEqualStrings("1px", ordered.get("width").?);
    var alone = try css.cascade.computeElementStyle(testing.allocator, &elems, 0, &.{.{ .sheet = &rules }}, null, null, .{}, .{});
    defer alone.deinit();
    try testing.expectEqualStrings("2px", alone.get("width").?);
}

test "a style sheet can be put into layers as a whole" {
    const elems = [_]css.Element{.{ .tag = "div" }};
    const text = "div { width: 1px; height: 1px !important }";
    // What is in no layer wins, but for what is important, where the first layer does.
    for ([_]struct { ?[]const u8, []const u8, []const u8 }{
        .{ null, "1px", "2px" },
        .{ "a", "3px", "2px" },
        .{ "", "3px", "2px" },
        .{ "a,b.c", "3px", "2px" },
        .{ "z,a", "3px", "1px" },
    }) |case| {
        var cache: css.StyleCache = .init(testing.allocator);
        defer cache.deinit();
        var total: usize = 0;
        const imported = (try cache.acquireImport(text, case[0], .{}, &total)).?;
        defer cache.release(imported);
        // The same text in other layers is another style sheet.
        const other = (try cache.acquireImport(text, "other", .{}, &total)).?;
        defer cache.release(other);
        try testing.expect(other != imported);
        var own = try css.parser.parseStylesheet(testing.allocator, "@layer z { div { width: 2px; height: 2px !important } } div { width: 3px; height: 3px !important }", .{});
        defer own.deinit();
        var style = try css.cascade.computeElementStyle(testing.allocator, &elems, 0, &.{ .{ .sheet = &own }, .{ .sheet = &imported.sheet } }, null, null, .{}, .{});
        defer style.deinit();
        try testing.expectEqualStrings(case[1], style.get("width").?);
        try testing.expectEqualStrings(case[2], style.get("height").?);
    }
}

test "only what is before the first other rule is an import" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, []const u8 }{
        .{ "@import 'a'; @import url(b) screen, print; @import 'c' layer; @import 'd' layer(x.y) supports(display: grid);", "import:a import:b import:c import:d" },
        .{ "@charset 'x'; @layer p, q; @import 'a'; @layer r; @import 'b'; @layer s;", "layer_statement: import:a layer_statement: import:b" },
        .{ "@import 'a'; @layer x { } @import 'b';", "import:a" },
        .{ "@import 'a'; b { } @import 'b';", "import:a" },
        .{ "@import 'a'; @media all { } @import 'b';", "import:a" },
        .{ "@import 'a'; @unknown x; @import 'b';", "import:a import:b" },
        .{ "@layer a;", "" },
        .{ "@import", "" },
        .{ "", "" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var out: std.ArrayList(u8) = .empty;
        for (try css.rules.parseImports(arena.allocator(), case[0])) |rule| {
            try out.print(arena.allocator(), "{s}{s}:{s}", .{ if (out.items.len > 0) " " else "", @tagName(rule.head.kind), if (rule.head.kind == .import) rule.head.text else "" });
        }
        try testing.expectEqualStrings(case[1], out.items);
    }
}

test "a shadow tree styles its host under the rules of the page, and as its state says" {
    const Case = struct { classes: []const []const u8, is_focused: bool = false, page: []const u8 = "", shadow: []const u8, host: []const u8, inside: []const u8 };
    for ([_]Case{
        .{ .classes = &.{}, .shadow = ":host { color: red }", .host = "red", .inside = "" },
        .{ .classes = &.{"on"}, .shadow = ":host(.on) { color: red } :host(.on) p { color: blue }", .host = "red", .inside = "blue" },
        .{ .classes = &.{}, .shadow = ":host(.on) { color: red } :host(.on) p { color: blue }", .host = "", .inside = "" },
        .{ .classes = &.{}, .shadow = ":host(:not(.on, :focus-within)) p { color: blue }", .host = "", .inside = "blue" },
        .{ .classes = &.{}, .is_focused = true, .shadow = ":host(:not(.on, :focus-within)) p { color: blue }", .host = "", .inside = "" },
        // The page wins, but for what is important.
        .{ .classes = &.{}, .page = "* { color: green }", .shadow = ":host(x-a) { color: red }", .host = "green", .inside = "" },
        .{ .classes = &.{}, .page = "* { color: green !important }", .shadow = ":host { color: red !important }", .host = "red", .inside = "" },
        // No other selector reaches the host, and a page has none.
        .{ .classes = &.{"on"}, .shadow = "x-a, .on, *, :root { color: red }", .host = "", .inside = "red" },
        .{ .classes = &.{}, .page = ":host, :host(x-a) { color: green }", .shadow = "", .host = "", .inside = "" },
    }) |case| {
        errdefer std.debug.print("page: {s}\nshadow: {s}\n", .{ case.page, case.shadow });
        const a = testing.allocator;
        const elems = [_]css.Element{
            .{ .tag = "x-a", .classes = case.classes, .state = .{ .focus_within = case.is_focused } },
            .{ .tag = "p", .shadow_host = 0 },
        };
        var page_sheet = try css.parser.parseStylesheet(a, case.page, .{});
        defer page_sheet.deinit();
        var shadow_sheet = try css.parser.parseStylesheet(a, case.shadow, .{});
        defer shadow_sheet.deinit();
        var page = try css.cascade.Cascade.init(a, &.{.{ .sheet = &page_sheet }}, .{}, .{});
        defer page.deinit();
        var shadow = try css.cascade.Cascade.init(a, &.{.{ .sheet = &shadow_sheet }}, .{}, .{});
        defer shadow.deinit();

        var of_page: std.ArrayList(css.cascade.Match) = .empty;
        defer of_page.deinit(a);
        var of_shadow: std.ArrayList(css.cascade.Match) = .empty;
        defer of_shadow.deinit(a);
        try page.match(a, &of_page, &elems, 0, null, null, &.{});
        try shadow.matchHost(a, &of_shadow, &elems, 0, null, &.{});
        var host = try css.cascade.computeStyle(a, &page, of_page.items, .{ .host = .{ .cascade = &shadow, .matches = of_shadow.items } }, null, .of(&elems, 0));
        defer host.deinit();
        try testing.expectEqualStrings(case.host, host.get("color") orelse "");

        try shadow.match(a, &of_shadow, &elems, 1, null, null, &.{});
        var inside = try css.cascade.computeStyle(a, &shadow, of_shadow.items, .{}, null, .of(&elems, 1));
        defer inside.deinit();
        try testing.expectEqualStrings(case.inside, inside.get("color") orelse "");
    }
}
