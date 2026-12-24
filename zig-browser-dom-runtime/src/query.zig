const std = @import("std");
const css_mod = @import("css");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

pub fn getElementById(self: *const Dom, id_str: []const u8) ?NodeId {
    return self.getElementByIdIn(self.root, id_str);
}

pub fn getElementByIdIn(self: *const Dom, scope_id: NodeId, id_str: []const u8) ?NodeId {
    if (id_str.len == 0 or scope_id == none) return null;
    return findByIdRec(self, scope_id, id_str, 0);
}

fn findByIdRec(self: *const Dom, cur: NodeId, want: []const u8, depth: usize) ?NodeId {
    if (depth > self.limits.max_depth) return null;
    const n = self.get(cur) orelse return null;
    if (n.kind == .element) {
        if (self.getAttribute(cur, "id")) |v| {
            if (std.mem.eql(u8, v, want)) return cur;
        }
    }
    var child = n.first_child;
    while (child != none) {
        if (findByIdRec(self, child, want, depth + 1)) |found| return found;
        child = self.nodes.items[child].next_sibling;
    }
    return null;
}

pub fn getElementsByTagName(self: *const Dom, allocator: std.mem.Allocator, tag: []const u8) ![]NodeId {
    var out: std.ArrayList(NodeId) = .empty;
    errdefer out.deinit(allocator);
    if (self.root != none) {
        try collectByTag(self, self.root, tag, allocator, &out, 0);
    }
    return out.toOwnedSlice(allocator);
}

fn collectByTag(
    self: *const Dom,
    cur: NodeId,
    tag: []const u8,
    allocator: std.mem.Allocator,
    out: *std.ArrayList(NodeId),
    depth: usize,
) !void {
    if (depth > self.limits.max_depth or out.items.len >= self.limits.max_selector_results) return;
    const n = self.get(cur) orelse return;
    if (n.kind == .element and (std.mem.eql(u8, tag, "*") or std.ascii.eqlIgnoreCase(n.tag, tag))) {
        try out.append(allocator, cur);
    }
    var child = n.first_child;
    while (child != none) {
        try collectByTag(self, child, tag, allocator, out, depth + 1);
        child = self.nodes.items[child].next_sibling;
    }
}

pub fn getElementsByClassName(self: *const Dom, allocator: std.mem.Allocator, class_name: []const u8) ![]NodeId {
    var out: std.ArrayList(NodeId) = .empty;
    errdefer out.deinit(allocator);
    if (self.root != none and class_name.len > 0) {
        try collectByClass(self, self.root, class_name, allocator, &out, 0);
    }
    return out.toOwnedSlice(allocator);
}

fn collectByClass(
    self: *const Dom,
    cur: NodeId,
    class_name: []const u8,
    allocator: std.mem.Allocator,
    out: *std.ArrayList(NodeId),
    depth: usize,
) !void {
    if (depth > self.limits.max_depth or out.items.len >= self.limits.max_selector_results) return;
    const n = self.get(cur) orelse return;
    if (n.kind == .element and self.classListContains(cur, class_name)) {
        try out.append(allocator, cur);
    }
    var child = n.first_child;
    while (child != none) {
        try collectByClass(self, child, class_name, allocator, out, depth + 1);
        child = self.nodes.items[child].next_sibling;
    }
}

fn parseSelectorList(
    self: *const Dom,
    aa: std.mem.Allocator,
    selector_list: []const u8,
) ![]css_mod.ComplexSelector {
    const trimmed_all = std.mem.trim(u8, selector_list, " \t\n\r\x0c");
    if (trimmed_all.len == 0) return error.InvalidSelector;

    var selectors: std.ArrayList(css_mod.ComplexSelector) = .empty;
    var start: usize = 0;
    var paren_depth: usize = 0;
    var bracket_depth: usize = 0;
    var quote: u8 = 0;
    var escaped = false;

    for (selector_list, 0..) |c, idx| {
        if (escaped) {
            escaped = false;
            continue;
        }
        if (c == '\\') {
            escaped = true;
            continue;
        }
        if (quote != 0) {
            if (c == quote) quote = 0;
            continue;
        }
        if (c == '"' or c == '\'') {
            quote = c;
            continue;
        }
        if (c == '(') {
            paren_depth += 1;
        } else if (c == ')') {
            if (paren_depth == 0) return error.InvalidSelector;
            paren_depth -= 1;
        } else if (c == '[') {
            bracket_depth += 1;
        } else if (c == ']') {
            if (bracket_depth == 0) return error.InvalidSelector;
            bracket_depth -= 1;
        } else if (c == ',' and paren_depth == 0 and bracket_depth == 0) {
            const seg = std.mem.trim(u8, selector_list[start..idx], " \t\n\r\x0c");
            if (seg.len == 0) return error.InvalidSelector;
            const parsed = try css_mod.selector.parseSelector(aa, seg, self.limits.max_not_depth);
            try selectors.append(aa, parsed);
            start = idx + 1;
        }
    }
    if (quote != 0 or paren_depth != 0 or bracket_depth != 0 or escaped) {
        return error.InvalidSelector;
    }
    const last_seg = std.mem.trim(u8, selector_list[start..], " \t\n\r\x0c");
    if (last_seg.len == 0) return error.InvalidSelector;
    const last_parsed = try css_mod.selector.parseSelector(aa, last_seg, self.limits.max_not_depth);
    try selectors.append(aa, last_parsed);
    return selectors.toOwnedSlice(aa);
}

