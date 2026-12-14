//! Immutable source authority for a simple ordinary recovered text leaf.
//! Layout remains responsible for measuring glyphs and choosing breaks.
const std = @import("std");
const dom = @import("dom");

pub fn literalLeaf(doc: dom.Document, source_id: u32, body: ?usize, text: []const u8) bool {
    if (source_id == 0 or text.len == 0 or source_id > doc.nodes.len) return false;
    const parent = body orelse return false;
    if (parent >= doc.nodes.len or parent > std.math.maxInt(u16)) return false;
    const source: usize = source_id - 1;
    if (source > std.math.maxInt(u16)) return false;
    const node = doc.nodes[source];
    if (node.kind != .element or node.parent != @as(u16, @intCast(parent))) return false;
    const body_node = doc.nodes[parent];
    if (body_node.kind != .element or !dom.eq(body_node.value, "body")) return false;
    const tags = [_][]const u8{ "div", "p", "main", "article", "section", "header", "aside", "footer",
        "h1", "h2", "h3", "h4", "h5", "h6" };
    for (tags) |tag| {
        if (dom.eq(node.value, tag)) break;
    } else return false;
    var seen = false;
    for (doc.nodes[source + 1 ..]) |child| {
        if (child.parent != @as(u16, @intCast(source))) continue;
        if (seen or child.kind != .text or !std.mem.eql(u8, child.value, text)) return false;
        seen = true;
    }
    return seen;
}
