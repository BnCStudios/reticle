//! Signed independent-scale scopes on the retained renderer's ordered tape.
//! An ancestor/output clip belongs outside its owner's matrix. The source
//! subtree clip belongs inside. A geometry witness must supply source boxes
//! and complete ranks; this serializer never infers ancestry or visibility.
const std = @import("std");

pub const Error = error{ UnprovedScalePaintInterval, UnprovedScalePaintOwner, UnsupportedScalePaintMatrix, UnsupportedScalePaintClip };
pub const Rect = struct {
    left: f64,
    top: f64,
    width: f64,
    height: f64,
};
pub const Clip = union(enum) {
    rectangle: Rect,
    rounded: struct { rect: Rect, rx: f64, ry: f64 },
    /// An axis-only clip needs the *proved opposite-axis extent* of its
    /// ordered subtree, not a default framebuffer-sized mask.
    axis: struct { zone: enum { x, y }, start: f64, stop: f64, other_start: f64, other_stop: f64 },

    fn geometry(self: Clip) Rect {
        return switch (self) {
            .rectangle => |r| r,
            .rounded => |r| r.rect,
            .axis => |a| if (a.zone == .x) .{
                .left = a.start,
                .width = a.stop - a.start,
                .top = a.other_start,
                .height = a.other_stop - a.other_start,
            } else .{
                .left = a.other_start,
                .width = a.other_stop - a.other_start,
                .top = a.start,
                .height = a.stop - a.start,
            },
        };
    }

    fn validate(self: Clip) Error!void {
        const rect = self.geometry();
        try validateRect(rect);
        if (self == .rounded) {
            const r = self.rounded;
            if (!std.math.isFinite(r.rx) or !std.math.isFinite(r.ry) or
                r.rx <= 0 or r.ry <= 0 or r.rx > rect.width / 2 or r.ry > rect.height / 2)
                return error.UnsupportedScalePaintClip;
        }
    }
};

pub const Matrix = struct {
    sx: f64,
    sy: f64,
    tx: f64,
    ty: f64,

    /// The native paint queue uses untransformed document x and
    /// untransformed document y minus scroll. Origin was already bound
    /// against the owner's used border box. Rebase before encoding.
    pub fn fromLocalToDocument(sx: f64, sy: f64, tx: f64, ty: f64, border_left: f64, border_top: f64, scroll: f64) Error!Matrix {
        const m: Matrix = .{
            .sx = sx,
            .sy = sy,
            .tx = tx - sx * border_left,
            .ty = ty - sy * border_top + (sy - 1) * scroll,
        };
        try m.validate();
        return m;
    }
    fn validate(m: Matrix) Error!void {
        for ([_]f64{ m.sx, m.sy, m.tx, m.ty }) |v|
            if (!std.math.isFinite(v) or @abs(v) > 10_000_000) return error.UnsupportedScalePaintMatrix;
        if (@abs(m.sx) < 1e-6 or @abs(m.sy) < 1e-6 or @abs(m.sx) > 64 or @abs(m.sy) > 64)
            return error.UnsupportedScalePaintMatrix;
    }
};
pub const Owner = struct {
    /// Retained index, never a selector order or guessed source-node index.
    box_slot: u16,
    source_node: u32,
    geometry_id: u32,
};
pub const Group = struct {
    owner: Owner,
    /// Half-open interval over the full sorted paint-box sequence.
    start_rank: u16,
    end_rank: u16,
    matrix: Matrix,
    /// Already bound in the parent's pre-transform screen coordinates.
    ancestor_clip: ?Clip = null,
    /// Source-geometry clip before this matrix, in source screen coordinates.
    local_clip: ?Clip = null,
    opacity: ?f64 = null,
    // Initial passive subtree is the first supported action scope; a
    // general composed action model must supply a separate receipt.
    passive_action_scope: bool = false,
    /// Source-owner placement/clip revision. No cache reuse across frames.
    scroll_y: u32,
};
pub const max_depth = 8;
pub const max_groups = 32;

fn validateRect(rect: Rect) Error!void {
    for ([_]f64{ rect.left, rect.top, rect.width, rect.height }) |value|
        if (!std.math.isFinite(value) or @abs(value) > 10_000_000) return error.UnsupportedScalePaintClip;
    if (rect.width <= 0 or rect.height <= 0 or
        @abs(rect.left + rect.width) > 10_000_000 or @abs(rect.top + rect.height) > 10_000_000)
        return error.UnsupportedScalePaintClip;
}

