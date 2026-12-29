const std = @import("std");
const root = @import("root.zig");
const xml = root.xml;
const transform = root.transform;
const path = root.path;
const svg = root.svg;
const raster = root.raster;

test "transform parseList and inverse" {
    const m = transform.Matrix.parseList("translate(10, 20) scale(2, 3)");
    const p = m.apply(.{ .x = 5, .y = 4 });
    try std.testing.expectApproxEqAbs(@as(f32, 20.0), p.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 32.0), p.y, 1e-4);

    const inv = m.inverse().?;
    const back = inv.apply(p);
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), back.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), back.y, 1e-4);

    const rot = transform.Matrix.parseList("rotate(90)");
    const rp = rot.apply(.{ .x = 1, .y = 0 });
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), rp.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), rp.y, 1e-4);
}

test "xml entities comments and bounds" {
    const src =
        \\<?xml version="1.0"?>
        \\<!-- comment -->
        \\<svg width="10" height="10" data-label="a &amp; b &lt;c&gt;">
        \\  <![CDATA[ignored]]>
        \\  <rect x="0" y="0" width="10" height="10"/>
        \\</svg>
    ;
    var doc = try xml.parse(std.testing.allocator, src, .{});
    defer doc.deinit();
    const r = doc.nodes[doc.root.?];
    try std.testing.expectEqualStrings("a & b <c>", r.getAttr("data-label").?);

    // Malformed XML
    try std.testing.expectError(error.MalformedXml, xml.parse(std.testing.allocator, "<svg><rect></svg>", .{}));
    // Depth limit
    try std.testing.expectError(error.DepthLimitExceeded, xml.parse(std.testing.allocator, "<a><b><c/></b></a>", .{ .max_depth = 2 }));
    // Node limit
    try std.testing.expectError(error.NodeLimitExceeded, xml.parse(std.testing.allocator, "<a><b/><c/></a>", .{ .max_nodes = 2 }));
}

test "path commands including curves and arcs" {
    const d = "M 10 10 L 20 10 H 30 V 20 C 30 30 20 30 20 20 S 10 10 10 20 Q 5 25 10 30 T 20 30 A 10 10 0 0 1 30 40 Z";
    const subpaths = try path.parsePathData(std.testing.allocator, d, .{});
    defer path.freeSubpaths(std.testing.allocator, subpaths);
    try std.testing.expectEqual(@as(usize, 1), subpaths.len);
    try std.testing.expect(subpaths[0].closed);
    try std.testing.expect(subpaths[0].points.len > 15);
}

test "color parsing formats" {
    try std.testing.expectEqual(svg.Color{ .r = 255, .g = 0, .b = 0, .a = 255 }, svg.parseColor("#f00").?);
    try std.testing.expectEqual(svg.Color{ .r = 17, .g = 34, .b = 51, .a = 255 }, svg.parseColor("#112233").?);
    try std.testing.expectEqual(svg.Color{ .r = 17, .g = 34, .b = 51, .a = 128 }, svg.parseColor("#11223380").?);
    try std.testing.expectEqual(svg.Color{ .r = 10, .g = 20, .b = 30, .a = 128 }, svg.parseColor("rgba(10, 20, 30, 0.5)").?);
    try std.testing.expectEqual(svg.Color{ .r = 0, .g = 0, .b = 255, .a = 255 }, svg.parseColor("blue").?);
}

test "rounded rect fill and AA corners" {
    const src =
        \\<svg viewBox="0 0 40 40" width="40" height="40">
        \\  <rect x="4" y="4" width="32" height="32" rx="10" ry="10" fill="#ff0000"/>
        \\</svg>
    ;
    var img = try root.renderSvg(std.testing.allocator, src, null, null, .{});
    defer img.deinit();

    // Center is solid red
    const center = img.getPixel(20, 20);
    try std.testing.expectEqual(@as(u8, 255), center.r);
    try std.testing.expectEqual(@as(u8, 0), center.g);
    try std.testing.expectEqual(@as(u8, 255), center.a);

    // Outer corner at (5,5) is clipped out by rounded radius
    const corner = img.getPixel(5, 5);
    try std.testing.expectEqual(@as(u8, 0), corner.a);
}

