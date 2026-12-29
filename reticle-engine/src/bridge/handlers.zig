//! Event handlers: `onclick` and the like, as attributes in markup and as properties. HTML, "event
//! handlers". They are no listeners, but the dispatcher runs each where it has its place among them.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const event_object = @import("event_object.zig");
const event_target = @import("event_target.zig");
const handler_names = @import("handler_names.zig");
const host_fn = @import("host_fn.zig");
const interface_names = @import("interface_names.zig");
const node_state = @import("node_state.zig");
const shared = @import("shared.zig");

const Attr = dom_runtime_mod.dom.Attr;
const Bridge = bridge_mod.Bridge;
const DomEvent = dom_runtime_mod.Event;
const JsObject = js_mod.value.JsObject;
const Name = handler_names.Name;
const Node = dom_runtime_mod.Node;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

const Handler = struct {
    name: Name,
    /// An object; null for none; or a string, the text of an attribute that was not needed yet.
    callback: Value = .null_val,
    /// Its place among the listeners, from when it was first set until it is removed.
    place: ?u64 = null,
};

pub const List = std.ArrayListUnmanaged(Handler);

/// The place of a handler that was there before any script could add a listener.
const first_place = 0;

pub fn install(self: *Bridge) !void {
    self.events.handlers = .{ .ctx = self.shared.page(), .find = find, .place = placeOf, .run = run };
    self.js.inner.realm.host.?.make_accessor = makeAccessor;
}

/// Puts the properties of `owner` on a prototype or on the window. Their functions are made when used.
pub fn addProperties(self: *Bridge, obj: *JsObject, comptime owner: handler_names.Set) !void {
    const alloc = self.js.inner.heap.alloc();
    const names = comptime handler_names.of(owner);
    try obj.props.ensureUnusedCapacity(alloc, names.len);
    for (names) |name| try obj.appendLazyAccessor(alloc, name.property());
}

fn makeAccessor(ctx: *anyopaque, holder: *const JsObject, property: []const u8) js_mod.Error![2]Value {
    const self: *Bridge = @ptrCast(@alignCast(ctx));
    const heap = &self.js.inner.heap;
    // It is never written to.
    const accessor: *anyopaque = @ptrCast(@constCast(handler_names.accessorAt(handler_names.ofAttribute(property).?, holder == self.window_obj)));
    var text: [handler_names.max_length + 4]u8 = undefined;
    const getter = try heap.newBuiltin(std.fmt.bufPrint(&text, "get {s}", .{property}) catch unreachable, getProperty, accessor, 0);
    const setter = try heap.newBuiltin(std.fmt.bufPrint(&text, "set {s}", .{property}) catch unreachable, setProperty, accessor, 1);
    return .{ .{ .native_fn = getter }, .{ .native_fn = setter } };
}

/// That of `this`, or of the function. The accessors have their name where other functions of the
/// bridge have the bridge.
fn bridgeOf(vm: *anyopaque, this: Value) *Bridge {
    const own: *Bridge = @ptrCast(@alignCast(host_fn.vmFromOpaque(vm).realm.host.?.ctx));
    if (host_fn.extractNodeId(this)) |node| return own.at(node);
    return shared.ofWindow(own, this) orelse own;
}

fn accessorOf(ctx: ?*anyopaque) handler_names.Accessor {
    return @as(*const handler_names.Accessor, @ptrCast(@alignCast(ctx.?))).*;
}

fn ownerOfThis(self: *Bridge, this: Value, accessor: handler_names.Accessor) !NodeId {
    if ((this.isNullish() and accessor.of_window) or (this == .object and this.object == self.window_obj)) return self.dom.window_id;
    if (host_fn.extractNodeId(this)) |node| if (ownerOf(self, node, accessor.name)) |owner| return owner;
    return self.js.inner.throwJsError("TypeError", "Illegal invocation");
}

/// Whether the body stands for a window that its document does not have.
fn hasNoWindow(self: *Bridge, this: Value, name: Name) bool {
    const node = host_fn.extractNodeId(this) orelse return false;
    const n = self.dom.get(node) orelse return false;
    if (!name.isIn(.body) or !self.dom.isInert(node)) return false;
    return interface_names.isOf(n, .HTMLBodyElement) or interface_names.isOf(n, .HTMLFrameSetElement);
}

