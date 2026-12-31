//! Sizes and positions of elements for scripts, and scrolling them (CSSOM View). Reading one lays
//! the document out only if it has changed since the last time.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const layout_mod = @import("layout");
const render_mod = @import("render");
const bridge_mod = @import("../bridge.zig");
const engine_layout = @import("../engine/layout.zig");
const dom_rect = @import("dom_rect.zig");
const members = @import("members.zig");
const text_selection = @import("text_selection.zig");
const viewport_api = @import("viewport_api.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const NodeId = dom_runtime_mod.NodeId;
const PageContext = render_mod.PageContext;
const Rect = layout_mod.Rect;
const Value = js_mod.Value;
const accessor = members.accessor;
const client_rects = render_mod.client_rects;
const getter = members.getter;
const method = members.method;
const none = dom_runtime_mod.none;
const text_edit = dom_runtime_mod.text_edit;

pub const element: []const members.Member = &.{
    method("getBoundingClientRect", 0, getBoundingClientRect),
    method("getClientRects", 0, getClientRects),
    getter("clientTop", Client(.top).get),
    getter("clientLeft", Client(.left).get),
    getter("clientWidth", Client(.width).get),
    getter("clientHeight", Client(.height).get),
    getter("scrollWidth", ScrollSize(0).get),
    getter("scrollHeight", ScrollSize(1).get),
    accessor("scrollLeft", Scrolled(0).get, Scrolled(0).set),
    accessor("scrollTop", Scrolled(1).get, Scrolled(1).set),
    method("scroll", 0, promised(scrollElementTo)),
    method("scrollTo", 0, promised(scrollElementTo)),
    method("scrollBy", 0, promised(scrollElementBy)),
    method("scrollIntoView", 0, promised(scrollIntoView)),
};

pub const html_element: []const members.Member = &.{
    getter("offsetParent", offsetParent),
    getter("offsetTop", Offset(.top).get),
    getter("offsetLeft", Offset(.left).get),
    getter("offsetWidth", Offset(.width).get),
    getter("offsetHeight", Offset(.height).get),
};

/// The document as it is laid out now. Valid until script runs or the document changes.
pub fn pageOf(bridge: *Bridge) !?*PageContext {
    const lay_out = bridge.host.layout_page orelse return null;
    return try lay_out(bridge.host.ctx);
}

const Box = struct {
    page: *PageContext,
    id: layout_mod.NodeId,

    fn of(bridge: *Bridge, node: NodeId) !?Box {
        if (!bridge.dom.isConnected(node)) return null;
        const page = try pageOf(bridge) orelse return null;
        return .{ .page = page, .id = page.boxes.get(node) orelse return null };
    }

    fn layout(self: Box) *const layout_mod.LayoutNode {
        return &self.page.tree.nodes.items[self.id];
    }

    /// Whether it is made of lines and has no box model of its own.
    fn isInline(self: Box) bool {
        const node = self.layout();
        return node.style.display == .inline_flow and node.kind != .image;
    }
};

pub fn toRect(r: Rect) dom_rect.Rect {
    return .{ .x = r.x, .y = r.y, .width = r.w, .height = r.h };
}

fn getBoundingClientRect(it: *Call) !Value {
    const box = try Box.of(it.bridge, it.id) orelse return try dom_rect.new(it.bridge, .{});
    const rects = try client_rects.ofBox(it.bridge.allocator, box.page, box.id, .viewport);
    defer it.bridge.allocator.free(rects);
    try it.vm.chargeElements(rects.len);
    return try dom_rect.new(it.bridge, toRect(client_rects.around(rects, .not_empty)));
}

/// Where the padding of an element begins in the viewport.
pub fn paddingCorner(bridge: *Bridge, node: NodeId) !?[2]f64 {
    const box = try Box.of(bridge, node) orelse return null;
    const rects = try client_rects.ofBox(bridge.allocator, box.page, box.id, .viewport);
    defer bridge.allocator.free(rects);
    const around = client_rects.around(rects, .not_empty);
    const border = box.layout().style.border;
    return .{ around.x + border.left, around.y + border.top };
}

fn getClientRects(it: *Call) !Value {
    const a = it.bridge.allocator;
    const box = try Box.of(it.bridge, it.id) orelse return try dom_rect.newList(it.bridge, &.{});
    const rects = try client_rects.ofBox(a, box.page, box.id, .viewport);
    defer a.free(rects);
    try it.vm.chargeElements(16 * rects.len);
    const out = try a.alloc(dom_rect.Rect, rects.len);
    defer a.free(out);
    for (out, rects) |*to, from| to.* = toRect(from);
    return try dom_rect.newList(it.bridge, out);
}

const Side = enum { top, left, width, height };

fn whole(px: f32) Value {
    return .{ .number = @floor(@as(f64, client_rects.unit(px)) + 0.5) };
}

/// Whether the element stands for the viewport where sizes and scrolling are asked for.
fn isViewport(it: *const Call) bool {
    return it.id == if (viewport_api.isQuirky(it.dom())) it.dom().body_id else it.dom().html_id;
}

fn Client(comptime side: Side) type {
    return struct {
        fn get(it: *Call) !Value {
            const box = try Box.of(it.bridge, it.id) orelse return members.number(0);
            if (isViewport(it)) switch (side) {
                .width => return .{ .number = box.page.tree.viewport_width },
                .height => return .{ .number = box.page.tree.viewport_height },
                else => {},
            };
            if (box.isInline()) return members.number(0);
            const node = box.layout();
            return whole(switch (side) {
                .top => node.style.border.top,
                .left => node.style.border.left,
                .width => node.geom.padding.w,
                .height => node.geom.padding.h,
            });
        }
    };
}

fn Offset(comptime side: Side) type {
    return struct {
        fn get(it: *Call) !Value {
            const box = try Box.of(it.bridge, it.id) orelse return members.number(0);
            if ((side == .left or side == .top) and it.id == it.dom().body_id) return members.number(0);
            const a = it.bridge.allocator;
            const rects = try client_rects.ofBox(a, box.page, box.id, .document);
            defer a.free(rects);
            try it.vm.chargeElements(rects.len);
            const start: [2]f32 = if (side == .left or side == .top) try offsetStart(it, box) else .{ 0, 0 };
            return whole(switch (side) {
                .left => rects[0].x - start[0],
                .top => rects[0].y - start[1],
                .width => client_rects.around(rects, .all).w,
                .height => client_rects.around(rects, .all).h,
            });
        }
    };
}

fn offsetParent(it: *Call) !Value {
    const box = try Box.of(it.bridge, it.id) orelse return .null_val;
    return try it.wrap(try offsetParentOf(it, box));
}

/// CSSOM View, section 7: the nearest element above that is positioned, or a cell or table for one
/// that is not, or the body.
fn offsetParentOf(it: *const Call, box: Box) !NodeId {
    const doc = it.dom();
    if (it.id == doc.body_id or it.id == doc.html_id) return none;
    const own = box.layout().style.position;
    var steps: usize = 0;
    var cur = doc.get(it.id).?.parent;
    while (doc.get(cur)) |node| : (cur = if (node.isShadowRoot()) node.shadow_host else node.parent) {
        steps += 1;
        if (node.isShadowRoot()) continue;
        if (node.kind != .element) break;
        const above = box.page.boxes.get(cur) orelse continue;
        const style = &box.page.tree.nodes.items[above].style;
        const is_transformed = if (box.page.nodeExtra(above)) |extra| !extra.transforms.isEmpty() else false;
        if (is_transformed or style.establishesFixedContainingBlock()) break;
        if (own == .fixed) continue;
        if (cur == doc.body_id or style.position != .static) break;
        if (own != .static) continue;
        if (std.mem.eql(u8, node.tag, "td") or std.mem.eql(u8, node.tag, "th") or std.mem.eql(u8, node.tag, "table")) break;
    }
    try it.vm.chargeElements(4 * steps);
    const found = doc.get(cur) orelse return none;
    return if (found.kind == .element) cur else none;
}

/// Where the offsets of the element of `it` count from.
fn offsetStart(it: *const Call, box: Box) ![2]f32 {
    const parent = try offsetParentOf(it, box);
    if (parent == none) return .{ 0, 0 };
    const node = &box.page.tree.nodes.items[box.page.boxes.get(parent) orelse return .{ 0, 0 }];
    if (parent == it.dom().body_id) {
        // The body only counts if it is positioned, and then with its border.
        return if (node.style.position == .static) .{ 0, 0 } else .{ node.geom.border.x, node.geom.border.y };
    }
    return .{ node.geom.padding.x, node.geom.padding.y };
}

fn ScrollSize(comptime axis: usize) type {
    return struct {
        fn get(it: *Call) !Value {
            const box = try Box.of(it.bridge, it.id) orelse return members.number(0);
            const tree = &box.page.tree;
            if (!isViewport(it) and box.isInline()) return members.number(0);
            const m = layout_mod.getScrollBoxMetrics(tree, if (isViewport(it)) 0 else box.id) orelse return members.number(0);
            return whole(if (axis == 0) m.scroll_width else m.scroll_height);
        }
    };
}

const Target = union(enum) {
    nothing,
    viewport,
    field,
    element,

    fn of(it: *const Call) Target {
        if (isViewport(it)) return .viewport;
        // In quirks mode the root element does not scroll.
        if (it.id == it.dom().html_id) return .nothing;
        return if (text_edit.isTextField(it.dom(), it.id)) .field else .element;
    }
};

fn position(it: *Call) ![2]f64 {
    switch (Target.of(it)) {
        .nothing => return .{ 0, 0 },
        .field => return text_selection.scrolled(it.bridge, it.id, .{ null, null }),
        .viewport => {
            const page = try pageOf(it.bridge) orelse return .{ 0, 0 };
            return positionOf(page, 0);
        },
        .element => {
            const box = try Box.of(it.bridge, it.id) orelse return .{ 0, 0 };
            return positionOf(box.page, box.id);
        },
    }
}

pub fn positionOf(page: *const PageContext, id: layout_mod.NodeId) [2]f64 {
    if (id >= page.tree.nodes.items.len) return .{ 0, 0 };
    const node = &page.tree.nodes.items[id];
    return .{ node.scroll_x, node.scroll_y };
}

fn scrollThis(it: *Call, to: [2]?f64) !void {
    switch (Target.of(it)) {
        .nothing => {},
        .field => _ = try text_selection.scrolled(it.bridge, it.id, .{ pixels(to[0]), pixels(to[1]) }),
        .viewport => try scrollBox(it.bridge, null, to),
        .element => if (it.dom().isConnected(it.id)) try scrollBox(it.bridge, it.id, to),
    }
}

/// Scrolls an element, or the document for null. An axis without a number stays.
pub fn scrollBox(bridge: *Bridge, node: ?NodeId, to: [2]?f64) !void {
    if (to[0] == null and to[1] == null) return;
    const scroll = bridge.host.scroll_box orelse return;
    try scroll(bridge.host.ctx, node, .{ pixels(to[0]), pixels(to[1]) });
}

/// Whole pixels, where a page can scroll to.
fn pixels(n: ?f64) ?f32 {
    return @floatCast(@round(std.math.clamp(n orelse return null, -1e9, 1e9)));
}

fn finite(n: f64) f64 {
    return if (std.math.isFinite(n)) n else 0;
}

fn Scrolled(comptime axis: usize) type {
    return struct {
        fn get(it: *Call) !Value {
            return .{ .number = (try position(it))[axis] };
        }

        fn set(it: *Call) !Value {
            var to: [2]?f64 = .{ null, null };
            to[axis] = finite(try it.vm.toNumber(it.arg(0)));
            try scrollThis(it, to);
            return .undefined;
        }
    };
}

/// What scrolls returns a promise: a fulfilled one, as everything is where it goes at once, or one
/// that is rejected with what `run` throws.
pub fn promised(comptime run: members.Fn) members.Fn {
    return struct {
        fn call(it: *Call) !Value {
            const promise = try it.vm.heap.newPromise();
            const held: struct { Value } = .{.{ .promise = promise }};
            const record = it.vm.hold(&held);
            it.vm.holds = &record;
            defer it.vm.holds = record.outer;
            if (run(it)) |_| {
                try it.vm.settlePromise(promise, true, .undefined);
            } else |err| {
                const failure = it.vm.mapNativeError(it.bridge.noteFailure(err));
                if (failure != error.JsException) return failure;
                const thrown = it.vm.thrown orelse .undefined;
                it.vm.thrown = null;
                try it.vm.settlePromise(promise, false, thrown);
            }
            return .{ .promise = promise };
        }
    }.call;
}

/// The arguments of `scroll`, `scrollTo` and `scrollBy`: two numbers, or an object with `left` and
/// `top`.
pub fn scrollArguments(it: *Call) ![2]?f64 {
    if (it.args.len == 1) switch (it.arg(0)) {
        .undefined, .null_val => return .{ null, null },
        .bool_val, .number, .string, .symbol, .bigint => return it.fail("TypeError", "The provided value is not of type 'ScrollToOptions'.", .{}),
        else => |options| {
            try readBehavior(it, options);
            const left = try it.vm.getNamed(options, "left");
            const x = if (left == .undefined) null else finite(try it.vm.toNumber(left));
            const top = try it.vm.getNamed(options, "top");
            return .{ x, if (top == .undefined) null else finite(try it.vm.toNumber(top)) };
        },
    };
    if (it.args.len == 0) return .{ null, null };
    const x = finite(try it.vm.toNumber(it.arg(0)));
    return .{ x, finite(try it.vm.toNumber(it.arg(1))) };
}

/// `behavior` must be one of its names. Everything scrolls at once.
fn readBehavior(it: *Call, options: Value) !void {
    _ = try readName(it, options, .{ "ScrollOptions", "behavior", "ScrollBehavior" }, enum { auto, instant, smooth });
}

/// The value of `words[1]` in a dictionary `words[0]`, which must be a name of the type `words[2]`.
fn readName(it: *Call, options: Value, comptime words: [3][]const u8, comptime Names: type) !?Names {
    const key = words[1];
    const given = try it.vm.getNamed(options, key);
    if (given == .undefined) return null;
    const text = (try it.vm.valueToString(given)).bytes;
    return std.meta.stringToEnum(Names, text) orelse
        it.fail("TypeError", "Failed to read the '{s}' property from '{s}': The provided value '{s}' is not a valid enum value of type {s}.", .{ key, words[0], text, words[2] });
}

fn scrollElementTo(it: *Call) !Value {
    try scrollThis(it, try scrollArguments(it));
    return .undefined;
}

fn scrollElementBy(it: *Call) !Value {
    const by = try scrollArguments(it);
    if (by[0] == null and by[1] == null) return .undefined;
    const now = try position(it);
    var to: [2]?f64 = .{ null, null };
    for (&to, by, now) |*axis, step, from| if (step) |d| {
        axis.* = from + d;
    };
    try scrollThis(it, to);
    return .undefined;
}

const Align = enum { start, center, end, nearest };

fn scrollIntoView(it: *Call) !Value {
    var how: [2]Align = .{ .nearest, .start };
    switch (it.arg(0)) {
        .undefined, .null_val => {},
        .bool_val => |to_top| if (!to_top) {
            how[1] = .end;
        },
        .number, .string, .symbol, .bigint => if (!it.arg(0).isTruthy()) {
            how[1] = .end;
        },
        else => |options| {
            try readBehavior(it, options);
            how[1] = try readName(it, options, .{ "ScrollIntoViewOptions", "block", "ScrollLogicalPosition" }, Align) orelse .start;
            how[0] = try readName(it, options, .{ "ScrollIntoViewOptions", "inline", "ScrollLogicalPosition" }, Align) orelse .nearest;
        },
    }
    var to: [2]Place = undefined;
    for (&to, how) |*axis, asked| axis.* = switch (asked) {
        inline else => |known| @field(Place, @tagName(known)),
    };
    _ = try scrollToShow(it.bridge, it.id, null, to);
    return .undefined;
}

/// Where a view shows what it scrolls to. `if_needed` puts what is out of sight in the middle.
pub const Place = enum { start, center, end, nearest, if_needed };

/// Scrolls everything around `id` that scrolls to show all of it, or only `part`, which starts where its
/// border does. False when it has no box.
pub fn scrollToShow(bridge: *Bridge, id: NodeId, part: ?Rect, how: [2]Place) !bool {
    const vm = &bridge.js.inner;
    var node: ?NodeId = id;
    while (node) |cur| {
        try vm.chargeElements(16);
        // Each scrolling moves the element, so its place is looked up again.
        const box = try Box.of(bridge, id) orelse return false;
        const container = try scrollerAbove(vm, box, cur) orelse break;
        const a = bridge.allocator;
        const rects = try client_rects.ofBox(a, box.page, box.id, .viewport);
        defer a.free(rects);
        var target = client_rects.around(rects, .not_empty);
        if (part) |own| target = .{ .x = target.x + own.x, .y = target.y + own.y, .w = own.w, .h = own.h };
        const tree = &box.page.tree;
        const view: Rect = if (container.box == 0)
            .{ .x = 0, .y = 0, .w = tree.viewport_width, .h = tree.viewport_height }
        else
            client_rects.shown(box.page, container.box, tree.nodes.items[container.box].geom.padding);
        const from = positionOf(box.page, container.box);
        const dx = distance(how[0], target.x, target.w, view.x, view.w);
        const dy = distance(how[1], target.y, target.h, view.y, view.h);
        if (dx != 0 or dy != 0) try scrollBox(bridge, container.node, .{ from[0] + dx, from[1] + dy });
        node = container.node;
    }
    return true;
}

const Scroller = struct {
    /// Null for the viewport.
    node: ?NodeId,
    box: layout_mod.NodeId,
};

/// The next box above `node` that scrolls. Null if nothing does, as for what is fixed.
fn scrollerAbove(vm: *js_mod.vm.Vm, box: Box, node: NodeId) !?Scroller {
    const page = box.page;
    const nodes = page.tree.nodes.items;
    var cur = page.boxes.get(node) orelse return null;
    while (cur < nodes.len) {
        var above = nodes[cur].parent;
        switch (nodes[cur].style.position) {
            .fixed => while (above < nodes.len and !nodes[above].style.establishesFixedContainingBlock()) {
                above = nodes[above].parent;
            },
            .absolute => while (above < nodes.len and !nodes[above].style.establishesAbsoluteContainingBlock(above == 0)) {
                above = nodes[above].parent;
            },
            else => {},
        }
        if (above >= nodes.len) return null;
        try vm.chargeElements(1);
        if (above == 0) return .{ .node = null, .box = 0 };
        const style = &nodes[above].style;
        if (style.overflow_x.isScrollContainer() or style.overflow_y.isScrollContainer()) {
            const live = engine_layout.resolveRenderHitToDom(page, page.layout_to_dom.items[above]) orelse return null;
            return .{ .node = live, .box = above };
        }
        cur = above;
    }
    return null;
}

/// How far a view has to scroll along an axis to show a target as asked.
fn distance(how: Place, start: f32, size: f32, view_start: f32, view_size: f32) f64 {
    const before = start - view_start;
    const after = start + size - (view_start + view_size);
    return switch (how) {
        .if_needed => distance(if ((after > 0 and after >= size) or (before < 0 and before <= -size)) .center else .nearest, start, size, view_start, view_size),
        .start => before,
        .end => after,
        .center => before + (size - view_size) / 2,
        .nearest => if ((before < 0 and after > 0) or (before >= 0 and after <= 0))
            0
        else if ((before < 0) == (size <= view_size)) before else after,
    };
}
