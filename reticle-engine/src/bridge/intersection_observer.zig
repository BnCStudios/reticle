//! `IntersectionObserver`: hears of elements that come into view or leave it, in the viewport or in a
//! box that scrolls.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const layout_mod = @import("layout");
const render_mod = @import("render");
const bridge_mod = @import("../bridge.zig");
const dom_exception = @import("dom_exception.zig");
const dom_rect = @import("dom_rect.zig");
const frames = @import("frames.zig");
const members_mod = @import("members.zig");
const performance = @import("performance.zig");
const shared_mod = @import("shared.zig");
const view_observers = @import("view_observers.zig");

const Bridge = bridge_mod.Bridge;
const Call = members_mod.Call;
const JsObject = js_mod.value.JsObject;
const Layouts = view_observers.Layouts;
const NodeId = dom_runtime_mod.NodeId;
const PageContext = render_mod.PageContext;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const client_rects = render_mod.client_rects;
const getter = members_mod.getter;
const method = members_mod.method;

pub const Target = struct {
    /// How many thresholds it had reached when script last heard of it. Null before that.
    reached: ?usize = null,
};

const Margin = struct {
    amount: f64 = 0,
    is_percent: bool = false,

    fn of(self: Margin, size: f64) f64 {
        return if (self.is_percent) size * self.amount / 100 else self.amount;
    }
};

const State = struct {
    id: u64,
    callback: Value,
    /// An element, a document, or null for the viewport.
    root: Value,
    /// From the top clockwise.
    margins: [4]Margin,
    /// In rising order.
    levels: []const f64,
    thresholds: Value,
    records: std.ArrayListUnmanaged(Value) = .empty,
};

const Observers = js_mod.internal.Slot(State, "IntersectionObserver");

const Entry = view_observers.Plain(struct {
    bounding_client_rect: Value,
    intersection_ratio: f64,
    intersection_rect: Value,
    is_intersecting: bool,
    root_bounds: Value,
    target: Value,
    time: f64,
}, "IntersectionObserverEntry", .{
    .{ "boundingClientRect", "bounding_client_rect" },
    .{ "intersectionRatio", "intersection_ratio" },
    .{ "intersectionRect", "intersection_rect" },
    .{ "isIntersecting", "is_intersecting" },
    .{ "rootBounds", "root_bounds" },
    .{ "target", "target" },
    .{ "time", "time" },
});

pub const entry_members = Entry.members;

pub const members: []const members_mod.Member = &.{
    getter("root", root),
    getter("rootMargin", rootMargin),
    getter("thresholds", thresholds),
    method("disconnect", 0, disconnect),
    method("observe", 1, observe),
    method("takeRecords", 0, takeRecords),
    method("unobserve", 1, unobserve),
};

pub fn isObserver(val: Value) bool {
    return Observers.of(val) != null;
}

pub fn isEntry(val: Value) bool {
    return Entry.Slot.of(val) != null;
}

const failed = "Failed to construct 'IntersectionObserver': ";

pub fn construct(self: *Bridge, proto: *JsObject, args: []const Value) !Value {
    const vm = &self.js.inner;
    const given: Value = if (args.len > 1) args[1] else .undefined;
    if (!given.isNullish() and !given.isObjectLike()) return vm.throwJsError("TypeError", failed ++ "The provided value is not of type 'IntersectionObserverInit'.");
    var state: State = .{ .id = 0, .callback = args[0], .root = .null_val, .margins = @splat(.{}), .levels = &.{}, .thresholds = .undefined };
    if (given.isObjectLike()) {
        const wanted = try vm.getNamed(given, "root");
        if (!wanted.isNullish()) state.root = if (isRoot(self, wanted)) wanted else {
            return vm.throwJsError("TypeError", failed ++ "Failed to read the 'root' property from 'IntersectionObserverInit': The provided value is not of type '(Document or Element)'.");
        };
        const margin = try vm.getNamed(given, "rootMargin");
        if (margin != .undefined) state.margins = try marginsOf(self, (try vm.valueToString(margin)).bytes);
        state.levels = try levelsOf(self, try vm.getNamed(given, "threshold"));
    } else {
        state.levels = try levelsOf(self, .undefined);
    }
    const values = try vm.heap.alloc().alloc(Value, state.levels.len);
    for (values, state.levels) |*val, level| val.* = .{ .number = level };
    state.thresholds = try view_observers.frozenArray(vm, values);

    const entries = &self.shared.views.entries;
    state.id = entries.next_id;
    const made = try Observers.create(vm, proto, state);
    _ = try entries.add(self.allocator, .{ .id = state.id, .object = made.object, .window = shared_mod.ifOpen(self), .targets = .{ .intersection = .empty } });
    return made;
}

