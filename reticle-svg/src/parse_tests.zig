//! Transforms, colors, lengths and XML.

const std = @import("std");
const root = @import("root.zig");
const xml = root.xml;
const svg = root.svg;
const trig = @import("trig.zig");
const Matrix = root.transform.Matrix;

const gpa = std.testing.allocator;

fn expectMaps(list: []const u8, from: [2]f32, to: [2]f32) !void {
    errdefer std.debug.print("{s}\n", .{list});
    const p = Matrix.parseList(list).apply(.{ .x = from[0], .y = from[1] });
    try std.testing.expectApproxEqAbs(to[0], p.x, 1e-4);
    try std.testing.expectApproxEqAbs(to[1], p.y, 1e-4);
}

test "each transform function" {
    try expectMaps("translate(3)", .{ 1, 1 }, .{ 4, 1 });
    try expectMaps("translate(3,4)", .{ 1, 1 }, .{ 4, 5 });
    try expectMaps("scale(2)", .{ 1, 3 }, .{ 2, 6 });
    try expectMaps("scale(2 -3)", .{ 1, 3 }, .{ 2, -9 });
    try expectMaps("rotate(90)", .{ 1, 0 }, .{ 0, 1 });
    try expectMaps("rotate(90, 10, 10)", .{ 20, 10 }, .{ 10, 20 });
    try expectMaps("skewX(45)", .{ 0, 1 }, .{ 1, 1 });
    try expectMaps("skewY(45)", .{ 1, 0 }, .{ 1, 1 });
    try expectMaps("matrix(1 2 3 4 5 6)", .{ 1, 1 }, .{ 9, 12 });
    try expectMaps("matrix(1 2 3)", .{ 1, 1 }, .{ 1, 1 });
    try expectMaps("nonsense(4) translate(1)", .{ 1, 1 }, .{ 2, 1 });
}

test "transforms compose from left to right" {
    try expectMaps("translate(10,0) scale(2)", .{ 1, 0 }, .{ 12, 0 });
    try expectMaps("scale(2) translate(10,0)", .{ 1, 0 }, .{ 22, 0 });
    try expectMaps("translate(10 0),rotate(90)", .{ 1, 0 }, .{ 10, 1 });
    try expectMaps("rotate(90) translate(10 0)", .{ 1, 0 }, .{ 0, 11 });
}

test "a singular matrix has no inverse" {
    try std.testing.expect(Matrix.parseList("scale(0)").inverse() == null);
    try std.testing.expect(Matrix.parseList("matrix(1 1 1 1 0 0)").inverse() == null);
}

test "trigonometry has these exact bytes on every target" {
    const cases = [_]struct { u32, u32, u32, u32 }{
        .{ 0x00000000, 0x00000000, 0x3f800000, 0x00000000 }, // 0
        .{ 0x3f060a92, 0x3f000000, 0x3f5db3d7, 0x3f13cd3a }, // pi/6
        .{ 0x3fc90fdb, 0x3f800000, 0xb33bbd2e, 0xcbae8a4a }, // pi/2
        .{ 0x40490fdb, 0xb3bbbd2e, 0xbf800000, 0x33bbbd2f }, // pi
        .{ 0x40c90fdb, 0x343bbd2e, 0x3f800000, 0x343bbd2f }, // 2 pi
        .{ 0x42c80000, 0xbf01a12e, 0x3f5cc0ee, 0xbf1653a7 }, // 100
    };
    for (cases) |case| {
        const x: f32 = @bitCast(case[0]);
        try std.testing.expectEqual(case[1], @as(u32, @bitCast(trig.sin(x))));
        try std.testing.expectEqual(case[2], @as(u32, @bitCast(trig.cos(x))));
        try std.testing.expectEqual(case[3], @as(u32, @bitCast(trig.tan(x))));
    }
}

