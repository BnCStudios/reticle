const std = @import("std");
const dom = @import("dom.zig");

pub const WhatToShow = struct {
    pub const SHOW_ALL: u32 = 0xFFFF_FFFF;
    pub const SHOW_ELEMENT: u32 = 0x0000_0001;
    pub const SHOW_TEXT: u32 = 0x0000_0004;
    pub const SHOW_CDATA_SECTION: u32 = 0x0000_0008;
    pub const SHOW_PROCESSING_INSTRUCTION: u32 = 0x0000_0040;
    pub const SHOW_COMMENT: u32 = 0x0000_0080;
    pub const SHOW_DOCUMENT: u32 = 0x0000_0100;
    pub const SHOW_DOCUMENT_TYPE: u32 = 0x0000_0200;
    pub const SHOW_DOCUMENT_FRAGMENT: u32 = 0x0000_0400;
};

pub const FilterResult = enum(u8) {
    accept = 1,
    reject = 2,
    skip = 3,
};

pub const NodeFilterFn = *const fn (ctx: ?*anyopaque, doc: *const dom.Dom, node_id: dom.NodeId) FilterResult;

fn matchesWhatToShow(doc: *const dom.Dom, node_id: dom.NodeId, what_to_show: u32) bool {
    const n = doc.get(node_id) orelse return false;
    const bit: u32 = switch (n.nodeType()) {
        1 => WhatToShow.SHOW_ELEMENT,
        3 => WhatToShow.SHOW_TEXT,
        4 => WhatToShow.SHOW_CDATA_SECTION,
        7 => WhatToShow.SHOW_PROCESSING_INSTRUCTION,
        8 => WhatToShow.SHOW_COMMENT,
        9 => WhatToShow.SHOW_DOCUMENT,
        10 => WhatToShow.SHOW_DOCUMENT_TYPE,
        11 => WhatToShow.SHOW_DOCUMENT_FRAGMENT,
        else => 0,
    };
    return (what_to_show & bit) != 0;
}

fn filterNode(
    doc: *const dom.Dom,
    node_id: dom.NodeId,
    what_to_show: u32,
    filter: ?NodeFilterFn,
    filter_ctx: ?*anyopaque,
) FilterResult {
    if (!matchesWhatToShow(doc, node_id, what_to_show)) return .skip;
    if (filter) |f| {
        return f(filter_ctx, doc, node_id);
    }
    return .accept;
}

