//! DOM, "Ranges": two points in a tree that stay where they are while the tree changes around them.
//!
//! - A point between children is the child before it. So nothing is counted to find its place, and what
//!   is inserted elsewhere does not move it. Its offset is counted when somebody asks.
//! - `Ranges` finds the points that a change moves by the node that each hangs on. A change costs one
//!   look while there are no ranges, and else the points that it moves, however many others there are.
//! - The points in a subtree that goes are found from the shorter side: its nodes or all ranges.

const std = @import("std");
const documents = @import("documents.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const selection_mod = @import("selection.zig");
const text_units = @import("text_units.zig");
const NodeTable = @import("node_table.zig").NodeTable;

const Allocator = std.mem.Allocator;
const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const Order = std.math.Order;
const none = node_mod.none;

pub const RangeError = node_mod.DomError || error{
    InvalidNodeTypeError,
    IndexSizeError,
    WrongDocumentError,
    InvalidStateError,
};

/// Which points `Range.compareBoundaryPoints` compares: the first is of the other range.
pub const BoundaryCompare = enum(u16) {
    start_to_start = 0,
    start_to_end = 1,
    end_to_end = 2,
    end_to_start = 3,
};

/// A point in a tree.
pub const Place = struct {
    container: NodeId,
    /// The child before it. `none` at the start, and in a node that holds text.
    before: NodeId = none,
    /// In a text the UTF-16 units before it, else the children, if they were counted since the last change.
    offset: u32 = 0,
    counted_at: u64 = 0,

    /// The point after `child`, which has a parent.
    pub fn after(nodes: *const NodeTable, child: NodeId) Place {
        return .{ .container = nodes.at(child).parent, .before = child };
    }

    pub fn beforeChild(nodes: *const NodeTable, child: NodeId) Place {
        const n = nodes.at(child);
        return .{ .container = n.parent, .before = n.prev_sibling };
    }

    pub fn startOf(container: NodeId) Place {
        return .{ .container = container };
    }

    pub fn endOf(nodes: *const NodeTable, container: NodeId) Place {
        const n = nodes.at(container);
        if (n.isCharacterData()) return .{ .container = container, .offset = @intCast(text_units.utf16Length(n.text)) };
        return .{ .container = container, .before = n.last_child };
    }

    pub fn eql(a: Place, b: Place) bool {
        return a.container == b.container and a.before == b.before and (a.before != none or a.offset == b.offset);
    }

    /// The child behind it, or `none`.
    pub fn childAfter(self: Place, nodes: *const NodeTable) NodeId {
        return if (self.before == none) nodes.at(self.container).first_child else nodes.at(self.before).next_sibling;
    }

    /// The node that `Ranges` finds it by.
    fn key(self: Place) NodeId {
        return if (self.before == none) self.container else self.before;
    }
};

const Boundary = struct {
    place: Place,
    is_end: bool,
    /// The others in its bucket, and what points to it there.
    next: ?*Boundary = null,
    link: ?*?*Boundary = null,

    fn range(self: *Boundary) *Range {
        return if (self.is_end) @fieldParentPtr("end", self) else @fieldParentPtr("start", self);
    }

    fn insert(self: *Boundary, ranges: *Ranges) void {
        const bucket = ranges.bucketOf(self.place.key());
        self.next = bucket.first;
        if (self.next) |next| next.link = &self.next;
        self.link = &bucket.first;
        bucket.first = self;
    }

    fn remove(self: *Boundary) void {
        self.link.?.* = self.next;
        if (self.next) |next| next.link = self.link;
    }

    fn put(self: *Boundary, ranges: *Ranges, place: Place) void {
        const is_same_key = self.place.key() == place.key();
        if (!is_same_key) self.remove();
        self.place = place;
        if (!is_same_key) self.insert(ranges);
    }

    /// Puts it where a change of the tree moves it.
    fn follow(self: *Boundary, ranges: *Ranges, place: Place) void {
        self.put(ranges, place);
        if (self.range().selection) |doc| selection_mod.noteMove(doc);
    }
};

/// All ranges over the nodes of a table.
pub const Ranges = struct {
    count: usize = 0,
    first: ?*Range = null,
    /// A power of two of them, and at least one for each point.
    buckets: []Bucket = &.{},
    shift: u5 = 0,
    /// Goes up with each change that can make counted offsets wrong.
    clock: u64 = 1,
    /// The documents whose selection is not empty.
    selected: ?*Dom = null,
    /// Goes up with each point that a search looks at.
    looks: usize = 0,

    const Bucket = struct {
        first: ?*Boundary = null,
        /// `clock` at the last change that moved children of a parent in this bucket.
        changed_at: u64 = 1,
    };

    pub fn deinit(self: *Ranges, allocator: Allocator) void {
        var cur = self.first;
        while (cur) |range| : (cur = range.next) range.nodes = null;
        allocator.free(self.buckets);
    }

    fn bucketOf(self: *const Ranges, id: NodeId) *Bucket {
        return &self.buckets[(id *% 0x9e37_79b1) >> self.shift];
    }

    fn makeRoom(self: *Ranges, allocator: Allocator) Allocator.Error!void {
        if (2 * (self.count + 1) <= self.buckets.len) return;
        const buckets = try allocator.alloc(Bucket, @max(16, 2 * self.buckets.len));
        self.clock += 1;
        @memset(buckets, .{ .changed_at = self.clock });
        allocator.free(self.buckets);
        self.buckets = buckets;
        self.shift = @intCast(32 - @ctz(buckets.len));
        var cur = self.first;
        while (cur) |range| : (cur = range.next) {
            range.start.insert(self);
            range.end.insert(self);
        }
    }

    fn noteOffsets(self: *Ranges, parent: NodeId) void {
        self.clock += 1;
        self.bucketOf(parent).changed_at = self.clock;
    }

    fn isCounted(self: *const Ranges, place: Place) bool {
        if (place.before == none) return true;
        // Without a range there is nobody for whom changes are noted.
        if (self.count == 0) return false;
        return place.counted_at >= self.bucketOf(place.container).changed_at;
    }

    /// Walks over the points that hang on one node. They may move on the way.
    const At = struct {
        ranges: *Ranges,
        id: NodeId,
        due: ?*Boundary,

        fn next(self: *At) ?*Boundary {
            while (self.due) |boundary| {
                self.ranges.looks +%= 1;
                self.due = boundary.next;
                if (boundary.place.key() == self.id) return boundary;
            }
            return null;
        }
    };

    fn at(self: *Ranges, id: NodeId) At {
        return .{ .ranges = self, .id = id, .due = self.bucketOf(id).first };
    }

    fn hasAt(self: *Ranges, id: NodeId) bool {
        var found = self.at(id);
        return found.next() != null;
    }
};

/// To be called after `added` were put into `parent` before `next`, or at its end.
pub fn noteInsertion(nodes: *NodeTable, parent: NodeId, added: []const NodeId, next: NodeId) void {
    if (nodes.ranges.count == 0 or next == none) return;
    nodes.ranges.noteOffsets(parent);
    selection_mod.noteAdded(nodes, parent, added, next);
}

/// To be called before `child` is taken out from under `parent`.
pub fn noteRemoval(nodes: *NodeTable, parent: NodeId, child: NodeId) void {
    const ranges = &nodes.ranges;
    if (ranges.count == 0) return;
    const n = nodes.at(child);
    const place: Place = .{ .container = parent, .before = n.prev_sibling };
    if (n.shadow_root != none or n.first_child != none) selection_mod.noteRemoval(nodes, child, place);
    selection_mod.noteTaken(nodes, parent, child);

    var around = ranges.at(child);
    while (around.next()) |boundary| {
        const is_behind = boundary.place.before == child;
        var new = place;
        if (is_behind and ranges.isCounted(boundary.place)) {
            new.offset = boundary.place.offset - 1;
            new.counted_at = ranges.clock + 1;
        }
        if (new.before == none) new = .startOf(parent);
        // Of those behind it, `noteTaken` told the selection.
        if (is_behind) boundary.put(ranges, new) else boundary.follow(ranges, new);
    }
    if (n.next_sibling != none) ranges.noteOffsets(parent) else ranges.clock += 1;
    if (n.first_child != none) leaveSubtree(nodes, child, if (place.before == none) .startOf(parent) else place);
}

/// Moves the points below `top` to `place`.
fn leaveSubtree(nodes: *NodeTable, top: NodeId, place: Place) void {
    const ranges = &nodes.ranges;
    var steps: usize = 0;
    defer nodes.observer_steps +|= steps;
    const few = 8 * ranges.count + 16;
    var cur = nodes.at(top).first_child;
    while (cur != none) : (steps += 1) {
        if (steps == few) break;
        var points = ranges.at(cur);
        while (points.next()) |boundary| boundary.follow(ranges, place);
        cur = nextInTree(nodes, top, cur);
    } else return;

    var each = ranges.first;
    while (each) |range| : (each = range.next) for ([_]*Boundary{ &range.start, &range.end }) |boundary| {
        var above = boundary.place.container;
        while (above != none and above != top) : (steps += 1) above = nodes.at(above).parent;
        if (above == top) boundary.follow(ranges, place);
    };
}

/// To be called when `count` units from `offset` on in the text of `node` became `added` ones.
pub fn noteText(nodes: *NodeTable, node: NodeId, offset: usize, count: usize, added: usize) void {
    var points = nodes.ranges.at(node);
    while (points.next()) |boundary| {
        if (boundary.place.container != node or boundary.place.offset <= offset) continue;
        var new = boundary.place;
        new.offset = @intCast(if (new.offset <= offset + count) offset else new.offset + added - count);
        if (new.offset != boundary.place.offset) boundary.follow(&nodes.ranges, new);
    }
}

/// Whether a change of the text of `node` has to be told to `noteText`.
pub fn hasPointsAt(nodes: *NodeTable, node: NodeId) bool {
    return nodes.ranges.count > 0 and nodes.ranges.hasAt(node);
}

/// To be called when the text of `node` from `offset` on is also in `rest`, which was put behind it.
pub fn noteSplit(nodes: *NodeTable, node: NodeId, offset: usize, rest: NodeId) void {
    if (nodes.ranges.count == 0) return;
    var points = nodes.ranges.at(node);
    while (points.next()) |boundary| {
        if (boundary.place.before == node) {
            boundary.follow(&nodes.ranges, .{ .container = boundary.place.container, .before = rest });
        } else if (boundary.place.offset > offset) {
            boundary.follow(&nodes.ranges, .{ .container = rest, .offset = boundary.place.offset - @as(u32, @intCast(offset)) });
        }
    }
}

/// To be called before the `count` texts behind `node` go, which are now also in its own from `offset`
/// on. Each point moves once, however many texts there are.
pub fn noteJoin(nodes: *NodeTable, node: NodeId, offset: usize, count: usize) void {
    const ranges = &nodes.ranges;
    if (ranges.count == 0) return;
    var text = node;
    var from: u32 = 0;
    for (0..count + 1) |i| {
        const n = nodes.at(text);
        const end: u32 = if (i == 0) @intCast(offset) else from + @as(u32, @intCast(text_units.utf16Length(n.text)));
        var points = ranges.at(text);
        while (points.next()) |boundary| {
            if (boundary.place.before == none) {
                if (i > 0) boundary.follow(ranges, .{ .container = node, .offset = from + boundary.place.offset });
            } else if (i < count) boundary.follow(ranges, .{ .container = node, .offset = end });
        }
        from = end;
        text = n.next_sibling;
    }
}

/// The node after `cur` in the tree below `top`, or `none`.
fn nextInTree(nodes: *const NodeTable, top: NodeId, cur: NodeId) NodeId {
    const n = nodes.at(cur);
    return if (n.first_child != none) n.first_child else nextBehind(nodes, top, cur);
}

/// The first node after everything in `cur`, or `none`.
fn nextBehind(nodes: *const NodeTable, top: NodeId, cur: NodeId) NodeId {
    var node = cur;
    while (node != top and node != none) {
        const n = nodes.at(node);
        if (n.next_sibling != none) return n.next_sibling;
        node = n.parent;
    }
    return none;
}

fn siblingOrder(nodes: *NodeTable, a: NodeId, b: NodeId) Order {
    if (a == b) return .eq;
    var steps: usize = 1;
    defer nodes.observer_steps +|= steps;
    var after_a = nodes.at(a).next_sibling;
    var after_b = nodes.at(b).next_sibling;
    while (true) : (steps += 1) {
        if (after_a == b or after_b == none) return .lt;
        if (after_b == a or after_a == none) return .gt;
        after_a = nodes.at(after_a).next_sibling;
        after_b = nodes.at(after_b).next_sibling;
    }
}

/// Where the ways up from two nodes meet, and the last node of each before that: `none` for the one that
/// is there from the start.
const Meeting = struct {
    common: NodeId,
    a: NodeId = none,
    b: NodeId = none,

    /// `common` is `none` for nodes of different trees.
    fn of(nodes: *const NodeTable, a: NodeId, b: NodeId) Meeting {
        var self: Meeting = .{ .common = a };
        if (a == b) return self;
        var other = b;
        var a_depth = depthOf(nodes, a);
        var b_depth = depthOf(nodes, b);
        while (a_depth > b_depth) : (a_depth -= 1) climb(nodes, &self.common, &self.a);
        while (b_depth > a_depth) : (b_depth -= 1) climb(nodes, &other, &self.b);
        while (self.common != other) {
            climb(nodes, &self.common, &self.a);
            climb(nodes, &other, &self.b);
        }
        return self;
    }

    fn climb(nodes: *const NodeTable, node: *NodeId, last: *NodeId) void {
        last.* = node.*;
        node.* = nodes.at(node.*).parent;
    }

    fn depthOf(nodes: *const NodeTable, id: NodeId) usize {
        var depth: usize = 0;
        var cur = nodes.at(id).parent;
        while (cur != none) : (cur = nodes.at(cur).parent) depth += 1;
        return depth;
    }
};

/// Null for points in different trees.
pub fn order(nodes: *NodeTable, a: Place, b: Place) ?Order {
    if (a.container == b.container) {
        if (a.before == none or b.before == none) return if (a.before != b.before) (if (a.before == none) .lt else .gt) else std.math.order(a.offset, b.offset);
        if (a.before == b.before) return .eq;
        if (nodes.ranges.isCounted(a) and nodes.ranges.isCounted(b)) return std.math.order(a.offset, b.offset);
        return siblingOrder(nodes, a.before, b.before);
    }
    const meeting: Meeting = .of(nodes, a.container, b.container);
    if (meeting.common == none) return null;
    if (meeting.a == none) return if (isBehind(nodes, a, meeting.b)) .gt else .lt;
    if (meeting.b == none) return if (isBehind(nodes, b, meeting.a)) .lt else .gt;
    return siblingOrder(nodes, meeting.a, meeting.b);
}

/// Whether a point of the parent of `child` is behind that.
fn isBehind(nodes: *NodeTable, place: Place, child: NodeId) bool {
    return place.before != none and siblingOrder(nodes, place.before, child) != .lt;
}

fn rootOf(nodes: *const NodeTable, id: NodeId) NodeId {
    var cur = id;
    while (nodes.at(cur).parent != none) cur = nodes.at(cur).parent;
    return cur;
}

/// How many units a text has, or children any other node.
pub fn lengthOf(nodes: *NodeTable, id: NodeId) u32 {
    var end: Place = .endOf(nodes, id);
    return offsetOf(nodes, &end);
}

/// The offset of a point, which is counted at most once between two changes.
pub fn offsetOf(nodes: *NodeTable, place: *Place) u32 {
    if (nodes.ranges.isCounted(place.*)) return place.offset;
    var count: u32 = 0;
    var cur = place.before;
    while (cur != none) : (cur = nodes.at(cur).prev_sibling) count += 1;
    nodes.observer_steps +|= count;
    place.offset = count;
    place.counted_at = nodes.ranges.clock;
    return count;
}

pub const Range = struct {
    allocator: Allocator,
    /// Null once the nodes are gone.
    nodes: ?*NodeTable,
    start: Boundary,
    end: Boundary,
    next: ?*Range = null,
    previous: ?*Range = null,
    /// How many have it, script and a selection among them. The last one to `release` it frees it.
    users: u32 = 1,
    /// The document whose selection it is.
    selection: ?*Dom = null,
    /// What script of the page has for it.
    script_object: ?*anyopaque = null,

    /// At the start of `container`.
    pub fn create(doc: *Dom, container: NodeId) Allocator.Error!*Range {
        const ranges = &doc.nodes.ranges;
        const self = try doc.allocator.create(Range);
        errdefer doc.allocator.destroy(self);
        try ranges.makeRoom(doc.allocator);
        const place: Place = .startOf(container);
        self.* = .{ .allocator = doc.allocator, .nodes = doc.nodes, .start = .{ .place = place, .is_end = false }, .end = .{ .place = place, .is_end = true } };
        self.start.insert(ranges);
        self.end.insert(ranges);
        self.next = ranges.first;
        if (self.next) |next| next.previous = self;
        ranges.first = self;
        ranges.count += 1;
        return self;
    }

    pub fn clone(self: *const Range, doc: *Dom) Allocator.Error!*Range {
        const made = try create(doc, self.start.place.container);
        made.put(self.start.place, self.end.place);
        return made;
    }

    pub fn keep(self: *Range) *Range {
        self.users += 1;
        return self;
    }

    pub fn release(self: *Range) void {
        self.users -= 1;
        if (self.users > 0) return;
        if (self.nodes) |nodes| {
            self.start.remove();
            self.end.remove();
            if (self.previous) |previous| previous.next = self.next else nodes.ranges.first = self.next;
            if (self.next) |next| next.previous = self.previous;
            nodes.ranges.count -= 1;
        }
        self.allocator.destroy(self);
    }

    fn put(self: *Range, start: Place, end: Place) void {
        const ranges = &self.nodes.?.ranges;
        const is_same = start.eql(self.start.place) and end.eql(self.end.place);
        self.start.put(ranges, start);
        self.end.put(ranges, end);
        if (!is_same) if (self.selection) |doc| selection_mod.noteMove(doc);
    }

    /// Puts it where it was asked to go, which a selection no longer needs more than one tree for.
    pub fn set(self: *Range, start: Place, end: Place) void {
        if (self.selection) |doc| doc.selection.dropComposed();
        self.put(start, end);
    }

    pub fn startContainer(self: *const Range) NodeId {
        return self.start.place.container;
    }

    pub fn endContainer(self: *const Range) NodeId {
        return self.end.place.container;
    }

    pub fn startOffset(self: *Range) u32 {
        return offsetOf(self.nodes.?, &self.start.place);
    }

    pub fn endOffset(self: *Range) u32 {
        return offsetOf(self.nodes.?, &self.end.place);
    }

    pub fn collapsed(self: *const Range) bool {
        return self.start.place.eql(self.end.place);
    }

    pub fn commonAncestorContainer(self: *const Range) NodeId {
        return Meeting.of(self.nodes.?, self.startContainer(), self.endContainer()).common;
    }

    /// The point at `offset` of a node that script gave.
    pub fn placeAt(self: *Range, id: NodeId, offset: u32) RangeError!Place {
        return findPlace(self.nodes.?, id, offset, &.{ &self.start.place, &self.end.place });
    }

    pub fn setStart(self: *Range, id: NodeId, offset: u32) RangeError!void {
        self.setStartAt(try self.placeAt(id, offset));
    }

    pub fn setEnd(self: *Range, id: NodeId, offset: u32) RangeError!void {
        self.setEndAt(try self.placeAt(id, offset));
    }

    fn setStartAt(self: *Range, place: Place) void {
        const way = order(self.nodes.?, place, self.end.place);
        if (self.selection) |doc| doc.selection.noteStart(doc, place, way == null);
        self.put(place, if (way == null or way == .gt) place else self.end.place);
    }

    fn setEndAt(self: *Range, place: Place) void {
        const way = order(self.nodes.?, place, self.start.place);
        if (self.selection) |doc| doc.selection.noteEnd(doc, place, way == null);
        self.put(if (way == null or way == .lt) place else self.start.place, place);
    }

    /// `id` if it is a child of some node.
    fn childOf(self: *const Range, id: NodeId) RangeError!NodeId {
        const n = self.nodes.?.get(id) orelse return error.InvalidNode;
        return if (n.parent == none) error.InvalidNodeTypeError else id;
    }

    pub fn setStartBefore(self: *Range, id: NodeId) RangeError!void {
        self.setStartAt(.beforeChild(self.nodes.?, try self.childOf(id)));
    }

    pub fn setStartAfter(self: *Range, id: NodeId) RangeError!void {
        self.setStartAt(.after(self.nodes.?, try self.childOf(id)));
    }

    pub fn setEndBefore(self: *Range, id: NodeId) RangeError!void {
        self.setEndAt(.beforeChild(self.nodes.?, try self.childOf(id)));
    }

    pub fn setEndAfter(self: *Range, id: NodeId) RangeError!void {
        self.setEndAt(.after(self.nodes.?, try self.childOf(id)));
    }

    pub fn selectNode(self: *Range, id: NodeId) RangeError!void {
        const child = try self.childOf(id);
        self.set(.beforeChild(self.nodes.?, child), .after(self.nodes.?, child));
    }

    pub fn selectNodeContents(self: *Range, id: NodeId) RangeError!void {
        const n = self.nodes.?.get(id) orelse return error.InvalidNode;
        if (n.kind == .doctype) return error.InvalidNodeTypeError;
        self.set(.startOf(id), .endOf(self.nodes.?, id));
    }

    pub fn collapse(self: *Range, to_start: bool) void {
        const place = if (to_start) self.start.place else self.end.place;
        self.set(place, place);
    }

    pub fn compareBoundaryPoints(self: *const Range, how: BoundaryCompare, other: *const Range) RangeError!Order {
        const own, const given = switch (how) {
            .start_to_start => .{ self.start.place, other.start.place },
            .start_to_end => .{ self.end.place, other.start.place },
            .end_to_end => .{ self.end.place, other.end.place },
            .end_to_start => .{ self.start.place, other.end.place },
        };
        return order(self.nodes.?, own, given) orelse error.WrongDocumentError;
    }

    fn hasRootOf(self: *const Range, id: NodeId) RangeError!bool {
        const nodes = self.nodes.?;
        if (nodes.get(id) == null) return error.InvalidNode;
        return rootOf(nodes, id) == rootOf(nodes, self.startContainer());
    }

    /// Where a point is, seen from the range.
    pub fn comparePoint(self: *Range, id: NodeId, offset: u32) RangeError!Order {
        if (!try self.hasRootOf(id)) return error.WrongDocumentError;
        const place = try self.placeAt(id, offset);
        if (order(self.nodes.?, place, self.start.place).? == .lt) return .lt;
        return if (order(self.nodes.?, place, self.end.place).? == .gt) .gt else .eq;
    }

    pub fn isPointInRange(self: *Range, id: NodeId, offset: u32) RangeError!bool {
        return try self.hasRootOf(id) and try self.comparePoint(id, offset) == .eq;
    }

    pub fn intersectsNode(self: *const Range, id: NodeId) RangeError!bool {
        if (!try self.hasRootOf(id)) return false;
        const nodes = self.nodes.?;
        if (nodes.at(id).parent == none) return true;
        return order(nodes, .beforeChild(nodes, id), self.end.place).? == .lt and order(nodes, .after(nodes, id), self.start.place).? == .gt;
    }

    /// Whether all of a node of its tree is in it.
    pub fn contains(self: *const Range, id: NodeId) bool {
        const nodes = self.nodes.?;
        if (nodes.at(id).parent == none) return false;
        return order(nodes, .beforeChild(nodes, id), self.start.place).? != .lt and order(nodes, .after(nodes, id), self.end.place).? != .gt;
    }

    /// The text in it. The caller owns what comes back.
    pub fn toString(self: *const Range, allocator: Allocator) Allocator.Error![]u8 {
        const nodes = self.nodes.?;
        const start = self.start.place;
        const end = self.end.place;
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);
        const first = nodes.at(start.container);
        const last = nodes.at(end.container);
        if (start.container == end.container and first.isCharacterData()) {
            if (first.kind == .text) try out.appendSlice(allocator, textBetween(first.text, start.offset, end.offset));
            return out.toOwnedSlice(allocator);
        }
        if (first.kind == .text) try out.appendSlice(allocator, first.text[text_units.byteOffset(first.text, start.offset)..]);
        const stop = if (last.isCharacterData()) end.container else firstBehind(nodes, end);
        var cur = if (first.isCharacterData()) nextBehind(nodes, none, start.container) else firstBehind(nodes, start);
        var steps: usize = 0;
        while (cur != stop) : (cur = nextInTree(nodes, none, cur)) {
            steps += 1;
            const n = nodes.at(cur);
            if (n.kind == .text) try out.appendSlice(allocator, n.text);
        }
        nodes.observer_steps +|= steps;
        if (last.kind == .text) try out.appendSlice(allocator, last.text[0..text_units.byteOffset(last.text, end.offset)]);
        return out.toOwnedSlice(allocator);
    }

    /// Where it is once its contents are gone.
    fn placeWithout(start: Place, meeting: Meeting) Place {
        return if (meeting.a == none) start else .{ .container = meeting.common, .before = meeting.a };
    }

    /// Takes what is in it out of the tree of `doc`, the document of its start.
    pub fn deleteContents(self: *Range, doc: *Dom) RangeError!void {
        const nodes = self.nodes.?;
        const start = self.start.place;
        const end = self.end.place;
        if (start.eql(end)) return;
        const is_text = nodes.at(start.container).isCharacterData();
        if (is_text and start.container == end.container) return doc.replaceData(start.container, start.offset, end.offset - start.offset, "");

        const meeting: Meeting = .of(nodes, start.container, end.container);
        var going: std.ArrayList(NodeId) = .empty;
        defer going.deinit(self.allocator);
        if (meeting.a != none) {
            if (!is_text) try self.collect(&going, start.childAfter(nodes), none);
            var cur = start.container;
            while (cur != meeting.a) : (cur = nodes.at(cur).parent) try self.collect(&going, nodes.at(cur).next_sibling, none);
        }
        try self.collectBetween(&going, start, end, meeting);
        if (meeting.b != none) {
            var way: std.ArrayList(NodeId) = .empty;
            defer way.deinit(self.allocator);
            var cur = end.container;
            while (cur != meeting.common) : (cur = nodes.at(cur).parent) try way.append(self.allocator, cur);
            while (way.pop()) |inner| {
                if (way.items.len > 0) {
                    try self.collect(&going, nodes.at(inner).first_child, way.items[way.items.len - 1]);
                } else if (!nodes.at(inner).isCharacterData()) try self.collect(&going, nodes.at(inner).first_child, end.childAfter(nodes));
            }
        }

        if (is_text) try doc.replaceData(start.container, start.offset, std.math.maxInt(u32), "");
        for (going.items) |id| _ = try doc.removeChild(nodes.at(id).parent, id);
        if (nodes.at(end.container).isCharacterData()) try doc.replaceData(end.container, 0, end.offset, "");
        const place = placeWithout(start, meeting);
        self.set(place, place);
    }

    /// The siblings from `first` until before `stop`.
    fn collect(self: *const Range, out: *std.ArrayList(NodeId), first: NodeId, stop: NodeId) Allocator.Error!void {
        var cur = first;
        while (cur != stop) : (cur = self.nodes.?.at(cur).next_sibling) try out.append(self.allocator, cur);
    }

    /// The children of the common ancestor that are wholly between two points.
    fn collectBetween(self: *const Range, out: *std.ArrayList(NodeId), start: Place, end: Place, meeting: Meeting) Allocator.Error!void {
        const nodes = self.nodes.?;
        const first = if (meeting.a == none) start.childAfter(nodes) else nodes.at(meeting.a).next_sibling;
        try self.collect(out, first, if (meeting.b == none) end.childAfter(nodes) else meeting.b);
    }

    const Taking = enum { clone, extract };

    /// A new fragment with copies of what is in it.
    pub fn cloneContents(self: *Range, doc: *Dom) RangeError!NodeId {
        const fragment = try self.newFragment(doc);
        try self.take(doc, .clone, fragment, self.start.place, self.end.place);
        return fragment;
    }

    /// A new fragment with what was in it until now.
    pub fn extractContents(self: *Range, doc: *Dom) RangeError!NodeId {
        const nodes = self.nodes.?;
        const start = self.start.place;
        const fragment = try self.newFragment(doc);
        if (self.collapsed()) return fragment;
        const place = placeWithout(start, .of(nodes, start.container, self.endContainer()));
        try self.take(doc, .extract, fragment, start, self.end.place);
        self.set(place, place);
        return fragment;
    }

    fn newFragment(self: *const Range, doc: *Dom) RangeError!NodeId {
        const fragment = try doc.createDocumentFragment();
        documents.setDocument(doc, doc.nodes.at(fragment), documents.documentOf(doc, self.startContainer()));
        return fragment;
    }

    /// Puts what is between two points at the end of `out`.
    fn take(self: *const Range, doc: *Dom, how: Taking, out: NodeId, start: Place, end: Place) RangeError!void {
        if (start.eql(end)) return;
        const nodes = self.nodes.?;
        if (start.container == end.container and nodes.at(start.container).isCharacterData()) {
            return takeText(doc, how, out, start.container, start.offset, end.offset);
        }
        const meeting: Meeting = .of(nodes, start.container, end.container);
        var whole: std.ArrayList(NodeId) = .empty;
        defer whole.deinit(self.allocator);
        try self.collectBetween(&whole, start, end, meeting);
        for (whole.items) |id| if (nodes.at(id).kind == .doctype) return error.HierarchyRequestError;

        if (meeting.a != none) try self.takePart(doc, how, out, meeting.a, start, .endOf(nodes, meeting.a));
        for (whole.items) |id| try doc.appendChild(out, if (how == .extract) id else try doc.cloneNode(id, true));
        if (meeting.b != none) try self.takePart(doc, how, out, meeting.b, .startOf(meeting.b), end);
    }

    /// Puts a copy of `id` at the end of `out` that gets what is between two points in it.
    fn takePart(self: *const Range, doc: *Dom, how: Taking, out: NodeId, id: NodeId, start: Place, end: Place) RangeError!void {
        if (self.nodes.?.at(id).isCharacterData()) return takeText(doc, how, out, id, start.offset, end.offset);
        const copy = try doc.cloneNode(id, false);
        try doc.appendChild(out, copy);
        try self.take(doc, how, copy, start, end);
    }

    fn takeText(doc: *Dom, how: Taking, out: NodeId, id: NodeId, from: u32, to: u32) RangeError!void {
        const n = doc.nodes.at(id);
        const part = textBetween(n.text, from, to);
        const copy = switch (n.kind) {
            .comment => try doc.createComment(part),
            .processing_instruction => try doc.createProcessingInstruction(n.tag, part),
            else => if (n.is_cdata) try doc.createCdataSection(part) else try doc.createTextNode(part),
        };
        try doc.appendChild(out, copy);
        if (how == .extract) try doc.replaceData(id, from, to - from, "");
    }

    /// Puts `id` at its start, into the tree of `doc`.
    pub fn insertNode(self: *Range, doc: *Dom, id: NodeId) RangeError!void {
        const nodes = self.nodes.?;
        const start = self.start.place;
        const first = nodes.at(start.container);
        const is_text = first.kind == .text;
        if (start.container == id or if (is_text) first.parent == none else first.isCharacterData()) return error.HierarchyRequestError;
        const parent = if (is_text) first.parent else start.container;
        var next = if (is_text) start.container else start.childAfter(nodes);
        if (doc.obstacle(parent, id, next, none)) |_| return error.HierarchyRequestError;
        // The only doctype or element of a document counts as one that is there already.
        if (nodes.at(id).parent == parent and nodes.at(parent).extendedKind() == .document and
            (nodes.at(id).kind == .doctype or nodes.at(id).kind == .element)) return error.HierarchyRequestError;

        if (is_text) next = try doc.splitText(start.container, start.offset);
        if (next == id) next = nodes.at(id).next_sibling;
        if (nodes.at(id).parent != none) _ = try doc.removeChild(nodes.at(id).parent, id);
        const new = nodes.at(id);
        const last = if (new.givesItsChildren()) new.last_child else id;
        try doc.insertBefore(parent, id, next);
        if (!self.collapsed()) return;
        const end: Place = if (last != none) .after(nodes, last) else if (next != none) .beforeChild(nodes, next) else .endOf(nodes, parent);
        self.set(self.start.place, end);
    }

    /// Whether `surroundContents` would have to split another node than a text, or give children to `id`,
    /// which cannot have any.
    pub fn checkSurround(self: *const Range, id: NodeId) RangeError!void {
        const nodes = self.nodes.?;
        const meeting: Meeting = .of(nodes, self.startContainer(), self.endContainer());
        for ([_]NodeId{ meeting.a, meeting.b }) |part| if (part != none and nodes.at(part).kind != .text) return error.InvalidStateError;
        if (nodes.at(id).kind == .document or nodes.at(id).kind == .doctype) return error.InvalidNodeTypeError;
    }

    /// Puts `id` around what is in it.
    pub fn surroundContents(self: *Range, doc: *Dom, id: NodeId) RangeError!void {
        try self.checkSurround(id);
        const nodes = self.nodes.?;
        const fragment = try self.extractContents(doc);
        while (nodes.at(id).first_child != none) _ = try doc.removeChild(id, nodes.at(id).first_child);
        try self.insertNode(doc, id);
        if (nodes.at(id).kind != .element) return error.HierarchyRequestError;
        try doc.appendChild(id, fragment);
        try self.selectNode(id);
    }
};

