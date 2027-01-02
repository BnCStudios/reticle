//! What the root element and the body give to the viewport.

const html_mod = @import("html");
const layout_mod = @import("layout");
const page_mod = @import("page.zig");

const PageContext = page_mod.PageContext;

/// Moves the background and the overflow of the root element, or of the body when the root element
/// has none, to the viewport, which is the first box of `page`.
pub fn takeFromRoot(page: *PageContext) void {
    const nodes = page.tree.nodes.items;
    const html = boxOf(page, page.doc.html_id) orelse return;
    nodes[html].style.flow_root = true;
    page.root_element = html;
    const body = boxOf(page, page.doc.body_id);

    const painted: ?layout_mod.NodeId = if (hasBackground(page, html)) html else blk: {
        const id = body orelse break :blk null;
        break :blk if (hasBackground(page, id)) id else null;
    };
    if (painted) |id| {
        const extras = page.node_extras.items;
        extras[0].gradient_index = extras[id].gradient_index;
        extras[0].bg_image = extras[id].bg_image;
        extras[0].lower_backgrounds = extras[id].lower_backgrounds;
        extras[0].image_rendering = extras[id].image_rendering;
        extras[0].has_solid_bg = extras[id].has_solid_bg;
        nodes[0].style.background_color = nodes[id].style.background_color;
        extras[id].gradient_index = null;
        extras[id].bg_image = .{};
        extras[id].lower_backgrounds = .{};
        if (extras[id].shadows.len == 0) {
            nodes[id].style.background_color = layout_mod.Color.transparent;
        } else {
            extras[id].has_solid_bg = false;
        }
    }

    const scrolled = if (hasOverflow(nodes[html].style)) html else body orelse return;
    const style = &nodes[scrolled].style;
    // The window can always scroll by script.
    nodes[0].style.overflow_x = if (style.overflow_x == .clip) .hidden else style.overflow_x;
    nodes[0].style.overflow_y = if (style.overflow_y == .clip) .hidden else style.overflow_y;
    style.overflow_x = .visible;
    style.overflow_y = .visible;
}

fn hasBackground(page: *const PageContext, id: layout_mod.NodeId) bool {
    const extra = page.node_extras.items[id];
    return extra.gradient_index != null or extra.bg_image.image_id > 0 or
        (extra.has_solid_bg and page.tree.nodes.items[id].style.background_color.isVisible());
}

fn hasOverflow(style: layout_mod.LayoutStyle) bool {
    return style.overflow_x != .visible or style.overflow_y != .visible;
}

/// The box of an element near the root.
fn boxOf(page: *const PageContext, dom_id: html_mod.tree.NodeId) ?layout_mod.NodeId {
    if (dom_id == html_mod.tree.none) return null;
    return page.ownBox(dom_id);
}
