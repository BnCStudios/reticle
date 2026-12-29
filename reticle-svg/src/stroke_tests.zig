//! Dashes, caps of lines without length, and how smooth curves are.

const std = @import("std");
const root = @import("root.zig");
const path = root.path;
const Matrix = root.transform.Matrix;

const gpa = std.testing.allocator;

const Expected = struct { u32, u32, u8 };

fn expectAlphas(source: []const u8, expected: []const Expected) !void {
    errdefer std.debug.print("{s}\n", .{source});
    var image = try root.renderSvg(gpa, source, null, null, .{});
    defer image.deinit();
    for (expected) |e| {
        errdefer std.debug.print("alpha at ({d}, {d})\n", .{ e[0], e[1] });
        try std.testing.expectEqual(e[2], image.getPixel(e[0], e[1]).a);
    }
}

fn stroked(comptime d: []const u8, comptime attrs: []const u8) []const u8 {
    return "<svg width='60' height='40'><path d='" ++ d ++ "' stroke='red' " ++ attrs ++ "/></svg>";
}

test "a dash pattern that needs too many points is an error" {
    const source = comptime stroked("M0 5H10", "stroke-dasharray='1 1'");
    // Five dashes with two points each.
    var image = try root.renderSvg(gpa, source, null, null, .{ .max_total_points = 10 });
    image.deinit();
    for ([_]usize{ 2, 8, 9 }) |points| {
        try std.testing.expectError(error.PointLimitExceeded, root.renderSvg(gpa, source, null, null, .{ .max_total_points = points }));
    }
}

test "a dash pattern too short to draw is an error" {
    const documents = .{
        stroked("M0 5H10", "stroke-dasharray='0 .000001'"),
        stroked("M0 5H10", "stroke-dasharray='.000001'"),
        stroked("M0 5H1e20", "stroke-dasharray='1 1'"),
        stroked("M-3e38 5H3e38", "stroke-dasharray='1 1'"),
    };
    inline for (documents) |source| {
        try std.testing.expectError(error.PointLimitExceeded, root.renderSvg(gpa, source, null, null, .{}));
    }
    // It does not matter where nothing is dashed.
    try expectAlphas(comptime stroked("M9 9", "stroke-dasharray='0 .000001'"), &.{.{ 9, 9, 0 }});
}

test "dashes without length are dots" {
    // At 4, 12, 20 and 28; the end of the line begins none.
    const line = "stroke-width='4' stroke-dasharray='0 8' ";
    try expectAlphas(comptime stroked("M4 5H36", line ++ "stroke-linecap='round'"), &.{
        .{ 4, 5, 255 }, .{ 12, 5, 255 }, .{ 11, 4, 255 }, .{ 28, 5, 255 }, .{ 8, 5, 0 }, .{ 16, 5, 0 }, .{ 36, 5, 0 },
    });
    try expectAlphas(comptime stroked("M4 5H36", line ++ "stroke-linecap='square'"), &.{
        .{ 10, 3, 255 }, .{ 13, 6, 255 }, .{ 9, 5, 0 }, .{ 14, 5, 0 }, .{ 12, 7, 0 }, .{ 36, 5, 0 },
    });
    try expectAlphas(comptime stroked("M4 5H36", line), &.{ .{ 4, 5, 0 }, .{ 12, 5, 0 }, .{ 28, 5, 0 } });
}

test "square dots turn with the path" {
    // Half a diagonal of 7.07 along both axes.
    try expectAlphas(comptime stroked("M20 20L40 40", "stroke-width='10' stroke-dasharray='0 99' stroke-linecap='square'"), &.{
        .{ 25, 19, 255 }, .{ 25, 20, 255 }, .{ 14, 20, 255 }, .{ 19, 14, 255 }, .{ 24, 24, 0 }, .{ 15, 15, 0 }, .{ 28, 20, 0 },
    });
}