fn isRoot(self: *Bridge, val: Value) bool {
    const id = bridge_mod.extractNodeId(val) orelse return false;
    const node = self.dom.get(id) orelse return false;
    return node.kind == .element or node.extendedKind() == .document;
}

/// One to four lengths in pixels or percent, as for `margin`.
fn marginsOf(self: *Bridge, text: []const u8) ![4]Margin {
    var found: [4]Margin = undefined;
    var count: usize = 0;
    var parts = std.mem.tokenizeAny(u8, text, " \t\n\r\x0c");
    while (parts.next()) |part| {
        if (count == found.len) return dom_exception.throw(self, "SyntaxError", failed ++ "Extra text found at the end of rootMargin.");
        found[count] = marginOf(part) orelse return dom_exception.throw(self, "SyntaxError", failed ++ "rootMargin must be specified in pixels or percent.");
        count += 1;
    }
    return switch (count) {
        0 => @splat(.{}),
        1 => @splat(found[0]),
        2 => .{ found[0], found[1], found[0], found[1] },
        3 => .{ found[0], found[1], found[2], found[1] },
        else => found,
    };
}

fn marginOf(part: []const u8) ?Margin {
    const is_percent = std.mem.endsWith(u8, part, "%");
    if (!is_percent and !std.ascii.endsWithIgnoreCase(part, "px")) return null;
    const digits = part[0 .. part.len - @as(usize, if (is_percent) 1 else 2)];
    for (digits) |char| if (!std.ascii.isDigit(char) and std.mem.indexOfScalar(u8, "+-.eE", char) == null) return null;
    const amount = std.fmt.parseFloat(f64, digits) catch return null;
    return .{ .amount = std.math.clamp(amount, -1e7, 1e7), .is_percent = is_percent };
}

fn levelsOf(self: *Bridge, given: Value) ![]const f64 {
    const vm = &self.js.inner;
    const list: []const Value = if (given == .undefined) &.{} else try members_mod.sequence(vm, given) orelse &.{given};
    if (list.len == 0) return try vm.heap.alloc().dupe(f64, &.{0});
    const out = try vm.heap.alloc().alloc(f64, list.len);
    for (out, list) |*level, val| {
        level.* = try vm.toNumber(val);
        if (!std.math.isFinite(level.*)) return vm.throwJsError("TypeError", failed ++ "Failed to read the 'threshold' property from 'IntersectionObserverInit': The provided double value is non-finite.");
        if (level.* < 0 or level.* > 1) return vm.throwJsError("RangeError", failed ++ "Threshold values must be numbers between 0 and 1");
    }
    try vm.chargeElements(8 * out.len);
    std.mem.sort(f64, out, {}, std.sort.asc(f64));
    return out;
}

fn root(it: *Call) !Value {
    return Observers.of(it.this).?.root;
}

fn rootMargin(it: *Call) !Value {
    var buf: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    for (Observers.of(it.this).?.margins, 0..) |margin, i| {
        try w.print("{s}{d}{s}", .{ if (i == 0) "" else " ", margin.amount, if (margin.is_percent) "%" else "px" });
    }
    return try it.string(w.buffered());
}

fn thresholds(it: *Call) !Value {
    return Observers.of(it.this).?.thresholds;
}

fn idOf(it: *const Call) u64 {
    return Observers.of(it.this).?.id;
}

fn observe(it: *Call) !Value {
    const id = try it.elementArg(0);
    const self = it.bridge;
    const entry = self.shared.views.entries.find(idOf(it)).?;
    if (entry.window == null) return .undefined;
    const place = try entry.targets.intersection.getOrPut(self.allocator, id);
    if (place.found_existing) return .undefined;
    place.value_ptr.* = .{};
    self.shared.views.is_asked = true;
    return .undefined;
}

fn unobserve(it: *Call) !Value {
    try view_observers.unobserve(it.bridge, idOf(it), try it.elementArg(0));
    return .undefined;
}

fn disconnect(it: *Call) !Value {
    view_observers.disconnect(it.bridge, idOf(it));
    return .undefined;
}

fn takeRecords(it: *Call) !Value {
    return try take(it.vm, Observers.of(it.this).?);
}

fn take(vm: *Vm, state: *State) !Value {
    const out = try vm.heap.newArray();
    std.mem.swap(std.ArrayListUnmanaged(Value), &out.items, &state.records);
    return .{ .array = out };
}

