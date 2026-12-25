const std = @import("std");
const events = @import("events.zig");
const traversal = @import("traversal.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const text_edit = @import("text_edit.zig");
const forms = @import("forms.zig");
const input_value = @import("input_value.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

pub fn tabIndex(self: *const Dom, id: NodeId) ?i32 {
    const raw = self.getAttribute(id, "tabindex") orelse return null;
    const trimmed = std.mem.trim(u8, raw, " \t\n\r\x0c");
    if (trimmed.len == 0) return null;
    return std.fmt.parseInt(i32, trimmed, 10) catch null;
}

pub fn isElementDisabled(self: *const Dom, id: NodeId) bool {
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

pub fn isInHiddenSubtree(self: *const Dom, id: NodeId) bool {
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
    if (isInHiddenSubtree(self, id)) return false;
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

/// Drops the focus of an element that left the document. A host that has listeners tells them
/// before, as Chrome does.
pub fn revalidateFocus(self: *Dom) void {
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
    self.focus_start = node_id;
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

/// Fires `change` when the user edited the text at `id` and it now differs from before.
pub fn commitTextEdit(
    self: *Dom,
    id: NodeId,
    dispatcher: *events.EventDispatcher,
    origin: events.EventOrigin,
) anyerror!void {
    const n = self.getMut(id) orelse return;
    const before = n.form_state.value_before_edit orelse return;
    n.form_state.value_before_edit = null;
    const allocator = self.allocator;
    defer allocator.free(before);
    if (!self.isConnected(id)) return;
    // A control that is no field any more, such as a hidden one, has nothing to tell of.
    if (input_value.Type.of(self, id)) |kind| if (!kind.hasOwnValue()) return;
    const now = try forms.getValue(self, allocator, id);
    defer allocator.free(now);
    if (std.mem.eql(u8, before, now)) return;
    var ev = events.Event{
        .type_name = "change",
        .cancelable = false,
        .is_trusted = true,
        .origin = origin,
    };
    _ = try dispatcher.dispatch(self, id, &ev);
}

/// Says whether an element is rendered and visible, which the document alone cannot tell.
pub const Visibility = struct {
    ctx: *const anyopaque,
    ask: *const fn (*const anyopaque, NodeId) anyerror!bool,
};

pub fn focusWithEvents(self: *Dom, node_id: NodeId, dispatcher: *events.EventDispatcher) anyerror!bool {
    return self.focusVisibleWithEvents(node_id, dispatcher, null);
}

/// Nothing has the focus while the old element is told. As in Chrome, a listener that moves the
/// focus itself ends the move. So does one that hides `node_id`. Stops after the current event
/// when a listener replaces the document.
pub fn focusVisibleWithEvents(
    self: *Dom,
    node_id: NodeId,
    dispatcher: *events.EventDispatcher,
    visibility: ?Visibility,
) anyerror!bool {
    if (!self.isFocusable(node_id)) return false;
    if (self.active_element == node_id) return true;
    if (visibility) |v| if (!try v.ask(v.ctx, node_id)) return false;
    if (self.focus_dispatch_depth >= self.limits.max_focus_dispatch_depth) return false;

    const prev = self.active_element;
    if (prev != none) {
        if (self.getMut(prev)) |old| old.focus = false;
        text_edit.unfocused(self, prev);
    }
    self.active_element = none;
    self.focus_start = node_id;
    self.markDirty();

    const epoch = dispatcher.epoch;
    self.focus_dispatch_depth += 1;
    defer if (dispatcher.epoch == epoch) {
        self.focus_dispatch_depth -= 1;
    };

    if (prev != none and self.get(prev) != null) {
        try self.commitTextEdit(prev, dispatcher, .none);
        if (dispatcher.epoch != epoch) return true;

        var blur_ev = events.Event{
            .type_name = "blur",
            .bubbles = false,
            .composed = true,
            .cancelable = false,
            .is_trusted = true,
            .related_target = node_id,
        };
        _ = try dispatcher.dispatch(self, prev, &blur_ev);
        if (dispatcher.epoch != epoch) return true;

        var focusout_ev = events.Event{
            .type_name = "focusout",
            .bubbles = true,
            .composed = true,
            .cancelable = false,
            .is_trusted = true,
            .related_target = node_id,
        };
        _ = try dispatcher.dispatch(self, prev, &focusout_ev);
        if (dispatcher.epoch != epoch or self.active_element != none) return true;
        if (visibility) |v| if (!try v.ask(v.ctx, node_id)) return true;
    }

    if (self.active_element != none or !self.isFocusable(node_id)) return true;
    self.getMut(node_id).?.focus = true;
    self.active_element = node_id;
    self.markDirty();
    try text_edit.focused(self, node_id);
    {
        var focus_ev = events.Event{
            .type_name = "focus",
            .bubbles = false,
            .composed = true,
            .cancelable = false,
            .is_trusted = true,
            .related_target = prev,
        };
        _ = try dispatcher.dispatch(self, node_id, &focus_ev);
        if (dispatcher.epoch != epoch or self.active_element != node_id) return true;

        var focusin_ev = events.Event{
            .type_name = "focusin",
            .bubbles = true,
            .composed = true,
            .cancelable = false,
            .is_trusted = true,
            .related_target = prev,
        };
        _ = try dispatcher.dispatch(self, node_id, &focusin_ev);
    }
    return true;
}

pub fn blurWithEvents(
    self: *Dom,
    dispatcher: *events.EventDispatcher,
) anyerror!bool {
    if (self.active_element == none) return false;
    if (self.focus_dispatch_depth >= self.limits.max_focus_dispatch_depth) return false;

    const prev = self.active_element;
    if (self.getMut(prev)) |old| old.focus = false;
    text_edit.unfocused(self, prev);
    self.active_element = none;
    self.markDirty();

    const epoch = dispatcher.epoch;
    self.focus_dispatch_depth += 1;
    defer if (dispatcher.epoch == epoch) {
        self.focus_dispatch_depth -= 1;
    };

    if (self.get(prev) != null) {
        try self.commitTextEdit(prev, dispatcher, .none);
        if (dispatcher.epoch != epoch) return true;

        var blur_ev = events.Event{
            .type_name = "blur",
            .bubbles = false,
            .composed = true,
            .cancelable = false,
            .is_trusted = true,
            .related_target = none,
        };
        _ = try dispatcher.dispatch(self, prev, &blur_ev);
        if (dispatcher.epoch != epoch) return true;

        var focusout_ev = events.Event{
            .type_name = "focusout",
            .bubbles = true,
            .composed = true,
            .cancelable = false,
            .is_trusted = true,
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
        try collectTabbable(self, self.root, allocator, &entries, 0);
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

pub const TabbableAround = struct {
    ids: []NodeId,
    /// How many of `ids` come before the origin.
    before: usize,
};

/// All tabbable elements in tree order, ignoring tabindex values, split at `origin`.
pub fn tabbableAround(self: *const Dom, allocator: std.mem.Allocator, origin: NodeId) !TabbableAround {
    var ids: std.ArrayList(NodeId) = .empty;
    defer ids.deinit(allocator);
    var before: usize = 0;
    var cur: ?NodeId = self.root;
    while (cur) |id| : (cur = traversal.nextInTreeOrder(self, self.root, id)) {
        if (id == origin) before = ids.items.len;
        if (self.isTabbable(id)) try ids.append(allocator, id);
    }
    return .{ .ids = try ids.toOwnedSlice(allocator), .before = before };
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
        try collectTabbable(self, child, allocator, out, depth + 1);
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