const SelectorSnapshot = struct {
    elem_node_ids: []NodeId,
    node_to_elem: []?usize,
    css_elems: []css_mod.Element,
};

fn buildSelectorSnapshot(
    self: *const Dom,
    aa: std.mem.Allocator,
    tree_root: NodeId,
) !SelectorSnapshot {
    var elem_node_ids: std.ArrayList(NodeId) = .empty;
    const node_to_elem = try aa.alloc(?usize, self.nodes.items.len);
    @memset(node_to_elem, null);

    if (tree_root != none) {
        try collectLiveElements(self, tree_root, aa, &elem_node_ids, node_to_elem, 0);
    }

    const css_elems = try aa.alloc(css_mod.Element, elem_node_ids.items.len);
    for (elem_node_ids.items, 0..) |nid, eidx| {
        const node = &self.nodes.items[nid];

        const attrs = try aa.alloc(css_mod.Attribute, node.attrs.items.len);
        for (node.attrs.items, 0..) |a, ai| {
            attrs[ai] = .{ .name = a.name, .value = a.value };
        }

        var cls_list: std.ArrayList([]const u8) = .empty;
        if (self.getAttribute(nid, "class")) |raw_cls| {
            var cit = std.mem.tokenizeAny(u8, raw_cls, " \t\n\r\x0c");
            while (cit.next()) |tok| {
                try cls_list.append(aa, tok);
            }
        }

        const parent_eidx: ?usize = if (node.parent != none and node.parent < node_to_elem.len)
            node_to_elem[node.parent]
        else
            null;

        var prev_eidx: ?usize = null;
        var ps = node.prev_sibling;
        while (ps != none) {
            if (self.nodes.items[ps].kind == .element) {
                prev_eidx = node_to_elem[ps];
                break;
            }
            ps = self.nodes.items[ps].prev_sibling;
        }

        var next_eidx: ?usize = null;
        var ns = node.next_sibling;
        while (ns != none) {
            if (self.nodes.items[ns].kind == .element) {
                next_eidx = node_to_elem[ns];
                break;
            }
            ns = self.nodes.items[ns].next_sibling;
        }

        const disabled = node.form_state.disabled orelse self.hasAttribute(nid, "disabled");
        const checked = node.form_state.checked orelse self.hasAttribute(nid, "checked");

        css_elems[eidx] = .{
            .tag = node.tag,
            .id = self.getAttribute(nid, "id"),
            .classes = try cls_list.toOwnedSlice(aa),
            .attrs = attrs,
            .state = .{
                .hover = node.hover,
                .focus = node.focus,
                .disabled = disabled,
                .checked = checked,
            },
            .parent = parent_eidx,
            .prev_sibling = prev_eidx,
            .next_sibling = next_eidx,
        };
    }

    return .{
        .elem_node_ids = try elem_node_ids.toOwnedSlice(aa),
        .node_to_elem = node_to_elem,
        .css_elems = css_elems,
    };
}

pub fn matches(self: *const Dom, allocator: std.mem.Allocator, element_id: NodeId, selector_list: []const u8) !bool {
    const node = self.get(element_id) orelse return error.InvalidNode;
    if (node.kind != .element) return false;

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const selectors = try parseSelectorList(self, aa, selector_list);
    const tree_root = self.rootOfTree(element_id);
    const snap = try buildSelectorSnapshot(self, aa, tree_root);
    const eidx = snap.node_to_elem[element_id] orelse return false;

    for (selectors) |sel| {
        if (css_mod.selector.matches(sel, snap.css_elems, eidx)) {
            return true;
        }
    }
    return false;
}

