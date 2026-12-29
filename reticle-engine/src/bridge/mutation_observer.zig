//! `MutationObserver` and `MutationRecord`. The document queues the records; one microtask gives them
//! to script.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");
const members_mod = @import("members.zig");
const node_lists = @import("node_lists.zig");
const Numbered = @import("numbered.zig").Numbered;
const shared_mod = @import("shared.zig");

const Bridge = bridge_mod.Bridge;
const Call = members_mod.Call;
const JsObject = js_mod.value.JsObject;
const Native = dom_runtime_mod.MutationObserver;
const NativeRecord = dom_runtime_mod.MutationRecord;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const getter = members_mod.getter;
const method = members_mod.method;

pub const Entry = struct {
    /// Later ones have higher ones.
    id: u64,
    object: *JsObject,
    /// The one that made it. Null when that is closed.
    window: ?*Bridge,
    native: Native,

    pub fn deinit(self: *Entry, _: std.mem.Allocator) void {
        self.native.deinit();
    }
};

/// The observers that script made.
pub const Table = struct {
    entries: Numbered(Entry) = .{},
    /// What the microtask runs.
    deliver: ?*js_mod.value.JsNativeFn = null,
    is_queued: bool = false,

    /// The document that they observe is still there.
    pub fn clear(self: *Table, allocator: std.mem.Allocator) void {
        self.entries.clear(allocator);
        self.deliver = null;
        self.is_queued = false;
    }
};

const Observers = js_mod.internal.Slot(struct { id: u64, callback: Value }, "MutationObserver");

const Record = struct {
    type_name: Value,
    target: Value,
    added: []const Value,
    removed: []const Value,
    /// The lists of these, once script has asked for them.
    added_list: Value = .undefined,
    removed_list: Value = .undefined,
    previous_sibling: Value,
    next_sibling: Value,
    attribute_name: Value,
    attribute_namespace: Value,
    old_value: Value,
};

const Records = js_mod.internal.Slot(Record, "MutationRecord");

pub fn isObserver(val: Value) bool {
    return Observers.of(val) != null;
}

pub fn isRecord(val: Value) bool {
    return Records.of(val) != null;
}

pub const observer: []const members_mod.Member = &.{
    method("disconnect", 0, disconnect),
    method("observe", 1, observe),
    method("takeRecords", 0, takeRecords),
};

pub const record: []const members_mod.Member = &.{
    getter("type", Field("type_name").get),
    getter("target", Field("target").get),
    getter("addedNodes", ListOf("added").get),
    getter("removedNodes", ListOf("removed").get),
    getter("previousSibling", Field("previous_sibling").get),
    getter("nextSibling", Field("next_sibling").get),
    getter("attributeName", Field("attribute_name").get),
    getter("attributeNamespace", Field("attribute_namespace").get),
    getter("oldValue", Field("old_value").get),
};

fn Field(comptime name: []const u8) type {
    return struct {
        fn get(it: *Call) !Value {
            return @field(Records.of(it.this).?, name);
        }
    };
}

fn ListOf(comptime name: []const u8) type {
    return struct {
        fn get(it: *Call) !Value {
            const state = Records.of(it.this).?;
            const list = &@field(state, name ++ "_list");
            if (list.* == .undefined) list.* = try node_lists.fixedList(it.bridge, @field(state, name));
            return list.*;
        }
    };
}

pub fn construct(self: *Bridge, proto: *JsObject, callback: Value) !Value {
    const entries = &self.shared.mutations.entries;
    const made = try Observers.create(&self.js.inner, proto, .{ .id = entries.next_id, .callback = callback });
    _ = try entries.add(self.allocator, .{ .id = entries.next_id, .object = made.object, .window = shared_mod.ifOpen(self), .native = .init(self.allocator, unused, null) });
    return made;
}

/// `deliver` takes the records itself.
fn unused(_: ?*anyopaque, _: []const NativeRecord, _: *Native) void {}

fn entryOf(it: *const Call) *Entry {
    return it.bridge.shared.mutations.entries.find(Observers.of(it.this).?.id).?;
}

