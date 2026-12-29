//! What Chrome puts into a document that is not well-formed: a box with the first error, before what
//! was read.

const std = @import("std");
const tree = @import("tree.zig");

const Document = tree.Document;
const Node = tree.Node;
const NodeId = tree.NodeId;
const none = tree.none;

const box_style = "display: block; white-space: pre; border: 2px solid #c77; padding: 0 1em 0 1em; margin: 1em; background-color: #fdd; color: black";
const picture_style = "html, body { height: 100% } parsererror + svg { width: 100%; height: 100% }";

/// The document may get more nodes than its limit allows by the few that this makes.
pub fn insert(doc: *Document) error{OutOfMemory}!void {
    const failure = doc.failures.items[0];
    const arena = doc.arena.allocator();
    const root = doc.root();
    const parent = if (root == none) blk: {
        break :blk try element(doc, try element(doc, 0, "html", null), "body", null);
    } else if (std.mem.eql(u8, doc.nodes.items[root].namespace orelse "", tree.namespaces.svg)) blk: {
        doc.unlink(root);
        const html = try element(doc, 0, "html", null);
        try text(doc, try element(doc, try element(doc, html, "head", null), "style", null), picture_style);
        break :blk try element(doc, html, "body", null);
    } else root;

    const first = doc.nodes.items[parent].first_child;
    const box = try element(doc, parent, "parsererror", box_style);
    try text(doc, try element(doc, box, "h3", null), "This page contains the following errors:");
    const message = try std.fmt.allocPrint(arena, "error on line {d} at column {d}: {s}\n", .{ failure.line, failure.column, failure.message });
    try text(doc, try element(doc, box, "div", "font-family:monospace;font-size:12px"), message);
    try text(doc, try element(doc, box, "h3", null), "Below is a rendering of the page up to the first error.");
    if (first != none) {
        doc.unlink(box);
        const nodes = doc.nodes.items;
        nodes[box].parent = parent;
        nodes[box].next_sibling = first;
        nodes[first].prev_sibling = box;
        nodes[parent].first_child = box;
    }
    if (parent != root and root != none) doc.link(parent, root);
}

fn element(doc: *Document, parent: NodeId, name: []const u8, style: ?[]const u8) error{OutOfMemory}!NodeId {
    const attributes: []const tree.Attribute = if (style) |css| try doc.arena.allocator().dupe(tree.Attribute, &.{.{ .name = "style", .value = css }}) else &.{};
    return doc.append(parent, .{ .kind = .element, .name = name, .namespace = tree.namespaces.html, .attributes = attributes });
}

fn text(doc: *Document, parent: NodeId, value: []const u8) error{OutOfMemory}!void {
    _ = try doc.append(parent, .{ .kind = .text, .text = value });
}
