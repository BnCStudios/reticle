//! Event objects: what every event says of itself, and how those of the browser are made.
//! `event_classes.zig` has what the subclasses add.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const data_transfer = @import("data_transfer.zig");
const event_classes = @import("event_classes.zig");
const host_fn_mod = @import("host_fn.zig");
const legacy_keys = @import("legacy_keys.zig");
const members = @import("members.zig");
const performance = @import("performance.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const DomEvent = dom_runtime_mod.Event;
const Interface = @import("interface_names.zig").Interface;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const accessor = members.accessor;
const boolean = members.boolean;
const getter = members.getter;
const method = members.method;
const none = dom_runtime_mod.none;

/// What an event object is, whatever its prototype and its properties are now.
pub const State = struct {
    /// Its interface when it was made, which says what its prototype can ask it.
    class: Interface = .Event,
    /// Null until an event of `createEvent` is initialized.
    type_name: ?*JsString = null,
    bubbles: bool = false,
    cancelable: bool = false,
    composed: bool = false,
    is_prevented: bool = false,
    is_trusted: bool = false,
    /// Script stopped it before it was dispatched.
    is_stopped: bool = false,
    /// The browser made it, and no listener has seen it.
    is_new: bool = false,
    /// When it was made, in milliseconds since the document began.
    time: f64 = 0,
    target: Value = .null_val,
    /// Its `relatedTarget` as it was made. During a dispatch that depends on who asks.
    related: Value = .null_val,
    /// The members of its class that have another value than usual.
    fields: ?*JsObject = null,
    /// The world that has the object, and the object of the same event for another one, which has a next
    /// one in turn.
    world: u32 = 0,
    elsewhere: ?*JsObject = null,
    /// Its `clipboardData`, whatever script makes of that property.
    transfer: ?*JsObject = null,

    pub fn field(self: *const State, name: []const u8) ?Value {
        return (self.fields orelse return null).getOwn(name);
    }

    pub fn setField(self: *State, vm: *Vm, name: []const u8, val: Value) !void {
        if (self.fields == null) self.fields = try vm.heap.newObject(null);
        try self.fields.?.set(vm.heap.alloc(), name, val);
    }

    pub fn forget(self: *State, names: []const []const u8) void {
        const fields = self.fields orelse return;
        for (names) |name| _ = fields.delete(name);
    }
};

const Events = js_mod.internal.Slot(State, "Event");

/// An error as `window.onerror` hears of it.
pub const Report = struct {
    message: *JsString,
    filename: *JsString,
    line: f64 = 0,
    column: f64 = 0,
    @"error": Value = .null_val,
};

/// The event a running listener was called for. Listeners can nest, so these form a chain.
pub const ActiveEvent = struct {
    obj: *JsObject,
    event: *DomEvent,
    /// Its target if that is neither a node nor the window.
    plain: ?Value = null,
    outer: ?*const ActiveEvent,
};

pub const event: []const members.Member = &.{
    getter("type", typeName),
    getter("target", target),
    getter("srcElement", target),
    getter("currentTarget", currentTarget),
    getter("eventPhase", phase),
    getter("bubbles", flag("bubbles")),
    getter("cancelable", flag("cancelable")),
    getter("composed", flag("composed")),
    getter("defaultPrevented", flag("is_prevented")),
    getter("timeStamp", timeStamp),
    accessor("returnValue", returnValue, setReturnValue),
    accessor("cancelBubble", isStopped, cancelBubble),
    method("composedPath", 0, composedPath),
    method("preventDefault", 0, preventDefault),
    method("stopPropagation", 0, stopPropagation),
    method("stopImmediatePropagation", 0, stopImmediatePropagation),
    method("initEvent", 1, event_classes.initializer(.Event, &.{})),
};

pub const constants: []const members.Member = &.{
    members.constant("NONE", 0),
    members.constant("CAPTURING_PHASE", 1),
    members.constant("AT_TARGET", 2),
    members.constant("BUBBLING_PHASE", 3),
};

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    // Each event has the same `isTrusted` as a property of its own.
    const model = try vm.heap.newObject(null);
    const read = try vm.heap.newBuiltin("get isTrusted", host_fn_mod.guarded(isTrusted), self, 0);
    _ = try model.defineProperty(vm.heap.alloc(), "isTrusted", .{ .has_get = true, .getter = .{ .native_fn = read }, .has_enumerable = true, .enumerable = true });
    self.event_model = model;
    try data_transfer.install(self);
}

pub fn isObject(val: Value) bool {
    return switch (val) {
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol => false,
        else => true,
    };
}

pub fn isEvent(val: Value) bool {
    return Events.of(val) != null;
}

