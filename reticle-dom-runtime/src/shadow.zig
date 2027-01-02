const std = @import("std");
const dom = @import("dom.zig");

pub const ShadowMode = enum {
    open,
    closed,
};

/// Which slot shows a child of the host: the one with its name, or the one that `assign` gave it to.
pub const SlotAssignment = enum {
    named,
    manual,
};

/// What a new shadow root is like: DOM, "attach a shadow root".
pub const Options = struct {
    mode: ShadowMode = .open,
    delegates_focus: bool = false,
    slot_assignment: SlotAssignment = .named,
    clonable: bool = false,
    serializable: bool = false,
};

pub const AssignedNodesOptions = struct {
    flatten: bool = false,
};

/// What `assign` said of a node. It holds wherever the nodes are, and counts while the slot is in a
/// shadow tree that is assigned by hand and the node is a child of its host.
pub const Manual = struct {
    /// The slot that the node was given to.
    slot: dom.NodeId = dom.none,
    /// What the slot was given, in that order. Some of them can be gone.
    nodes: std.ArrayList(dom.NodeId) = .empty,
};

/// Gives a slot these nodes, elements and texts, instead of those that it was given before (DOM,
/// `HTMLSlotElement.assign`). Each leaves the slot that it was given to until now.
pub fn assign(doc: *dom.Dom, slot_id: dom.NodeId, given: []const dom.NodeId) dom.DomError!void {
    const allocator = doc.allocator;
    const slot = doc.getMut(slot_id) orelse return error.InvalidNode;
    try slot.rare.reserve(allocator);
    for (given) |id| {
        const n = doc.getMut(id) orelse return error.InvalidNode;
        try n.rare.reserve(allocator);
    }
    var nodes: std.ArrayList(dom.NodeId) = try .initCapacity(allocator, given.len);
    errdefer nodes.deinit(allocator);
    var left: std.AutoArrayHashMapUnmanaged(dom.NodeId, void) = .empty;
    defer left.deinit(allocator);
    try left.ensureTotalCapacity(allocator, given.len);

    const own = slot.rare.manual().?;
    for (own.nodes.items) |id| if (doc.get(id)) |n| {
        n.rare.manual().?.slot = dom.none;
    };
    for (given) |id| {
        const manual = doc.get(id).?.rare.manual().?;
        // It is there twice.
        if (manual.slot == slot_id) continue;
        if (manual.slot != dom.none) left.putAssumeCapacity(manual.slot, {});
        manual.slot = slot_id;
        nodes.appendAssumeCapacity(id);
    }
    own.nodes.deinit(allocator);
    own.nodes = nodes;
    for (left.keys()) |other| dropMoved(doc, other);
    doc.markDirty();
}

/// Takes the nodes that were given to another slot out of the list of this one.
fn dropMoved(doc: *dom.Dom, slot_id: dom.NodeId) void {
    const list = &(doc.get(slot_id) orelse return).rare.manual().?.nodes;
    var kept: usize = 0;
    for (list.items) |id| {
        const n = doc.get(id) orelse continue;
        if (n.rare.manual().?.slot != slot_id) continue;
        list.items[kept] = id;
        kept += 1;
    }
    list.shrinkRetainingCapacity(kept);
}

/// Returns true if `tag` is permitted to host a ShadowRoot per WHATWG DOM `Element.attachShadow()`.
pub fn isValidShadowHostTag(tag: []const u8) bool {
    if (tag.len == 0) return false;
    // Built-in shadow-hostable HTML elements.
    const allowed = [_][]const u8{
        "article", "aside",   "blockquote", "body", "div",
        "footer",  "h1",      "h2",         "h3",   "h4",
        "h5",      "h6",      "header",     "main", "nav",
        "p",       "section", "span",
    };
    for (allowed) |a| {
        if (std.mem.eql(u8, tag, a)) return true;
    }

    // Valid custom element name: starts with ASCII lowercase, contains '-',
    // no ASCII uppercase, and not a forbidden legacy hyphenated name.
    if (!std.ascii.isLower(tag[0])) return false;
    var has_hyphen = false;
    for (tag) |c| {
        if (c == '-') has_hyphen = true;
        if (std.ascii.isUpper(c)) return false;
        if (std.ascii.isWhitespace(c)) return false;
    }
    if (!has_hyphen) return false;

    const forbidden = [_][]const u8{
        "annotation-xml",
        "color-profile",
        "font-face",
        "font-face-src",
        "font-face-uri",
        "font-face-format",
        "font-face-name",
        "missing-glyph",
    };
    for (forbidden) |f| {
        if (std.mem.eql(u8, tag, f)) return false;
    }
    return true;
}

/// Returns the slot name of a `<slot>` element (empty string `""` for the default slot).
pub fn slotName(doc: *const dom.Dom, slot_id: dom.NodeId) []const u8 {
    return doc.getAttribute(slot_id, "name") orelse "";
}

