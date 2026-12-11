//! Column subgrid lineage for a parent whose inline tracks are independent of
//! item contributions. This is not a complete nested grid formatter: rows,
//! descendant contributions, and wrapper geometry require separate proofs.
const std = @import("std");
const grid = @import("grid_tracks.zig");

pub const Error = error{ UnprovedSubgridAxis, InvalidSubgridSpan };
pub const Evidence = struct {
    // The inputs must share the same resolved parent grid pass and line IDs.
    // Other writing modes and collapsed/renumbered lines are not interchangeable.
    parent_has_definite_inline_size: bool,
    columns_in_authored_line_order: bool,
    same_horizontal_ltr_axis: bool,
    // Null is unproved. Fixed padding/border sizes must already be
    // resolved against the actual child's axis, in px64.
    child_inline_inset: ?struct { start: u32, end: u32 },
    child_border_box_stretches_to_span: bool,
    // null means normal: inherit the parent's used gutter.
    child_gap: ?u32 = null,
};

pub const Columns = struct {
    tracks: [grid.max_tracks]grid.Track = undefined,
    len: usize,
    gap: u32,
    extent: u32,

    pub fn axis(self: *const Columns) grid.Axis {
        return .{ .tracks = self.tracks[0..self.len], .available = self.extent, .gap = .{ .px_64 = self.gap } };
    }
};

pub fn inheritColumns(
    parent_tracks: []const grid.Track,
    parent_geometry: []const grid.Slice,
    start: usize,
    span: usize,
    proof: Evidence,
) Error!Columns {
    if (!proof.parent_has_definite_inline_size or !proof.columns_in_authored_line_order or
        !proof.same_horizontal_ltr_axis or !proof.child_border_box_stretches_to_span)
        return error.UnprovedSubgridAxis;
    const inset = proof.child_inline_inset orelse return error.UnprovedSubgridAxis;
    if (parent_tracks.len != parent_geometry.len or span == 0 or span > grid.max_tracks or
        start > parent_tracks.len or span > parent_tracks.len - start) return error.InvalidSubgridSpan;

    // An auto lower bound on any fr participates in dividing the same
    // remainder, so verify the entire parent axis, not just the chosen span.
    for (parent_tracks) |track| switch (track) {
        .fixed => {},
        .flex => |flex| if (flex.minimum_is_auto) return error.UnprovedSubgridAxis,
        else => return error.UnprovedSubgridAxis,
    };

    const selected = parent_geometry[start..][0..span];
    const origin = selected[0].offset;
    var used_gap: ?u32 = null;
    var end = origin;
    var out: Columns = .{ .len = span, .gap = 0, .extent = 0 };
    for (selected, 0..) |slot, i| {
        if (slot.offset < end) return error.InvalidSubgridSpan;
        if (i != 0) {
            const measured = slot.offset - end;
            if (used_gap) |same| {
                if (measured != same) return error.UnprovedSubgridAxis;
            } else used_gap = measured;
        }
        end = std.math.add(u32, slot.offset, slot.size) catch return error.InvalidSubgridSpan;
    }
    const parent_gap = used_gap orelse 0;
    const own_gap = if (span == 1) 0 else proof.child_gap orelse parent_gap;
    const delta = @as(i64, own_gap) - parent_gap;
    if (@rem(delta, 2) != 0) return error.UnprovedSubgridAxis;
    const half = @divExact(delta, 2);
    const inner: i64 = @as(i64, end) - origin - inset.start - inset.end;
    if (inner <= 0) return error.UnprovedSubgridAxis;

    // Across an internal line, a different subgrid gutter contributes one
    // half of its signed difference to each neighboring track edge. The
    // outer edges instead account for the child's own border and padding.
    // This keeps the inherited line centers aligned.
    var check_extent: u64 = @as(u64, own_gap) * (span - 1);
    for (selected, 0..) |slot, i| {
        const start_trim: i64 = if (i == 0) inset.start else half;
        const end_trim: i64 = if (i + 1 == span) inset.end else half;
        const width = @as(i64, slot.size) - start_trim - end_trim;
        if (width <= 0 or width > std.math.maxInt(u32)) return error.UnprovedSubgridAxis;
        out.tracks[i] = .{ .fixed = .{ .px_64 = @intCast(width) } };
        check_extent += @intCast(width);
    }
    if (inner != check_extent) return error.InvalidSubgridSpan;
    out.gap = own_gap;
    out.extent = @intCast(inner);
    return out;
}