/// Prove complete interval shape before any SVG is written. Equal starts
/// are not supported: the first distinct box in each group is its owner.
pub fn validate(groups: []const Group, paint_slots: []const usize, owners: []const Owner, scroll_y: u32) Error!void {
    if (groups.len > max_groups or paint_slots.len != owners.len or paint_slots.len > std.math.maxInt(u16))
        return error.UnprovedScalePaintInterval;
    var stack: [max_depth]u16 = undefined;
    var depth: usize = 0;
    var previous: ?u16 = null;
    var ids: [max_groups]Owner = undefined;
    for (groups, 0..) |g, i| {
        if (g.start_rank >= g.end_rank or g.end_rank > paint_slots.len or
            (if (previous) |p| g.start_rank <= p else false)) return error.UnprovedScalePaintInterval;
        previous = g.start_rank;
        while (depth != 0 and g.start_rank >= stack[depth - 1]) depth -= 1;
        if (depth == stack.len or (depth != 0 and g.end_rank > stack[depth - 1]))
            return error.UnprovedScalePaintInterval;
        stack[depth] = g.end_rank;
        depth += 1;
        const box = paint_slots[g.start_rank];
        if (box >= owners.len or box != g.owner.box_slot or g.owner.geometry_id == 0 or
            !std.meta.eql(owners[box], g.owner) or g.scroll_y != scroll_y)
            return error.UnprovedScalePaintOwner;
        for (ids[0..i]) |old| if (old.geometry_id == g.owner.geometry_id or
            old.source_node == g.owner.source_node)
            return error.UnprovedScalePaintOwner;
        ids[i] = g.owner;
        try g.matrix.validate();
        try validateOpacity(g.opacity);
        if (g.ancestor_clip) |value| try value.validate();
        if (g.local_clip) |value| try value.validate();
    }
}

fn validateOpacity(value: ?f64) Error!void {
    if (value) |alpha| if (!std.math.isFinite(alpha) or alpha < 0 or alpha >= 1)
        return error.UnsupportedScalePaintMatrix;
}

pub const VectorOverflow = enum { hidden, visible };

pub const Ink = struct {
    /// Absolute source document geometry, signed and not viewport-clipped.
    source_rect: Rect,
    solid: ?[4]u8 = null,
    vector: ?VectorOverflow = null,
};

pub const OwnedInk = struct {
    owner: Owner,
    innermost_group: u8,
    ink: Ink,
};

pub const max_members = 160;
pub const Store = struct {
    groups: [max_groups]Group = undefined,
    group_count: u8 = 0,
    inks: [max_members]OwnedInk = undefined,
    ink_count: u8 = 0,

    pub fn paintGroups(self: *const Store) Error![]const Group {
        if (self.group_count > max_groups or self.ink_count > max_members)
            return error.UnprovedScalePaintInterval;
        return self.groups[0..self.group_count];
    }

    pub fn inkAt(self: *const Store, box: usize) Error!?*const OwnedInk {
        if (self.ink_count > max_members) return error.UnprovedScalePaintInterval;
        var seen: ?*const OwnedInk = null;
        for (self.inks[0..self.ink_count]) |*record| if (record.owner.box_slot == box) {
            if (seen != null) return error.UnprovedScalePaintOwner;
            seen = record;
        };
        return seen;
    }
};

pub fn validateInk(ink: Ink, scroll: u32) Error!Rect {
    const source = ink.source_rect;
    // Zero axis carrier geometry is not itself paint. A real vector or
    // fill must retain an actual positive signed untransformed extent.
    if (ink.solid != null or ink.vector != null) {
        try validateRect(source);
    } else {
        for ([_]f64{ source.left, source.top, source.width, source.height }) |n|
            if (!std.math.isFinite(n) or @abs(n) > 10_000_000) return error.UnsupportedScalePaintClip;
        if (source.width < 0 or source.height < 0) return error.UnsupportedScalePaintClip;
    }
    var result = source;
    result.top -= @as(f64, @floatFromInt(scroll));
    return result;
}