/// Returns the target slot name of a slottable node (element or text), or `null` if not slottable.
pub fn nodeSlotName(doc: *const dom.Dom, node_id: dom.NodeId) ?[]const u8 {
    const n = doc.get(node_id) orelse return null;
    return switch (n.kind) {
        .element => doc.getAttribute(node_id, "slot") orelse "",
        .text => "",
        .document, .doctype, .comment, .processing_instruction => null,
    };
}

/// Finds the first `<slot>` element in tree order inside `shadow_root_id` with matching `target_name`.
/// Does not pierce nested shadow roots.
pub fn findSlotInShadowRoot(
    doc: *const dom.Dom,
    shadow_root_id: dom.NodeId,
    target_name: []const u8,
) ?dom.NodeId {
    const sr = doc.get(shadow_root_id) orelse return null;
    if (!sr.isShadowRoot()) return null;
    return findSlotSubtree(doc, sr.first_child, target_name, 0);
}

fn findSlotSubtree(
    doc: *const dom.Dom,
    first: dom.NodeId,
    target_name: []const u8,
    depth: usize,
) ?dom.NodeId {
    if (depth > doc.limits.max_depth) return null;
    var cur = first;
    var sibs: usize = 0;
    while (cur != dom.none and sibs <= doc.limits.max_nodes) : (sibs += 1) {
        const n = doc.get(cur) orelse break;
        if (n.kind == .element and std.mem.eql(u8, n.tag, "slot")) {
            if (std.mem.eql(u8, slotName(doc, cur), target_name)) {
                return cur;
            }
        }
        if (n.first_child != dom.none) {
            if (findSlotSubtree(doc, n.first_child, target_name, depth + 1)) |found| {
                return found;
            }
        }
        cur = n.next_sibling;
    }
    return null;
}

/// Returns the `<slot>` assigned to `node_id` in its parent's shadow root, if any.
/// When `open_only` is true (matching JS `Element.assignedSlot` / `Text.assignedSlot`),
/// returns `null` if the parent's shadow root is closed.
pub fn assignedSlot(doc: *const dom.Dom, node_id: dom.NodeId, open_only: bool) ?dom.NodeId {
    const n = doc.get(node_id) orelse return null;
    if (n.parent == dom.none) return null;
    const parent = doc.get(n.parent) orelse return null;
    if (parent.shadow_root == dom.none) return null;
    const sr = doc.get(parent.shadow_root) orelse return null;
    if (!sr.isShadowRoot()) return null;
    if (open_only and sr.shadow_mode == .closed) return null;

    if (sr.shadow_slot_assignment == .manual) {
        const slot = (n.rare.manual() orelse return null).slot;
        return if (doc.get(slot) != null and doc.rootOfTree(slot) == parent.shadow_root) slot else null;
    }
    const target_name = nodeSlotName(doc, node_id) orelse return null;
    return findSlotInShadowRoot(doc, parent.shadow_root, target_name);
}

/// What a node is in when the document is shown (CSS Scoping, "flat tree"): the slot that shows it,
/// or the host whose shadow tree it is at the top of. Without a slot, a child of a host has its parent.
pub fn flatParent(doc: *const dom.Dom, node_id: dom.NodeId) dom.NodeId {
    const n = doc.get(node_id) orelse return dom.none;
    const parent = doc.get(n.parent) orelse return dom.none;
    if (parent.isShadowRoot()) return parent.shadow_host;
    return assignedSlot(doc, node_id, false) orelse n.parent;
}

/// Returns the nodes assigned to `slot_id`. Caller owns the returned slice.
/// When `opts.flatten` is true, recursively flattens nested `<slot>` elements and
/// falls back to the slot's own direct slottable children if nothing is assigned to it.
pub fn assignedNodes(
    allocator: std.mem.Allocator,
    doc: *const dom.Dom,
    slot_id: dom.NodeId,
    opts: AssignedNodesOptions,
) ![]dom.NodeId {
    var out: std.ArrayList(dom.NodeId) = .empty;
    errdefer out.deinit(allocator);

    try collectAssignedNodes(allocator, doc, slot_id, opts.flatten, 0, &out);
    return out.toOwnedSlice(allocator);
}

/// Returns only `.element` nodes from `assignedNodes`. Caller owns the returned slice.
pub fn assignedElements(
    allocator: std.mem.Allocator,
    doc: *const dom.Dom,
    slot_id: dom.NodeId,
    opts: AssignedNodesOptions,
) ![]dom.NodeId {
    const all = try assignedNodes(allocator, doc, slot_id, opts);
    defer allocator.free(all);

    var out: std.ArrayList(dom.NodeId) = .empty;
    errdefer out.deinit(allocator);

    for (all) |nid| {
        if (doc.get(nid)) |n| {
            if (n.kind == .element) {
                try out.append(allocator, nid);
            }
        }
    }
    return out.toOwnedSlice(allocator);
}

