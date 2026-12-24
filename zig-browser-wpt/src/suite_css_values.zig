const std = @import("std");
const css = @import("css");
const runner = @import("runner.zig");

const expectApprox = runner.expectApprox;
const expectStr = runner.expectStr;
const expect = runner.expect;

pub fn testShorthandExpansion(allocator: std.mem.Allocator) !void {
    var sheet = try css.parser.parseStylesheet(allocator, ".b { margin: 10px 20px; padding: 4px 8px 12px 16px; border: 2px solid #ef4444; }", .{});
    defer sheet.deinit();

    const classes = [_][]const u8{"b"};
    const elems = [_]css.Element{.{ .tag = "div", .classes = &classes }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var style = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer style.deinit();

    const lctx = css.LengthContext{ .viewport_width = 800, .viewport_height = 600 };
    try expectApprox(10.0, style.getLengthPx("margin-top", lctx) orelse return error.MissingLength, 0.01);
    try expectApprox(20.0, style.getLengthPx("margin-right", lctx) orelse return error.MissingLength, 0.01);
    try expectApprox(4.0, style.getLengthPx("padding-top", lctx) orelse return error.MissingLength, 0.01);
    try expectApprox(16.0, style.getLengthPx("padding-left", lctx) orelse return error.MissingLength, 0.01);
    try expectApprox(2.0, style.getLengthPx("border-width", lctx) orelse return error.MissingLength, 0.01);
    try expectStr("solid", style.get("border-style") orelse return error.MissingBorderStyle);
    try expectStr("#ef4444", style.get("border-color") orelse return error.MissingBorderColor);
}

pub fn testCalcLengthEvaluation(_: std.mem.Allocator) !void {
    const len = css.values.parseLength("calc(100px + 20px)") orelse return error.UnsupportedCalc;
    const px = len.toPx(.{ .viewport_width = 800, .viewport_height = 600 });
    try expectApprox(120.0, px, 0.01);
}

pub fn testCalcMixedUnitsAndNesting(_: std.mem.Allocator) !void {
    const ctx = css.LengthContext{
        .em_px = 20,
        .rem_px = 16,
        .viewport_width = 800,
        .viewport_height = 600,
        .percent_base = 400,
    };

    const mixed = css.values.parseLength("calc(100% - 20px)") orelse return error.UnsupportedCalc;
    try expect(mixed.is_calc);
    try expectApprox(380.0, mixed.toPx(ctx), 0.01);
    try expectApprox(480.0, mixed.toPx(.{ .percent_base = 500 }), 0.01);

    const multi = css.values.parseLength("calc(50vw + 2rem - 10px)") orelse return error.UnsupportedCalc;
    try expectApprox(422.0, multi.toPx(ctx), 0.01);

    const nested = css.values.parseLength("calc((10px + 5px) * 2)") orelse return error.UnsupportedCalc;
    try expectApprox(30.0, nested.toPx(ctx), 0.01);

    const unary = css.values.parseLength("calc(-(10px + 5px) + 25px)") orelse return error.UnsupportedCalc;
    try expectApprox(10.0, unary.toPx(ctx), 0.01);

    // Invalid calc expressions must fail closed.
    try expect(css.values.parseLength("calc()") == null);
    try expect(css.values.parseLength("calc(10px / 0)") == null);
    try expect(css.values.parseLength("calc(10px * 20px)") == null);
    try expect(css.values.parseLength("calc(10px+20px)") == null);
}

pub fn testVarNestedFallbackAndCycleGuard(allocator: std.mem.Allocator) !void {
    const src =
        \\html { --a: var(--b); --b: var(--a); --ok: #00aa55; }
        \\div { color: var(--missing1, var(--missing2, var(--ok))); background-color: var(--a, #cccccc); }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{
        .{ .tag = "html", .parent = null },
        .{ .tag = "div", .parent = 0 },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var root_style = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer root_style.deinit();
    var div_style = try css.cascade.computeElementStyle(allocator, &elems, 1, &sources, null, &root_style, .{}, .{});
    defer div_style.deinit();

    try expectStr("#00aa55", div_style.get("color") orelse return error.MissingColor);
    // Cycle guard terminates without infinite recursion and resolves cleanly.
    try expect(div_style.get("background-color") != null);
}

pub fn testShorthandInsetAndLonghandOverride(allocator: std.mem.Allocator) !void {
    const src =
        \\.overlay {
        \\  inset: 10px 20px 30px;
        \\  left: 44px;
        \\}
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"overlay"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var st = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer st.deinit();

    try expectStr("10px", st.get("top") orelse return error.MissingTop);
    try expectStr("20px", st.get("right") orelse return error.MissingRight);
    try expectStr("30px", st.get("bottom") orelse return error.MissingBottom);
    try expectStr("44px", st.get("left") orelse return error.MissingLeft);
    try expect(css.parser.evalSupportsCondition("(inset: 10px 20px)"));
}

pub fn testShorthandEllipticalBorderRadiusAndFlexInitial(allocator: std.mem.Allocator) !void {
    const src =
        \\.chip {
        \\  border-radius: 8px 16px / 4px 12px;
        \\  border-bottom-left-radius: 2px;
        \\  flex: initial;
        \\  flex-grow: 3;
        \\  gap: 12px 24px;
        \\  row-gap: 6px;
        \\}
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{.{ .tag = "div", .classes = &.{"chip"} }};
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var st = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer st.deinit();

    try expectStr("8px 4px", st.get("border-top-left-radius") orelse return error.MissingRadius);
    try expectStr("16px 12px", st.get("border-top-right-radius") orelse return error.MissingRadius);
    try expectStr("8px 4px", st.get("border-bottom-right-radius") orelse return error.MissingRadius);
    try expectStr("2px", st.get("border-bottom-left-radius") orelse return error.MissingRadius);
    try expectStr("3", st.get("flex-grow") orelse return error.MissingFlex);
    try expectStr("1", st.get("flex-shrink") orelse return error.MissingFlex);
    try expectStr("auto", st.get("flex-basis") orelse return error.MissingFlex);
    try expectStr("6px", st.get("row-gap") orelse return error.MissingGap);
    try expectStr("24px", st.get("column-gap") orelse return error.MissingGap);
}

pub fn testAbsoluteUnitsAndCalcHardening(_: std.mem.Allocator) !void {
    const lctx = css.LengthContext{
        .em_px = 16,
        .rem_px = 16,
        .viewport_width = 800,
        .viewport_height = 600,
        .percent_base = 200,
    };

    try expectApprox(96.0, (css.values.parseLength("1in") orelse return error.InvalidLen).toPx(lctx), 0.01);
    try expectApprox(32.0, (css.values.parseLength("2pc") orelse return error.InvalidLen).toPx(lctx), 0.01);
    try expectApprox(96.0 / 2.54, (css.values.parseLength("1cm") orelse return error.InvalidLen).toPx(lctx), 0.05);
    try expectApprox(96.0 / 25.4, (css.values.parseLength("1mm") orelse return error.InvalidLen).toPx(lctx), 0.05);
    try expectApprox(80.0, (css.values.parseLength("calc(1in - 16px)") orelse return error.InvalidLen).toPx(lctx), 0.01);
    try expectApprox(100.0 + 96.0 / 2.54, (css.values.parseLength("calc(50% + 1cm)") orelse return error.InvalidLen).toPx(lctx), 0.05);
    try expectApprox(0.0, (css.values.parseLength("calc(0px + 0%)") orelse return error.InvalidLen).toPx(lctx), 0.01);

    // Invalid / overflow / unitless addition in calc() must fail closed.
    try expect(css.values.parseLength("calc(0 + 10px)") == null);
    try expect(css.values.parseLength("calc(1e38px * 10)") == null);
    try expect(css.values.parseLength("calc(10px / (2 - 2))") == null);
}

pub fn testMinMaxClampMathFunctions(_: std.mem.Allocator) !void {
    const ctx_narrow = css.LengthContext{ .viewport_width = 300, .viewport_height = 600, .percent_base = 200 };
    const ctx_wide = css.LengthContext{ .viewport_width = 1200, .viewport_height = 800, .percent_base = 1000 };

    const mn = css.values.parseLength("min(50vw, 400px)") orelse return error.UnsupportedMin;
    try expectApprox(150.0, mn.toPx(ctx_narrow), 0.01);
    try expectApprox(400.0, mn.toPx(ctx_wide), 0.01);

    const mx = css.values.parseLength("max(100px, 20%)") orelse return error.UnsupportedMax;
    try expectApprox(100.0, mx.toPx(ctx_narrow), 0.01);
    try expectApprox(200.0, mx.toPx(ctx_wide), 0.01);

    const cl = css.values.parseLength("clamp(120px, 50%, 360px)") orelse return error.UnsupportedClamp;
    try expectApprox(120.0, cl.toPx(ctx_narrow), 0.01);
    try expectApprox(360.0, cl.toPx(ctx_wide), 0.01);
    try expectApprox(250.0, cl.toPx(.{ .percent_base = 500 }), 0.01);

    // Invalid clamp argument counts must fail closed.
    try expect(css.values.parseLength("clamp(10px, 20px)") == null);
    try expect(css.values.parseLength("min()") == null);
}

pub fn testCustomPropIacvtAndFallback(allocator: std.mem.Allocator) !void {
    const src =
        \\html { --missing-chain: var(--never-defined); color: #123456; }
        \\p { color: #ff0000; color: var(--missing-chain); }
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{
        .{ .tag = "html", .parent = null },
        .{ .tag = "p", .parent = 0 },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};

    var root_style = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{}, .{});
    defer root_style.deinit();
    var p_style = try css.cascade.computeElementStyle(allocator, &elems, 1, &sources, null, &root_style, .{}, .{});
    defer p_style.deinit();

    // Per CSS Variables Level 1, IACVT on an inherited property (`color`) falls back
    // to the inherited value (#123456), NOT the earlier author declaration (#ff0000).
    try expectStr("#123456", p_style.get("color") orelse return error.MissingIacvtInheritedColor);
}
