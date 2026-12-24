const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const DomEvent = dom_runtime_mod.Event;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const defineHostFn = host_fn_mod.defineHostFn;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

/// The event a running listener was called for. Listeners can nest, so these form a chain.
pub const ActiveEvent = struct {
    obj: *JsObject,
    event: *DomEvent,
    outer: ?*const ActiveEvent,
};

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    try defineHostFn(vm, "Event", self, jsEventCtor);
    try defineHostFn(vm, "StorageEvent", self, jsStorageEventCtor);

    const event_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, event_proto, "preventDefault", self, jsEventPreventDefault);
    try addHostMethod(vm, event_proto, "stopPropagation", self, jsEventStopPropagation);
    try addHostMethod(vm, event_proto, "stopImmediatePropagation", self, jsEventStopImmediatePropagation);
    self.event_proto = event_proto;

    const transfer_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, transfer_proto, "getData", self, jsTransferGetData);
    try addHostMethod(vm, transfer_proto, "setData", self, jsTransferSetData);
    try addHostMethod(vm, transfer_proto, "clearData", self, jsTransferClearData);
    try host_fn_mod.addHostAccessor(vm, transfer_proto, "types", self, transferTypes, null);
    self.data_transfer_proto = transfer_proto;
}

fn jsStorageEventCtor(vm_p: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(vm.object_proto);
    const type_str = if (args.len > 0) try vm.valueToString(args[0]) else try vm.heap.newString("storage");
    try obj.set(ha, "type", .{ .string = type_str });
    try obj.set(ha, "key", .null_val);
    try obj.set(ha, "oldValue", .null_val);
    try obj.set(ha, "newValue", .null_val);
    try obj.set(ha, "url", .{ .string = try vm.heap.newString("") });
    try obj.set(ha, "storageArea", .null_val);
    if (args.len > 1 and args[1] == .object) {
        const init_obj = args[1].object;
        if (init_obj.get("key")) |v| try obj.set(ha, "key", v);
        if (init_obj.get("oldValue")) |v| try obj.set(ha, "oldValue", v);
        if (init_obj.get("newValue")) |v| try obj.set(ha, "newValue", v);
        if (init_obj.get("url")) |v| try obj.set(ha, "url", v);
        if (init_obj.get("storageArea")) |v| try obj.set(ha, "storageArea", v);
    }
    return .{ .object = obj };
}

fn jsEventCtor(vm_p: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(vm.object_proto);
    const type_str = if (args.len > 0) try vm.valueToString(args[0]) else try vm.heap.newString("");
    var bubbles = true;
    var cancelable = true;
    if (args.len > 1 and args[1] == .object) {
        if (args[1].object.get("bubbles")) |b| bubbles = b.isTruthy();
        if (args[1].object.get("cancelable")) |c| cancelable = c.isTruthy();
    }
    try obj.set(ha, "type", .{ .string = type_str });
    try obj.set(ha, "bubbles", .{ .bool_val = bubbles });
    try obj.set(ha, "cancelable", .{ .bool_val = cancelable });
    try obj.set(ha, "defaultPrevented", .{ .bool_val = false });
    try obj.set(ha, "isTrusted", .{ .bool_val = false });
    return .{ .object = obj };
}

/// The event behind `this_val` while one of its listeners runs. An event object the page kept
/// after its dispatch no longer refers to anything.
fn activeEvent(ctx: ?*anyopaque, this_val: Value) ?*DomEvent {
    if (this_val != .object) return null;
    var cur = bridgeFromCtx(ctx).active_event;
    while (cur) |active| : (cur = active.outer) {
        if (active.obj == this_val.object) return active.event;
    }
    return null;
}

fn jsEventPreventDefault(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const ev = activeEvent(ctx, this_val) orelse return .undefined;
    ev.preventDefault();
    try this_val.object.set(vmFromOpaque(vm_p).heap.alloc(), "defaultPrevented", .{ .bool_val = ev.default_prevented });
    return .undefined;
}

fn jsEventStopPropagation(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    if (activeEvent(ctx, this_val)) |ev| ev.stopPropagation();
    return .undefined;
}

fn jsEventStopImmediatePropagation(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    if (activeEvent(ctx, this_val)) |ev| ev.stopImmediatePropagation();
    return .undefined;
}

/// The clipboard text behind a `clipboardData` object while its event is dispatched.
fn activeTransfer(ctx: ?*anyopaque, this_val: Value) ?*dom_runtime_mod.ClipboardData {
    if (this_val != .object) return null;
    var cur = bridgeFromCtx(ctx).active_event;
    while (cur) |active| : (cur = active.outer) {
        if (active.event.payload != .clipboard) continue;
        const transfer = active.obj.getOwn("clipboardData") orelse continue;
        if (transfer == .object and transfer.object == this_val.object) return active.event.payload.clipboard;
    }
    return null;
}

/// Only plain text is kept.
fn isPlainText(vm: *Vm, args: []const Value) !bool {
    if (args.len == 0) return false;
    const format = (try vm.valueToString(args[0])).bytes;
    return std.ascii.eqlIgnoreCase(format, "text") or std.ascii.eqlIgnoreCase(format, "text/plain") or
        std.ascii.startsWithIgnoreCase(format, "text/plain;");
}

fn transferTypes(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const types = try vm.heap.newArray();
    if (activeTransfer(ctx, this_val)) |data| if (data.has_text) {
        try types.items.append(vm.heap.alloc(), .{ .string = try bridgeFromCtx(ctx).internString("text/plain") });
    };
    return .{ .array = types };
}

