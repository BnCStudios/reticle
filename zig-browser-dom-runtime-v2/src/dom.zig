const std = @import("std");
const html_v2 = @import("html_v2");
const css_v2 = @import("css_v2");
const events = @import("events.zig");
const observer = @import("observer.zig");

pub const NodeId = u32;
pub const none: NodeId = std.math.maxInt(NodeId);

pub const Limits = struct {
    max_nodes: usize = 65_536,
    max_attrs_per_node: usize = 64,
    max_html_bytes: usize = 1024 * 1024,
    max_depth: usize = 256,
    max_selector_results: usize = 4_096,
    max_not_depth: u8 = 4,
    max_mutation_observers: usize = 64,
    max_mutation_records_per_observer: usize = 1_024,
    max_focus_dispatch_depth: u8 = 8,

    pub fn htmlLimits(self: Limits) html_v2.Limits {
        return .{
            .max_nodes = self.max_nodes,
            .max_depth = self.max_depth,
            .tokenizer = .{
                .max_input_bytes = self.max_html_bytes,
                .max_attrs_per_tag = self.max_attrs_per_node,
            },
        };
    }
};

pub const DomError = error{
    NodeLimitExceeded,
    AttrLimitExceeded,
    InvalidNode,
    HierarchyRequestError,
    NotFoundError,
    InvalidSelector,
    NestingLimitExceeded,
    OutOfMemory,
};

pub const NodeKind = enum {
    document,
    doctype,
    element,
    text,
    comment,
};

pub const Attr = struct {
    name: []u8,
    value: []u8,
};

pub const FormState = struct {
    value: ?[]u8 = null,
    checked: ?bool = null,
    selected_index: ?usize = null,
    disabled: ?bool = null,

    pub fn deinit(self: *FormState, allocator: std.mem.Allocator) void {
        if (self.value) |v| allocator.free(v);
        self.value = null;
    }
};

pub const Node = struct {
    kind: NodeKind,
    parent: NodeId = none,
    first_child: NodeId = none,
    last_child: NodeId = none,
    prev_sibling: NodeId = none,
    next_sibling: NodeId = none,
    tag: []u8 = &.{},
    attrs: std.ArrayList(Attr) = .empty,
    text: []u8 = &.{},
    form_state: FormState = .{},
    hover: bool = false,
    focus: bool = false,

    pub fn deinit(self: *Node, allocator: std.mem.Allocator) void {
        if (self.tag.len > 0) allocator.free(self.tag);
        if (self.text.len > 0) allocator.free(self.text);
        for (self.attrs.items) |a| {
            allocator.free(a.name);
            allocator.free(a.value);
        }
        self.attrs.deinit(allocator);
        self.form_state.deinit(allocator);
    }
};

pub const ClassList = struct {
    dom: *Dom,
    node_id: NodeId,

    pub fn contains(self: ClassList, class_name: []const u8) bool {
        return self.dom.classListContains(self.node_id, class_name);
    }

    pub fn add(self: ClassList, class_name: []const u8) DomError!bool {
        return self.dom.classListAdd(self.node_id, class_name);
    }

    pub fn remove(self: ClassList, class_name: []const u8) DomError!bool {
        return self.dom.classListRemove(self.node_id, class_name);
    }

    pub fn toggle(self: ClassList, class_name: []const u8) DomError!bool {
        return self.dom.classListToggle(self.node_id, class_name);
    }
};