/// WHATWG DOM §6.2 TreeWalker.
pub const TreeWalker = struct {
    doc: *const dom.Dom,
    root: dom.NodeId,
    what_to_show: u32 = WhatToShow.SHOW_ALL,
    filter: ?NodeFilterFn = null,
    filter_ctx: ?*anyopaque = null,
    current_node: dom.NodeId,

    pub fn init(
        doc: *const dom.Dom,
        root: dom.NodeId,
        what_to_show: u32,
        filter: ?NodeFilterFn,
        filter_ctx: ?*anyopaque,
    ) TreeWalker {
        return .{
            .doc = doc,
            .root = root,
            .what_to_show = what_to_show,
            .filter = filter,
            .filter_ctx = filter_ctx,
            .current_node = root,
        };
    }

    pub fn parentNode(self: *TreeWalker) ?dom.NodeId {
        var node = self.current_node;
        var steps: usize = 0;
        const max_steps = self.doc.limits.max_depth + 4;
        while (node != dom.none and node != self.root and steps <= max_steps) : (steps += 1) {
            const n = self.doc.get(node) orelse return null;
            node = n.parent;
            if (node != dom.none and filterNode(self.doc, node, self.what_to_show, self.filter, self.filter_ctx) == .accept) {
                self.current_node = node;
                return node;
            }
        }
        return null;
    }

    pub fn firstChild(self: *TreeWalker) ?dom.NodeId {
        return self.traverseChildren(true);
    }

    pub fn lastChild(self: *TreeWalker) ?dom.NodeId {
        return self.traverseChildren(false);
    }

    pub fn previousSibling(self: *TreeWalker) ?dom.NodeId {
        return self.traverseSiblings(false);
    }

    pub fn nextSibling(self: *TreeWalker) ?dom.NodeId {
        return self.traverseSiblings(true);
    }

    pub fn previousNode(self: *TreeWalker) ?dom.NodeId {
        var node = self.current_node;
        var steps: usize = 0;
        const max_steps = self.doc.limits.max_nodes * 2 + 16;

        while (node != self.root and steps <= max_steps) : (steps += 1) {
            const cur_n = self.doc.get(node) orelse return null;
            var sibling = cur_n.prev_sibling;
            while (sibling != dom.none and steps <= max_steps) : (steps += 1) {
                node = sibling;
                var result = filterNode(self.doc, node, self.what_to_show, self.filter, self.filter_ctx);
                while (result != .reject and steps <= max_steps) : (steps += 1) {
                    const sn = self.doc.get(node) orelse break;
                    if (sn.last_child == dom.none) break;
                    node = sn.last_child;
                    result = filterNode(self.doc, node, self.what_to_show, self.filter, self.filter_ctx);
                }
                if (result == .accept) {
                    self.current_node = node;
                    return node;
                }
                sibling = (self.doc.get(node) orelse break).prev_sibling;
            }
            if (node == self.root) return null;
            const p = (self.doc.get(node) orelse return null).parent;
            if (p == dom.none) return null;
            node = p;
            if (filterNode(self.doc, node, self.what_to_show, self.filter, self.filter_ctx) == .accept) {
                self.current_node = node;
                return node;
            }
        }
        return null;
    }

    pub fn nextNode(self: *TreeWalker) ?dom.NodeId {
        var node = self.current_node;
        var result: FilterResult = .accept;
        var steps: usize = 0;
        const max_steps = self.doc.limits.max_nodes * 2 + 16;

        while (steps <= max_steps) : (steps += 1) {
            while (result != .reject and steps <= max_steps) : (steps += 1) {
                const n = self.doc.get(node) orelse return null;
                if (n.first_child == dom.none) break;
                node = n.first_child;
                result = filterNode(self.doc, node, self.what_to_show, self.filter, self.filter_ctx);
                if (result == .accept) {
                    self.current_node = node;
                    return node;
                }
            }

            var sibling: dom.NodeId = dom.none;
            var temp = node;
            while (temp != dom.none and steps <= max_steps) : (steps += 1) {
                if (temp == self.root) return null;
                const tn = self.doc.get(temp) orelse return null;
                if (tn.next_sibling != dom.none) {
                    sibling = tn.next_sibling;
                    break;
                }
                temp = tn.parent;
            }
            if (sibling == dom.none) return null;
            node = sibling;
            result = filterNode(self.doc, node, self.what_to_show, self.filter, self.filter_ctx);
            if (result == .accept) {
                self.current_node = node;
                return node;
            }
        }
        return null;
    }

    fn traverseChildren(self: *TreeWalker, first: bool) ?dom.NodeId {
        const cur_n = self.doc.get(self.current_node) orelse return null;
        var node = if (first) cur_n.first_child else cur_n.last_child;
        var steps: usize = 0;
        const max_steps = self.doc.limits.max_nodes * 2 + 16;

        while (node != dom.none and steps <= max_steps) : (steps += 1) {
            const result = filterNode(self.doc, node, self.what_to_show, self.filter, self.filter_ctx);
            if (result == .accept) {
                self.current_node = node;
                return node;
            }
            if (result == .skip) {
                const n = self.doc.get(node) orelse return null;
                const child = if (first) n.first_child else n.last_child;
                if (child != dom.none) {
                    node = child;
                    continue;
                }
            }
            while (node != dom.none and steps <= max_steps) : (steps += 1) {
                const n = self.doc.get(node) orelse return null;
                const sib = if (first) n.next_sibling else n.prev_sibling;
                if (sib != dom.none) {
                    node = sib;
                    break;
                }
                const parent = n.parent;
                if (parent == dom.none or parent == self.root or parent == self.current_node) {
                    return null;
                }
                node = parent;
            }
        }
        return null;
    }

    fn traverseSiblings(self: *TreeWalker, next: bool) ?dom.NodeId {
        var node = self.current_node;
        if (node == self.root) return null;
        var steps: usize = 0;
        const max_steps = self.doc.limits.max_nodes * 2 + 16;

        while (steps <= max_steps) : (steps += 1) {
            const n = self.doc.get(node) orelse return null;
            var sibling = if (next) n.next_sibling else n.prev_sibling;
            while (sibling != dom.none and steps <= max_steps) : (steps += 1) {
                node = sibling;
                const result = filterNode(self.doc, node, self.what_to_show, self.filter, self.filter_ctx);
                if (result == .accept) {
                    self.current_node = node;
                    return node;
                }
                const sn = self.doc.get(node) orelse return null;
                sibling = if (next) sn.first_child else sn.last_child;
                if (result == .reject or sibling == dom.none) {
                    sibling = if (next) sn.next_sibling else sn.prev_sibling;
                }
            }
            const parent = (self.doc.get(node) orelse return null).parent;
            if (parent == dom.none or parent == self.root) return null;
            node = parent;
            if (filterNode(self.doc, node, self.what_to_show, self.filter, self.filter_ctx) == .accept) {
                return null;
            }
        }
        return null;
    }
};

