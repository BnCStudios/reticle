const std = @import("std");
const css = @import("css_v2");

const testing = std.testing;

test "media queries: viewport width and prefers-color-scheme toggling" {
    const src =
        \\body { color: black; background-color: white; }
        \\@media (max-width: 640px) { body { font-size: 14px; } }
        \\@media (min-width: 641px) { body { font-size: 18px; } }
        \\@media (prefers-color-scheme: dark) { body { color: white; background-color: #111; } }
        \\@media screen and (min-width: 800px) and (prefers-color-scheme: dark) { body { line-height: 1.6; } }
    ;
    var sheet = try css.parser.parseStylesheet(testing.allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "body" }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet, .origin = .author }};

    var mobile_light = try css.cascade.computeElementStyle(testing.allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 390,
        .color_scheme = .light,
    }, .{});
    defer mobile_light.deinit();
    try testing.expectEqualStrings("14px", mobile_light.get("font-size").?);
    try testing.expectEqualStrings("black", mobile_light.get("color").?);
    try testing.expect(mobile_light.get("line-height") == null);

    var desktop_dark = try css.cascade.computeElementStyle(testing.allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 1440,
        .color_scheme = .dark,
    }, .{});
    defer desktop_dark.deinit();
    try testing.expectEqualStrings("18px", desktop_dark.get("font-size").?);
    try testing.expectEqualStrings("white", desktop_dark.get("color").?);
    try testing.expectEqualStrings("1.6", desktop_dark.get("line-height").?);
}

test "media queries level 4: range syntax, height, reduced-motion, orientation, and boolean logic" {
    const src =
        \\.box { display: block; color: black; animation: spin 1s; padding: 8px; }
        \\@media (width >= 768px) { .box { display: flex; } }
        \\@media (400px <= width <= 1024px) { .box { color: blue; } }
        \\@media (min-height: 600px) and (max-height: 900px) { .box { margin-top: 12px; } }
        \\@media (prefers-reduced-motion: reduce) { .box { animation: none; } }
        \\@media (orientation: portrait) { .box { padding: 4px; } }
        \\@media (orientation: landscape) and (prefers-color-scheme: dark) { .box { background-color: #111111; } }
        \\@media (width < 500px), (prefers-color-scheme: dark) { .box { border-color: gold; } }
        \\@media not (prefers-reduced-motion: reduce) { .box { transition: opacity 0.2s; } }
        \\@media ((width > 1200px) or (height >= 1000px)) { .box { max-width: 1400px; } }
    ;
    var sheet = try css.parser.parseStylesheet(std.testing.allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"box"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    // Tablet portrait, dark, reduced-motion: 800x900
    var tablet = try css.cascade.computeElementStyle(std.testing.allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 800,
        .viewport_height = 900,
        .color_scheme = .dark,
        .reduced_motion = .reduce,
    }, .{});
    defer tablet.deinit();

    try std.testing.expectEqualStrings("flex", tablet.get("display").?);
    try std.testing.expectEqualStrings("blue", tablet.get("color").?);
    try std.testing.expectEqualStrings("12px", tablet.get("margin-top").?);
    try std.testing.expectEqualStrings("none", tablet.get("animation").?);
    try std.testing.expectEqualStrings("4px", tablet.get("padding-top").?);
    try std.testing.expect(tablet.get("background-color") == null);
    try std.testing.expectEqualStrings("gold", tablet.get("border-color").?);
    try std.testing.expect(tablet.get("transition") == null);
    try std.testing.expect(tablet.get("max-width") == null);

    // Wide desktop landscape, dark, normal motion: 1280x720
    var desktop = try css.cascade.computeElementStyle(std.testing.allocator, &elems, 0, &sources, null, null, .{
        .viewport_width = 1280,
        .viewport_height = 720,
        .color_scheme = .dark,
        .reduced_motion = .no_preference,
    }, .{});
    defer desktop.deinit();

    try std.testing.expectEqualStrings("flex", desktop.get("display").?);
    try std.testing.expectEqualStrings("black", desktop.get("color").?); // 1280 > 1024
    try std.testing.expectEqualStrings("#111111", desktop.get("background-color").?);
    try std.testing.expectEqualStrings("opacity 0.2s", desktop.get("transition").?);
    try std.testing.expectEqualStrings("1400px", desktop.get("max-width").?);

    // Adversarial & malformed @media queries fail closed without panicking
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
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
    for (bad_queries) |bq| {
        const mq = try css.parser.parseMediaQuery(aa, bq);
        try std.testing.expect(!mq.matches(ctx));
    }
}