pub fn solid(w: *std.Io.Writer, rect: Rect, rgba: [4]u8) !void {
    try validateRect(rect);
    try w.print("<rect data-kind=\"signed-scale-source-solid\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" fill=\"#{x:0>2}{x:0>2}{x:0>2}\"", .{
        rect.left, rect.top, rect.width, rect.height, rgba[0], rgba[1], rgba[2],
    });
    if (rgba[3] != 255) try w.print(" fill-opacity=\"{d}\"", .{@as(f64, @floatFromInt(rgba[3])) / 255});
    try w.writeAll("/>\n");
}

pub fn beginVector(w: *std.Io.Writer, rect: Rect, view: Rect, overflow: VectorOverflow) !void {
    try validateRect(rect);
    try validateRect(view);
    try w.print("<svg data-kind=\"signed-scale-source-svg\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" viewBox=\"{d} {d} {d} {d}\" overflow=\"{s}\">\n", .{
        rect.left, rect.top, rect.width, rect.height, view.left, view.top, view.width, view.height, @tagName(overflow),
    });
}

pub const MemberClaim = struct { owners: []const Owner, innermost: []const ?u8 };

/// Match each actual sorted paint-box slot against the independently
/// derived source membership, including every intervening sibling.
pub fn validateMembership(groups: []const Group, painted: []const usize, claims: MemberClaim, scroll: u32) Error!void {
    try validate(groups, painted, claims.owners, scroll);
    if (claims.innermost.len != painted.len) return error.UnprovedScalePaintInterval;
    var active: [max_depth]u8 = undefined;
    var depth: usize = 0;
    var next: usize = 0;
    for (painted, 0..) |slot, rank| {
        while (depth != 0 and rank >= groups[active[depth - 1]].end_rank) depth -= 1;
        if (next < groups.len and groups[next].start_rank == rank) {
            active[depth] = @intCast(next);
            depth += 1;
            next += 1;
        }
        if (slot >= claims.innermost.len) return error.UnprovedScalePaintInterval;
        const used = if (depth == 0) null else active[depth - 1];
        if (used != claims.innermost[slot]) return error.UnprovedScalePaintOwner;
    }
    if (next != groups.len) return error.UnprovedScalePaintInterval;
}

fn clip(w: *std.Io.Writer, value: Clip, serial: usize, stage: []const u8) !void {
    const rect = value.geometry();
    try w.print("<defs><clipPath id=\"independent-scale-{s}-{d}\" clipPathUnits=\"userSpaceOnUse\"><rect x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\"", .{
        stage, serial, rect.left, rect.top, rect.width, rect.height,
    });
    if (value == .rounded) try w.print(" rx=\"{d}\" ry=\"{d}\"", .{ value.rounded.rx, value.rounded.ry });
    try w.print("/></clipPath></defs><g clip-path=\"url(#independent-scale-{s}-{d})\">\n", .{ stage, serial });
}

/// Called in the existing event/rect ordering, not in an overlay suffix.
/// The caller must validate the underlying untransformed inks and scopes.
pub fn open(w: *std.Io.Writer, g: Group, serial: usize) !void {
    try g.matrix.validate();
    try validateOpacity(g.opacity);
    if (g.ancestor_clip) |r| try r.validate();
    if (g.local_clip) |r| try r.validate();
    if (g.ancestor_clip) |r| try clip(w, r, serial, "parent");
    try w.print("<g data-kind=\"native-independent-scale\" data-owner=\"{d}\" transform=\"matrix({d} 0 0 {d} {d} {d})\">\n", .{
        g.owner.geometry_id, g.matrix.sx, g.matrix.sy, g.matrix.tx, g.matrix.ty,
    });
    if (g.opacity) |a| try w.print("<g data-kind=\"scaled-isolated-opacity\" opacity=\"{d}\">\n", .{a});
    if (g.local_clip) |r| try clip(w, r, serial, "source");
}
pub fn close(w: *std.Io.Writer, g: Group) !void {
    if (g.local_clip != null) try w.writeAll("</g>\n");
    if (g.opacity != null) try w.writeAll("</g>\n");
    try w.writeAll("</g>\n");
    if (g.ancestor_clip != null) try w.writeAll("</g>\n");
}

const roster = [_]Owner{
    .{ .box_slot = 0, .source_node = 1, .geometry_id = 2 },
    .{ .box_slot = 1, .source_node = 7, .geometry_id = 8 },
    .{ .box_slot = 2, .source_node = 9, .geometry_id = 10 },
    .{ .box_slot = 3, .source_node = 10, .geometry_id = 11 },
    .{ .box_slot = 4, .source_node = 11, .geometry_id = 12 },
};

