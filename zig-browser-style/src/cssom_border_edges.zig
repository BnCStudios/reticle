//! Computed CSSOM border source components. Map typed logical sides only
//! after writing-mode and direction are known. No border paint assumptions.
const std = @import("std");
const values = @import("cssom_values.zig");
const Tokens = @import("visual_values.zig").Tokens;
const S = values.Serial;
const Fault = values.Fault;
const Color = @import("color_cssom.zig");

pub const Field = enum { style, width, color, shorthand };
pub const Writing = enum { horizontal, vertical_lr, vertical_rl, sideways_lr };
pub const Edges = struct {
    writing: Writing = .horizontal,
    rtl: bool = false,

    fn logical(self: Edges, index: u2) u2 {
        const reverse_inline = self.rtl != (self.writing == .sideways_lr);
        // Logical order is block-start, block-end, inline-start, inline-end;
        // physical order is top, right, bottom, left.
        return switch (index) {
            0 => switch (self.writing) {
                .horizontal => 0,
                .vertical_lr, .sideways_lr => 3,
                .vertical_rl => 1,
            },
            1 => switch (self.writing) {
                .horizontal => 2,
                .vertical_lr, .sideways_lr => 1,
                .vertical_rl => 3,
            },
            2 => if (self.writing == .horizontal) (if (self.rtl) @as(u2, 1) else 3) else if (reverse_inline) @as(u2, 2) else 0,
            3 => if (self.writing == .horizontal) (if (self.rtl) @as(u2, 3) else 1) else if (reverse_inline) @as(u2, 0) else 2,
        };
    }
};

pub const Scope = union(enum) {
    physical_side: u2,
    logical_side: u2,
    axes: u1, // 0 is block, 1 is inline.
    all,
    fn len(self: Scope) usize {
        return switch (self) {
            .physical_side, .logical_side => 1,
            .axes => 2,
            .all => 4,
        };
    }
    fn physical(self: Scope, layout: Edges, idx: usize) u2 {
        return switch (self) {
            .all => @intCast(idx),
            .physical_side => |i| i,
            .logical_side => |i| layout.logical(i),
            .axes => |i| layout.logical(@intCast(@as(usize, i) * 2 + idx)),
        };
    }
};

pub const Property = struct { field: Field, scope: Scope };

pub fn property(name: []const u8) ?Property {
    const prefix = "border";
    if (!std.ascii.startsWithIgnoreCase(name, prefix)) return null;
    const field: Field = if (std.ascii.endsWithIgnoreCase(name, "-width")) .width else if (std.ascii.endsWithIgnoreCase(name, "-style")) .style else if (std.ascii.endsWithIgnoreCase(name, "-color")) .color else .shorthand;
    const suffix_len: usize = if (field == .shorthand) 0 else 6;
    if (name.len < prefix.len + suffix_len) return null;
    const edge = name[prefix.len .. name.len - suffix_len];
    if (edge.len == 0) return .{ .field = field, .scope = .all };
    for ([_][]const u8{ "-top", "-right", "-bottom", "-left" }, 0..) |k, i|
        if (std.ascii.eqlIgnoreCase(edge, k)) return .{ .field = field, .scope = .{ .physical_side = @intCast(i) } };
    for ([_][]const u8{ "-block-start", "-block-end", "-inline-start", "-inline-end" }, 0..) |k, i|
        if (std.ascii.eqlIgnoreCase(edge, k)) return .{ .field = field, .scope = .{ .logical_side = @intCast(i) } };
    for ([_][]const u8{ "-block", "-inline" }, 0..) |k, i|
        if (std.ascii.eqlIgnoreCase(edge, k)) return .{ .field = field, .scope = .{ .axes = @intCast(i) } };
    return null;
}

pub const Candidate = struct { rank: u16, value: S };
pub const Winners = struct {
    width: [4]?Candidate = @splat(null),
    style: [4]?Candidate = @splat(null),
    color: [4]?Candidate = @splat(null),

    fn offer(self: *Winners, field: Field, edge: u2, incoming: S, rank: u16) void {
        const target = switch (field) {
            .width => &self.width,
            .style => &self.style,
            .color => &self.color,
            .shorthand => unreachable,
        };
        const slot = &target[edge];
        if (slot.* == null or rank >= slot.*.?.rank) slot.* = .{ .rank = rank, .value = incoming };
    }
    pub fn apply(self: *Winners, layout: Edges, name: []const u8, desc: Property, raw: []const u8, rank: u16) Fault!void {
        if (desc.field == .shorthand) {
            const components = try values.borderShorthandParts(raw);
            for (0..desc.scope.len()) |i| {
                const edge = desc.scope.physical(layout, i);
                for (components, [_]Field{ .width, .style, .color }) |part, field| {
                    self.offer(field, edge, part, rank);
                }
            }
            return;
        }
        const parsed = switch (values.specified(name, raw)) {
            .valid => |v| v,
            .invalid => return error.Invalid,
            .unsupported => return error.Unsupported,
        };
        var terms: [4][]const u8 = undefined;
        var count: usize = 0;
        var tokens: Tokens = .{ .raw = parsed.slice() };
        while (tokens.next() catch return error.Unsupported) |value| {
            if (count == terms.len) return error.Unsupported;
            terms[count] = value;
            count += 1;
        }
        if (count == 0 or count > desc.scope.len()) return error.Invalid;
        for (0..desc.scope.len()) |i| {
            const idx: usize = if (i < count) i else switch (i) {
                1 => 0,
                2 => 0,
                3 => if (count == 1) 0 else 1,
                else => unreachable,
            };
            const incoming = try values.one(terms[idx]);
            self.offer(desc.field, desc.scope.physical(layout, i), incoming, rank);
        }
    }
};

