//! Selection API: what is selected in the document of a window. That is one range or none, and which
//! end of it is the anchor.
//!
//! A range is in one tree. When script selects from one tree into the shadow tree of a node in it, the
//! range goes to the last of the two points, and `composed` has both.

const std = @import("std");
const dom = @import("dom.zig");
const mutation_notify = @import("mutation_notify.zig");
const node_mod = @import("node.zig");
const range_mod = @import("range.zig");
const shadow = @import("shadow.zig");
const text_edit = @import("text_edit.zig");
const NodeTable = @import("node_table.zig").NodeTable;

const Allocator = std.mem.Allocator;
const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const Order = std.math.Order;
const Place = range_mod.Place;
const Range = range_mod.Range;
const RangeError = range_mod.RangeError;
const none = node_mod.none;

pub const Direction = enum { none, forward, backward };

pub const Selection = struct {
    range: ?*Range = null,
    is_backward: bool = false,
    /// From a point in one tree to a point in another, as long as these are selected.
    composed: ?*Range = null,
    /// Whether `range` is in a shadow tree.
    is_in_shadow: bool = false,
    /// The children before the ends of `range` that are points between children, once a change there had
    /// to be told from one behind them. Right only while `knows_earlier`.
    earlier: std.AutoHashMapUnmanaged(NodeId, void) = .empty,
    knows_earlier: bool = false,
    /// In `Ranges.selected`.
    next: ?*Dom = null,
    is_listed: bool = false,

    pub fn direction(self: *const Selection) Direction {
        if (self.range == null) return .none;
        return if (self.is_backward) .backward else .forward;
    }

    pub fn anchor(self: *Selection) ?*Place {
        const range = self.range orelse return null;
        return if (self.is_backward) &range.end.place else &range.start.place;
    }

    pub fn focus(self: *Selection) ?*Place {
        const range = self.range orelse return null;
        return if (self.is_backward) &range.start.place else &range.end.place;
    }

    pub fn isCollapsed(self: *const Selection) bool {
        return if (self.range) |range| range.collapsed() else true;
    }

    /// Lets go of everything without an event.
    pub fn drop(self: *Selection, doc: *Dom) void {
        self.dropRange();
        self.dropComposed();
        self.earlier.clearAndFree(doc.allocator);
        if (!self.is_listed) return;
        self.is_listed = false;
        var link = &doc.nodes.ranges.selected;
        while (link.*) |other| : (link = &other.selection.next) if (other == doc) {
            link.* = self.next;
            break;
        };
        self.next = null;
    }

    fn dropRange(self: *Selection) void {
        const range = self.range orelse return;
        self.range = null;
        self.is_in_shadow = false;
        self.knows_earlier = false;
        range.selection = null;
        range.release();
    }

    pub fn dropComposed(self: *Selection) void {
        const composed = self.composed orelse return;
        self.composed = null;
        composed.release();
    }

    /// Takes `range`, whose start is in the document.
    fn take(self: *Selection, doc: *Dom, range: *Range, is_backward: bool) void {
        const own = range.keep();
        const is_same = if (self.range) |old| old.start.place.eql(own.start.place) and old.end.place.eql(own.end.place) and self.is_backward == is_backward else false;
        self.dropRange();
        self.range = own;
        self.is_backward = is_backward;
        self.is_in_shadow = doc.rootOfTree(own.startContainer()) != doc.root;
        own.selection = doc;
        self.list(doc);
        leaveField(doc);
        if (!is_same) announce(doc);
    }

    fn list(self: *Selection, doc: *Dom) void {
        if (self.is_listed) return;
        self.is_listed = true;
        self.next = doc.nodes.ranges.selected;
        doc.nodes.ranges.selected = doc;
    }

    fn compose(self: *Selection, doc: *Dom, start: Place, end: Place) Allocator.Error!void {
        if (self.composed == null) self.composed = try Range.create(doc, start.container);
        self.composed.?.set(start, end);
        self.list(doc);
    }

    /// Whether an end of the range is a point of `parent` behind `child`, one of its children.
    fn isBehind(self: *Selection, doc: *Dom, parent: NodeId, child: NodeId) Allocator.Error!bool {
        const range = self.range orelse return false;
        var is_near = false;
        for ([_]Place{ range.start.place, range.end.place }) |place| {
            if (place.container != parent or place.before == none) continue;
            if (place.before == child) return true;
            is_near = true;
        }
        if (!is_near) return false;
        if (!self.knows_earlier) try self.learnEarlier(doc, range);
        return self.earlier.contains(child);
    }

    fn learnEarlier(self: *Selection, doc: *Dom, range: *const Range) Allocator.Error!void {
        self.earlier.clearRetainingCapacity();
        for ([_]NodeId{ range.start.place.before, range.end.place.before }) |before| {
            var cur = before;
            while (cur != none) : (cur = doc.nodes.at(cur).prev_sibling) {
                doc.nodes.observer_steps +|= 1;
                if ((try self.earlier.getOrPut(doc.allocator, cur)).found_existing) break;
            }
        }
        self.knows_earlier = true;
    }

    /// To be called before the start of the range is set, into another tree if `crosses`.
    pub fn noteStart(self: *Selection, doc: *Dom, place: Place, crosses: bool) void {
        if (self.composed == null and !crosses) return;
        if (!doc.isConnected(place.container)) return self.dropComposed();
        const end = (self.composed orelse self.range.?).end.place;
        self.compose(doc, place, if (composedOrder(doc.nodes, place, end) == .gt) place else end) catch |err| mutation_notify.noteLateError(doc, err);
    }

    pub fn noteEnd(self: *Selection, doc: *Dom, place: Place, crosses: bool) void {
        if (self.composed == null and !crosses) return;
        if (!doc.isConnected(place.container)) return self.dropComposed();
        const start = (self.composed orelse self.range.?).start.place;
        self.compose(doc, if (composedOrder(doc.nodes, place, start) == .lt) place else start, place) catch |err| mutation_notify.noteLateError(doc, err);
    }
};

