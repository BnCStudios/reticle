const std = @import("std");
const css_mod = @import("css");
const dom = @import("dom.zig");
const names = @import("names.zig");
const node_mod = @import("node.zig");
const NodeTable = @import("node_table.zig").NodeTable;
const traversal = @import("traversal.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

pub fn getElementById(self: *const Dom, id_str: []const u8) ?NodeId {
    return self.getElementByIdIn(self.root, id_str);
}

pub fn getElementByIdIn(self: *const Dom, scope_id: NodeId, id_str: []const u8) ?NodeId {
    var visited: usize = 0;
    return self.findElementById(scope_id, id_str, &visited);
}

/// The first element in `scope_id` with the id `want`. `visited` grows by the nodes that were looked at.
pub fn findElementById(self: *const Dom, scope_id: NodeId, want: []const u8, visited: *usize) ?NodeId {
    if (want.len == 0) return null;
    var cur: ?NodeId = if (self.get(scope_id) == null) null else scope_id;
    while (cur) |id| : (cur = traversal.nextInTreeOrder(self, scope_id, id)) {
        visited.* += 1;
        for (self.nodes.at(id).attrs.items) |attr| {
            // Few attributes have the value, so their names are looked at last.
            if (!std.mem.eql(u8, attr.value, want)) continue;
            if (std.mem.eql(u8, self.getAttribute(id, "id") orelse break, want)) return id;
            break;
        }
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
        child = self.nodes.at(child).next_sibling;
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
        child = self.nodes.at(child).next_sibling;
    }
}

pub fn isValidSelector(self: *const Dom, allocator: std.mem.Allocator, selector_list: []const u8) error{OutOfMemory}!bool {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    _ = parseSelectorList(self, arena.allocator(), selector_list) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else false;
    return true;
}

/// The text with everything closed that is still open at its end, which is no error in CSS.
fn closed(aa: std.mem.Allocator, text: []const u8) ![]const u8 {
    var parentheses: usize = 0;
    var in_brackets = false;
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < text.len) : (i += 1) switch (text[i]) {
        '\\' => i += 1,
        '"', '\'' => |c| {
            if (quote == 0) quote = c else if (quote == c) quote = 0;
        },
        else => |c| if (quote == 0) switch (c) {
            '[' => in_brackets = true,
            ']' => in_brackets = false,
            '(' => if (!in_brackets) {
                parentheses += 1;
            },
            ')' => if (!in_brackets) {
                parentheses -|= 1;
            },
            else => {},
        },
    };
    if (quote == 0 and !in_brackets and parentheses == 0) return text;
    var out: std.ArrayList(u8) = try .initCapacity(aa, text.len + 2 + parentheses);
    out.appendSliceAssumeCapacity(text);
    if (quote != 0) out.appendAssumeCapacity(quote);
    if (in_brackets) out.appendAssumeCapacity(']');
    out.appendNTimesAssumeCapacity(')', parentheses);
    return out.items;
}

