const std = @import("std");
const css_mod = @import("css");
const dom = @import("dom.zig");
const names = @import("names.zig");
const forms = @import("forms.zig");
const node_mod = @import("node.zig");
const Node = node_mod.Node;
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

/// What selectors ask of an element.
const Needs = struct {
    ids: bool = false,
    classes: bool = false,
    attrs: bool = false,
    state: bool = false,
    /// More of the tree than the element and its ancestors.
    siblings: bool = false,
    positions: bool = false,

    fn of(selectors: []const css_mod.ComplexSelector) Needs {
        var self: Needs = .{};
        for (selectors) |sel| self.add(sel);
        return self;
    }

    fn add(self: *Needs, sel: css_mod.ComplexSelector) void {
        for (sel.parts) |part| {
            if (part.combinator_after) |combinator| switch (combinator) {
                .adjacent_sibling, .general_sibling => self.siblings = true,
                .child, .descendant => {},
            };
            if (part.compound.ids.len > 0) self.ids = true;
            if (part.compound.classes.len > 0) self.classes = true;
            if (part.compound.attrs.len > 0) self.attrs = true;
            for (part.compound.pseudos) |pseudo| switch (pseudo) {
                .root, .scope, .dir => {},
                .hover, .focus, .enabled, .disabled, .checked => self.state = true,
                .not_selector, .is_selector, .where_selector => |inner| for (inner) |one| self.add(one),
                .nth_child_of, .nth_last_child_of => |nth| {
                    self.siblings = true;
                    self.positions = true;
                    for (nth.selectors) |one| self.add(one);
                },
                .has_selector => |inner| {
                    self.siblings = true;
                    for (inner) |one| self.add(one.selector);
                },
                .first_child, .last_child, .only_child => self.siblings = true,
                .first_of_type, .last_of_type, .only_of_type, .nth_of_type, .nth_last_of_type, .nth_child, .nth_last_child => {
                    self.siblings = true;
                    self.positions = true;
                },
            };
        }
    }
};

/// Describes elements as far as a selector asks for it. What it does not name is left empty.
const Describer = struct {
    dom: *const Dom,
    legends: *css_mod.Ability.Legends,
    aa: std.mem.Allocator,
    needs: Needs,
    visited: *usize,

    /// Without its place among the others.
    fn describe(self: *const Describer, id: NodeId, node: *const Node) !css_mod.Element {
        var out: css_mod.Element = .{
            .tag = node.tag,
            .namespace = names.namespaceOf(node) orelse "",
            .has_exact_names = node.in_xml,
            .is_document_element = self.dom.isDocument(node.parent),
        };
        if (self.needs.state) out.state = .{
            .hover = node.hover,
            .focus = node.focus,
            .ability = try forms.abilityInPass(self.dom, id, self.legends),
            .checked = node.form_state.checked orelse self.dom.hasAttribute(id, "checked"),
        };
        if (node.attrs.items.len == 0) return out;
        if (self.needs.ids) out.id = self.dom.getAttribute(id, "id");
        if (self.needs.classes) if (self.dom.getAttribute(id, "class")) |text| {
            var classes: std.ArrayList([]const u8) = .empty;
            var words = std.mem.tokenizeAny(u8, text, " \t\n\r\x0c");
            while (words.next()) |word| try classes.append(self.aa, word);
            out.classes = classes.items;
        };
        if (self.needs.attrs) {
            const attrs = try self.aa.alloc(css_mod.Attribute, node.attrs.items.len);
            for (node.attrs.items, attrs) |a, *attr| attr.* = .{ .name = a.localName(), .namespace = a.uri() orelse "", .value = a.value };
            out.attrs = attrs;
        }
        return out;
    }
};

