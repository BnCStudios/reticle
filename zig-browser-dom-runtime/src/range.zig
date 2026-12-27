const std = @import("std");
const dom = @import("dom.zig");

pub const RangeError = dom.DomError || error{
    InvalidNodeTypeError,
    IndexSizeError,
    WrongDocumentError,
};

pub const BoundaryCompare = enum {
    start_to_start,
    start_to_end,
    end_to_end,
    end_to_start,
};

/// WHATWG DOM Live/Static Range over a `Dom` tree.
pub const Range = struct {
    doc: *dom.Dom,
    start_container: dom.NodeId,
    start_offset: usize = 0,
    end_container: dom.NodeId,
    end_offset: usize = 0,

    pub fn init(doc: *dom.Dom) Range {
        const r = doc.root;
        return .{
            .doc = doc,
            .start_container = r,
            .start_offset = 0,
            .end_container = r,
            .end_offset = 0,
        };
    }

    pub fn collapsed(self: *const Range) bool {
        return self.start_container == self.end_container and self.start_offset == self.end_offset;
    }

    pub fn nodeLength(doc: *const dom.Dom, id: dom.NodeId) usize {
        const n = doc.get(id) orelse return 0;
        return switch (n.kind) {
            .text, .comment, .processing_instruction => n.text.len,
            .element, .document => countChildren(doc, id),
            .doctype => 0,
        };
    }

    pub fn setStart(self: *Range, node_id: dom.NodeId, offset: usize) RangeError!void {
        const n = self.doc.get(node_id) orelse return error.InvalidNode;
        if (n.kind == .doctype) return error.InvalidNodeTypeError;
        if (offset > nodeLength(self.doc, node_id)) return error.IndexSizeError;

        self.start_container = node_id;
        self.start_offset = offset;

        if (self.doc.rootOfTree(self.start_container) != self.doc.rootOfTree(self.end_container) or
            comparePoints(self.doc, self.start_container, self.start_offset, self.end_container, self.end_offset) > 0)
        {
            self.end_container = node_id;
            self.end_offset = offset;
        }
    }

    pub fn setEnd(self: *Range, node_id: dom.NodeId, offset: usize) RangeError!void {
        const n = self.doc.get(node_id) orelse return error.InvalidNode;
        if (n.kind == .doctype) return error.InvalidNodeTypeError;
        if (offset > nodeLength(self.doc, node_id)) return error.IndexSizeError;

        self.end_container = node_id;
        self.end_offset = offset;

        if (self.doc.rootOfTree(self.start_container) != self.doc.rootOfTree(self.end_container) or
            comparePoints(self.doc, self.end_container, self.end_offset, self.start_container, self.start_offset) < 0)
        {
            self.start_container = node_id;
            self.start_offset = offset;
        }
    }

    pub fn setStartBefore(self: *Range, node_id: dom.NodeId) RangeError!void {
        const n = self.doc.get(node_id) orelse return error.InvalidNode;
        if (n.parent == dom.none) return error.InvalidNodeTypeError;
        const idx = childIndex(self.doc, n.parent, node_id) orelse return error.InvalidNode;
        try self.setStart(n.parent, idx);
    }

    pub fn setStartAfter(self: *Range, node_id: dom.NodeId) RangeError!void {
        const n = self.doc.get(node_id) orelse return error.InvalidNode;
        if (n.parent == dom.none) return error.InvalidNodeTypeError;
        const idx = childIndex(self.doc, n.parent, node_id) orelse return error.InvalidNode;
        try self.setStart(n.parent, idx + 1);
    }

    pub fn setEndBefore(self: *Range, node_id: dom.NodeId) RangeError!void {
        const n = self.doc.get(node_id) orelse return error.InvalidNode;
        if (n.parent == dom.none) return error.InvalidNodeTypeError;
        const idx = childIndex(self.doc, n.parent, node_id) orelse return error.InvalidNode;
        try self.setEnd(n.parent, idx);
    }

    pub fn setEndAfter(self: *Range, node_id: dom.NodeId) RangeError!void {
        const n = self.doc.get(node_id) orelse return error.InvalidNode;
        if (n.parent == dom.none) return error.InvalidNodeTypeError;
        const idx = childIndex(self.doc, n.parent, node_id) orelse return error.InvalidNode;
        try self.setEnd(n.parent, idx + 1);
    }

    pub fn selectNode(self: *Range, node_id: dom.NodeId) RangeError!void {
        const n = self.doc.get(node_id) orelse return error.InvalidNode;
        if (n.parent == dom.none) return error.InvalidNodeTypeError;
        const idx = childIndex(self.doc, n.parent, node_id) orelse return error.InvalidNode;
        self.start_container = n.parent;
        self.start_offset = idx;
        self.end_container = n.parent;
        self.end_offset = idx + 1;
    }

    pub fn selectNodeContents(self: *Range, node_id: dom.NodeId) RangeError!void {
        const n = self.doc.get(node_id) orelse return error.InvalidNode;
        if (n.kind == .doctype) return error.InvalidNodeTypeError;
        self.start_container = node_id;
        self.start_offset = 0;
        self.end_container = node_id;
        self.end_offset = nodeLength(self.doc, node_id);
    }

    pub fn collapse(self: *Range, to_start: bool) void {
        if (to_start) {
            self.end_container = self.start_container;
            self.end_offset = self.start_offset;
        } else {
            self.start_container = self.end_container;
            self.start_offset = self.end_offset;
        }
    }

    pub fn commonAncestorContainer(self: *const Range) RangeError!dom.NodeId {
        if (self.doc.get(self.start_container) == null or self.doc.get(self.end_container) == null) {
            return error.InvalidNode;
        }
        var cur = self.start_container;
        var steps: usize = 0;
        while (cur != dom.none and steps <= self.doc.limits.max_depth) : (steps += 1) {
            if (self.doc.isAncestor(cur, self.end_container)) return cur;
            const n = self.doc.get(cur) orelse break;
            cur = n.parent;
        }
        return error.WrongDocumentError;
    }

    pub fn compareBoundaryPoints(self: *const Range, how: BoundaryCompare, other: *const Range) RangeError!i8 {
        if (self.doc != other.doc or self.doc.rootOfTree(self.start_container) != other.doc.rootOfTree(other.start_container)) {
            return error.WrongDocumentError;
        }
        return switch (how) {
            .start_to_start => comparePoints(self.doc, self.start_container, self.start_offset, other.start_container, other.start_offset),
            .start_to_end => comparePoints(self.doc, self.start_container, self.start_offset, other.end_container, other.end_offset),
            .end_to_end => comparePoints(self.doc, self.end_container, self.end_offset, other.end_container, other.end_offset),
            .end_to_start => comparePoints(self.doc, self.end_container, self.end_offset, other.start_container, other.start_offset),
        };
    }

    /// Concatenates the text content covered by this range. Caller owns the returned slice.
    pub fn toString(self: *const Range, allocator: std.mem.Allocator) RangeError![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);

        if (self.collapsed()) return out.toOwnedSlice(allocator);

        const sc = self.doc.get(self.start_container) orelse return error.InvalidNode;
        const ec = self.doc.get(self.end_container) orelse return error.InvalidNode;

        // Same text node fast path.
        if (self.start_container == self.end_container and sc.kind == .text) {
            const s = @min(self.start_offset, sc.text.len);
            const e = @min(self.end_offset, sc.text.len);
            if (e > s) try out.appendSlice(allocator, sc.text[s..e]);
            return out.toOwnedSlice(allocator);
        }

        const common = try self.commonAncestorContainer();
        var nodes: std.ArrayList(dom.NodeId) = .empty;
        defer nodes.deinit(allocator);
        try collectPreorder(self.doc, common, allocator, &nodes, 0);

        for (nodes.items) |nid| {
            const n = self.doc.get(nid) orelse continue;
            if (n.kind != .text) continue;
            if (nid == self.start_container) {
                const s = @min(self.start_offset, n.text.len);
                try out.appendSlice(allocator, n.text[s..]);
            } else if (nid == self.end_container) {
                const e = @min(self.end_offset, n.text.len);
                try out.appendSlice(allocator, n.text[0..e]);
            } else if (isNodeContained(self, nid)) {
                try out.appendSlice(allocator, n.text);
            }
        }
        _ = ec;
        return out.toOwnedSlice(allocator);
    }

    /// Deletes the contents of this range from the DOM and collapses the range.
    pub fn deleteContents(self: *Range) RangeError!void {
        if (self.collapsed()) return;

        const sc = self.doc.get(self.start_container) orelse return error.InvalidNode;
        const ec = self.doc.get(self.end_container) orelse return error.InvalidNode;

        // Same text/comment node.
        if (self.start_container == self.end_container and sc.isCharacterData()) {
            const s = @min(self.start_offset, sc.text.len);
            const e = @min(self.end_offset, sc.text.len);
            if (e > s) {
                var buf: std.ArrayList(u8) = .empty;
                defer buf.deinit(self.doc.allocator);
                try buf.appendSlice(self.doc.allocator, sc.text[0..s]);
                try buf.appendSlice(self.doc.allocator, sc.text[e..]);
                try self.doc.setTextContent(self.start_container, buf.items);
            }
            self.end_offset = s;
            return;
        }

        const common = try self.commonAncestorContainer();

        // Collect all nodes strictly contained in the range whose parents are NOT also fully contained,
        // then remove them cleanly.
        var to_remove: std.ArrayList(dom.NodeId) = .empty;
        defer to_remove.deinit(self.doc.allocator);
        try collectTopContained(self, common, self.doc.allocator, &to_remove, 0);

        // Trim partial start text node if applicable.
        if (sc.kind == .text and self.start_offset < sc.text.len) {
            const prefix = try self.doc.allocator.dupe(u8, sc.text[0..self.start_offset]);
            defer self.doc.allocator.free(prefix);
            try self.doc.setTextContent(self.start_container, prefix);
        }
        // Trim partial end text node if applicable.
        if (ec.kind == .text and self.end_offset > 0) {
            const cur_ec = self.doc.get(self.end_container).?;
            const off = @min(self.end_offset, cur_ec.text.len);
            const suffix = try self.doc.allocator.dupe(u8, cur_ec.text[off..]);
            defer self.doc.allocator.free(suffix);
            try self.doc.setTextContent(self.end_container, suffix);
        }

        for (to_remove.items) |nid| {
            const n = self.doc.get(nid) orelse continue;
            if (n.parent != dom.none) {
                _ = try self.doc.removeChild(n.parent, nid);
            }
        }

        // Collapse to start boundary (or after start's ancestor under common if start was detached).
        if (self.doc.rootOfTree(self.start_container) == self.doc.rootOfTree(common)) {
            self.collapse(true);
        } else {
            self.start_container = common;
            self.start_offset = 0;
            self.end_container = common;
            self.end_offset = 0;
        }
    }

    /// Clones the contents of this range into a new `DocumentFragment` without mutating the tree.
    pub fn cloneContents(self: *Range) RangeError!dom.NodeId {
        const frag = try self.doc.createDocumentFragment();
        if (self.collapsed()) return frag;

        const sc = self.doc.get(self.start_container) orelse return error.InvalidNode;
        const ec = self.doc.get(self.end_container) orelse return error.InvalidNode;

        if (self.start_container == self.end_container and sc.isCharacterData()) {
            const s = @min(self.start_offset, sc.text.len);
            const e = @min(self.end_offset, sc.text.len);
            const slice = sc.text[s..e];
            const own = try self.doc.allocator.dupe(u8, slice);
            defer self.doc.allocator.free(own);
            const node = try self.doc.cloneNode(self.start_container, false);
            try self.doc.setTextContent(node, own);
            try self.doc.appendChild(frag, node);
            return frag;
        }

        if (self.start_container == self.end_container) {
            // Same element/document container: clone children in [start_offset, end_offset).
            var idx: usize = 0;
            var child = sc.first_child;
            while (child != dom.none) : (idx += 1) {
                const next = self.doc.get(child).?.next_sibling;
                if (idx >= self.start_offset and idx < self.end_offset) {
                    const cloned = try self.doc.cloneNode(child, true);
                    try self.doc.appendChild(frag, cloned);
                }
                child = next;
            }
            return frag;
        }

        const common = try self.commonAncestorContainer();
        if (sc.kind == .text and self.start_offset < sc.text.len) {
            const t = try self.doc.createTextNode(sc.text[self.start_offset..]);
            try self.doc.appendChild(frag, t);
        }

        var top: std.ArrayList(dom.NodeId) = .empty;
        defer top.deinit(self.doc.allocator);
        try collectTopContained(self, common, self.doc.allocator, &top, 0);
        for (top.items) |nid| {
            const cloned = try self.doc.cloneNode(nid, true);
            try self.doc.appendChild(frag, cloned);
        }

        if (ec.kind == .text and self.end_offset > 0) {
            const off = @min(self.end_offset, ec.text.len);
            const t = try self.doc.createTextNode(ec.text[0..off]);
            try self.doc.appendChild(frag, t);
        }

        return frag;
    }

    /// Extracts the contents of this range into a new `DocumentFragment`, removing them from the tree.
    pub fn extractContents(self: *Range) RangeError!dom.NodeId {
        const frag = try self.cloneContents();
        try self.deleteContents();
        return frag;
    }

    /// Inserts `node_id` at the start boundary of this range, splitting a text node if needed.
    pub fn insertNode(self: *Range, node_id: dom.NodeId) RangeError!void {
        const sc = self.doc.get(self.start_container) orelse return error.InvalidNode;
        if (self.doc.get(node_id) == null) return error.InvalidNode;

        if (sc.kind == .text) {
            const parent_id = sc.parent;
            if (parent_id == dom.none) return error.HierarchyRequestError;
            const split_at = @min(self.start_offset, sc.text.len);
            const tail_copy = try self.doc.allocator.dupe(u8, sc.text[split_at..]);
            defer self.doc.allocator.free(tail_copy);
            const head_copy = try self.doc.allocator.dupe(u8, sc.text[0..split_at]);
            defer self.doc.allocator.free(head_copy);

            const after_ref = sc.next_sibling;
            try self.doc.setTextContent(self.start_container, head_copy);

            if (tail_copy.len > 0) {
                const tail_node = try self.doc.createTextNode(tail_copy);
                if (after_ref != dom.none) {
                    try self.doc.insertBefore(parent_id, tail_node, after_ref);
                } else {
                    try self.doc.appendChild(parent_id, tail_node);
                }
                try self.doc.insertBefore(parent_id, node_id, tail_node);
            } else {
                if (after_ref != dom.none) {
                    try self.doc.insertBefore(parent_id, node_id, after_ref);
                } else {
                    try self.doc.appendChild(parent_id, node_id);
                }
            }
            return;
        }

        if (sc.kind != .element and sc.kind != .document) return error.HierarchyRequestError;
        const ref = childAt(self.doc, self.start_container, self.start_offset);
        if (ref != dom.none) {
            try self.doc.insertBefore(self.start_container, node_id, ref);
        } else {
            try self.doc.appendChild(self.start_container, node_id);
        }
    }
};

