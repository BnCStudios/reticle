const std = @import("std");
const css = @import("css");

const testing = std.testing;

test "values: colors (#rgb, #rgba, #rrggbb, #rrggbbaa, rgb, rgba, hsl, hsla, keywords)" {
    try testing.expect(css.values.parseColor("#f0a").?.rgba.eql(.{ .r = 255, .g = 0, .b = 170, .a = 255 }));
    try testing.expect(css.values.parseColor("#f0a8").?.rgba.eql(.{ .r = 255, .g = 0, .b = 170, .a = 136 }));
    try testing.expect(css.values.parseColor("#112233").?.rgba.eql(.{ .r = 0x11, .g = 0x22, .b = 0x33, .a = 255 }));
    try testing.expect(css.values.parseColor("#11223380").?.rgba.eql(.{ .r = 0x11, .g = 0x22, .b = 0x33, .a = 0x80 }));
    try testing.expect(css.values.parseColor("rgb(255, 128, 0)").?.rgba.eql(.{ .r = 255, .g = 128, .b = 0, .a = 255 }));
    try testing.expect(css.values.parseColor("rgba(0, 0, 255, 0.5)").?.rgba.eql(.{ .r = 0, .g = 0, .b = 255, .a = 128 }));
    try testing.expect(css.values.parseColor("rgb(100% 0% 50% / 50%)").?.rgba.eql(.{ .r = 255, .g = 0, .b = 128, .a = 128 }));
    try testing.expect(css.values.parseColor("hsl(0, 100%, 50%)").?.rgba.eql(.{ .r = 255, .g = 0, .b = 0, .a = 255 }));
    try testing.expect(css.values.parseColor("hsla(120deg, 100%, 50%, 0.5)").?.rgba.eql(.{ .r = 0, .g = 255, .b = 0, .a = 128 }));
    try testing.expect(css.values.parseColor("transparent").? == .transparent);
    try testing.expect(css.values.parseColor("currentColor").? == .current_color);
    try testing.expect(css.values.parseColor("rebeccapurple").?.rgba.eql(.{ .r = 102, .g = 51, .b = 153, .a = 255 }));
}

test "values: lengths (px, em, rem, %, vh, vw, pt, 0)" {
    const ctx = css.LengthContext{
        .em_px = 20,
        .rem_px = 16,
        .viewport_width = 1000,
        .viewport_height = 800,
        .percent_base = 500,
    };
    try testing.expectApproxEqAbs(@as(f32, 0), css.values.parseLength("0").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 24), css.values.parseLength("24px").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 30), css.values.parseLength("1.5em").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 32), css.values.parseLength("2rem").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 125), css.values.parseLength("25%").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 400), css.values.parseLength("50vh").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 100), css.values.parseLength("10vw").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 16), css.values.parseLength("12pt").?.toPx(ctx), 0.01);
}

test "values: custom properties var() fallback and cycle rejection" {
    var map = std.StringHashMap([]const u8).init(testing.allocator);
    defer map.deinit();
    try map.put("--fg", "#222");
    try map.put("--self", "var(--self)");
    try map.put("--a", "var(--b)");
    try map.put("--b", "var(--a)");

    const ok = try css.values.resolveVars(testing.allocator, "var(--fg)", &map, .{});
    defer testing.allocator.free(ok);
    try testing.expectEqualStrings("#222", ok);

    const fb = try css.values.resolveVars(testing.allocator, "var(--missing, var(--fg))", &map, .{});
    defer testing.allocator.free(fb);
    try testing.expectEqualStrings("#222", fb);

    try testing.expectError(error.VarCycle, css.values.resolveVars(testing.allocator, "var(--self)", &map, .{}));
    try testing.expectError(error.VarCycle, css.values.resolveVars(testing.allocator, "var(--a)", &map, .{}));

    const cycle_fb = try css.values.resolveVars(testing.allocator, "var(--self, blue)", &map, .{});
    defer testing.allocator.free(cycle_fb);
    try testing.expectEqualStrings("blue", cycle_fb);
}

