//! `postMessage`: a copy of a value goes to another window, whatever the origins of the two are.
//!
//! The copy is made at once, as getters can run and what cannot be copied has to throw where it was sent.
//! It waits with the requests of the window that is to have it, which gets a copy of its own realm, so
//! that no object of the sender leads anywhere.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const storage_mod = @import("storage");
const cross_origin = @import("cross_origin.zig");
const dom_exception = @import("dom_exception.zig");
const event_object = @import("event_object.zig");
const loads_mod = @import("../engine/loads.zig");
const window_mod = @import("window.zig");

const Bridge = @import("../bridge.zig").Bridge;
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const JsString = js_mod.value.JsString;
const NodeId = dom_runtime_mod.NodeId;
const Origin = storage_mod.Origin;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

/// More than this do not wait at once for one window. Further ones fail.
const max_waiting = 4096;

const Message = struct {
    /// Of the task that brings it.
    id: u64,
    data: Value,
    origin: *JsString,
    /// The number of the window that sent it.
    source: NodeId,
    /// Which document may have it. Null for any.
    wanted: ?Wanted,
};

const Wanted = struct {
    origin: Origin,
    /// `Bridge.origin_number` of the sender where that is wanted.
    number: ?u64 = null,

    fn is(self: *const Wanted, window: *const Bridge) bool {
        return self.origin.isSameOrigin(window.current_origin) or (self.number != null and self.number.? == window.origin_number);
    }
};

pub const Queue = struct {
    waiting: std.ArrayList(Message) = .empty,

    pub fn clear(self: *Queue, allocator: std.mem.Allocator) void {
        for (self.waiting.items) |*message| forget(message, allocator);
        self.waiting.clearRetainingCapacity();
    }

    pub fn deinit(self: *Queue, allocator: std.mem.Allocator) void {
        self.clear(allocator);
        self.waiting.deinit(allocator);
    }
};

fn forget(message: *Message, allocator: std.mem.Allocator) void {
    if (message.wanted) |*wanted| wanted.origin.deinit(allocator);
}

fn fail(vm: *Vm, bridge: *Bridge, name: []const u8, comptime format: []const u8, args: anytype) anyerror {
    const message = try std.fmt.allocPrint(vm.backing, "Failed to execute 'postMessage' on 'Window': " ++ format, args);
    defer vm.backing.free(message);
    return if (std.mem.eql(u8, name, "TypeError")) vm.throwJsError(name, message) else dom_exception.throw(bridge, name, message);
}

/// Sends what `args` of a call of `postMessage` say from `sender` to `window`, which is null when it is
/// gone.
pub fn post(vm: *Vm, sender: *Bridge, window: ?*Bridge, args: []const Value) !void {
    var target: Value = .undefined;
    var transfer: Value = .undefined;
    if (args.len > 1) {
        if (args.len < 3 and (args[1].isNullish() or event_object.isObject(args[1]))) {
            if (!args[1].isNullish()) {
                target = try vm.getNamed(args[1], "targetOrigin");
                transfer = try vm.getNamed(args[1], "transfer");
            }
        } else {
            target = args[1];
            if (args.len > 2) transfer = args[2];
        }
    }
    const allocator = sender.allocator;
    var wanted = try wantedOf(vm, sender, if (target == .undefined and args.len < 3) null else (try vm.toUsvString(target)).bytes);
    errdefer if (wanted) |*known| known.origin.deinit(allocator);
    const moved = try movedOf(vm, sender, transfer);
    const copy = try js_mod.structured_clone.clone(vm, args[0]);
    for (moved) |item| item.array_buffer.detach();

    // The getters can have closed it.
    const receiver = window orelse return drop(&wanted, allocator);
    if (receiver.dom.is_closed) return drop(&wanted, allocator);
    const waiting = &receiver.messages.waiting;
    if (waiting.items.len >= max_waiting) return fail(vm, sender, "DataCloneError", "too many messages wait.", .{});
    try waiting.ensureUnusedCapacity(allocator, 1);
    const origin = try sender.current_origin.serialize(allocator);
    defer allocator.free(origin);
    const text = try vm.heap.newString(origin);
    var engine: BrowserEngine = .{ .state = .of(receiver) };
    const id = try engine.requestLoad(.{ .kind = .other, .node = dom_runtime_mod.none, .url = "", .delays_window = false, .rules = null, .content = "", .finish = bring });
    waiting.appendAssumeCapacity(.{ .id = id, .data = copy, .origin = text, .source = sender.dom.window_id, .wanted = wanted });
}

fn drop(wanted: *?Wanted, allocator: std.mem.Allocator) void {
    if (wanted.*) |*known| known.origin.deinit(allocator);
}

/// `text` is null for the origin of the sender, which "/" says too.
fn wantedOf(vm: *Vm, sender: *Bridge, text: ?[]const u8) !?Wanted {
    if (text) |given| if (std.mem.eql(u8, given, "*")) return null;
    if (text == null or std.mem.eql(u8, text.?, "/")) return .{ .origin = try sender.current_origin.clone(sender.allocator), .number = sender.origin_number };
    if (try js_mod.url.isAbsolute(sender.allocator, text.?)) {
        if (Origin.fromUrl(sender.allocator, text.?)) |origin| return .{ .origin = origin } else |err| if (err == error.OutOfMemory) return err;
    }
    return fail(vm, sender, "SyntaxError", "Invalid target origin '{s}' in a call to 'postMessage'.", .{text.?});
}

/// The buffers that go to the other window instead of being copied. Nothing else can.
fn movedOf(vm: *Vm, sender: *Bridge, transfer: Value) ![]const Value {
    if (transfer == .undefined) return &.{};
    if (transfer != .array) return fail(vm, sender, "TypeError", "The provided value cannot be converted to a sequence.", .{});
    const items = transfer.array.items.items;
    try vm.chargeElements(items.len);
    // As its getters can change the list while the value is copied.
    const own = try vm.heap.newArray();
    for (items, 0..) |item, i| {
        if (item != .array_buffer) return fail(vm, sender, "DataCloneError", "Value at index {d} does not have a transferable type.", .{i});
        if (item.array_buffer.detached) return fail(vm, sender, "DataCloneError", "An ArrayBuffer at index {d} is detached and could not be transferred.", .{i});
        try own.items.append(vm.heap.alloc(), item);
    }
    return own.items.items;
}

/// The turn of a message has come.
fn bring(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    const bridge = &self.state.bridge;
    const waiting = &bridge.messages.waiting;
    const i = for (waiting.items, 0..) |*message, i| {
        if (message.id == load.id) break i;
    } else return;
    const vm = &bridge.js.inner;
    const is_wanted = if (waiting.items[i].wanted) |*wanted| wanted.is(bridge) else true;
    const obj = if (is_wanted) obj: {
        // It stays in the queue meanwhile, where a collection finds it.
        const message = &waiting.items[i];
        const source = cross_origin.windowWith(bridge, message.source);
        break :obj try event_object.newMessageEvent(
            bridge,
            try js_mod.structured_clone.clone(vm, message.data),
            message.origin,
            if (source) |sender| .{ .object = try cross_origin.seenBy(bridge, sender) } else .null_val,
        );
    } else null;
    var done = waiting.orderedRemove(i);
    forget(&done, bridge.allocator);
    if (obj) |event| try window_mod.dispatchObject(bridge, "message", event);
}