fn countChildren(doc: *const dom.Dom, parent_id: dom.NodeId) usize {
    const p = doc.get(parent_id) orelse return 0;
    var count: usize = 0;
    var cur = p.first_child;
    while (cur != dom.none and count <= doc.limits.max_nodes) : (count += 1) {
        const n = doc.get(cur) orelse break;
        cur = n.next_sibling;
    }
    return count;
}

fn childIndex(doc: *const dom.Dom, parent_id: dom.NodeId, child_id: dom.NodeId) ?usize {
    const p = doc.get(parent_id) orelse return null;
    var idx: usize = 0;
    var cur = p.first_child;
    while (cur != dom.none and idx <= doc.limits.max_nodes) : (idx += 1) {
        if (cur == child_id) return idx;
        const n = doc.get(cur) orelse break;
        cur = n.next_sibling;
    }
    return null;
}

fn childAt(doc: *const dom.Dom, parent_id: dom.NodeId, target_idx: usize) dom.NodeId {
    const p = doc.get(parent_id) orelse return dom.none;
    var idx: usize = 0;
    var cur = p.first_child;
    while (cur != dom.none and idx <= doc.limits.max_nodes) : (idx += 1) {
        if (idx == target_idx) return cur;
        const n = doc.get(cur) orelse break;
        cur = n.next_sibling;
    }
    return dom.none;
}

