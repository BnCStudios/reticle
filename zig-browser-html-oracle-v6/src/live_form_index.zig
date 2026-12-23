//! Read-only per-tree association for the parser's stable node IDs.
//! Stores no VM handles and never authorizes a mutation, event, or fetch.
const std = @import("std");
const owner = @import("form_owner.zig");

pub const Id = u16;
pub const Role = enum { other, form, control };
pub const Pick = union(enum) { none, one: Id, multiple };
pub const Query = union(enum) {
    role,
    owner,
    count: ?[]const u8,
    at: struct { index: u32, name: ?[]const u8 },
    named: []const u8,
};
pub const Result = union(enum) { role: Role, owner: ?Id, count: usize, at: ?Id, named: Pick };

/// Values and attributes are borrowed from the actual parser tree. A view
/// must never outlive that tree or be used across a successful mutation.
pub const Node = struct {
    role: Role = .other,
    parent: ?Id = null,
    parser_hint: ?Id = null,
    id: ?[]const u8 = null,
    name: ?[]const u8 = null,
    explicit: ?[]const u8 = null,
    included: bool = false,
};

const Cell = struct {
    role: Role = .other,
    present: bool = false,
    nearest: ?Id = null,
    owner: ?Id = null,
    first: ?Id = null,
    last: ?Id = null,
    next: ?Id = null,
    count: u16 = 0,
};

pub fn charge(fuel: *usize, amount: usize) error{WorkLimit}!void {
    if (amount > fuel.*) return error.WorkLimit;
    fuel.* -= amount;
}

pub fn textCost(bytes: []const u8) usize {
    return 1 + bytes.len / 16;
}

pub const Index = struct {
    root: ?Id = null,
    connected: bool = false,
    cells: std.ArrayList(Cell) = .empty,
    ids: std.StringHashMapUnmanaged(Id) = .empty,

    pub fn deinit(self: *Index, a: std.mem.Allocator) void {
        self.ids.deinit(a);
        self.cells.deinit(a);
        self.* = .{};
    }

    pub fn invalidate(self: *Index) void {
        self.root = null;
    }

    /// Two bounded preorder passes, with allocations retained on reuse. The
    /// first-ID map honors a non-form earlier ID, not just earlier forms.
    /// Cache validity is published only after every real node is processed.
    pub fn ensure(self: *Index, a: std.mem.Allocator, view: anytype, root: Id, connected: bool, fuel: *usize) !void {
        if (self.root == @as(?Id, root) and self.connected == connected) return;
        self.invalidate();
        self.ids.clearRetainingCapacity();
        const size = view.size();
        if (size > std.math.maxInt(Id) or root >= size) return error.InvalidFormTree;
        try charge(fuel, size);
        try self.cells.resize(a, size);
        @memset(self.cells.items, .{});

        var next: ?Id = root;
        while (next) |id| : (next = view.next(root, id)) {
            if (id >= size or self.cells.items[id].present) return error.InvalidFormTree;
            const info = try view.describe(id, fuel);
            self.cells.items[id].present = true;
            self.cells.items[id].role = info.role;
            if (connected) {
                if (info.id) |value| {
                    if (value.len != 0) {
                        try charge(fuel, textCost(value));
                        const slot = try self.ids.getOrPut(a, value);
                        if (!slot.found_existing) slot.value_ptr.* = id;
                    }
                }
            }
        }

        next = root;
        while (next) |id| : (next = view.next(root, id)) {
            const info = try view.describe(id, fuel);
            const cell = &self.cells.items[id];
            if (id != root) {
                const p = info.parent orelse return error.InvalidFormTree;
                if (p >= size or !self.cells.items[p].present) return error.InvalidFormTree;
                const parent = self.cells.items[p];
                cell.nearest = if (parent.role == .form) p else parent.nearest;
            }
            if (info.role != .control) continue;
            var explicit: owner.Explicit = .absent;
            if (connected) {
                if (info.explicit) |key| {
                    try charge(fuel, textCost(key));
                    const target: ?Id = if (key.len == 0) null else self.ids.get(key);
                    explicit = .{ .present = if (target) |t| if (self.cells.items[t].role == .form) t else null else null };
                }
            }
            const hint = if (connected) info.parser_hint else null;
            const same_tree_hint: ?Id = if (hint) |t|
                if (t < size and self.cells.items[t].present and self.cells.items[t].role == .form) t else null
            else
                null;
            cell.owner = owner.select(id, .{
                .explicit = explicit,
                .parser_hint = same_tree_hint,
                .nearest_ancestor = cell.nearest,
            }).form;
            const form_id = cell.owner orelse continue;
            if (!info.included) continue;
            const form = &self.cells.items[form_id];
            if (form.last) |last| self.cells.items[last].next = id else form.first = id;
            form.last = id;
            if (form.count == std.math.maxInt(u16)) return error.InvalidFormTree;
            form.count += 1;
        }
        self.connected = connected;
        self.root = root;
    }

    fn memberMatches(info: Node, key: []const u8, fuel: *usize) !bool {
        if (info.id) |id| {
            try charge(fuel, textCost(id));
            if (std.mem.eql(u8, id, key)) return true;
        }
        if (info.name) |name| {
            try charge(fuel, textCost(name));
            if (std.mem.eql(u8, name, key)) return true;
        }
        return false;
    }

    pub fn read(self: *const Index, view: anytype, id: Id, query: Query, fuel: *usize) !Result {
        try charge(fuel, 1);
        if (self.root == null or id >= self.cells.items.len or !self.cells.items[id].present) return error.InvalidFormTree;
        const cell = self.cells.items[id];
        switch (query) {
            .role => return .{ .role = cell.role },
            .owner => return .{ .owner = cell.owner },
            else => if (cell.role != .form) return error.InvalidFormTree,
        }

        const key: ?[]const u8 = switch (query) {
            .count => |name| name,
            .at => |q| q.name,
            .named => |name| name,
            else => unreachable,
        };
        if (key) |name| {
            try charge(fuel, textCost(name));
            if (name.len == 0) return switch (query) {
                .count => .{ .count = 0 },
                .at => .{ .at = null },
                .named => .{ .named = .none },
                else => unreachable,
            };
        } else switch (query) {
            .count => return .{ .count = cell.count },
            .at => |q| if (q.index >= cell.count) return .{ .at = null },
            else => unreachable,
        }

        var first: ?Id = null;
        var count: usize = 0;
        var cursor = cell.first;
        while (cursor) |element| : (cursor = self.cells.items[element].next) {
            try charge(fuel, 1);
            if (key) |name| {
                if (!try memberMatches(try view.describe(element, fuel), name, fuel)) continue;
            }
            switch (query) {
                .at => |q| if (count == q.index) return .{ .at = element },
                .named => {
                    if (first != null) return .{ .named = .multiple };
                    first = element;
                },
                else => {},
            }
            count += 1;
        }
        return switch (query) {
            .at => .{ .at = null },
            .count => .{ .count = count },
            .named => .{ .named = if (first) |id_value| .{ .one = id_value } else .none },
            else => unreachable,
        };
    }
};