test "trigonometry agrees with double precision" {
    var i: i32 = -20_000;
    while (i <= 20_000) : (i += 1) {
        const x: f32 = @as(f32, @floatFromInt(i)) * 0.01;
        const wide: f64 = x;
        // The double precision sine of the compiler serves as the reference.
        try std.testing.expectApproxEqAbs(@as(f32, @floatCast(@sin(wide))), trig.sin(x), 1e-6);
        try std.testing.expectApproxEqAbs(@as(f32, @floatCast(@cos(wide))), trig.cos(x), 1e-6);
    }
    for ([_]f32{ 1e9, -1e19, 3e38 }) |huge| {
        try std.testing.expect(@abs(trig.sin(huge)) <= 1.0 and @abs(trig.cos(huge)) <= 1.0);
    }
    for ([_]f32{ std.math.inf(f32), -std.math.inf(f32), std.math.nan(f32) }) |none| {
        try std.testing.expect(std.math.isNan(trig.sin(none)));
        try std.testing.expect(std.math.isNan(trig.cos(none)));
        try std.testing.expect(std.math.isNan(trig.tan(none)));
    }
}

test "lengths and units" {
    try std.testing.expectEqual(@as(?f32, 4), svg.parseLength(" 4px "));
    try std.testing.expectEqual(@as(?f32, 96), svg.parseLength("1in"));
    try std.testing.expectEqual(@as(?f32, 16), svg.parseLength("1pc"));
    try std.testing.expectEqual(@as(?f32, 0.5), svg.parseLength("50%"));
    try std.testing.expectEqual(@as(?f32, 10), svg.parseLengthOf("50%", 20));
    try std.testing.expectEqual(@as(?f32, 50), svg.parseLengthOf("50", 20));
    try std.testing.expectEqual(@as(?f32, null), svg.parseLength("wide"));
    try std.testing.expectEqual(@as(?f32, null), svg.parseLength("nan"));
    try std.testing.expectEqual(@as(?f32, null), svg.parseLength("inf"));
}

test "bytes are rounded and clamped" {
    try std.testing.expectEqual(@as(u8, 0), svg.toByte(-1));
    try std.testing.expectEqual(@as(u8, 0), svg.toByte(std.math.nan(f32)));
    try std.testing.expectEqual(@as(u8, 128), svg.toByte(127.5));
    try std.testing.expectEqual(@as(u8, 255), svg.toByte(std.math.inf(f32)));
}

test "colors that are not colors" {
    for ([_][]const u8{ "", "#", "#12", "#12345", "#ggg", "rgb(1,2)", "rgb()", "nocolor" }) |text| {
        try std.testing.expect(svg.parseColor(text) == null);
    }
    try std.testing.expectEqual(svg.Color{ .r = 255, .g = 128, .b = 0 }, svg.parseColor("rgb(100%, 50.1%, 0%)").?);
    try std.testing.expectEqual(svg.Color{ .r = 255, .g = 0, .b = 0, .a = 68 }, svg.parseColor("#f004").?);
}

test "color names and functions of CSS" {
    const cases = .{
        .{ "crimson", 220, 20, 60, 255 },
        .{ "LightBlue", 173, 216, 230, 255 },
        .{ "rebeccapurple", 102, 51, 153, 255 },
        .{ "transparent", 0, 0, 0, 0 },
        .{ "rgb(1 2 3 / 50%)", 1, 2, 3, 128 },
        .{ "rgba(1, 2, 3, 50%)", 1, 2, 3, 128 },
        .{ "rgba(1, 2, 3, 0.2)", 1, 2, 3, 51 },
        .{ "hsl(120 100% 50%)", 0, 255, 0, 255 },
        .{ "hsla(240, 100%, 50%, .5)", 0, 0, 255, 128 },
    };
    inline for (cases) |c| {
        try std.testing.expectEqual(svg.Color{ .r = c[1], .g = c[2], .b = c[3], .a = c[4] }, svg.parseColor(c[0]).?);
    }
}