test "serializer keeps signed source/ancestor clips on opposite sides and rebases scrolling exactly" {
    // Desktop true swatch origin, source 16px, transformed 8px and 4px shift.
    const m = try Matrix.fromLocalToDocument(0.5, 0.5, 797.8125, 4480.65625, 793.8125, 4476.65625, 4212);
    try std.testing.expectEqual(Matrix{ .sx = 0.5, .sy = 0.5, .tx = 400.90625, .ty = 136.328125 }, m);
    const g: Group = .{
        .owner = roster[1],
        .start_rank = 0,
        .end_rank = 4,
        .matrix = m,
        .scroll_y = 4212,
        .ancestor_clip = .{ .rounded = .{ .rect = .{ .left = 790, .top = 264, .width = 34, .height = 20 }, .rx = 6, .ry = 6 } },
        .local_clip = .{ .axis = .{ .zone = .x, .start = 793.8125, .stop = 802.8125, .other_start = 264.65625, .other_stop = 280.65625 } },
    };
    var w: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer w.deinit();
    try open(&w.writer, g, 12);
    try w.writer.writeAll("actual inks\n");
    try close(&w.writer, g);
    const bytes = w.written();
    const parent = std.mem.indexOf(u8, bytes, "url(#independent-scale-parent-12)").?;
    const transform = std.mem.indexOf(u8, bytes, "matrix(0.5 0 0 0.5 400.90625 136.328125)").?;
    const source = std.mem.indexOf(u8, bytes, "url(#independent-scale-source-12)").?;
    const paint = std.mem.indexOf(u8, bytes, "actual inks").?;
    try std.testing.expect(parent < transform and transform < source and source < paint);
    try std.testing.expect(std.mem.endsWith(u8, bytes, "</g>\n</g>\n</g>\n"));
}
test "sorted sibling/nested intervals preserve real owner and reject crossing or stale input" {
    const p = [_]usize{ 1, 0, 2, 3, 4 };
    const reflected: Matrix = .{ .sx = -1, .sy = 1, .tx = 145, .ty = 0 };
    var values = [_]Group{
        .{ .owner = roster[1], .start_rank = 0, .end_rank = 4, .matrix = .{ .sx = 1, .sy = 1, .tx = 0, .ty = 0 }, .scroll_y = 17 },
        .{ .owner = roster[2], .start_rank = 2, .end_rank = 3, .matrix = reflected, .scroll_y = 17 },
        .{ .owner = roster[4], .start_rank = 4, .end_rank = 5, .matrix = reflected, .scroll_y = 17 },
    };
    try validate(&values, &p, &roster, 17);
    try validateMembership(&values, &p, .{ .owners = &roster, .innermost = &.{ 0, 0, 1, 0, 2 } }, 17);
    try std.testing.expectError(error.UnprovedScalePaintOwner, validateMembership(&values, &p, .{ .owners = &roster, .innermost = &.{ null, 0, 1, 0, 2 } }, 17));
    try std.testing.expectError(error.UnprovedScalePaintOwner, validate(&values, &p, &roster, 16));
    values[1].end_rank = 5;
    try std.testing.expectError(error.UnprovedScalePaintInterval, validate(&values, &p, &roster, 17));
    values[1].end_rank = 3;
    values[1].owner.source_node ^= 1;
    try std.testing.expectError(error.UnprovedScalePaintOwner, validate(&values, &p, &roster, 17));
    values[1].owner.source_node ^= 1;
    values[1].matrix.sx = 0;
    try std.testing.expectError(error.UnsupportedScalePaintMatrix, validate(&values, &p, &roster, 17));
}

test "serializer rejects nonfinite and empty owner clips before writing" {
    var w: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer w.deinit();
    const invalid: Group = .{
        .owner = roster[1],
        .start_rank = 0,
        .end_rank = 2,
        .scroll_y = 0,
        .matrix = .{ .sx = -1, .sy = 1, .tx = 160, .ty = 0 },
        .local_clip = .{ .rectangle = .{ .left = 100, .top = 0, .width = 0, .height = 20 } },
    };
    try std.testing.expectError(error.UnsupportedScalePaintClip, open(&w.writer, invalid, 1));
    try std.testing.expectEqual(@as(usize, 0), w.written().len);
}
