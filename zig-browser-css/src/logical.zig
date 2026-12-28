//! Properties that name a side by the direction of the text, such as `margin-inline-start`. In a
//! computed style each is one of the physical ones, and which one tells the `Flow` of the element.

const std = @import("std");
const ComputedStyle = @import("computed_style.zig").ComputedStyle;

const source_text = @import("source_text.zig");

const eql = std.ascii.eqlIgnoreCase;

/// Clockwise from the top, as the shorthands count them.
const Side = enum(u2) { top, right, bottom, left };

/// The direction of lines and of the text in them.
pub const Flow = struct {
    block_start: Side = .top,
    inline_start: Side = .left,

    pub fn of(style: *const ComputedStyle) Flow {
        return .init(style.getOrInitial("writing-mode"), style.getOrInitial("direction"));
    }

    pub fn init(writing_mode: []const u8, direction: []const u8) Flow {
        const upwards = eql(writing_mode, "sideways-lr");
        const block_start: Side = if (source_text.matchesAnyIgnoreCase(writing_mode, &.{ "vertical-rl", "sideways-rl", "tb-rl", "tb" }))
            .right
        else if (eql(writing_mode, "vertical-lr") or upwards)
            .left
        else
            .top;
        const usual: Side = if (block_start == .top) .left else if (upwards) .bottom else .top;
        return .{ .block_start = block_start, .inline_start = if (eql(direction, "rtl")) opposite(usual) else usual };
    }

    fn sideAt(self: Flow, edge: Edge) Side {
        return switch (edge) {
            .block_start => self.block_start,
            .block_end => opposite(self.block_start),
            .inline_start => self.inline_start,
            .inline_end => opposite(self.inline_start),
        };
    }
};

fn opposite(side: Side) Side {
    return @fromBackingInt(@backingInt(side) ^ 2);
}

const Edge = enum { block_start, block_end, inline_start, inline_end };

const Place = union(enum) {
    /// `physical` has the top, right, bottom and left.
    side: Edge,
    /// `physical` has the horizontal and the vertical one.
    axis: enum { @"inline", block },
    /// `physical` has the corners from the top left one, clockwise.
    corner: struct { block: Edge, @"inline": Edge },
};

pub const Longhand = struct {
    name: []const u8,
    place: Place,
    physical: []const []const u8,

    pub fn in(self: *const Longhand, flow: Flow) []const u8 {
        return self.physical[
            switch (self.place) {
                .side => |edge| @backingInt(flow.sideAt(edge)),
                .axis => |axis| @intFromBool((axis == .block) == (flow.block_start == .top)),
                .corner => |corner| blk: {
                    const block = flow.sideAt(corner.block);
                    const in_line = flow.sideAt(corner.@"inline");
                    const bottom = block == .bottom or in_line == .bottom;
                    const right = block == .right or in_line == .right;
                    break :blk if (bottom) (if (right) 2 else 3) else @intFromBool(right);
                },
            }
        ];
    }
};

const edges = [_]struct { []const u8, Edge }{
    .{ "block-start", .block_start },
    .{ "block-end", .block_end },
    .{ "inline-start", .inline_start },
    .{ "inline-end", .inline_end },
};

fn sides(comptime before: []const u8, comptime logical_before: []const u8, comptime after: []const u8) [4]Longhand {
    const physical = [4][]const u8{ before ++ "top" ++ after, before ++ "right" ++ after, before ++ "bottom" ++ after, before ++ "left" ++ after };
    var out: [4]Longhand = undefined;
    for (&out, edges) |*to, edge| to.* = .{ .name = logical_before ++ edge[0] ++ after, .place = .{ .side = edge[1] }, .physical = &physical };
    return out;
}

fn sizes(comptime before: []const u8) [2]Longhand {
    const physical = [2][]const u8{ before ++ "width", before ++ "height" };
    return .{
        .{ .name = before ++ "inline-size", .place = .{ .axis = .@"inline" }, .physical = &physical },
        .{ .name = before ++ "block-size", .place = .{ .axis = .block }, .physical = &physical },
    };
}

const corners = [4][]const u8{ "border-top-left-radius", "border-top-right-radius", "border-bottom-right-radius", "border-bottom-left-radius" };

pub const all = sizes("") ++ sizes("min-") ++ sizes("max-") ++
    sides("margin-", "margin-", "") ++ sides("padding-", "padding-", "") ++ sides("", "inset-", "") ++
    sides("border-", "border-", "-width") ++ sides("border-", "border-", "-style") ++ sides("border-", "border-", "-color") ++
    [_]Longhand{
        .{ .name = "border-start-start-radius", .place = .{ .corner = .{ .block = .block_start, .@"inline" = .inline_start } }, .physical = &corners },
        .{ .name = "border-start-end-radius", .place = .{ .corner = .{ .block = .block_start, .@"inline" = .inline_end } }, .physical = &corners },
        .{ .name = "border-end-start-radius", .place = .{ .corner = .{ .block = .block_end, .@"inline" = .inline_start } }, .physical = &corners },
        .{ .name = "border-end-end-radius", .place = .{ .corner = .{ .block = .block_end, .@"inline" = .inline_end } }, .physical = &corners },
    };

const by_name = std.StaticStringMap(*const Longhand).initComptime(blk: {
    var out: [all.len]struct { []const u8, *const Longhand } = undefined;
    for (&out, &all) |*to, *longhand| to.* = .{ longhand.name, longhand };
    break :blk out;
});

pub fn find(name: []const u8) ?*const Longhand {
    return by_name.get(name);
}

/// The property that `name` is in an element with this style.
pub fn physicalName(style: *const ComputedStyle, name: []const u8) []const u8 {
    return if (find(name)) |longhand| longhand.in(.of(style)) else name;
}

/// The physical properties of the group that `name` belongs to, and whether it is one of them.
/// A declaration of one can take effect on what another of the group sets.
pub const Group = struct {
    /// Tells the groups apart.
    id: [*]const []const u8,
    is_logical: bool,

    pub fn of(name: []const u8) ?Group {
        return groups.get(name);
    }

    /// Whether the two may be the same property, but by another way of naming it.
    pub fn crosses(self: Group, other: Group) bool {
        return self.id == other.id and self.is_logical != other.is_logical;
    }
};

const groups = std.StaticStringMap(Group).initComptime(blk: {
    @setEvalBranchQuota(100_000);
    var out: []const struct { []const u8, Group } = &.{};
    var last: ?[*]const []const u8 = null;
    for (&all) |*longhand| {
        const id = longhand.physical.ptr;
        out = out ++ .{.{ longhand.name, Group{ .id = id, .is_logical = true } }};
        if (last != null and last.? == id) continue;
        last = id;
        for (longhand.physical) |name| out = out ++ .{.{ name, Group{ .id = id, .is_logical = false } }};
    }
    break :blk out[0..out.len].*;
});
