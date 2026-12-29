//! Boxes that no element has: what a table lacks around or inside its parts (CSS 2, 17.2.1).

const std = @import("std");
const html_mod = @import("html");
const layout_mod = @import("layout");
const box_tree = @import("box_tree.zig");
const page_mod = @import("page.zig");

const Display = layout_mod.Display;
const LayoutStyle = layout_mod.LayoutStyle;
const NodeId = layout_mod.NodeId;
const PageContext = page_mod.PageContext;

/// Whether only a table, or a part of one, can hold such a box.
pub fn isPart(display: Display) bool {
    return switch (display) {
        .table_row_group, .table_header_group, .table_footer_group, .table_row, .table_cell, .table_caption, .table_column, .table_column_group => true,
        else => false,
    };
}

/// Puts the boxes that are missing between `parent` and its children, which are all there. They
/// belong to `dom_id`, the element of `parent`, whose own box comes before them.
pub fn complete(page: *PageContext, arena: std.mem.Allocator, dom_id: html_mod.tree.NodeId, parent: NodeId, style: LayoutStyle, extra: page_mod.NodePaintExtra) page_mod.RenderError!void {
    const tree = &page.tree;
    if (style.display.isColumn()) {
        // Nothing but columns in a group of them has a box.
        for (tree.nodes.items[parent].children.items) |id| {
            const s = &tree.nodes.items[id].style;
            if (style.display == .table_column or s.display != .table_column) s.display = .none;
        }
        return;
    }
    const missing: Display = switch (style.display) {
        .table, .table_row_group, .table_header_group, .table_footer_group => .table_row,
        .table_row => .table_cell,
        // Their items are blocks.
        .flex, .grid => return,
        else => .table,
    };
    for (tree.nodes.items[parent].children.items) |id| {
        if (!fits(style.display, &tree.nodes.items[id].style)) break;
    } else return;

    const children = try arena.dupe(NodeId, tree.nodes.items[parent].children.items);
    tree.nodes.items[parent].children.clearRetainingCapacity();
    const around = anonymous(style, missing);
    const extra_around: page_mod.NodePaintExtra = .{ .text_decoration = extra.text_decoration, .text_shadows = extra.text_shadows, .color_scheme = extra.color_scheme };
    var open: ?NodeId = null;
    // White space that is in the wrapper if more follows for it.
    var spaces: std.ArrayList(NodeId) = .empty;
    for (children) |id| {
        const node = &tree.nodes.items[id];
        if (fits(style.display, &node.style)) {
            if (open != null and (node.style.display == .none or isOutOfFlow(&node.style))) {
                try tree.appendChild(parent, id);
                continue;
            }
            if (missing == .table and open != null and node.kind == .text and box_tree.isAllWhitespace(node.text)) {
                try spaces.append(arena, id);
                continue;
            }
            if (open) |wrapper| try complete(page, arena, dom_id, wrapper, around, extra_around);
            open = null;
            for (spaces.items) |space| try tree.appendChild(parent, space);
            spaces.clearRetainingCapacity();
            try tree.appendChild(parent, id);
            continue;
        }
        if (open == null) {
            if (tree.isFull()) {
                try tree.appendChild(parent, id);
                continue;
            }
            open = try tree.addNode(.element, around);
            try box_tree.appendNodeMeta(page, dom_id, extra_around);
            tree.nodes.items[open.?].interactive = tree.nodes.items[parent].interactive;
            try tree.appendChild(parent, open.?);
        }
        for (spaces.items) |space| {
            tree.nodes.items[space].style.display = .none;
            try tree.appendChild(open.?, space);
        }
        spaces.clearRetainingCapacity();
        try tree.appendChild(open.?, id);
    }
    if (open) |wrapper| try complete(page, arena, dom_id, wrapper, around, extra_around);
    for (spaces.items) |space| try tree.appendChild(parent, space);
}

/// Whether a box with the style `child` can be right in a box with the display `parent`.
fn fits(parent: Display, child: *const LayoutStyle) bool {
    if (child.display == .none) return true;
    return switch (parent) {
        .table => isOutOfFlow(child) or isPart(child.display) and child.display != .table_cell,
        .table_row_group, .table_header_group, .table_footer_group => isOutOfFlow(child) or child.display == .table_row,
        .table_row => isOutOfFlow(child) or child.display == .table_cell,
        else => !isPart(child.display),
    };
}

fn isOutOfFlow(style: *const LayoutStyle) bool {
    return style.position == .absolute or style.position == .fixed;
}

/// The style of a box that only inherits.
fn anonymous(parent: LayoutStyle, display: Display) LayoutStyle {
    var out = box_tree.textStyle(parent);
    out.display = display;
    out.inline_level = display == .table and parent.display == .inline_flow;
    out.box_sizing = .content_box;
    out.vertical_align = .baseline;
    out.table_layout = .auto;
    out.colspan = 1;
    out.rowspan = 1;
    out.has_transform = false;
    out.holds_fixed = false;
    out.flow_root = false;
    return out;
}
