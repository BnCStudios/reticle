//! Closed static author cascade layer roster. Creation order is local to an
//! ordered sibling list; a child's normal ranks precede its parent's ordinary
//! declarations. Important precedence reverses these normal ranks.
const std = @import("std");

pub const Error = error{ UnsupportedLayerName, LayerLimit };
pub const Id = u5;
pub const max_layers: usize = 31;
pub const max_layered_rules: usize = 4096;
pub const Mark = struct { offset: usize, id: Id };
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
        if (self.marked == self.storage.len) return error.LayerLimit;
        std.debug.assert(self.marked == 0 or self.storage[self.marked - 1].offset < offset);
        self.storage[self.marked] = .{ .offset = offset, .id = id };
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