fn getProperty(vm: *anyopaque, ctx: ?*anyopaque, this: Value, _: []const Value) anyerror!Value {
    const self = bridgeOf(vm, this);
    const accessor = accessorOf(ctx);
    const name = accessor.name;
    if (hasNoWindow(self, this, name)) return .null_val;
    const owner = ownerOfThis(self, this, accessor) catch |err| return if (name.isLenient()) dropError(self) else err;
    return current(self, owner, name) catch |err| return self.noteFailure(err);
}

fn setProperty(vm: *anyopaque, ctx: ?*anyopaque, this: Value, args: []const Value) anyerror!Value {
    const self = bridgeOf(vm, this);
    const accessor = accessorOf(ctx);
    const name = accessor.name;
    if (hasNoWindow(self, this, name)) return .undefined;
    const owner = ownerOfThis(self, this, accessor) catch |err| return if (name.isLenient()) dropError(self) else err;
    const given = host_fn.assigned(args);
    set(self, owner, name, if (event_object.isObject(given)) given else .null_val) catch |err| return self.noteFailure(err);
    return .undefined;
}

fn dropError(self: *Bridge) Value {
    self.js.inner.thrown = null;
    return .undefined;
}

/// Whose handler `name` of `node` is: that of the node, or for the body some of the window. Null if
/// the node has no such handler.
fn ownerOf(self: *Bridge, node: NodeId, name: Name) ?NodeId {
    if (node == self.dom.window_id) return if (name.isIn(.window)) self.dom.window_id else null;
    const n = self.dom.get(node) orelse return null;
    if (self.dom.isDocument(node)) return if (name.isIn(.document)) node else null;
    if (n.kind != .element) return null;
    if (name.isIn(.body)) if (interface_names.isOf(n, .HTMLBodyElement) or interface_names.isOf(n, .HTMLFrameSetElement)) return if (self.dom.isInert(node)) null else self.dom.window_id;
    if (!name.isIn(.element)) return null;
    for ([_]interface_names.Interface{ .HTMLElement, .SVGElement, .MathMLElement }) |interface| if (interface_names.isOf(n, interface)) return node;
    return null;
}

/// The handlers of `owner` that were set, or null as long as it has no object.
fn listOf(self: *Bridge, owner: NodeId) ?*List {
    if (owner == self.dom.window_id) return &self.window_handlers;
    const obj = (self.shared.wrappers.getPtr(.of(self, owner)) orelse return null).obj;
    return &(node_state.existing(obj) orelse return null).handlers;
}

fn known(self: *Bridge, owner: NodeId, name: Name) ?*Handler {
    const list = listOf(self, owner) orelse return null;
    for (list.items) |*handler| if (handler.name == name) return handler;
    return null;
}

/// The handler `name` of `owner`, which is valid until the next one is added, or null if it never
/// had one. An attribute that came with the markup is taken in here.
fn handlerOf(self: *Bridge, owner: NodeId, name: Name) !?*Handler {
    if (known(self, owner, name)) |handler| return handler;
    // Attributes are for the scripts of the page.
    if (self.world != 0) return null;
    // What the body has for the window came through `adoptBody`.
    if (owner == self.dom.window_id or owner == self.dom.root) return null;
    const node = self.dom.get(owner) orelse return null;
    const text = inMarkup(self, node, name) orelse return null;
    const handler = try add(self, owner, name);
    if (try allows(self, owner, text, .markup)) {
        handler.callback = .{ .string = try self.js.inner.heap.newString(text) };
        handler.place = first_place;
    }
    return handler;
}

/// HTML, "erase all event listeners and handlers", for the handlers of `owner`.
pub fn erase(eraser: *Bridge, owner: NodeId) !void {
    const self = eraser.main();
    if (listOf(self, owner)) |list| for (list.items) |*handler| put(self, handler, .null_val);
    if (dom_runtime_mod.isWindow(owner) or self.dom.isDocument(owner)) return;
    const count = (self.dom.get(owner) orelse return).attrs.items.len;
    for (0..count) |i| {
        const name = nameIn(self.dom.get(owner).?.attrs.items[i]) orelse continue;
        if (ownerOf(self, owner, name) == owner and known(self, owner, name) == null) _ = try add(self, owner, name);
    }
}

