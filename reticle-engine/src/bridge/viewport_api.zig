//! The viewport for scripts: its size and scrolling on `window`, and which elements are at a point
//! of it (CSSOM View).

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const box_metrics = @import("box_metrics.zig");
const dom_runtime_mod = @import("dom_runtime");
const engine_layout = @import("../engine/layout.zig");
const frame_boxes = @import("../engine/frame_boxes.zig");
const host_fn_mod = @import("host_fn.zig");
const members = @import("members.zig");
const render_mod = @import("render");
const visual_viewport = @import("visual_viewport.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const Value = js_mod.Value;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const getter = members.getter;
const method = members.method;
const none = dom_runtime_mod.none;

pub const document: []const members.Member = &.{
    getter("scrollingElement", scrollingElement),
    method("elementFromPoint", 2, elementFromPoint),
    method("elementsFromPoint", 2, elementsFromPoint),
};

const window: []const members.Member = &.{
    method("scroll", 0, box_metrics.promised(scrollTo)),
    method("scrollTo", 0, box_metrics.promised(scrollTo)),
    method("scrollBy", 0, box_metrics.promised(scrollBy)),
    members.accessor("visualViewport", visual_viewport.ofWindow, replaceVisualViewport),
};

const sizes = .{
    .{ "innerWidth", Size(.width) },      .{ "innerHeight", Size(.height) },
    .{ "outerWidth", Size(.width) },      .{ "outerHeight", Size(.height) },
    .{ "scrollX", Position(0) },          .{ "scrollY", Position(1) },
    .{ "pageXOffset", Position(0) },      .{ "pageYOffset", Position(1) },
    .{ "screenX", Constant(0) },          .{ "screenY", Constant(0) },
    .{ "screenLeft", Constant(0) },       .{ "screenTop", Constant(0) },
    .{ "devicePixelRatio", Constant(1) },
};

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const target = self.window_obj.?;
    inline for (sizes) |entry| {
        try host_fn_mod.addHostAccessor(vm, target, entry[0], self, entry[1].get, Replaced(entry[0]).set);
    }
    try members.add(self, target, .Window, window);
}

/// `[Replaceable]`: assigning puts an ordinary property in the place of the accessor.
pub fn Replaced(comptime name: []const u8) type {
    return struct {
        pub fn set(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
            const vm = host_fn_mod.vmFromOpaque(vm_p);
            _ = try bridgeFromCtx(ctx).window_obj.?.defineProperty(vm.heap.alloc(), name, .{
                .has_value = true,
                .val = host_fn_mod.assigned(args),
                .has_writable = true,
                .writable = true,
                .has_enumerable = true,
                .enumerable = true,
                .has_configurable = true,
                .configurable = true,
            });
            return .undefined;
        }
    };
}

fn replaceVisualViewport(it: *Call) !Value {
    _ = try it.bridge.window_obj.?.defineProperty(it.vm.heap.alloc(), "visualViewport", .assigned(it.arg(0)));
    return .undefined;
}

fn sizeOf(bridge: *const Bridge) [2]f64 {
    return .{
        if (bridge.viewport_width_ptr) |w| @floatFromInt(w.*) else 0,
        if (bridge.viewport_height_ptr) |h| @floatFromInt(h.*) else 0,
    };
}

fn Size(comptime axis: enum { width, height }) type {
    return struct {
        fn get(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            if (!try frame_boxes.fitWindow(bridge)) return members.number(0);
            return .{ .number = sizeOf(bridge)[@backingInt(axis)] };
        }
    };
}

fn Position(comptime axis: usize) type {
    return struct {
        fn get(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
            const page = try box_metrics.pageOf(bridgeFromCtx(ctx)) orelse return members.number(0);
            return .{ .number = box_metrics.positionOf(page, 0)[axis] };
        }
    };
}

fn Constant(comptime number: f64) type {
    return struct {
        fn get(_: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
            return .{ .number = number };
        }
    };
}

fn scrollTo(it: *Call) !Value {
    try box_metrics.scrollBox(it.bridge, null, try box_metrics.scrollArguments(it));
    return .undefined;
}