test "short lines turn square caps" {
    // The diamond of the test above around (20, 20), not a square from 15 to 25.
    const diamond: []const Expected = &.{
        .{ 25, 19, 255 }, .{ 25, 20, 255 }, .{ 14, 20, 255 }, .{ 19, 14, 255 }, .{ 24, 24, 0 }, .{ 15, 15, 0 }, .{ 15, 24, 0 }, .{ 24, 15, 0 },
    };
    const square = "stroke-width='10' stroke-linecap='square' ";
    inline for (.{
        "M20 20l.00001 .00001",
        "M20 20l0 0l.00001 .00001",
        "M20 20l.00001 .00001z",
        "M20 20q.00001 .00001 .00001 .00001",
        "M20 20c0 0 0 0 .00001 .00001",
        "M20 20a5 5 0 0 1 .000005 .000005",
    }) |d| {
        try expectAlphas(comptime stroked(d, square), diamond);
        // The first dash is as short, or has no length.
        try expectAlphas(comptime stroked(d, square ++ "stroke-dasharray='5'"), diamond);
        try expectAlphas(comptime stroked(d, square ++ "stroke-dasharray='0 5'"), diamond);
    }
    // Its square is nothing in single precision.
    try expectAlphas(comptime stroked("M0 0l1e-30 1e-30", square ++ "transform='translate(20 20)'"), diamond);
    // Without length it stays upright.
    try expectAlphas(comptime stroked("M20 20l0 0", square), &.{ .{ 24, 24, 255 }, .{ 15, 15, 255 }, .{ 25, 20, 0 }, .{ 14, 20, 0 } });

    // At the ends of a longer line: half of the diamond on the outer side.
    try expectAlphas(comptime stroked("M20 20l.00001 .00001H40", square), &.{ .{ 14, 20, 255 }, .{ 15, 15, 0 }, .{ 44, 24, 255 } });
    try expectAlphas(comptime stroked("M0 20H20l.00001 .00001", square), &.{ .{ 25, 19, 255 }, .{ 24, 24, 0 }, .{ 10, 15, 255 } });
    try expectAlphas(comptime stroked("M20 20l.00001 .00001H40", square ++ "stroke-dasharray='4 99'"), &.{ .{ 14, 20, 255 }, .{ 15, 15, 0 }, .{ 28, 24, 255 } });
    try expectAlphas(comptime stroked("M0 20H20l.00001 .00001", square ++ "stroke-dasharray='99'"), &.{ .{ 25, 19, 255 }, .{ 24, 24, 0 } });
}

test "a dash that ends at the start leaves no dot" {
    try expectAlphas(comptime stroked("M10 5H50", "stroke-width='4' stroke-linecap='round' stroke-dasharray='10' stroke-dashoffset='10'"), &.{
        .{ 10, 5, 0 }, .{ 25, 5, 255 },
    });
}

test "subpaths without length have caps" {
    inline for (.{ "M10 10L10 10", "M10 10Z", "M10 10h0", "M10 10C10 10 10 10 10 10" }) |d| {
        try expectAlphas(comptime stroked(d, "stroke-width='8' stroke-linecap='square'"), &.{
            .{ 6, 6, 255 }, .{ 13, 13, 255 }, .{ 5, 10, 0 }, .{ 14, 10, 0 },
        });
        try expectAlphas(comptime stroked(d, "stroke-width='8' stroke-linecap='round'"), &.{
            .{ 10, 10, 255 }, .{ 7, 10, 255 }, .{ 6, 6, 0 },
        });
        try expectAlphas(comptime stroked(d, "stroke-width='8'"), &.{.{ 10, 10, 0 }});
    }
    try expectAlphas("<svg width='20' height='20'><line x1='10' y1='10' x2='10' y2='10' stroke='red' stroke-width='8' stroke-linecap='round'/></svg>", &.{
        .{ 10, 10, 255 }, .{ 6, 6, 0 },
    });
    // A subpath that only moves is not drawn.
    inline for (.{ "M10 10", "M10 10M30 30H40" }) |d| {
        try expectAlphas(comptime stroked(d, "stroke-width='8' stroke-linecap='round'"), &.{.{ 10, 10, 0 }});
    }
    // The dash pattern applies to its one point.
    const dashed = "stroke-width='8' stroke-linecap='round' stroke-dasharray='5' ";
    try expectAlphas(comptime stroked("M10 10Z", dashed), &.{.{ 10, 10, 255 }});
    try expectAlphas(comptime stroked("M10 10Z", dashed ++ "stroke-dashoffset='5'"), &.{.{ 10, 10, 0 }});
}

fn expectDashes(comptime list: []const u8, on: []const u32, off: []const u32) !void {
    const source = "<svg width='60' height='10'><path d='M0 5H60' stroke='red' stroke-width='4' stroke-dasharray='" ++ list ++ "'/></svg>";
    errdefer std.debug.print("{s}\n", .{source});
    var image = try root.renderSvg(gpa, source, null, null, .{});
    defer image.deinit();
    for (on) |x| try std.testing.expectEqual(@as(u8, 255), image.getPixel(x, 5).a);
    for (off) |x| try std.testing.expectEqual(@as(u8, 0), image.getPixel(x, 5).a);
}

