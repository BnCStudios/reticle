const std = @import("std");
const css = @import("css_v2");

fn expectRgbApprox(actual: css.Color, expected: css.Color, tol: u8) !void {
    const dr = if (actual.r >= expected.r) actual.r - expected.r else expected.r - actual.r;
    const dg = if (actual.g >= expected.g) actual.g - expected.g else expected.g - actual.g;
    const db = if (actual.b >= expected.b) actual.b - expected.b else expected.b - actual.b;
    const da = if (actual.a >= expected.a) actual.a - expected.a else expected.a - actual.a;
    try std.testing.expect(dr <= tol);
    try std.testing.expect(dg <= tol);
    try std.testing.expect(db <= tol);
    try std.testing.expect(da <= tol);
}

test "container shorthand and properties" {
    const alloc = std.testing.allocator;

    try std.testing.expectEqual(css.ContainerType.normal, css.parseContainerType("normal").?);
    try std.testing.expectEqual(css.ContainerType.size, css.parseContainerType("size").?);
    try std.testing.expectEqual(css.ContainerType.inline_size, css.parseContainerType("inline-size").?);
    try std.testing.expect(css.parseContainerType("block-size") == null);

    const exp1 = (try css.values.expandShorthand(alloc, "container", "card / inline-size")).?;
    defer alloc.free(exp1);
    try std.testing.expectEqual(@as(usize, 2), exp1.len);
    try std.testing.expectEqualStrings("container-name", exp1[0].property);
    try std.testing.expectEqualStrings("card", exp1[0].value);
    try std.testing.expectEqualStrings("container-type", exp1[1].property);
    try std.testing.expectEqualStrings("inline-size", exp1[1].value);

    const exp2 = (try css.values.expandShorthand(alloc, "container", "sidebar layout / size")).?;
    defer alloc.free(exp2);
    try std.testing.expectEqualStrings("sidebar layout", exp2[0].value);
    try std.testing.expectEqualStrings("size", exp2[1].value);

    const exp3 = (try css.values.expandShorthand(alloc, "container", "panel")).?;
    defer alloc.free(exp3);
    try std.testing.expectEqualStrings("panel", exp3[0].value);
    try std.testing.expectEqualStrings("normal", exp3[1].value);

    try std.testing.expect((try css.values.expandShorthand(alloc, "container", "card / bogus")) == null);
    try std.testing.expect((try css.values.expandShorthand(alloc, "container", "not / inline-size")) == null);
    try std.testing.expect((try css.values.expandShorthand(alloc, "container", "card / inline-size / size")) == null);
}