const eligible: Evidence = .{
    .parent_has_definite_inline_size = true,
    .columns_in_authored_line_order = true,
    .same_horizontal_ltr_axis = true,
    .child_inline_inset = .{ .start = 0, .end = 0 },
    .child_border_box_stretches_to_span = true,
};
const pixel: u32 = 64;

test "definite CSS column span retains nonzero origin and a fractional inherited gutter" {
    const parent = [_]grid.Track{
        .{ .fixed = .{ .px_64 = 41 * pixel } },
        .{ .fixed = .{ .px_64 = 73 * pixel + 16 } },
        .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale } },
        .{ .fixed = .{ .px_64 = 29 * pixel } },
    };
    var parent_geometry: [parent.len]grid.Slice = undefined;
    _ = try grid.sizeTracks(.{ .tracks = &parent, .available = 360 * pixel, .gap = .{ .px_64 = 8 * pixel + 32 } }, &parent_geometry);
    const child = try inheritColumns(&parent, &parent_geometry, 1, 2, eligible);
    var child_geometry: [2]grid.Slice = undefined;
    _ = try grid.sizeTracks(child.axis(), &child_geometry);
    try std.testing.expectEqual(@as(u32, 49 * pixel + 32), parent_geometry[1].offset);
    try std.testing.expectEqual(@as(u32, 8 * pixel + 32), child.gap);
    try std.testing.expectEqual(@as(u32, 273 * pixel), child.extent);
    try std.testing.expectEqualDeep([2]grid.Slice{
        .{ .offset = 0, .size = 73 * pixel + 16 },
        .{ .offset = 81 * pixel + 48, .size = 191 * pixel + 16 },
    }, child_geometry);
}

test "real archive track template chooses the live 912px third track" {
    const parent = [_]grid.Track{
        .{ .fixed = .{ .px_64 = 288 * pixel } },
        .{ .fixed = .{ .px_64 = 40 * pixel } },
        .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale } },
        .{ .fixed = .{ .px_64 = 40 * pixel } },
    };
    var parent_geometry: [parent.len]grid.Slice = undefined;
    _ = try grid.sizeTracks(.{ .tracks = &parent, .available = 1280 * pixel }, &parent_geometry);
    const child = try inheritColumns(&parent, &parent_geometry, 2, 1, eligible);
    try std.testing.expectEqual(@as(u32, 328 * pixel), parent_geometry[2].offset);
    try std.testing.expectEqual(@as(u32, 912 * pixel), child.extent);
    try std.testing.expectEqual(@as(u32, 912 * pixel), child.tracks[0].fixed.px_64);
}

test "reject feedback, collapsed spans, and unproved box inset or gutter adjustments" {
    const parent = [3]grid.Track{
        .{ .fixed = .{ .px_64 = 30 } },
        .{ .fixed = .{ .px_64 = 30 } },
        .{ .fixed = .{ .px_64 = 30 } },
    };
    const geometry = [3]grid.Slice{
        .{ .offset = 2, .size = 30 }, .{ .offset = 35, .size = 30 }, .{ .offset = 68, .size = 30 },
    };
    var unchecked = eligible;
    unchecked.child_gap = 12; // Half of the odd delta is off the px64 lattice.
    try std.testing.expectError(error.UnprovedSubgridAxis, inheritColumns(&parent, &geometry, 0, 3, unchecked));
    unchecked = eligible;
    unchecked.child_inline_inset = null;
    try std.testing.expectError(error.UnprovedSubgridAxis, inheritColumns(&parent, &geometry, 0, 3, unchecked));
    unchecked = eligible;
    unchecked.columns_in_authored_line_order = false;
    try std.testing.expectError(error.UnprovedSubgridAxis, inheritColumns(&parent, &geometry, 0, 3, unchecked));
    var feedback = parent;
    feedback[0] = .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale, .minimum_is_auto = true } };
    try std.testing.expectError(error.UnprovedSubgridAxis, inheritColumns(&feedback, &geometry, 1, 2, eligible));
    var uneven = geometry;
    uneven[2].offset += 1;
    try std.testing.expectError(error.UnprovedSubgridAxis, inheritColumns(&parent, &uneven, 0, 3, eligible));
    try std.testing.expectError(error.InvalidSubgridSpan, inheritColumns(&parent, &geometry, 1, 3, eligible));
}

