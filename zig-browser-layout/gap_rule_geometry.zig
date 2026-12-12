//! Paint-only gap ownership for a solved, unfragmented formatting context.
//! The formatter hands off real consumed tracks/slots in css px64.
//! https://drafts.csswg.org/css-gaps-1/#gap-decoration
const std = @import("std");

pub const unit = 64;
pub const max_rules = 32;
pub const max_slots = max_rules + 1;
pub const Error = error{UnsupportedGapDecorationGeometry};

pub const Axis = enum { row, column };
pub const Order = enum { row_over_column, column_over_row };
/// Device paint policy, not a layout unit or an authored value. Portable
/// callers keep the previous integral-only route.
pub const Snap = enum { integral_only, chromium_dpr1_opaque_rect };
pub const Track = struct { start_64: u32, size_64: u32 };
pub const Size = struct { inline_64: u32, block_64: u32 };
pub const Offset = struct { inline_64: u32 = 0, block_64: u32 = 0 };
/// Membership and cross edges of one line actually produced by Flex.
pub const FlexLine = struct { start: u8, end: u8, cross: Track };
pub const FlexLines = struct {
    items: [max_slots]FlexLine = undefined,
    len: u8 = 0,
    pub fn append(self: *FlexLines, lo: usize, hi: usize, cross: Track) Error!void {
        if (self.len == self.items.len or lo >= hi or hi > max_slots)
            return error.UnsupportedGapDecorationGeometry;
        self.items[self.len] = .{ .start = @intCast(lo), .end = @intCast(hi), .cross = cross };
        self.len += 1;
    }
};
pub const Rule = struct {
    axis: Axis,
    x_64: u32,
    y_64: u32,
    width_64: u32,
    height_64: u32,
};

pub const Batch = struct {
    items: [max_rules]Rule = undefined,
    count: u8 = 0,

    pub fn rules(self: *const Batch) []const Rule {
        return self.items[0..self.count];
    }

    fn gaps(self: *Batch, axis: Axis, tracks: []const Track, width: u32, bounds: Size, origin: Offset, snap: Snap) Error!void {
        if (width == 0 or tracks.len < 2) return;
        if (tracks.len > max_slots or tracks.len - 1 > self.items.len - self.count or width > 128)
            return error.UnsupportedGapDecorationGeometry;
        const cross_extent = if (axis == .column) bounds.block_64 else bounds.inline_64;
        const local_extent = if (axis == .column) bounds.inline_64 else bounds.block_64;
        if (cross_extent == 0) return;
        const stroke = width * unit;
        const main_origin = if (axis == .column) origin.inline_64 else origin.block_64;
        const cross_origin = if (axis == .column) origin.block_64 else origin.inline_64;
        for (tracks[0 .. tracks.len - 1], tracks[1..]) |a, b| {
            if (a.size_64 == 0 or b.size_64 == 0 or a.start_64 > local_extent or
                a.size_64 > local_extent - a.start_64 or b.start_64 > local_extent or
                b.size_64 > local_extent - b.start_64) return error.UnsupportedGapDecorationGeometry;
            const before_end = a.start_64 + a.size_64;
            if (before_end >= b.start_64 or stroke > 2 * @as(u64, b.start_64))
                return error.UnsupportedGapDecorationGeometry;
            const twice_start = @as(i64, before_end) + b.start_64 - stroke;
            if (twice_start < 0 or twice_start + @as(i64, stroke) * 2 > @as(i64, local_extent) * 2 or
                @mod(cross_extent, unit) != 0 or @mod(cross_origin, unit) != 0 or @mod(main_origin, unit) != 0)
                return error.UnsupportedGapDecorationGeometry;
            const offset = try snapMainStart(twice_start, snap);
            if (offset > local_extent or stroke > local_extent - offset)
                return error.UnsupportedGapDecorationGeometry;
            const main = std.math.add(u32, main_origin, offset) catch return error.UnsupportedGapDecorationGeometry;
            self.items[self.count] = switch (axis) {
                .column => .{ .axis = axis, .x_64 = main, .y_64 = cross_origin, .width_64 = stroke, .height_64 = cross_extent },
                .row => .{ .axis = axis, .x_64 = cross_origin, .y_64 = main, .width_64 = cross_extent, .height_64 = stroke },
            };
            self.count += 1;
        }
    }
};