fn jsTransferGetData(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const plain = try isPlainText(vm, args);
    const data = activeTransfer(ctx, this_val);
    return .{ .string = try vm.heap.newString(if (plain and data != null) data.?.text.items else "") };
}

fn jsTransferSetData(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len < 2 or !try isPlainText(vm, args)) return .undefined;
    const text = (try vm.valueToString(args[1])).bytes;
    const data = activeTransfer(ctx, this_val) orelse return .undefined;
    if (data.writable) try data.set(text);
    return .undefined;
}

fn jsTransferClearData(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    if (args.len > 0 and !try isPlainText(vmFromOpaque(vm_p), args)) return .undefined;
    const data = activeTransfer(ctx, this_val) orelse return .undefined;
    if (data.writable) data.clear();
    return .undefined;
}

fn setEventPayload(bridge: *Bridge, ev_obj: *JsObject, payload: dom_runtime_mod.EventPayload) !void {
    const vm = &bridge.js.inner;
    const ha = vm.heap.alloc();
    switch (payload) {
        .none => {},
        .pointer => |p| {
            const numbers = [_]struct { []const u8, f64 }{
                .{ "clientX", p.client_x },
                .{ "clientY", p.client_y },
                .{ "x", p.client_x },
                .{ "y", p.client_y },
                .{ "pageX", p.page_x },
                .{ "pageY", p.page_y },
                .{ "screenX", p.client_x },
                .{ "screenY", p.client_y },
                .{ "deltaX", p.delta_x },
                .{ "deltaY", p.delta_y },
                .{ "button", @floatFromInt(p.button) },
                .{ "buttons", @floatFromInt(p.buttons) },
                .{ "detail", @floatFromInt(p.click_count) },
                .{ "pointerId", @floatFromInt(p.pointer_id) },
            };
            for (numbers) |entry| try ev_obj.set(ha, entry[0], .{ .number = entry[1] });
            try ev_obj.set(ha, "pointerType", .{ .string = try bridge.internString(p.pointer_type) });
            try setEventModifiers(vm, ev_obj, p.modifiers);
        },
        .key => |k| {
            try ev_obj.set(ha, "key", .{ .string = try bridge.internString(k.key) });
            try ev_obj.set(ha, "code", .{ .string = try bridge.internString(k.code) });
            try ev_obj.set(ha, "location", .{ .number = @floatFromInt(k.location) });
            try ev_obj.set(ha, "repeat", .{ .bool_val = k.repeat });
            try setEventModifiers(vm, ev_obj, k.modifiers);
        },
        .text_input => |t| {
            try ev_obj.set(ha, "data", if (t.data) |d| .{ .string = try bridge.internString(d) } else .null_val);
            try ev_obj.set(ha, "inputType", .{ .string = try bridge.internString(t.input_type) });
        },
        .clipboard => {
            const transfer = ev_obj.getOwn("clipboardData") orelse Value{ .object = try vm.heap.newObject(bridge.data_transfer_proto) };
            try ev_obj.set(ha, "clipboardData", transfer);
        },
    }
}

fn setEventModifiers(vm: *Vm, ev_obj: *JsObject, modifiers: dom_runtime_mod.Modifiers) !void {
    const ha = vm.heap.alloc();
    try ev_obj.set(ha, "altKey", .{ .bool_val = modifiers.alt });
    try ev_obj.set(ha, "ctrlKey", .{ .bool_val = modifiers.ctrl });
    try ev_obj.set(ha, "metaKey", .{ .bool_val = modifiers.meta });
    try ev_obj.set(ha, "shiftKey", .{ .bool_val = modifiers.shift });
}

/// What scripts see as the target of an event at `node`.
pub fn targetValue(bridge: *Bridge, node: dom_runtime_mod.NodeId) !Value {
    if (node == bridge.dom.root) if (bridge.doc_obj) |document| return .{ .object = document };
    return bridge.wrapNode(node);
}

pub fn setEventFields(bridge: *Bridge, ev_obj: *JsObject, event: *const DomEvent, current_target: Value) !void {
    const ha = bridge.js.inner.heap.alloc();
    try ev_obj.set(ha, "type", .{ .string = try bridge.internString(event.type_name) });
    try ev_obj.set(ha, "bubbles", .{ .bool_val = event.bubbles });
    try ev_obj.set(ha, "cancelable", .{ .bool_val = event.cancelable });
    try ev_obj.set(ha, "defaultPrevented", .{ .bool_val = event.default_prevented });
    try ev_obj.set(ha, "isTrusted", .{ .bool_val = event.is_trusted });
    try setEventPayload(bridge, ev_obj, event.payload);
    try ev_obj.set(ha, "target", try targetValue(bridge, event.target));
    try ev_obj.set(ha, "currentTarget", current_target);
}

/// Reserves room for the fields that `setEventFields` writes: the JS heap keeps every array that
/// grew, so adding them one by one costs several times their size.
pub fn newEventObject(bridge: *Bridge, payload: dom_runtime_mod.EventPayload) !*JsObject {
    const heap = &bridge.js.inner.heap;
    const ev_obj = try heap.newObject(bridge.event_proto);
    const field_count: usize = switch (payload) {
        .none => 7,
        .pointer => 26,
        .key => 15,
        .text_input => 9,
        .clipboard => 8,
    };
    try ev_obj.props.ensureTotalCapacityPrecise(heap.alloc(), field_count);
    return ev_obj;
}
