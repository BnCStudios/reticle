const std = @import("std");
const names = @import("names.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const none = node_mod.none;
const DomError = node_mod.DomError;
const GetRootNodeOptions = node_mod.GetRootNodeOptions;

/// Notes again which elements are the `html`, `head` and `body` of the document.
pub fn findLandmarks(self: *Dom) void {
    self.landmarks_changed = false;
    self.html_id = childNamed(self, self.root, &.{"html"});
    self.head_id = childNamed(self, self.html_id, &.{"head"});
    self.body_id = childNamed(self, self.html_id, &.{ "body", "frameset" });
}

/// `findLandmarks` if a change can have moved one.
pub fn refreshLandmarks(self: *Dom) void {
    if (self.landmarks_changed) findLandmarks(self);
}

fn childNamed(self: *const Dom, parent: NodeId, tags: []const []const u8) NodeId {
    var cur = (self.get(parent) orelse return none).first_child;
    while (self.get(cur)) |n| : (cur = n.next_sibling) {
        if (n.kind != .element or !names.isHtml(n)) continue;
        for (tags) |tag| if (std.mem.eql(u8, n.tag, tag)) return cur;
    }
    return none;
}

pub fn isConnected(self: *const Dom, id: NodeId) bool {
    if (self.root == none or self.get(id) == null) return false;
    return self.getRootNode(id, .{ .composed = true }) == self.root;
}

pub fn isAncestor(self: *const Dom, maybe_anc: NodeId, node_id: NodeId) bool {
    var cur = node_id;
    var steps: usize = 0;
    while (cur != none and steps <= self.limits.max_depth) : (steps += 1) {
        if (cur == maybe_anc) return true;
        const n = self.get(cur) orelse break;
        cur = n.parent;
    }
    return false;
}

/// Whether `maybe_anc` is `node_id`, or an ancestor of it, where the ancestors of a shadow root
/// are its host and those of the host, and those of the content of a template that one's. Such a node may not be put into `node_id`.
pub fn isHostIncludingAncestor(self: *const Dom, maybe_anc: NodeId, node_id: NodeId) bool {
    if (maybe_anc == none) return false;
    var cur = node_id;
    for (0..self.limits.max_depth * 2 + 16) |_| {
        if (cur == maybe_anc) return true;
        const n = self.get(cur) orelse return false;
        cur = if (n.parent != none) n.parent else n.shadow_host;
    }
    return false;
}

/// How far a node is below the top of its tree. A shadow root counts as a child of its host, and the
/// content of a template as one of that, so
/// `Limits.max_depth` bounds every walk, also one that goes through shadow trees.
pub fn nodeDepth(self: *const Dom, id: NodeId) usize {
    var depth: usize = 0;
    var cur = id;
    while (depth <= self.limits.max_depth) : (depth += 1) {
        const n = self.get(cur) orelse break;
        cur = if (n.parent != none) n.parent else n.shadow_host;
        if (cur == none) break;
    }
    return depth;
}

/// Height of a subtree, counted like `nodeDepth`.
fn subtreeHeight(self: *const Dom, id: NodeId, max_remaining: usize) DomError!usize {
    const n = self.get(id) orelse return 0;
    var max_child_h: usize = 0;
    for ([_]NodeId{ n.shadow_root, n.content }) |inner| if (inner != none) {
        if (max_remaining == 0) return error.NestingLimitExceeded;
        max_child_h = @max(max_child_h, 1 + try subtreeHeight(self, inner, max_remaining - 1));
    };
    var child = n.first_child;
    while (child != none) {
        if (max_remaining == 0) return error.NestingLimitExceeded;
        const ch = try subtreeHeight(self, child, max_remaining - 1);
        if (ch + 1 > max_child_h) max_child_h = ch + 1;
        child = self.nodes.at(child).next_sibling;
    }
    return max_child_h;
}

pub fn validateInsertChildDepth(self: *const Dom, parent_id: NodeId, child_id: NodeId) DomError!void {
    const p_depth = nodeDepth(self, parent_id);
    if (p_depth >= self.limits.max_depth) return error.NestingLimitExceeded;
    const remaining = self.limits.max_depth - p_depth - 1;
    _ = try subtreeHeight(self, child_id, remaining);
}

pub fn rootOfTree(self: *const Dom, start_id: NodeId) NodeId {
    var cur = start_id;
    var steps: usize = 0;
    while (cur != none and steps <= self.limits.max_depth) : (steps += 1) {
        const n = self.get(cur) orelse break;
        if (n.parent == none) return cur;
        cur = n.parent;
    }
    return cur;
}

/// WHATWG DOM Node.getRootNode(options): returns the tree root, or the
/// shadow-including root when `opts.composed` is true.
pub fn getRootNode(self: *const Dom, node_id: NodeId, opts: GetRootNodeOptions) NodeId {
    var cur = self.rootOfTree(node_id);
    if (!opts.composed) return cur;
    var steps: usize = 0;
    while (cur != none and steps <= self.limits.max_depth) : (steps += 1) {
        const n = self.get(cur) orelse break;
        if (n.isShadowRoot() and n.shadow_host != none) {
            cur = self.rootOfTree(n.shadow_host);
        } else {
            break;
        }
    }
    return cur;
}
