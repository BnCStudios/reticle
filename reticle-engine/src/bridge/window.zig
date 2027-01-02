const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const event_object_mod = @import("event_object.zig");
const handlers_mod = @import("handlers.zig");
const host_fn_mod = @import("host_fn.zig");
const selection_mod = @import("selection.zig");
const strings_mod = @import("strings.zig");
const style_api_mod = @import("style_api.zig");

const Value = js_mod.Value;
const JsObject = js_mod.value.JsObject;
const DomEvent = dom_runtime_mod.Event;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const jsWindowGetComputedStyle = style_api_mod.jsWindowGetComputedStyle;
const jsWindowMatchMedia = style_api_mod.jsWindowMatchMedia;

/// The object of an event of the browser for `dispatchObject`. A new task begins with it.
pub fn beginEvent(self: *Bridge) !*JsObject {
    self.js.resetInstructionCount();
    return try event_object_mod.newEventObject(self, .none);
}

pub fn dispatchWindowEvent(self: *Bridge, event_type: []const u8, state_json: ?[]const u8) !void {
    // A page for which there was no memory has no window.
    if (self.event_model == null) return;
    const obj = try beginEvent(self);
    if (std.mem.eql(u8, event_type, "popstate")) {
        try obj.set(self.js.inner.heap.alloc(), "state", try self.parseJsonToJsValue(state_json));
    }
    if (std.mem.eql(u8, event_type, "pageshow")) try obj.set(self.js.inner.heap.alloc(), "persisted", .{ .bool_val = false });
    try dispatchObject(self, event_type, obj);
}

pub fn dispatchHashChange(self: *Bridge, old_url: []const u8, new_url: []const u8) !void {
    const heap = &self.js.inner.heap;
    const obj = try beginEvent(self);
    try obj.set(heap.alloc(), "oldURL", .{ .string = try heap.newString(old_url) });
    try obj.set(heap.alloc(), "newURL", .{ .string = try heap.newString(new_url) });
    try dispatchObject(self, "hashchange", obj);
}

/// Sends an event of the browser to the window. `obj` is from `beginEvent` and has what is special
/// about this event.
pub fn dispatchObject(self: *Bridge, event_type: []const u8, obj: *JsObject) !void {
    if (self.window_obj == null) return;
    var event: DomEvent = .{
        .type_name = event_type,
        .bubbles = false,
        .cancelable = std.mem.eql(u8, event_type, "beforeunload"),
        .is_trusted = true,
        .script_object = obj,
        // Listeners at the window hear that the document has loaded and is shown.
        .stand_in = if (std.mem.eql(u8, event_type, "load") or std.mem.eql(u8, event_type, "pageshow")) self.dom.root else dom_runtime_mod.none,
    };
    try dispatchHeld(self, &event, obj);
}

/// Tells the window that its document is about to be left. Returns whether a listener is against it.
pub fn dispatchLeaving(self: *Bridge) !bool {
    const obj = try beginEvent(self);
    var event: DomEvent = .{ .type_name = "beforeunload", .bubbles = false, .cancelable = true, .is_trusted = true, .script_object = obj };
    try dispatchHeld(self, &event, obj);
    if (event.default_prevented) return true;
    const answer = event_object_mod.stateOf(obj).field("returnValue") orelse return false;
    return answer == .string and answer.string.bytes.len > 0;
}

/// Until the first listener runs nothing else knows of the object.
fn dispatchHeld(self: *Bridge, event: *DomEvent, obj: *JsObject) !void {
    const vm = &self.js.inner;
    const held = .{obj};
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    _ = try self.events.dispatch(self.dom, self.dom.window_id, event);
}

pub const Shown = struct {
    exception: Value,
    text: []const u8,
    /// Where the script that threw it is from.
    file: []const u8,
    /// False for what the browser itself complains about.
    is_thrown: bool = true,
};