/// What is selected in the document is in no text field then.
fn leaveField(doc: *Dom) void {
    text_edit.left(doc, .none) catch |err| mutation_notify.noteLateError(doc, err);
}

/// Has `selectionchange` fired later, once for all changes until then.
fn announce(doc: *Dom) void {
    text_edit.announce(doc, doc.root, .selection_change, .none) catch |err| mutation_notify.noteLateError(doc, err);
    doc.text_state_generation +%= 1;
}

/// To be called after the range of the selection moved. That can free the range.
pub fn noteMove(doc: *Dom) void {
    const self = &doc.selection;
    self.knows_earlier = false;
    const start = self.range.?.startContainer();
    if (doc.isConnected(start)) self.is_in_shadow = doc.rootOfTree(start) != doc.root else self.drop(doc);
    announce(doc);
}

/// To be called after `added` were put into `parent` before `next`. Points behind them have another
/// offset then.
pub fn noteAdded(nodes: *NodeTable, parent: NodeId, added: []const NodeId, next: NodeId) void {
    var cur = nodes.ranges.selected;
    while (cur) |doc| : (cur = doc.selection.next) {
        if (!isBehind(doc, parent, next)) continue;
        const self = &doc.selection;
        // Without room for them it is found out again when it is needed.
        if (self.knows_earlier) for (added) |id| self.earlier.put(doc.allocator, id, {}) catch {
            self.knows_earlier = false;
            break;
        };
        announce(doc);
    }
}

/// To be called before `child` goes from `parent` and before the points right behind it move.
pub fn noteTaken(nodes: *NodeTable, parent: NodeId, child: NodeId) void {
    var cur = nodes.ranges.selected;
    while (cur) |doc| : (cur = doc.selection.next) {
        if (!isBehind(doc, parent, child)) continue;
        _ = doc.selection.earlier.remove(child);
        announce(doc);
    }
}

fn isBehind(doc: *Dom, parent: NodeId, child: NodeId) bool {
    return doc.selection.isBehind(doc, parent, child) catch |err| {
        mutation_notify.noteLateError(doc, err);
        return false;
    };
}