pub fn closest(self: *const Dom, allocator: std.mem.Allocator, element_id: NodeId, selector_list: []const u8) !?NodeId {
    const node = self.get(element_id) orelse return error.InvalidNode;
    if (node.kind != .element) return null;

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const selectors = try parseSelectorList(self, aa, selector_list);
    const tree_root = self.rootOfTree(element_id);
    const snap = try buildSelectorSnapshot(self, aa, tree_root);

    var cur: NodeId = element_id;
    var steps: usize = 0;
    while (cur != none and steps <= self.limits.max_depth) : (steps += 1) {
        const cn = self.get(cur) orelse break;
        if (cn.kind == .element) {
            if (snap.node_to_elem[cur]) |eidx| {
                for (selectors) |sel| {
                    if (css_mod.selector.matches(sel, snap.css_elems, eidx)) {
                        return cur;
                    }
                }
            }
        }
        cur = cn.parent;
    }
    return null;
}

pub fn querySelector(self: *const Dom, allocator: std.mem.Allocator, selector_list: []const u8) !?NodeId {
    const all = try self.querySelectorAll(allocator, selector_list);
    defer allocator.free(all);
    return if (all.len > 0) all[0] else null;
}

pub fn querySelectorAll(self: *const Dom, allocator: std.mem.Allocator, selector_list: []const u8) ![]NodeId {
    if (self.root == none) {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        _ = try parseSelectorList(self, arena.allocator(), selector_list);
        return try allocator.alloc(NodeId, 0);
    }
    return self.querySelectorAllIn(allocator, self.root, selector_list);
}

pub fn querySelectorIn(
    self: *const Dom,
    allocator: std.mem.Allocator,
    scope_id: NodeId,
    selector_list: []const u8,
) !?NodeId {
    const all = try self.querySelectorAllIn(allocator, scope_id, selector_list);
    defer allocator.free(all);
    return if (all.len > 0) all[0] else null;
}

pub fn querySelectorAllIn(
    self: *const Dom,
    allocator: std.mem.Allocator,
    scope_id: NodeId,
    selector_list: []const u8,
) ![]NodeId {
    const scope_node = self.get(scope_id) orelse return error.InvalidNode;
    if (scope_node.kind != .element and scope_node.kind != .document) {
        return error.InvalidNode;
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const selectors = try parseSelectorList(self, aa, selector_list);
    const tree_root = self.rootOfTree(scope_id);
    const snap = try buildSelectorSnapshot(self, aa, tree_root);

    // Collect candidate descendant element IDs inside scope_id (excluding scope_id itself).
    var candidates: std.ArrayList(NodeId) = .empty;
    var child = scope_node.first_child;
    while (child != none) {
        try collectSubtreeElementIds(self, child, aa, &candidates, 0);
        child = self.nodes.items[child].next_sibling;
    }

    var results: std.ArrayList(NodeId) = .empty;
    errdefer results.deinit(allocator);

    for (candidates.items) |nid| {
        if (results.items.len >= self.limits.max_selector_results) break;
        const eidx = snap.node_to_elem[nid] orelse continue;
        for (selectors) |sel| {
            if (css_mod.selector.matches(sel, snap.css_elems, eidx)) {
                try results.append(allocator, nid);
                break;
            }
        }
    }

    return results.toOwnedSlice(allocator);
}

fn collectSubtreeElementIds(
    self: *const Dom,
    cur: NodeId,
    aa: std.mem.Allocator,
    out_ids: *std.ArrayList(NodeId),
    depth: usize,
) !void {
    if (depth > self.limits.max_depth) return;
    const n = self.get(cur) orelse return;
    if (n.kind == .element) {
        try out_ids.append(aa, cur);
    }
    var child = n.first_child;
    while (child != none) {
        try collectSubtreeElementIds(self, child, aa, out_ids, depth + 1);
        child = self.nodes.items[child].next_sibling;
    }
}

fn collectLiveElements(
    self: *const Dom,
    cur: NodeId,
    aa: std.mem.Allocator,
    out_ids: *std.ArrayList(NodeId),
    node_to_elem: []?usize,
    depth: usize,
) !void {
    if (depth > self.limits.max_depth) return;
    const n = self.get(cur) orelse return;
    if (n.kind == .element) {
        node_to_elem[cur] = out_ids.items.len;
        try out_ids.append(aa, cur);
    }
    var child = n.first_child;
    while (child != none) {
        try collectLiveElements(self, child, aa, out_ids, node_to_elem, depth + 1);
        child = self.nodes.items[child].next_sibling;
    }
}
