const render_mod = @import("render");
const layout_mod = @import("layout");
const dom_runtime_mod = @import("dom_runtime");
const devtools_mod = @import("../devtools.zig");
const engine_mod = @import("../engine.zig");

const NodeId = dom_runtime_mod.NodeId;
const BrowserEngine = engine_mod.BrowserEngine;
const EngineState = @import("state.zig").EngineState;

pub fn scroll(self: *BrowserEngine, dx: f32, dy: f32) !bool {
    const st = self.state;
    const page = try self.ensureLayout();
    if (page.tree.nodes.items.len == 0) return false;
    const changed = try render_mod.scrollPage(page, 0, dx, dy);
    if (changed) {
        st.scroll_x = page.tree.nodes.items[0].scroll_x;
        st.scroll_y = page.tree.nodes.items[0].scroll_y;
    }
    return changed;
}

/// Scrolls the box of an element to a position, or as close to it as its content allows. The element
/// keeps the position when the document is laid out again.
pub fn scrollElementTo(self: *BrowserEngine, node: NodeId, to: [2]?f32) !bool {
    const st = self.state;
    const page = try self.ensureLayout();
    const id = page.boxes.get(node) orelse return false;
    try st.element_scrolls.ensureUnusedCapacity(st.allocator, 1);
    if (!layout_mod.scrollTo(&page.tree, id, to)) return false;
    const box = &page.tree.nodes.items[id];
    st.element_scrolls.putAssumeCapacity(node, .{ box.scroll_x, box.scroll_y });
    st.element_scroll_generation += 1;
    try repaint(page);
    return true;
}

/// Gives the boxes of a new layout the positions that their elements were scrolled to.
pub fn restoreElementScrolls(st: *EngineState, page: *render_mod.PageContext) !void {
    var moved = false;
    var i: usize = 0;
    while (i < st.element_scrolls.count()) {
        const node = st.element_scrolls.keys()[i];
        if (!st.dom.isConnected(node)) {
            st.element_scrolls.swapRemoveAt(i);
            continue;
        }
        const at = st.element_scrolls.values()[i];
        i += 1;
        if (page.boxes.get(node)) |id| moved = layout_mod.scrollTo(&page.tree, id, .{ at[0], at[1] }) or moved;
    }
    if (moved) try repaint(page);
}

fn repaint(page: *render_mod.PageContext) !void {
    try layout_mod.buildDisplayList(&page.tree, &page.display_list);
    try page.rebuildRenderList();
}

/// Scrolls the document to a position, or as close to it as its content allows.
pub fn scrollTo(self: *BrowserEngine, position: [2]f32) !void {
    const st = self.state;
    if (st.scroll_x == position[0] and st.scroll_y == position[1]) return;
    _ = try self.scroll(position[0] - st.scroll_x, position[1] - st.scroll_y);
}

/// Brings the top of an element to the top of the viewport and moves sideways only as far as
/// needed. Only the document scrolls, not scroll containers around the element.
pub fn scrollToElement(self: *BrowserEngine, node: NodeId) !void {
    const page = try self.ensureLayout();
    const tree = &page.tree;
    const id = devtools_mod.findLayoutNodeForDom(page, node) orelse return;
    var cur = id;
    while (cur != layout_mod.invalid_node) : (cur = tree.nodes.items[cur].parent) {
        // What is fixed to the viewport is in view already.
        if (tree.nodes.items[cur].style.position == .fixed and layout_mod.isFixedToViewport(tree, cur)) return;
    }
    if (id == tree.root) return self.scrollTo(.{ self.state.scroll_x, 0 });
    const rect = if (tree.nodes.items[id].next_fragment != layout_mod.invalid_node)
        try render_mod.client_rects.bounds(page, id, .viewport)
    else
        layout_mod.getBoundingClientRect(tree, id) orelse return;
    const width: f32 = @floatFromInt(self.state.options.viewport_width);
    const before = rect.x < 0;
    const after = rect.right() > width;
    const dx: f32 = if (before == after) 0 else if (before == (rect.w <= width)) rect.x else rect.right() - width;
    _ = try self.scroll(dx, rect.y);
}