/// All elements of a tree in its order, for selectors that ask for siblings.
const Snapshot = struct {
    ids: std.ArrayList(NodeId) = .empty,
    elements: std.ArrayList(css_mod.Element) = .empty,

    fn init(describer: *const Describer, tree_root: NodeId) !Snapshot {
        var self: Snapshot = .{};
        // Moving them as the list grows would take longer than the rest.
        try self.ids.ensureTotalCapacityPrecise(describer.aa, describer.dom.nodes.count);
        try self.elements.ensureTotalCapacityPrecise(describer.aa, describer.dom.nodes.count);
        var walk = describer.dom.nodes.walk();
        const top = walk.get(tree_root) orelse return self;
        describer.visited.* += 1;
        if (top.kind == .element) _ = try self.add(describer, tree_root, top, null, null);
        try self.addBelow(describer, &walk, top, if (top.kind == .element) 0 else null, 1);
        if (describer.needs.positions) try css_mod.selector.numberSiblings(describer.aa, self.elements.items);
        return self;
    }

    fn add(self: *Snapshot, describer: *const Describer, id: NodeId, node: *const Node, parent: ?usize, prev: ?usize) !usize {
        const index = self.ids.items.len;
        var element = try describer.describe(id, node);
        element.parent = parent;
        element.prev_sibling = prev;
        self.ids.appendAssumeCapacity(id);
        self.elements.appendAssumeCapacity(element);
        if (prev) |i| self.elements.items[i].next_sibling = index;
        return index;
    }

    fn addBelow(self: *Snapshot, describer: *const Describer, walk: *NodeTable.Walk, node: *const Node, parent: ?usize, depth: usize) !void {
        if (depth > describer.dom.limits.max_depth) return;
        var prev: ?usize = null;
        var child = node.first_child;
        while (walk.get(child)) |c| : (child = c.next_sibling) {
            describer.visited.* += 1;
            if (c.kind != .element) continue;
            const index = try self.add(describer, child, c, parent, prev);
            prev = index;
            if (c.first_child != none) try self.addBelow(describer, walk, c, index, depth + 1);
        }
    }

    fn indexOf(self: *const Snapshot, id: NodeId) ?usize {
        return std.mem.indexOfScalar(NodeId, self.ids.items, id);
    }
};

/// Looks through a tree for a selector that asks for nothing but an element and its ancestors, so
/// that only those are described at a time.
const Search = struct {
    describer: *const Describer,
    selectors: []const css_mod.ComplexSelector,
    walk: NodeTable.Walk,
    /// The element at hand after its ancestors.
    path: std.ArrayList(css_mod.Element) = .empty,
    scope: ?usize = null,
    allocator: std.mem.Allocator,
    found: *std.ArrayList(NodeId),
    limit: usize,

    fn push(self: *Search, id: NodeId, node: *const Node) !void {
        var element = try self.describer.describe(id, node);
        element.parent = if (self.path.items.len > 0) self.path.items.len - 1 else null;
        try self.path.append(self.describer.aa, element);
    }

    /// Puts an element and its ancestors on the path.
    fn enter(self: *Search, scope_id: NodeId) !void {
        var ids: std.ArrayList(NodeId) = .empty;
        var cur = scope_id;
        while (self.walk.get(cur)) |n| : (cur = n.parent) {
            self.describer.visited.* += 1;
            if (n.kind == .element) try ids.append(self.describer.aa, cur);
        }
        while (ids.pop()) |id| try self.push(id, self.walk.get(id).?);
        if (self.walk.get(scope_id).?.kind == .element) self.scope = self.path.items.len - 1;
    }

    fn below(self: *Search, node: *const Node, depth: usize) !void {
        if (depth > self.describer.dom.limits.max_depth) return;
        var child = node.first_child;
        while (self.walk.get(child)) |c| : (child = c.next_sibling) {
            self.describer.visited.* += 1;
            if (c.kind != .element) continue;
            try self.push(child, c);
            defer _ = self.path.pop();
            if (matchesAny(self.selectors, self.path.items, self.path.items.len - 1, self.scope)) try self.found.append(self.allocator, child);
            if (self.found.items.len >= self.limit) return;
            if (c.first_child != none) try self.below(c, depth + 1);
            if (self.found.items.len >= self.limit) return;
        }
    }
};

pub fn matches(self: *const Dom, allocator: std.mem.Allocator, element_id: NodeId, selector_list: []const u8) !bool {
    var visited: usize = 0;
    return try firstMatch(self, allocator, element_id, selector_list, false, &visited) != null;
}

pub fn closest(self: *const Dom, allocator: std.mem.Allocator, element_id: NodeId, selector_list: []const u8) !?NodeId {
    var visited: usize = 0;
    return try firstMatch(self, allocator, element_id, selector_list, true, &visited);
}