test "only comments and instructions follow the root" {
    for ([_][]const u8{
        "<svg/><svg/>",
        "<svg></svg> <g id='a'/>",
        "<svg/>text",
        "<svg/>\n .",
        "<svg/> &amp; <!-- a -->",
        "<svg/><!-- a -->b",
        "<svg/><![CDATA[a]]>",
        "<svg/><!DOCTYPE svg>",
    }) |source| {
        errdefer std.debug.print("{s}\n", .{source});
        try std.testing.expectError(error.MalformedXml, xml.parse(gpa, source, .{}));
    }
    var doc = try xml.parse(gpa, "<!-- a --><svg/> \r\n\t<!-- <b/> --><?c <d/> ?>\n", .{});
    defer doc.deinit();
    try std.testing.expectEqual(@as(usize, 1), doc.nodes.len);
}

test "xml entities" {
    var doc = try xml.parse(gpa,
        \\<svg a="&#65;&#x42;&quot;&apos;" b="&foo; & &; &#xD800;" c="&&&amp;"/>
    , .{});
    defer doc.deinit();
    const node = doc.nodes[doc.root.?];
    try std.testing.expectEqualStrings("AB\"'", node.getAttr("a").?);
    try std.testing.expectEqualStrings("&foo; & &; \u{FFFD}", node.getAttr("b").?);
    try std.testing.expectEqualStrings("&&&", node.getAttr("c").?);
}

test "a long run of ampersands is read once" {
    const length = 256 * 1024;
    const source = try gpa.alloc(u8, length);
    defer gpa.free(source);
    @memset(source, '&');
    const head = "<a b='";
    const tail = ";'/>";
    @memcpy(source[0..head.len], head);
    @memcpy(source[length - tail.len ..], tail);
    var doc = try xml.parse(gpa, source, .{});
    defer doc.deinit();
    try std.testing.expectEqual(length - head.len - tail.len + 1, doc.nodes[0].getAttr("b").?.len);
}

test "xml prologue, doctype and tree links" {
    var doc = try xml.parse(gpa,
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "x.dtd" [ <!ENTITY a "b"> ]>
        \\<svg ><a/><b k = 'v' ></b ></svg>
    , .{});
    defer doc.deinit();
    try std.testing.expectEqual(@as(usize, 3), doc.nodes.len);
    try std.testing.expectEqual(@as(?usize, 1), doc.nodes[0].first_child);
    try std.testing.expectEqual(@as(?usize, 2), doc.nodes[0].last_child);
    try std.testing.expectEqual(@as(?usize, 2), doc.nodes[1].next_sibling);
    try std.testing.expectEqualStrings("v", doc.nodes[2].getAttr("k").?);
}

test "malformed xml" {
    for ([_][]const u8{
        "<",
        "<svg",
        "<svg>",
        "<svg/",
        "<svg a>",
        "<svg a=>",
        "<svg a=1>",
        "<svg a=\"1>",
        "<svg a='1\">",
        "<svg =''/>",
        "<svg></g></svg>",
        "<svg></svg",
        "</svg>",
        "<svg/></svg>",
        "< svg/>",
        "<svg/><",
        "<svg><!-- </svg>",
        "<svg><![CDATA[ </svg>",
        "<?xml <svg/>",
        "<!DOCTYPE <svg/>",
    }) |source| {
        errdefer std.debug.print("{s}\n", .{source});
        try std.testing.expectError(error.MalformedXml, xml.parse(gpa, source, .{}));
    }
}

test "documents without an svg root" {
    for ([_][]const u8{ "", "text", "<!-- only -->", "<html/>", "<g><svg/></g>" }) |source| {
        try std.testing.expectError(error.MissingSvgRoot, root.svg.parseDocument(gpa, source, .{}));
    }
}

test "xml limits" {
    try std.testing.expectError(error.InputTooLarge, xml.parse(gpa, "<svg/>", .{ .max_input_bytes = 5 }));
    try std.testing.expectError(error.AttrLimitExceeded, xml.parse(gpa, "<a b='' c=''/>", .{ .max_attrs_per_node = 1 }));
    try std.testing.expectError(error.DepthLimitExceeded, xml.parse(gpa, "<a><a><a><a/></a></a></a>", .{ .max_depth = 3 }));
    var deepest = try xml.parse(gpa, "<a><a><a/></a></a>", .{ .max_depth = 3 });
    deepest.deinit();
}