fn snapMainStart(twice: i64, policy: Snap) Error!u32 {
    if (twice < 0) return error.UnsupportedGapDecorationGeometry;
    return switch (policy) {
        .integral_only => if (@mod(twice, unit * 2) == 0)
            std.math.cast(u32, @divExact(twice, 2)) orelse error.UnsupportedGapDecorationGeometry
        else
            error.UnsupportedGapDecorationGeometry,
        .chromium_dpr1_opaque_rect => admitted: {
            // The gap center must be representable in the formatter's
            // 1/64 CSS-pixel unit before converting to physical paint.
            // Half layout cells can be rounded differently by Flex and
            // Grid, so keep that ambiguity out of this paint-only path.
            if (@mod(twice, 2) != 0) return error.UnsupportedGapDecorationGeometry;
            const logical = @divExact(twice, 2);
            // Caller bounds the positive range, leaves the cross edges
            // unchanged and proves the main physical origin is integral.
            // Both edges snap together because thickness is integral.
            const physical = @divFloor(logical + unit / 2, unit) * unit;
            break :admitted std.math.cast(u32, physical) orelse error.UnsupportedGapDecorationGeometry;
        },
    };
}

/// Ordinary normal flow builder: publish the single ordered parcel only
/// after both physical axes match the selected formatting proof.
pub const Stage = struct {
    widths: [2]u32,
    order: Order = .row_over_column,
    snap: Snap = .integral_only,
    batch: ?Batch = null,

    pub fn install(self: *Stage, rows: []const Track, columns: []const Track, bounds: Size, origin: Offset) Error!void {
        var next: Batch = .{};
        switch (self.order) {
            .row_over_column => {
                try next.gaps(.column, columns, self.widths[@backingInt(Axis.column)], bounds, origin, self.snap);
                try next.gaps(.row, rows, self.widths[@backingInt(Axis.row)], bounds, origin, self.snap);
            },
            .column_over_row => {
                try next.gaps(.row, rows, self.widths[@backingInt(Axis.row)], bounds, origin, self.snap);
                try next.gaps(.column, columns, self.widths[@backingInt(Axis.column)], bounds, origin, self.snap);
            },
        }
        self.batch = next;
    }

    pub fn installFlex(self: *Stage, vertical: bool, lines: FlexLines, slots: []const Track, bounds: Size, origin: Offset) Error!void {
        const main_axis: Axis = if (vertical) .row else .column;
        const cross_axis: Axis = if (vertical) .column else .row;
        const horizontal = !vertical;
        const cross_bound = if (horizontal) bounds.block_64 else bounds.inline_64;
        var line_tracks: [max_slots]Track = undefined;
        var expected_end: u8 = 0;
        for (lines.items[0..lines.len], 0..) |line, i| {
            if (line.start != expected_end or line.end > slots.len or line.cross.start_64 > cross_bound or
                line.cross.size_64 > cross_bound - line.cross.start_64) return error.UnsupportedGapDecorationGeometry;
            line_tracks[i] = line.cross;
            expected_end = line.end;
        }
        if (expected_end != slots.len) return error.UnsupportedGapDecorationGeometry;
        const used_lines = line_tracks[0..lines.len];
        var next: Batch = .{};
        const first_axis: Axis = if (self.order == .row_over_column) .column else .row;
        for ([_]Axis{ first_axis, if (first_axis == .column) .row else .column }) |axis| {
            if (axis == cross_axis) {
                try next.gaps(cross_axis, used_lines, self.widths[@backingInt(cross_axis)], bounds, origin, self.snap);
                continue;
            }
            // The orthogonal strips are local to a *real flex line*.
            // Their ends are not an aggregate box AABB or the midpoint
            // between lines (compare published Chrome multi-line fixtures).
            for (lines.items[0..lines.len]) |line| {
                var local = bounds;
                var offset = origin;
                if (horizontal) {
                    local.block_64 = line.cross.size_64;
                    offset.block_64 = std.math.add(u32, origin.block_64, line.cross.start_64) catch return error.UnsupportedGapDecorationGeometry;
                } else {
                    local.inline_64 = line.cross.size_64;
                    offset.inline_64 = std.math.add(u32, origin.inline_64, line.cross.start_64) catch return error.UnsupportedGapDecorationGeometry;
                }
                try next.gaps(main_axis, slots[line.start..line.end], self.widths[@backingInt(main_axis)], local, offset, self.snap);
            }
        }
        self.batch = next;
    }
};