/// Whether `val` is an event of this class or of one that inherits from it.
pub fn isOf(val: Value, class: Interface) bool {
    return (Events.of(val) orelse return false).class.is(class);
}

/// `obj` is an event.
pub fn stateOf(obj: *JsObject) *State {
    return Events.of(.{ .object = obj }).?;
}

pub fn create(bridge: *Bridge, proto: *JsObject, state: State) !*JsObject {
    const vm = &bridge.js.inner;
    const before = bridge.enter();
    defer bridge.leave(before);
    const obj = (try Events.create(vm, proto, state)).object;
    stateOf(obj).time = performance.current(bridge);
    stateOf(obj).world = bridge.world;
    try obj.props.ensureTotalCapacityPrecise(vm.heap.alloc(), 1);
    obj.props.appendAssumeCapacity(bridge.event_model.?.props.items[0]);
    return obj;
}

/// The object of the event of `first` for the world of `bridge`, which is made when it asks first. It
/// says the same, but nothing that script put on the event or into it goes from one world to another.
pub fn inWorld(bridge: *Bridge, first: *JsObject, from: *const DomEvent) !*JsObject {
    var cur = first;
    while (true) {
        const state = stateOf(cur);
        if (state.world == bridge.world) return cur;
        cur = state.elsewhere orelse break;
    }
    const known = stateOf(first);
    const window = bridge.at(from.target);
    const obj = if (from.payload != .none) try newEventObject(window, from.payload) else obj: {
        const made = try create(window, try window.interfacePrototype(known.class), .{
            .class = known.class,
            .type_name = known.type_name,
            .bubbles = known.bubbles,
            .cancelable = known.cancelable,
            .composed = known.composed,
            .is_trusted = known.is_trusted,
            .is_new = known.is_new,
        });
        const fields = known.fields orelse break :obj made;
        for (fields.props.items) |field| switch (field.val) {
            .bool_val, .number, .string, .null_val => try stateOf(made).setField(&bridge.js.inner, field.key, field.val),
            else => {},
        };
        break :obj made;
    };
    stateOf(cur).elsewhere = obj;
    return obj;
}

/// The event behind `obj` while one of its listeners runs. An event object the page kept
/// after its dispatch no longer refers to anything.
fn activeOf(bridge: *Bridge, obj: *JsObject) ?*const ActiveEvent {
    var cur = bridge.shared.active_event;
    while (cur) |active| : (cur = active.outer) if (active.obj == obj) return active;
    return null;
}

pub fn isActive(bridge: *Bridge, obj: *JsObject) bool {
    return activeOf(bridge, obj) != null;
}

fn typeName(it: *Call) !Value {
    return if (stateOf(it.object()).type_name) |known| .{ .string = known } else try it.shared("");
}

fn target(it: *Call) !Value {
    return stateOf(it.object()).target;
}

fn flag(comptime name: []const u8) members.Fn {
    return struct {
        fn get(it: *Call) anyerror!Value {
            return boolean(@field(stateOf(it.object()), name));
        }
    }.get;
}

fn isTrusted(vm: *anyopaque, _: ?*anyopaque, this: Value, _: []const Value) anyerror!Value {
    const state = Events.of(this) orelse return host_fn_mod.vmFromOpaque(vm).throwJsError("TypeError", "Illegal invocation");
    return boolean(state.is_trusted);
}

fn currentTarget(it: *Call) !Value {
    const active = activeOf(it.bridge, it.object()) orelse return .null_val;
    return active.plain orelse try targetValue(it.bridge, active.event.current_target);
}

pub fn relatedTarget(it: *Call) !Value {
    if (activeOf(it.bridge, it.object())) |active| if (active.event.related_target != none) return try targetValue(it.bridge, active.event.related_target);
    return stateOf(it.object()).related;
}

fn phase(it: *Call) !Value {
    const active = activeOf(it.bridge, it.object()) orelse return .{ .number = 0 };
    return members.number(@as(u8, switch (active.event.phase) {
        .none => 0,
        .capturing => 1,
        .at_target => 2,
        .bubbling => 3,
    }));
}

fn timeStamp(it: *Call) !Value {
    return .{ .number = stateOf(it.object()).time };
}

fn preventDefault(it: *Call) !Value {
    const state = stateOf(it.object());
    if (activeOf(it.bridge, it.object())) |active| {
        active.event.preventDefault();
        state.is_prevented = active.event.default_prevented;
        // A script may also cancel an event of its own before it dispatches it.
    } else if (!state.is_trusted and state.cancelable) state.is_prevented = true;
    return .undefined;
}

