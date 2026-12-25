const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const guard = @import("../guard.zig");
const host_fn_mod = @import("host_fn.zig");

const DomEvent = dom_runtime_mod.Event;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const Bridge = bridge_mod.Bridge;
const addHostAccessor = host_fn_mod.addHostAccessor;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const defineHostFn = host_fn_mod.defineHostFn;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

/// Marks the objects that a constructor here or a dispatch made, whatever their prototype is now.
const EventObject = js_mod.value.internal.Slot(struct {
    composed: bool = false,
    /// Its `clipboardData`, whatever script makes of that property.
    transfer: ?*JsObject = null,
}, "Event");

const Transfers = js_mod.value.internal.Slot(struct {}, "DataTransfer");

/// The event a running listener was called for. Listeners can nest, so these form a chain.
pub const ActiveEvent = struct {
    obj: *JsObject,
    event: *DomEvent,
    outer: ?*const ActiveEvent,
};

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    try defineHostFn(vm, "Event", self, jsEventCtor);
    try defineHostFn(vm, "CustomEvent", self, jsCustomEventCtor);
    try defineHostFn(vm, "StorageEvent", self, jsStorageEventCtor);

    const event_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, event_proto, "preventDefault", self, jsEventPreventDefault);
    try addHostMethod(vm, event_proto, "stopPropagation", self, jsEventStopPropagation);
    try addHostMethod(vm, event_proto, "stopImmediatePropagation", self, jsEventStopImmediatePropagation);
    try addHostMethod(vm, event_proto, "composedPath", self, jsEventComposedPath);
    // What only a few listeners read is no field, which every event would have to pay for.
    try addHostAccessor(vm, event_proto, "currentTarget", self, jsEventCurrentTarget, null);
    try addHostAccessor(vm, event_proto, "eventPhase", self, jsEventPhase, null);
    try addHostAccessor(vm, event_proto, "composed", self, jsEventComposed, null);
    try addHostAccessor(vm, event_proto, "relatedTarget", self, jsEventRelatedTarget, null);
    self.event_proto = event_proto;

    const transfer_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, transfer_proto, "getData", self, jsTransferGetData);
    try addHostMethod(vm, transfer_proto, "setData", self, jsTransferSetData);
    try addHostMethod(vm, transfer_proto, "clearData", self, jsTransferClearData);
    try host_fn_mod.addHostAccessor(vm, transfer_proto, "types", self, transferTypes, null);
    self.data_transfer_proto = transfer_proto;
}

fn jsStorageEventCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const obj = (try EventObject.create(vm, bridgeFromCtx(ctx).event_proto.?, .{})).object;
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

fn jsEventCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return .{ .object = try constructEvent(vmFromOpaque(vm_p), bridgeFromCtx(ctx), "Event", args) };
}

fn jsCustomEventCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const obj = try constructEvent(vm, bridgeFromCtx(ctx), "CustomEvent", args);
    const detail = if (args.len > 1 and !args[1].isNullish()) try vm.getNamed(args[1], "detail") else .undefined;
    try obj.set(vm.heap.alloc(), "detail", if (detail == .undefined) .null_val else detail);
    return .{ .object = obj };
}

fn constructEvent(vm: *Vm, bridge: *Bridge, comptime name: []const u8, args: []const Value) !*JsObject {
    if (args.len == 0) return vm.throwJsError("TypeError", "Failed to construct '" ++ name ++ "': 1 argument required, but only 0 present.");
    const type_str = try vm.valueToString(args[0]);
    const options: Value = if (args.len > 1) args[1] else .undefined;
    if (!options.isNullish() and !isObject(options)) {
        return vm.throwJsError("TypeError", "Failed to construct '" ++ name ++ "': The provided value is not of type '" ++ name ++ "Init'.");
    }
    const ha = vm.heap.alloc();
    const obj = (try EventObject.create(vm, bridge.event_proto.?, .{})).object;
    try obj.set(ha, "type", .{ .string = type_str });
    inline for (.{ "bubbles", "cancelable", "composed" }) |flag| {
        const val: Value = if (options.isNullish()) .undefined else try vm.getNamed(options, flag);
        if (comptime std.mem.eql(u8, flag, "composed")) {
            EventObject.of(.{ .object = obj }).?.composed = val.isTruthy();
        } else try obj.set(ha, flag, .{ .bool_val = val.isTruthy() });
    }
    try obj.set(ha, "defaultPrevented", .{ .bool_val = false });
    try obj.set(ha, "isTrusted", .{ .bool_val = false });
    try obj.set(ha, "target", .null_val);
    return obj;
}

