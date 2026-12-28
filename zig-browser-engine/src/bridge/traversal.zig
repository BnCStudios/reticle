//! `TreeWalker`, `NodeIterator` and `NodeFilter`. The walks are those of the document's own; here a
//! filter is what script gave.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const members_mod = @import("members.zig");
const Numbered = @import("numbered.zig").Numbered;

const Call = members_mod.Call;
const Dom = dom_runtime_mod.Dom;
const FilterResult = dom_runtime_mod.FilterResult;
const JsObject = js_mod.value.JsObject;
const NativeIterator = dom_runtime_mod.NodeIterator;
const NativeWalker = dom_runtime_mod.TreeWalker;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const accessor = members_mod.accessor;
const constant = members_mod.constant;
const getter = members_mod.getter;
const method = members_mod.method;

const Walker = struct {
    root: Value,
    current: Value,
    what_to_show: u32,
    filter: Value,
    /// While the filter runs.
    is_active: bool = false,
};

const Iterator = struct {
    root: Value,
    what_to_show: u32,
    filter: Value,
    is_active: bool = false,
    id: u64,
};

const Walkers = js_mod.internal.Slot(Walker, "TreeWalker");
const Iterators = js_mod.internal.Slot(Iterator, "NodeIterator");

pub const IteratorEntry = struct {
    /// Later ones have higher ones.
    id: u64,
    object: *JsObject,
    native: NativeIterator,

    pub fn deinit(_: *IteratorEntry, _: std.mem.Allocator) void {}
};

/// The iterators that script made. The document moves them on when it loses nodes.
pub const Table = struct {
    entries: Numbered(IteratorEntry) = .{},
    /// How many there may be before a collection should look for unused ones.
    due: usize = least_due,

    const least_due = 256;

    /// The document of them is still there.
    pub fn clear(self: *Table, dom: *Dom, allocator: std.mem.Allocator) void {
        dom.nodes.iterators.clearRetainingCapacity();
        self.entries.clear(allocator);
        self.due = least_due;
    }

    pub fn forget(self: *Table, dom: *Dom, allocator: std.mem.Allocator, tracer: *const js_mod.Tracer) void {
        self.entries.forget(allocator, tracer);
        dom.nodes.iterators.clearRetainingCapacity();
        for (self.entries.items.items) |entry| dom.nodes.iterators.appendAssumeCapacity(&entry.native);
        self.due = @max(least_due, 2 * self.entries.items.items.len);
    }
};

pub fn isWalker(val: Value) bool {
    return Walkers.of(val) != null;
}

pub fn isIterator(val: Value) bool {
    return Iterators.of(val) != null;
}

pub const document: []const members_mod.Member = &.{
    method("createNodeIterator", 1, createNodeIterator),
    method("createTreeWalker", 1, createTreeWalker),
};

pub const walker: []const members_mod.Member = &.{
    getter("root", Shared(Walkers).root),
    getter("whatToShow", Shared(Walkers).whatToShow),
    getter("filter", Shared(Walkers).filter),
    accessor("currentNode", currentNode, setCurrentNode),
    method("firstChild", 0, Walk(NativeWalker.firstChild).call),
    method("lastChild", 0, Walk(NativeWalker.lastChild).call),
    method("nextNode", 0, Walk(NativeWalker.nextNode).call),
    method("nextSibling", 0, Walk(NativeWalker.nextSibling).call),
    method("parentNode", 0, Walk(NativeWalker.parentNode).call),
    method("previousNode", 0, Walk(NativeWalker.previousNode).call),
    method("previousSibling", 0, Walk(NativeWalker.previousSibling).call),
};

pub const iterator: []const members_mod.Member = &.{
    getter("root", Shared(Iterators).root),
    getter("referenceNode", referenceNode),
    getter("pointerBeforeReferenceNode", pointerBeforeReferenceNode),
    getter("whatToShow", Shared(Iterators).whatToShow),
    getter("filter", Shared(Iterators).filter),
    method("detach", 0, detach),
    method("nextNode", 0, Step(NativeIterator.nextNode).call),
    method("previousNode", 0, Step(NativeIterator.previousNode).call),
};

pub const filter_constants: []const members_mod.Member = &.{
    constant("FILTER_ACCEPT", 1),
    constant("FILTER_REJECT", 2),
    constant("FILTER_SKIP", 3),
    constant("SHOW_ALL", 0xffff_ffff),
    constant("SHOW_ELEMENT", 0x1),
    constant("SHOW_ATTRIBUTE", 0x2),
    constant("SHOW_TEXT", 0x4),
    constant("SHOW_CDATA_SECTION", 0x8),
    constant("SHOW_ENTITY_REFERENCE", 0x10),
    constant("SHOW_ENTITY", 0x20),
    constant("SHOW_PROCESSING_INSTRUCTION", 0x40),
    constant("SHOW_COMMENT", 0x80),
    constant("SHOW_DOCUMENT", 0x100),
    constant("SHOW_DOCUMENT_TYPE", 0x200),
    constant("SHOW_DOCUMENT_FRAGMENT", 0x400),
    constant("SHOW_NOTATION", 0x800),
};

const Arguments = struct { root: NodeId, what_to_show: u32, filter: Value };