test "values: calc() length evaluation, mixed units, nesting, and error rejection" {
    const ctx = css.LengthContext{
        .em_px = 20,
        .rem_px = 16,
        .viewport_width = 800,
        .viewport_height = 600,
        .percent_base = 400,
    };

    const add_px = css.values.parseLength("calc(100px + 20px)").?;
    try testing.expect(!add_px.is_calc);
    try testing.expectEqual(css.LengthUnit.px, add_px.unit);
    try testing.expectApproxEqAbs(@as(f32, 120.0), add_px.toPx(ctx), 0.01);

    try testing.expectApproxEqAbs(@as(f32, 80.0), css.values.parseLength("calc(100px - 20px)").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 30.0), css.values.parseLength("calc(2 * 15px)").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 30.0), css.values.parseLength("calc(15px * 2)").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 25.0), css.values.parseLength("calc(100px / 4)").?.toPx(ctx), 0.01);

    // Mixed units preserved for context-dependent evaluation
    const mixed = css.values.parseLength("calc(100% - 20px)").?;
    try testing.expect(mixed.is_calc);
    try testing.expectApproxEqAbs(@as(f32, 380.0), mixed.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 480.0), mixed.toPx(.{ .percent_base = 500 }), 0.01);

    // Multi-unit expression with vw, rem, em, pt
    try testing.expectApproxEqAbs(
        @as(f32, 400.0 + 32.0 - 10.0),
        css.values.parseLength("calc(50vw + 2rem - 10px)").?.toPx(ctx),
        0.01,
    );
    try testing.expectApproxEqAbs(
        @as(f32, 40.0 + 16.0),
        css.values.parseLength("calc(2em + 12pt)").?.toPx(ctx),
        0.01,
    );

    // Nested parens, nested calc(), and unary signs
    try testing.expectApproxEqAbs(@as(f32, 30.0), css.values.parseLength("calc((10px + 5px) * 2)").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 20.0), css.values.parseLength("calc(calc(10px + 5px) + 5px)").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 20.0), css.values.parseLength("calc(-10px + 30px)").?.toPx(ctx), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 10.0), css.values.parseLength("calc(-(10px + 5px) + 25px)").?.toPx(ctx), 0.01);

    // Invalid calc expressions must return null
    try testing.expect(css.values.parseLength("calc()") == null);
    try testing.expect(css.values.parseLength("calc(10px / 0)") == null);
    try testing.expect(css.values.parseLength("calc(10px * 20px)") == null);
    try testing.expect(css.values.parseLength("calc(10px / 2px)") == null);
    try testing.expect(css.values.parseLength("calc(10px + 5)") == null);
    try testing.expect(css.values.parseLength("calc(10 + 20)") == null);
    try testing.expect(css.values.parseLength("calc(10px+20px)") == null);
    try testing.expect(css.values.parseLength("calc(10px) + calc(20px)") == null);
    try testing.expect(css.values.parseLength("calc((((((((((((((((((10px))))))))))))))))))") == null);
}

test "color() is known in the spaces that share the white of sRGB" {
    for ([_]struct { []const u8, ?[4]u8 }{
        .{ "color(srgb 1 0.5 0)", .{ 255, 128, 0, 255 } },
        .{ "COLOR(SRGB 100% none 0% / 50%)", .{ 255, 0, 0, 128 } },
        .{ "color(srgb-linear 0.21586 0 1)", .{ 128, 0, 255, 255 } },
        .{ "color(display-p3 1 1 1)", .{ 255, 255, 255, 255 } },
        .{ "color(display-p3 0 1 0)", .{ 0, 255, 0, 255 } },
        .{ "color(xyz 0.95047 1 1.08883)", .{ 255, 255, 255, 255 } },
        .{ "color(xyz-d65 0.4124 0.2126 0.0193)", .{ 255, 0, 0, 255 } },
        .{ "color(srgb 1 0)", null },
        .{ "color(srgb 1, 0, 0)", null },
        .{ "color(nope 1 0 0)", null },
        .{ "color()", null },
        .{ "color(srgb)", null },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const got = css.values.parseColor(case[0]);
        const expected = case[1] orelse {
            try testing.expectEqual(null, got);
            continue;
        };
        try testing.expectEqual(expected, [4]u8{ got.?.rgba.r, got.?.rgba.g, got.?.rgba.b, got.?.rgba.a });
    }
}