fn observe(it: *Call) !Value {
    const vm = it.vm;
    const target = try it.nodeArg(0);
    const given = it.arg(1);
    if (!given.isNullish() and !given.isObjectLike()) return it.fail("TypeError", "The provided value is not of type 'MutationObserverInit'.", .{});

    var options: dom_runtime_mod.MutationObserverInit = .{};
    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(it.bridge.allocator);
    var has_filter = false;
    var has_old_attribute = false;
    var has_old_data = false;
    if (given.isObjectLike()) {
        // In the order of their names, as Web IDL reads them.
        const filter = try vm.getNamed(given, "attributeFilter");
        if (filter != .undefined) {
            has_filter = true;
            for (try listOf(it, filter)) |name| try names.append(it.bridge.allocator, (try vm.valueToString(name)).bytes);
        }
        if (try flag(vm, given, "attributeOldValue")) |on| {
            has_old_attribute = true;
            options.attribute_old_value = on;
        }
        options.attributes = try flag(vm, given, "attributes");
        options.character_data = try flag(vm, given, "characterData");
        if (try flag(vm, given, "characterDataOldValue")) |on| {
            has_old_data = true;
            options.character_data_old_value = on;
        }
        options.child_list = try flag(vm, given, "childList") orelse false;
        options.subtree = try flag(vm, given, "subtree") orelse false;
    }
    if (has_filter) options.attribute_filter = names.items;
    if (options.attributes == null and (has_filter or has_old_attribute)) options.attributes = true;
    if (options.character_data == null and has_old_data) options.character_data = true;
    const attributes = options.attributes orelse false;
    const character_data = options.character_data orelse false;
    if (!options.child_list and !attributes and !character_data) {
        return it.fail("TypeError", "The options object must set at least one of 'attributes', 'characterData', or 'childList' to true.", .{});
    }
    if (options.attribute_old_value and !attributes) {
        return it.fail("TypeError", "The options object may only set 'attributeOldValue' to true when 'attributes' is true or not present.", .{});
    }
    if (has_filter and !attributes) {
        return it.fail("TypeError", "The options object may only set 'attributeFilter' when 'attributes' is true or not present.", .{});
    }
    if (options.character_data_old_value and !character_data) {
        return it.fail("TypeError", "The options object may only set 'characterDataOldValue' to true when 'characterData' is true or not present.", .{});
    }
    // Getters of the options can have run anything but a collection.
    const entry = entryOf(it);
    if (entry.window != null) try entry.native.observe(it.dom(), target, options);
    return .undefined;
}

fn flag(vm: *Vm, options: Value, name: []const u8) !?bool {
    const val = try vm.getNamed(options, name);
    return if (val == .undefined) null else val.isTruthy();
}

fn listOf(it: *Call, val: Value) ![]const Value {
    return try members_mod.sequence(it.vm, val) orelse it.fail("TypeError", "Failed to read the 'attributeFilter' property from 'MutationObserverInit': The provided value cannot be converted to a sequence.", .{});
}

fn disconnect(it: *Call) !Value {
    entryOf(it).native.disconnect();
    return .undefined;
}

fn takeRecords(it: *Call) !Value {
    const entry = entryOf(it);
    const window = entry.window orelse it.bridge;
    const before = window.enter();
    defer window.leave(before);
    return .{ .array = try taken(window, entry) };
}

/// The queued records as objects. No collection runs meanwhile, as this is within a native function.
fn taken(self: *Bridge, entry: *Entry) !*js_mod.value.JsArray {
    const vm = &self.js.inner;
    const out = try vm.heap.newArray();
    const records = try entry.native.takeRecords(self.allocator);
    defer {
        for (records) |*own| own.deinit(self.allocator);
        self.allocator.free(records);
    }
    const proto = try self.interfacePrototype(.MutationRecord);
    try out.items.ensureTotalCapacity(vm.heap.alloc(), records.len);
    for (records) |*own| {
        try vm.chargeElements(16 + 8 * (own.added_nodes.len + own.removed_nodes.len));
        out.items.appendAssumeCapacity(try Records.create(vm, proto, .{
            .type_name = .{ .string = try self.internString(@tagName(own.kind)) },
            .target = try self.wrapNode(own.target),
            .added = try wrapAll(self, own.added_nodes),
            .removed = try wrapAll(self, own.removed_nodes),
            .previous_sibling = try self.wrapNode(own.previous_sibling),
            .next_sibling = try self.wrapNode(own.next_sibling),
            .attribute_name = try textOf(self, own.attribute_name),
            .attribute_namespace = try textOf(self, own.attribute_namespace),
            .old_value = if (own.old_value) |old| .{ .string = try vm.heap.newString(old) } else .null_val,
        }));
    }
    return out;
}