fn composedPath(it: *Call) !Value {
    const vm = it.vm;
    const out = try vm.heap.newArray();
    const active = activeOf(it.bridge, it.object()) orelse return .{ .array = out };
    if (active.plain) |plain| {
        try out.items.append(vm.heap.alloc(), plain);
        return .{ .array = out };
    }
    const path = active.event.composedPath();
    try vm.chargeElements(path.len);
    for (path) |node| try out.items.append(vm.heap.alloc(), try targetValue(it.bridge, node));
    return .{ .array = out };
}

fn stopPropagation(it: *Call) !Value {
    if (activeOf(it.bridge, it.object())) |active| active.event.stopPropagation() else stateOf(it.object()).is_stopped = true;
    return .undefined;
}

fn stopImmediatePropagation(it: *Call) !Value {
    if (activeOf(it.bridge, it.object())) |active| active.event.stopImmediatePropagation() else stateOf(it.object()).is_stopped = true;
    return .undefined;
}

/// Whether nobody hears `obj`, because it was stopped before. That counts for one dispatch.
pub fn takeStopped(obj: *JsObject) bool {
    const state = stateOf(obj);
    defer state.is_stopped = false;
    return state.is_stopped;
}

fn isStopped(it: *Call) !Value {
    return boolean(if (activeOf(it.bridge, it.object())) |active| active.event.propagation_stopped else stateOf(it.object()).is_stopped);
}

fn cancelBubble(it: *Call) !Value {
    return if (it.arg(0).isTruthy()) try stopPropagation(it) else .undefined;
}

fn returnValue(it: *Call) !Value {
    return boolean(!stateOf(it.object()).is_prevented);
}

fn setReturnValue(it: *Call) !Value {
    return if (it.arg(0).isTruthy()) .undefined else try preventDefault(it);
}

pub fn reportOf(bridge: *Bridge, obj: *JsObject) !?Report {
    const state = Events.of(.{ .object = obj }) orelse return null;
    if (state.class != .ErrorEvent) return null;
    const none_said = try bridge.internString("");
    return .{
        .message = if (state.field("message")) |known| known.string else none_said,
        .filename = if (state.field("filename")) |known| known.string else none_said,
        .line = if (state.field("lineno")) |known| known.number else 0,
        .column = if (state.field("colno")) |known| known.number else 0,
        .@"error" = state.field("error") orelse .undefined,
    };
}

/// The `ErrorEvent` that the browser sends.
pub fn newErrorEvent(bridge: *Bridge, report: Report) !*JsObject {
    const obj = try newOf(bridge, .ErrorEvent);
    const vm = &bridge.js.inner;
    const state = stateOf(obj);
    try state.setField(vm, "message", .{ .string = report.message });
    try state.setField(vm, "filename", .{ .string = report.filename });
    try state.setField(vm, "error", report.@"error");
    if (report.line != 0) try state.setField(vm, "lineno", .{ .number = report.line });
    if (report.column != 0) try state.setField(vm, "colno", .{ .number = report.column });
    return obj;
}

/// The `PromiseRejectionEvent` that the browser sends.
pub fn newRejectionEvent(bridge: *Bridge, promise: *js_mod.value.JsPromise) !*JsObject {
    const obj = try newOf(bridge, .PromiseRejectionEvent);
    const state = stateOf(obj);
    try state.setField(&bridge.js.inner, "promise", .{ .promise = promise });
    try state.setField(&bridge.js.inner, "reason", promise.result);
    return obj;
}

/// The `MessageEvent` that a window sends another one. `source` is a window or null.
pub fn newMessageEvent(bridge: *Bridge, data: Value, origin: *JsString, source: Value) !*JsObject {
    const obj = try newOf(bridge, .MessageEvent);
    const state = stateOf(obj);
    try state.setField(&bridge.js.inner, "data", data);
    try state.setField(&bridge.js.inner, "origin", .{ .string = origin });
    try state.setField(&bridge.js.inner, "source", source);
    return obj;
}

/// What scripts see as the target of an event at `node`, which can be the window.
pub fn targetValue(bridge: *Bridge, node: dom_runtime_mod.NodeId) !Value {
    return if (dom_runtime_mod.isWindow(node)) .{ .object = bridge.at(node).window_obj.? } else bridge.wrapNode(node);
}