pub fn isObject(val: Value) bool {
    return switch (val) {
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol => false,
        else => true,
    };
}

pub fn isEvent(val: Value) bool {
    return EventObject.of(val) != null;
}

pub fn isComposed(event: Value) bool {
    return if (EventObject.of(event)) |state| state.composed else false;
}

fn needEvent(vm: *Vm, this_val: Value) !void {
    if (!isEvent(this_val)) return vm.throwJsError("TypeError", "Illegal invocation");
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
    try needEvent(vmFromOpaque(vm_p), this_val);
    const prevented = if (activeEvent(ctx, this_val)) |ev| blk: {
        ev.preventDefault();
        break :blk ev.default_prevented;
    } else blk: {
        // A script may also cancel an event of its own before it dispatches it.
        if (flagOf(this_val.object, "isTrusted")) return .undefined;
        break :blk flagOf(this_val.object, "defaultPrevented") or flagOf(this_val.object, "cancelable");
    };
    try this_val.object.set(vmFromOpaque(vm_p).heap.alloc(), "defaultPrevented", .{ .bool_val = prevented });
    return .undefined;
}

pub fn flagOf(obj: *const JsObject, name: []const u8) bool {
    return if (obj.getOwn(name)) |val| val.isTruthy() else false;
}

fn jsEventComposedPath(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try needEvent(vm, this_val);
    const out = try vm.heap.newArray();
    const ev = activeEvent(ctx, this_val) orelse return .{ .array = out };
    const path = ev.composedPath();
    try vm.chargeElements(path.len);
    for (path) |node| try out.items.append(vm.heap.alloc(), try targetValue(bridge, node));
    if (ev.current_target == dom_runtime_mod.none or (path.len > 0 and path[path.len - 1] == bridge.dom.root)) {
        if (bridge.window_obj) |window| try out.items.append(vm.heap.alloc(), .{ .object = window });
    }
    return .{ .array = out };
}

fn jsEventCurrentTarget(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    try needEvent(vmFromOpaque(vm_p), this_val);
    const ev = activeEvent(ctx, this_val) orelse return .null_val;
    const bridge = bridgeFromCtx(ctx);
    // The window is no node: only its listeners run without one.
    if (ev.current_target == dom_runtime_mod.none) if (bridge.window_obj) |window| return .{ .object = window };
    return targetValue(bridge, ev.current_target);
}

fn jsEventPhase(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    try needEvent(vmFromOpaque(vm_p), this_val);
    const ev = activeEvent(ctx, this_val) orelse return .{ .number = 0 };
    return .{ .number = @floatFromInt(@as(u8, switch (ev.phase) {
        .none => 0,
        .capturing => 1,
        .at_target => 2,
        .bubbling => 3,
    })) };
}

fn jsEventComposed(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    try needEvent(vmFromOpaque(vm_p), this_val);
    return .{ .bool_val = isComposed(this_val) };
}

/// Only events of the mouse and of the focus have a `relatedTarget`.
fn jsEventRelatedTarget(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    try needEvent(vmFromOpaque(vm_p), this_val);
    const ev = activeEvent(ctx, this_val) orelse return .undefined;
    const has = ev.payload == .pointer or for ([_][]const u8{ "focus", "blur", "focusin", "focusout" }) |name| {
        if (std.mem.eql(u8, ev.type_name, name)) break true;
    } else false;
    if (!has or !ev.is_trusted) return .undefined;
    return if (ev.related_target == dom_runtime_mod.none) .null_val else targetValue(bridgeFromCtx(ctx), ev.related_target);
}

