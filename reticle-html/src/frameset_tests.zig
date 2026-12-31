const std = @import("std");
const tree = @import("tree.zig");
const serialize = @import("serialize.zig");
const allocator = std.testing.allocator;

fn expectTree(doc: *const tree.Document, expected: []const u8) !void {
    const actual = try serialize.serializeInnerHtml(allocator, doc, doc.root, .{});
    defer allocator.free(actual);
    try std.testing.expectEqualStrings(expected, actual);
}

test "a frameset replaces an implied body and its open descendants" {
    for ([_][]const u8{
        "<div><p> \t<frameset><frame>",
        "<input type=HiDdEn><frameset><frame>",
        "<noembed>fallback</noembed><frameset><frame>",
        "<svg><foreignObject><div><frameset><frame>",
    }) |input| {
        var doc = try tree.parse(allocator, input, .{});
        defer doc.deinit();
        try std.testing.expect(doc.isElement(doc.body_id, "frameset"));
        try std.testing.expectEqual(doc.html_id, doc.get(doc.body_id).parent);
        try expectTree(&doc, "<html><head></head><frameset><frame></frameset></html>");
    }
}

test "a frameset cannot replace an explicit body or displace body content" {
    for ([_][2][]const u8{
        .{ "<body><frameset><frame>", "" },
        .{ "<div><body><frameset>", "<div></div>" },
        .{ "<p>x<frameset><frame>", "<p>x</p>" },
        .{ "<input><frameset>", "<input>" },
        .{ "<iframe></iframe><frameset>", "<iframe></iframe>" },
    }) |case| {
        var doc = try tree.parse(allocator, case[0], .{});
        defer doc.deinit();
        try std.testing.expect(doc.isElement(doc.body_id, "body"));
        const body = try serialize.serializeInnerHtml(allocator, &doc, doc.body_id, .{});
        defer allocator.free(body);
        try std.testing.expectEqualStrings(case[1], body);
    }
}

test "frameset modes filter mixed text and restore the mode after noframes" {
    const input = "<frameset>a b\tc<noframes><b>&amp;</noframes><frame></frameset>" ++
        "x\ny<noframes>A</noframes><!--in--></html><html lang=en>z w<noframes>B</noframes><!--out-->";
    var doc = try tree.parse(allocator, input, .{});
    defer doc.deinit();
    try std.testing.expect(doc.findFirst("b") == null);
    try expectTree(&doc, "<html lang=\"en\"><head></head><frameset> \t<noframes><b>&amp;</noframes><frame></frameset>" ++
        "\n<noframes>A</noframes><!--in--> <noframes>B</noframes></html><!--out-->");
}

test "fragment contexts keep their frameset insertion rules" {
    var body = try tree.parseFragment(allocator, "<span><frameset><frame>x", .{ .tag = "body" }, .{});
    defer body.deinit();
    try expectTree(&body, "<span>x</span>");
    var frameset = try tree.parseFragment(allocator, "<frameset></frameset></frameset><frame>", .{ .tag = "frameset" }, .{});
    defer frameset.deinit();
    try expectTree(&frameset, "<frameset></frameset><frame>");
}
