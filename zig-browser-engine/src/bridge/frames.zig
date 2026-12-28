//! What script has of the frames of a window: `contentWindow` and `contentDocument` of their elements,
//! `parent`, `top` and `frameElement`, and `length`, the indices and the names on the window.
//!
//! The window of a frame is one object for as long as the frame is there: with each document it becomes
//! the global object of another realm, and what it was before goes to an object that nobody has.
//! Without a document that script may see it is closed: all that can be done with it is to compare it.
//! So a check that is forgotten somewhere finds an empty object and not a document.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");
const members = @import("members.zig");
const shared_mod = @import("shared.zig");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;

pub const Frame = struct {
    /// For clients of DevTools. No other frame of the page has had it.
    number: u64,
    element: NodeId,
    /// What script has as its window.
    object: *JsObject,
    /// Null when script may not see what the frame shows.
    window: ?*Bridge = null,
    /// `window.name` when script gave it one, and what the attribute said then: with another attribute the
    /// frame is called like that.
    name: ?struct { text: *JsString, attribute: *JsString } = null,
    /// Whether the element is in a shadow tree, whose frames the window neither counts nor names.
    in_shadow: bool = false,
    /// Whether the window that has the frame waits for its document.
    is_waiting: bool = false,
    /// Whether it still has the document that it got at once.
    is_initial: bool = true,
};

pub const iframe: []const members.Member = &.{
    members.getter("contentDocument", contentDocument),
    members.getter("contentWindow", contentWindow),
};

/// The frame of an element, which is valid until one is added or removed.
pub fn of(self: *Bridge, element: NodeId) ?*Frame {
    for (self.main().frames.items) |*frame| if (frame.element == element) return frame;
    return null;
}

/// The frame that shows the document of this window.
pub fn holding(self: *Bridge) ?*Frame {
    const window = self.main();
    const parent = window.parent orelse return null;
    for (parent.frames.items) |*frame| if (frame.window == window) return frame;
    return null;
}

/// Whether the documents of the two windows have the same origin.
pub fn isSameOrigin(self: *const Bridge, other: *const Bridge) bool {
    return self.origin_number == other.origin_number or self.current_origin.isSameOrigin(other.current_origin);
}

/// The window of the function that runs.
fn asking(vm: *Vm) *Bridge {
    return @ptrCast(@alignCast(vm.realm.host.?.ctx));
}

fn contentWindow(it: *Call) !Value {
    const frame = of(it.bridge, it.id) orelse return .null_val;
    return objectFor(it.bridge, frame);
}

/// What the world of `self` has as the window of a frame.
pub fn objectFor(self: *Bridge, frame: *const Frame) !Value {
    if (self.world == 0) return .{ .object = frame.object };
    return if (frame.window) |window| windowFor(self, window) else .{ .object = try newClosed(self) };
}

/// The object of `window` for the world of `self`, which cannot look into one where it has not been.
fn windowFor(self: *Bridge, window: *Bridge) !Value {
    return .{ .object = if (shared_mod.asIn(self, window)) |own| own.window_obj.? else try newClosed(self) };
}

fn contentDocument(it: *Call) !Value {
    const frame = of(it.bridge, it.id) orelse return .null_val;
    const window = frame.window orelse return .null_val;
    if (!isSameOrigin(asking(it.vm), window)) return .null_val;
    const own = shared_mod.asIn(it.bridge, window) orelse return .null_val;
    return try own.wrapNode(own.dom.root);
}

// A window that script may not look into.

const Closed = js_mod.internal.Slot(struct {
    nothing: u8 = 0,

    pub const names: js_mod.internal.Names = .{ .get = refuse, .list = refuseList };
}, "Window");

fn refuse(vm: *Vm, _: *const JsObject, key: []const u8) js_mod.Error!?js_mod.value.Property {
    // So that a promise can be fulfilled with it.
    if (std.mem.eql(u8, key, "then")) return null;
    return vm.throwJsError("SecurityError", "Blocked a frame from accessing a cross-origin frame.");
}

fn refuseList(vm: *Vm, _: *const JsObject, _: *js_mod.value.JsArray) js_mod.Error!void {
    return vm.throwJsError("SecurityError", "Blocked a frame from accessing a cross-origin frame.");
}

/// An object like the window of a frame that script may not look into.
pub fn newClosed(self: *Bridge) !*JsObject {
    const vm = &self.js.inner;
    const object = try vm.heap.newObject(null);
    _ = try Closed.attach(vm, object, .{});
    object.extensible = false;
    object.frozen = true;
    return object;
}

/// Gives `frame` the object of a window that has just been made, or a closed one. What the frame has
/// had goes with its old window.
pub fn setWindow(self: *Bridge, frame: *Frame, window: ?*Bridge) !void {
    const vm = &self.js.inner;
    const other = if (window) |made| made.realm.global_object else try newClosed(self);
    try vm.exchangeGlobals(frame.object, other);
    if (frame.window) |old| old.window_obj = old.realm.global_object;
    frame.window = window;
}