/// One ownership graph for HTML-preorder planned layout nodes. Each item's
/// owner is explicit, so grandchildren never enter the parent's placement
/// order simply because consecutive flattened boxes all have grid-item flags.
pub const Ownership = struct {
    const max_owner_nodes = 256;
    const missing = std.math.maxInt(u16);
    const max_nesting = 8;

    starts: [max_owner_nodes]u16 = @splat(missing),
    next: [max_owner_nodes]u16 = @splat(missing),
    depth: [max_owner_nodes]u8 = @splat(0),
    count: usize,

    pub fn build(links: []const ?usize, containers: []const bool) Error!Ownership {
        if (links.len != containers.len or links.len > max_owner_nodes)
            return error.InvalidSubgridSpan;
        var result: Ownership = .{ .count = links.len };
        var last: [max_owner_nodes]u16 = @splat(missing);
        var frontier: [max_nesting]usize = undefined;
        var active: usize = 0;
        for (links, 0..) |owner, i| {
            if (owner) |parent| {
                if (parent >= i or !containers[parent]) return error.InvalidSubgridSpan;
                const parent_depth = result.depth[parent];
                if (parent_depth >= active or frontier[parent_depth] != parent)
                    return error.InvalidSubgridSpan;
                active = @as(usize, parent_depth) + 1;
                result.depth[i] = @intCast(active);
                const previous = last[parent];
                if (previous == missing) {
                    result.starts[parent] = @intCast(i);
                } else result.next[previous] = @intCast(i);
                last[parent] = @intCast(i);
            } else active = 0;
            if (containers[i]) {
                if (active == frontier.len) return error.UnprovedSubgridAxis;
                frontier[active] = i;
                active += 1;
            }
        }
        return result;
    }

    pub fn first(self: *const Ownership, owner: usize) ?usize {
        if (owner >= self.count or self.starts[owner] == missing) return null;
        return self.starts[owner];
    }

    pub fn sibling(self: *const Ownership, child: usize) ?usize {
        if (child >= self.count or self.next[child] == missing) return null;
        return self.next[child];
    }
};

test "declared direct children ignore grandchildren and preserve authored order" {
    const owners = [_]?usize{ null, 0, 1, 1, 0, 4, 5, 4, 0, null, 9 };
    const grids = [_]bool{ true, true, false, false, true, true, false, false, false, true, false };
    const forest = try Ownership.build(&owners, &grids);
    try std.testing.expectEqual(@as(?usize, 1), forest.first(0));
    try std.testing.expectEqual(@as(?usize, 4), forest.sibling(1));
    try std.testing.expectEqual(@as(?usize, 8), forest.sibling(4));
    try std.testing.expectEqual(@as(?usize, null), forest.sibling(8));
    try std.testing.expectEqual(@as(?usize, 2), forest.first(1));
    try std.testing.expectEqual(@as(?usize, 3), forest.sibling(2));
    try std.testing.expectEqual(@as(?usize, 6), forest.first(5));
    try std.testing.expectEqual(@as(?usize, 7), forest.sibling(5));
    try std.testing.expectEqual(@as(?usize, 10), forest.first(9));
}

test "layout cannot graft back into closed scopes or to a non-grid owner" {
    try std.testing.expectError(error.InvalidSubgridSpan, Ownership.build(&.{ null, 0, 0, 1 }, &.{ true, true, false, false }));
    try std.testing.expectError(error.InvalidSubgridSpan, Ownership.build(&.{ null, 0, 1 }, &.{ true, false, false }));
    try std.testing.expectError(error.InvalidSubgridSpan, Ownership.build(&.{ null, 2, 0 }, &.{ true, true, false }));
    const deep = [_]?usize{ null, 0, 1, 2, 3, 4, 5, 6, 7 };
    const all: [deep.len]bool = @splat(true);
    try std.testing.expectError(error.UnprovedSubgridAxis, Ownership.build(&deep, &all));
}

