const render_v2 = @import("render_v2");
const layout_v2 = @import("layout_v2");
const dom_runtime_v2 = @import("dom_runtime_v2");
const devtools_mod = @import("../devtools.zig");
const engine_mod = @import("../engine.zig");

const NodeId = dom_runtime_v2.NodeId;
const BrowserEngine = engine_mod.BrowserEngine;

pub fn scroll(self: *BrowserEngine, dx: f32, dy: f32) !bool {
    const st = self.state;
    const page = try self.ensureLayout();
    if (page.tree.nodes.items.len == 0) return false;
    const changed = try render_v2.scrollPage(page, 0, dx, dy);
    if (changed) {
        st.scroll_x = page.tree.nodes.items[0].scroll_x;
        st.scroll_y = page.tree.nodes.items[0].scroll_y;
    }
    return changed;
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
    while (cur != layout_v2.invalid_node) : (cur = tree.nodes.items[cur].parent) {
        // What is fixed to the viewport is in view already.
        if (tree.nodes.items[cur].style.position == .fixed) return;
    }
    if (id == tree.root) return self.scrollTo(.{ self.state.scroll_x, 0 });
    const rect = layout_v2.getBoundingClientRect(tree, id) orelse return;
    const width: f32 = @floatFromInt(self.state.options.viewport_width);
    const before = rect.x < 0;
    const after = rect.right() > width;
    const dx: f32 = if (before == after) 0 else if (before == (rect.w <= width)) rect.x else rect.right() - width;
    _ = try self.scroll(dx, rect.y);
}
