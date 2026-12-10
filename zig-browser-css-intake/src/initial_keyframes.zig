//! Transaction-local sampler for simple named paused t=0 translations.
const std = @import("std");
const cascade = @import("cascade");
const layers = @import("layer_plan.zig");
const keyframes = @import("keyframes.zig");

pub const Sink = struct {
    ctx: *anyopaque,
    enroll: *const fn (*anyopaque, *const keyframes.Keyframes, ?layers.Id) (std.mem.Allocator.Error || keyframes.Error)!void,
};

const Entry = struct {
    name: []const u8,
    initial: ?cascade.Translate.Value,
    layer: ?layers.Id,
};

fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, " \r\t\n\x0c");
}

fn translation(raw: []const u8) ?cascade.Translate.Value {
    // Admit exactly one horizontal translation declaration. In particular
    // do not overlook effects of a second animated property or !important.
    const body = trim(raw);
    const single = if (std.mem.endsWith(u8, body, ";")) trim(body[0 .. body.len - 1]) else body;
    const sep = std.mem.indexOfScalar(u8, single, ':') orelse return null;
    if (!std.ascii.eqlIgnoreCase(trim(single[0..sep]), "transform")) return null;
    const value = trim(single[sep + 1 ..]);
    if (std.mem.indexOfScalar(u8, value, ';') != null or
        !std.ascii.startsWithIgnoreCase(value, "translateX(") or
        std.mem.indexOfScalar(u8, value, ')') != value.len - 1) return null;
    return cascade.Translate.list(value) catch null;
}

fn first(def: *const keyframes.Keyframes) ?cascade.Translate.Value {
    var initial: ?cascade.Translate.Value = null;
    for (def.frames()) |frame| {
        const effect = translation(frame.declarations) orelse return null;
        if (frame.offset == 0) initial = effect;
    }
    return initial;
}

pub const Roster = struct {
    arena: std.mem.Allocator,
    entries: std.ArrayList(Entry) = .empty,
    ranks: [layers.max_layers]u5 = @splat(0),

    pub fn sink(self: *Roster) Sink {
        return .{ .ctx = self, .enroll = enroll };
    }

    pub fn resolveLayers(self: *Roster, plan: *const layers.Plan) void {
        self.ranks = plan.ranks();
    }

    pub fn sampler(self: *const Roster) cascade.InitialKeyframeSampler {
        return .{ .ctx = self, .transform = sample };
    }

    fn enroll(raw: *anyopaque, def: *const keyframes.Keyframes, layer: ?layers.Id) (std.mem.Allocator.Error || keyframes.Error)!void {
        const self: *Roster = @ptrCast(@alignCast(raw));
        for (self.entries.items) |*old| {
            if (old.layer == layer and std.mem.eql(u8, old.name, def.name)) {
                // The last applicable definition in the same layer wins, even if
                // we cannot certify that last definition's effect.
                old.initial = first(def);
                return;
            }
        }
        if (self.entries.items.len == 256) return error.KeyframesLimit;
        const name = try self.arena.dupe(u8, def.name);
        try self.entries.append(self.arena, .{ .name = name, .initial = first(def), .layer = layer });
    }

    fn sample(raw: *const anyopaque, name: []const u8) ?cascade.Translate.Value {
        const self: *const Roster = @ptrCast(@alignCast(raw));
        var winner: ?Entry = null;
        var priority: usize = 0;
        for (self.entries.items) |entry| {
            if (!std.mem.eql(u8, entry.name, name)) continue;
            const rank = if (entry.layer) |id| @as(usize, self.ranks[id]) else layers.max_layers;
            if (winner != null and priority > rank) continue;
            winner = entry;
            priority = rank;
        }
        // A non-sampleable higher winner must not allow an older definition to run.
        return if (winner) |entry| entry.initial else null;
    }
};