test "override adjusts internal gutters and fixed padding only adjusts the outside edges" {
    const parent = [2]grid.Track{
        .{ .fixed = .{ .px_64 = 73 * pixel + 16 } },
        .{ .fixed = .{ .px_64 = 191 * pixel + 16 } },
    };
    const geometry = [2]grid.Slice{
        .{ .offset = 49 * pixel + 32, .size = 73 * pixel + 16 },
        .{ .offset = 131 * pixel + 16, .size = 191 * pixel + 16 },
    };
    var proof = eligible;
    proof.child_gap = 12 * pixel + 32;
    const gap = try inheritColumns(&parent, &geometry, 0, 2, proof);
    var pieces: [2]grid.Slice = undefined;
    try std.testing.expectEqual(@as(u32, 273 * pixel), try grid.sizeTracks(gap.axis(), &pieces));
    try std.testing.expectEqualDeep([2]grid.Slice{
        .{ .offset = 0, .size = 71 * pixel + 16 },
        .{ .offset = 83 * pixel + 48, .size = 189 * pixel + 16 },
    }, pieces);

    proof = eligible;
    proof.child_inline_inset = .{ .start = 4 * pixel, .end = 4 * pixel };
    const padded = try inheritColumns(&parent, &geometry, 0, 2, proof);
    try std.testing.expectEqual(@as(u32, 265 * pixel), try grid.sizeTracks(padded.axis(), &pieces));
    try std.testing.expectEqualDeep([2]grid.Slice{
        .{ .offset = 0, .size = 69 * pixel + 16 },
        .{ .offset = 77 * pixel + 48, .size = 187 * pixel + 16 },
    }, pieces);

    proof.child_gap = 160 * pixel;
    try std.testing.expectError(error.UnprovedSubgridAxis, inheritColumns(&parent, &geometry, 0, 2, proof));
}

/// An independently measured child's outer block-axis max-content
/// contribution. An absent contribution is not assumed to be zero.
pub const RowContribution = struct { start: usize, span: usize, maximum: ?u32 };

pub const ResolvedRows = struct {
    tracks: [grid.max_tracks]grid.Track = undefined,
    len: usize,

    pub fn axis(self: *const ResolvedRows, gap: u32) grid.Axis {
        return .{ .tracks = self.tracks[0..self.len], .gap = .{ .px_64 = gap } };
    }
};

/// An indefinite block axis with one flex track of exactly 1fr can be
/// solved after the descendant row contributions are known. This does not
/// accept indefinite multi-fr algebra, percentage tracks, or a spanning
/// non-flex item that would affect distribution across multiple auto tracks.
pub fn resolveIndefiniteSingleFlexRows(
    rows: []const grid.Track,
    gap: u32,
    contributions: []const RowContribution,
) Error!ResolvedRows {
    return resolveIndefiniteSingleFlexRowsWithMinimum(rows, gap, contributions, 0);
}

