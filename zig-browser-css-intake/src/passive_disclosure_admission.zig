//! Inferred opt-in for the stand-alone static disclosure owner only.
//! Does not change a DOM, decide an open group, or grant paint/activation.
const std = @import("std");
const dom = @import("dom");
const input = @import("indexed_source.zig");

pub fn hasNamedHtmlOwner(doc: dom.Document, indexes: []const input.NodeInfo) bool {
    if (doc.nodes.len != indexes.len) return false;
    for (doc.nodes, indexes) |node, info| {
        if (node.kind != .element or !dom.eq(node.value, "details")) continue;
        const element = info.element orelse continue;
        if (element.xml_names) continue;
        for (element.attributes) |attr| {
            if (!dom.eq(attr.name, "name")) continue;
            if (attr.value.len != 0) return true;
            break;
        }
    }
    return false;
}

test "independent passive disclosure gate sees only nonempty HTML details ownership" {
    var nodes = [_]dom.Node{.{ .kind = .element, .parent = null, .value = "details" }};
    const doc: dom.Document = .{ .nodes = &nodes };
    const explicit_name = [_]input.NodeInfo{.{ .element = .{
        .tag = "details",
        .attributes = &.{.{ .name = "name", .value = "owner" }},
    } }};
    const empty_name = [_]input.NodeInfo{.{ .element = .{
        .tag = "details",
        .attributes = &.{.{ .name = "name" }},
    } }};
    var foreign_projection = explicit_name;
    foreign_projection[0].element.?.xml_names = true;
    try std.testing.expect(!hasNamedHtmlOwner(doc, &.{}));
    try std.testing.expect(!hasNamedHtmlOwner(doc, &empty_name));
    try std.testing.expect(!hasNamedHtmlOwner(doc, &foreign_projection));
    try std.testing.expect(hasNamedHtmlOwner(doc, &explicit_name));
    nodes[0].value = "summary";
    try std.testing.expect(!hasNamedHtmlOwner(doc, &explicit_name));
}

test "strict named disclosure index decodes ordinary numeric reference identity" {
    const source_attrs = @import("source_attributes.zig");
    const cascade = @import("cascade");
    var storage: [8]cascade.Attribute = undefined;
    var decoded: [32]u8 = undefined;
    var sink: source_attrs.AttributeBuffer = .{ .storage = &storage, .decoded = &decoded };
    const markup = "<details name=\"&#x74;opic\" open>";
    const parsed = try source_attrs.opening(markup, markup[1..8], &sink);
    try std.testing.expectEqual(@as(usize, markup.len), parsed.after);
    try std.testing.expectEqual(@as(usize, 2), sink.used);
    try std.testing.expectEqualStrings("name", storage[0].name);
    try std.testing.expectEqualStrings("topic", storage[0].value);
    try std.testing.expectEqualStrings("open", storage[1].name);
}
