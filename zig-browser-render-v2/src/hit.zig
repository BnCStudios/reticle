const std = @import("std");
const html_v2 = @import("html_v2");
const layout_v2 = @import("layout_v2");
const pipeline = @import("pipeline.zig");

pub const HitTarget = struct {
    layout_node: layout_v2.NodeId,
    dom_node: html_v2.tree.NodeId,
    tag: []const u8,
    id: ?[]const u8,
    href: ?[]const u8,
    control_name: ?[]const u8,
    control_type: ?[]const u8,
    interactive: bool,
    local_x: f32,
    local_y: f32,
};

/// Maps a viewport coordinate `(x, y)` through `layout_v2.hit.hitTestDisplayList`
/// back to the originating HTML DOM node, enclosing `<a href>`, and form control metadata.
pub fn hitTestPage(page: *const pipeline.PageContext, x: f32, y: f32) ?HitTarget {
    const res = layout_v2.hit.hitTestDisplayList(&page.tree, &page.display_list, x, y) orelse return null;
    if (res.node_id >= page.layout_to_dom.items.len) return null;

    const dom_id = page.layout_to_dom.items[res.node_id];
    if (dom_id == html_v2.tree.none or dom_id >= page.doc.nodes.items.len) return null;

    const dom_node = page.doc.get(dom_id);
    // For text nodes, report the nearest element's tag/id while still preserving dom_node.
    var elem_id: html_v2.tree.NodeId = dom_id;
    if (dom_node.kind != .element) {
        elem_id = dom_node.parent;
    }

    const tag: []const u8 = if (elem_id != html_v2.tree.none and elem_id < page.doc.nodes.items.len and page.doc.get(elem_id).kind == .element)
        page.doc.get(elem_id).tag
    else
        "";
    const id_attr: ?[]const u8 = if (elem_id != html_v2.tree.none) page.doc.getAttr(elem_id, "id") else null;

    var href: ?[]const u8 = null;
    var control_name: ?[]const u8 = null;
    var control_type: ?[]const u8 = null;
    var interactive = res.interactive;

    var cur: html_v2.tree.NodeId = elem_id;
    var depth: usize = 0;
    while (cur != html_v2.tree.none and cur < page.doc.nodes.items.len and depth < 256) : (depth += 1) {
        const n = page.doc.get(cur);
        if (n.kind == .element) {
            if (href == null and std.mem.eql(u8, n.tag, "a")) {
                if (page.doc.getAttr(cur, "href")) |h| {
                    href = h;
                    interactive = true;
                }
            }
            if (control_name == null and isFormControl(n.tag)) {
                control_name = page.doc.getAttr(cur, "name");
                control_type = page.doc.getAttr(cur, "type") orelse n.tag;
                interactive = true;
            }
        }
        cur = n.parent;
    }

    return .{
        .layout_node = res.node_id,
        .dom_node = dom_id,
        .tag = tag,
        .id = id_attr,
        .href = href,
        .control_name = control_name,
        .control_type = control_type,
        .interactive = interactive,
        .local_x = res.local_x,
        .local_y = res.local_y,
    };
}

/// Scrolls a scrollable container by `(dx, dy)` and rebuilds the page's `DisplayList`
/// so subsequent `rasterize` and `hitTestPage` calls reflect the new scroll offset.
pub fn scrollPage(
    page: *pipeline.PageContext,
    layout_node: layout_v2.NodeId,
    dx: f32,
    dy: f32,
) layout_v2.LayoutError!bool {
    const changed = layout_v2.scrollBy(&page.tree, layout_node, dx, dy);
    if (changed) {
        try layout_v2.buildDisplayList(&page.tree, &page.display_list);
    }
    return changed;
}

fn isFormControl(tag: []const u8) bool {
    return std.mem.eql(u8, tag, "input") or
        std.mem.eql(u8, tag, "button") or
        std.mem.eql(u8, tag, "select") or
        std.mem.eql(u8, tag, "textarea");
}