test "each dash length has a unit of its own" {
    try expectDashes("5px,3px", &.{ 2, 8, 12, 17 }, &.{ 5, 7, 13, 15 });
    try expectDashes(" 5PX 3 ", &.{ 2, 8, 12, 17 }, &.{ 5, 7, 13, 15 });
    try expectDashes("3pc , .125in", &.{ 0, 47 }, &.{ 48, 59 });
    // Half of the diagonal of 60 by 10 over root two, which is 21.5.
    try expectDashes("50%", &.{ 0, 20, 44, 59 }, &.{ 22, 42 });
}

test "one bad dash length spoils the list" {
    inline for (.{ "5px,-3px", "-1", "5,wide", "5 3q", "5,,3", "5,", "", "5 1e99", "5-3", "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 -1" }) |list| {
        try expectDashes(list, &.{ 0, 5, 6, 7, 13, 30, 59 }, &.{});
        // The inherited list stands.
        try expectAlphas("<svg width='60' height='10'><g stroke-dasharray='10'><path d='M0 5H60' stroke='red' stroke-width='4' stroke-dasharray='" ++
            list ++ "'/></g></svg>", &.{ .{ 5, 5, 255 }, .{ 15, 5, 0 }, .{ 25, 5, 255 } });
    }
}

test "dashes are work before they are made" {
    // Ten thousand dashes and gaps that leave nothing to fill.
    const unseen = "<svg width='8' height='8'><path d='M0 5H100' stroke='red' stroke-dasharray='0 .01'/></svg>";
    try std.testing.expectError(error.RenderWorkLimitExceeded, root.renderSvg(gpa, unseen, null, null, .{ .max_raster_work = 100_000 }));
    var fits = try root.renderSvg(gpa, unseen, null, null, .{ .max_raster_work = 200_000 });
    fits.deinit();

    // A budget for a hundred polygons allocates no more than those.
    const dots = "<svg width='8' height='8'><path d='M0 5H100' stroke='red' stroke-linecap='square' stroke-dasharray='0 .01'/></svg>";
    var counting: std.testing.FailingAllocator = .init(gpa, .{});
    try std.testing.expectError(error.RenderWorkLimitExceeded, root.renderSvg(counting.allocator(), dots, null, null, .{ .max_raster_work = 2_500 }));
    try std.testing.expect(counting.allocated_bytes < 64 * 1024);
}

test "the outline of a stroke is bounded" {
    // Three segments with four corners each, and two discs with 256.
    const source = "<svg width='8' height='8'><path d='M0 0H9V9H0' fill='none' stroke='red' stroke-width='9000' stroke-linejoin='round'/></svg>";
    try std.testing.expectError(error.PointLimitExceeded, root.renderSvg(gpa, source, null, null, .{ .max_total_points = 4 }));
    var fits = try root.renderSvg(gpa, source, null, null, .{ .max_total_points = 9 });
    fits.deinit();
}

/// Whether a picture of `size` pixels shows the disc that touches its sides.
fn expectDisc(source: []const u8, size: u32) !void {
    errdefer std.debug.print("{s}\n", .{source});
    var image = try root.renderSvg(gpa, source, size, size, .{});
    defer image.deinit();
    const r = @as(f64, @floatFromInt(size)) / 2.0;
    for (0..size) |y| for (0..size) |x| {
        const dx = @as(f64, @floatFromInt(x)) + 0.5 - r;
        const dy = @as(f64, @floatFromInt(y)) + 0.5 - r;
        const distance = @sqrt(dx * dx + dy * dy);
        const alpha = image.getPixel(@intCast(x), @intCast(y)).a;
        errdefer std.debug.print("alpha {d} at ({d}, {d})\n", .{ alpha, x, y });
        // Half a pixel's diagonal, and a tenth of a pixel for the polygon.
        if (distance < r - 0.81) try std.testing.expectEqual(@as(u8, 255), alpha);
        if (distance > r + 0.81) try std.testing.expectEqual(@as(u8, 0), alpha);
    };
}

