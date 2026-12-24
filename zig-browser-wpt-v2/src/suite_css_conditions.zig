const std = @import("std");
const css = @import("css_v2");
const runner = @import("runner.zig");

const expectStr = runner.expectStr;
const expectEq = runner.expectEq;
const expect = runner.expect;

pub fn testMediaQueriesViewportAndColorScheme(allocator: std.mem.Allocator) !void {
    const src =
        \\.box { width: 100px; color: black; }
        \\@media screen and (min-width: 768px) { .box { width: 320px; } }
        \\@media (prefers-color-scheme: dark) { .box { color: white; } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const classes = [_][]const u8{"box"};
    const elems = [_]css.Element{.{ .tag = "div", .classes = &classes }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var mobile_light = try css.cascade.computeElementStyle(
        allocator,
        &elems,
        0,
        &sources,
        null,
        null,
        .{ .viewport_width = 375, .viewport_height = 667, .color_scheme = .light },
        .{},
    );
    defer mobile_light.deinit();
    try expectStr("100px", mobile_light.get("width") orelse return error.MissingWidth);
    try expectStr("black", mobile_light.get("color") orelse return error.MissingColor);

    var desktop_dark = try css.cascade.computeElementStyle(
        allocator,
        &elems,
        0,
        &sources,
        null,
        null,
        .{ .viewport_width = 1280, .viewport_height = 800, .color_scheme = .dark },
        .{},
    );
    defer desktop_dark.deinit();
    try expectStr("320px", desktop_dark.get("width") orelse return error.MissingWidth);
    try expectStr("white", desktop_dark.get("color") orelse return error.MissingColor);
}

pub fn testAtSupportsRule(allocator: std.mem.Allocator) !void {
    const src =
        \\@supports (display: grid) { .supported { display: grid; } }
        \\@supports (display: bogus-layout) { .unsupported { display: block; } }
        \\@supports not (display: grid) { .negated { display: block; } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    // Only the rule under the true condition may survive.
    try expectEq(usize, 1, sheet.rules.len);
    try expectStr(".supported", sheet.rules[0].selectors[0]);
}

pub fn testAtSupportsCombinatorsAndMedia(allocator: std.mem.Allocator) !void {
    const src =
        \\@supports (display: grid) { .g { display: grid; } }
        \\@supports (display: bogus-layout) { .skip1 { display: block; } }
        \\@supports not (display: bogus-layout) { .ok-not { color: green; } }
        \\@supports (display: flex) and (color: #112233) { .ok-and { display: flex; } }
        \\@supports (display: bogus) or (width: calc(100px + 20px)) { .ok-or { width: calc(100px + 20px); } }
        \\@supports (display: grid) and (display: flex) or (color: red) { .skip-mixed { color: orange; } }
        \\@supports (--theme-gap: 8px) { .ok-var { gap: 8px; } }
        \\@media (min-width: 800px) { @supports (display: grid) { .media-supports { display: grid; } } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    try expectEq(usize, 6, sheet.rules.len);
    try expectStr(".g", sheet.rules[0].selectors[0]);
    try expectStr(".ok-not", sheet.rules[1].selectors[0]);
    try expectStr(".ok-and", sheet.rules[2].selectors[0]);
    try expectStr(".ok-or", sheet.rules[3].selectors[0]);
    try expectStr(".ok-var", sheet.rules[4].selectors[0]);
    try expectStr(".media-supports", sheet.rules[5].selectors[0]);
    try expect(sheet.rules[5].matchesMedia(.{ .viewport_width = 1000 }));
    try expect(!sheet.rules[5].matchesMedia(.{ .viewport_width = 500 }));
}

pub fn testMediaRangeSyntaxSingleAndDouble(allocator: std.mem.Allocator) !void {
    const src =
        \\.box { display: block; color: black; margin-top: 0px; }
        \\@media (width >= 768px) { .box { display: flex; } }
        \\@media (400px <= width <= 1024px) { .box { color: blue; } }
        \\@media (min-height: 600px) and (max-height: 900px) { .box { margin-top: 12px; } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"box"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var mid = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 800,
        .viewport_height = 750,
    }, .{});
    defer mid.deinit();
    try expectStr("flex", mid.get("display") orelse return error.MissingDisplay);
    try expectStr("blue", mid.get("color") orelse return error.MissingColor);
    try expectStr("12px", mid.get("margin-top") orelse return error.MissingMarginTop);

    var wide = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 1280,
        .viewport_height = 950,
    }, .{});
    defer wide.deinit();
    try expectStr("flex", wide.get("display") orelse return error.MissingDisplay);
    try expectStr("black", wide.get("color") orelse return error.MissingColor);
    try expectStr("0px", wide.get("margin-top") orelse return error.MissingMarginTop);
}

pub fn testMediaPrefersColorSchemeAndReducedMotion(allocator: std.mem.Allocator) !void {
    const src =
        \\.card { background-color: white; animation: spin 1s; transition: none; }
        \\@media (prefers-color-scheme: dark) { .card { background-color: #111111; } }
        \\@media (prefers-reduced-motion: reduce) { .card { animation: none; } }
        \\@media not (prefers-reduced-motion: reduce) { .card { transition: opacity 0.2s; } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"card"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var dark_reduced = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{
        .color_scheme = .dark,
        .reduced_motion = .reduce,
    }, .{});
    defer dark_reduced.deinit();
    try expectStr("#111111", dark_reduced.get("background-color") orelse return error.MissingBg);
    try expectStr("none", dark_reduced.get("animation") orelse return error.MissingAnimation);
    try expectStr("none", dark_reduced.get("transition") orelse return error.MissingTransition);

    var light_normal = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{
        .color_scheme = .light,
        .reduced_motion = .no_preference,
    }, .{});
    defer light_normal.deinit();
    try expectStr("white", light_normal.get("background-color") orelse return error.MissingBg);
    try expectStr("spin 1s", light_normal.get("animation") orelse return error.MissingAnimation);
    try expectStr("opacity 0.2s", light_normal.get("transition") orelse return error.MissingTransition);
}

pub fn testMediaOrientationAndBooleanCombinators(allocator: std.mem.Allocator) !void {
    const src =
        \\.view { padding-top: 8px; border-color: gray; max-width: 800px; }
        \\@media (orientation: portrait) { .view { padding-top: 4px; } }
        \\@media (width < 500px), (orientation: landscape) { .view { border-color: gold; } }
        \\@media ((width > 1200px) or (height >= 1000px)) { .view { max-width: 1400px; } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"view"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    // Portrait tall tablet (800x1024)
    var portrait = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 800,
        .viewport_height = 1024,
    }, .{});
    defer portrait.deinit();
    try expectStr("4px", portrait.get("padding-top") orelse return error.MissingPadding);
    try expectStr("gray", portrait.get("border-color") orelse return error.MissingBorder);
    try expectStr("1400px", portrait.get("max-width") orelse return error.MissingMaxWidth);

    // Landscape desktop (1280x720)
    var landscape = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 1280,
        .viewport_height = 720,
    }, .{});
    defer landscape.deinit();
    try expectStr("8px", landscape.get("padding-top") orelse return error.MissingPadding);
    try expectStr("gold", landscape.get("border-color") orelse return error.MissingBorder);
    try expectStr("1400px", landscape.get("max-width") orelse return error.MissingMaxWidth);
}