test "@container parsing, axis gating, named lookup, and cascade" {
    const alloc = std.testing.allocator;
    const css_text =
        \\.box { container: card layout / inline-size; color: black; }
        \\@container (width >= 400px) {
        \\  .item { color: green; }
        \\}
        \\@container card (300px <= inline-size <= 700px) {
        \\  .item { background-color: blue; }
        \\}
        \\@container (height >= 200px) {
        \\  .item { border-color: red; }
        \\}
        \\@container not (height >= 200px) {
        \\  .item { outline-color: purple; }
        \\}
        \\@container outer (aspect-ratio >= 16/9) and (orientation: landscape) {
        \\  .item { color: orange; }
        \\}
    ;

    var sheet = try css.parser.parseStylesheet(alloc, css_text, .{});
    defer sheet.deinit();
    try std.testing.expectEqual(@as(usize, 6), sheet.rules.len);

    const elems = [_]css.Element{
        .{ .tag = "div", .classes = &.{"box"} },
        .{ .tag = "div", .classes = &.{"item"}, .parent = 0 },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    // Container shorthand expanded on .box
    var box_style = try css.cascade.computeElementStyle(alloc, &elems, 0, &sources, null, null, .{}, .{});
    defer box_style.deinit();
    try std.testing.expectEqualStrings("card layout", box_style.get("container-name").?);
    try std.testing.expectEqualStrings("inline-size", box_style.get("container-type").?);

    // Inline-size container: width/inline-size match; height & not(height) are unknown -> do not match.
    const inline_stack = [_]css.ContainerContext{
        .{ .name = "card layout", .container_type = .inline_size, .inline_size = 500.0, .block_size = 400.0 },
        .{ .name = "outer", .container_type = .size, .inline_size = 1600.0, .block_size = 900.0 },
    };
    var item_style = try css.cascade.computeElementStyleWithContainers(
        alloc,
        &elems,
        1,
        &sources,
        null,
        &box_style,
        .{},
        &inline_stack,
        .{},
    );
    defer item_style.deinit();
    try std.testing.expectEqualStrings("orange", item_style.get("color").?);
    try std.testing.expectEqualStrings("blue", item_style.get("background-color").?);
    try std.testing.expect(item_style.get("border-color") == null);
    try std.testing.expect(item_style.get("outline-color") == null);

    // Full size container: height matches as well.
    const size_stack = [_]css.ContainerContext{
        .{ .name = "card", .container_type = .size, .inline_size = 500.0, .block_size = 250.0 },
    };
    var item_size = try css.cascade.computeElementStyleWithContainers(
        alloc,
        &elems,
        1,
        &sources,
        null,
        &box_style,
        .{},
        &size_stack,
        .{},
    );
    defer item_size.deinit();
    try std.testing.expectEqualStrings("green", item_size.get("color").?);
    try std.testing.expectEqualStrings("blue", item_size.get("background-color").?);
    try std.testing.expectEqualStrings("red", item_size.get("border-color").?);

    // Normal container never establishes a size query container.
    const normal_stack = [_]css.ContainerContext{
        .{ .name = "card", .container_type = .normal, .inline_size = 500.0, .block_size = 250.0 },
    };
    var item_normal = try css.cascade.computeElementStyleWithContainers(
        alloc,
        &elems,
        1,
        &sources,
        null,
        null,
        .{},
        &normal_stack,
        .{},
    );
    defer item_normal.deinit();
    try std.testing.expect(item_normal.get("color") == null);
    try std.testing.expect(item_normal.get("background-color") == null);
}

test "CSS Color 4 spaces: oklch, oklab, lab, lch, hwb, modern rgb/hsl with none" {
    // Space-separated rgb/hsl with `/ alpha` and `none`
    const rgb_mod = css.parseColor("rgb(255 128 0 / 50%)").?.rgba;
    try expectRgbApprox(rgb_mod, .{ .r = 255, .g = 128, .b = 0, .a = 128 }, 1);

    const rgb_none = css.parseColor("rgb(none 128 64 / none)").?.rgba;
    try std.testing.expect(rgb_none.eql(.{ .r = 0, .g = 128, .b = 64, .a = 0 }));

    const hsl_turn = css.parseColor("hsl(0.5turn 100% 50% / 0.5)").?.rgba;
    try expectRgbApprox(hsl_turn, .{ .r = 0, .g = 255, .b = 255, .a = 128 }, 1);

    // HWB
    const hwb_red = css.parseColor("hwb(0 0% 0%)").?.rgba;
    try expectRgbApprox(hwb_red, .{ .r = 255, .g = 0, .b = 0, .a = 255 }, 1);
    const hwb_gray = css.parseColor("hwb(120 60% 60% / 50%)").?.rgba;
    try expectRgbApprox(hwb_gray, .{ .r = 128, .g = 128, .b = 128, .a = 128 }, 1);

    // OKLab & OKLCH
    try expectRgbApprox(css.parseColor("oklab(0 0 0)").?.rgba, .{ .r = 0, .g = 0, .b = 0, .a = 255 }, 1);
    try expectRgbApprox(css.parseColor("oklab(1 0 0)").?.rgba, .{ .r = 255, .g = 255, .b = 255, .a = 255 }, 1);
    try expectRgbApprox(css.parseColor("oklab(62.796% 0.22486 0.12585)").?.rgba, .{ .r = 255, .g = 0, .b = 0, .a = 255 }, 2);

    try expectRgbApprox(css.parseColor("oklch(0 0 0)").?.rgba, .{ .r = 0, .g = 0, .b = 0, .a = 255 }, 1);
    try expectRgbApprox(css.parseColor("oklch(1 0 0)").?.rgba, .{ .r = 255, .g = 255, .b = 255, .a = 255 }, 1);
    try expectRgbApprox(css.parseColor("oklch(0.62796 0.25768 29.234 / 0.5)").?.rgba, .{ .r = 255, .g = 0, .b = 0, .a = 128 }, 2);

    // CIE Lab & LCH
    try expectRgbApprox(css.parseColor("lab(0 0 0)").?.rgba, .{ .r = 0, .g = 0, .b = 0, .a = 255 }, 1);
    try expectRgbApprox(css.parseColor("lab(100 0 0)").?.rgba, .{ .r = 255, .g = 255, .b = 255, .a = 255 }, 1);
    try expectRgbApprox(css.parseColor("lab(54.29 80.81 69.89)").?.rgba, .{ .r = 255, .g = 0, .b = 0, .a = 255 }, 2);

    try expectRgbApprox(css.parseColor("lch(54.29 106.84 40.85deg)").?.rgba, .{ .r = 255, .g = 0, .b = 0, .a = 255 }, 2);
}

test "color-mix() across color spaces and light-dark() scheme resolution" {
    const alloc = std.testing.allocator;

    // 50/50 sRGB red + blue = purple (128, 0, 128)
    const mix_srgb = css.parseColor("color-mix(in srgb, red 50%, blue)").?.rgba;
    try expectRgbApprox(mix_srgb, .{ .r = 128, .g = 0, .b = 128, .a = 255 }, 1);

    // Sub-100% total scales alpha: 20% + 20% => 50/50 mix with alpha_mult = 0.4 (102)
    const mix_alpha = css.parseColor("color-mix(in srgb, red 20%, blue 20%)").?.rgba;
    try expectRgbApprox(mix_alpha, .{ .r = 128, .g = 0, .b = 128, .a = 102 }, 2);

    // srgb-linear, oklch, oklab, lab, lch, hsl, hwb all produce valid distinct results
    const mix_lin = css.parseColor("color-mix(in srgb-linear, white 50%, black)").?.rgba;
    // Linear 0.5 encodes to sRGB ~188
    try expectRgbApprox(mix_lin, .{ .r = 188, .g = 188, .b = 188, .a = 255 }, 2);

    const mix_oklch_short = css.parseColor("color-mix(in oklch shorter hue, red, blue)").?.rgba;
    const mix_oklch_long = css.parseColor("color-mix(in oklch longer hue, red, blue)").?.rgba;
    try std.testing.expect(!mix_oklch_short.eql(mix_oklch_long));

    try std.testing.expect(css.parseColor("color-mix(in oklab, white 30%, black)") != null);
    try std.testing.expect(css.parseColor("color-mix(in lab, red 50%, yellow)") != null);
    try std.testing.expect(css.parseColor("color-mix(in lch increasing hue, red, blue)") != null);
    try std.testing.expect(css.parseColor("color-mix(in hsl decreasing hue, red, lime)") != null);
    try std.testing.expect(css.parseColor("color-mix(in hwb, red 50%, white)") != null);

    // light-dark() with cascade MediaContext color_scheme
    const css_text =
        \\.surface {
        \\  color: light-dark(#111111, #eeeeee);
        \\  background-color: color-mix(in srgb, light-dark(white, black) 50%, blue);
        \\}
    ;
    var sheet = try css.parser.parseStylesheet(alloc, css_text, .{});
    defer sheet.deinit();
    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"surface"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var light_style = try css.cascade.computeElementStyle(alloc, &elems, 0, &sources, null, null, .{ .color_scheme = .light }, .{});
    defer light_style.deinit();
    try std.testing.expect(light_style.getColor("color").?.rgba.eql(.{ .r = 0x11, .g = 0x11, .b = 0x11, .a = 255 }));
    try expectRgbApprox(light_style.getColor("background-color").?.rgba, .{ .r = 128, .g = 128, .b = 255, .a = 255 }, 1);
    try std.testing.expect(light_style.getColorForScheme("color", .dark).?.rgba.eql(.{ .r = 0xee, .g = 0xee, .b = 0xee, .a = 255 }));

    var dark_style = try css.cascade.computeElementStyle(alloc, &elems, 0, &sources, null, null, .{ .color_scheme = .dark }, .{});
    defer dark_style.deinit();
    try std.testing.expect(dark_style.getColor("color").?.rgba.eql(.{ .r = 0xee, .g = 0xee, .b = 0xee, .a = 255 }));
    try expectRgbApprox(dark_style.getColor("background-color").?.rgba, .{ .r = 0, .g = 0, .b = 128, .a = 255 }, 1);
}

test "@scope donut scoping, :scope pseudo-class, proximity precedence, and Selectors L4" {
    const alloc = std.testing.allocator;
    const css_text =
        \\@scope (.card) to (.nested) {
        \\  :scope { border-color: navy; }
        \\  p { color: teal; }
        \\  :is(h1, h2) { font-weight: bold; }
        \\  :where(h1) { font-style: italic; }
        \\}
        \\@scope (.outer-theme) {
        \\  a { color: crimson; }
        \\}
        \\@scope (.inner-theme) {
        \\  a { color: forestgreen; }
        \\}
        \\a { color: gray; }
    ;

    var sheet = try css.parser.parseStylesheet(alloc, css_text, .{});
    defer sheet.deinit();

    // Tree:
    // 0: div.outer-theme
    // 1:   div.card (parent 0)
    // 2:     p (parent 1) -> inside .card scope
    // 3:     div.nested (parent 1) -> scope limit boundary (excluded)
    // 4:       p (parent 3) -> excluded by .nested limit
    // 5:     div.inner-theme (parent 1)
    // 6:       a (parent 5) -> in both .outer-theme (prox 3) and .inner-theme (prox 1)
    const elems = [_]css.Element{
        .{ .tag = "div", .classes = &.{"outer-theme"} },
        .{ .tag = "div", .classes = &.{"card"}, .parent = 0 },
        .{ .tag = "p", .parent = 1 },
        .{ .tag = "div", .classes = &.{"nested"}, .parent = 1 },
        .{ .tag = "p", .parent = 3 },
        .{ .tag = "div", .classes = &.{"inner-theme"}, .parent = 1 },
        .{ .tag = "a", .parent = 5 },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    // .card matches :scope
    var card_style = try css.cascade.computeElementStyle(alloc, &elems, 1, &sources, null, null, .{}, .{});
    defer card_style.deinit();
    try std.testing.expectEqualStrings("navy", card_style.get("border-color").?);

    // Direct p inside .card matches scope
    var p_in = try css.cascade.computeElementStyle(alloc, &elems, 2, &sources, null, null, .{}, .{});
    defer p_in.deinit();
    try std.testing.expectEqualStrings("teal", p_in.get("color").?);

    // p inside .nested is excluded by donut limit
    var p_out = try css.cascade.computeElementStyle(alloc, &elems, 4, &sources, null, null, .{}, .{});
    defer p_out.deinit();
    try std.testing.expect(p_out.get("color") == null);

    // Link inside .inner-theme: .inner-theme (prox 1) beats .outer-theme (prox 3) and unscoped `a`
    // even though `a { color: gray; }` appears LATER in source order!
    var link_style = try css.cascade.computeElementStyle(alloc, &elems, 6, &sources, null, null, .{}, .{});
    defer link_style.deinit();
    try std.testing.expectEqualStrings("forestgreen", link_style.get("color").?);
}

test "@supports recognizes container queries, Color 4, and :scope" {
    try std.testing.expect(css.evalSupportsCondition("(container-type: inline-size)"));
    try std.testing.expect(css.evalSupportsCondition("(container: card / size)"));
    try std.testing.expect(!css.evalSupportsCondition("(container-type: bogus)"));
    try std.testing.expect(css.evalSupportsCondition("(color: oklch(0.6 0.15 240))"));
    try std.testing.expect(css.evalSupportsCondition("(color: color-mix(in oklch, red 50%, blue))"));
    try std.testing.expect(css.evalSupportsCondition("(color: light-dark(black, white))"));
    try std.testing.expect(css.evalSupportsCondition("selector(:scope)"));
    try std.testing.expect(css.evalSupportsCondition("selector(:nth-child(2n of .item))"));
}

test "hostile CSS, deep nesting budgets, and malformed color edge cases" {
    const alloc = std.testing.allocator;

    // Malformed colors fail closed cleanly
    try std.testing.expect(css.parseColor("oklch(NaN 0 0)") == null);
    try std.testing.expect(css.parseColor("oklab(0.5 inf 0)") == null);
    try std.testing.expect(css.parseColor("rgb(1 2 3 4 5)") == null);
    try std.testing.expect(css.parseColor("color-mix(in bogus, red, blue)") == null);
    try std.testing.expect(css.parseColor("color-mix(in srgb, red 0%, blue 0%)") == null);
    try std.testing.expect(css.parseColor("color-mix(in srgb, red -10%, blue 50%)") == null);
    try std.testing.expect(css.parseColor("light-dark(red)") == null);
    try std.testing.expect(css.parseColor("light-dark(red, blue, green)") == null);
    try std.testing.expect(css.parseColor("oklch(0.5 0.1 120") == null);

    // Color nesting depth overflow returns null
    const deep_mix =
        "color-mix(in srgb, color-mix(in srgb, color-mix(in srgb, color-mix(in srgb, " ++
        "color-mix(in srgb, color-mix(in srgb, color-mix(in srgb, color-mix(in srgb, " ++
        "color-mix(in srgb, red, blue), blue), blue), blue), blue), blue), blue), blue), blue)";
    try std.testing.expect(css.parseColor(deep_mix) == null);

    // Deep @container and @scope nesting exceeds limits gracefully without panic
    const hostile_css =
        \\@container (width > 1px) {
        \\  @container (width > 2px) {
        \\    @container (width > 3px) {
        \\      .too-deep { color: red; }
        \\    }
        \\  }
        \\}
        \\@scope (.a) {
        \\  @scope (.b) {
        \\    @scope (.c) {
        \\      .scope-deep { color: blue; }
        \\    }
        \\  }
        \\}
        \\@scope (.unclosed to (.x) { .bad { color: green; } }
        \\@scope (.ok) invalid { .bad2 { color: yellow; } }
        \\.survivor { color: black; }
    ;
    var sheet = try css.parser.parseStylesheet(alloc, hostile_css, .{
        .max_container_depth = 2,
        .max_scope_depth = 2,
    });
    defer sheet.deinit();

    var found_survivor = false;
    for (sheet.rules) |r| {
        for (r.selectors) |s| {
            if (std.mem.eql(u8, s, ".survivor")) found_survivor = true;
            try std.testing.expect(!std.mem.eql(u8, s, ".too-deep"));
            try std.testing.expect(!std.mem.eql(u8, s, ".scope-deep"));
        }
    }
    try std.testing.expect(found_survivor);
}

fn oomPipeline(alloc: std.mem.Allocator) !void {
    const css_text =
        \\.card { container: card / inline-size; }
        \\@container card (width >= 320px) {
        \\  @scope (.card) to (.slot) {
        \\    :scope > :is(.title, .sub):nth-child(1 of .title) {
        \\      color: color-mix(in oklch, light-dark(#111, #eee) 60%, oklch(0.65 0.18 240));
        \\    }
        \\  }
        \\}
    ;
    var sheet = try css.parser.parseStylesheet(alloc, css_text, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{
        .{ .tag = "div", .classes = &.{"card"} },
        .{ .tag = "h2", .classes = &.{"title"}, .parent = 0 },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};
    const containers = [_]css.ContainerContext{
        .{ .name = "card", .container_type = .inline_size, .inline_size = 480.0, .block_size = 300.0 },
    };

    var style = try css.cascade.computeElementStyleWithContainers(
        alloc,
        &elems,
        1,
        &sources,
        null,
        null,
        .{ .color_scheme = .dark },
        &containers,
        .{},
    );
    defer style.deinit();
    const resolved = style.getColor("color") orelse return error.MissingColor;
    try std.testing.expect(resolved == .rgba);
}

test "OOM sweep across @container, @scope, Color 4, and Selectors L4" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomPipeline, .{});
}