fn collectAssignedNodes(
    allocator: std.mem.Allocator,
    doc: *const dom.Dom,
    slot_id: dom.NodeId,
    flatten: bool,
    depth: usize,
    out: *std.ArrayList(dom.NodeId),
) !void {
    if (depth > doc.limits.max_depth) return error.NestingLimitExceeded;
    const slot_node = doc.get(slot_id) orelse return;
    if (slot_node.kind != .element or !std.mem.eql(u8, slot_node.tag, "slot")) return;

    const root_id = doc.rootOfTree(slot_id);
    const root_node = doc.get(root_id) orelse return;
    if (!root_node.isShadowRoot() or root_node.shadow_host == dom.none) return;

    var direct: std.ArrayList(dom.NodeId) = .empty;
    defer direct.deinit(allocator);

    const my_name = slotName(doc, slot_id);
    if (root_node.shadow_slot_assignment == .manual) {
        if (slot_node.rare.manual()) |manual| for (manual.nodes.items) |id| {
            const n = doc.get(id) orelse continue;
            if (n.parent == root_node.shadow_host) try direct.append(allocator, id);
        };
    } else if (findSlotInShadowRoot(doc, root_id, my_name) == slot_id) {
        // Per WHATWG DOM, only the first <slot> with a given name in tree order receives assigned nodes.
        const host = doc.get(root_node.shadow_host) orelse return;
        var child = host.first_child;
        var steps: usize = 0;
        while (child != dom.none and steps <= doc.limits.max_nodes) : (steps += 1) {
            if (nodeSlotName(doc, child)) |sn| {
                if (std.mem.eql(u8, sn, my_name)) {
                    try direct.append(allocator, child);
                }
            }
            const cn = doc.get(child) orelse break;
            child = cn.next_sibling;
        }
    }

    if (!flatten) {
        for (direct.items) |nid| {
            try out.append(allocator, nid);
        }
        return;
    }

    // Flatten mode: if no assigned nodes, fall back to slot's own direct slottable children.
    if (direct.items.len == 0) {
        var child = slot_node.first_child;
        var steps: usize = 0;
        while (child != dom.none and steps <= doc.limits.max_nodes) : (steps += 1) {
            const cn = doc.get(child) orelse break;
            if (cn.kind == .element and std.mem.eql(u8, cn.tag, "slot")) {
                try collectAssignedNodes(allocator, doc, child, true, depth + 1, out);
            } else if (cn.kind == .element or cn.kind == .text) {
                try out.append(allocator, child);
            }
            child = cn.next_sibling;
        }
        return;
    }

    for (direct.items) |nid| {
        const n = doc.get(nid) orelse continue;
        if (n.kind == .element and std.mem.eql(u8, n.tag, "slot")) {
            const n_root = doc.rootOfTree(nid);
            if (doc.get(n_root)) |rn| {
                if (rn.isShadowRoot()) {
                    try collectAssignedNodes(allocator, doc, nid, true, depth + 1, out);
                    continue;
                }
            }
        }
        try out.append(allocator, nid);
    }
}

/// Returns true if `ancestor_id` is a shadow-including inclusive ancestor of `node_id`
/// per WHATWG DOM §2.2 (walking `parent`, and stepping from a ShadowRoot to its `shadow_host`).
pub fn isShadowIncludingInclusiveAncestor(
    doc: *const dom.Dom,
    ancestor_id: dom.NodeId,
    node_id: dom.NodeId,
) bool {
    if (ancestor_id == dom.none or node_id == dom.none) return false;
    var cur = node_id;
    var steps: usize = 0;
    const max_steps = doc.limits.max_depth * 2 + 16;
    while (cur != dom.none and steps <= max_steps) : (steps += 1) {
        if (cur == ancestor_id) return true;
        const n = doc.get(cur) orelse return false;
        if (n.parent != dom.none) {
            cur = n.parent;
        } else if (n.isShadowRoot() and n.shadow_host != dom.none) {
            cur = n.shadow_host;
        } else {
            return false;
        }
    }
    return false;
}

/// WHATWG DOM §2.9 retargeting algorithm:
/// Retargets object `a` against `b` so internal shadow nodes never leak outside their shadow root.
pub fn retarget(doc: *const dom.Dom, a_id: dom.NodeId, b_id: dom.NodeId) dom.NodeId {
    if (a_id == dom.none) return dom.none;
    var a = a_id;
    var steps: usize = 0;
    const max_steps = doc.limits.max_depth + 16;
    while (steps <= max_steps) : (steps += 1) {
        const a_root = doc.rootOfTree(a);
        const root_node = doc.get(a_root) orelse return a;
        if (!root_node.isShadowRoot()) return a;
        if (b_id != dom.none and isShadowIncludingInclusiveAncestor(doc, a_root, b_id)) {
            return a;
        }
        if (root_node.shadow_host == dom.none) return a;
        a = root_node.shadow_host;
    }
    return a;
}