pub fn testMediaMalformedFailClosed(allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const bad_queries = [_][]const u8{
        "(400px <= width >= 1024px)",
        "(width == 800px)",
        "(width >= NaNpx)",
        "(unknown-feature: 10px)",
        "bogus and (width >= 100px)",
        "(width >= 100px",
        "()",
        "not",
        "(width >= 100px) and",
        "((((((((((((((((((width >= 1px))))))))))))))))))",
    };
    const ctx = css.MediaContext{ .viewport_width = 800, .viewport_height = 600 };
    for (bad_queries) |q| {
        const mq = try css.parser.parseMediaQuery(aa, q);
        try expect(!mq.matches(ctx));
    }
}

pub fn testMediaKleeneRangeAndUnknownLogic(allocator: std.mem.Allocator) !void {
    const src =
        \\@media (400px <= width <= 800px) { .range { width: 500px; } }
        \\@media not ((unknown-feature: 1) or (min-width: 1200px)) { .kleene-not { color: red; } }
        \\@media (unknown-feature: 1) or (min-width: 600px) { .kleene-or { color: green; } }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const cls_range = [_][]const u8{"range"};
    const cls_not = [_][]const u8{"kleene-not"};
    const cls_or = [_][]const u8{"kleene-or"};
    const elems = [_]css.Element{
        .{ .tag = "div", .classes = &cls_range },
        .{ .tag = "div", .classes = &cls_not },
        .{ .tag = "div", .classes = &cls_or },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    // Range syntax matches at 600px, fails at 900px.
    var st_mid = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{ .viewport_width = 600 }, .{});
    defer st_mid.deinit();
    try expectStr("500px", st_mid.get("width") orelse return error.MissingRangeWidth);

    var st_wide = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{ .viewport_width = 900 }, .{});
    defer st_wide.deinit();
    try expect(st_wide.get("width") == null);

    // Kleene 3-valued logic: not(unknown or false) == not(unknown) == unknown -> does not match.
    var st_not = try css.cascade.computeElementStyle(allocator, &elems, 1, &sources, null, null, .{ .viewport_width = 600 }, .{});
    defer st_not.deinit();
    try expect(st_not.get("color") == null);

    // Kleene 3-valued logic: unknown or true == true -> matches.
    var st_or = try css.cascade.computeElementStyle(allocator, &elems, 2, &sources, null, null, .{ .viewport_width = 600 }, .{});
    defer st_or.deinit();
    try expectStr("green", st_or.get("color") orelse return error.MissingKleeneOr);
}