test "evenodd donut hole" {
    const src =
        \\<svg viewBox="0 0 40 40" width="40" height="40">
        \\  <path fill="#00ff00" fill-rule="evenodd" d="M 4 4 H 36 V 36 H 4 Z M 12 12 H 28 V 28 H 12 Z"/>
        \\</svg>
    ;
    var img = try root.renderSvg(std.testing.allocator, src, null, null, .{});
    defer img.deinit();

    // Ring is green
    const ring = img.getPixel(8, 20);
    try std.testing.expectEqual(@as(u8, 255), ring.g);
    try std.testing.expectEqual(@as(u8, 255), ring.a);

    // Donut hole center is transparent
    const hole = img.getPixel(20, 20);
    try std.testing.expectEqual(@as(u8, 0), hole.a);
}

test "defs linearGradient and use with transform" {
    const src =
        \\<svg viewBox="0 0 60 30" width="60" height="30">
        \\  <defs>
        \\    <linearGradient id="grad" x1="0%" y1="0%" x2="100%" y2="0%">
        \\      <stop offset="0%" stop-color="#ff0000"/>
        \\      <stop offset="100%" stop-color="#0000ff"/>
        \\    </linearGradient>
        \\    <rect id="bar" x="0" y="0" width="24" height="20" fill="url(#grad)"/>
        \\  </defs>
        \\  <use href="#bar" x="2" y="5"/>
        \\  <g transform="translate(32, 5)">
        \\    <use href="#bar"/>
        \\  </g>
        \\</svg>
    ;
    var img = try root.renderSvg(std.testing.allocator, src, null, null, .{});
    defer img.deinit();

    // Left bar starts reddish, ends bluish
    const left_start = img.getPixel(4, 15);
    const left_end = img.getPixel(24, 15);
    try std.testing.expect(left_start.r > left_start.b);
    try std.testing.expect(left_end.b > left_end.r);
    try std.testing.expectEqual(@as(u8, 255), left_start.a);

    // Reused right bar also rendered
    const right_mid = img.getPixel(44, 15);
    try std.testing.expectEqual(@as(u8, 255), right_mid.a);
    try std.testing.expect(right_mid.r > 80 and right_mid.b > 80);
}

test "clipPath masks outside pixels" {
    const src =
        \\<svg viewBox="0 0 40 40" width="40" height="40">
        \\  <defs>
        \\    <clipPath id="c">
        \\      <rect x="0" y="0" width="20" height="40"/>
        \\    </clipPath>
        \\  </defs>
        \\  <rect x="0" y="0" width="40" height="40" fill="#0000ff" clip-path="url(#c)"/>
        \\</svg>
    ;
    var img = try root.renderSvg(std.testing.allocator, src, null, null, .{});
    defer img.deinit();

    try std.testing.expectEqual(@as(u8, 255), img.getPixel(10, 20).a);
    try std.testing.expectEqual(@as(u8, 0), img.getPixel(30, 20).a);
}

test "stroked dashed polyline with round caps" {
    const src =
        \\<svg viewBox="0 0 60 20" width="60" height="20">
        \\  <polyline points="4,10 56,10" fill="none" stroke="#ff0000" stroke-width="4" stroke-linecap="round" stroke-dasharray="10 10"/>
        \\</svg>
    ;
    var img = try root.renderSvg(std.testing.allocator, src, null, null, .{});
    defer img.deinit();

    // First dash (4..14) is drawn
    try std.testing.expectEqual(@as(u8, 255), img.getPixel(8, 10).r);
    try std.testing.expectEqual(@as(u8, 255), img.getPixel(8, 10).a);
    // Gap (14..24) center is empty
    try std.testing.expectEqual(@as(u8, 0), img.getPixel(19, 10).a);
    // Second dash (24..34) is drawn
    try std.testing.expectEqual(@as(u8, 255), img.getPixel(29, 10).a);
}