fn scrollBy(it: *Call) !Value {
    const by = try box_metrics.scrollArguments(it);
    const page = try box_metrics.pageOf(it.bridge) orelse return .undefined;
    const now = box_metrics.positionOf(page, 0);
    var to: [2]?f64 = .{ null, null };
    for (&to, by, now) |*axis, distance, from| if (distance) |d| {
        axis.* = from + d;
    };
    try box_metrics.scrollBox(it.bridge, null, to);
    return .undefined;
}

/// Whether the document is in quirks mode, where the body stands for the viewport.
pub fn isQuirky(doc: *const dom_runtime_mod.Dom) bool {
    if (doc.typeOf(doc.root) != .html) return false;
    var cur = (doc.get(doc.root) orelse return true).first_child;
    while (doc.get(cur)) |node| : (cur = node.next_sibling) if (node.kind == .doctype) return false;
    return true;
}

fn scrollingElement(it: *Call) !Value {
    const doc = it.dom();
    if (it.id != doc.root) return .null_val;
    if (!isQuirky(doc)) return try it.wrap(doc.html_id);
    const body = doc.body_id;
    if (body == none or !std.mem.eql(u8, doc.get(body).?.tag, "body")) return .null_val;
    // A body that scrolls by itself is not what scrolls the document.
    const page = try box_metrics.pageOf(it.bridge) orelse return try it.wrap(body);
    const box = page.boxes.get(body) orelse return try it.wrap(body);
    const style = &page.tree.nodes.items[box].style;
    return if (style.overflow_x.isScrollContainer() or style.overflow_y.isScrollContainer()) .null_val else try it.wrap(body);
}

/// A point of the viewport. Null if it is outside, or `this` is a document that is not shown.
fn pointOf(it: *Call) !?[2]f32 {
    var out: [2]f32 = undefined;
    for (&out, 0..) |*to, i| {
        const n = try it.vm.toNumber(it.arg(i));
        if (!std.math.isFinite(n)) return it.fail("TypeError", "The provided double value is non-finite.", .{});
        to.* = @floatCast(std.math.clamp(n, -1e9, 1e9));
    }
    if (it.id != it.dom().root) return null;
    const size = sizeOf(it.bridge);
    return if (out[0] < 0 or out[1] < 0 or out[0] > size[0] or out[1] > size[1]) null else out;
}

fn elementFromPoint(it: *Call) !Value {
    const point = try pointOf(it) orelse return .null_val;
    const page = try box_metrics.pageOf(it.bridge) orelse return .null_val;
    try it.vm.chargeElements(page.render_list.commands.items.len);
    const hit = engine_layout.hitTestLaidOut(page, point[0], point[1]) orelse return try it.wrap(it.dom().html_id);
    return try it.wrap(dom_runtime_mod.shadow.retarget(it.dom(), hit, it.id));
}

fn elementsFromPoint(it: *Call) !Value {
    const vm = it.vm;
    const list = try vm.heap.newArray();
    const point = try pointOf(it) orelse return .{ .array = list };
    const page = try box_metrics.pageOf(it.bridge) orelse return .{ .array = list };
    try vm.chargeElements(page.render_list.commands.items.len);
    const a = it.bridge.allocator;
    const boxes = try render_mod.boxesAt(a, page, point[0], point[1]);
    defer a.free(boxes);
    var seen: std.AutoArrayHashMapUnmanaged(dom_runtime_mod.NodeId, void) = .empty;
    defer seen.deinit(a);
    for (boxes) |box| {
        const id = engine_layout.resolveRenderHitToDom(page, page.domNodeOf(box)) orelse continue;
        // A shadow tree is only known by its host.
        try seen.put(a, dom_runtime_mod.shadow.retarget(it.dom(), id, it.id), {});
    }
    // What is behind everything.
    if (it.dom().html_id != none) try seen.put(a, it.dom().html_id, {});
    const held: struct { Value } = .{.{ .array = list }};
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    for (seen.keys()) |id| try list.items.append(vm.heap.alloc(), try it.wrap(id));
    return .{ .array = list };
}
