//! Per-document, arena-owned registration metadata. Group eligibility is
//! already resolved by the stylesheet flattener; no declarations are erased.
const std = @import("std");
const cascade = @import("cascade");
const reg = cascade.RegisteredProperties;
const layer = @import("layer_plan.zig");

const limit = 256;
const Fault = reg.Error || std.mem.Allocator.Error;
const Candidate = struct { entry: reg.Registration, layer_id: ?layer.Id };
const ws = " \t\r\n\x0c";
fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, ws);
}
fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

pub const Registry = struct {
    arena: std.mem.Allocator,
    candidates: std.ArrayList(Candidate) = .empty,

    pub fn enroll(raw: *anyopaque, name: []const u8, body: []const u8, layer_id: ?layer.Id) Fault!void {
        const self: *Registry = @ptrCast(@alignCast(raw));
        if (!cascade.customName(name) or body.len > 2048) return error.UnsupportedPropertyRegistration;
        var syntax: ?reg.Syntax = null;
        var inherits: ?bool = null;
        var initial: ?[]const u8 = null;
        var rest = trim(body);
        while (rest.len != 0) {
            if (std.mem.startsWith(u8, rest, "/*")) {
                const end = std.mem.indexOfPos(u8, rest, 2, "*/") orelse return error.UnsupportedPropertyRegistration;
                rest = trim(rest[end + 2 ..]);
                continue;
            }
            const end = cascade.declarationEnd(rest) catch return error.UnsupportedPropertyRegistration;
            const descriptor = trim(rest[0..end]);
            rest = if (end < rest.len) trim(rest[end + 1 ..]) else "";
            if (descriptor.len == 0) continue;
            const split = std.mem.indexOfScalar(u8, descriptor, ':') orelse return error.UnsupportedPropertyRegistration;
            const kind = trim(descriptor[0..split]);
            const value = trim(descriptor[split + 1 ..]);
            if ((cascade.declarationImportantAt(value) catch return error.UnsupportedPropertyRegistration) != null) return error.UnsupportedPropertyRegistration;
            if (eq(kind, "syntax")) {
                if (syntax != null) return error.UnsupportedPropertyRegistration;
                syntax = try reg.syntaxString(value);
            } else if (eq(kind, "inherits")) {
                if (inherits != null) return error.UnsupportedPropertyRegistration;
                inherits = if (eq(value, "true")) true else if (eq(value, "false")) false else return error.UnsupportedPropertyRegistration;
            } else if (eq(kind, "initial-value")) {
                if (initial != null) return error.UnsupportedPropertyRegistration;
                initial = value;
            }
        }
        const kind = syntax orelse return;
        const does_inherit = inherits orelse return;
        const owned: ?[]const u8 = if (initial) |value| b: {
            if (kind == .universal) {
                for ([_][]const u8{ "inherit", "initial", "unset", "revert", "revert-layer" }) |wide|
                    if (eq(value, wide)) return;
                if (std.ascii.findIgnoreCase(value, "var(") != null or
                    std.ascii.findIgnoreCase(value, "env(") != null or
                    std.ascii.findIgnoreCase(value, "attr(") != null or
                    std.mem.indexOf(u8, value, "/*") != null) return error.UnsupportedPropertyRegistration;
            }
            switch (reg.compute(kind, value)) {
                .borrowed => |v| break :b try self.arena.dupe(u8, v),
                .encoded => |v| break :b try self.arena.dupe(u8, v.slice()),
                .invalid => return,
                .unsupported => return error.UnsupportedPropertyRegistration,
            }
        } else if (kind == .universal) null else return;
        if (self.candidates.items.len == limit) return error.UnsupportedPropertyRegistration;
        try self.candidates.append(self.arena, .{
            .entry = .{ .name = try self.arena.dupe(u8, name), .syntax = kind, .inherits = does_inherit, .initial = owned },
            .layer_id = layer_id,
        });
    }

    pub fn finish(self: Registry, order: *const layer.Plan) Fault![]const reg.Registration {
        if (self.candidates.items.len == 0) return &.{};
        const ranked = order.ranks();
        const owned = try self.arena.alloc(reg.Registration, self.candidates.items.len);
        var ranks: [limit]usize = undefined;
        var count: usize = 0;
        for (self.candidates.items) |candidate| {
            const rank: usize = if (candidate.layer_id) |id| ranked[id] else layer.max_layers;
            for (owned[0..count], 0..) |*found, i| {
                if (!std.mem.eql(u8, found.name, candidate.entry.name)) continue;
                if (rank >= ranks[i]) {
                    found.* = candidate.entry;
                    ranks[i] = rank;
                }
                break;
            } else {
                owned[count] = candidate.entry;
                ranks[count] = rank;
                count += 1;
            }
        }
        return owned[0..count];
    }
};