const PixelEdge = struct { width: u32 = 3, style: S = .{}, color: S = .{} };

pub const State = struct {
    edges: [4]PixelEdge = @splat(.{}),

    pub fn compute(self: *State, winners: Winners, lengths: values.LengthContext, ink: Color.Context) Fault!void {
        for (&self.edges, winners.width, winners.style, winners.color) |*edge, width, style, color| {
            edge.width = if (width) |w| try thickness(w.value.slice(), edge.width, lengths) else 3;
            if (style) |w| {
                const raw = w.value.slice();
                if (!std.ascii.eqlIgnoreCase(raw, "inherit") or edge.style.len == 0) {
                    if (values.lookupBorderStyle(raw) != null) {
                        edge.style = w.value;
                    } else if (std.ascii.eqlIgnoreCase(raw, "initial") or std.ascii.eqlIgnoreCase(raw, "unset") or std.ascii.eqlIgnoreCase(raw, "inherit")) {
                        edge.style = try values.one("none");
                    } else return error.Unsupported;
                }
            } else edge.style = try values.one("none");

            const authored = if (color) |w| w.value else try values.one("currentcolor");
            if (!std.ascii.eqlIgnoreCase(authored.slice(), "inherit") or edge.color.len == 0) {
                const color_raw = if (std.ascii.eqlIgnoreCase(authored.slice(), "initial") or std.ascii.eqlIgnoreCase(authored.slice(), "unset") or std.ascii.eqlIgnoreCase(authored.slice(), "inherit")) "currentcolor" else authored.slice();
                edge.color = switch (Color.computed(color_raw, ink)) {
                    .valid => |v| try values.one(v.slice()),
                    .invalid => return error.Invalid,
                    .unsupported => return error.Unsupported,
                };
            }
        }
    }
    pub fn serialize(self: State, query: Property, layout: Edges) Fault!S {
        const scope = query.scope;
        var parts: [4]S = undefined;
        for (parts[0..scope.len()], 0..) |*part, i| {
            const edge = self.edges[scope.physical(layout, i)];
            switch (query.field) {
                .style => part.* = edge.style,
                .color => part.* = edge.color,
                .width, .shorthand => {
                    part.* = .{};
                    const drawn = values.lookupBorderStyle(edge.style.slice()) orelse return error.Unsupported;
                    try part.num(@floatFromInt(if (drawn) edge.width else 0));
                    try part.add("px");
                    if (query.field == .shorthand) {
                        try part.add(" ");
                        try part.add(edge.style.slice());
                        try part.add(" ");
                        try part.add(edge.color.slice());
                    }
                },
            }
        }
        var count = scope.len();
        if (query.field == .shorthand) {
            for (parts[1..count]) |part| if (!std.mem.eql(u8, parts[0].slice(), part.slice())) return .{};
            return parts[0];
        }
        if (count == 4 and std.mem.eql(u8, parts[1].slice(), parts[3].slice()))
            count = if (std.mem.eql(u8, parts[0].slice(), parts[2].slice())) 2 else 3;
        if (count == 2 and std.mem.eql(u8, parts[0].slice(), parts[1].slice())) count = 1;
        var out: S = .{};
        for (parts[0..count], 0..) |*part, i| {
            if (i != 0) try out.add(" ");
            try out.add(part.slice());
        }
        return out;
    }
};

fn thickness(raw: []const u8, inherited: u32, lengths: values.LengthContext) Fault!u32 {
    if (std.ascii.eqlIgnoreCase(raw, "inherit")) return inherited;
    if (std.ascii.eqlIgnoreCase(raw, "initial") or std.ascii.eqlIgnoreCase(raw, "unset")) return 3;
    const formed = try values.computedBorderThickness(raw, lengths);
    const text = formed.slice();
    if (!std.mem.endsWith(u8, text, "px")) return error.Unsupported;
    const n = std.fmt.parseFloat(f64, text[0 .. text.len - 2]) catch return error.Unsupported;
    if (!std.math.isFinite(n) or n < 0 or n > 65535) return error.Unsupported;
    // Positive border widths snap down to the device-pixel lattice, with
    // a minimum of one painted pixel, only at the admitted 1x scale.
    return if (n == 0) 0 else @max(1, @as(u32, @intFromFloat(@floor(@as(f32, @floatCast(n))))));
}
