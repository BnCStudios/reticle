//! Fixed algorithm for a proof-owned subset of CSS stacking. Entries have
//! only independently painted solid rectangle primitives. No inline paint
//! phases, floats, opacity grouping, top layer, or controls are admitted.
const std = @import("std");

pub const max_items: usize = 256;
const max_contexts: usize = 24;
const max_scope_depth: usize = 8;

pub const Entry = struct {
    parent: ?usize,
    phase: enum { normal, positioned_auto, context },
    level: i32 = 0,
};

fn phase(entry: Entry) u3 {
    return switch (entry.phase) {
        .normal => 1,
        .positioned_auto => 2,
        .context => if (entry.level < 0) 0 else if (entry.level == 0) 2 else 3,
    };
}

fn before(entries: []const Entry, a: usize, b: usize) bool {
    const ap = phase(entries[a]);
    const bp = phase(entries[b]);
    if (ap != bp) return ap < bp;
    if ((ap == 0 or ap == 3) and entries[a].level != entries[b].level)
        return entries[a].level < entries[b].level;
    return a < b;
}

const Schedule = struct {
    items: []const Entry,
    containing: []const usize,
    ranks: []u16,
    next: usize = 0,

    fn emit(self: *@This(), scope: usize, depth: usize) error{UnsupportedIsolationOrder}!void {
        if (depth > max_scope_depth) return error.UnsupportedIsolationOrder;
        // A context's own background precedes its negative child contexts.
        if (scope != self.items.len) {
            self.ranks[scope] = @intCast(self.next);
            self.next += 1;
        }
        var ordered: [max_items]usize = undefined;
        var kept: usize = 0;
        for (self.containing, 0..) |owner, at| {
            if (owner != scope) continue;
            var slot = kept;
            while (slot != 0 and before(self.items, at, ordered[slot - 1])) : (slot -= 1)
                ordered[slot] = ordered[slot - 1];
            ordered[slot] = at;
            kept += 1;
        }
        for (ordered[0..kept]) |at| {
            if (self.items[at].phase == .context) {
                try self.emit(at, depth + 1);
            } else {
                self.ranks[at] = @intCast(self.next);
                self.next += 1;
            }
        }
    }
};

pub fn schedule(entries: []const Entry, ranks: []u16) error{UnsupportedIsolationOrder}!void {
    if (entries.len > max_items or ranks.len != entries.len) return error.UnsupportedIsolationOrder;
    var containing: [max_items]usize = undefined;
    var contexts: usize = 0;
    for (entries, 0..) |item, i| {
        if (item.phase == .context) {
            contexts += 1;
            if (contexts > max_contexts) return error.UnsupportedIsolationOrder;
        } else if (item.level != 0) return error.UnsupportedIsolationOrder;
        containing[i] = if (item.parent) |p| owner: {
            if (p >= i or entries[p].phase == .positioned_auto) return error.UnsupportedIsolationOrder;
            break :owner if (entries[p].phase == .context) p else containing[p];
        } else entries.len;
    }
    var plan: Schedule = .{ .items = entries, .containing = containing[0..entries.len], .ranks = ranks };
    try plan.emit(entries.len, 0);
    if (plan.next != entries.len) return error.UnsupportedIsolationOrder;
}

test "nested positive and negative levels cannot escape the parent context" {
    const entries = [_]Entry{
        .{ .parent = null, .phase = .context },
        .{ .parent = 0, .phase = .context, .level = 10 },
        .{ .parent = 0, .phase = .normal },
        .{ .parent = 0, .phase = .context, .level = -7 },
        .{ .parent = null, .phase = .context, .level = 2 },
        .{ .parent = null, .phase = .normal },
    };
    var ranks: [entries.len]u16 = undefined;
    try schedule(&entries, &ranks);
    try std.testing.expectEqualDeep([_]u16{ 1, 4, 3, 2, 5, 0 }, ranks);
}

test "unknown positioned auto subtree and unstable parents cannot enter" {
    var ranks: [2]u16 = undefined;
    try std.testing.expectError(error.UnsupportedIsolationOrder, schedule(&.{
        .{ .parent = null, .phase = .positioned_auto }, .{ .parent = 0, .phase = .normal },
    }, &ranks));
    try std.testing.expectError(error.UnsupportedIsolationOrder, schedule(&.{
        .{ .parent = 1, .phase = .context }, .{ .parent = null, .phase = .normal },
    }, &ranks));
}