test "curves are smooth at the size they are drawn" {
    for ([_][]const u8{
        "<svg viewBox='0 0 1 1'><circle cx='.5' cy='.5' r='.5'/></svg>",
        "<svg viewBox='0 0 1 1'><rect width='1' height='1' rx='.5'/></svg>",
        "<svg viewBox='0 0 1 1'><path d='M0 .5A.5 .5 0 0 1 1 .5A.5 .5 0 0 1 0 .5'/></svg>",
        "<svg viewBox='0 0 1 1'><path d='M0 .5C0 .22386.22386 0 .5 0S1 .22386 1 .5.77614 1 .5 1 0 .77614 0 .5'/></svg>",
        // Transforms count as well as the viewBox.
        "<svg viewBox='0 0 8 8'><g transform='scale(2)'><g transform='rotate(30 2 2) scale(4)'><circle cx='.5' cy='.5' r='.5'/></g></g></svg>",
        "<svg viewBox='0 0 1 1'><path d='M.5 .5h0' stroke='red' stroke-linecap='round'/></svg>",
        "<svg viewBox='0 0 .001 .001'><circle cx='.0005' cy='.0005' r='.0005'/></svg>",
        "<svg viewBox='0 0 1 1'><clipPath id='c'><circle cx='.5' cy='.5' r='.5'/></clipPath><rect width='1' height='1' clip-path='url(#c)'/></svg>",
    }) |source| {
        try expectDisc(source, 512);
        try expectDisc(source, 48);
    }
}

test "round joins are smooth at the size they are drawn" {
    var image = try root.renderSvg(gpa, "<svg viewBox='0 0 1 1'><path d='M.5 1V.5H1' fill='none' stroke='red' stroke-width='.5' stroke-linejoin='round'/></svg>", 512, 512, .{});
    defer image.deinit();
    for (0..256) |y| for (0..256) |x| {
        const dx = 255.5 - @as(f64, @floatFromInt(x));
        const dy = 255.5 - @as(f64, @floatFromInt(y));
        const distance = @sqrt(dx * dx + dy * dy);
        const alpha = image.getPixel(@intCast(x), @intCast(y)).a;
        if (distance < 128 - 0.81) try std.testing.expectEqual(@as(u8, 255), alpha);
        if (distance > 128 + 0.81) try std.testing.expectEqual(@as(u8, 0), alpha);
    };
}

test "the number of lines in a curve is bounded at every scale" {
    for ([_]f32{ 0, -1, 1e-30, 1e30, std.math.floatMax(f32), std.math.inf(f32), std.math.nan(f32) }) |scale| {
        const curves = try path.parsePathData(gpa, "M0 0C0 9 9 9 9 0Q4 4 0 0", .{ .scale = scale });
        defer path.freeSubpaths(gpa, curves);
        try std.testing.expect(curves[0].points.len <= 1 + 2 * 64);
        const arc = try path.parsePathData(gpa, "M0 0A5 5 0 1 1 1 1", .{ .scale = scale });
        defer path.freeSubpaths(gpa, arc);
        try std.testing.expect(arc[0].points.len <= 1 + 4 * 64);
        const ellipse = try path.buildEllipse(gpa, 0, 0, 9, 5, .{ .scale = scale });
        defer path.freeSubpaths(gpa, ellipse);
        try std.testing.expect(ellipse[0].points.len >= 16 and ellipse[0].points.len <= 4 * 64);
    }
}

test "enlarging a picture does not run it out of points" {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    // 1500 curves need at most 17 lines each at their own size, and 64 at this one.
    try text.appendSlice(gpa, "<svg width='8' height='8'><path transform='scale(1e30)' d='M0 0");
    for (0..1500) |_| try text.appendSlice(gpa, "Q9 9 0 0");
    try text.appendSlice(gpa, "'/></svg>");
    var image = try root.renderSvg(gpa, text.items, null, null, .{});
    image.deinit();
}

test "running out of points drops no corner" {
    // Five pixels wide.
    const source = "<svg width='8' height='8'><path transform='scale(100000)' d='M0 0L.00005 0L.00005 .00005Z'/></svg>";
    try std.testing.expectError(error.PointLimitExceeded, root.renderSvg(gpa, source, null, null, .{ .max_total_points = 2 }));
    var image = try root.renderSvg(gpa, source, null, null, .{ .max_total_points = 3 });
    defer image.deinit();
    try std.testing.expectEqual(@as(u8, 255), image.getPixel(3, 1).a);
    try std.testing.expectEqual(@as(u8, 0), image.getPixel(1, 3).a);
}

test "the largest scale of a matrix" {
    const cases = .{
        .{ "rotate(30) scale(3 2)", 3.0 },
        .{ "scale(-5 2) rotate(77)", 5.0 },
        .{ "matrix(1 0 1 1 90 90)", 1.618034 },
        .{ "scale(0)", 0.0 },
        .{ "scale(1e30)", 1e30 },
    };
    inline for (cases) |case| {
        try std.testing.expectApproxEqRel(@as(f32, case[1]), Matrix.parseList(case[0]).largestScale(), 1e-5);
    }
}