const Pixels = struct {
    left: f64,
    top: f64,
    right: f64,
    bottom: f64,

    fn of(r: layout_mod.Rect) Pixels {
        return .{ .left = r.x, .top = r.y, .right = @as(f64, r.x) + r.w, .bottom = @as(f64, r.y) + r.h };
    }

    /// Two that only touch have an empty rectangle in common, others none.
    fn within(self: Pixels, other: Pixels) ?Pixels {
        const out: Pixels = .{ .left = @max(self.left, other.left), .top = @max(self.top, other.top), .right = @min(self.right, other.right), .bottom = @min(self.bottom, other.bottom) };
        return if (out.right < out.left or out.bottom < out.top) null else out;
    }

    fn by(self: Pixels, x: f64, y: f64) Pixels {
        return .{ .left = self.left + x, .top = self.top + y, .right = self.right + x, .bottom = self.bottom + y };
    }

    fn area(self: Pixels) f64 {
        return (self.right - self.left) * (self.bottom - self.top);
    }

    fn rect(self: Pixels) dom_rect.Rect {
        return .{ .x = self.left, .y = self.top, .width = self.right - self.left, .height = self.bottom - self.top };
    }
};

/// Against what the observer holds its targets.
const Root = struct {
    window: *Bridge,
    page: *PageContext,
    /// Null for the viewport of the window.
    element: ?NodeId,
    /// Whether script named none: then it is the viewport of the whole page, also for what a frame shows.
    is_implicit: bool,

    fn of(self: *Bridge, layouts: *Layouts, state: *const State) !?Root {
        const id = bridge_mod.extractNodeId(state.root) orelse {
            const top = self.shared.page();
            return .{ .window = top, .page = try layouts.of(top) orelse return null, .element = null, .is_implicit = true };
        };
        const window = self.at(id);
        return .{ .window = window, .page = try layouts.of(window) orelse return null, .element = if (id == window.dom.root) null else id, .is_implicit = false };
    }

    /// Without the margins. Null for an element without a box.
    fn box(self: *const Root) ?Pixels {
        const id = self.element orelse return viewportOf(self.page);
        const at = self.page.boxes.get(id) orelse return null;
        const node = &self.page.tree.nodes.items[at];
        const has_clip = node.style.overflow_x.clips() or node.style.overflow_y.clips();
        return .of(client_rects.shown(self.page, at, if (has_clip) node.geom.padding else node.geom.border));
    }
};

fn viewportOf(page: *const PageContext) Pixels {
    return .{ .left = 0, .top = 0, .right = page.tree.viewport_width, .bottom = page.tree.viewport_height };
}

fn withMargins(state: *const State, box: Pixels) Pixels {
    var out = box;
    const size = [2]f64{ out.right - out.left, out.bottom - out.top };
    out.top -= state.margins[0].of(size[1]);
    out.right += state.margins[1].of(size[0]);
    out.bottom += state.margins[2].of(size[1]);
    out.left -= state.margins[3].of(size[0]);
    out.right = @max(out.left, out.right);
    out.bottom = @max(out.top, out.bottom);
    return out;
}

/// What is left of `whole` within `bounds`, the box of the root, after everything around the target
/// `id` of `window` cut its part off: both are where their own window shows them. Null when nothing is
/// left, also when the root does not hold the target.
fn shownPart(layouts: *Layouts, root_of: *const Root, target_window: *Bridge, id: NodeId, whole: Pixels, bounds: Pixels) !?Pixels {
    var window = target_window;
    var element = id;
    var part = whole;
    var moved = [2]f64{ 0, 0 };
    while (true) {
        const page = try layouts.of(window) orelse return null;
        const target = page.boxes.get(element) orelse return null;
        const is_last = window.main() == root_of.window.main();
        if (!is_last and !root_of.is_implicit) return null;
        const top = if (is_last) if (root_of.element) |inner| page.boxes.get(inner) orelse return null else null else null;
        part = try cutOff(window, page, target, top, part) orelse return null;
        if (is_last) break;

        part = part.within(viewportOf(page)) orelse return null;
        const frame = frames.holding(window) orelse return null;
        window = window.main().parent.?;
        element = frame.element;
        const outer = try layouts.of(window) orelse return null;
        const holder = outer.boxes.get(element) orelse return null;
        const content: Pixels = .of(client_rects.shown(outer, holder, outer.tree.nodes.items[holder].geom.content));
        part = part.by(content.left, content.top).within(content) orelse return null;
        moved = .{ moved[0] + content.left, moved[1] + content.top };
    }
    const left = part.within(bounds) orelse return null;
    return left.by(-moved[0], -moved[1]);
}