test "ordinary Grid and Flex use the same consumed gap center and paint order" {
    var stage: Stage = .{ .widths = .{ 4, 6 } };
    const columns = [_]Track{ .{ .start_64 = 0, .size_64 = 30 * unit }, .{ .start_64 = 40 * unit, .size_64 = 40 * unit } };
    const rows = [_]Track{ .{ .start_64 = 0, .size_64 = 20 * unit }, .{ .start_64 = 28 * unit, .size_64 = 20 * unit } };
    const box: Size = .{ .inline_64 = 80 * unit, .block_64 = 48 * unit };
    try stage.install(&rows, &columns, box, .{ .inline_64 = 2 * unit, .block_64 = 3 * unit });
    const rules = stage.batch.?.rules();
    try std.testing.expectEqualSlices(Rule, &.{
        .{ .axis = .column, .x_64 = 34 * unit, .y_64 = 3 * unit, .width_64 = 6 * unit, .height_64 = 48 * unit },
        .{ .axis = .row, .x_64 = 2 * unit, .y_64 = 25 * unit, .width_64 = 80 * unit, .height_64 = 4 * unit },
    }, rules);
    stage.order = .column_over_row;
    try stage.install(&rows, &columns, box, .{});
    try std.testing.expectEqual(Axis.row, stage.batch.?.rules()[0].axis);

    try stage.install(&.{}, &columns, box, .{}); // nowrap row, no second-axis gap
    try std.testing.expectEqual(1, stage.batch.?.rules().len);
    try std.testing.expectEqual(32 * unit, stage.batch.?.rules()[0].x_64);
}

test "already retained strip parcel is not partially replaced by bad secondary geometry" {
    var stage: Stage = .{ .widths = .{ 2, 2 } };
    const tracks = [_]Track{ .{ .start_64 = 0, .size_64 = 10 * unit }, .{ .start_64 = 14 * unit, .size_64 = 10 * unit } };
    const box: Size = .{ .inline_64 = 24 * unit, .block_64 = 24 * unit };
    try stage.install(&.{}, &tracks, box, .{});
    var fractional = tracks;
    fractional[1].start_64 -= 1; // no guessed subpixel snapping
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, stage.install(&fractional, &tracks, box, .{}));
    try std.testing.expectEqual(1, stage.batch.?.rules().len);
    fractional[1].start_64 = 8 * unit;
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, stage.install(&.{}, &fractional, box, .{}));
}

test "wrapped two-line Flex keeps main strips in checked cross bands and orders row above" {
    // Same geometry as the untouched 110px css-gaps/flex/002 case.
    var stage: Stage = .{ .widths = .{ 10, 10 } };
    var lines: FlexLines = .{};
    try lines.append(0, 2, .{ .start_64 = 0, .size_64 = 50 * unit });
    try lines.append(2, 4, .{ .start_64 = 60 * unit, .size_64 = 50 * unit });
    const slots = [_]Track{
        .{ .start_64 = 0, .size_64 = 50 * unit },
        .{ .start_64 = 60 * unit, .size_64 = 50 * unit },
        .{ .start_64 = 0, .size_64 = 50 * unit },
        .{ .start_64 = 60 * unit, .size_64 = 50 * unit },
    };
    try stage.installFlex(false, lines, &slots, .{ .inline_64 = 110 * unit, .block_64 = 110 * unit }, .{});
    try std.testing.expectEqualSlices(Rule, &.{
        .{ .axis = .column, .x_64 = 50 * unit, .y_64 = 0, .width_64 = 10 * unit, .height_64 = 50 * unit },
        .{ .axis = .column, .x_64 = 50 * unit, .y_64 = 60 * unit, .width_64 = 10 * unit, .height_64 = 50 * unit },
        .{ .axis = .row, .x_64 = 0, .y_64 = 50 * unit, .width_64 = 110 * unit, .height_64 = 10 * unit },
    }, stage.batch.?.rules());
    lines.items[1].start = 1;
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, stage.installFlex(false, lines, &slots, .{ .inline_64 = 110 * unit, .block_64 = 110 * unit }, .{}));
    try std.testing.expectEqual(3, stage.batch.?.rules().len);
}