/// Compares boundary point `(a_node, a_off)` against `(b_node, b_off)` in the same tree.
/// Returns -1 if A < B, 0 if A == B, 1 if A > B.
pub fn comparePoints(
    doc: *const dom.Dom,
    a_node: dom.NodeId,
    a_off: usize,
    b_node: dom.NodeId,
    b_off: usize,
) i8 {
    if (a_node == b_node) {
        if (a_off < b_off) return -1;
        if (a_off > b_off) return 1;
        return 0;
    }

    // Build ancestor chains up to tree root.
    var a_chain: [260]dom.NodeId = undefined;
    var a_len: usize = 0;
    var cur = a_node;
    while (cur != dom.none and a_len < a_chain.len) {
        a_chain[a_len] = cur;
        a_len += 1;
        cur = (doc.get(cur) orelse break).parent;
    }

    var b_chain: [260]dom.NodeId = undefined;
    var b_len: usize = 0;
    cur = b_node;
    while (cur != dom.none and b_len < b_chain.len) {
        b_chain[b_len] = cur;
        b_len += 1;
        cur = (doc.get(cur) orelse break).parent;
    }

    // Walk from the shared root down to the first divergence.
    var ai = a_len;
    var bi = b_len;
    while (ai > 0 and bi > 0 and a_chain[ai - 1] == b_chain[bi - 1]) {
        ai -= 1;
        bi -= 1;
    }

    // Case 1: a_node is an ancestor of b_node (ai == 0, bi > 0).
    if (ai == 0 and bi > 0) {
        const b_child = b_chain[bi - 1];
        const idx = childIndex(doc, a_node, b_child) orelse 0;
        return if (a_off <= idx) -1 else 1;
    }

    // Case 2: b_node is an ancestor of a_node (bi == 0, ai > 0).
    if (bi == 0 and ai > 0) {
        const a_child = a_chain[ai - 1];
        const idx = childIndex(doc, b_node, a_child) orelse 0;
        return if (idx < b_off) -1 else 1;
    }

    // Case 3: Diverged under common parent.
    if (ai > 0 and bi > 0) {
        const a_branch = a_chain[ai - 1];
        const b_branch = b_chain[bi - 1];
        const parent_id = (doc.get(a_branch) orelse return 0).parent;
        const idx_a = childIndex(doc, parent_id, a_branch) orelse 0;
        const idx_b = childIndex(doc, parent_id, b_branch) orelse 0;
        if (idx_a < idx_b) return -1;
        if (idx_a > idx_b) return 1;
    }
    return 0;
}