/// What the boxes around `target` up to `top`, or to the end, leave of `whole`. Null when nothing does,
/// also when `top` does not hold it.
fn cutOff(window: *Bridge, page: *const PageContext, target: layout_mod.NodeId, top: ?layout_mod.NodeId, whole: Pixels) !?Pixels {
    const nodes = page.tree.nodes.items;
    const free = [2]?layout_mod.NodeId{ page.boxes.get(window.dom.html_id), if (givesOverflow(window, page)) page.boxes.get(window.dom.body_id) else null };
    var part = whole;
    var cur = target;
    var steps: usize = 0;
    while (true) : (steps += 1) {
        var above = nodes[cur].parent;
        switch (nodes[cur].style.position) {
            .fixed => while (above < nodes.len and !nodes[above].style.establishesFixedContainingBlock()) {
                above = nodes[above].parent;
            },
            .absolute => while (above < nodes.len and !nodes[above].style.establishesAbsoluteContainingBlock(above == page.tree.root)) {
                above = nodes[above].parent;
            },
            else => {},
        }
        if (above == top) break;
        if (above >= nodes.len) {
            if (top != null) return null;
            break;
        }
        cur = above;
        const style = &nodes[cur].style;
        if (cur == page.tree.root or cur == free[0] or cur == free[1]) continue;
        if (!style.overflow_x.clips() and !style.overflow_y.clips()) continue;
        var clip: Pixels = .of(client_rects.shown(page, cur, nodes[cur].geom.padding));
        if (!style.overflow_x.clips()) {
            clip.left = -std.math.inf(f64);
            clip.right = std.math.inf(f64);
        }
        if (!style.overflow_y.clips()) {
            clip.top = -std.math.inf(f64);
            clip.bottom = std.math.inf(f64);
        }
        part = part.within(clip) orelse return null;
    }
    try window.js.inner.chargeElements(8 * steps);
    return part;
}

/// Whether the overflow of the body is that of the viewport.
fn givesOverflow(self: *Bridge, page: *const PageContext) bool {
    const box = page.boxes.get(self.dom.html_id) orelse return false;
    const style = &page.tree.nodes.items[box].style;
    return !style.overflow_x.clips() and !style.overflow_y.clips();
}

/// Notes for script which elements reached another threshold.
pub fn look(self: *Bridge, object: *JsObject, targets: *std.array_hash_map.Auto(NodeId, Target)) !void {
    const vm = &self.js.inner;
    const state = Observers.of(.{ .object = object }).?;
    var layouts: Layouts = .{};
    const found_root = try Root.of(self, &layouts, state);
    const root_box = if (found_root) |*found| found.box() else null;
    try vm.chargeElements(16 * targets.count());
    for (targets.keys(), targets.values()) |id, *target| {
        const window = self.at(id);
        // A frame does not learn how large a page of another origin is.
        const is_told = if (found_root) |*found| frames.isSameOrigin(window, found.window) else true;
        const bounds: ?Pixels = if (root_box) |box| if (is_told) withMargins(state, box) else box else null;
        var whole: Pixels = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 };
        var part: ?Pixels = null;
        if (try layouts.of(window)) |page| if (page.boxes.get(id)) |box| {
            const rects = try client_rects.ofBox(self.allocator, page, box, .viewport);
            defer self.allocator.free(rects);
            whole = .of(client_rects.around(rects, .not_empty));
            if (bounds) |limit| part = try shownPart(&layouts, &found_root.?, window, id, whole, limit);
        };
        const area = whole.area();
        const ratio: f64 = if (part) |shown| if (area > 0) @min(1, shown.area() / area) else 1 else 0;
        const reached = if (part != null) std.sort.upperBound(f64, state.levels, ratio, compareLevels) else 0;
        if (target.reached == reached) continue;
        target.reached = reached;
        try vm.chargeElements(48);
        try vm.heap.checkGrowth(&state.records);
        try state.records.append(vm.heap.alloc(), try Entry.Slot.create(vm, try self.interfacePrototype(.IntersectionObserverEntry), .{
            .bounding_client_rect = try dom_rect.newReadOnly(self, whole.rect()),
            .intersection_ratio = ratio,
            .intersection_rect = try dom_rect.newReadOnly(self, if (part) |shown| shown.rect() else .{}),
            .is_intersecting = reached > 0,
            .root_bounds = if (is_told) try dom_rect.newReadOnly(self, if (bounds) |limit| limit.rect() else .{}) else .null_val,
            .target = try self.wrapNode(id),
            .time = performance.current(self),
        }));
    }
}

fn compareLevels(ratio: f64, level: f64) std.math.Order {
    return std.math.order(ratio, level);
}

/// The call that is due for this observer, if any.
pub fn due(vm: *Vm, object: *JsObject) !?struct { callback: Value, records: Value } {
    const state = Observers.of(.{ .object = object }).?;
    if (state.records.items.len == 0) return null;
    return .{ .callback = state.callback, .records = try take(vm, state) };
}