fn jsEventStopPropagation(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    try needEvent(vmFromOpaque(vm_p), this_val);
    if (activeEvent(ctx, this_val)) |ev| ev.stopPropagation();
    return .undefined;
}

fn jsEventStopImmediatePropagation(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    try needEvent(vmFromOpaque(vm_p), this_val);
    if (activeEvent(ctx, this_val)) |ev| ev.stopImmediatePropagation();
    return .undefined;
}

/// The clipboard text behind a `clipboardData` object while its event is dispatched.
fn activeTransfer(vm: *Vm, ctx: ?*anyopaque, this_val: Value) !?*dom_runtime_mod.ClipboardData {
    _ = try guard.receiver(vm, Transfers, this_val);
    const transfer = this_val.object;
    var cur = bridgeFromCtx(ctx).active_event;
    while (cur) |active| : (cur = active.outer) {
        if (active.event.payload != .clipboard) continue;
        const state = EventObject.of(.{ .object = active.obj }).?;
        if (state.transfer == transfer) return active.event.payload.clipboard;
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
    if (try activeTransfer(vm, ctx, this_val)) |data| if (data.has_text) {
        try types.items.append(vm.heap.alloc(), .{ .string = try bridgeFromCtx(ctx).internString("text/plain") });
    };
    return .{ .array = types };
}

fn jsTransferGetData(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Transfers, this_val);
    const plain = try isPlainText(vm, args);
    const data = try activeTransfer(vm, ctx, this_val);
    return .{ .string = try vm.heap.newString(if (plain and data != null) data.?.text.items else "") };
}

fn jsTransferSetData(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Transfers, this_val);
    if (args.len < 2 or !try isPlainText(vm, args)) return .undefined;
    const text = (try vm.valueToString(args[1])).bytes;
    const data = try activeTransfer(vm, ctx, this_val) orelse return .undefined;
    if (data.writable) try data.set(text);
    return .undefined;
}

fn jsTransferClearData(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Transfers, this_val);
    if (args.len > 0 and !try isPlainText(vm, args)) return .undefined;
    const data = try activeTransfer(vm, ctx, this_val) orelse return .undefined;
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
            const state = EventObject.of(.{ .object = ev_obj }).?;
            if (state.transfer == null) {
                state.transfer = (try Transfers.create(vm, bridge.data_transfer_proto.?, .{})).object;
                try ev_obj.set(ha, "clipboardData", .{ .object = state.transfer.? });
            }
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

pub fn setEventFields(bridge: *Bridge, ev_obj: *JsObject, event: *const DomEvent) !void {
    const ha = bridge.js.inner.heap.alloc();
    if (EventObject.of(.{ .object = ev_obj })) |state| state.composed = event.composed;
    try ev_obj.set(ha, "type", .{ .string = try bridge.internString(event.type_name) });
    try ev_obj.set(ha, "bubbles", .{ .bool_val = event.bubbles });
    try ev_obj.set(ha, "cancelable", .{ .bool_val = event.cancelable });
    try ev_obj.set(ha, "defaultPrevented", .{ .bool_val = event.default_prevented });
    try ev_obj.set(ha, "isTrusted", .{ .bool_val = event.is_trusted });
    try setEventPayload(bridge, ev_obj, event.payload);
    try ev_obj.set(ha, "target", try targetValue(bridge, event.target));
}

/// Reserves room for the fields that `setEventFields` writes: an array that grows leaves garbage,
/// so adding them one by one costs several times their size.
pub fn newEventObject(bridge: *Bridge, payload: dom_runtime_mod.EventPayload) !*JsObject {
    const heap = &bridge.js.inner.heap;
    const ev_obj = (try EventObject.create(&bridge.js.inner, bridge.event_proto.?, .{})).object;
    const field_count: usize = switch (payload) {
        .none => 6,
        .pointer => 25,
        .key => 14,
        .text_input => 8,
        .clipboard => 7,
    };
    try ev_obj.props.ensureTotalCapacityPrecise(heap.alloc(), field_count);
    return ev_obj;
}