// On the window.

/// How many frames the window knows of.
pub fn count(self: *const Bridge) usize {
    var known: usize = 0;
    for (self.frames.items) |*frame| known += @intFromBool(!frame.in_shadow);
    return known;
}

/// Makes the indices those of the frames that there are. To be called after one was added or removed,
/// with how many there were before.
pub fn noteCount(self: *Bridge, before: usize) !void {
    const window = self.window_obj orelse return;
    const alloc = self.js.inner.heap.alloc();
    var buf: [20]u8 = undefined;
    var i: usize = 0;
    for (self.frames.items) |frame| {
        if (frame.in_shadow) continue;
        const key = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
        _ = try window.defineProperty(alloc, key, .{
            .has_value = true,
            .val = .{ .object = frame.object },
            .has_writable = true,
            .has_enumerable = true,
            .enumerable = true,
            .has_configurable = true,
            .configurable = true,
        });
        i += 1;
    }
    while (i < before) : (i += 1) _ = window.delete(std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable);
}

fn length(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    return members.number(count(bridgeFromCtx(ctx).main()));
}

fn frameElement(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const self = bridgeFromCtx(ctx);
    const parent = self.main().parent orelse return .null_val;
    if (!isSameOrigin(asking(host_fn_mod.vmFromOpaque(vm_p)), parent)) return .null_val;
    const own = shared_mod.asIn(self, parent) orelse return .null_val;
    return if (holding(self)) |frame| try own.wrapNode(frame.element) else .null_val;
}

/// Null once the frame is gone.
fn parentOf(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const self = bridgeFromCtx(ctx);
    if (self.dom.is_closed) return .null_val;
    return windowFor(self, self.main().parent orelse self.main());
}

fn top(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const self = bridgeFromCtx(ctx);
    if (self.dom.is_closed) return .null_val;
    return windowFor(self, self.shared.page());
}

fn nameAttribute(frame: *const Frame, parent: *const Bridge) []const u8 {
    return parent.dom.getAttribute(frame.element, "name") orelse "";
}

/// The frame that a window calls like this. The attribute counts until script says something else.
pub fn named(self: *Bridge, wanted: []const u8) ?*const Frame {
    if (wanted.len == 0) return null;
    for (self.main().frames.items) |*frame| {
        if (frame.in_shadow) continue;
        const attribute = nameAttribute(frame, self);
        const own = if (frame.name) |known| if (std.mem.eql(u8, known.attribute.bytes, attribute)) known.text.bytes else attribute else attribute;
        if (std.mem.eql(u8, own, wanted)) return frame;
    }
    return null;
}

fn name(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const self = bridgeFromCtx(ctx);
    const heap = &host_fn_mod.vmFromOpaque(vm_p).heap;
    if (self.dom.is_closed) return .{ .string = try heap.newString("") };
    const parent = self.main().parent orelse return .{ .string = try heap.newString(self.shared.name) };
    const frame = holding(self) orelse return .{ .string = try heap.newString("") };
    const attribute = nameAttribute(frame, parent);
    if (frame.name) |own| if (std.mem.eql(u8, own.attribute.bytes, attribute)) return .{ .string = own.text };
    return .{ .string = try heap.newString(attribute) };
}

fn setName(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const self = bridgeFromCtx(ctx);
    const vm = host_fn_mod.vmFromOpaque(vm_p);
    const text = try vm.valueToString(host_fn_mod.assigned(args));
    if (self.dom.is_closed) return .undefined;
    const parent = self.main().parent orelse {
        try vm.chargeBytes(text.bytes.len);
        const own = try self.allocator.dupe(u8, text.bytes);
        self.allocator.free(self.shared.name);
        self.shared.name = own;
        return .undefined;
    };
    const frame = holding(self) orelse return .undefined;
    const attribute = try vm.heap.newString(nameAttribute(frame, parent));
    frame.name = .{ .text = text, .attribute = attribute };
    return .undefined;
}

fn origin(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const self = bridgeFromCtx(ctx);
    const text = try self.current_origin.serialize(self.allocator);
    defer self.allocator.free(text);
    return .{ .string = try host_fn_mod.vmFromOpaque(vm_p).heap.newString(text) };
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const window = self.window_obj.?;
    const replaced = @import("viewport_api.zig").Replaced;
    try host_fn_mod.addHostAccessor(vm, window, "length", self, length, replaced("length").set);
    try host_fn_mod.addHostAccessor(vm, window, "parent", self, parentOf, replaced("parent").set);
    try host_fn_mod.addHostAccessor(vm, window, "frameElement", self, frameElement, null);
    try host_fn_mod.addHostAccessor(vm, window, "top", self, top, null);
    try host_fn_mod.addHostAccessor(vm, window, "name", self, name, setName);
    try host_fn_mod.addHostAccessor(vm, window, "origin", self, origin, replaced("origin").set);
    // Script can neither replace nor delete it.
    _ = try window.defineProperty(vm.heap.alloc(), "top", .{ .has_configurable = true });
}