test "stock one-pixel device snaps orthogonal bands, not the solved track coordinates" {
    const tracks = [_]Track{ .{ .start_64 = 0, .size_64 = 20 * unit }, .{ .start_64 = 28 * unit, .size_64 = 14 * unit } };
    const size: Size = .{ .inline_64 = 48 * unit, .block_64 = 48 * unit };
    const origin: Offset = .{ .inline_64 = 3 * unit, .block_64 = 5 * unit };
    var stage: Stage = .{ .widths = .{ 5, 5 } };
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, stage.install(&tracks, &tracks, size, origin));
    try std.testing.expect(stage.batch == null);
    stage.snap = .chromium_dpr1_opaque_rect;
    try stage.install(&tracks, &tracks, size, origin);
    try std.testing.expectEqualSlices(Rule, &.{
        .{ .axis = .column, .x_64 = 25 * unit, .y_64 = 5 * unit, .width_64 = 5 * unit, .height_64 = 48 * unit },
        .{ .axis = .row, .x_64 = 3 * unit, .y_64 = 27 * unit, .width_64 = 48 * unit, .height_64 = 5 * unit },
    }, stage.batch.?.rules());

    var lines: FlexLines = .{};
    try lines.append(0, 2, .{ .start_64 = 3 * unit, .size_64 = 15 * unit });
    try stage.installFlex(false, lines, &tracks, size, origin);
    try std.testing.expectEqualSlices(Rule, &.{
        .{ .axis = .column, .x_64 = 25 * unit, .y_64 = 8 * unit, .width_64 = 5 * unit, .height_64 = 15 * unit },
    }, stage.batch.?.rules());
    try stage.installFlex(true, lines, &tracks, size, origin);
    try std.testing.expectEqualSlices(Rule, &.{
        .{ .axis = .row, .x_64 = 6 * unit, .y_64 = 27 * unit, .width_64 = 15 * unit, .height_64 = 5 * unit },
    }, stage.batch.?.rules());
    try std.testing.expectEqual(28 * unit, tracks[1].start_64);
}

test "nearest dpr1 rounds only representable main edges; unsupported second axis cannot replace a prior parcel" {
    const size: Size = .{ .inline_64 = 48 * unit, .block_64 = 48 * unit };
    var tracks = [_]Track{ .{ .start_64 = 0, .size_64 = 20 * unit }, .{ .start_64 = 28 * unit, .size_64 = 14 * unit } };
    var stage: Stage = .{ .widths = .{ 5, 5 }, .snap = .chromium_dpr1_opaque_rect };
    // Just-below and just-above the half-pixel threshold, both exact
    // layout cells. Paint snaps independently of CSS width and placement.
    tracks[1].start_64 -= 2;
    try stage.install(&tracks, &tracks, size, .{});
    try std.testing.expectEqual(21 * unit, stage.batch.?.items[0].x_64);
    tracks[1].start_64 += 4;
    try stage.install(&tracks, &tracks, size, .{});
    const prior = stage.batch.?;
    try std.testing.expectEqual(22 * unit, prior.items[0].x_64);
    const known = tracks;
    tracks[1].start_64 -= 1; // ambiguous half layout tick
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, stage.install(&tracks, &known, size, .{}));
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, stage.install(&known, &known, size, .{ .inline_64 = unit / 4 }));
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, stage.install(
        &known,
        &known,
        .{ .inline_64 = size.inline_64 - 1, .block_64 = size.block_64 },
        .{},
    ));
    try std.testing.expectEqualSlices(Rule, prior.rules(), stage.batch.?.rules());
}
