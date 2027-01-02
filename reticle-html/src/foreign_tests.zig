const std = @import("std");
const foreign = @import("foreign.zig");
const tree = @import("tree.zig");

const testing = std.testing;

fn expectElement(doc: *const tree.Document, id: tree.NodeId, ns: tree.Namespace, tag: []const u8) !void {
    try testing.expect(id != tree.none);
    try testing.expect(doc.isElementInNs(id, ns, tag));
}

test "foreign qualified attributes retain their names and acquire only the specified namespaces" {
    const names = [_][]const u8{
        "xlink:actuate", "xlink:arcrole", "xlink:href",  "xlink:role",
        "xlink:show",    "xlink:title",   "xlink:type",  "xml:lang",
        "xml:space",     "xmlns",         "xmlns:xlink", "xml:base",
        "xmlns:other",   "xlink:other",   "href",
    };
    const attrs = " xlink:actuate=a xlink:arcrole=b xlink:href=c xlink:role=d" ++
        " xlink:show=e xlink:title=f xlink:type=g xml:lang=h xml:space=i" ++
        " xmlns=j xmlns:xlink=k xml:base=l xmlns:other=m xlink:other=n href=o";
    const cases = [_]struct { source: []const u8, ns: tree.Namespace, root: []const u8, child: []const u8 }{
        .{ .source = "<svg" ++ attrs ++ "><g" ++ attrs ++ " /></svg>", .ns = .svg, .root = "svg", .child = "g" },
        .{ .source = "<math" ++ attrs ++ "><mrow" ++ attrs ++ " /></math>", .ns = .mathml, .root = "math", .child = "mrow" },
    };
    for (cases) |case| {
        var doc = try tree.parse(testing.allocator, case.source, .{});
        defer doc.deinit();
        for ([_][]const u8{ case.root, case.child }) |tag| {
            const id = doc.findFirst(tag).?;
            const node = doc.get(id);
            const namespaces = doc.namespaces.get(id).?;
            try testing.expectEqualStrings(foreign.namespaceUri(case.ns), namespaces.element);
            try testing.expectEqual(names.len, node.attrs.len);
            try testing.expectEqual(names.len, namespaces.attributes.len);
            for (names, node.attrs, namespaces.attributes, 0..) |name, attr, uri, i| {
                try testing.expectEqualStrings(name, attr.name);
                const expected_uri = if (i < 7)
                    "http://www.w3.org/1999/xlink"
                else if (i < 9)
                    "http://www.w3.org/XML/1998/namespace"
                else if (i < 11)
                    "http://www.w3.org/2000/xmlns/"
                else
                    "";
                try testing.expectEqualStrings(expected_uri, uri);
            }
            try testing.expectEqualStrings("c", doc.getAttr(id, "xlink:href").?);
            try testing.expectEqualStrings("o", doc.getAttr(id, "href").?);
        }
    }
    var html_doc = try tree.parse(testing.allocator, "<p" ++ attrs ++ ">", .{});
    defer html_doc.deinit();
    try testing.expect(html_doc.namespaces.get(html_doc.findFirst("p").?) == null);
}

test "foreign SVG names and attributes and MathML definitionURL use the adjustment tables" {
    for (foreign.svg_tag_adjustments) |entry| {
        const source = try std.fmt.allocPrint(testing.allocator, "<svg><{s}></{s}><circle/></svg>", .{ entry.lower, entry.lower });
        defer testing.allocator.free(source);
        var doc = try tree.parse(testing.allocator, source, .{});
        defer doc.deinit();
        const svg = doc.findFirst("svg").?;
        try expectElement(&doc, doc.get(svg).first_child, .svg, entry.adjusted);
        try testing.expectEqual(svg, doc.get(doc.findFirst("circle").?).parent);
    }
    for (foreign.svg_attr_adjustments) |entry| {
        const source = try std.fmt.allocPrint(testing.allocator, "<svg {s}=root><g {s}=child /></svg>", .{ entry.lower, entry.lower });
        defer testing.allocator.free(source);
        var doc = try tree.parse(testing.allocator, source, .{});
        defer doc.deinit();
        try testing.expectEqualStrings("root", doc.getAttr(doc.findFirst("svg").?, entry.adjusted).?);
        try testing.expectEqualStrings("child", doc.getAttr(doc.findFirst("g").?, entry.adjusted).?);
    }
    var math = try tree.parse(testing.allocator, "<math definitionurl=root><mrow definitionurl=child></mrow></math>", .{});
    defer math.deinit();
    try testing.expectEqualStrings("root", math.getAttr(math.findFirst("math").?, "definitionURL").?);
    try testing.expectEqualStrings("child", math.getAttr(math.findFirst("mrow").?, "definitionURL").?);
}

