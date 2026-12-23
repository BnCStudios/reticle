//! Decides when a running script reclaims BigInt storage and names every root.
//! Heap objects are never collected, so all stored properties count as live.
const bigint = @import("bigint.zig");

/// `never` and `always` exist so tests can compare results with none and
/// every possible reclaim.
pub const Policy = enum { pressure, always, never };

/// A returning function leaves at least this little behind, because native
/// code that keeps calling back pins whatever earlier calls left.
const return_slack = 8;

/// `returned_limbs` is what a returning function's result occupies above the
/// floor, or null before a statement.
pub fn due(policy: Policy, store: *const bigint.Store, floor: u32, clean: u32, returned_limbs: ?u32) bool {
    if (policy == .never or store.len == floor) return false;
    // Epochs are finite; the last one stays available for the commit.
    if (store.newestEpoch() >= ~@as(u64, 0) - 1) return false;
    if (policy == .always) return true;
    if (returned_limbs) |kept| {
        // The frame is gone, so locals that survived an earlier reclaim may
        // be dead now: count from the floor, not from the last reclaim.
        const left = store.len - floor - kept;
        return left >= return_slack or (left != 0 and store.len > bigint.store_limbs / 2);
    }
    const grown = store.len -| clean;
    if (grown == 0) return false;
    return grown >= (bigint.store_limbs - clean) / 8;
}

pub fn sweep(state: anytype, parser: anytype, returned: anytype, floor: usize, commit: bool) bigint.Error!void {
    var work = try bigint.Sweep.begin(&state.bigints, floor, commit);
    try visitRoots(state, parser, returned, Marker{ .work = &work });
    work.slide();
    try visitRoots(state, parser, returned, Mover{ .work = &work });
}

const Marker = struct {
    work: *bigint.Sweep,

    pub fn visit(self: Marker, value: anytype) bigint.Error!void {
        if (value.* == .bigint) try self.work.keep(value.bigint);
    }
};

const Mover = struct {
    work: *const bigint.Sweep,

    pub fn visit(self: Mover, value: anytype) bigint.Error!void {
        if (value.* == .bigint) value.bigint = self.work.moved(value.bigint);
    }
};

/// `state` fields visited here, checked against the type by `unvisited`.
pub const state_roots = [_][]const u8{ "items", "objects", "collection_entries", "iterator_helpers", "iterator_wrappers" };
/// `arguments_view` borrows the caller's argument list, which was complete
/// before the call and so always lies below the floor. `state` is visited
/// itself, by its own list.
pub const parser_roots = [_][]const u8{ "state", "held_values", "return_value", "thrown", "this_value", "member_this", "cells", "callables", "arguments_view" };

fn visitRoots(state: anytype, parser: anytype, returned: anytype, visitor: anytype) bigint.Error!void {
    for (state.items[0..state.len]) |*binding| {
        // A captured binding lives in its cell; the inline copy is obsolete.
        if (binding.cell != null) binding.value = .undefined;
        try visitor.visit(&binding.value);
    }
    try state.objects.visitValues(visitor);
    for (&state.collection_entries) |*slot| if (slot.*) |*entry| {
        try visitor.visit(&entry.key);
        try visitor.visit(&entry.value);
    };
    for (&state.iterator_wrappers) |*slot| if (slot.*) |*record| {
        try visitor.visit(&record.iterator);
        try visitor.visit(&record.next);
    };
    for (&state.iterator_helpers) |*slot| if (slot.*) |*helper| {
        try visitor.visit(&helper.underlying.iterator);
        try visitor.visit(&helper.underlying.next);
    };
    if (parser) |p| {
        try visitor.visit(&p.return_value);
        try visitor.visit(&p.thrown);
        if (p.this_value) |*value| try visitor.visit(value);
        if (p.member_this) |*receiver| try visitor.visit(&receiver.value);
        for (p.cells[0..p.cell_count]) |*cell| try visitor.visit(&cell.value);
        for (p.callables[0..p.callable_count]) |*closure|
            if (closure.lexical_this) |*value| try visitor.visit(value);
        var held = p.held_values;
        while (held) |node| : (held = node.next) try visitor.visit(node.value);
    }
    if (returned) |value| try visitor.visit(value);
}

/// `behind` holds the types whose pointers led here, since those may point
/// back.
fn holds(comptime Value: type, comptime T: type, comptime behind: []const type) bool {
    if (T == Value) return true;
    return switch (@typeInfo(T)) {
        .optional => |info| holds(Value, info.child, behind),
        .array => |info| holds(Value, info.child, behind),
        .pointer => |info| {
            for (behind) |Seen| if (Seen == info.child) return false;
            return holds(Value, info.child, behind ++ .{info.child});
        },
        inline .@"struct", .@"union" => |info| {
            for (info.field_types) |Field| if (holds(Value, Field, behind)) return true;
            return false;
        },
        else => false,
    };
}

/// The first field of `T` that can hold a `Value` but is not in `listed`,
/// or a listed name that cannot; empty when they agree.
pub fn unvisited(comptime Value: type, comptime T: type, comptime listed: []const []const u8) []const u8 {
    @setEvalBranchQuota(20_000);
    const info = @typeInfo(T).@"struct";
    for (info.field_names, info.field_types) |name, Field| {
        var known = false;
        for (listed) |root| {
            if (name.len == root.len and @import("std").mem.eql(u8, name, root)) known = true;
        }
        if (known != holds(Value, Field, &.{})) return name;
    }
    return "";
}