pub const Dom = struct {
    allocator: std.mem.Allocator,
    limits: Limits,
    nodes: std.ArrayList(Node) = .empty,
    root: NodeId = none,
    html_id: NodeId = none,
    head_id: NodeId = none,
    body_id: NodeId = none,
    generation: u64 = 1,
    active_element: NodeId = none,
    focus_dispatch_depth: u8 = 0,
    observers: std.ArrayList(*observer.MutationObserver) = .empty,
    mutation_microtask_pending: bool = false,

    pub fn initEmpty(allocator: std.mem.Allocator, limits: Limits) DomError!Dom {
        var self = Dom{
            .allocator = allocator,
            .limits = limits,
        };
        errdefer self.deinit();
        self.root = try self.allocNode(.{ .kind = .document });
        return self;
    }

    pub fn loadHtml(allocator: std.mem.Allocator, html: []const u8, limits: Limits) !Dom {
        var parsed = try html_v2.parse(allocator, html, limits.htmlLimits());
        defer parsed.deinit();

        var self = Dom{
            .allocator = allocator,
            .limits = limits,
        };
        errdefer self.deinit();

        if (parsed.nodes.items.len > limits.max_nodes) return error.NodeLimitExceeded;
        try self.nodes.ensureTotalCapacity(allocator, parsed.nodes.items.len);

        for (parsed.nodes.items) |src| {
            var n = Node{
                .kind = switch (src.kind) {
                    .document => .document,
                    .doctype => .doctype,
                    .element => .element,
                    .text => .text,
                    .comment => .comment,
                },
                .parent = src.parent,
                .first_child = src.first_child,
                .last_child = src.last_child,
                .prev_sibling = src.prev_sibling,
                .next_sibling = src.next_sibling,
            };
            errdefer n.deinit(allocator);

            if (src.tag.len > 0) {
                n.tag = try allocator.dupe(u8, src.tag);
            }
            if (src.text.len > 0) {
                n.text = try allocator.dupe(u8, src.text);
            }
            if (src.attrs.len > limits.max_attrs_per_node) return error.AttrLimitExceeded;
            for (src.attrs) |sa| {
                const name = try allocator.dupe(u8, sa.name);
                errdefer allocator.free(name);
                const val = try allocator.dupe(u8, sa.value);
                errdefer allocator.free(val);
                try n.attrs.append(allocator, .{ .name = name, .value = val });
            }
            try self.nodes.append(allocator, n);
        }

        self.root = parsed.root;
        self.html_id = parsed.html_id;
        self.head_id = parsed.head_id;
        self.body_id = parsed.body_id;
        return self;
    }

    pub fn deinit(self: *Dom) void {
        for (self.observers.items) |obs| {
            obs.doc = null;
        }
        self.observers.deinit(self.allocator);
        for (self.nodes.items) |*n| {
            n.deinit(self.allocator);
        }
        self.nodes.deinit(self.allocator);
    }

    pub fn markDirty(self: *Dom) void {
        self.generation +%= 1;
    }

    pub fn get(self: *const Dom, id: NodeId) ?*const Node {
        if (id == none or id >= self.nodes.items.len) return null;
        return &self.nodes.items[id];
    }

    pub fn getMut(self: *Dom, id: NodeId) ?*Node {
        if (id == none or id >= self.nodes.items.len) return null;
        return &self.nodes.items[id];
    }

    pub fn classList(self: *Dom, id: NodeId) ClassList {
        return .{ .dom = self, .node_id = id };
    }

    pub fn attachObserver(self: *Dom, obs: *observer.MutationObserver) observer.MutationError!void {
        for (self.observers.items) |existing| {
            if (existing == obs) return;
        }
        if (self.observers.items.len >= self.limits.max_mutation_observers) {
            return error.ObserverLimitExceeded;
        }
        try self.observers.append(self.allocator, obs);
    }

    pub fn detachObserver(self: *Dom, obs: *observer.MutationObserver) void {
        for (self.observers.items, 0..) |existing, idx| {
            if (existing == obs) {
                _ = self.observers.orderedRemove(idx);
                return;
            }
        }
    }

    pub fn hasPendingMutationRecords(self: *const Dom) bool {
        if (self.mutation_microtask_pending) return true;
        for (self.observers.items) |obs| {
            if (obs.pendingCount() > 0) return true;
        }
        return false;
    }

    /// Delivers queued MutationObserver records in registration order (microtask checkpoint).
    /// Returns the number of observer callbacks invoked.
    pub fn deliverMutationRecords(self: *Dom) usize {
        self.mutation_microtask_pending = false;
        if (self.observers.items.len == 0) return 0;

        var snapshot_buf: [64]*observer.MutationObserver = undefined;
        const count = @min(self.observers.items.len, snapshot_buf.len);
        @memcpy(snapshot_buf[0..count], self.observers.items[0..count]);

        var delivered: usize = 0;
        for (snapshot_buf[0..count]) |obs| {
            if (!self.isObserverAttached(obs)) continue;
            if (obs.deliverPending()) {
                delivered += 1;
            }
        }
        return delivered;
    }

    fn isObserverAttached(self: *const Dom, target_obs: *const observer.MutationObserver) bool {
        for (self.observers.items) |obs| {
            if (obs == target_obs) return true;
        }
        return false;
    }

    fn notifyChildList(
        self: *Dom,
        target: NodeId,
        added: []const NodeId,
        removed: []const NodeId,
        prev_sibling: NodeId,
        next_sibling: NodeId,
    ) DomError!void {
        if (self.observers.items.len == 0) return;
        for (self.observers.items) |obs| {
            if (try obs.maybeQueueChildList(self, target, added, removed, prev_sibling, next_sibling)) {
                self.mutation_microtask_pending = true;
            }
        }
    }

    fn notifyAttribute(
        self: *Dom,
        target: NodeId,
        attr_name: []const u8,
        old_value: ?[]const u8,
    ) DomError!void {
        if (self.observers.items.len == 0) return;
        for (self.observers.items) |obs| {
            if (try obs.maybeQueueAttribute(self, target, attr_name, old_value)) {
                self.mutation_microtask_pending = true;
            }
        }
    }

    fn notifyCharacterData(
        self: *Dom,
        target: NodeId,
        old_value: []const u8,
    ) DomError!void {
        if (self.observers.items.len == 0) return;
        for (self.observers.items) |obs| {
            if (try obs.maybeQueueCharacterData(self, target, old_value)) {
                self.mutation_microtask_pending = true;
            }
        }
    }

    pub fn isConnected(self: *const Dom, id: NodeId) bool {
        if (self.root == none) return false;
        return self.isAncestor(self.root, id);
    }

    pub fn tabIndex(self: *const Dom, id: NodeId) ?i32 {
        const raw = self.getAttribute(id, "tabindex") orelse return null;
        const trimmed = std.mem.trim(u8, raw, " \t\n\r\x0c");
        if (trimmed.len == 0) return null;
        return std.fmt.parseInt(i32, trimmed, 10) catch null;
    }

    fn isElementDisabled(self: *const Dom, id: NodeId) bool {
        const n = self.get(id) orelse return true;
        if (n.form_state.disabled) |d| return d;
        if (self.hasAttribute(id, "disabled")) return true;
        // Ancestor disabled <fieldset> disables descendant form controls.
        var cur = n.parent;
        var steps: usize = 0;
        while (cur != none and steps <= self.limits.max_depth) : (steps += 1) {
            const anc = self.get(cur) orelse break;
            if (anc.kind == .element and std.ascii.eqlIgnoreCase(anc.tag, "fieldset")) {
                if (anc.form_state.disabled orelse self.hasAttribute(cur, "disabled")) {
                    return true;
                }
            }
            cur = anc.parent;
        }
        return false;
    }

    fn isHiddenOrInHiddenSubtree(self: *const Dom, id: NodeId) bool {
        var cur = id;
        var steps: usize = 0;
        while (cur != none and steps <= self.limits.max_depth) : (steps += 1) {
            const n = self.get(cur) orelse break;
            if (n.kind == .element and self.hasAttribute(cur, "hidden")) return true;
            cur = n.parent;
        }
        return false;
    }

    pub fn isFocusable(self: *const Dom, id: NodeId) bool {
        const n = self.get(id) orelse return false;
        if (n.kind != .element) return false;
        if (!self.isConnected(id)) return false;
        if (self.isHiddenOrInHiddenSubtree(id)) return false;
        if (self.isElementDisabled(id)) return false;

        if (std.ascii.eqlIgnoreCase(n.tag, "input")) {
            if (self.getAttribute(id, "type")) |ty| {
                if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, ty, " \t\n\r\x0c"), "hidden")) {
                    return false;
                }
            }
            return true;
        }

        if (self.tabIndex(id) != null) return true;

        if (std.ascii.eqlIgnoreCase(n.tag, "button") or
            std.ascii.eqlIgnoreCase(n.tag, "select") or
            std.ascii.eqlIgnoreCase(n.tag, "textarea") or
            std.ascii.eqlIgnoreCase(n.tag, "iframe") or
            std.ascii.eqlIgnoreCase(n.tag, "summary"))
        {
            return true;
        }

        if (std.ascii.eqlIgnoreCase(n.tag, "a") or std.ascii.eqlIgnoreCase(n.tag, "area")) {
            return self.hasAttribute(id, "href");
        }

        if (self.getAttribute(id, "contenteditable")) |ce| {
            if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, ce, " \t\n\r\x0c"), "false")) {
                return true;
            }
        }

        return false;
    }

    pub fn isTabbable(self: *const Dom, id: NodeId) bool {
        if (!self.isFocusable(id)) return false;
        if (self.tabIndex(id)) |ti| {
            return ti >= 0;
        }
        return true;
    }

    pub fn activeElement(self: *const Dom) ?NodeId {
        if (self.active_element == none) return null;
        if (!self.isFocusable(self.active_element)) return null;
        return self.active_element;
    }

    fn revalidateFocus(self: *Dom) void {
        if (self.active_element == none) return;
        if (!self.isFocusable(self.active_element)) {
            if (self.getMut(self.active_element)) |old| {
                old.focus = false;
            }
            self.active_element = none;
        }
    }

    pub fn focus(self: *Dom, node_id: NodeId) bool {
        if (!self.isFocusable(node_id)) return false;
        if (self.active_element == node_id) return true;
        if (self.active_element != none) {
            if (self.getMut(self.active_element)) |old| {
                old.focus = false;
            }
        }
        self.getMut(node_id).?.focus = true;
        self.active_element = node_id;
        self.markDirty();
        return true;
    }

    pub fn blur(self: *Dom) bool {
        if (self.active_element == none) return false;
        if (self.getMut(self.active_element)) |old| {
            old.focus = false;
        }
        self.active_element = none;
        self.markDirty();
        return true;
    }

    pub fn focusWithEvents(
        self: *Dom,
        node_id: NodeId,
        dispatcher: *events.EventDispatcher,
    ) events.EventError!bool {
        if (!self.isFocusable(node_id)) return false;
        if (self.active_element == node_id) return true;
        if (self.focus_dispatch_depth >= self.limits.max_focus_dispatch_depth) return false;

        const prev = self.active_element;
        if (prev != none) {
            if (self.getMut(prev)) |old| old.focus = false;
        }
        self.getMut(node_id).?.focus = true;
        self.active_element = node_id;
        self.markDirty();

        self.focus_dispatch_depth += 1;
        defer self.focus_dispatch_depth -= 1;

        if (prev != none and self.get(prev) != null) {
            var blur_ev = events.Event{
                .type_name = "blur",
                .bubbles = false,
                .cancelable = false,
                .related_target = node_id,
            };
            _ = try dispatcher.dispatch(self, prev, &blur_ev);

            var focusout_ev = events.Event{
                .type_name = "focusout",
                .bubbles = true,
                .cancelable = false,
                .related_target = node_id,
            };
            _ = try dispatcher.dispatch(self, prev, &focusout_ev);
        }

        if (self.get(node_id) != null) {
            var focus_ev = events.Event{
                .type_name = "focus",
                .bubbles = false,
                .cancelable = false,
                .related_target = prev,
            };
            _ = try dispatcher.dispatch(self, node_id, &focus_ev);

            var focusin_ev = events.Event{
                .type_name = "focusin",
                .bubbles = true,
                .cancelable = false,
                .related_target = prev,
            };
            _ = try dispatcher.dispatch(self, node_id, &focusin_ev);
        }
        return true;
    }

    pub fn blurWithEvents(
        self: *Dom,
        dispatcher: *events.EventDispatcher,
    ) events.EventError!bool {
        if (self.active_element == none) return false;
        if (self.focus_dispatch_depth >= self.limits.max_focus_dispatch_depth) return false;

        const prev = self.active_element;
        if (self.getMut(prev)) |old| old.focus = false;
        self.active_element = none;
        self.markDirty();

        self.focus_dispatch_depth += 1;
        defer self.focus_dispatch_depth -= 1;

        if (self.get(prev) != null) {
            var blur_ev = events.Event{
                .type_name = "blur",
                .bubbles = false,
                .cancelable = false,
                .related_target = none,
            };
            _ = try dispatcher.dispatch(self, prev, &blur_ev);

            var focusout_ev = events.Event{
                .type_name = "focusout",
                .bubbles = true,
                .cancelable = false,
                .related_target = none,
            };
            _ = try dispatcher.dispatch(self, prev, &focusout_ev);
        }
        return true;
    }

    const TabEntry = struct {
        id: NodeId,
        tab_index: i32,
        doc_order: usize,
    };

    /// Returns all sequentially tabbable elements in HTML sequential focus navigation order:
    /// positive tabindex ascending (ties by document order), then tabindex=0 / native controls in document order.
    pub fn focusableOrder(self: *const Dom, allocator: std.mem.Allocator) ![]NodeId {
        var entries: std.ArrayList(TabEntry) = .empty;
        defer entries.deinit(allocator);

        if (self.root != none) {
            try self.collectTabbable(self.root, allocator, &entries, 0);
        }

        std.mem.sort(TabEntry, entries.items, {}, struct {
            fn lessThan(_: void, a: TabEntry, b: TabEntry) bool {
                const a_pos = a.tab_index > 0;
                const b_pos = b.tab_index > 0;
                if (a_pos != b_pos) return a_pos;
                if (a_pos and a.tab_index != b.tab_index) return a.tab_index < b.tab_index;
                return a.doc_order < b.doc_order;
            }
        }.lessThan);

        const out = try allocator.alloc(NodeId, entries.items.len);
        for (entries.items, 0..) |e, idx| {
            out[idx] = e.id;
        }
        return out;
    }

    fn collectTabbable(
        self: *const Dom,
        cur: NodeId,
        allocator: std.mem.Allocator,
        out: *std.ArrayList(TabEntry),
        depth: usize,
    ) !void {
        if (depth > self.limits.max_depth or out.items.len >= self.limits.max_selector_results) return;
        const n = self.get(cur) orelse return;
        if (n.kind == .element and self.isTabbable(cur)) {
            const ti = self.tabIndex(cur) orelse 0;
            try out.append(allocator, .{
                .id = cur,
                .tab_index = ti,
                .doc_order = out.items.len,
            });
        }
        var child = n.first_child;
        while (child != none) {
            try self.collectTabbable(child, allocator, out, depth + 1);
            child = self.nodes.items[child].next_sibling;
        }
    }

    pub fn focusNext(self: *Dom, dispatcher: ?*events.EventDispatcher) !?NodeId {
        const order = try self.focusableOrder(self.allocator);
        defer self.allocator.free(order);
        if (order.len == 0) return null;

        var target = order[0];
        if (self.activeElement()) |cur| {
            for (order, 0..) |id, idx| {
                if (id == cur) {
                    target = order[(idx + 1) % order.len];
                    break;
                }
            }
        }
        const ok = if (dispatcher) |d| try self.focusWithEvents(target, d) else self.focus(target);
        return if (ok) target else null;
    }

    pub fn focusPrev(self: *Dom, dispatcher: ?*events.EventDispatcher) !?NodeId {
        const order = try self.focusableOrder(self.allocator);
        defer self.allocator.free(order);
        if (order.len == 0) return null;

        var target = order[order.len - 1];
        if (self.activeElement()) |cur| {
            for (order, 0..) |id, idx| {
                if (id == cur) {
                    target = order[if (idx == 0) order.len - 1 else idx - 1];
                    break;
                }
            }
        }
        const ok = if (dispatcher) |d| try self.focusWithEvents(target, d) else self.focus(target);
        return if (ok) target else null;
    }

    fn allocNode(self: *Dom, node: Node) DomError!NodeId {
        if (self.nodes.items.len >= self.limits.max_nodes) return error.NodeLimitExceeded;
        const id: NodeId = @intCast(self.nodes.items.len);
        try self.nodes.append(self.allocator, node);
        return id;
    }

    pub fn createElement(self: *Dom, tag: []const u8) DomError!NodeId {
        if (tag.len == 0) return error.InvalidNode;
        const lower = try self.allocator.alloc(u8, tag.len);
        errdefer self.allocator.free(lower);
        for (tag, 0..) |c, i| lower[i] = std.ascii.toLower(c);
        const id = try self.allocNode(.{ .kind = .element, .tag = lower });
        self.markDirty();
        return id;
    }

    pub fn createTextNode(self: *Dom, text: []const u8) DomError!NodeId {
        const dup: []u8 = if (text.len > 0) try self.allocator.dupe(u8, text) else &.{};
        errdefer if (dup.len > 0) self.allocator.free(dup);
        const id = try self.allocNode(.{ .kind = .text, .text = dup });
        self.markDirty();
        return id;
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

    fn detach(self: *Dom, child_id: NodeId) void {
        const child = self.getMut(child_id) orelse return;
        const old_parent_id = child.parent;
        if (old_parent_id == none) return;

        const prev = child.prev_sibling;
        const next = child.next_sibling;
        if (prev != none) {
            if (self.getMut(prev)) |p| p.next_sibling = next;
        } else if (self.getMut(old_parent_id)) |op| {
            op.first_child = next;
        }
        if (next != none) {
            if (self.getMut(next)) |nx| nx.prev_sibling = prev;
        } else if (self.getMut(old_parent_id)) |op| {
            op.last_child = prev;
        }
        const c = self.getMut(child_id).?;
        c.parent = none;
        c.prev_sibling = none;
        c.next_sibling = none;
    }

    pub fn appendChild(self: *Dom, parent_id: NodeId, child_id: NodeId) DomError!void {
        const p = self.get(parent_id) orelse return error.InvalidNode;
        const c_prev_state = self.get(child_id) orelse return error.InvalidNode;
        if (p.kind != .document and p.kind != .element) return error.HierarchyRequestError;
        if (self.isAncestor(child_id, parent_id)) return error.HierarchyRequestError;

        const old_parent = c_prev_state.parent;
        const old_prev = c_prev_state.prev_sibling;
        const old_next = c_prev_state.next_sibling;

        self.detach(child_id);
        if (old_parent != none) {
            const removed_arr = [_]NodeId{child_id};
            try self.notifyChildList(old_parent, &.{}, &removed_arr, old_prev, old_next);
        }

        const parent = self.getMut(parent_id).?;
        const last = parent.last_child;
        if (last != none) {
            self.getMut(last).?.next_sibling = child_id;
        } else {
            parent.first_child = child_id;
        }
        parent.last_child = child_id;

        const child = self.getMut(child_id).?;
        child.parent = parent_id;
        child.prev_sibling = last;
        child.next_sibling = none;
        self.revalidateFocus();
        self.markDirty();

        const added_arr = [_]NodeId{child_id};
        try self.notifyChildList(parent_id, &added_arr, &.{}, last, none);
    }

    pub fn insertBefore(self: *Dom, parent_id: NodeId, new_child: NodeId, ref_child: NodeId) DomError!void {
        if (ref_child == none) return self.appendChild(parent_id, new_child);
        const p = self.get(parent_id) orelse return error.InvalidNode;
        const c_prev_state = self.get(new_child) orelse return error.InvalidNode;
        const ref = self.get(ref_child) orelse return error.NotFoundError;
        if (p.kind != .document and p.kind != .element) return error.HierarchyRequestError;
        if (ref.parent != parent_id) return error.NotFoundError;
        if (self.isAncestor(new_child, parent_id)) return error.HierarchyRequestError;
        if (new_child == ref_child) return;

        const old_parent = c_prev_state.parent;
        const old_prev = c_prev_state.prev_sibling;
        const old_next = c_prev_state.next_sibling;

        self.detach(new_child);
        if (old_parent != none) {
            const removed_arr = [_]NodeId{new_child};
            try self.notifyChildList(old_parent, &.{}, &removed_arr, old_prev, old_next);
        }

        const ref_mut = self.getMut(ref_child).?;
        const prev = ref_mut.prev_sibling;
        ref_mut.prev_sibling = new_child;

        const child = self.getMut(new_child).?;
        child.parent = parent_id;
        child.prev_sibling = prev;
        child.next_sibling = ref_child;

        if (prev != none) {
            self.getMut(prev).?.next_sibling = new_child;
        } else {
            self.getMut(parent_id).?.first_child = new_child;
        }
        self.revalidateFocus();
        self.markDirty();

        const added_arr = [_]NodeId{new_child};
        try self.notifyChildList(parent_id, &added_arr, &.{}, prev, ref_child);
    }

    pub fn removeChild(self: *Dom, parent_id: NodeId, child_id: NodeId) DomError!NodeId {
        _ = self.get(parent_id) orelse return error.InvalidNode;
        const child = self.get(child_id) orelse return error.NotFoundError;
        if (child.parent != parent_id) return error.NotFoundError;
        const old_prev = child.prev_sibling;
        const old_next = child.next_sibling;
        self.detach(child_id);
        self.revalidateFocus();
        self.markDirty();

        const removed_arr = [_]NodeId{child_id};
        try self.notifyChildList(parent_id, &.{}, &removed_arr, old_prev, old_next);
        return child_id;
    }

    pub fn getAttribute(self: *const Dom, id: NodeId, name: []const u8) ?[]const u8 {
        const n = self.get(id) orelse return null;
        if (n.kind != .element) return null;
        for (n.attrs.items) |a| {
            if (std.ascii.eqlIgnoreCase(a.name, name)) return a.value;
        }
        return null;
    }

    pub fn hasAttribute(self: *const Dom, id: NodeId, name: []const u8) bool {
        return self.getAttribute(id, name) != null;
    }

    pub fn setAttribute(self: *Dom, id: NodeId, name: []const u8, value: []const u8) DomError!void {
        const n = self.getMut(id) orelse return error.InvalidNode;
        if (n.kind != .element) return error.InvalidNode;

        for (n.attrs.items) |*a| {
            if (std.ascii.eqlIgnoreCase(a.name, name)) {
                const new_val = try self.allocator.dupe(u8, value);
                const old_val = a.value;
                const attr_name = a.name;
                a.value = new_val;
                defer self.allocator.free(old_val);
                if (std.ascii.eqlIgnoreCase(attr_name, "disabled") or std.ascii.eqlIgnoreCase(attr_name, "hidden")) {
                    self.revalidateFocus();
                }
                self.markDirty();
                try self.notifyAttribute(id, attr_name, old_val);
                return;
            }
        }

        if (n.attrs.items.len >= self.limits.max_attrs_per_node) return error.AttrLimitExceeded;
        const attr_name = blk: {
            const lower_name = try self.allocator.alloc(u8, name.len);
            errdefer self.allocator.free(lower_name);
            for (name, 0..) |c, i| lower_name[i] = std.ascii.toLower(c);
            const dup_val = try self.allocator.dupe(u8, value);
            errdefer self.allocator.free(dup_val);
            try n.attrs.append(self.allocator, .{ .name = lower_name, .value = dup_val });
            break :blk lower_name;
        };
        if (std.ascii.eqlIgnoreCase(attr_name, "disabled") or std.ascii.eqlIgnoreCase(attr_name, "hidden")) {
            self.revalidateFocus();
        }
        self.markDirty();
        try self.notifyAttribute(id, attr_name, null);
    }

    pub fn removeAttribute(self: *Dom, id: NodeId, name: []const u8) bool {
        const n = self.getMut(id) orelse return false;
        if (n.kind != .element) return false;
        for (n.attrs.items, 0..) |a, idx| {
            if (std.ascii.eqlIgnoreCase(a.name, name)) {
                const old_name = a.name;
                const old_val = a.value;
                _ = n.attrs.orderedRemove(idx);
                defer {
                    self.allocator.free(old_name);
                    self.allocator.free(old_val);
                }
                self.revalidateFocus();
                self.markDirty();
                self.notifyAttribute(id, old_name, old_val) catch {};
                return true;
            }
        }
        return false;
    }

    pub fn classListContains(self: *const Dom, id: NodeId, class_name: []const u8) bool {
        if (class_name.len == 0) return false;
        const raw = self.getAttribute(id, "class") orelse return false;
        var it = std.mem.tokenizeAny(u8, raw, " \t\n\r\x0c");
        while (it.next()) |tok| {
            if (std.mem.eql(u8, tok, class_name)) return true;
        }
        return false;
    }

    pub fn classListAdd(self: *Dom, id: NodeId, class_name: []const u8) DomError!bool {
        if (class_name.len == 0) return false;
        if (self.classListContains(id, class_name)) return false;
        const cur = self.getAttribute(id, "class") orelse "";
        const trimmed = std.mem.trim(u8, cur, " \t\n\r\x0c");
        if (trimmed.len == 0) {
            try self.setAttribute(id, "class", class_name);
        } else {
            const joined = try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ trimmed, class_name });
            defer self.allocator.free(joined);
            try self.setAttribute(id, "class", joined);
        }
        return true;
    }

    pub fn classListRemove(self: *Dom, id: NodeId, class_name: []const u8) DomError!bool {
        if (class_name.len == 0) return false;
        const cur = self.getAttribute(id, "class") orelse return false;
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(self.allocator);

        var removed = false;
        var it = std.mem.tokenizeAny(u8, cur, " \t\n\r\x0c");
        while (it.next()) |tok| {
            if (std.mem.eql(u8, tok, class_name)) {
                removed = true;
                continue;
            }
            if (out.items.len > 0) try out.append(self.allocator, ' ');
            try out.appendSlice(self.allocator, tok);
        }
        if (!removed) return false;
        try self.setAttribute(id, "class", out.items);
        return true;
    }

    pub fn classListToggle(self: *Dom, id: NodeId, class_name: []const u8) DomError!bool {
        if (self.classListContains(id, class_name)) {
            _ = try self.classListRemove(id, class_name);
            return false;
        }
        _ = try self.classListAdd(id, class_name);
        return true;
    }

    pub fn getTextContent(self: *const Dom, allocator: std.mem.Allocator, id: NodeId) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);
        try self.collectText(id, allocator, &out, 0);
        return out.toOwnedSlice(allocator);
    }

    fn collectText(
        self: *const Dom,
        id: NodeId,
        allocator: std.mem.Allocator,
        out: *std.ArrayList(u8),
        depth: usize,
    ) !void {
        if (depth > self.limits.max_depth) return;
        const n = self.get(id) orelse return;
        if (n.kind == .text) {
            try out.appendSlice(allocator, n.text);
            return;
        }
        var child = n.first_child;
        while (child != none) {
            try self.collectText(child, allocator, out, depth + 1);
            child = self.nodes.items[child].next_sibling;
        }
    }

    pub fn setTextContent(self: *Dom, id: NodeId, text: []const u8) DomError!void {
        const n = self.get(id) orelse return error.InvalidNode;
        if (n.kind == .text) {
            const dup: []u8 = if (text.len > 0) try self.allocator.dupe(u8, text) else &.{};
            const nm = self.getMut(id).?;
            const old_text = nm.text;
            nm.text = dup;
            defer if (old_text.len > 0) self.allocator.free(old_text);
            self.markDirty();
            try self.notifyCharacterData(id, old_text);
            return;
        }

        var removed_list: std.ArrayList(NodeId) = .empty;
        defer removed_list.deinit(self.allocator);
        if (self.observers.items.len > 0) {
            try self.collectDirectChildren(id, &removed_list);
        }

        self.removeAllChildren(id);
        self.revalidateFocus();
        if (text.len > 0) {
            const tid = try self.createTextNode(text);
            // Link directly so we emit one consolidated childList record (removed + added).
            const parent = self.getMut(id).?;
            parent.first_child = tid;
            parent.last_child = tid;
            const tnode = self.getMut(tid).?;
            tnode.parent = id;
            tnode.prev_sibling = none;
            tnode.next_sibling = none;
            self.markDirty();
            const added_arr = [_]NodeId{tid};
            try self.notifyChildList(id, &added_arr, removed_list.items, none, none);
        } else {
            self.markDirty();
            if (removed_list.items.len > 0) {
                try self.notifyChildList(id, &.{}, removed_list.items, none, none);
            }
        }
    }

    fn collectDirectChildren(self: *const Dom, parent_id: NodeId, out: *std.ArrayList(NodeId)) DomError!void {
        const p = self.get(parent_id) orelse return;
        var child = p.first_child;
        while (child != none) {
            try out.append(self.allocator, child);
            child = self.nodes.items[child].next_sibling;
        }
    }

    fn removeAllChildren(self: *Dom, parent_id: NodeId) void {
        const p = self.get(parent_id) orelse return;
        var child = p.first_child;
        while (child != none) {
            const next = self.nodes.items[child].next_sibling;
            self.detach(child);
            child = next;
        }
    }

    pub fn getInnerHTML(self: *const Dom, allocator: std.mem.Allocator, id: NodeId) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);
        const n = self.get(id) orelse return error.InvalidNode;
        var child = n.first_child;
        while (child != none) {
            try self.serializeNode(child, allocator, &out, 0);
            child = self.nodes.items[child].next_sibling;
        }
        return out.toOwnedSlice(allocator);
    }

    fn serializeNode(
        self: *const Dom,
        id: NodeId,
        allocator: std.mem.Allocator,
        out: *std.ArrayList(u8),
        depth: usize,
    ) !void {
        if (depth > self.limits.max_depth) return;
        const n = self.get(id) orelse return;
        switch (n.kind) {
            .text => try appendEscapedText(allocator, out, n.text),
            .comment => {
                try out.appendSlice(allocator, "<!--");
                try out.appendSlice(allocator, n.text);
                try out.appendSlice(allocator, "-->");
            },
            .element => {
                try out.append(allocator, '<');
                try out.appendSlice(allocator, n.tag);
                for (n.attrs.items) |a| {
                    try out.append(allocator, ' ');
                    try out.appendSlice(allocator, a.name);
                    try out.appendSlice(allocator, "=\"");
                    try appendEscapedAttr(allocator, out, a.value);
                    try out.append(allocator, '"');
                }
                try out.append(allocator, '>');
                if (!html_v2.tree.isVoidElement(n.tag)) {
                    var child = n.first_child;
                    while (child != none) {
                        try self.serializeNode(child, allocator, out, depth + 1);
                        child = self.nodes.items[child].next_sibling;
                    }
                    try out.appendSlice(allocator, "</");
                    try out.appendSlice(allocator, n.tag);
                    try out.append(allocator, '>');
                }
            },
            else => {},
        }
    }

    pub fn setInnerHTML(self: *Dom, id: NodeId, html_fragment: []const u8) !void {
        const n = self.get(id) orelse return error.InvalidNode;
        if (n.kind != .element and n.kind != .document) return error.HierarchyRequestError;

        var parsed = try html_v2.parse(self.allocator, html_fragment, self.limits.htmlLimits());
        defer parsed.deinit();

        const src_container = if (parsed.body_id != html_v2.tree.none) parsed.body_id else parsed.root;

        var removed_list: std.ArrayList(NodeId) = .empty;
        defer removed_list.deinit(self.allocator);
        var added_list: std.ArrayList(NodeId) = .empty;
        defer added_list.deinit(self.allocator);
        if (self.observers.items.len > 0) {
            try self.collectDirectChildren(id, &removed_list);
        }

        self.removeAllChildren(id);
        self.revalidateFocus();

        var child = parsed.get(src_container).first_child;
        while (child != html_v2.tree.none) {
            const cloned = try self.importSubtree(&parsed, child, 0);
            // Link directly so we emit a single childList mutation record for the fragment replacement.
            const parent = self.getMut(id).?;
            const last = parent.last_child;
            if (last != none) {
                self.getMut(last).?.next_sibling = cloned;
            } else {
                parent.first_child = cloned;
            }
            parent.last_child = cloned;
            const cnode = self.getMut(cloned).?;
            cnode.parent = id;
            cnode.prev_sibling = last;
            cnode.next_sibling = none;

            if (self.observers.items.len > 0) {
                try added_list.append(self.allocator, cloned);
            }
            child = parsed.get(child).next_sibling;
        }
        self.markDirty();
        if (removed_list.items.len > 0 or added_list.items.len > 0) {
            try self.notifyChildList(id, added_list.items, removed_list.items, none, none);
        }
    }

    fn importSubtree(self: *Dom, parsed: *const html_v2.Document, src_id: html_v2.tree.NodeId, depth: usize) !NodeId {
        if (depth > self.limits.max_depth) return error.HierarchyRequestError;
        const src = parsed.get(src_id);

        var n = Node{
            .kind = switch (src.kind) {
                .document => .document,
                .doctype => .doctype,
                .element => .element,
                .text => .text,
                .comment => .comment,
            },
        };
        errdefer n.deinit(self.allocator);

        if (src.tag.len > 0) n.tag = try self.allocator.dupe(u8, src.tag);
        if (src.text.len > 0) n.text = try self.allocator.dupe(u8, src.text);
        if (src.attrs.len > self.limits.max_attrs_per_node) return error.AttrLimitExceeded;
        for (src.attrs) |sa| {
            const an = try self.allocator.dupe(u8, sa.name);
            errdefer self.allocator.free(an);
            const av = try self.allocator.dupe(u8, sa.value);
            errdefer self.allocator.free(av);
            try n.attrs.append(self.allocator, .{ .name = an, .value = av });
        }

        const new_id = try self.allocNode(n);
        var child = src.first_child;
        while (child != html_v2.tree.none) {
            const c_new = try self.importSubtree(parsed, child, depth + 1);
            try self.appendChild(new_id, c_new);
            child = parsed.get(child).next_sibling;
        }
        return new_id;
    }

    pub fn getElementById(self: *const Dom, id_str: []const u8) ?NodeId {
        if (id_str.len == 0 or self.root == none) return null;
        return self.findByIdRec(self.root, id_str, 0);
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
            if (self.findByIdRec(child, want, depth + 1)) |found| return found;
            child = self.nodes.items[child].next_sibling;
        }
        return null;
    }

    pub fn getElementsByTagName(self: *const Dom, allocator: std.mem.Allocator, tag: []const u8) ![]NodeId {
        var out: std.ArrayList(NodeId) = .empty;
        errdefer out.deinit(allocator);
        if (self.root != none) {
            try self.collectByTag(self.root, tag, allocator, &out, 0);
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
            try self.collectByTag(child, tag, allocator, out, depth + 1);
            child = self.nodes.items[child].next_sibling;
        }
    }

    pub fn getElementsByClassName(self: *const Dom, allocator: std.mem.Allocator, class_name: []const u8) ![]NodeId {
        var out: std.ArrayList(NodeId) = .empty;
        errdefer out.deinit(allocator);
        if (self.root != none and class_name.len > 0) {
            try self.collectByClass(self.root, class_name, allocator, &out, 0);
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
            try self.collectByClass(child, class_name, allocator, out, depth + 1);
            child = self.nodes.items[child].next_sibling;
        }
    }

    pub fn querySelector(self: *const Dom, allocator: std.mem.Allocator, selector_list: []const u8) !?NodeId {
        const all = try self.querySelectorAll(allocator, selector_list);
        defer allocator.free(all);
        return if (all.len > 0) all[0] else null;
    }

    pub fn querySelectorAll(self: *const Dom, allocator: std.mem.Allocator, selector_list: []const u8) ![]NodeId {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        const aa = arena.allocator();

        var selectors: std.ArrayList(css_v2.ComplexSelector) = .empty;
        var start: usize = 0;
        var paren_depth: usize = 0;
        var bracket_depth: usize = 0;
        for (selector_list, 0..) |c, idx| {
            if (c == '(') paren_depth += 1 else if (c == ')' and paren_depth > 0) paren_depth -= 1 else if (c == '[') bracket_depth += 1 else if (c == ']' and bracket_depth > 0) bracket_depth -= 1 else if (c == ',' and paren_depth == 0 and bracket_depth == 0) {
                const seg = selector_list[start..idx];
                const parsed = try css_v2.selector.parseSelector(aa, seg, self.limits.max_not_depth);
                try selectors.append(aa, parsed);
                start = idx + 1;
            }
        }
        const last_seg = selector_list[start..];
        const last_parsed = try css_v2.selector.parseSelector(aa, last_seg, self.limits.max_not_depth);
        try selectors.append(aa, last_parsed);

        // Collect all live elements in document order.
        var elem_node_ids: std.ArrayList(NodeId) = .empty;
        const node_to_elem = try aa.alloc(?usize, self.nodes.items.len);
        @memset(node_to_elem, null);

        if (self.root != none) {
            try self.collectLiveElements(self.root, aa, &elem_node_ids, node_to_elem, 0);
        }

        const css_elems = try aa.alloc(css_v2.Element, elem_node_ids.items.len);
        for (elem_node_ids.items, 0..) |nid, eidx| {
            const node = &self.nodes.items[nid];

            // Build attributes slice
            const attrs = try aa.alloc(css_v2.Attribute, node.attrs.items.len);
            for (node.attrs.items, 0..) |a, ai| {
                attrs[ai] = .{ .name = a.name, .value = a.value };
            }

            // Build class list slice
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

            // Find previous/next element siblings (skipping text/comment nodes).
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

        var results: std.ArrayList(NodeId) = .empty;
        errdefer results.deinit(allocator);

        for (elem_node_ids.items, 0..) |nid, eidx| {
            if (results.items.len >= self.limits.max_selector_results) break;
            for (selectors.items) |sel| {
                if (css_v2.selector.matches(sel, css_elems, eidx)) {
                    try results.append(allocator, nid);
                    break;
                }
            }
        }

        return results.toOwnedSlice(allocator);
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
            try self.collectLiveElements(child, aa, out_ids, node_to_elem, depth + 1);
            child = self.nodes.items[child].next_sibling;
        }
    }
};

fn appendEscapedText(allocator: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try out.appendSlice(allocator, "&amp;"),
            '<' => try out.appendSlice(allocator, "&lt;"),
            '>' => try out.appendSlice(allocator, "&gt;"),
            else => try out.append(allocator, c),
        }
    }
}

fn appendEscapedAttr(allocator: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try out.appendSlice(allocator, "&amp;"),
            '"' => try out.appendSlice(allocator, "&quot;"),
            '<' => try out.appendSlice(allocator, "&lt;"),
            '>' => try out.appendSlice(allocator, "&gt;"),
            else => try out.append(allocator, c),
        }
    }
}
