const std = @import("std");
const css_mod = @import("css");
const devtools_mod = @import("../devtools.zig");
const dom_runtime_mod = @import("dom_runtime");
const engine_mod = @import("../engine.zig");
const styleInput = @import("style.zig").styleInput;

const NodeId = dom_runtime_mod.NodeId;

/// Whether an element may have the focus as far as it depends on what is rendered: if it has a
/// visible box, which may be empty, or if it stands for what a rendered canvas shows (HTML, 6.6.2).
pub fn mayShowFocus(self: *engine_mod.BrowserEngine, node: NodeId) !bool {
    const page = try self.ensureLayout();
    if (devtools_mod.findLayoutNodeForDom(page, node)) |id| return page.tree.nodes.items[id].style.visible;

    const dom = &self.state.dom;
    const canvas = canvasAround(dom, node) orelse return false;
    if (devtools_mod.findLayoutNodeForDom(page, canvas) == null) return false;
    var arena: std.heap.ArenaAllocator = .init(self.state.allocator);
    defer arena.deinit();
    const input = try styleInput(self);
    const styles = &self.state.bridge.styles;
    const visibility = try css_mod.properties.computedValue(arena.allocator(), try styles.styleOf(node, input), "visibility", input.media);
    if (!std.mem.eql(u8, visibility, "visible")) return false;
    var cur = node;
    while (cur != canvas) : (cur = parentOf(dom, cur) orelse return false) {
        const display = try css_mod.properties.computedValue(arena.allocator(), try styles.styleOf(cur, input), "display", input.media);
        if (std.mem.eql(u8, display, "none")) return false;
    }
    return true;
}

fn canvasAround(dom: *const dom_runtime_mod.Dom, node: NodeId) ?NodeId {
    var cur = parentOf(dom, node) orelse return null;
    for (0..dom.limits.max_depth) |_| {
        const n = dom.get(cur).?;
        if (n.namespace.len == 0 and std.mem.eql(u8, n.tag, "canvas")) return cur;
        cur = parentOf(dom, cur) orelse return null;
    }
    return null;
}

/// The element around a node in the flat tree: what a host has beside its shadow tree is only
/// in it where a slot takes it.
fn parentOf(dom: *const dom_runtime_mod.Dom, node: NodeId) ?NodeId {
    const parent = (dom.get(node) orelse return null).parent;
    const p = dom.get(parent) orelse return null;
    if (p.isShadowRoot()) return p.shadow_host;
    if (p.shadow_root != dom_runtime_mod.none) return dom_runtime_mod.shadow.assignedSlot(dom, node, false);
    return if (p.kind == .element) parent else null;
}