/// To be called before `child` goes, which has something below it or a shadow tree. What is selected in
/// the shadow trees there is not in the document any more.
pub fn noteRemoval(nodes: *NodeTable, child: NodeId, place: Place) void {
    var cur = nodes.ranges.selected;
    while (cur) |doc| {
        const self = &doc.selection;
        cur = self.next;
        if (self.composed) |composed| {
            const start = composed.start.place;
            const end = composed.end.place;
            composed.set(if (isBelow(nodes, child, start.container)) place else start, if (isBelow(nodes, child, end.container)) place else end);
        }
        if (!self.is_in_shadow or !isBelow(nodes, child, self.range.?.startContainer())) continue;
        if (self.composed == null) self.compose(doc, place, place) catch |err| mutation_notify.noteLateError(doc, err);
        self.dropRange();
        announce(doc);
    }
}

fn above(nodes: *const NodeTable, id: NodeId) NodeId {
    const n = nodes.at(id);
    return if (n.parent != none) n.parent else if (n.isShadowRoot()) n.shadow_host else none;
}

/// Whether `id` is `top` or below it, through shadow trees too.
fn isBelow(nodes: *const NodeTable, top: NodeId, id: NodeId) bool {
    var cur = id;
    while (cur != none) : (cur = above(nodes, cur)) if (cur == top) return true;
    return false;
}

/// The order of two points of one document, where a shadow tree is before the children of its host.
fn composedOrder(nodes: *NodeTable, a: Place, b: Place) Order {
    if (range_mod.order(nodes, a, b)) |known| return known;
    var depth = [2]usize{ 0, 0 };
    var cur = [2]NodeId{ a.container, b.container };
    var last = [2]NodeId{ none, none };
    for (cur, &depth) |id, *own| {
        var up = above(nodes, id);
        while (up != none) : (up = above(nodes, up)) own.* += 1;
    }
    while (cur[0] != cur[1]) {
        const deeper = depth[0] >= depth[1];
        const both = depth[0] == depth[1];
        inline for (0..2) |i| if (both or deeper == (i == 0)) {
            last[i] = cur[i];
            cur[i] = above(nodes, cur[i]);
            depth[i] -|= 1;
        };
        if (cur[0] == none or cur[1] == none) return .eq;
    }
    if (last[0] == none) return inHost(nodes, a, last[1]);
    if (last[1] == none) return inHost(nodes, b, last[0]).invert();
    if (nodes.at(last[0]).isShadowRoot()) return .lt;
    if (nodes.at(last[1]).isShadowRoot()) return .gt;
    return range_mod.order(nodes, .after(nodes, last[0]), .after(nodes, last[1])).?;
}

/// The order of a point and of what is in `child`, a child or the shadow root of its container.
fn inHost(nodes: *NodeTable, place: Place, child: NodeId) Order {
    if (place.before == none) return .lt;
    if (nodes.at(child).isShadowRoot()) return .gt;
    return if (range_mod.order(nodes, place, .after(nodes, child)).? == .lt) .lt else .gt;
}

/// `addRange`. Does nothing if something is selected already or the range is elsewhere.
pub fn addRange(doc: *Dom, range: *Range) void {
    if (doc.selection.range != null or !doc.isConnected(range.startContainer())) return;
    doc.selection.dropComposed();
    doc.selection.take(doc, range, false);
}

pub fn removeAllRanges(doc: *Dom) void {
    const had = doc.selection.range != null;
    doc.selection.drop(doc);
    leaveField(doc);
    if (had) announce(doc);
}

/// Selects between two points of the document.
fn select(doc: *Dom, anchor: Place, focus: Place) Allocator.Error!void {
    if (doc.is_closed) return;
    const range = try Range.create(doc, focus.container);
    defer range.release();
    doc.selection.dropComposed();
    const in_one = range_mod.order(doc.nodes, anchor, focus);
    const way = in_one orelse composedOrder(doc.nodes, anchor, focus);
    const start, const end = if (way == .gt) .{ focus, anchor } else .{ anchor, focus };
    if (in_one == null) {
        range.set(end, end);
        try doc.selection.compose(doc, start, end);
    } else range.set(start, end);
    doc.selection.take(doc, range, way == .gt);
}