/// A used minimum block size provides a lower bound on the same grid
/// flex calculation. It does not replace the measured intrinsic row size
/// or distribute space to the auto tracks before the flex track widens.
pub fn resolveIndefiniteSingleFlexRowsWithMinimum(
    rows: []const grid.Track,
    gap: u32,
    contributions: []const RowContribution,
    minimum_block: u32,
) Error!ResolvedRows {
    if (rows.len == 0 or rows.len > grid.max_tracks or contributions.len > grid.max_items)
        return error.InvalidSubgridSpan;
    var sizes: [grid.max_tracks]u32 = @splat(0);
    var flexible: ?usize = null;
    for (rows, 0..) |row, i| switch (row) {
        .fixed => |fixed| switch (fixed) {
            .px_64 => |size| sizes[i] = size,
            .percent => return error.UnprovedSubgridAxis,
        },
        .flex => |flex| {
            if (flexible != null or flex.factor != grid.scale or flex.minimum != .px_64)
                return error.UnprovedSubgridAxis;
            flexible = i;
            sizes[i] = flex.minimum.px_64;
        },
        .auto => {},
        .auto_above => |size| sizes[i] = size,
        else => return error.UnprovedSubgridAxis,
    };
    const flex_index = flexible orelse return error.UnprovedSubgridAxis;
    for (contributions) |item| {
        if (item.start >= rows.len or item.span == 0 or item.span > rows.len - item.start) return error.InvalidSubgridSpan;
        const size = item.maximum orelse return error.UnprovedSubgridAxis;
        const reaches_flex = item.start <= flex_index and flex_index < item.start + item.span;
        if (reaches_flex) continue;
        if (item.span == 1) switch (rows[item.start]) {
            .auto, .auto_above => sizes[item.start] = @max(sizes[item.start], size),
            .fixed => {},
            else => unreachable,
        } else {
            // Only a fully fixed span can consume a contribution without
            // changing the allocation on this restricted non-flex path.
            for (rows[item.start..][0..item.span]) |row| {
                if (row != .fixed) return error.UnprovedSubgridAxis;
            }
        }
    }
    for (contributions) |item| {
        const extent = item.start + item.span;
        if (flex_index < item.start or flex_index >= extent) continue;
        var known: u64 = @as(u64, gap) * (item.span - 1);
        for (sizes[item.start..extent], item.start..) |size, track| {
            if (track != flex_index) known += size;
        }
        const needed = @as(u64, item.maximum.?) -| known;
        sizes[flex_index] = @max(sizes[flex_index], @as(u32, @intCast(needed)));
    }
    var other: u64 = @as(u64, gap) * (rows.len - 1);
    for (sizes[0..rows.len], 0..) |size, i| if (i != flex_index) {
        other += size;
    };
    sizes[flex_index] = @max(sizes[flex_index], @as(u32, @intCast(minimum_block -| other)));
    var out: ResolvedRows = .{ .len = rows.len };
    for (sizes[0..rows.len], out.tracks[0..rows.len]) |size, *track|
        track.* = .{ .fixed = .{ .px_64 = size } };
    return out;
}

test "indefinite single flexible row reads both nested and spanning measured contributions" {
    const rows = [5]grid.Track{
        .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale, .minimum_is_auto = true } },
        .{ .fixed = .{ .px_64 = pixel } },
        .auto,
        .{ .fixed = .{ .px_64 = pixel } },
        .auto,
    };
    const items = [_]RowContribution{
        .{ .start = 0, .span = 1, .maximum = 2034 * pixel },
        .{ .start = 2, .span = 1, .maximum = 284 * pixel },
        .{ .start = 4, .span = 1, .maximum = 170 * pixel },
        .{ .start = 0, .span = 5, .maximum = 2490 * pixel },
    };
    const g = try resolveIndefiniteSingleFlexRows(&rows, 0, &items);
    var slots: [5]grid.Slice = undefined;
    try std.testing.expectEqual(@as(u32, 2490 * pixel), try grid.sizeTracks(g.axis(0), &slots));
    try std.testing.expectEqualDeep([5]grid.Slice{
        .{ .offset = 0, .size = 2034 * pixel },
        .{ .offset = 2034 * pixel, .size = pixel },
        .{ .offset = 2035 * pixel, .size = 284 * pixel },
        .{ .offset = 2319 * pixel, .size = pixel },
        .{ .offset = 2320 * pixel, .size = 170 * pixel },
    }, slots);
    var grow = items;
    grow[3].maximum = 2600 * pixel;
    const grown = try resolveIndefiniteSingleFlexRows(&rows, 0, &grow);
    try std.testing.expectEqual(@as(u32, 2600 * pixel), try grid.sizeTracks(grown.axis(0), &slots));
    try std.testing.expectEqual(@as(u32, 2144 * pixel), slots[0].size);
    const spaced = try resolveIndefiniteSingleFlexRows(&rows, 10 * pixel, &grow);
    try std.testing.expectEqual(@as(u32, 2600 * pixel), try grid.sizeTracks(spaced.axis(10 * pixel), &slots));
    try std.testing.expectEqual(@as(u32, 2104 * pixel), slots[0].size);
    grow[3].maximum = 1200 * pixel;
    const below = try resolveIndefiniteSingleFlexRows(&rows, 0, &grow);
    try std.testing.expectEqual(@as(u32, 2490 * pixel), try grid.sizeTracks(below.axis(0), &slots));
    try std.testing.expectEqual(@as(u32, 2034 * pixel), slots[0].size);
    grow[3].maximum = null;
    try std.testing.expectError(error.UnprovedSubgridAxis, resolveIndefiniteSingleFlexRows(&rows, 0, &grow));
}
