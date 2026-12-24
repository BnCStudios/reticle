const std = @import("std");
const html_v2 = @import("html_v2");
const css_v2 = @import("css_v2");
const events = @import("events.zig");
const observer = @import("observer.zig");
const shadow = @import("shadow.zig");
const dataset_mod = @import("dataset.zig");
const range_mod = @import("range.zig");
const traversal = @import("traversal.zig");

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
    InvalidCharacterError,
    SyntaxError,
    NestingLimitExceeded,
    NotSupportedError,
    OutOfMemory,
};

pub const NodeKind = enum {
    document,
    doctype,
    element,
    text,
    comment,
};

pub const ExtendedNodeKind = enum {
    document,
    doctype,
    element,
    text,
    comment,
    document_fragment,
    shadow_root,
};

pub const GetRootNodeOptions = struct {
    composed: bool = false,
};

pub const InsertPosition = enum {
    beforebegin,
    afterbegin,
    beforeend,
    afterend,

    pub fn parse(raw: []const u8) ?InsertPosition {
        if (std.ascii.eqlIgnoreCase(raw, "beforebegin")) return .beforebegin;
        if (std.ascii.eqlIgnoreCase(raw, "afterbegin")) return .afterbegin;
        if (std.ascii.eqlIgnoreCase(raw, "beforeend")) return .beforeend;
        if (std.ascii.eqlIgnoreCase(raw, "afterend")) return .afterend;
        return null;
    }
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
    /// Value before the first user edit since the last `change` event; null when unedited.
    value_before_edit: ?[]u8 = null,
    /// Counts changes of the value, so that a value that came back is not taken for an untouched
    /// one. A new default value is not counted.
    value_revision: u64 = 0,
    /// Whether the user made the last change. Length limits apply only then.
    user_edited: bool = false,

    pub fn deinit(self: *FormState, allocator: std.mem.Allocator) void {
        if (self.value) |v| allocator.free(v);
        self.value = null;
        if (self.value_before_edit) |v| allocator.free(v);
        self.value_before_edit = null;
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
    namespace: []u8 = &.{},
    attrs: std.ArrayList(Attr) = .empty,
    text: []u8 = &.{},
    form_state: FormState = .{},
    hover: bool = false,
    focus: bool = false,
    is_document_fragment: bool = false,
    is_shadow_root: bool = false,
    shadow_mode: shadow.ShadowMode = .open,
    shadow_host: NodeId = none,
    shadow_root: NodeId = none,
    shadow_delegates_focus: bool = false,
    shadow_clonable: bool = false,
    shadow_serializable: bool = false,
    /// Set while the element is in the list that `Dom.firstChangedStyle` starts.
    style_changed: bool = false,
    next_changed_style: NodeId = none,

    pub fn isDocumentFragment(self: *const Node) bool {
        return self.kind == .document and self.is_document_fragment;
    }

    pub fn isShadowRoot(self: *const Node) bool {
        return self.kind == .document and self.is_shadow_root;
    }

    pub fn extendedKind(self: *const Node) ExtendedNodeKind {
        if (self.isShadowRoot()) return .shadow_root;
        if (self.isDocumentFragment()) return .document_fragment;
        return switch (self.kind) {
            .document => .document,
            .doctype => .doctype,
            .element => .element,
            .text => .text,
            .comment => .comment,
        };
    }

    /// W3C DOM Node.nodeType numeric constant.
    pub fn nodeType(self: *const Node) u16 {
        if (self.isDocumentFragment() or self.isShadowRoot()) return 11;
        return switch (self.kind) {
            .element => 1,
            .text => 3,
            .comment => 8,
            .document => 9,
            .doctype => 10,
        };
    }

    pub fn deinit(self: *Node, allocator: std.mem.Allocator) void {
        if (self.tag.len > 0) allocator.free(self.tag);
        if (self.namespace.len > 0) allocator.free(self.namespace);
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

    pub fn toggleForce(self: ClassList, class_name: []const u8, force: ?bool) DomError!bool {
        return self.dom.classListToggleForce(self.node_id, class_name, force);
    }

    pub fn replace(self: ClassList, old_token: []const u8, new_token: []const u8) DomError!bool {
        return self.dom.classListReplace(self.node_id, old_token, new_token);
    }

    pub fn length(self: ClassList) usize {
        return self.dom.classListLength(self.node_id);
    }

    pub fn item(self: ClassList, index: usize) ?[]const u8 {
        return self.dom.classListItem(self.node_id, index);
    }

    pub fn value(self: ClassList) []const u8 {
        return self.dom.getAttribute(self.node_id, "class") orelse "";
    }

    pub fn setValue(self: ClassList, raw: []const u8) DomError!void {
        try self.dom.setAttribute(self.node_id, "class", raw);
    }

    pub fn addMany(self: ClassList, tokens: []const []const u8) DomError!void {
        for (tokens) |tok| try Dom.validateClassToken(tok);
        for (tokens) |tok| _ = try self.dom.classListAdd(self.node_id, tok);
    }

    pub fn removeMany(self: ClassList, tokens: []const []const u8) DomError!void {
        for (tokens) |tok| try Dom.validateClassToken(tok);
        for (tokens) |tok| _ = try self.dom.classListRemove(self.node_id, tok);
    }
};

pub const DOMTokenList = ClassList;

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
    /// Where Tab continues while nothing has focus (HTML "sequential focus navigation starting
    /// point"): the last focused element, pressed place, or fragment target.
    focus_start: NodeId = none,
    focus_dispatch_depth: u8 = 0,
    observers: std.ArrayList(*observer.MutationObserver) = .empty,
    mutation_microtask_pending: bool = false,
    first_changed_style: NodeId = none,
    last_changed_style: NodeId = none,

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
                    .document, .document_fragment, .shadow_root => .document,
                    .doctype => .doctype,
                    .element => .element,
                    .text => .text,
                    .comment => .comment,
                },
                .is_document_fragment = src.kind == .document_fragment,
                .is_shadow_root = src.kind == .shadow_root,
                .shadow_mode = mapHtmlShadowMode(src.shadow_mode),
                .shadow_host = src.shadow_host,
                .shadow_root = src.shadow_root,
                .shadow_delegates_focus = src.shadow_delegates_focus,
                .shadow_clonable = src.shadow_clonable,
                .shadow_serializable = src.shadow_serializable,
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

    pub fn isDocumentFragment(self: *const Dom, id: NodeId) bool {
        const n = self.get(id) orelse return false;
        return n.isDocumentFragment();
    }

    pub fn classList(self: *Dom, id: NodeId) ClassList {
        return .{ .dom = self, .node_id = id };
    }

    pub fn dataset(self: *Dom, id: NodeId) dataset_mod.Dataset {
        return .{ .doc = self, .node_id = id };
    }

    pub fn createRange(self: *Dom) range_mod.Range {
        return range_mod.Range.init(self);
    }

    pub fn createTreeWalker(
        self: *const Dom,
        root_id: NodeId,
        what_to_show: u32,
        filter: ?traversal.NodeFilterFn,
        filter_ctx: ?*anyopaque,
    ) traversal.TreeWalker {
        return traversal.TreeWalker.init(self, root_id, what_to_show, filter, filter_ctx);
    }

    pub fn createNodeIterator(
        self: *const Dom,
        root_id: NodeId,
        what_to_show: u32,
        filter: ?traversal.NodeFilterFn,
        filter_ctx: ?*anyopaque,
    ) traversal.NodeIterator {
        return traversal.NodeIterator.init(self, root_id, what_to_show, filter, filter_ctx);
    }

    pub fn attachShadow(self: *Dom, host_id: NodeId, mode: shadow.ShadowMode) DomError!NodeId {
        const host = self.get(host_id) orelse return error.InvalidNode;
        if (host.kind != .element) return error.NotSupportedError;
        if (host.shadow_root != none) return error.NotSupportedError;
        if (!shadow.isValidShadowHostTag(host.tag)) return error.NotSupportedError;
        if (self.nodeDepth(host_id) >= self.limits.max_depth) return error.NestingLimitExceeded;

        const sr_id = try self.allocNode(.{
            .kind = .document,
            .is_shadow_root = true,
            .shadow_mode = mode,
            .shadow_host = host_id,
        });
        self.getMut(host_id).?.shadow_root = sr_id;
        self.markDirty();
        return sr_id;
    }

    pub fn shadowRoot(self: *const Dom, host_id: NodeId) ?NodeId {
        const host = self.get(host_id) orelse return null;
        if (host.shadow_root == none) return null;
        const sr = self.get(host.shadow_root) orelse return null;
        if (!sr.isShadowRoot() or sr.shadow_mode != .open) return null;
        return host.shadow_root;
    }

    pub fn internalShadowRoot(self: *const Dom, host_id: NodeId) ?NodeId {
        const host = self.get(host_id) orelse return null;
        if (host.shadow_root == none) return null;
        const sr = self.get(host.shadow_root) orelse return null;
        if (!sr.isShadowRoot()) return null;
        return host.shadow_root;
    }

    pub fn shadowHost(self: *const Dom, sr_id: NodeId) ?NodeId {
        const sr = self.get(sr_id) orelse return null;
        if (!sr.isShadowRoot() or sr.shadow_host == none) return null;
        return sr.shadow_host;
    }

    pub fn shadowMode(self: *const Dom, sr_id: NodeId) ?shadow.ShadowMode {
        const sr = self.get(sr_id) orelse return null;
        if (!sr.isShadowRoot()) return null;
        return sr.shadow_mode;
    }

    pub fn shadowDelegatesFocus(self: *const Dom, sr_id: NodeId) bool {
        const sr = self.get(sr_id) orelse return false;
        if (!sr.isShadowRoot()) return false;
        return sr.shadow_delegates_focus;
    }

    pub fn shadowClonable(self: *const Dom, sr_id: NodeId) bool {
        const sr = self.get(sr_id) orelse return false;
        if (!sr.isShadowRoot()) return false;
        return sr.shadow_clonable;
    }

    pub fn shadowSerializable(self: *const Dom, sr_id: NodeId) bool {
        const sr = self.get(sr_id) orelse return false;
        if (!sr.isShadowRoot()) return false;
        return sr.shadow_serializable;
    }

    pub fn isShadowRoot(self: *const Dom, id: NodeId) bool {
        const n = self.get(id) orelse return false;
        return n.isShadowRoot();
    }

    fn mapHtmlShadowMode(mode: ?html_v2.tree.ShadowRootMode) shadow.ShadowMode {
        return switch (mode orelse .open) {
            .open => .open,
            .closed => .closed,
        };
    }

    pub fn assignedSlot(self: *const Dom, node_id: NodeId) ?NodeId {
        return shadow.assignedSlot(self, node_id, true);
    }

    pub fn assignedNodes(
        self: *const Dom,
        allocator: std.mem.Allocator,
        slot_id: NodeId,
        opts: shadow.AssignedNodesOptions,
    ) ![]NodeId {
        return shadow.assignedNodes(allocator, self, slot_id, opts);
    }

    pub fn assignedElements(
        self: *const Dom,
        allocator: std.mem.Allocator,
        slot_id: NodeId,
        opts: shadow.AssignedNodesOptions,
    ) ![]NodeId {
        return shadow.assignedElements(allocator, self, slot_id, opts);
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
        if (self.root == none or self.get(id) == null) return false;
        return self.getRootNode(id, .{ .composed = true }) == self.root;
    }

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

    /// Drops the focus of an element that can no longer have it. No blur, focusout or change event
    /// fires: HTML's removing steps say so explicitly, although Chrome does fire them.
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
        if (!self.isConnected(id) or std.mem.eql(u8, before, n.form_state.value orelse "")) return;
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
                .cancelable = false,
                .is_trusted = true,
                .related_target = node_id,
            };
            _ = try dispatcher.dispatch(self, prev, &blur_ev);
            if (dispatcher.epoch != epoch) return true;

            var focusout_ev = events.Event{
                .type_name = "focusout",
                .bubbles = true,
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
        {
            var focus_ev = events.Event{
                .type_name = "focus",
                .bubbles = false,
                .cancelable = false,
                .is_trusted = true,
                .related_target = prev,
            };
            _ = try dispatcher.dispatch(self, node_id, &focus_ev);
            if (dispatcher.epoch != epoch or self.active_element != node_id) return true;

            var focusin_ev = events.Event{
                .type_name = "focusin",
                .bubbles = true,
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
                .cancelable = false,
                .is_trusted = true,
                .related_target = none,
            };
            _ = try dispatcher.dispatch(self, prev, &blur_ev);
            if (dispatcher.epoch != epoch) return true;

            var focusout_ev = events.Event{
                .type_name = "focusout",
                .bubbles = true,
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

    fn rollbackNodes(self: *Dom, saved_len: usize) void {
        while (self.nodes.items.len > saved_len) {
            var last = self.nodes.pop().?;
            last.deinit(self.allocator);
        }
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

    pub fn createComment(self: *Dom, text: []const u8) DomError!NodeId {
        const dup: []u8 = if (text.len > 0) try self.allocator.dupe(u8, text) else &.{};
        errdefer if (dup.len > 0) self.allocator.free(dup);
        const id = try self.allocNode(.{ .kind = .comment, .text = dup });
        self.markDirty();
        return id;
    }

    pub fn createDocumentFragment(self: *Dom) DomError!NodeId {
        const id = try self.allocNode(.{
            .kind = .document,
            .is_document_fragment = true,
        });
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

    /// Whether `maybe_anc` is `node_id`, or an ancestor of it, where the ancestors of a shadow root
    /// are its host and those of the host. Such a node may not be put into `node_id`.
    fn isHostIncludingAncestor(self: *const Dom, maybe_anc: NodeId, node_id: NodeId) bool {
        return shadow.isShadowIncludingInclusiveAncestor(self, maybe_anc, node_id);
    }

    /// How far a node is below the top of its tree. A shadow root counts as a child of its host, so
    /// `Limits.max_depth` bounds every walk, also one that goes through shadow trees.
    fn nodeDepth(self: *const Dom, id: NodeId) usize {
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
        if (n.shadow_root != none) {
            if (max_remaining == 0) return error.NestingLimitExceeded;
            max_child_h = 1 + try self.subtreeHeight(n.shadow_root, max_remaining - 1);
        }
        var child = n.first_child;
        while (child != none) {
            if (max_remaining == 0) return error.NestingLimitExceeded;
            const ch = try self.subtreeHeight(child, max_remaining - 1);
            if (ch + 1 > max_child_h) max_child_h = ch + 1;
            child = self.nodes.items[child].next_sibling;
        }
        return max_child_h;
    }

    fn validateInsertChildDepth(self: *const Dom, parent_id: NodeId, child_id: NodeId) DomError!void {
        const p_depth = self.nodeDepth(parent_id);
        if (p_depth >= self.limits.max_depth) return error.NestingLimitExceeded;
        const remaining = self.limits.max_depth - p_depth - 1;
        _ = try self.subtreeHeight(child_id, remaining);
    }

    /// The first `<style>` element, in the order of the changes, that was put into a tree or whose
    /// children or `type` changed. It may be in no document. `dropChangedStyle` goes to the next.
    pub fn firstChangedStyle(self: *const Dom) ?NodeId {
        return if (self.first_changed_style == none) null else self.first_changed_style;
    }

    pub fn dropChangedStyle(self: *Dom) void {
        const n = self.getMut(self.first_changed_style) orelse return;
        self.first_changed_style = n.next_changed_style;
        if (self.first_changed_style == none) self.last_changed_style = none;
        n.style_changed = false;
        n.next_changed_style = none;
    }

    /// Puts `id` at the end of the changed styles if it is a `<style>`. It cannot fail: the list
    /// runs through the nodes.
    fn noteStyleChange(self: *Dom, id: NodeId) void {
        const n = self.getMut(id) orelse return;
        if (n.kind != .element or n.style_changed or !std.mem.eql(u8, n.tag, "style")) return;
        n.style_changed = true;
        if (self.getMut(self.last_changed_style)) |last| {
            last.next_changed_style = id;
        } else {
            self.first_changed_style = id;
        }
        self.last_changed_style = id;
    }

    /// Notes every `<style>` in a subtree that was inserted, shadow trees included.
    fn noteInsertedStyles(self: *Dom, id: NodeId) void {
        // An insertion is refused when the result is deeper than this. The parser and
        // `setTextContent` can put a text one level below.
        self.noteInsertedStylesTo(id, self.limits.max_depth + 1);
    }

    fn noteInsertedStylesTo(self: *Dom, id: NodeId, levels: usize) void {
        const n = self.get(id) orelse return;
        self.noteStyleChange(id);
        if (levels == 0) return;
        if (n.shadow_root != none) self.noteInsertedStylesTo(n.shadow_root, levels - 1);
        var child = n.first_child;
        while (child != none) : (child = self.nodes.items[child].next_sibling) self.noteInsertedStylesTo(child, levels - 1);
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
        self.noteStyleChange(old_parent_id);
    }

    fn validateFragmentTransfer(self: *const Dom, parent_id: NodeId, frag_id: NodeId) DomError!void {
        if (parent_id == frag_id) return error.HierarchyRequestError;
        if (self.isHostIncludingAncestor(frag_id, parent_id)) return error.HierarchyRequestError;
        const frag = self.get(frag_id) orelse return error.InvalidNode;
        var child = frag.first_child;
        while (child != none) {
            const cn = self.get(child) orelse return error.InvalidNode;
            if (cn.kind == .document and !cn.is_document_fragment) return error.HierarchyRequestError;
            if (self.isHostIncludingAncestor(child, parent_id)) return error.HierarchyRequestError;
            try self.validateInsertChildDepth(parent_id, child);
            child = cn.next_sibling;
        }
    }

    fn transferFragmentChildrenBefore(
        self: *Dom,
        parent_id: NodeId,
        frag_id: NodeId,
        ref_child: NodeId,
    ) DomError!void {
        try self.validateFragmentTransfer(parent_id, frag_id);

        var moved: std.ArrayList(NodeId) = .empty;
        defer moved.deinit(self.allocator);
        try self.collectDirectChildren(frag_id, &moved);
        if (moved.items.len == 0) return;

        // Empty the fragment atomically.
        const frag_mut = self.getMut(frag_id).?;
        frag_mut.first_child = none;
        frag_mut.last_child = none;

        // Splice moved chain into parent before ref_child (or at end if ref_child == none).
        const prev_sib: NodeId = if (ref_child != none)
            self.get(ref_child).?.prev_sibling
        else
            self.get(parent_id).?.last_child;

        const first_moved = moved.items[0];
        const last_moved = moved.items[moved.items.len - 1];

        for (moved.items, 0..) |mid, idx| {
            const mn = self.getMut(mid).?;
            mn.parent = parent_id;
            mn.prev_sibling = if (idx == 0) prev_sib else moved.items[idx - 1];
            mn.next_sibling = if (idx + 1 < moved.items.len) moved.items[idx + 1] else ref_child;
        }

        if (prev_sib != none) {
            self.getMut(prev_sib).?.next_sibling = first_moved;
        } else {
            self.getMut(parent_id).?.first_child = first_moved;
        }

        if (ref_child != none) {
            self.getMut(ref_child).?.prev_sibling = last_moved;
        } else {
            self.getMut(parent_id).?.last_child = last_moved;
        }

        self.revalidateFocus();
        self.markDirty();
        self.noteStyleChange(parent_id);
        for (moved.items) |id| self.noteInsertedStyles(id);

        try self.notifyChildList(frag_id, &.{}, moved.items, none, none);
        try self.notifyChildList(parent_id, moved.items, &.{}, prev_sib, ref_child);
    }

    pub fn appendChild(self: *Dom, parent_id: NodeId, child_id: NodeId) DomError!void {
        const p = self.get(parent_id) orelse return error.InvalidNode;
        const c_prev_state = self.get(child_id) orelse return error.InvalidNode;
        if (p.kind != .document and p.kind != .element) return error.HierarchyRequestError;

        if (c_prev_state.isDocumentFragment()) {
            return self.transferFragmentChildrenBefore(parent_id, child_id, none);
        }
        if (c_prev_state.kind == .document) return error.HierarchyRequestError;
        if (self.isHostIncludingAncestor(child_id, parent_id)) return error.HierarchyRequestError;
        try self.validateInsertChildDepth(parent_id, child_id);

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

        self.noteStyleChange(parent_id);
        self.noteInsertedStyles(child_id);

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

        if (c_prev_state.isDocumentFragment()) {
            return self.transferFragmentChildrenBefore(parent_id, new_child, ref_child);
        }
        if (c_prev_state.kind == .document) return error.HierarchyRequestError;
        if (self.isHostIncludingAncestor(new_child, parent_id)) return error.HierarchyRequestError;
        if (new_child == ref_child) return;
        try self.validateInsertChildDepth(parent_id, new_child);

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

        self.noteStyleChange(parent_id);
        self.noteInsertedStyles(new_child);

        const added_arr = [_]NodeId{new_child};
        try self.notifyChildList(parent_id, &added_arr, &.{}, prev, ref_child);
    }

    pub fn replaceChild(self: *Dom, parent_id: NodeId, new_child: NodeId, old_child: NodeId) DomError!NodeId {
        const p = self.get(parent_id) orelse return error.InvalidNode;
        const nc = self.get(new_child) orelse return error.InvalidNode;
        const oc = self.get(old_child) orelse return error.NotFoundError;
        if (p.kind != .document and p.kind != .element) return error.HierarchyRequestError;
        if (oc.parent != parent_id) return error.NotFoundError;
        if (new_child == old_child) return old_child;

        const prev_sib = oc.prev_sibling;
        const next_sib = oc.next_sibling;

        if (nc.isDocumentFragment()) {
            try self.validateFragmentTransfer(parent_id, new_child);

            var moved: std.ArrayList(NodeId) = .empty;
            defer moved.deinit(self.allocator);
            try self.collectDirectChildren(new_child, &moved);

            // Detach old_child first.
            self.detach(old_child);

            if (moved.items.len > 0) {
                const frag_mut = self.getMut(new_child).?;
                frag_mut.first_child = none;
                frag_mut.last_child = none;

                const first_moved = moved.items[0];
                const last_moved = moved.items[moved.items.len - 1];
                for (moved.items, 0..) |mid, idx| {
                    const mn = self.getMut(mid).?;
                    mn.parent = parent_id;
                    mn.prev_sibling = if (idx == 0) prev_sib else moved.items[idx - 1];
                    mn.next_sibling = if (idx + 1 < moved.items.len) moved.items[idx + 1] else next_sib;
                }
                if (prev_sib != none) {
                    self.getMut(prev_sib).?.next_sibling = first_moved;
                } else {
                    self.getMut(parent_id).?.first_child = first_moved;
                }
                if (next_sib != none) {
                    self.getMut(next_sib).?.prev_sibling = last_moved;
                } else {
                    self.getMut(parent_id).?.last_child = last_moved;
                }
            }

            self.revalidateFocus();
            self.markDirty();
            for (moved.items) |id| self.noteInsertedStyles(id);

            if (moved.items.len > 0) {
                try self.notifyChildList(new_child, &.{}, moved.items, none, none);
            }
            const removed_arr = [_]NodeId{old_child};
            try self.notifyChildList(parent_id, moved.items, &removed_arr, prev_sib, next_sib);
            return old_child;
        }

        if (nc.kind == .document) return error.HierarchyRequestError;
        if (self.isHostIncludingAncestor(new_child, parent_id)) return error.HierarchyRequestError;
        try self.validateInsertChildDepth(parent_id, new_child);

        const old_nc_parent = nc.parent;
        const old_nc_prev = nc.prev_sibling;
        const old_nc_next = nc.next_sibling;

        // If new_child was adjacent to old_child, recompute insertion anchors after detaching new_child.
        self.detach(new_child);
        if (old_nc_parent != none) {
            const removed_nc = [_]NodeId{new_child};
            try self.notifyChildList(old_nc_parent, &.{}, &removed_nc, old_nc_prev, old_nc_next);
        }

        const oc_after = self.get(old_child).?;
        const anchor_prev = oc_after.prev_sibling;
        const anchor_next = oc_after.next_sibling;
        self.detach(old_child);

        const new_mut = self.getMut(new_child).?;
        new_mut.parent = parent_id;
        new_mut.prev_sibling = anchor_prev;
        new_mut.next_sibling = anchor_next;

        if (anchor_prev != none) {
            self.getMut(anchor_prev).?.next_sibling = new_child;
        } else {
            self.getMut(parent_id).?.first_child = new_child;
        }
        if (anchor_next != none) {
            self.getMut(anchor_next).?.prev_sibling = new_child;
        } else {
            self.getMut(parent_id).?.last_child = new_child;
        }

        self.revalidateFocus();
        self.markDirty();

        self.noteInsertedStyles(new_child);

        const added_arr = [_]NodeId{new_child};
        const removed_arr = [_]NodeId{old_child};
        try self.notifyChildList(parent_id, &added_arr, &removed_arr, anchor_prev, anchor_next);
        return old_child;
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

    pub fn cloneNode(self: *Dom, node_id: NodeId, deep: bool) DomError!NodeId {
        _ = self.get(node_id) orelse return error.InvalidNode;
        const saved_len = self.nodes.items.len;
        errdefer self.rollbackNodes(saved_len);

        const cloned = try self.cloneNodeRec(node_id, deep, 0);
        self.markDirty();
        return cloned;
    }

    fn cloneNodeRec(self: *Dom, src_id: NodeId, deep: bool, depth: usize) DomError!NodeId {
        if (depth > self.limits.max_depth) return error.NestingLimitExceeded;
        const src_snapshot = self.get(src_id) orelse return error.InvalidNode;
        if (src_snapshot.isShadowRoot()) return error.NotSupportedError;
        const kind = src_snapshot.kind;
        const is_frag = src_snapshot.is_document_fragment;
        const attr_count = src_snapshot.attrs.items.len;

        var cloned = Node{
            .kind = kind,
            .is_document_fragment = is_frag,
        };
        var transferred = false;
        errdefer if (!transferred) cloned.deinit(self.allocator);

        if (src_snapshot.tag.len > 0) {
            cloned.tag = try self.allocator.dupe(u8, src_snapshot.tag);
        }
        if (src_snapshot.namespace.len > 0) {
            cloned.namespace = try self.allocator.dupe(u8, src_snapshot.namespace);
        }
        if (src_snapshot.text.len > 0) {
            cloned.text = try self.allocator.dupe(u8, src_snapshot.text);
        }
        if (src_snapshot.form_state.value) |fv| {
            cloned.form_state.value = try self.allocator.dupe(u8, fv);
        }
        cloned.form_state.checked = src_snapshot.form_state.checked;
        cloned.form_state.selected_index = src_snapshot.form_state.selected_index;
        cloned.form_state.disabled = src_snapshot.form_state.disabled;

        if (attr_count > self.limits.max_attrs_per_node) return error.AttrLimitExceeded;
        try cloned.attrs.ensureTotalCapacity(self.allocator, attr_count);
        for (self.nodes.items[src_id].attrs.items) |a| {
            const an = try self.allocator.dupe(u8, a.name);
            errdefer self.allocator.free(an);
            const av = try self.allocator.dupe(u8, a.value);
            errdefer self.allocator.free(av);
            try cloned.attrs.append(self.allocator, .{ .name = an, .value = av });
        }

        const new_id = try self.allocNode(cloned);
        transferred = true;

        // Clone a clonable shadow root attached to a shadow host per WHATWG DOM.
        const src_sr_id = self.nodes.items[src_id].shadow_root;
        if (src_sr_id != none) {
            if (self.get(src_sr_id)) |src_sr| {
                if (src_sr.isShadowRoot() and src_sr.shadow_clonable) {
                    const sr_mode = src_sr.shadow_mode;
                    const sr_delegates = src_sr.shadow_delegates_focus;
                    const sr_serializable = src_sr.shadow_serializable;
                    const cloned_sr_id = try self.allocNode(.{
                        .kind = .document,
                        .is_shadow_root = true,
                        .shadow_mode = sr_mode,
                        .shadow_host = new_id,
                        .shadow_delegates_focus = sr_delegates,
                        .shadow_clonable = true,
                        .shadow_serializable = sr_serializable,
                    });
                    self.getMut(new_id).?.shadow_root = cloned_sr_id;

                    var sr_child = self.nodes.items[src_sr_id].first_child;
                    while (sr_child != none) {
                        const next_sr_child = self.nodes.items[sr_child].next_sibling;
                        const child_clone = try self.cloneNodeRec(sr_child, true, depth + 1);
                        const sr_mut = self.getMut(cloned_sr_id).?;
                        const last = sr_mut.last_child;
                        if (last != none) {
                            self.getMut(last).?.next_sibling = child_clone;
                        } else {
                            sr_mut.first_child = child_clone;
                        }
                        sr_mut.last_child = child_clone;
                        const c_mut = self.getMut(child_clone).?;
                        c_mut.parent = cloned_sr_id;
                        c_mut.prev_sibling = last;
                        c_mut.next_sibling = none;

                        sr_child = next_sr_child;
                    }
                }
            }
        }

        if (deep) {
            var child = self.nodes.items[src_id].first_child;
            while (child != none) {
                const next_child = self.nodes.items[child].next_sibling;
                const child_clone = try self.cloneNodeRec(child, true, depth + 1);
                // Link child directly into detached clone without emitting live observer noise.
                const p_mut = self.getMut(new_id).?;
                const last = p_mut.last_child;
                if (last != none) {
                    self.getMut(last).?.next_sibling = child_clone;
                } else {
                    p_mut.first_child = child_clone;
                }
                p_mut.last_child = child_clone;
                const c_mut = self.getMut(child_clone).?;
                c_mut.parent = new_id;
                c_mut.prev_sibling = last;
                c_mut.next_sibling = none;

                child = next_child;
            }
        }
        return new_id;
    }

    pub fn insertAdjacentElement(
        self: *Dom,
        target_id: NodeId,
        position: InsertPosition,
        element_id: NodeId,
    ) DomError!NodeId {
        const target = self.get(target_id) orelse return error.InvalidNode;
        if (target.kind != .element) return error.InvalidNode;
        const elem = self.get(element_id) orelse return error.InvalidNode;
        if (elem.kind != .element) return error.InvalidNode;

        switch (position) {
            .beforebegin => {
                const parent_id = target.parent;
                if (parent_id == none) return error.HierarchyRequestError;
                const parent = self.get(parent_id) orelse return error.HierarchyRequestError;
                if (parent.kind == .document and !parent.is_document_fragment) return error.HierarchyRequestError;
                try self.insertBefore(parent_id, element_id, target_id);
            },
            .afterbegin => {
                try self.insertBefore(target_id, element_id, target.first_child);
            },
            .beforeend => {
                try self.appendChild(target_id, element_id);
            },
            .afterend => {
                const parent_id = target.parent;
                if (parent_id == none) return error.HierarchyRequestError;
                const parent = self.get(parent_id) orelse return error.HierarchyRequestError;
                if (parent.kind == .document and !parent.is_document_fragment) return error.HierarchyRequestError;
                try self.insertBefore(parent_id, element_id, target.next_sibling);
            },
        }
        return element_id;
    }

    pub fn insertAdjacentHTML(
        self: *Dom,
        target_id: NodeId,
        position: InsertPosition,
        html_fragment: []const u8,
    ) !void {
        const target = self.get(target_id) orelse return error.InvalidNode;
        if (target.kind != .element) return error.InvalidNode;

        const dest_parent: NodeId = switch (position) {
            .beforebegin, .afterend => blk: {
                const pid = target.parent;
                if (pid == none) return error.HierarchyRequestError;
                const p = self.get(pid) orelse return error.HierarchyRequestError;
                if (p.kind == .document and !p.is_document_fragment) return error.HierarchyRequestError;
                break :blk pid;
            },
            .afterbegin, .beforeend => target_id,
        };
        const ref_child: NodeId = switch (position) {
            .beforebegin => target_id,
            .afterbegin => target.first_child,
            .beforeend => none,
            .afterend => target.next_sibling,
        };

        var parsed = try html_v2.parse(self.allocator, html_fragment, self.limits.htmlLimits());
        defer parsed.deinit();

        const src_container = if (parsed.body_id != html_v2.tree.none) parsed.body_id else parsed.root;
        var imported = try self.importChildren(&parsed, src_container, dest_parent);
        defer imported.deinit(self.allocator);
        if (imported.items.len == 0) return;

        // Splice imported nodes atomically before ref_child in dest_parent.
        const prev_sib: NodeId = if (ref_child != none)
            self.get(ref_child).?.prev_sibling
        else
            self.get(dest_parent).?.last_child;

        const first_imp = imported.items[0];
        const last_imp = imported.items[imported.items.len - 1];

        for (imported.items, 0..) |nid, idx| {
            const mn = self.getMut(nid).?;
            mn.parent = dest_parent;
            mn.prev_sibling = if (idx == 0) prev_sib else imported.items[idx - 1];
            mn.next_sibling = if (idx + 1 < imported.items.len) imported.items[idx + 1] else ref_child;
        }

        if (prev_sib != none) {
            self.getMut(prev_sib).?.next_sibling = first_imp;
        } else {
            self.getMut(dest_parent).?.first_child = first_imp;
        }
        if (ref_child != none) {
            self.getMut(ref_child).?.prev_sibling = last_imp;
        } else {
            self.getMut(dest_parent).?.last_child = last_imp;
        }

        self.revalidateFocus();
        self.markDirty();
        self.noteStyleChange(dest_parent);
        for (imported.items) |nid| self.noteInsertedStyles(nid);
        try self.notifyChildList(dest_parent, imported.items, &.{}, prev_sib, ref_child);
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
                if (std.mem.eql(u8, attr_name, "type")) self.noteStyleChange(id);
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
        if (std.mem.eql(u8, attr_name, "type")) self.noteStyleChange(id);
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
                if (std.mem.eql(u8, old_name, "type")) self.noteStyleChange(id);
                self.notifyAttribute(id, old_name, old_val) catch {};
                return true;
            }
        }
        return false;
    }

    fn validateClassToken(token: []const u8) DomError!void {
        if (token.len == 0) return error.SyntaxError;
        for (token) |c| {
            if (c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == '\x0c') {
                return error.InvalidCharacterError;
            }
        }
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

    pub fn classListLength(self: *const Dom, id: NodeId) usize {
        const cls = self.getAttribute(id, "class") orelse return 0;
        var count: usize = 0;
        var it = std.mem.tokenizeAny(u8, cls, " \t\r\n\x0c");
        while (it.next()) |tok| {
            var dup = false;
            var prev_it = std.mem.tokenizeAny(u8, cls, " \t\r\n\x0c");
            while (prev_it.next()) |prev| {
                if (prev.ptr == tok.ptr) break;
                if (std.mem.eql(u8, prev, tok)) {
                    dup = true;
                    break;
                }
            }
            if (!dup) count += 1;
        }
        return count;
    }

    pub fn classListItem(self: *const Dom, id: NodeId, index: usize) ?[]const u8 {
        const cls = self.getAttribute(id, "class") orelse return null;
        var cur_idx: usize = 0;
        var it = std.mem.tokenizeAny(u8, cls, " \t\r\n\x0c");
        while (it.next()) |tok| {
            var dup = false;
            var prev_it = std.mem.tokenizeAny(u8, cls, " \t\r\n\x0c");
            while (prev_it.next()) |prev| {
                if (prev.ptr == tok.ptr) break;
                if (std.mem.eql(u8, prev, tok)) {
                    dup = true;
                    break;
                }
            }
            if (!dup) {
                if (cur_idx == index) return tok;
                cur_idx += 1;
            }
        }
        return null;
    }

    pub fn classListAdd(self: *Dom, id: NodeId, class_name: []const u8) DomError!bool {
        try validateClassToken(class_name);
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
        try validateClassToken(class_name);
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
        return self.classListToggleForce(id, class_name, null);
    }

    pub fn classListToggleForce(self: *Dom, id: NodeId, class_name: []const u8, force: ?bool) DomError!bool {
        try validateClassToken(class_name);
        const present = self.classListContains(id, class_name);
        if (force) |f| {
            if (f) {
                if (!present) _ = try self.classListAdd(id, class_name);
                return true;
            } else {
                if (present) _ = try self.classListRemove(id, class_name);
                return false;
            }
        }
        if (present) {
            _ = try self.classListRemove(id, class_name);
            return false;
        }
        _ = try self.classListAdd(id, class_name);
        return true;
    }

    pub fn classListReplace(self: *Dom, id: NodeId, old_token: []const u8, new_token: []const u8) DomError!bool {
        try validateClassToken(old_token);
        try validateClassToken(new_token);
        const cur = self.getAttribute(id, "class") orelse return false;

        var tokens: std.ArrayList([]const u8) = .empty;
        defer tokens.deinit(self.allocator);

        var found = false;
        var it = std.mem.tokenizeAny(u8, cur, " \t\n\r\x0c");
        while (it.next()) |tok| {
            if (std.mem.eql(u8, tok, old_token)) {
                found = true;
                var already = false;
                for (tokens.items) |ex| {
                    if (std.mem.eql(u8, ex, new_token)) {
                        already = true;
                        break;
                    }
                }
                if (!already) try tokens.append(self.allocator, new_token);
            } else {
                var already = false;
                for (tokens.items) |ex| {
                    if (std.mem.eql(u8, ex, tok)) {
                        already = true;
                        break;
                    }
                }
                if (!already) try tokens.append(self.allocator, tok);
            }
        }
        if (!found) return false;

        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(self.allocator);
        for (tokens.items, 0..) |tok, idx| {
            if (idx > 0) try out.append(self.allocator, ' ');
            try out.appendSlice(self.allocator, tok);
        }
        try self.setAttribute(id, "class", out.items);
        return true;
    }

    pub fn getTextContent(self: *const Dom, allocator: std.mem.Allocator, id: NodeId) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);
        try self.collectText(id, allocator, &out, 0);
        return out.toOwnedSlice(allocator);
    }

    /// The text directly in an element, which is what a `<style>` holds.
    pub fn getChildText(self: *const Dom, allocator: std.mem.Allocator, id: NodeId) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);
        var child = if (self.get(id)) |n| n.first_child else none;
        while (self.get(child)) |c| : (child = c.next_sibling) {
            if (c.kind == .text) try out.appendSlice(allocator, c.text);
        }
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
        if (n.kind == .text or n.kind == .comment) {
            const dup: []u8 = if (text.len > 0) try self.allocator.dupe(u8, text) else &.{};
            const nm = self.getMut(id).?;
            const old_text = nm.text;
            nm.text = dup;
            defer if (old_text.len > 0) self.allocator.free(old_text);
            self.markDirty();
            self.noteStyleChange(nm.parent);
            try self.notifyCharacterData(id, old_text);
            return;
        }

        // As in Chrome, giving an element the text that it has changes nothing while nobody observes.
        if (self.observers.items.len == 0) if (self.get(n.first_child)) |only| {
            if (only.kind == .text and only.next_sibling == none and text.len > 0 and std.mem.eql(u8, only.text, text)) return;
        };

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
            self.noteStyleChange(id);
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
        if (self.observers.items.len > 0) {
            try self.collectDirectChildren(id, &removed_list);
        }
        var added_list = try self.importChildren(&parsed, src_container, id);
        defer added_list.deinit(self.allocator);

        self.removeAllChildren(id);
        for (added_list.items, 0..) |added, i| {
            const node = self.getMut(added).?;
            node.parent = id;
            node.prev_sibling = if (i == 0) none else added_list.items[i - 1];
            node.next_sibling = if (i + 1 < added_list.items.len) added_list.items[i + 1] else none;
        }
        if (added_list.items.len > 0) {
            const parent = self.getMut(id).?;
            parent.first_child = added_list.items[0];
            parent.last_child = added_list.items[added_list.items.len - 1];
        }
        self.revalidateFocus();
        self.markDirty();
        self.noteStyleChange(id);
        for (added_list.items) |added| self.noteInsertedStyles(added);
        // One record for the whole replacement.
        if (removed_list.items.len > 0 or added_list.items.len > 0) {
            try self.notifyChildList(id, added_list.items, removed_list.items, none, none);
        }
    }

    /// Copies the children of `src_parent` into nodes without a parent that fit under `dest_parent`.
    /// The document keeps none of them if that fails.
    fn importChildren(self: *Dom, parsed: *const html_v2.Document, src_parent: html_v2.tree.NodeId, dest_parent: NodeId) !std.ArrayList(NodeId) {
        const saved_len = self.nodes.items.len;
        errdefer self.rollbackNodes(saved_len);
        var imported: std.ArrayList(NodeId) = .empty;
        errdefer imported.deinit(self.allocator);
        var child = parsed.get(src_parent).first_child;
        while (child != html_v2.tree.none) : (child = parsed.get(child).next_sibling) {
            const id = try self.importSubtreeDetached(parsed, child, 0);
            try self.validateInsertChildDepth(dest_parent, id);
            try imported.append(self.allocator, id);
        }
        return imported;
    }

    fn importSubtreeDetached(self: *Dom, parsed: *const html_v2.Document, src_id: html_v2.tree.NodeId, depth: usize) !NodeId {
        if (depth > self.limits.max_depth) return error.HierarchyRequestError;
        const src = parsed.get(src_id);

        var n = Node{
            .kind = switch (src.kind) {
                .document, .document_fragment, .shadow_root => .document,
                .doctype => .doctype,
                .element => .element,
                .text => .text,
                .comment => .comment,
            },
            .is_document_fragment = src.kind == .document_fragment,
            .is_shadow_root = src.kind == .shadow_root,
            .shadow_mode = mapHtmlShadowMode(src.shadow_mode),
            .shadow_delegates_focus = src.shadow_delegates_focus,
            .shadow_clonable = src.shadow_clonable,
            .shadow_serializable = src.shadow_serializable,
        };
        var transferred = false;
        errdefer if (!transferred) n.deinit(self.allocator);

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
        transferred = true;

        if (src.kind == .element and src.shadow_root != html_v2.tree.none) {
            const sr_new = try self.importSubtreeDetached(parsed, src.shadow_root, depth + 1);
            self.getMut(new_id).?.shadow_root = sr_new;
            self.getMut(sr_new).?.shadow_host = new_id;
        }

        var child = src.first_child;
        while (child != html_v2.tree.none) {
            const c_new = try self.importSubtreeDetached(parsed, child, depth + 1);
            const p_mut = self.getMut(new_id).?;
            const last = p_mut.last_child;
            if (last != none) {
                self.getMut(last).?.next_sibling = c_new;
            } else {
                p_mut.first_child = c_new;
            }
            p_mut.last_child = c_new;
            const c_mut = self.getMut(c_new).?;
            c_mut.parent = new_id;
            c_mut.prev_sibling = last;
            c_mut.next_sibling = none;

            child = parsed.get(child).next_sibling;
        }
        return new_id;
    }

    pub fn getElementById(self: *const Dom, id_str: []const u8) ?NodeId {
        return self.getElementByIdIn(self.root, id_str);
    }

    pub fn getElementByIdIn(self: *const Dom, scope_id: NodeId, id_str: []const u8) ?NodeId {
        if (id_str.len == 0 or scope_id == none) return null;
        return self.findByIdRec(scope_id, id_str, 0);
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

    fn parseSelectorList(
        self: *const Dom,
        aa: std.mem.Allocator,
        selector_list: []const u8,
    ) ![]css_v2.ComplexSelector {
        const trimmed_all = std.mem.trim(u8, selector_list, " \t\n\r\x0c");
        if (trimmed_all.len == 0) return error.InvalidSelector;

        var selectors: std.ArrayList(css_v2.ComplexSelector) = .empty;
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
                const parsed = try css_v2.selector.parseSelector(aa, seg, self.limits.max_not_depth);
                try selectors.append(aa, parsed);
                start = idx + 1;
            }
        }
        if (quote != 0 or paren_depth != 0 or bracket_depth != 0 or escaped) {
            return error.InvalidSelector;
        }
        const last_seg = std.mem.trim(u8, selector_list[start..], " \t\n\r\x0c");
        if (last_seg.len == 0) return error.InvalidSelector;
        const last_parsed = try css_v2.selector.parseSelector(aa, last_seg, self.limits.max_not_depth);
        try selectors.append(aa, last_parsed);
        return selectors.toOwnedSlice(aa);
    }

    const SelectorSnapshot = struct {
        elem_node_ids: []NodeId,
        node_to_elem: []?usize,
        css_elems: []css_v2.Element,
    };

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

    fn buildSelectorSnapshot(
        self: *const Dom,
        aa: std.mem.Allocator,
        tree_root: NodeId,
    ) !SelectorSnapshot {
        var elem_node_ids: std.ArrayList(NodeId) = .empty;
        const node_to_elem = try aa.alloc(?usize, self.nodes.items.len);
        @memset(node_to_elem, null);

        if (tree_root != none) {
            try self.collectLiveElements(tree_root, aa, &elem_node_ids, node_to_elem, 0);
        }

        const css_elems = try aa.alloc(css_v2.Element, elem_node_ids.items.len);
        for (elem_node_ids.items, 0..) |nid, eidx| {
            const node = &self.nodes.items[nid];

            const attrs = try aa.alloc(css_v2.Attribute, node.attrs.items.len);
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

        const selectors = try self.parseSelectorList(aa, selector_list);
        const tree_root = self.rootOfTree(element_id);
        const snap = try self.buildSelectorSnapshot(aa, tree_root);
        const eidx = snap.node_to_elem[element_id] orelse return false;

        for (selectors) |sel| {
            if (css_v2.selector.matches(sel, snap.css_elems, eidx)) {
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

        const selectors = try self.parseSelectorList(aa, selector_list);
        const tree_root = self.rootOfTree(element_id);
        const snap = try self.buildSelectorSnapshot(aa, tree_root);

        var cur: NodeId = element_id;
        var steps: usize = 0;
        while (cur != none and steps <= self.limits.max_depth) : (steps += 1) {
            const cn = self.get(cur) orelse break;
            if (cn.kind == .element) {
                if (snap.node_to_elem[cur]) |eidx| {
                    for (selectors) |sel| {
                        if (css_v2.selector.matches(sel, snap.css_elems, eidx)) {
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
            _ = try self.parseSelectorList(arena.allocator(), selector_list);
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

        const selectors = try self.parseSelectorList(aa, selector_list);
        const tree_root = self.rootOfTree(scope_id);
        const snap = try self.buildSelectorSnapshot(aa, tree_root);

        // Collect candidate descendant element IDs inside scope_id (excluding scope_id itself).
        var candidates: std.ArrayList(NodeId) = .empty;
        var child = scope_node.first_child;
        while (child != none) {
            try self.collectSubtreeElementIds(child, aa, &candidates, 0);
            child = self.nodes.items[child].next_sibling;
        }

        var results: std.ArrayList(NodeId) = .empty;
        errdefer results.deinit(allocator);

        for (candidates.items) |nid| {
            if (results.items.len >= self.limits.max_selector_results) break;
            const eidx = snap.node_to_elem[nid] orelse continue;
            for (selectors) |sel| {
                if (css_v2.selector.matches(sel, snap.css_elems, eidx)) {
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
            try self.collectSubtreeElementIds(child, aa, out_ids, depth + 1);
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