test "icon with arcs and inline style" {
    const src =
        \\<svg viewBox="0 0 32 32" width="32" height="32">
        \\  <path style="fill:#0080ff;fill-opacity:0.5" d="M 16 4 A 12 12 0 1 1 15.99 4 Z"/>
        \\</svg>
    ;
    var img = try root.renderSvg(std.testing.allocator, src, null, null, .{});
    defer img.deinit();

    const mid = img.getPixel(16, 16);
    try std.testing.expect(mid.a > 100 and mid.a < 150);
    try std.testing.expect(mid.b > 200);
    try std.testing.expectEqual(@as(u8, 0), img.getPixel(1, 1).a);
}

test "negative tests: use cycle and huge dimensions" {
    const cycle_src =
        \\<svg viewBox="0 0 20 20" width="20" height="20">
        \\  <defs>
        \\    <g id="a"><use href="#b"/></g>
        \\    <g id="b"><use href="#a"/></g>
        \\  </defs>
        \\  <use href="#a"/>
        \\</svg>
    ;
    try std.testing.expectError(error.UseCycleDetected, root.renderSvg(std.testing.allocator, cycle_src, null, null, .{}));

    const huge_vb =
        \\<svg viewBox="0 0 999999 999999" width="20" height="20">
        \\  <rect width="10" height="10" fill="red"/>
        \\</svg>
    ;
    try std.testing.expectError(error.DimensionLimitExceeded, root.renderSvg(std.testing.allocator, huge_vb, null, null, .{}));

    const normal =
        \\<svg viewBox="0 0 10 10" width="10" height="10">
        \\  <rect width="10" height="10" fill="red"/>
        \\</svg>
    ;
    try std.testing.expectError(error.DimensionLimitExceeded, root.renderSvg(std.testing.allocator, normal, 9999, 10, .{}));
}

test "FailingAllocator OOM sweep produces zero leaks" {
    const src =
        \\<svg viewBox="0 0 32 32" width="32" height="32">
        \\  <defs>
        \\    <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
        \\      <stop offset="0" stop-color="red"/>
        \\      <stop offset="1" stop-color="blue"/>
        \\    </linearGradient>
        \\  </defs>
        \\  <rect x="2" y="2" width="28" height="28" rx="4" fill="url(#g)" stroke="black" stroke-width="2"/>
        \\</svg>
    ;
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var img = try root.renderSvg(allocator, src, 24, 24, .{});
            defer img.deinit();
        }
    }.run, .{});
}

test "numbers without sense end in a picture or an error" {
    const documents = [_][]const u8{
        "<svg width='#' height='#'><rect width='5' height='5'/></svg>",
        "<svg viewBox='# # # #'><rect width='5' height='5'/></svg>",
        "<svg width='20' height='20'><circle r='#'/><ellipse cx='#' cy='#' rx='#' ry='5' stroke='red' stroke-width='#'/></svg>",
        "<svg width='20' height='20'><rect x='#' y='#' width='#' height='#' rx='#' ry='#' opacity='#'/></svg>",
        "<svg width='20' height='20'><line x1='#' y1='#' x2='9' y2='9' stroke='red' stroke-dasharray='# 1' stroke-dashoffset='#'/></svg>",
        "<svg width='20' height='20'><path d='M0 0Q# # 9 9Z'/><path d='M0 0C# # 1 1 # #Z'/><path d='M0 0A# # # 0 1 9 #Z'/></svg>",
        "<svg width='20' height='20'><path d='M0 0L# 20L20 -#L-# 7Z' stroke='red' stroke-width='3' stroke-miterlimit='#'/></svg>",
        "<svg width='20' height='20'><g transform='matrix(# # # # # #)'><path d='M0 0L9 9L0 9'/></g></svg>",
        "<svg width='20' height='20'><g transform='scale(#) rotate(#) skewX(#)'><circle r='#'/></g></svg>",
        "<svg width='20' height='20'><linearGradient id='g' x1='#' x2='#'><stop offset='#' stop-color='rgb(#,#,#)'/><stop offset='1' stop-opacity='#'/></linearGradient><rect width='9' height='9' fill='url(#g)'/></svg>",
    };
    for (documents) |document| for ([_][]const u8{ "2e9", "-2e9", "1e19", "3e38", "-3e38", "1e39", "-1e39", "1e-40" }) |number| {
        // The reference to the gradient keeps its mark.
        const marked = try std.mem.replaceOwned(u8, std.testing.allocator, document, "url(#g)", "url(\x01g)");
        defer std.testing.allocator.free(marked);
        const text = try std.mem.replaceOwned(u8, std.testing.allocator, marked, "#", number);
        defer std.testing.allocator.free(text);
        std.mem.replaceScalar(u8, text, 1, '#');
        errdefer std.debug.print("{s}\n", .{text});
        var image = root.renderSvg(std.testing.allocator, text, null, null, .{}) catch |err| switch (err) {
            error.DimensionLimitExceeded, error.InvalidViewBox => continue,
            // The length of this one dashed line does not fit.
            error.PointLimitExceeded => if (std.mem.eql(u8, number, "3e38") and std.mem.find(u8, text, "dasharray") != null) continue else return err,
            else => return err,
        };
        image.deinit();
    };
}