/// Shows the event as the listener that runs next sees it.
pub fn setEventFields(bridge: *Bridge, obj: *JsObject, from: *const DomEvent) !void {
    const state = stateOf(obj);
    state.is_prevented = from.default_prevented;
    if (state.is_new) {
        state.is_new = false;
        state.is_trusted = from.is_trusted;
        state.type_name = try bridge.internString(from.type_name);
        state.bubbles = from.bubbles;
        state.cancelable = from.cancelable;
        state.composed = from.composed;
        const class = if (from.payload == .pointer) event_classes.ofPointer(from.type_name) else event_classes.ofType(from.type_name);
        if (class) |known| if (state.class == .Event or state.class == .PointerEvent) {
            state.class = known;
            obj.proto = try bridge.at(from.target).interfacePrototype(known);
        };
        try setPayload(bridge, state, from);
    }
    state.target = try targetValue(bridge, from.target);
}

fn setPayload(bridge: *Bridge, state: *State, from: *const DomEvent) !void {
    const vm = &bridge.js.inner;
    if (from.payload != .none) {
        // An array that grows leaves garbage, which every event would add to.
        if (state.fields == null) state.fields = try vm.heap.newObject(null);
        try state.fields.?.props.ensureTotalCapacityPrecise(vm.heap.alloc(), if (from.payload == .pointer) 20 else 12);
        try state.setField(vm, "view", .{ .object = bridge.at(from.target).window_obj.? });
    }
    switch (from.payload) {
        .none => if (state.class == .SubmitEvent and from.detail == .integer) {
            try state.setField(vm, "submitter", try bridge.wrapNode(@intCast(from.detail.integer)));
        },
        .pointer => |p| {
            for ([_]struct { []const u8, f64 }{
                .{ "clientX", p.client_x },                    .{ "clientY", p.client_y },               .{ "screenX", p.client_x },
                .{ "screenY", p.client_y },                    .{ "deltaX", p.delta_x },                 .{ "deltaY", p.delta_y },
                .{ "button", @floatFromInt(p.button) },        .{ "buttons", @floatFromInt(p.buttons) }, .{ "detail", @floatFromInt(p.click_count) },
                .{ "pointerId", @floatFromInt(p.pointer_id) },
            }) |entry| if (entry[1] != 0) try state.setField(vm, entry[0], .{ .number = entry[1] });
            try state.setField(vm, "scrollX", .{ .number = p.page_x - p.client_x });
            try state.setField(vm, "scrollY", .{ .number = p.page_y - p.client_y });
            if (state.class == .PointerEvent) {
                try state.setField(vm, "isPrimary", boolean(true));
                if (p.buttons != 0) try state.setField(vm, "pressure", .{ .number = 0.5 });
            }
            try state.setField(vm, "pointerType", .{ .string = try bridge.internString(p.pointer_type) });
            try setModifiers(vm, state, p.modifiers);
        },
        .key => |k| {
            try state.setField(vm, "key", .{ .string = try bridge.internString(k.key) });
            try state.setField(vm, "code", .{ .string = try bridge.internString(k.code) });
            try state.setField(vm, "location", members.number(k.location));
            try state.setField(vm, "repeat", boolean(k.repeat));
            const is_character = std.mem.eql(u8, from.type_name, "keypress");
            const code = members.number(if (is_character) legacy_keys.characterOf(k.key) else legacy_keys.codeOf(k.key, k.code));
            try state.setField(vm, "keyCode", code);
            if (is_character) try state.setField(vm, "charCode", code);
            try setModifiers(vm, state, k.modifiers);
        },
        .text_input => |t| {
            if (t.data) |data| try state.setField(vm, "data", .{ .string = try bridge.internString(data) });
            try state.setField(vm, "inputType", .{ .string = try bridge.internString(t.input_type) });
        },
        .clipboard => {
            state.transfer = try data_transfer.create(bridge.at(from.target));
            try state.setField(vm, "clipboardData", .{ .object = state.transfer.? });
        },
    }
}

fn setModifiers(vm: *Vm, state: *State, modifiers: dom_runtime_mod.Modifiers) !void {
    if (modifiers.alt) try state.setField(vm, "altKey", boolean(true));
    if (modifiers.ctrl) try state.setField(vm, "ctrlKey", boolean(true));
    if (modifiers.meta) try state.setField(vm, "metaKey", boolean(true));
    if (modifiers.shift) try state.setField(vm, "shiftKey", boolean(true));
}

/// A new event of the browser, which has a type once its state says so.
pub fn newOf(bridge: *Bridge, interface: Interface) !*JsObject {
    return try create(bridge, try bridge.interfacePrototype(interface), .{ .class = interface, .is_trusted = true, .is_new = true });
}

/// The object of an event of the browser.
pub fn newEventObject(bridge: *Bridge, payload: dom_runtime_mod.EventPayload) !*JsObject {
    return try newOf(bridge, switch (payload) {
        .none => .Event,
        .pointer => .PointerEvent,
        .key => .KeyboardEvent,
        .text_input => .InputEvent,
        .clipboard => .ClipboardEvent,
    });
}