/// HTML, "report an exception". `shown` is null when the page may not see it. Returns whether the page
/// dealt with it. An exception while the window hears of another one only goes to the console, so that
/// this comes to an end.
pub fn dispatchError(self: *Bridge, shown: ?Shown) !bool {
    if (self.window_obj == null or self.is_reporting or !self.events.hasRoom()) return false;
    self.is_reporting = true;
    defer self.is_reporting = false;
    const vm = &self.js.inner;
    const obj = if (shown) |known| obj: {
        const message = try std.fmt.allocPrint(self.allocator, "{s}{s}", .{ if (known.is_thrown) "Uncaught " else "", known.text });
        defer self.allocator.free(message);
        break :obj try event_object_mod.newErrorEvent(self, .{
            .message = try vm.heap.newString(message),
            .filename = try strings_mod.newCharged(vm, known.file),
            .@"error" = known.exception,
        });
    } else try event_object_mod.newErrorEvent(self, .{ .message = try vm.heap.newString("Script error."), .filename = try vm.heap.newString("") });
    var event: DomEvent = .{ .type_name = "error", .bubbles = false, .is_trusted = true, .script_object = obj };
    try dispatchHeld(self, &event, obj);
    return event.default_prevented;
}

/// The address of the file of a script, or that of its document for one in the markup. Its own window
/// knows, also when that is closed.
pub fn fileOf(self: *const Bridge, thrower: js_mod.Thrower) []const u8 {
    const its: *const Bridge = @ptrCast(@alignCast(self.js.inner.realmAt(thrower.realm).host.?.ctx));
    if (thrower.host) |script| if (its.host.script_file) |ask| if (ask(its.host.ctx, script)) |file| return file;
    return its.current_url.*;
}

/// Tells the window of a rejected promise. Returns whether the page says that it dealt with it.
pub fn dispatchRejection(self: *Bridge, kind: enum { unhandledrejection, rejectionhandled }, promise: *js_mod.value.JsPromise) !bool {
    if (self.window_obj == null) return false;
    const obj = try event_object_mod.newRejectionEvent(self, promise);
    var event: DomEvent = .{
        .type_name = @tagName(kind),
        .bubbles = false,
        .cancelable = kind == .unhandledrejection,
        .is_trusted = true,
        .script_object = obj,
    };
    try dispatchHeld(self, &event, obj);
    return event.default_prevented;
}

fn currentEvent(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    return if (bridgeFromCtx(ctx).window_event) |obj| .{ .object = obj } else .undefined;
}

/// Script that assigns to `event` makes it an ordinary variable.
fn replaceEvent(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const window = bridgeFromCtx(ctx).window_obj.?;
    _ = try window.defineProperty(host_fn_mod.vmFromOpaque(vm_p).heap.alloc(), "event", .assigned(host_fn_mod.assigned(args)));
    return .undefined;
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const ha = vm.heap.alloc();
    const win_obj = vm.realm.global_object;
    const window = Value{ .object = win_obj };
    self.window_obj = win_obj;
    // Script can neither replace nor delete these.
    for ([_]struct { []const u8, Value }{
        .{ "window", window },
        .{ "document", .{ .object = self.doc_obj.? } },
    }) |fixed| {
        const name, const val = fixed;
        _ = try win_obj.defineProperty(ha, name, .{ .has_value = true, .val = val, .has_enumerable = true, .enumerable = true });
    }
    for ([_][]const u8{ "self", "frames" }) |name| try win_obj.set(ha, name, window);
    try addHostMethod(vm, win_obj, "getComputedStyle", self, jsWindowGetComputedStyle);
    try addHostMethod(vm, win_obj, "matchMedia", self, jsWindowMatchMedia);
    try addHostMethod(vm, win_obj, "getSelection", self, selection_mod.ofWindow);
    try host_fn_mod.addHostAccessor(vm, win_obj, "event", self, currentEvent, replaceEvent);
    try handlers_mod.addProperties(self, win_obj, .window);
}
