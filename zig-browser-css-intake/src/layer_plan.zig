//! Closed static author cascade layer roster. Creation order is local to an
//! ordered sibling list; a child's normal ranks precede its parent's ordinary
//! declarations. Important precedence reverses these normal ranks.
const std = @import("std");

pub const Error = error{ UnsupportedLayerName, LayerLimit };
pub const Id = u5;
pub const max_layers: usize = 31;
// Rule proof and compiled rule bounds are independent of normalization.
pub const max_proof_rules: usize = 4096;
// Retain up to 64 KiB of per-rule metadata without discarding any offsets.
// The 27-bit byte offset covers every admitted source profile.
pub const mark_byte_budget: usize = 64 * 1024;
pub const Mark = packed struct(u32) { offset: u27, id: Id };
pub const max_layered_rules: usize = mark_byte_budget / @sizeOf(Mark);
const Name = struct { parent: ?Id, len: usize = 0, bytes: [48]u8 = undefined };
const ws = " \t\r\n\x0c";

pub const Plan = struct {
    names: [max_layers]Name = undefined,
    count: usize = 0,
    storage: []Mark,
    marked: usize = 0,

    pub fn init(storage: []Mark) Plan {
        return .{ .storage = storage };
    }

    fn namePart(raw: []const u8) bool {
        if (raw.len == 0 or raw.len > 48) return false;
        const first = raw[0];
        if (!(std.ascii.isAlphabetic(first) or first == '_')) return false;
        for (raw[1..]) |ch| if (!(std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '-')) return false;
        for ([_][]const u8{ "initial", "inherit", "unset", "revert", "revert-layer", "default" }) |reserved| {
            if (std.ascii.eqlIgnoreCase(raw, reserved)) return false;
        }
        return true;
    }

    fn record(self: *Plan, parent: ?Id, name: ?[]const u8) Error!Id {
        if (name) |actual| for (self.names[0..self.count], 0..) |n, i| {
            if (n.parent == parent and n.len != 0 and std.mem.eql(u8, n.bytes[0..n.len], actual)) return @intCast(i);
        };
        if (self.count == self.names.len) return error.LayerLimit;
        const id: Id = @intCast(self.count);
        const node = &self.names[self.count];
        node.* = .{ .parent = parent };
        if (name) |actual| {
            node.len = actual.len;
            @memcpy(node.bytes[0..node.len], actual);
        }
        self.count += 1;
        return id;
    }

    pub fn block(self: *Plan, parent: ?Id, prelude: []const u8) Error!Id {
        const name = std.mem.trim(u8, prelude, ws);
        if (name.len == 0) return self.record(parent, null);
        return self.named(parent, name);
    }

    fn named(self: *Plan, parent: ?Id, name: []const u8) Error!Id {
        var at = parent;
        var parts = std.mem.splitScalar(u8, name, '.');
        while (parts.next()) |part| {
            if (!namePart(part)) return error.UnsupportedLayerName;
            at = try self.record(at, part);
        }
        return at orelse error.UnsupportedLayerName;
    }

    pub fn statement(self: *Plan, parent: ?Id, prelude: []const u8) Error!void {
        var parts = std.mem.splitScalar(u8, prelude, ',');
        while (parts.next()) |raw| _ = try self.named(parent, std.mem.trim(u8, raw, ws));
    }

    pub fn mark(self: *Plan, offset: usize, id: Id) Error!void {
        if (self.marked == self.storage.len or offset > std.math.maxInt(u27)) return error.LayerLimit;
        std.debug.assert(self.marked == 0 or self.storage[self.marked - 1].offset < offset);
        self.storage[self.marked] = .{ .offset = @intCast(offset), .id = id };
        self.marked += 1;
    }

    fn visit(self: *const Plan, parent: ?Id, next: *usize, output: *[max_layers]u5) void {
        for (self.names[0..self.count], 0..) |node, index| {
            const id: Id = @intCast(index);
            if (node.parent != parent) continue;
            self.visit(id, next, output);
            output[index] = @intCast(next.*);
            next.* += 1;
        }
    }

    pub fn ranks(self: *const Plan) [max_layers]u5 {
        var result: [max_layers]u5 = undefined;
        var next: usize = 0;
        self.visit(null, &next, &result);
        std.debug.assert(next == self.count);
        return result;
    }
};

test "packed layered rule metadata keeps every offset and has deterministic overflow" {
    var marks: [max_layered_rules]Mark = undefined;
    try std.testing.expectEqual(mark_byte_budget, @sizeOf(@TypeOf(marks)));
    var plan = Plan.init(&marks);
    const main = try plan.block(null, "main");
    const utility = try plan.block(main, "utility");
    try std.testing.expectError(error.LayerLimit, plan.mark(@as(usize, std.math.maxInt(u27)) + 1, main));
    for (0..marks.len) |i| try plan.mark(17 + i * 19, if (i % 2 == 0) main else utility);
    try std.testing.expectError(error.LayerLimit, plan.mark(17 + marks.len * 19, main));
    try std.testing.expectEqual(marks.len, plan.marked);
    for (marks, 0..) |mark, i| {
        try std.testing.expectEqual(@as(usize, 17 + i * 19), @as(usize, mark.offset));
        try std.testing.expectEqual(if (i % 2 == 0) main else utility, mark.id);
    }
    const order = plan.ranks();
    try std.testing.expectEqual(@as(u5, 0), order[utility]);
    try std.testing.expectEqual(@as(u5, 1), order[main]);
}
