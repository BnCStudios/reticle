//! Pages from documents that no HTML parser made.

const std = @import("std");
const html = @import("html");
const render = @import("render");

const testing = std.testing;
const Document = html.Document;
const NodeId = html.tree.NodeId;

const Builder = struct {
    doc: Document,

    fn init() !Builder {
        var self: Builder = .{ .doc = .{ .arena = .init(testing.allocator), .has_exact_names = true } };
        errdefer self.doc.deinit();
        try self.doc.nodes.append(self.doc.arena.allocator(), .{ .kind = .document });
        return self;
    }

    fn add(self: *Builder, parent: NodeId, node: html.tree.Node) !NodeId {
        const id: NodeId = @intCast(self.doc.nodes.items.len);
        try self.doc.nodes.append(self.doc.arena.allocator(), node);
        self.doc.appendChild(parent, id);
        return id;
    }

    fn element(self: *Builder, parent: NodeId, namespace: html.Namespace, tag: []const u8) !NodeId {
        return self.add(parent, .{ .kind = .element, .namespace = namespace, .tag = tag });
    }

    fn page(self: *Builder, css: []const u8) !render.PageContext {
        return render.buildPageFrom(testing.allocator, self.doc, .{
            .viewport_width = 200,
            .viewport_height = 100,
            .external_stylesheets = &.{css},
        });
    }
};

fn boxOf(page: *const render.PageContext, dom: NodeId) ?usize {
    return std.mem.indexOfScalar(NodeId, page.layout_to_dom.items, dom);
}

test "a document keeps the structure that HTML does not allow" {
    var b = try Builder.init();
    const root = try b.element(0, .html, "html");
    b.doc.html_id = root;
    const outer = try b.element(root, .html, "p");
    const inner = try b.element(outer, .html, "p");
    _ = try b.add(inner, .{ .kind = .text, .text = "a" });
    var page = try b.page("p { margin: 0; padding-left: 10px }");
    defer page.deinit();
    const boxes = page.tree.nodes.items;
    try testing.expectEqual(boxes[boxOf(&page, outer).?].geom.border.x + 10, boxes[boxOf(&page, inner).?].geom.border.x);
}

test "names of HTML elements mean nothing in other namespaces" {
    var b = try Builder.init();
    const root = try b.element(0, .other, "page");
    b.doc.html_id = root;
    const hidden = try b.element(root, .html, "script");
    const shown = try b.element(root, .other, "script");
    const text = try b.add(shown, .{ .kind = .text, .text = "a" });
    const field = try b.element(root, .other, "input");
    _ = try b.add(field, .{ .kind = .text, .text = "a" });
    var texts: [3]NodeId = undefined;
    for (&texts, [_][]const u8{ "canvas", "embed", "progress" }) |*inside, name| {
        inside.* = try b.add(try b.element(root, .other, name), .{ .kind = .text, .text = "a" });
    }
    const shape = try b.element(root, .svg, "rect");
    var page = try b.page("page { display: block; width: 50px } script, rect { display: block } SCRIPT { display: none }");
    defer page.deinit();
    try testing.expectEqual(null, boxOf(&page, hidden));
    try testing.expectEqual(null, boxOf(&page, shape));
    try testing.expect(boxOf(&page, text) != null);
    for (texts) |inside| try testing.expect(boxOf(&page, inside) != null);
    try testing.expectEqual(0, page.fields.items.len);
    try testing.expectEqual(50, page.tree.nodes.items[boxOf(&page, shown).?].geom.border.w);
}

test "a document is freed when its page cannot be made" {
    const b = try Builder.init();
    try testing.expectError(error.InvalidViewport, render.buildPageFrom(testing.allocator, b.doc, .{ .viewport_width = 0, .viewport_height = 1 }));
}
