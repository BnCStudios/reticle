const std = @import("std");
const box = @import("box.zig");
const paint_list = @import("paint_list.zig");
const tree_mod = @import("tree.zig");
const sizing = @import("sizing.zig");
const positioning = @import("positioning.zig");
const scroll_extents = @import("scroll_extents.zig");
const clampScroll = scroll_extents.clampScroll;

const NodeId = box.NodeId;
const LayoutTree = tree_mod.LayoutTree;
const DisplayList = paint_list.DisplayList;

pub const HitResult = struct {
    node_id: NodeId,
    interactive: bool,
    local_x: f32,
    local_y: f32,
};

/// Returns the topmost visible node with `pointer_events = true` under `(x, y)`
/// by walking the deterministic `DisplayList` in reverse paint order (respecting
/// stacking contexts, `z-index`, `push_clip`/`pop_clip`, and scroll offsets).
pub fn hitTest(tree: *const LayoutTree, x: f32, y: f32) ?HitResult {
    var list = DisplayList.init(tree.allocator);
    defer list.deinit();
    paint_list.buildDisplayList(tree, &list) catch return null;
    return hitTestDisplayList(tree, &list, x, y);
}

/// Faster variant when the caller already has a freshly built `DisplayList`.
pub fn hitTestDisplayList(tree: *const LayoutTree, list: *const DisplayList, x: f32, y: f32) ?HitResult {
    var clip_stack: std.ArrayList(box.Rect) = .empty;
    defer clip_stack.deinit(tree.allocator);

    // Precompute active clip per command by scanning forward once.
    const allowed = tree.allocator.alloc(bool, list.commands.items.len) catch return null;
    defer tree.allocator.free(allowed);

    for (list.commands.items, 0..) |cmd, i| {
        switch (cmd.kind) {
            .push_clip => {
                const next_clip = if (clip_stack.items.len > 0)
                    clip_stack.items[clip_stack.items.len - 1].intersect(cmd.rect)
                else
                    cmd.rect;
                clip_stack.append(tree.allocator, next_clip) catch return null;
                allowed[i] = false;
            },
            .pop_clip => {
                if (clip_stack.items.len > 0) _ = clip_stack.pop();
                allowed[i] = false;
            },
            .push_opacity, .pop_opacity => {
                allowed[i] = false;
            },
            else => {
                allowed[i] = if (clip_stack.items.len > 0)
                    clip_stack.items[clip_stack.items.len - 1].contains(x, y)
                else
                    true;
            },
        }
    }

    // Walk in reverse paint order so higher z-index / later painted items win.
    var i: usize = list.commands.items.len;
    while (i > 0) {
        i -= 1;
        if (!allowed[i]) continue;
        const cmd = list.commands.items[i];
        if (cmd.node_id == box.invalid_node or cmd.node_id >= tree.nodes.items.len) continue;
        if (!cmd.rect.contains(x, y)) continue;
        const n = tree.nodes.items[cmd.node_id];
        if (!n.style.visible or !n.style.pointer_events or n.style.display == .none) continue;
        return .{
            .node_id = cmd.node_id,
            .interactive = n.interactive,
            .local_x = x - cmd.rect.x,
            .local_y = y - cmd.rect.y,
        };
    }
    return null;
}

/// Scrolls a box to a position, or as close to it as its content allows, whether or not the user
/// can scroll it. Returns whether it moved.
pub fn scrollTo(tree: *LayoutTree, node_id: NodeId, to: [2]?f32) bool {
    if (node_id >= tree.nodes.items.len) return false;
    const n = &tree.nodes.items[node_id];
    const before = [2]f32{ n.scroll_x, n.scroll_y };
    const pad = n.geom.padding;
    const flips: scroll_extents.Flips = .of(tree, node_id);
    if (n.style.overflow_x.isScrollContainer()) {
        if (to[0]) |x| n.scroll_x = clampScroll(sizing.sanitizeFinite(x), @round(n.geom.scroll_size.w - pad.w), flips.x);
    }
    if (n.style.overflow_y.isScrollContainer()) {
        if (to[1]) |y| n.scroll_y = clampScroll(sizing.sanitizeFinite(y), @round(n.geom.scroll_size.h - pad.h), flips.y);
    }
    n.geom.scroll_offset = .{ .w = n.scroll_x, .h = n.scroll_y };
    if (n.scroll_x == before[0] and n.scroll_y == before[1]) return false;
    positioning.updateStickyPositions(tree);
    positioning.applyClips(tree, tree.root, null, 0);
    return true;
}

/// Scrolls a scrollable container (`overflow-x` or `overflow-y` set to `scroll|auto`)
/// by `(dx, dy)`, clamping each scrollable axis independently to
/// `[0, max(0, scroll_size - padding_size)]` (or below zero where content goes on to the left) and updating any `position: sticky`
/// descendants. Returns true if the scroll offset changed.
pub fn scrollBy(tree: *LayoutTree, node_id: NodeId, dx: f32, dy: f32) bool {
    if (node_id >= tree.nodes.items.len) return false;
    const n = &tree.nodes.items[node_id];
    if (!n.style.overflow_x.scrolls() and !n.style.overflow_y.scrolls()) return false;

    const old_x = n.scroll_x;
    const old_y = n.scroll_y;
    const pad = n.geom.padding;
    const flips: scroll_extents.Flips = .of(tree, node_id);

    if (n.style.overflow_x.scrolls()) {
        n.scroll_x = clampScroll(n.scroll_x + sizing.sanitizeFinite(dx), @round(n.geom.scroll_size.w - pad.w), flips.x);
    } else {
        n.scroll_x = 0.0;
    }
    if (n.style.overflow_y.scrolls()) {
        n.scroll_y = clampScroll(n.scroll_y + sizing.sanitizeFinite(dy), @round(n.geom.scroll_size.h - pad.h), flips.y);
    } else {
        n.scroll_y = 0.0;
    }

    n.geom.scroll_offset = .{ .w = n.scroll_x, .h = n.scroll_y };
    const changed = (n.scroll_x != old_x) or (n.scroll_y != old_y);
    if (changed) {
        positioning.updateStickyPositions(tree);
        positioning.applyClips(tree, tree.root, null, 0);
    }
    return changed;
}