fn isNodeContained(range: *const Range, nid: dom.NodeId) bool {
    const n = range.doc.get(nid) orelse return false;
    if (n.parent == dom.none) return false;
    const idx = childIndex(range.doc, n.parent, nid) orelse return false;
    const after_start = comparePoints(range.doc, n.parent, idx, range.start_container, range.start_offset) >= 0;
    const before_end = comparePoints(range.doc, n.parent, idx + 1, range.end_container, range.end_offset) <= 0;
    return after_start and before_end;
}

fn collectPreorder(
    doc: *const dom.Dom,
    cur: dom.NodeId,
    allocator: std.mem.Allocator,
    out: *std.ArrayList(dom.NodeId),
    depth: usize,
) RangeError!void {
    if (depth > doc.limits.max_depth) return;
    const n = doc.get(cur) orelse return;
    try out.append(allocator, cur);
    var child = n.first_child;
    var steps: usize = 0;
    while (child != dom.none and steps <= doc.limits.max_nodes) : (steps += 1) {
        try collectPreorder(doc, child, allocator, out, depth + 1);
        child = (doc.get(child) orelse break).next_sibling;
    }
}

fn collectTopContained(
    range: *const Range,
    cur: dom.NodeId,
    allocator: std.mem.Allocator,
    out: *std.ArrayList(dom.NodeId),
    depth: usize,
) RangeError!void {
    if (depth > range.doc.limits.max_depth) return;
    const n = range.doc.get(cur) orelse return;
    var child = n.first_child;
    var steps: usize = 0;
    while (child != dom.none and steps <= range.doc.limits.max_nodes) : (steps += 1) {
        if (isNodeContained(range, child)) {
            try out.append(allocator, child);
        } else {
            try collectTopContained(range, child, allocator, out, depth + 1);
        }
        child = (range.doc.get(child) orelse break).next_sibling;
    }
}