/// The first of an element and, if `outwards`, its ancestors that matches.
pub fn firstMatch(self: *const Dom, allocator: std.mem.Allocator, element_id: NodeId, selector_list: []const u8, outwards: bool, visited: *usize) !?NodeId {
    const node = self.get(element_id) orelse return error.InvalidNode;
    if (node.kind != .element) return null;

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const selectors = try parseSelectorList(self, aa, selector_list);
    var legends: css_mod.Ability.Legends = .{ .arena = aa };
    const describer: Describer = .{ .dom = self, .aa = aa, .needs = .of(selectors), .visited = visited, .legends = &legends };
    if (!describer.needs.siblings) {
        var path: std.ArrayList(NodeId) = .empty;
        var cur = element_id;
        while (self.get(cur)) |n| : (cur = n.parent) {
            visited.* += 1;
            if (n.kind == .element) try path.append(aa, cur);
        }
        const elements = try aa.alloc(css_mod.Element, path.items.len);
        for (path.items, elements, 1..) |id, *e, parent| {
            e.* = try describer.describe(id, self.nodes.at(id));
            if (parent < elements.len) e.parent = parent;
        }
        for (path.items[0..if (outwards) path.items.len else 1], 0..) |id, i| if (matchesAny(selectors, elements, i, 0)) return id;
        return null;
    }

    const snap: Snapshot = try .init(&describer, self.rootOfTree(element_id));
    const elements = snap.elements.items;
    const scope = snap.indexOf(element_id) orelse return null;
    var cur: ?usize = scope;
    while (cur) |i| : (cur = elements[i].parent) {
        if (matchesAny(selectors, elements, i, scope)) return snap.ids.items[i];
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
    if (self.root == none) {
        allocator.free(try self.querySelectorAll(allocator, selector_list));
        return null;
    }
    return self.querySelectorIn(allocator, self.root, selector_list);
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
    var visited: usize = 0;
    const all = try find(self, allocator, scope_id, selector_list, 1, &visited);
    defer allocator.free(all);
    return if (all.len > 0) all[0] else null;
}

pub fn querySelectorAllIn(
    self: *const Dom,
    allocator: std.mem.Allocator,
    scope_id: NodeId,
    selector_list: []const u8,
) ![]NodeId {
    var visited: usize = 0;
    return find(self, allocator, scope_id, selector_list, self.limits.max_selector_results, &visited);
}

/// The first `limit` elements below `scope_id` that match.
pub fn find(self: *const Dom, allocator: std.mem.Allocator, scope_id: NodeId, selector_list: []const u8, limit: usize, visited: *usize) ![]NodeId {
    const scope_node = self.get(scope_id) orelse return error.InvalidNode;
    if (scope_node.kind != .element and scope_node.kind != .document) {
        return error.InvalidNode;
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const selectors = try parseSelectorList(self, aa, selector_list);
    var legends: css_mod.Ability.Legends = .{ .arena = aa };
    const describer: Describer = .{ .dom = self, .aa = aa, .needs = .of(selectors), .visited = visited, .legends = &legends };
    var found: std.ArrayList(NodeId) = .empty;
    errdefer found.deinit(allocator);

    if (!describer.needs.siblings) {
        var search: Search = .{
            .describer = &describer,
            .selectors = selectors,
            .walk = self.nodes.walk(),
            .allocator = allocator,
            .found = &found,
            .limit = limit,
        };
        try search.enter(scope_id);
        if (limit > 0) try search.below(scope_node, 0);
        return found.toOwnedSlice(allocator);
    }

    const snap: Snapshot = try .init(&describer, self.rootOfTree(scope_id));
    const elements = snap.elements.items;
    // What is in an element comes right after it.
    const scope = if (scope_node.kind == .element) snap.indexOf(scope_id) orelse return found.toOwnedSlice(allocator) else null;
    const first = if (scope) |top| top + 1 else 0;
    for (first..elements.len) |i| {
        if (found.items.len >= limit) break;
        if (scope) |top| if ((elements[i].parent orelse break) < top) break;
        if (matchesAny(selectors, elements, i, scope)) try found.append(allocator, snap.ids.items[i]);
    }
    return found.toOwnedSlice(allocator);
}