pub fn collapse(doc: *Dom, id: NodeId, offset: u32) RangeError!void {
    const place = try range_mod.findPlace(doc.nodes, id, offset, &.{});
    if (doc.isConnected(id)) try select(doc, place, place);
}

fn collapseTo(doc: *Dom, which: enum { start, end }) RangeError!void {
    const range = doc.selection.range orelse return error.InvalidStateError;
    const place = if (which == .start) range.start.place else range.end.place;
    try select(doc, place, place);
}

pub fn collapseToStart(doc: *Dom) RangeError!void {
    return collapseTo(doc, .start);
}

pub fn collapseToEnd(doc: *Dom) RangeError!void {
    return collapseTo(doc, .end);
}

pub fn extend(doc: *Dom, id: NodeId, offset: u32) RangeError!void {
    if (!doc.isConnected(id)) return;
    const self = &doc.selection;
    const focus = self.focus() orelse return error.InvalidStateError;
    var anchor = self.anchor().?.*;
    if (self.composed) |composed| anchor = if (self.is_backward) composed.end.place else composed.start.place;
    try select(doc, anchor, try range_mod.findPlace(doc.nodes, id, offset, &.{focus}));
}

pub fn setBaseAndExtent(doc: *Dom, anchor: NodeId, anchor_offset: u32, focus: NodeId, focus_offset: u32) RangeError!void {
    const from = try range_mod.findPlace(doc.nodes, anchor, anchor_offset, &.{});
    const to = try range_mod.findPlace(doc.nodes, focus, focus_offset, &.{&from});
    if (doc.isConnected(anchor) and doc.isConnected(focus)) try select(doc, from, to);
}

pub fn selectAllChildren(doc: *Dom, id: NodeId) RangeError!void {
    const n = doc.get(id) orelse return error.InvalidNode;
    if (n.kind == .doctype) return error.InvalidNodeTypeError;
    if (doc.isConnected(id)) try select(doc, .startOf(id), .{ .container = id, .before = n.last_child });
}

/// Whether a node of the document is selected, wholly or also in part.
pub fn containsNode(doc: *Dom, id: NodeId, in_part: bool) bool {
    const range = doc.selection.range orelse return false;
    if (!isShown(doc, id)) return false;
    const first: Place = .startOf(id);
    const last: Place = .endOf(doc.nodes, id);
    const from, const to = if (in_part) .{ last, first } else .{ first, last };
    const after_start = range_mod.order(doc.nodes, range.start.place, from) orelse return false;
    return after_start != .gt and range_mod.order(doc.nodes, range.end.place, to).? != .lt;
}

/// Whether `id` is in the document itself, and not in a child of a shadow host that no slot shows.
fn isShown(doc: *const Dom, id: NodeId) bool {
    if (doc.get(id) == null) return false;
    var cur = id;
    while (doc.nodes.at(cur).parent != none) : (cur = doc.nodes.at(cur).parent) {
        if (doc.nodes.at(doc.nodes.at(cur).parent).shadow_root != none and shadow.assignedSlot(doc, cur, false) == null) return false;
    }
    return cur == doc.root;
}

/// What is selected as far as a page may see it that has only these shadow `roots`: two points, each in
/// the document or under one of them.
pub fn composedPlaces(doc: *Dom, roots: []const NodeId) ?[2]Place {
    const range = doc.selection.composed orelse doc.selection.range orelse return null;
    return .{ rescope(doc, range.start.place, roots, .start), rescope(doc, range.end.place, roots, .end) };
}

fn rescope(doc: *Dom, place: Place, roots: []const NodeId, side: enum { start, end }) Place {
    const nodes = doc.nodes;
    var own = place;
    while (true) {
        const root = doc.rootOfTree(own.container);
        if (!nodes.at(root).isShadowRoot()) return own;
        for (roots) |known| if (isBelow(nodes, root, known)) return own;
        const host = nodes.at(root).shadow_host;
        own = if (side == .start) .beforeChild(nodes, host) else .after(nodes, host);
    }
}
