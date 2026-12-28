//! The classes of events: what each adds to `Event`, as a table that its constructor, its accessors
//! and its old `init` method are made from.

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const box_metrics = @import("box_metrics.zig");
const event_object = @import("event_object.zig");
const event_values = @import("event_values.zig");
const host_fn_mod = @import("host_fn.zig");
const members = @import("members.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const Field = event_values.Field;
const Interface = @import("interface_names.zig").Interface;
const JsObject = js_mod.value.JsObject;
const Member = members.Member;
const State = event_object.State;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const constant = members.constant;
const getter = members.getter;
const method = members.method;
const stateOf = event_object.stateOf;

const Class = struct {
    interface: Interface,
    /// In the order in which the constructor reads them.
    fields: []const Field = &.{},
    more: []const Member = &.{},
    constants: []const Member = &.{},
    /// How many arguments its constructor needs. None can be made without any.
    length: u8 = 1,
};

const modifiers = [_]Field{
    .{ .name = "altKey", .kind = .flag },
    .{ .name = "ctrlKey", .kind = .flag },
    .{ .name = "metaKey", .kind = .flag },
    .{ .name = "modifierAltGraph", .kind = .flag, .is_hidden = true },
    .{ .name = "modifierCapsLock", .kind = .flag, .is_hidden = true },
    .{ .name = "modifierFn", .kind = .flag, .is_hidden = true },
    .{ .name = "modifierNumLock", .kind = .flag, .is_hidden = true },
    .{ .name = "modifierScrollLock", .kind = .flag, .is_hidden = true },
    .{ .name = "modifierSymbol", .kind = .flag, .is_hidden = true },
    .{ .name = "shiftKey", .kind = .flag },
};
const modifier_state = method("getModifierState", 1, getModifierState);

const view: Field = .{ .name = "view", .kind = .window };
const detail: Field = .{ .name = "detail", .kind = .long };
const related_target: Field = .{ .name = "relatedTarget", .kind = .target, .is_hidden = true };
const text_data: Field = .{ .name = "data", .kind = .text };

const classes = [_]Class{
    .{ .interface = .Event, .more = event_object.event, .constants = event_object.constants },
    .{ .interface = .UIEvent, .fields = &.{ detail, view }, .more = &.{
        getter("which", which),
        method("initUIEvent", 1, initializer(.UIEvent, &.{ view, detail })),
    } },
    .{ .interface = .MouseEvent, .fields = &(modifiers ++ [_]Field{
        .{ .name = "button", .kind = .short },
        .{ .name = "buttons", .kind = .ushort },
        .{ .name = "clientX", .kind = .coordinate },
        .{ .name = "clientY", .kind = .coordinate },
        .{ .name = "movementX", .kind = .long },
        .{ .name = "movementY", .kind = .long },
        related_target,
        .{ .name = "screenX", .kind = .coordinate },
        .{ .name = "screenY", .kind = .coordinate },
    }), .more = &.{
        getter("relatedTarget", event_object.relatedTarget),
        getter("x", Place("clientX", 0, .client).get),
        getter("y", Place("clientY", 1, .client).get),
        getter("pageX", Place("clientX", 0, .page).get),
        getter("pageY", Place("clientY", 1, .page).get),
        getter("layerX", Place("clientX", 0, .page).get),
        getter("layerY", Place("clientY", 1, .page).get),
        getter("offsetX", Place("clientX", 0, .target).get),
        getter("offsetY", Place("clientY", 1, .target).get),
        modifier_state,
        method("initMouseEvent", 1, initializer(.MouseEvent, &.{
            view,
            detail,
            .{ .name = "screenX", .kind = .long },
            .{ .name = "screenY", .kind = .long },
            .{ .name = "clientX", .kind = .long },
            .{ .name = "clientY", .kind = .long },
            .{ .name = "ctrlKey", .kind = .flag },
            .{ .name = "altKey", .kind = .flag },
            .{ .name = "shiftKey", .kind = .flag },
            .{ .name = "metaKey", .kind = .flag },
            .{ .name = "button", .kind = .short },
            related_target,
        })),
    } },
    .{ .interface = .WheelEvent, .fields = &.{
        .{ .name = "deltaMode", .kind = .ulong },
        .{ .name = "deltaX", .kind = .double },
        .{ .name = "deltaY", .kind = .double },
        .{ .name = "deltaZ", .kind = .double },
    }, .constants = &.{ constant("DOM_DELTA_PIXEL", 0), constant("DOM_DELTA_LINE", 1), constant("DOM_DELTA_PAGE", 2) } },
    .{ .interface = .PointerEvent, .fields = &.{
        .{ .name = "height", .kind = .double, .usual = 1 },
        .{ .name = "isPrimary", .kind = .flag },
        .{ .name = "pointerId", .kind = .long },
        .{ .name = "pointerType", .kind = .text },
        .{ .name = "pressure", .kind = .float },
        .{ .name = "tangentialPressure", .kind = .float },
        .{ .name = "tiltX", .kind = .long },
        .{ .name = "tiltY", .kind = .long },
        .{ .name = "twist", .kind = .long },
        .{ .name = "width", .kind = .double, .usual = 1 },
    }, .more = &.{ method("getCoalescedEvents", 0, nothing), method("getPredictedEvents", 0, nothing) } },
    .{ .interface = .DragEvent, .fields = &.{.{ .name = "dataTransfer", .kind = .transfer }} },
    .{
        .interface = .KeyboardEvent,
        .fields = &(modifiers ++ [_]Field{
            .{ .name = "charCode", .kind = .ulong },
            .{ .name = "code", .kind = .text },
            .{ .name = "isComposing", .kind = .flag },
            .{ .name = "key", .kind = .text },
            .{ .name = "keyCode", .kind = .ulong },
            .{ .name = "location", .kind = .ulong },
            .{ .name = "repeat", .kind = .flag },
        }),
        .more = &.{
            modifier_state,
            method("initKeyboardEvent", 1, initializer(.KeyboardEvent, &.{
                view,
                // The identifier of a key, which is not its `key`.
                .{ .name = "keyIdentifier", .kind = .text },
                .{ .name = "location", .kind = .ulong },
                .{ .name = "ctrlKey", .kind = .flag },
                .{ .name = "altKey", .kind = .flag },
                .{ .name = "shiftKey", .kind = .flag },
                .{ .name = "metaKey", .kind = .flag },
            })),
        },
        .constants = &.{
            constant("DOM_KEY_LOCATION_STANDARD", 0),
            constant("DOM_KEY_LOCATION_LEFT", 1),
            constant("DOM_KEY_LOCATION_RIGHT", 2),
            constant("DOM_KEY_LOCATION_NUMPAD", 3),
        },
    },
    .{ .interface = .FocusEvent, .fields = &.{related_target}, .more = &.{getter("relatedTarget", event_object.relatedTarget)} },
    .{ .interface = .InputEvent, .fields = &.{
        .{ .name = "data", .kind = .nullable_text },
        .{ .name = "dataTransfer", .kind = .transfer },
        .{ .name = "inputType", .kind = .text },
        .{ .name = "isComposing", .kind = .flag },
    }, .more = &.{method("getTargetRanges", 0, nothing)} },
    .{ .interface = .CompositionEvent, .fields = &.{text_data}, .more = &.{
        method("initCompositionEvent", 1, initializer(.CompositionEvent, &.{ view, text_data })),
    } },
    .{ .interface = .TextEvent, .fields = &.{text_data}, .length = 0, .more = &.{
        method("initTextEvent", 1, initializer(.TextEvent, &.{ view, text_data })),
    } },
    .{ .interface = .AnimationEvent, .fields = &.{
        .{ .name = "animationName", .kind = .text },
        .{ .name = "elapsedTime", .kind = .double },
        .{ .name = "pseudoElement", .kind = .text },
    } },
    .{ .interface = .TransitionEvent, .fields = &.{
        .{ .name = "elapsedTime", .kind = .double },
        .{ .name = "propertyName", .kind = .text },
        .{ .name = "pseudoElement", .kind = .text },
    } },
    .{ .interface = .ProgressEvent, .fields = &.{
        .{ .name = "lengthComputable", .kind = .flag },
        .{ .name = "loaded", .kind = .double },
        .{ .name = "total", .kind = .double },
    } },
    .{ .interface = .CloseEvent, .fields = &.{
        .{ .name = "code", .kind = .ushort },
        .{ .name = "reason", .kind = .text },
        .{ .name = "wasClean", .kind = .flag },
    } },
    .{ .interface = .MessageEvent, .fields = &.{
        .{ .name = "data", .kind = .any },
        .{ .name = "lastEventId", .kind = .text },
        .{ .name = "origin", .kind = .text },
        .{ .name = "ports", .kind = .ports },
        .{ .name = "source", .kind = .target },
    }, .more = &.{method("initMessageEvent", 1, initializer(.MessageEvent, &.{
        .{ .name = "data", .kind = .any },
        .{ .name = "origin", .kind = .text },
        .{ .name = "lastEventId", .kind = .text },
        .{ .name = "source", .kind = .target },
        .{ .name = "ports", .kind = .ports },
    }))} },
    .{ .interface = .HashChangeEvent, .fields = &.{ .{ .name = "newURL", .kind = .text }, .{ .name = "oldURL", .kind = .text } } },
    .{ .interface = .PageTransitionEvent, .fields = &.{.{ .name = "persisted", .kind = .flag }} },
    .{ .interface = .PopStateEvent, .fields = &.{ .{ .name = "hasUAVisualTransition", .kind = .flag }, .{ .name = "state", .kind = .any } } },
    .{ .interface = .PromiseRejectionEvent, .fields = &.{
        .{ .name = "promise", .kind = .promise, .is_required = true },
        .{ .name = "reason", .kind = .any_or_undefined },
    }, .length = 2 },
    .{ .interface = .SubmitEvent, .fields = &.{.{ .name = "submitter", .kind = .html_element }} },
    .{ .interface = .FormDataEvent, .fields = &.{.{ .name = "formData", .kind = .form_data, .is_required = true }}, .length = 2 },
    .{ .interface = .ToggleEvent, .fields = &.{ .{ .name = "newState", .kind = .text }, .{ .name = "oldState", .kind = .text }, .{ .name = "source", .kind = .element } } },
    .{ .interface = .TrackEvent, .fields = &.{.{ .name = "track", .kind = .any }} },
    .{ .interface = .ErrorEvent, .fields = &.{
        .{ .name = "colno", .kind = .ulong },
        .{ .name = "error", .kind = .any_or_undefined },
        .{ .name = "filename", .kind = .text },
        .{ .name = "lineno", .kind = .ulong },
        .{ .name = "message", .kind = .text },
    } },
    .{ .interface = .StorageEvent, .fields = &.{
        .{ .name = "key", .kind = .nullable_text },
        .{ .name = "newValue", .kind = .nullable_text },
        .{ .name = "oldValue", .kind = .nullable_text },
        .{ .name = "storageArea", .kind = .storage },
        .{ .name = "url", .kind = .text },
    }, .more = &.{method("initStorageEvent", 1, initializer(.StorageEvent, &.{
        .{ .name = "key", .kind = .nullable_text },
        .{ .name = "oldValue", .kind = .nullable_text },
        .{ .name = "newValue", .kind = .nullable_text },
        .{ .name = "url", .kind = .text },
        .{ .name = "storageArea", .kind = .storage },
    }))} },
    .{ .interface = .CustomEvent, .fields = &.{.{ .name = "detail", .kind = .any }}, .more = &.{
        method("initCustomEvent", 1, initializer(.CustomEvent, &.{.{ .name = "detail", .kind = .any }})),
    } },
    .{ .interface = .BeforeUnloadEvent, .length = 0, .more = &.{members.accessor("returnValue", leaveMessage, setLeaveMessage)} },
    .{ .interface = .CommandEvent, .fields = &.{ .{ .name = "command", .kind = .text }, .{ .name = "source", .kind = .element } } },
    .{ .interface = .ClipboardEvent, .fields = &.{.{ .name = "clipboardData", .kind = .transfer }} },
    .{ .interface = .DeviceMotionEvent, .fields = &.{
        .{ .name = "acceleration", .kind = .any },
        .{ .name = "accelerationIncludingGravity", .kind = .any },
        .{ .name = "interval", .kind = .double },
        .{ .name = "rotationRate", .kind = .any },
    } },
    .{ .interface = .DeviceOrientationEvent, .fields = &.{
        .{ .name = "absolute", .kind = .flag },
        .{ .name = "alpha", .kind = .nullable_double },
        .{ .name = "beta", .kind = .nullable_double },
        .{ .name = "gamma", .kind = .nullable_double },
    } },
};

fn classOf(comptime interface: Interface) Class {
    for (classes) |class| if (class.interface == interface) return class;
    @compileError("event_classes.zig does not have " ++ @tagName(interface));
}

pub fn membersOf(comptime interface: Interface) []const Member {
    const class = classOf(interface);
    var out: []const Member = &.{};
    for (class.fields) |field| if (!field.is_hidden) {
        out = out ++ &[_]Member{getter(field.name, reader(field))};
    };
    return out ++ class.more ++ class.constants;
}

pub fn constantsOf(comptime interface: Interface) []const Member {
    return comptime classOf(interface).constants;
}

pub fn lengthOf(comptime interface: Interface) u8 {
    return comptime classOf(interface).length;
}

/// A member of the second argument of a constructor.
const Entry = struct { field: Field, interface: Interface };

/// What the constructor reads: first what the class inherits.
fn entriesOf(comptime interface: Interface) []const Entry {
    if (interface == .Event) return &.{};
    var out: []const Entry = entriesOf(interface.parent().?);
    for (classOf(interface).fields) |field| out = out ++ &[_]Entry{.{ .field = field, .interface = interface }};
    return out;
}

pub fn construct(self: *Bridge, comptime interface: Interface, proto: *JsObject, args: []const Value) !Value {
    const vm = &self.js.inner;
    const failed = "Failed to construct '" ++ @tagName(interface) ++ "': ";
    const needed = comptime lengthOf(interface);
    if (args.len < needed) {
        const message = try std.fmt.allocPrint(self.allocator, failed ++ "{d} argument{s} required, but only {d} present.", .{ needed, if (needed == 1) "" else "s", args.len });
        defer self.allocator.free(message);
        return vm.throwJsError("TypeError", message);
    }
    var state: State = .{ .class = interface };
    state.type_name = try vm.valueToString(args[0]);

    const given: Value = if (args.len > 1) args[1] else .undefined;
    if (!given.isNullish()) {
        if (!event_object.isObject(given)) return vm.throwJsError("TypeError", failed ++ "The provided value is not of type '" ++ @tagName(interface) ++ "Init'.");
        inline for (.{ "bubbles", "cancelable", "composed" }) |name| @field(&state, name) = (try vm.getNamed(given, name)).isTruthy();
        try readFields(self, comptime entriesOf(interface), failed, given, &state);
    } else for (comptime entriesOf(interface)) |entry| if (entry.field.is_required) {
        return missing(self, failed, entry);
    };
    return .{ .object = try event_object.create(self, proto, state) };
}

fn readFields(self: *Bridge, entries: []const Entry, failed: []const u8, given: Value, state: *State) !void {
    const vm = &self.js.inner;
    for (entries) |entry| {
        const val = try vm.getNamed(given, entry.field.name);
        if (val == .undefined) {
            if (entry.field.is_required) return missing(self, failed, entry);
            continue;
        }
        switch (try event_values.convert(self, entry.field.kind, val)) {
            .value => |converted| try event_values.put(vm, state, &entry.field, converted),
            .problem => |problem| {
                const text = try problem.text(self.allocator, entry.field.kind);
                defer self.allocator.free(text);
                return refuse(self, failed, entry, text);
            },
        }
    }
}

fn missing(self: *Bridge, failed: []const u8, entry: Entry) anyerror {
    return refuse(self, failed, entry, "Required member is undefined.");
}

fn refuse(self: *Bridge, failed: []const u8, entry: Entry, reason: []const u8) anyerror {
    const message = try std.fmt.allocPrint(self.allocator, "{s}Failed to read the '{s}' property from '{s}Init': {s}", .{ failed, entry.field.name, @tagName(entry.interface), reason });
    defer self.allocator.free(message);
    return self.js.inner.throwJsError("TypeError", message);
}

/// The method with which old scripts say what an event is, after they made it.
pub fn initializer(comptime interface: Interface, comptime fields: []const Field) members.Fn {
    return struct {
        fn call(it: *Call) anyerror!Value {
            const next: State = .{ .type_name = try it.vm.valueToString(it.arg(0)), .bubbles = it.arg(1).isTruthy(), .cancelable = it.arg(2).isTruthy() };
            var converted: [fields.len]Value = undefined;
            for (&converted, fields) |*val, *field| val.* = event_values.usualOf(field);
            for (&converted, fields, 3..) |*val, *field, i| if (it.arg(i) != .undefined) switch (try event_values.convert(it.bridge, field.kind, it.arg(i))) {
                .value => |known| val.* = known,
                .problem => |problem| {
                    if (problem == .not_finite) return it.fail("TypeError", "The provided double value is non-finite.", .{});
                    return it.wrongType(i, field.kind.typeName());
                },
            };
            if (event_object.isActive(it.bridge, it.object())) return .undefined;
            const state = stateOf(it.object());
            state.type_name = next.type_name;
            state.bubbles = next.bubbles;
            state.cancelable = next.cancelable;
            state.is_prevented = false;
            state.is_stopped = false;
            state.is_trusted = false;
            for (converted, fields) |val, *field| try event_values.put(it.vm, state, field, val);
            if (interface == .MouseEvent) state.forget(&.{ "scrollX", "scrollY" });
            return .undefined;
        }
    }.call;
}

fn reader(comptime field: Field) members.Fn {
    return struct {
        fn get(it: *Call) anyerror!Value {
            const state = stateOf(it.object());
            if (field.kind == .coordinate) return .{ .number = placeOf(state, field.name) };
            if (state.field(field.name)) |known| return known;
            if (field.kind == .text) return try it.shared("");
            if (field.kind != .ports) return comptime event_values.usualOf(&field);
            const ports = try it.vm.heap.newArray();
            ports.frozen = true;
            ports.extensible = false;
            try state.setField(it.vm, field.name, .{ .array = ports });
            return .{ .array = ports };
        }
    }.get;
}

/// A coordinate, of which only the events of pointers show fractions.
fn placeOf(state: *const State, name: []const u8) f64 {
    const known = if (state.field(name)) |val| val.number else 0;
    return if (keepsFractions(state)) known else @floor(known);
}

fn keepsFractions(state: *const State) bool {
    if (state.class != .PointerEvent) return false;
    const type_name = if (state.type_name) |known| known.bytes else "";
    return for ([_][]const u8{ "click", "auxclick", "contextmenu" }) |name| {
        if (std.mem.eql(u8, type_name, name)) break false;
    } else true;
}

/// A coordinate as it is from the viewport, from the page, or from the target of the event.
fn Place(comptime name: []const u8, comptime axis: u1, comptime from: enum { client, page, target }) type {
    return struct {
        fn get(it: *Call) anyerror!Value {
            const state = stateOf(it.object());
            const client = placeOf(state, name);
            if (from == .client) return .{ .number = client };
            if (from == .target) if (host_fn_mod.extractNodeId(state.target)) |node| {
                if (try box_metrics.paddingCorner(it.bridge, node)) |corner| return .{ .number = if (keepsFractions(state)) client - corner[axis] else @floor(client - corner[axis]) };
            };
            // Where the page was when the event was sent, if the browser sent it.
            if (state.field(if (axis == 0) "scrollX" else "scrollY")) |scrolled| return .{ .number = client + scrolled.number };
            const page = try box_metrics.pageOf(it.bridge) orelse return .{ .number = client };
            return .{ .number = client + box_metrics.positionOf(page, 0)[axis] };
        }
    };
}

fn which(it: *Call) !Value {
    const state = stateOf(it.object());
    if (state.class == .KeyboardEvent) return state.field("keyCode") orelse members.number(0);
    if (!state.class.is(.MouseEvent)) return members.number(0);
    const button = if (state.field("button")) |known| known.number else 0;
    if (state.is_trusted and button == 0 and state.field("buttons") == null) {
        const type_name = if (state.type_name) |known| known.bytes else "";
        // Only what is about a button has one.
        if (!std.mem.endsWith(u8, type_name, "click") and !std.mem.endsWith(u8, type_name, "up")) return members.number(0);
    }
    return .{ .number = button + 1 };
}

const modifier_names = std.StaticStringMap([]const u8).initComptime(.{
    .{ "Alt", "altKey" },            .{ "Control", "ctrlKey" },           .{ "Meta", "metaKey" },
    .{ "Shift", "shiftKey" },        .{ "AltGraph", "modifierAltGraph" }, .{ "CapsLock", "modifierCapsLock" },
    .{ "Fn", "modifierFn" },         .{ "NumLock", "modifierNumLock" },   .{ "ScrollLock", "modifierScrollLock" },
    .{ "Symbol", "modifierSymbol" },
});

fn getModifierState(it: *Call) !Value {
    const name = modifier_names.get(try it.text(0)) orelse return members.boolean(false);
    return stateOf(it.object()).field(name) orelse members.boolean(false);
}

fn nothing(it: *Call) !Value {
    return .{ .array = try it.vm.heap.newArray() };
}

fn leaveMessage(it: *Call) !Value {
    return stateOf(it.object()).field("returnValue") orelse try it.shared("");
}

fn setLeaveMessage(it: *Call) !Value {
    const text = try it.vm.valueToString(it.arg(0));
    try stateOf(it.object()).setField(it.vm, "returnValue", .{ .string = text });
    return .undefined;
}

/// The names that `createEvent` takes, in lower case.
const old_names = std.StaticStringMap(Interface).initComptime(.{
    .{ "beforeunloadevent", .BeforeUnloadEvent },           .{ "compositionevent", .CompositionEvent },
    .{ "customevent", .CustomEvent },                       .{ "devicemotionevent", .DeviceMotionEvent },
    .{ "deviceorientationevent", .DeviceOrientationEvent }, .{ "dragevent", .DragEvent },
    .{ "event", .Event },                                   .{ "events", .Event },
    .{ "focusevent", .FocusEvent },                         .{ "hashchangeevent", .HashChangeEvent },
    .{ "htmlevents", .Event },                              .{ "keyboardevent", .KeyboardEvent },
    .{ "messageevent", .MessageEvent },                     .{ "mouseevent", .MouseEvent },
    .{ "mouseevents", .MouseEvent },                        .{ "storageevent", .StorageEvent },
    .{ "svgevents", .Event },                               .{ "textevent", .TextEvent },
    .{ "uievent", .UIEvent },                               .{ "uievents", .UIEvent },
});

pub const document: []const Member = &.{method("createEvent", 1, createEvent)};

fn createEvent(it: *Call) !Value {
    const name = try it.text(0);
    var buffer: [32]u8 = undefined;
    const known = if (name.len <= buffer.len) old_names.get(std.ascii.lowerString(&buffer, name)) else null;
    const interface = known orelse return it.fail("NotSupportedError", "The provided event type ('{s}') is invalid.", .{name});
    return .{ .object = try event_object.create(it.bridge, try it.bridge.interfacePrototype(interface), .{ .class = interface }) };
}

/// What the browser sends events without a payload as.
const own_types = std.StaticStringMap(Interface).initComptime(.{
    .{ "focus", .FocusEvent },       .{ "blur", .FocusEvent },                .{ "focusin", .FocusEvent },
    .{ "focusout", .FocusEvent },    .{ "submit", .SubmitEvent },             .{ "hashchange", .HashChangeEvent },
    .{ "popstate", .PopStateEvent }, .{ "pageshow", .PageTransitionEvent },   .{ "pagehide", .PageTransitionEvent },
    .{ "storage", .StorageEvent },   .{ "beforeunload", .BeforeUnloadEvent }, .{ "beforetoggle", .ToggleEvent },
    .{ "toggle", .ToggleEvent },
});

pub fn ofType(type_name: []const u8) ?Interface {
    return own_types.get(type_name);
}

pub fn ofPointer(type_name: []const u8) Interface {
    if (std.mem.eql(u8, type_name, "wheel")) return .WheelEvent;
    if (std.mem.startsWith(u8, type_name, "pointer")) return .PointerEvent;
    return for ([_][]const u8{ "click", "auxclick", "contextmenu" }) |name| {
        if (std.mem.eql(u8, type_name, name)) break .PointerEvent;
    } else .MouseEvent;
}
