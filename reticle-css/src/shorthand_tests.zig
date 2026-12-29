const std = @import("std");
const css = @import("css");

const testing = std.testing;

test "values: shorthand expansion (margin, padding, border, border-radius, background, flex, gap, font)" {
    const m = (try css.values.expandShorthand(testing.allocator, "margin", "10px 20px")).?;
    defer testing.allocator.free(m);
    try testing.expectEqual(@as(usize, 4), m.len);
    try testing.expectEqualStrings("10px", m[0].value);
    try testing.expectEqualStrings("20px", m[1].value);
    try testing.expectEqualStrings("10px", m[2].value);
    try testing.expectEqualStrings("20px", m[3].value);

    const p = (try css.values.expandShorthand(testing.allocator, "padding", "1px 2px 3px 4px")).?;
    defer testing.allocator.free(p);
    try testing.expectEqualStrings("3px", p[2].value);
    try testing.expectEqualStrings("4px", p[3].value);

    const b = (try css.values.expandShorthand(testing.allocator, "border", "2px solid #000")).?;
    defer testing.allocator.free(b);
    try testing.expectEqualStrings("2px", b[0].value);
    try testing.expectEqualStrings("solid", b[1].value);
    try testing.expectEqualStrings("#000", b[2].value);

    const br = (try css.values.expandShorthand(testing.allocator, "border-radius", "8px")).?;
    defer testing.allocator.free(br);
    try testing.expectEqualStrings("8px", br[3].value);

    const bg = (try css.values.expandShorthand(testing.allocator, "background", "#fff url(a.png)")).?;
    defer testing.allocator.free(bg);
    try testing.expectEqualStrings("#fff", bg[0].value);
    try testing.expectEqualStrings("url(a.png)", bg[1].value);

    const fl = (try css.values.expandShorthand(testing.allocator, "flex", "1")).?;
    defer testing.allocator.free(fl);
    try testing.expectEqualStrings("1", fl[0].value);
    try testing.expectEqualStrings("1", fl[1].value);
    try testing.expectEqualStrings("0%", fl[2].value);

    const g = (try css.values.expandShorthand(testing.allocator, "gap", "8px 16px")).?;
    defer testing.allocator.free(g);
    try testing.expectEqualStrings("8px", g[0].value);
    try testing.expectEqualStrings("16px", g[1].value);

    const f = (try css.values.expandShorthand(testing.allocator, "font", "italic 700 14px/1.5 Inter, sans-serif")).?;
    defer testing.allocator.free(f);
    try testing.expectEqualStrings("italic", f[0].value);
    try testing.expectEqualStrings("700", f[1].value);
    try testing.expectEqualStrings("14px", f[2].value);
    try testing.expectEqualStrings("1.5", f[3].value);
    try testing.expectEqualStrings("Inter, sans-serif", f[4].value);
}

test "shorthands (inset, border-radius, flex, gap, margin/padding) and calc() unit edge cases" {
    const src =
        \\.panel {
        \\  inset: 10px 20px 30px;
        \\  left: 44px;
        \\  border-radius: 8px 16px / 4px 12px;
        \\  border-bottom-left-radius: 2px;
        \\  flex: initial;
        \\  flex-grow: 3;
        \\  gap: 12px 24px;
        \\  row-gap: 6px;
        \\  margin: 1in 2pc;
        \\  padding: calc(1in - 16px) calc(2cm + 0mm);
        \\}
    ;
    var sheet = try css.parser.parseStylesheet(std.testing.allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"panel"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var st = try css.cascade.computeElementStyle(std.testing.allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer st.deinit();

    // inset + left override
    try std.testing.expectEqualStrings("10px", st.get("top").?);
    try std.testing.expectEqualStrings("20px", st.get("right").?);
    try std.testing.expectEqualStrings("30px", st.get("bottom").?);
    try std.testing.expectEqualStrings("44px", st.get("left").?);

    // elliptical border-radius + corner longhand override
    try std.testing.expectEqualStrings("8px 4px", st.get("border-top-left-radius").?);
    try std.testing.expectEqualStrings("16px 12px", st.get("border-top-right-radius").?);
    try std.testing.expectEqualStrings("8px 4px", st.get("border-bottom-right-radius").?);
    try std.testing.expectEqualStrings("2px", st.get("border-bottom-left-radius").?);

    // flex: initial + flex-grow override
    try std.testing.expectEqualStrings("3", st.get("flex-grow").?);
    try std.testing.expectEqualStrings("1", st.get("flex-shrink").?);
    try std.testing.expectEqualStrings("auto", st.get("flex-basis").?);

    // gap + row-gap override
    try std.testing.expectEqualStrings("6px", st.get("row-gap").?);
    try std.testing.expectEqualStrings("24px", st.get("column-gap").?);

    // Absolute units and calc() edge cases
    const lctx = css.LengthContext{};
    try std.testing.expectApproxEqAbs(@as(f32, 96.0), st.getLengthPx("margin-top", lctx).?, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 32.0), st.getLengthPx("margin-right", lctx).?, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 80.0), st.getLengthPx("padding-top", lctx).?, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0 * (96.0 / 2.54)), st.getLengthPx("padding-right", lctx).?, 0.1);

    // calc() invalid / overflow rejection
    try std.testing.expect(css.values.parseLength("calc(0 + 10px)") == null);
    try std.testing.expect(css.values.parseLength("calc(1e38px * 10)") == null);
    try std.testing.expect(css.values.parseLength("calc(10px / (2 - 2))") == null);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), css.values.parseLength("calc(0px + 0%)").?.toPx(lctx), 0.01);
    try std.testing.expect(css.parser.evalSupportsCondition("(inset: 10px 20px)"));
}

test "older names set the same properties" {
    var sheet = try css.parser.parseStylesheet(std.testing.allocator, "p { grid-gap: 1px 2px } b { row-gap: 9px; Grid-Row-Gap: 3px; grid-column-gap: 4px; column-gap: 5px }", .{});
    defer sheet.deinit();
    for ([_]struct { []const u8, [2][]const u8 }{ .{ "p", .{ "1px", "2px" } }, .{ "b", .{ "3px", "5px" } } }) |case| {
        const tag, const want = case;
        var style = try css.cascade.computeElementStyle(std.testing.allocator, &.{.{ .tag = tag }}, 0, &.{.{ .sheet = &sheet }}, null, null, .{}, .{});
        defer style.deinit();
        for ([_][]const u8{ "row-gap", "column-gap" }, want) |name, value| try std.testing.expectEqualStrings(value, style.get(name) orelse "none");
    }
    try std.testing.expect(css.parser.evalSupportsCondition("(grid-row-gap: 1px) and (not (grid-row-gap: red))"));
}