fn parseSelectorList(
    self: *const Dom,
    aa: std.mem.Allocator,
    given: []const u8,
) ![]css_mod.ComplexSelector {
    const selector_list = try closed(aa, given);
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

/// Whether telling if an element matches takes more of the tree than the element and its ancestors.
pub fn looksAround(selector_list: []const u8) bool {
    return std.mem.indexOfAny(u8, selector_list, "+~:") != null;
}

/// Which of the elements of a snapshot each node is.
const Places = NodeTable.PerNode(?usize);

const SelectorSnapshot = struct {
    elem_node_ids: []NodeId,
    node_to_elem: Places,
    css_elems: []css_mod.Element,
};

fn buildSelectorSnapshot(
    self: *const Dom,
    aa: std.mem.Allocator,
    tree_root: NodeId,
) !SelectorSnapshot {
    var elem_node_ids: std.ArrayList(NodeId) = .empty;
    const node_to_elem = try self.nodes.perNode(?usize, aa, null);

    if (tree_root != none) {
        var walk = self.nodes.walk();
        try collectLiveElements(self, &walk, tree_root, aa, &elem_node_ids, node_to_elem, 0);
    }
    return .{
        .elem_node_ids = elem_node_ids.items,
        .node_to_elem = node_to_elem,
        .css_elems = try describe(self, aa, elem_node_ids.items, node_to_elem),
    };
}

fn elementAt(node_to_elem: ?Places, id: NodeId) ?usize {
    const places = node_to_elem orelse return null;
    return places.get(id) orelse null;
}

/// What selectors ask of these elements.
fn describe(
    self: *const Dom,
    aa: std.mem.Allocator,
    elem_node_ids: []const NodeId,
    node_to_elem: ?Places,
) ![]css_mod.Element {
    const css_elems = try aa.alloc(css_mod.Element, elem_node_ids.len);
    for (elem_node_ids, 0..) |nid, eidx| {
        const node = self.nodes.at(nid);

        const attrs = try aa.alloc(css_mod.Attribute, node.attrs.items.len);
        for (node.attrs.items, 0..) |a, ai| {
            attrs[ai] = .{ .name = a.localName(), .namespace = a.uri() orelse "", .value = a.value };
        }

        var cls_list: std.ArrayList([]const u8) = .empty;
        if (self.getAttribute(nid, "class")) |raw_cls| {
            var cit = std.mem.tokenizeAny(u8, raw_cls, " \t\n\r\x0c");
            while (cit.next()) |tok| {
                try cls_list.append(aa, tok);
            }
        }

        const parent_eidx = elementAt(node_to_elem, node.parent);

        var prev_eidx: ?usize = null;
        var ps = node.prev_sibling;
        while (ps != none) {
            if (self.nodes.at(ps).kind == .element) {
                prev_eidx = elementAt(node_to_elem, ps);
                break;
            }
            ps = self.nodes.at(ps).prev_sibling;
        }

        var next_eidx: ?usize = null;
        var ns = node.next_sibling;
        while (ns != none) {
            if (self.nodes.at(ns).kind == .element) {
                next_eidx = elementAt(node_to_elem, ns);
                break;
            }
            ns = self.nodes.at(ns).next_sibling;
        }

        const disabled = node.form_state.disabled orelse self.hasAttribute(nid, "disabled");
        const checked = node.form_state.checked orelse self.hasAttribute(nid, "checked");

        css_elems[eidx] = .{
            .tag = node.tag,
            .namespace = names.namespaceOf(node) orelse "",
            .has_exact_names = node.in_xml,
            .is_document_element = self.isDocument(node.parent),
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

    return css_elems;
}

pub fn matches(self: *const Dom, allocator: std.mem.Allocator, element_id: NodeId, selector_list: []const u8) !bool {
    return try firstMatch(self, allocator, element_id, selector_list, false) != null;
}

pub fn closest(self: *const Dom, allocator: std.mem.Allocator, element_id: NodeId, selector_list: []const u8) !?NodeId {
    return try firstMatch(self, allocator, element_id, selector_list, true);
}

/// The first of an element and, if `outwards`, its ancestors that matches.
fn firstMatch(self: *const Dom, allocator: std.mem.Allocator, element_id: NodeId, selector_list: []const u8, outwards: bool) !?NodeId {
    const node = self.get(element_id) orelse return error.InvalidNode;
    if (node.kind != .element) return null;

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const selectors = try parseSelectorList(self, aa, selector_list);
    if (!looksAround(selector_list)) {
        var path: std.ArrayList(NodeId) = .empty;
        var cur = element_id;
        while (self.get(cur)) |n| : (cur = n.parent) if (n.kind == .element) try path.append(aa, cur);
        const elements = try describe(self, aa, path.items, null);
        for (elements[0 .. elements.len - 1], 1..) |*e, parent| e.parent = parent;
        for (path.items[0..if (outwards) path.items.len else 1], 0..) |id, i| if (matchesAny(selectors, elements, i, null)) return id;
        return null;
    }

    const snap = try buildSelectorSnapshot(self, aa, self.rootOfTree(element_id));
    const scope = elementAt(snap.node_to_elem, element_id) orelse return null;
    var cur: ?usize = scope;
    while (cur) |i| : (cur = snap.css_elems[i].parent) {
        if (matchesAny(selectors, snap.css_elems, i, scope)) return snap.elem_node_ids[i];
        if (!outwards) break;
    }
    return null;
}

/// `scope` is what `:scope` stands for.
fn matchesAny(selectors: []const css_mod.ComplexSelector, elements: []const css_mod.Element, index: usize, scope: ?usize) bool {
    for (selectors) |sel| {
        if (css_mod.selector.matchesWithScope(sel, elements, index, scope, css_mod.selector.default_max_match_work)) return true;
    }
    return false;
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
    var walk = self.nodes.walk();
    var child = scope_node.first_child;
    while (walk.get(child)) |c| : (child = c.next_sibling) try collectSubtreeElementIds(self, &walk, child, aa, &candidates, 0);

    var results: std.ArrayList(NodeId) = .empty;
    errdefer results.deinit(allocator);

    for (candidates.items) |nid| {
        if (results.items.len >= self.limits.max_selector_results) break;
        const eidx = elementAt(snap.node_to_elem, nid) orelse continue;
        if (matchesAny(selectors, snap.css_elems, eidx, elementAt(snap.node_to_elem, scope_id))) try results.append(allocator, nid);
    }

    return results.toOwnedSlice(allocator);
}

fn collectSubtreeElementIds(
    self: *const Dom,
    walk: *NodeTable.Walk,
    cur: NodeId,
    aa: std.mem.Allocator,
    out_ids: *std.ArrayList(NodeId),
    depth: usize,
) !void {
    if (depth > self.limits.max_depth) return;
    const n = walk.get(cur) orelse return;
    if (n.kind == .element) {
        try out_ids.append(aa, cur);
    }
    var child = n.first_child;
    while (walk.get(child)) |c| : (child = c.next_sibling) try collectSubtreeElementIds(self, walk, child, aa, out_ids, depth + 1);
}

fn collectLiveElements(
    self: *const Dom,
    walk: *NodeTable.Walk,
    cur: NodeId,
    aa: std.mem.Allocator,
    out_ids: *std.ArrayList(NodeId),
    node_to_elem: Places,
    depth: usize,
) !void {
    if (depth > self.limits.max_depth) return;
    const n = walk.get(cur) orelse return;
    if (n.kind == .element) {
        node_to_elem.ptr(cur).* = out_ids.items.len;
        try out_ids.append(aa, cur);
    }
    var child = n.first_child;
    while (walk.get(child)) |c| : (child = c.next_sibling) try collectLiveElements(self, walk, child, aa, out_ids, node_to_elem, depth + 1);
}
