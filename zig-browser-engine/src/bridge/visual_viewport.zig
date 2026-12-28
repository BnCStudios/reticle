//! `visualViewport`. The page is never zoomed by a pinch, so it is as large as the layout viewport and
//! moves with it.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const box_metrics = @import("box_metrics.zig");
const event_object = @import("event_object.zig");
const members_mod = @import("members.zig");
const plain_target = @import("plain_target.zig");

const Bridge = bridge_mod.Bridge;
const Call = members_mod.Call;
const JsObject = js_mod.value.JsObject;
const PlainTarget = plain_target.PlainTarget;
const Value = js_mod.Value;
const accessor = members_mod.accessor;
const getter = members_mod.getter;

const event_names = [_][]const u8{ "resize", "scroll", "scrollend" };

pub const Table = struct {
    object: ?*JsObject = null,
    /// `onresize` and so on.
    handlers: [event_names.len]Value = @splat(.null_val),
};

pub const members: []const members_mod.Member = &.{
    getter("offsetLeft", nothing),
    getter("offsetTop", nothing),
    getter("pageLeft", Position(0).get),
    getter("pageTop", Position(1).get),
    getter("width", Size(0).get),
    getter("height", Size(1).get),
    getter("scale", scale),
    accessor("onresize", Handler(0).get, Handler(0).set),
    accessor("onscroll", Handler(1).get, Handler(1).set),
    accessor("onscrollend", Handler(2).get, Handler(2).set),
};

pub fn ofWindow(it: *Call) !Value {
    const table = &it.bridge.interfaces.visual_viewport;
    if (table.object == null) table.object = (try PlainTarget.create(it.vm, try it.bridge.interfacePrototype(.VisualViewport), .{})).object;
    return .{ .object = table.object.? };
}

pub fn isViewport(bridge: *const Bridge, val: Value) bool {
    return val == .object and val.object == bridge.interfaces.visual_viewport.object;
}

fn nothing(_: *Call) !Value {
    return members_mod.number(0);
}

fn scale(_: *Call) !Value {
    return members_mod.number(1);
}

fn Position(comptime axis: usize) type {
    return struct {
        fn get(it: *Call) !Value {
            const page = try box_metrics.pageOf(it.bridge) orelse return members_mod.number(0);
            return .{ .number = box_metrics.positionOf(page, 0)[axis] };
        }
    };
}

fn Size(comptime axis: usize) type {
    return struct {
        fn get(it: *Call) !Value {
            const size = if (axis == 0) it.bridge.viewport_width_ptr else it.bridge.viewport_height_ptr;
            return members_mod.number(if (size) |known| known.* else 0);
        }
    };
}

fn Handler(comptime i: usize) type {
    return struct {
        fn get(it: *Call) !Value {
            return it.bridge.interfaces.visual_viewport.handlers[i];
        }

        fn set(it: *Call) !Value {
            const slot = &it.bridge.interfaces.visual_viewport.handlers[i];
            const list = &PlainTarget.of(it.this).?.listeners;
            if (slot.* != .null_val) try plain_target.remove(it.vm, list, event_names[i], slot.*, false);
            slot.* = if (it.arg(0).isCallable()) it.arg(0) else .null_val;
            if (slot.* != .null_val) try plain_target.add(it.bridge, list, .{
                .type_name = try it.bridge.internString(event_names[i]),
                .callback = slot.*,
                .capture = false,
                .once = false,
                .passive = false,
            });
            return .undefined;
        }
    };
}

/// Tells its listeners that the size of the viewport changed.
pub fn dispatchResize(bridge: *Bridge) !void {
    const object = bridge.interfaces.visual_viewport.object orelse return;
    const target: Value = .{ .object = object };
    const list = &PlainTarget.of(target).?.listeners;
    if (list.items.len == 0) return;
    const vm = &bridge.js.inner;
    bridge.js.resetInstructionCount();
    const event_obj = try event_object.newEventObject(bridge, .none);
    const held = .{ target, event_obj };
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    var event: dom_runtime_mod.Event = .{ .type_name = "resize", .bubbles = false, .is_trusted = true, .script_object = event_obj };
    try event_object.setEventFields(bridge, event_obj, &event);
    try event_obj.set(vm.heap.alloc(), "target", target);
    try plain_target.dispatch(bridge, list, target, event_obj, &event);
}