/// The first node behind a point between children, or `none`.
fn firstBehind(nodes: *const NodeTable, place: Place) NodeId {
    const child = place.childAfter(nodes);
    return if (child != none) child else nextBehind(nodes, none, place.container);
}

fn textBetween(text: []const u8, from: u32, to: u32) []const u8 {
    return text[text_units.byteOffset(text, from)..text_units.byteOffset(text, to)];
}

/// The point at `offset` of a node, counted from the start or from one of the `known` points if one of
/// them is closer.
pub fn findPlace(nodes: *NodeTable, id: NodeId, offset: u32, known: []const *const Place) RangeError!Place {
    const n = nodes.get(id) orelse return error.InvalidNode;
    if (n.kind == .doctype) return error.InvalidNodeTypeError;
    if (n.isCharacterData()) {
        // A unit takes three bytes at most, so that most offsets need no counting.
        if (offset > n.text.len / 3 and (offset > n.text.len or offset > text_units.utf16Length(n.text))) return error.IndexSizeError;
        return .{ .container = id, .offset = offset };
    }
    if (offset == 0) return .startOf(id);
    var cur = n.first_child;
    var at: u32 = 1;
    for (known) |place| {
        if (place.container != id or place.before == none or !nodes.ranges.isCounted(place.*)) continue;
        if (distance(place.offset, offset) >= distance(at, offset)) continue;
        cur = place.before;
        at = place.offset;
    }
    const from = at;
    defer nodes.observer_steps +|= distance(from, at);
    while (cur != none and at < offset) : (at += 1) cur = nodes.at(cur).next_sibling;
    while (at > offset) : (at -= 1) cur = nodes.at(cur).prev_sibling;
    if (cur == none) return error.IndexSizeError;
    return .{ .container = id, .before = cur, .offset = offset, .counted_at = nodes.ranges.clock };
}

fn distance(a: u32, b: u32) u32 {
    return if (a > b) a - b else b - a;
}