fn inMarkup(self: *Bridge, node: *const Node, name: Name) ?[]const u8 {
    self.js.inner.noteElements(node.attrs.items.len);
    for (node.attrs.items) |own| if (own.namespace == null and std.mem.eql(u8, own.name, name.property())) return own.value;
    return null;
}

fn add(self: *Bridge, owner: NodeId, name: Name) !*Handler {
    const list = if (owner == self.dom.window_id) &self.window_handlers else list: {
        const obj = (try self.wrapNode(owner)).object;
        break :list &(try node_state.stateOf(self, obj)).handlers;
    };
    try list.append(self.js.inner.heap.alloc(), .{ .name = name });
    return &list.items[list.items.len - 1];
}

fn allows(self: *Bridge, element: NodeId, text: []const u8, source: bridge_mod.HandlerSource) !bool {
    const ask = self.host.allows_handler orelse return true;
    return try ask(self.host.ctx, element, text, source);
}

fn set(self: *Bridge, owner: NodeId, name: Name, callback: Value) !void {
    const handler = try handlerOf(self, owner, name) orelse if (callback == .null_val) return else try add(self, owner, name);
    put(self, handler, callback);
}

fn put(self: *Bridge, handler: *Handler, callback: Value) void {
    handler.callback = callback;
    if (callback == .null_val) handler.place = null else if (handler.place == null) handler.place = self.events.takeId();
}

/// To be called after script gave the attribute `own` of `element` a value. `was_there` says whether
/// the element had it before.
pub fn attributeSet(self: *Bridge, element: NodeId, own: Attr, text: []const u8, was_there: bool) !void {
    return take(self, element, own, text, was_there, .script);
}

fn take(taker: *Bridge, element: NodeId, own: Attr, text: []const u8, was_there: bool, source: bridge_mod.HandlerSource) !void {
    const self = taker.main();
    const name = nameIn(own) orelse return;
    const owner = ownerOf(self, element, name) orelse return;
    if (!try allows(self, element, text, source)) {
        // Without it `handlerOf` would later take the text for that of the markup.
        if (known(self, owner, name) == null) _ = try add(self, owner, name);
        return;
    }
    const string = try self.js.inner.heap.newString(text);
    const handler = known(self, owner, name) orelse new: {
        const added = try add(self, owner, name);
        if (was_there and owner != self.dom.window_id) added.place = first_place;
        break :new added;
    };
    put(self, handler, .{ .string = string });
}

/// To be called before script takes the attribute `own` from `element`.
pub fn attributeGone(taker: *Bridge, element: NodeId, own: Attr) void {
    const self = taker.main();
    const name = nameIn(own) orelse return;
    const owner = ownerOf(self, element, name) orelse return;
    if (known(self, owner, name)) |handler| put(self, handler, .null_val);
}

fn nameIn(own: Attr) ?Name {
    return if (own.namespace == null) handler_names.ofAttribute(own.name) else null;
}

/// Gives the window the handlers that the markup of the body has for it. To be called when the
/// parser would have come to the body.
pub fn adoptBody(self: *Bridge) !void {
    const body = self.dom.body_id;
    const count = (self.dom.get(body) orelse return).attrs.items.len;
    for (0..count) |i| {
        const own = self.dom.get(body).?.attrs.items[i];
        const name = nameIn(own) orelse continue;
        if (ownerOf(self, body, name) == self.dom.window_id) try take(self, body, own, own.value, false, .markup);
    }
}

/// The function or object that `name` of `owner` stands for. Turns the text of an attribute into a
/// function first; text that is none is reported, and is no handler from then on.
fn current(self: *Bridge, owner: NodeId, name: Name) !Value {
    const handler = try handlerOf(self, owner, name) orelse return .null_val;
    if (handler.callback != .string) return handler.callback;
    // Text becomes no function where no script runs.
    if (owner != self.dom.window_id and self.dom.isInert(owner)) return .null_val;
    const text = handler.callback.string;
    // Until it works. Reporting an error runs script, which may set another one.
    handler.callback = .null_val;
    var scopes: [3]Value = undefined;
    const before = self.enter();
    defer self.leave(before);
    const made = self.js.inner.functionWithin(name.property(), parametersOf(self, owner, name), text.bytes, try scopesOf(self, owner, &scopes)) catch |err| {
        try self.reportException(err);
        return .null_val;
    };
    known(self, owner, name).?.callback = made;
    return made;
}

