//! Colours of CSS Color 4 and 5.

const std = @import("std");
const css = @import("css");

const testing = std.testing;

fn expectColor(expected: ?[4]u8, text: []const u8) !void {
    errdefer std.debug.print("in {s}\n", .{text});
    const actual = css.values.parseColor(text);
    const want = expected orelse return testing.expectEqual(null, actual);
    const c = (actual orelse return error.NoColor).rgba;
    for (want, [4]u8{ c.r, c.g, c.b, c.a }) |x, y| {
        if (@max(x, y) - @min(x, y) > 1) {
            std.debug.print("{any}\n", .{c});
            return error.OtherColor;
        }
    }
}

test "relative colours" {
    try expectColor(.{ 255, 0, 0, 255 }, "rgb(from red r g b)");
    try expectColor(.{ 255, 0, 0, 128 }, "rgb(from red r g b / 50%)");
    try expectColor(.{ 0, 255, 0, 255 }, "rgb(from #f00 g r b)");
    try expectColor(.{ 128, 0, 0, 255 }, "rgb(from red calc(r / 2) 0 none)");
    try expectColor(.{ 10, 20, 30, 64 }, "rgb(from rgb(10 20 30 / 50%) r g b / calc(alpha / 2))");
    try expectColor(.{ 10, 20, 30, 128 }, "RGB(FROM rgb(10 20 30 / 50%) R G B)");
    try expectColor(.{ 0, 255, 255, 255 }, "hsl(from red calc(h + 180) s l)");
    try expectColor(.{ 255, 128, 128, 255 }, "hsl(from red h s calc(l + 25))");
    try expectColor(.{ 255, 128, 128, 255 }, "hwb(from red h 50% b)");
    try expectColor(.{ 70, 130, 180, 255 }, "lab(from steelblue l a b)");
    try expectColor(.{ 70, 130, 180, 255 }, "lch(from steelblue l c h)");
    try expectColor(.{ 70, 130, 180, 255 }, "oklab(from steelblue l a b)");
    try expectColor(.{ 70, 130, 180, 255 }, "oklch(from steelblue l c h)");
    try expectColor(.{ 70, 130, 180, 255 }, "color(from steelblue srgb r g b)");
    try expectColor(.{ 70, 130, 180, 255 }, "color(from steelblue xyz-d50 x y z)");
    try expectColor(.{ 70, 130, 180, 255 }, "color(from steelblue prophoto-rgb r g b)");
    try expectColor(.{ 70, 130, 180, 255 }, "color(from steelblue a98-rgb r g b)");
    try expectColor(.{ 70, 130, 180, 255 }, "color(from steelblue rec2020 r g b)");
    // Of a colour that is one itself.
    try expectColor(.{ 0, 0, 255, 255 }, "rgb(from rgb(from red b g r) r g b)");
    try expectColor(.{ 188, 188, 188, 255 }, "color-mix(in srgb-linear, rgb(from white r g b), black)");
}

test "numbers in hsl() and hwb() are percentages" {
    try expectColor(.{ 64, 191, 64, 255 }, "hsl(120 50 50)");
    try expectColor(.{ 255, 128, 128, 255 }, "hwb(0 50 0)");
    try expectColor(null, "hsl(120, 50, 50)");
}

test "relative colours that are wrong" {
    for ([_][]const u8{
        "rgb(from red r g)",          "rgb(from red r g b b)",           "rgb(from red, r, g, b)",    "rgb(from red h g b)",          "rgb(from red)",
        "rgb(from nope r g b)",       "rgb(from red r g b /)",           "rgb(from)",                 "hsl(from red r g b)",          "color(from red r g b)",
        "color(from red nope r g b)", "rgb(from red calc(r + 1px) g b)", "color-mix(from red r g b)", "rgb(from currentcolor r g b)",
    }) |text| try expectColor(null, text);
    // One in another, too deep.
    var deep: std.ArrayList(u8) = .empty;
    defer deep.deinit(testing.allocator);
    for (0..40) |_| try deep.appendSlice(testing.allocator, "rgb(from ");
    try deep.appendSlice(testing.allocator, "red");
    for (0..40) |_| try deep.appendSlice(testing.allocator, " r g b)");
    try expectColor(null, deep.items);
}

test "spaces of color()" {
    // White and black are the same in all, and red is known.
    for ([_][]const u8{ "srgb", "srgb-linear", "display-p3", "display-p3-linear", "a98-rgb", "prophoto-rgb", "rec2020" }) |space| {
        var buf: [64]u8 = undefined;
        try expectColor(.{ 255, 255, 255, 255 }, try std.fmt.bufPrint(&buf, "color({s} 1 1 1)", .{space}));
        try expectColor(.{ 0, 0, 0, 128 }, try std.fmt.bufPrint(&buf, "color({s} 0 0 0 / 50%)", .{space}));
    }
    try expectColor(.{ 255, 255, 255, 255 }, "color(xyz-d50 0.9643 1 0.8251)");
    try expectColor(.{ 255, 255, 255, 255 }, "color(xyz 0.9505 1 1.089)");
    try expectColor(.{ 0, 153, 0, 255 }, "color(a98-rgb 0.281363 0.598012 0.116713)");
    try expectColor(.{ 0, 128, 0, 255 }, "color(rec2020 0.235202 0.431704 0.085432)");
    try expectColor(.{ 0, 128, 0, 255 }, "color(prophoto-rgb 0.230479 0.395789 0.129968)");
    try expectColor(null, "color(nope 0 0 0)");
}

test "mixing in linear spaces, contrast and colours of the system" {
    for ([_][]const u8{ "xyz", "xyz-d50", "xyz-d65", "display-p3-linear" }) |space| {
        var buf: [64]u8 = undefined;
        try expectColor(.{ 188, 188, 188, 255 }, try std.fmt.bufPrint(&buf, "color-mix(in {s}, white, black)", .{space}));
    }
    try expectColor(.{ 255, 255, 255, 255 }, "contrast-color(navy)");
    try expectColor(.{ 0, 0, 0, 255 }, "contrast-color(yellow)");
    try expectColor(null, "contrast-color(nope)");
    try expectColor(.{ 255, 255, 255, 255 }, "Canvas");
    try expectColor(.{ 0, 0, 238, 255 }, "LinkText");
    try testing.expectEqual(css.Color{ .r = 255, .g = 255, .b = 255 }, css.values.parseColorWithScheme("CanvasText", .dark).?.rgba);
}

test "a colour made from another keeps what no screen shows until the end" {
    try expectColor(.{ 255, 0, 0, 255 }, "rgb(from rgb(from red calc(r * 2) g b) calc(r / 2) g b)");
    try expectColor(.{ 255, 0, 0, 255 }, "rgb(from red calc(r * 2) g b)");
    try expectColor(.{ 155, 100, 0, 255 }, "rgb(from rgb(from red calc(r - 355) 100 b) calc(r + 255) g b)");
    try expectColor(.{ 255, 255, 255, 255 }, "hsl(from hsl(from white h s calc(l * 2)) h s calc(l / 2))");
    try expectColor(.{ 0, 255, 0, 255 }, "color(from hsl(from color(display-p3 0 1 0) h s l) display-p3 r 1 b)");
    // One that is written with such numbers is cut at once.
    try expectColor(.{ 128, 0, 0, 255 }, "rgb(from rgb(510 0 0) calc(r / 2) g b)");
    try expectColor(.{ 255, 128, 128, 255 }, "color-mix(in srgb, rgb(from red calc(r * 2) g b), white)");
}