fn textOf(self: *Bridge, text: ?[]const u8) !Value {
    return .{ .string = try self.internString(text orelse return .null_val) };
}

fn wrapAll(self: *Bridge, ids: []const NodeId) ![]const Value {
    if (ids.len == 0) return &.{};
    const out = try self.js.inner.heap.alloc().alloc(Value, ids.len);
    @memset(out, .undefined);
    for (out, ids) |*to, id| to.* = try self.wrapNode(id);
    return out;
}

/// To be called when the document may have changed: has the records delivered once script is done.
pub fn noteChange(self: *Bridge) !void {
    const vm = &self.js.inner;
    const dom = self.dom;
    if (dom.nodes.observer_steps > 0) {
        const steps = dom.nodes.observer_steps;
        dom.nodes.observer_steps = 0;
        // Each is a look into a table.
        try vm.chargeElements(4 *| steps);
    }
    try dom.takeLateError();
    const table = &self.shared.mutations;
    if (!dom.nodes.mutation_microtask_pending or table.is_queued) return;
    // The window of the page is there for as long as any other.
    const page = self.shared.page();
    const before = page.enter();
    defer page.leave(before);
    if (table.deliver == null) table.deliver = try vm.heap.newNativeFn("", deliver, page);
    const promise = try vm.heap.newPromise();
    try vm.enqueueMicrotask(.{
        .reaction = .{ .kind = .then, .on_fulfilled = .{ .native_fn = table.deliver.? }, .on_rejected = .undefined, .next_promise = promise },
        .fulfilled = true,
        .arg = .undefined,
    });
    table.is_queued = true;
}

/// DOM, "notify mutation observers".
fn deliver(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const self = host_fn_mod.bridgeFromCtx(ctx);
    const vm: *Vm = @ptrCast(@alignCast(vm_p));
    const table = &self.shared.mutations;
    table.is_queued = false;
    self.dom.nodes.mutation_microtask_pending = false;
    // Those that do not get theirs now get them with the next change.
    errdefer self.dom.nodes.mutation_microtask_pending = true;

    var due: std.ArrayList(u64) = .empty;
    defer due.deinit(self.allocator);
    for (table.entries.items.items) |entry| if (entry.native.pendingCount() > 0) try due.append(self.allocator, entry.id);
    for (due.items) |id| {
        // An earlier callback may have been the last to know of this one, or have taken its records.
        const entry = table.entries.find(id) orelse continue;
        entry.native.clearTransients();
        if (entry.native.pendingCount() == 0) continue;
        const object: Value = .{ .object = entry.object };
        const callback = Observers.of(object).?.callback;
        const window = entry.window orelse continue;
        if (!shared_mod.isActive(window, callback)) {
            entry.native.clearRecords();
            continue;
        }
        const records: Value = blk: {
            const before = window.enter();
            defer window.leave(before);
            break :blk .{ .array = try taken(window, entry) };
        };
        const reporter = shared_mod.ofFunction(window, callback);
        _ = vm.callHolding(.{object}, callback, object, &.{ records, object }) catch |err| try reporter.reportException(err);
    }
    return .undefined;
}

/// How many nodes the observers and their records name.
pub fn nodeCount(shared: *const shared_mod.Shared) usize {
    var count: usize = 0;
    for (shared.mutations.entries.items.items) |entry| {
        count += entry.native.registrations.count();
        for (entry.native.records.items) |*own| count += 3 + own.added_nodes.len + own.removed_nodes.len;
    }
    return count;
}