fn parametersOf(self: *Bridge, owner: NodeId, name: Name) []const u8 {
    if (owner == self.dom.window_id) return if (name == .onerror) "event, source, lineno, colno, error" else "event";
    // As in Chrome. `event` is that of the window there.
    return if (interface_names.isOf(self.dom.get(owner).?, .SVGElement)) "evt" else "event";
}

/// Where the function looks for names before it does so globally: the innermost is the last.
fn scopesOf(self: *Bridge, owner: NodeId, buffer: *[3]Value) ![]const Value {
    if (owner == self.dom.window_id or self.dom.isDocument(owner)) return &.{};
    var scopes: std.ArrayList(Value) = .initBuffer(buffer);
    scopes.appendAssumeCapacity(.{ .object = self.doc_obj.? });
    if (dom_runtime_mod.forms.formOwner(self.dom, owner)) |form| scopes.appendAssumeCapacity(try self.wrapNode(form));
    scopes.appendAssumeCapacity(try self.wrapNode(owner));
    return scopes.items;
}

fn find(_: *anyopaque, type_name: []const u8) ?u16 {
    return @backingInt(handler_names.ofEvent(type_name) orelse return null);
}

fn placeOf(ctx: *anyopaque, target: NodeId, id: u16) anyerror!?u64 {
    const page: *Bridge = @ptrCast(@alignCast(ctx));
    const self = page.at(target);
    const name: Name = @fromBackingInt(@intCast(id));
    // Nearly every node on the way of an event has none.
    if (known(self, target, name) == null) if (self.dom.get(target)) |node| if (inMarkup(self, node, name) == null) return null;
    // The handlers of the window that a body stands for run at the window only.
    if (ownerOf(self, target, name) != target) return null;
    return (try handlerOf(self, target, name) orelse return null).place;
}

/// HTML, "the event handler processing algorithm".
fn run(ctx: *anyopaque, event: *DomEvent, id: u16, place: u64) anyerror!void {
    const page: *Bridge = @ptrCast(@alignCast(ctx));
    const owner = event.current_target;
    const self = page.at(owner);
    const vm = &self.js.inner;
    const name: Name = @fromBackingInt(@intCast(id));
    // A listener before it may have removed it, or removed and set it again.
    if ((known(self, owner, name) orelse return).place != place) return;

    const obj = try event_target.objectFor(self, event);
    const this = try event_object.targetValue(self, owner);
    const active = event_object.ActiveEvent{ .obj = obj, .event = event, .outer = self.shared.active_event };
    self.shared.active_event = &active;
    defer self.shared.active_event = active.outer;
    const outer_held = self.dom.holdNodes();
    defer self.dom.nodes.held_below = outer_held;
    var held: [3]Value = .{ this, .{ .object = obj }, .undefined };
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;

    const callback = try current(self, owner, name);
    if (callback == .null_val) return;
    held[2] = callback;
    {
        const outer = event_target.showEvent(self, obj);
        defer self.window_event = outer;
        try call(self, callback, this, obj, event, owner == self.dom.window_id);
    }
    vm.drainMicrotasks() catch |err| try self.reportException(err);
}

fn call(self: *Bridge, callback: Value, this: Value, obj: *JsObject, event: *DomEvent, at_window: bool) !void {
    // An object that cannot be called is a handler that does nothing.
    if (!callback.isCallable() or !shared.isActive(self, callback)) return;
    const vm = &self.js.inner;
    const report = if (at_window and std.mem.eql(u8, event.type_name, "error")) try event_object.reportOf(self, obj) else null;
    const result = (if (report) |of|
        vm.callVisible(callback, this, &.{ .{ .string = of.message }, .{ .string = of.filename }, .{ .number = of.line }, .{ .number = of.column }, of.@"error" })
    else
        vm.callVisible(callback, this, &.{.{ .object = obj }})) catch |err| return self.reportException(err);

    const cancels = if (std.mem.eql(u8, event.type_name, "beforeunload") and event.is_trusted)
        !result.isNullish()
    else
        result == .bool_val and result.bool_val == (report != null);
    if (!cancels) return;
    event.preventDefault();
    event_object.stateOf(obj).is_prevented = event.default_prevented;
}