/// WHATWG DOM §6.1 NodeIterator.
pub const NodeIterator = struct {
    doc: *const dom.Dom,
    root: dom.NodeId,
    what_to_show: u32 = WhatToShow.SHOW_ALL,
    filter: ?NodeFilterFn = null,
    filter_ctx: ?*anyopaque = null,
    reference_node: dom.NodeId,
    pointer_before_reference_node: bool = true,

    pub fn init(
        doc: *const dom.Dom,
        root: dom.NodeId,
        what_to_show: u32,
        filter: ?NodeFilterFn,
        filter_ctx: ?*anyopaque,
    ) NodeIterator {
        return .{
            .doc = doc,
            .root = root,
            .what_to_show = what_to_show,
            .filter = filter,
            .filter_ctx = filter_ctx,
            .reference_node = root,
            .pointer_before_reference_node = true,
        };
    }

    pub fn nextNode(self: *NodeIterator) ?dom.NodeId {
        return self.traverse(true);
    }

    pub fn previousNode(self: *NodeIterator) ?dom.NodeId {
        return self.traverse(false);
    }

    fn traverse(self: *NodeIterator, forward: bool) ?dom.NodeId {
        var node = self.reference_node;
        var before = self.pointer_before_reference_node;
        var steps: usize = 0;
        const max_steps = self.doc.limits.max_nodes * 2 + 16;

        while (steps <= max_steps) : (steps += 1) {
            if (forward) {
                if (!before) {
                    node = nextInTreeOrder(self.doc, self.root, node) orelse return null;
                } else {
                    before = false;
                }
            } else {
                if (before) {
                    node = prevInTreeOrder(self.doc, self.root, node) orelse return null;
                } else {
                    before = true;
                }
            }

            const result = filterNode(self.doc, node, self.what_to_show, self.filter, self.filter_ctx);
            if (result == .accept) {
                self.reference_node = node;
                self.pointer_before_reference_node = before;
                return node;
            }
        }
        return null;
    }
};

pub fn nextInTreeOrder(doc: *const dom.Dom, root: dom.NodeId, cur: dom.NodeId) ?dom.NodeId {
    const n = doc.get(cur) orelse return null;
    if (n.first_child != dom.none) return n.first_child;

    var node = cur;
    var steps: usize = 0;
    while (node != dom.none and node != root and steps <= doc.limits.max_depth) : (steps += 1) {
        const cn = doc.get(node) orelse return null;
        if (cn.next_sibling != dom.none) return cn.next_sibling;
        node = cn.parent;
    }
    return null;
}

fn prevInTreeOrder(doc: *const dom.Dom, root: dom.NodeId, cur: dom.NodeId) ?dom.NodeId {
    if (cur == root) return null;
    const n = doc.get(cur) orelse return null;
    if (n.prev_sibling != dom.none) {
        var node = n.prev_sibling;
        var steps: usize = 0;
        while (steps <= doc.limits.max_depth) : (steps += 1) {
            const sn = doc.get(node) orelse return node;
            if (sn.last_child == dom.none) return node;
            node = sn.last_child;
        }
        return node;
    }
    if (n.parent != dom.none) return n.parent;
    return null;
}