test "a circle larger than any picture covers it" {
    var image = try root.renderSvg(std.testing.allocator, "<svg width='8' height='8'><circle r='1e19' fill='#f00'/></svg>", null, null, .{});
    defer image.deinit();
    try std.testing.expectEqual(@as(u8, 255), image.getPixel(4, 4).a);
}

test "percentages of shapes refer to the picture" {
    const a = std.testing.allocator;
    // The rectangle takes the right half and the lower three quarters; the radius of the circle is a
    // tenth of the 100 that lie between the width and the height.
    const source = "<svg viewBox='0 0 140 20'><rect x='50%' y='25%' width='50%' height='100%' fill='#f00'/><circle cx='25%' cy='50%' r='5%' fill='#0f0'/></svg>";
    var image = try root.renderSvg(a, source, 140, 20, .{});
    defer image.deinit();
    for ([_]struct { u32, u32, [2]u8 }{
        .{ 71, 6, .{ 255, 0 } },  .{ 139, 19, .{ 255, 0 } }, .{ 68, 10, .{ 0, 0 } }, .{ 71, 3, .{ 0, 0 } },
        .{ 35, 10, .{ 0, 255 } }, .{ 31, 10, .{ 0, 255 } },  .{ 28, 10, .{ 0, 0 } }, .{ 35, 16, .{ 0, 0 } },
    }) |case| {
        const p = image.getPixel(case[0], case[1]);
        try std.testing.expectEqual(case[2], [2]u8{ p.r, p.g });
    }
}

test "a document says which of its sizes it has" {
    const a = std.testing.allocator;
    const cases = [_]struct { []const u8, ?f32, ?f32, f32, f32 }{
        .{ "<svg/>", null, null, 100, 100 },
        .{ "<svg viewBox='0 0 40 10'/>", null, null, 40, 10 },
        .{ "<svg viewBox='0 0 40 10' width='80'/>", 80, null, 80, 20 },
        .{ "<svg viewBox='0 0 40 10' width='100%' height='5'/>", null, 5, 20, 5 },
        .{ "<svg viewBox='0 0 40 10' width='7' height='5'/>", 7, 5, 7, 5 },
    };
    for (cases) |case| {
        var doc = try root.svg.parseDocument(a, case[0], .{});
        defer doc.deinit();
        try std.testing.expectEqual(case[1], doc.natural_width);
        try std.testing.expectEqual(case[2], doc.natural_height);
        try std.testing.expectEqual([2]f32{ case[3], case[4] }, .{ doc.width, doc.height });
    }
}

test {
    _ = @import("trig.zig");
    _ = @import("path_tests.zig");
    _ = @import("render_tests.zig");
    _ = @import("stroke_tests.zig");
    _ = @import("group_tests.zig");
    _ = @import("parse_tests.zig");
    _ = @import("hostile_tests.zig");
    _ = @import("hash_tests.zig");
}