test "foreign fragment breakouts process HTML then resume the context namespace" {
    for ([_]tree.FragmentContext{
        .{ .tag = "path", .namespace = .svg },
        .{ .tag = "math", .namespace = .mathml },
    }) |context| {
        for ([_][]const u8{ "<p></p><custom/>", "</p><custom/>", "</br><custom/>" }) |source| {
            var doc = try tree.parseFragment(testing.allocator, source, context, .{});
            defer doc.deinit();
            const first = doc.get(doc.root).first_child;
            try expectElement(&doc, first, .html, if (std.mem.startsWith(u8, source, "</br>")) "br" else "p");
            try expectElement(&doc, doc.get(first).next_sibling, context.namespace, "custom");
        }
        var doc = try tree.parseFragment(testing.allocator, "<body><custom/>", context, .{});
        defer doc.deinit();
        try expectElement(&doc, doc.get(doc.root).first_child, context.namespace, "custom");
    }
    var doc = try tree.parseFragment(testing.allocator, "<g></path>X", .{ .tag = "path", .namespace = .svg }, .{});
    defer doc.deinit();
    const g = doc.get(doc.root).first_child;
    try expectElement(&doc, g, .svg, "g");
    try testing.expectEqualStrings("X", doc.get(doc.get(g).first_child).text);
}

test "unmatched foreign end tags reach the HTML fragment root" {
    var doc = try tree.parseFragment(testing.allocator, "<p><b></p><g></b><i>x", .{ .tag = "svg", .namespace = .svg }, .{});
    defer doc.deinit();
    const p = doc.get(doc.root).first_child;
    try expectElement(&doc, doc.get(p).first_child, .html, "b");
    const g = doc.get(p).next_sibling;
    try expectElement(&doc, g, .svg, "g");
    // The end tag removed b from the active formatting list before i broke out.
    const i = doc.get(g).next_sibling;
    try expectElement(&doc, i, .html, "i");
    try testing.expectEqualStrings("x", doc.get(doc.get(i).first_child).text);
}

test "foreign font breakouts require a color face or size attribute" {
    for ([_][]const u8{ "color", "face", "size" }) |attr| {
        const source = try std.fmt.allocPrint(testing.allocator, "<font {s}></font><custom/>", .{attr});
        defer testing.allocator.free(source);
        var doc = try tree.parseFragment(testing.allocator, source, .{ .tag = "path", .namespace = .svg }, .{});
        defer doc.deinit();
        try expectElement(&doc, doc.findFirst("font").?, .html, "font");
        try expectElement(&doc, doc.findFirst("custom").?, .svg, "custom");
    }
    var doc = try tree.parseFragment(testing.allocator, "<font weight=bold></font>", .{ .tag = "path", .namespace = .svg }, .{});
    defer doc.deinit();
    try expectElement(&doc, doc.findFirst("font").?, .svg, "font");
}

test "foreign breakouts stop at HTML and MathML text integration points" {
    const cases = [_]struct { source: []const u8, parent: []const u8 }{
        .{ .source = "<svg><foreignObject><svg><g><p>x", .parent = "foreignObject" },
        .{ .source = "<math><mi><svg><g><p>x", .parent = "mi" },
    };
    for (cases) |case| {
        var doc = try tree.parse(testing.allocator, case.source, .{});
        defer doc.deinit();
        const p = doc.findFirst("p").?;
        try expectElement(&doc, p, .html, "p");
        try testing.expectEqual(doc.findFirst(case.parent).?, doc.get(p).parent);
    }
    for ([_][]const u8{ "<svg><g></p><custom/>", "<svg><g></br><custom/>" }) |source| {
        var doc = try tree.parse(testing.allocator, source, .{});
        defer doc.deinit();
        const custom = doc.findFirst("custom").?;
        try expectElement(&doc, custom, .html, "custom");
        try testing.expectEqual(doc.body_id, doc.get(custom).parent);
    }
}

test "foreign integration points select the HTML rules and preserve MathML exceptions" {
    for ([_][]const u8{ "foreignObject", "desc", "title" }) |tag| {
        var doc = try tree.parseFragment(testing.allocator, "<custom>x</custom>", .{ .tag = tag, .namespace = .svg }, .{});
        defer doc.deinit();
        try expectElement(&doc, doc.findFirst("custom").?, .html, "custom");
    }
    for ([_][]const u8{ "mi", "mo", "mn", "ms", "mtext" }) |tag| {
        var doc = try tree.parseFragment(testing.allocator, "<mglyph/><malignmark/><custom>x</custom>", .{ .tag = tag, .namespace = .mathml }, .{});
        defer doc.deinit();
        try expectElement(&doc, doc.findFirst("mglyph").?, .mathml, "mglyph");
        try expectElement(&doc, doc.findFirst("malignmark").?, .mathml, "malignmark");
        try expectElement(&doc, doc.findFirst("custom").?, .html, "custom");
    }
    for ([_]?[]const u8{ null, "text/html", "APPLICATION/XHTML+XML", "text/xml" }) |encoding| {
        var doc = try tree.parseFragment(testing.allocator, "<custom></custom><svg/>", .{ .tag = "annotation-xml", .namespace = .mathml, .encoding = encoding }, .{});
        defer doc.deinit();
        const ns: tree.Namespace = if (encoding != null and !std.mem.eql(u8, encoding.?, "text/xml")) .html else .mathml;
        try expectElement(&doc, doc.findFirst("custom").?, ns, "custom");
        try expectElement(&doc, doc.findFirst("svg").?, .svg, "svg");
    }
}