fn argumentsOf(it: *Call) !Arguments {
    const root = try it.nodeArg(0);
    const what = if (it.arg(1) == .undefined) dom_runtime_mod.WhatToShow.SHOW_ALL else try it.index(1);
    const filter = it.arg(2);
    if (!filter.isNullish() and !filter.isObjectLike()) return it.wrongType(2, "NodeFilter");
    return .{ .root = root, .what_to_show = what, .filter = if (filter == .undefined) .null_val else filter };
}

fn createTreeWalker(it: *Call) !Value {
    const given = try argumentsOf(it);
    const root = try it.wrap(given.root);
    return try Walkers.create(it.vm, try it.bridge.interfacePrototype(.TreeWalker), .{
        .root = root,
        .current = root,
        .what_to_show = given.what_to_show,
        .filter = given.filter,
    });
}

fn createNodeIterator(it: *Call) !Value {
    const self = it.bridge;
    const given = try argumentsOf(it);
    const table = &self.shared.iterators;
    self.hurryWhenFull(table.entries.items.items.len, table.due);
    const id = table.entries.next_id;
    const made = try Iterators.create(it.vm, try self.interfacePrototype(.NodeIterator), .{
        .root = try it.wrap(given.root),
        .what_to_show = given.what_to_show,
        .filter = given.filter,
        .id = id,
    });
    try self.dom.nodes.iterators.ensureUnusedCapacity(self.dom.allocator, 1);
    const entry = try table.entries.add(self.allocator, .{ .id = id, .object = made.object, .native = .init(self.dom, given.root, given.what_to_show, null, null) });
    self.dom.watchIterator(&entry.native) catch unreachable;
    return made;
}

fn Shared(comptime Objects: type) type {
    return struct {
        fn root(it: *Call) !Value {
            return Objects.of(it.this).?.root;
        }

        fn whatToShow(it: *Call) !Value {
            return members_mod.number(Objects.of(it.this).?.what_to_show);
        }

        fn filter(it: *Call) !Value {
            return Objects.of(it.this).?.filter;
        }
    };
}

const Filter = struct {
    it: *Call,
    filter: Value,
    is_active: *bool,

    /// DOM, "to filter a node".
    fn ask(ctx: ?*anyopaque, _: *const Dom, id: NodeId) anyerror!FilterResult {
        const self: *Filter = @ptrCast(@alignCast(ctx.?));
        const vm = self.it.vm;
        const node = try self.it.wrap(id);
        self.is_active.* = true;
        defer self.is_active.* = false;
        const held = .{ self.it.this, node };
        const result = if (self.filter.isCallable())
            try vm.callHolding(held, self.filter, .undefined, &.{node})
        else result: {
            const accept = try vm.getNamed(self.filter, "acceptNode");
            if (!accept.isCallable()) return self.it.fail("TypeError", "The provided callback interface 'NodeFilter' has no function 'acceptNode'.", .{});
            break :result try vm.callHolding(held, accept, self.filter, &.{node});
        };
        const n = (Value{ .number = try vm.toNumber(result) }).toInt32();
        return switch (@as(u16, @truncate(@as(u32, @bitCast(n))))) {
            1 => .accept,
            2 => .reject,
            else => .skip,
        };
    }
};

/// Runs one step of `native`, whose filter is that of `state`.
fn run(it: *Call, state: anytype, native: anytype, comptime step: anytype) !Value {
    if (state.is_active) return it.fail("InvalidStateError", "The filter is already running.", .{});
    var filter: Filter = .{ .it = it, .filter = state.filter, .is_active = &state.is_active };
    if (state.filter != .null_val) {
        native.filter = Filter.ask;
        native.filter_ctx = &filter;
    }
    defer {
        native.filter = null;
        native.filter_ctx = null;
    }
    // The walk goes on from nodes that the filter can take out.
    const outer = it.dom().holdNodes();
    defer it.dom().nodes.held_below = outer;
    native.work = 0;
    const found = step(native);
    try it.vm.chargeElements(4 *| native.work);
    return try it.wrap(try found orelse return .null_val);
}

fn Walk(comptime step: anytype) type {
    return struct {
        fn call(it: *Call) !Value {
            const state = Walkers.of(it.this).?;
            const root = members_mod.nodeOf(state.root);
            var native: NativeWalker = .init(it.dom(), root, state.what_to_show, null, null);
            native.current_node = members_mod.nodeOf(state.current);
            const found = try run(it, state, &native, step);
            if (found != .null_val) state.current = found;
            return found;
        }
    };
}

fn Step(comptime step: anytype) type {
    return struct {
        fn call(it: *Call) !Value {
            const state = Iterators.of(it.this).?;
            return try run(it, state, &it.bridge.shared.iterators.entries.find(state.id).?.native, step);
        }
    };
}

fn currentNode(it: *Call) !Value {
    return Walkers.of(it.this).?.current;
}

fn setCurrentNode(it: *Call) !Value {
    if (it.optionalNode(0) == null) return it.fail("TypeError", "Failed to convert value to 'Node'.", .{});
    Walkers.of(it.this).?.current = it.arg(0);
    return .undefined;
}

fn nativeOf(it: *const Call) *const NativeIterator {
    return &it.bridge.shared.iterators.entries.find(Iterators.of(it.this).?.id).?.native;
}

fn referenceNode(it: *Call) !Value {
    return try it.wrap(nativeOf(it).reference_node);
}

fn pointerBeforeReferenceNode(it: *Call) !Value {
    return members_mod.boolean(nativeOf(it).pointer_before_reference_node);
}

/// Does nothing, as in the standard.
fn detach(_: *Call) !Value {
    return .undefined;
}
