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
pub const GridSegments = @import("grid_gap_segments.zig");
pub const Track = GridSegments.Track;
pub const GridSpanSource = struct { owner: u32, cells: usize };
pub const Size = struct { inline_64: u32, block_64: u32 };
pub const Offset = struct { inline_64: u32 = 0, block_64: u32 = 0 };

/// A native Grid owner has two different apertures: its unchanged CSS
/// border box, and a track-owned ink envelope with its own endpoints.
/// Neither can substitute for the viewport clip or the scroll extent.
pub const GridOverhang = struct {
    host: Size,
    paint: Size,

    pub fn boundsFor(self: GridOverhang, final_host: Size) Error!Size {
        if (!std.meta.eql(self.host, final_host)) return error.UnsupportedGapDecorationGeometry;
        return self.paint;
    }

    fn axisExtent(tracks: []const Track, used: u32) Error!u32 {
        if (tracks.len == 0 or tracks.len > max_slots or tracks[0].start_64 != 0 or used % unit != 0)
            return error.UnsupportedGapDecorationGeometry;
        var previous_end: u32 = 0;
        for (tracks) |track| {
            if (track.start_64 < previous_end or track.start_64 % unit != 0 or track.size_64 == 0 or
                track.size_64 % unit != 0 or track.start_64 > used or track.size_64 > used - track.start_64)
                return error.UnsupportedGapDecorationGeometry;
            previous_end = track.start_64 + track.size_64;
        }
        if (previous_end != used) return error.UnsupportedGapDecorationGeometry;
        return used;
    }

    pub fn prove(rows: []const Track, columns: []const Track, used: Size, host: Size) Error!GridOverhang {
        // This profile has no host border, padding, negative origin or
        // local clip. Their exclusion is independently source checked.
        if (host.inline_64 == 0 or host.block_64 == 0 or host.inline_64 % unit != 0 or host.block_64 % unit != 0 or
            (used.inline_64 <= host.inline_64 and used.block_64 <= host.block_64))
            return error.UnsupportedGapDecorationGeometry;
        return .{ .host = host, .paint = .{
            .inline_64 = try axisExtent(columns, used.inline_64),
            .block_64 = try axisExtent(rows, used.block_64),
        } };
    }
};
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

/// A Flex line supplies local endpoints when emitting its main-axis
/// gutters, and an independent cross-track roster for inter-line gutters.
/// Whole-content Grid carries neither of these proven identities.
const CrossOwner = enum { whole_content, flex_line, flex_between_lines };

pub const Batch = struct {
    items: [max_rules]Rule = undefined,
    count: u8 = 0,

    pub fn rules(self: *const Batch) []const Rule {
        return self.items[0..self.count];
    }

    fn gaps(self: *Batch, axis: Axis, tracks: []const Track, width: u32, bounds: Size, origin: Offset, snap: Snap, cross_owner: CrossOwner) Error!void {
        if (width == 0 or tracks.len < 2) return;
        if (tracks.len > max_slots or tracks.len - 1 > self.items.len - self.count or width > 128)
            return error.UnsupportedGapDecorationGeometry;
        const cross_extent = if (axis == .column) bounds.block_64 else bounds.inline_64;
        const local_extent = if (axis == .column) bounds.inline_64 else bounds.block_64;
        if (cross_extent == 0) return;
        const stroke = width * unit;
        const main_origin = if (axis == .column) origin.inline_64 else origin.block_64;
        const cross_origin = if (axis == .column) origin.block_64 else origin.inline_64;
        if (@mod(main_origin, unit) != 0) return error.UnsupportedGapDecorationGeometry;
        const cross = try physicalCross(cross_origin, cross_extent, snap, cross_owner);
        for (tracks[0 .. tracks.len - 1], tracks[1..]) |a, b| {
            const line_can_be_empty = cross_owner == .flex_between_lines and snap == .chromium_dpr1_opaque_rect;
            if ((!line_can_be_empty and (a.size_64 == 0 or b.size_64 == 0)) or a.start_64 > local_extent or
                a.size_64 > local_extent - a.start_64 or b.start_64 > local_extent or
                b.size_64 > local_extent - b.start_64) return error.UnsupportedGapDecorationGeometry;
            const before_end = a.start_64 + a.size_64;
            if (before_end >= b.start_64 or stroke > 2 * @as(u64, b.start_64))
                return error.UnsupportedGapDecorationGeometry;
            const twice_start = @as(i64, before_end) + b.start_64 - stroke;
            if (twice_start < 0 or twice_start + @as(i64, stroke) * 2 > @as(i64, local_extent) * 2)
                return error.UnsupportedGapDecorationGeometry;
            const offset = try snapMainStart(twice_start, snap);
            if (offset > local_extent or stroke > local_extent - offset)
                return error.UnsupportedGapDecorationGeometry;
            const main = std.math.add(u32, main_origin, offset) catch return error.UnsupportedGapDecorationGeometry;
            if (cross.size_64 == 0) continue;
            self.items[self.count] = switch (axis) {
                .column => .{ .axis = axis, .x_64 = main, .y_64 = cross.start_64, .width_64 = stroke, .height_64 = cross.size_64 },
                .row => .{ .axis = axis, .x_64 = cross.start_64, .y_64 = main, .width_64 = cross.size_64, .height_64 = stroke },
            };
            self.count += 1;
        }
    }
};

fn physicalCross(origin: u32, extent: u32, policy: Snap, owner: CrossOwner) Error!Track {
    if (policy != .chromium_dpr1_opaque_rect or owner != .flex_line) {
        if (@mod(origin, unit) != 0 or @mod(extent, unit) != 0)
            return error.UnsupportedGapDecorationGeometry;
        return .{ .start_64 = origin, .size_64 = extent };
    }

    // Normal Flex segments carry their own used-layout endpoints. Apply
    // the device projection to each absolute-in-host endpoint once, not
    // to a separately rounded thickness or to the entire host rectangle.
    const a = (@as(u64, origin) + unit / 2) / unit * unit;
    const b = (@as(u64, origin) + extent + unit / 2) / unit * unit;
    if (b > std.math.maxInt(u32)) return error.UnsupportedGapDecorationGeometry;
    return .{ .start_64 = @intCast(a), .size_64 = @intCast(b - a) };
}

fn snapMainStart(twice: i64, policy: Snap) Error!u32 {
    if (twice < 0) return error.UnsupportedGapDecorationGeometry;
    return switch (policy) {
        .integral_only => if (@mod(twice, unit * 2) == 0)
            std.math.cast(u32, @divExact(twice, 2)) orelse error.UnsupportedGapDecorationGeometry
        else
            error.UnsupportedGapDecorationGeometry,
        .chromium_dpr1_opaque_rect => admitted: {
            // A half-layout tick isn't itself representable. Accept it
            // only if both neighbouring layout ticks snap to the same
            // physical edge; whichever formatter tie wins cannot matter.
            const lo = @divFloor(twice, 2);
            const hi = lo + @mod(twice, 2);
            const physical = @divFloor(lo + unit / 2, unit) * unit;
            if (@divFloor(hi + unit / 2, unit) * unit != physical) return error.UnsupportedGapDecorationGeometry;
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
    grid_overhang: ?GridOverhang = null,
    grid_span_source: ?GridSpanSource = null,
    grid_span_applied: bool = false,

    pub fn install(self: *Stage, rows: []const Track, columns: []const Track, bounds: Size, origin: Offset) Error!void {
        var next: Batch = .{};
        switch (self.order) {
            .row_over_column => {
                try next.gaps(.column, columns, self.widths[@backingInt(Axis.column)], bounds, origin, self.snap, .whole_content);
                try next.gaps(.row, rows, self.widths[@backingInt(Axis.row)], bounds, origin, self.snap, .whole_content);
            },
            .column_over_row => {
                try next.gaps(.row, rows, self.widths[@backingInt(Axis.row)], bounds, origin, self.snap, .whole_content);
                try next.gaps(.column, columns, self.widths[@backingInt(Axis.column)], bounds, origin, self.snap, .whole_content);
            },
        }
        self.batch = next;
        self.grid_overhang = null;
        self.grid_span_applied = false;
    }

    pub fn installGridSpanBreaks(self: *Stage, owner: u32, rows: []const Track, columns: []const Track, spans: []const GridSegments.Span, used: Size, host: Size) Error!void {
        const source = self.grid_span_source orelse return error.UnsupportedGapDecorationGeometry;
        if (owner != source.owner or spans.len != source.cells or self.snap != .chromium_dpr1_opaque_rect)
            return error.UnsupportedGapDecorationGeometry;
        try GridSegments.validateAxis(rows, used.block_64, host.block_64);
        try GridSegments.validateAxis(columns, used.inline_64, host.inline_64);
        const occupancy = try GridSegments.Occupancy.fromSpans(rows.len, columns.len, spans);
        const first: Axis = if (self.order == .row_over_column) .column else .row;
        const second: Axis = if (first == .column) .row else .column;
        var batch: Batch = .{};
        for ([_]Axis{ first, second }) |axis| {
            const width = self.widths[@backingInt(axis)];
            if (width == 0) continue;
            if (width > 128) return error.UnsupportedGapDecorationGeometry;
            const main = if (axis == .column) columns else rows;
            const cross = if (axis == .column) rows else columns;
            const stroke = width * unit;
            for (main[0 .. main.len - 1], main[1..], 0..) |a, b, gap| {
                const end = a.start_64 + a.size_64;
                if (stroke > b.start_64 - end) return error.UnsupportedGapDecorationGeometry;
                const start = try snapMainStart(@as(i64, end) + b.start_64 - stroke, self.snap);
                // A zero or oversize device stroke may cross a cell and
                // depend on its compositing. The span proof grants neither.
                if (start < end or start > b.start_64 or stroke > b.start_64 - start)
                    return error.UnsupportedGapDecorationGeometry;
                const oriented: GridSegments.Axis = if (axis == .column) .column else .row;
                var buffer: [GridSegments.max_axis_tracks]GridSegments.Interval = undefined;
                const runs = try occupancy.clearIntervals(oriented, gap, cross, &buffer);
                if (runs.len > batch.items.len - batch.count) return error.UnsupportedGapDecorationGeometry;
                for (runs) |part| {
                    const length = part.end_64 - part.start_64;
                    batch.items[batch.count] = switch (axis) {
                        .column => .{ .axis = axis, .x_64 = start, .y_64 = part.start_64, .width_64 = stroke, .height_64 = length },
                        .row => .{ .axis = axis, .x_64 = part.start_64, .y_64 = start, .width_64 = length, .height_64 = stroke },
                    };
                    batch.count += 1;
                }
            }
        }
        self.batch = batch;
        self.grid_overhang = null;
        self.grid_span_applied = true;
    }

    pub fn installGridOverhang(self: *Stage, rows: []const Track, columns: []const Track, used: Size, host: Size) Error!void {
        if (self.snap != .chromium_dpr1_opaque_rect) return error.UnsupportedGapDecorationGeometry;
        const aperture = try GridOverhang.prove(rows, columns, used, host);
        try self.install(rows, columns, aperture.paint, .{});
        self.grid_overhang = aperture;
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
                try next.gaps(cross_axis, used_lines, self.widths[@backingInt(cross_axis)], bounds, origin, self.snap, .flex_between_lines);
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
                try next.gaps(main_axis, slots[line.start..line.end], self.widths[@backingInt(main_axis)], local, offset, self.snap, .flex_line);
            }
        }
        self.batch = next;
        self.grid_overhang = null;
        self.grid_span_applied = false;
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

test "nearest dpr1 accepts only physically equivalent half ticks; unsupported second axis cannot replace a prior parcel" {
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
    tracks[1].start_64 -= 1; // Both adjacent ticks snap to 22px.
    try stage.install(&tracks, &known, size, .{});
    try std.testing.expectEqualSlices(Rule, prior.rules(), stage.batch.?.rules());
    tracks[1].start_64 -= 2; // Adjacent ticks now snap to 21px and 22px.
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

test "real Flex line endpoints snap independently while whole Grid and portable logic stay fenced" {
    const main = [_]Track{
        .{ .start_64 = 0, .size_64 = 50 * unit },
        .{ .start_64 = 60 * unit, .size_64 = 40 * unit },
    };
    const sizes: Size = .{ .inline_64 = 120 * unit, .block_64 = 120 * unit };
    const offset: Offset = .{ .inline_64 = 2 * unit, .block_64 = 5 * unit };
    var lines: FlexLines = .{};
    try lines.append(0, 2, .{ .start_64 = unit / 2, .size_64 = 57 * unit + unit / 2 });
    var s: Stage = .{ .widths = .{ 5, 5 }, .snap = .integral_only };
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, s.installFlex(false, lines, &main, sizes, offset));
    try std.testing.expect(s.batch == null);
    s.snap = .chromium_dpr1_opaque_rect;
    try s.installFlex(false, lines, &main, sizes, offset);
    const col = s.batch.?.rules()[0];
    try std.testing.expectEqual(Axis.column, col.axis);
    try std.testing.expectEqual(6 * unit, col.y_64);
    try std.testing.expectEqual(57 * unit, col.height_64);
    try s.installFlex(true, lines, &main, sizes, offset);
    const row = s.batch.?.rules()[0];
    try std.testing.expectEqual(Axis.row, row.axis);
    try std.testing.expectEqual(3 * unit, row.x_64);
    try std.testing.expectEqual(57 * unit, row.width_64);
    const prior = s.batch.?;
    // A fractional final containing origin is not local line phase.
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, s.install(&main, &main, sizes, .{ .block_64 = 1 }));
    try std.testing.expectEqualSlices(Rule, prior.rules(), s.batch.?.rules());
    try std.testing.expectEqual(Track{ .start_64 = unit, .size_64 = 0 }, try physicalCross(unit / 2, 1, s.snap, .flex_line));
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, physicalCross(std.math.maxInt(u32) - 2, 4, s.snap, .flex_line));
}

test "zero-size Flex line owns adjacent positive gutters but emits no local stripe" {
    const u = unit;
    var real_lines: FlexLines = .{};
    try real_lines.append(0, 2, .{ .start_64 = 0, .size_64 = 50 * u });
    try real_lines.append(2, 4, .{ .start_64 = 60 * u, .size_64 = 0 });
    try real_lines.append(4, 6, .{ .start_64 = 70 * u, .size_64 = 50 * u });
    const pair = [_]Track{ .{ .start_64 = 0, .size_64 = 60 * u }, .{ .start_64 = 70 * u, .size_64 = 60 * u } };
    const slots = [_]Track{ pair[0], pair[1], pair[0], pair[1], pair[0], pair[1] };
    const viewport: Size = .{ .inline_64 = 130 * u, .block_64 = 120 * u };
    var stage: Stage = .{ .widths = .{ 10, 10 }, .snap = .chromium_dpr1_opaque_rect };
    try stage.installFlex(false, real_lines, &slots, viewport, .{});
    try std.testing.expectEqualSlices(Rule, &.{
        .{ .axis = .column, .x_64 = 60 * u, .y_64 = 0, .width_64 = 10 * u, .height_64 = 50 * u },
        .{ .axis = .column, .x_64 = 60 * u, .y_64 = 70 * u, .width_64 = 10 * u, .height_64 = 50 * u },
        .{ .axis = .row, .x_64 = 0, .y_64 = 50 * u, .width_64 = 130 * u, .height_64 = 10 * u },
        .{ .axis = .row, .x_64 = 0, .y_64 = 60 * u, .width_64 = 130 * u, .height_64 = 10 * u },
    }, stage.batch.?.rules());
    const previous = stage.batch.?;
    const zero_grid = [_]Track{
        .{ .start_64 = 0, .size_64 = 50 * u },
        .{ .start_64 = 60 * u, .size_64 = 0 },
        .{ .start_64 = 70 * u, .size_64 = 50 * u },
    };
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, stage.install(&zero_grid, &pair, viewport, .{}));
    try std.testing.expectEqualSlices(Rule, previous.rules(), stage.batch.?.rules());
    // A zero line cannot manufacture a rule when no positive gutter owns it.
    real_lines.items[1].cross.start_64 = 50 * u;
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, stage.installFlex(false, real_lines, &slots, viewport, .{}));
    try std.testing.expectEqualSlices(Rule, previous.rules(), stage.batch.?.rules());
}

test "Grid track overhang is independent of the host box and uses only actually solved endpoints" {
    const columns = [_]Track{
        .{ .start_64 = 0, .size_64 = 60 * unit },
        .{ .start_64 = 70 * unit, .size_64 = 60 * unit },
        .{ .start_64 = 140 * unit, .size_64 = 60 * unit },
    };
    const rows = [_]Track{.{ .start_64 = 0, .size_64 = 35 * unit }};
    const host: Size = .{ .inline_64 = 90 * unit, .block_64 = 90 * unit };
    const used: Size = .{ .inline_64 = 200 * unit, .block_64 = 35 * unit };
    var stage: Stage = .{ .widths = .{ 5, 5 }, .snap = .chromium_dpr1_opaque_rect };
    try stage.installGridOverhang(&rows, &columns, used, host);
    const proof = stage.grid_overhang.?;
    try std.testing.expectEqual(used, try proof.boundsFor(host));
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, proof.boundsFor(used));
    const before = stage.batch.?;
    try std.testing.expectEqualSlices(Rule, &.{
        .{ .axis = .column, .x_64 = 63 * unit, .y_64 = 0, .width_64 = 5 * unit, .height_64 = 35 * unit },
        .{ .axis = .column, .x_64 = 133 * unit, .y_64 = 0, .width_64 = 5 * unit, .height_64 = 35 * unit },
    }, before.rules());
    var degenerate = rows;
    degenerate[0].size_64 = 0;
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, stage.installGridOverhang(&degenerate, &columns, used, host));
    var offset = columns;
    offset[0].start_64 = unit;
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, stage.installGridOverhang(&rows, &offset, used, host));
    stage.snap = .integral_only;
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, stage.installGridOverhang(&rows, &columns, used, host));
    try std.testing.expectEqual(proof, stage.grid_overhang.?);
    try std.testing.expectEqualSlices(Rule, before.rules(), stage.batch.?.rules());
}

test "normal Grid breaks are bounded, ordered and transactional" {
    const tracks = [_]Track{
        .{ .start_64 = 0, .size_64 = 50 * unit },
        .{ .start_64 = 60 * unit, .size_64 = 50 * unit },
        .{ .start_64 = 120 * unit, .size_64 = 50 * unit },
        .{ .start_64 = 180 * unit, .size_64 = 50 * unit },
    };
    const original = [_]GridSegments.Span{
        .{ .source = 4, .row = 1, .column = 0, .rows = 1, .columns = 2 },
        .{ .source = 5, .row = 3, .column = 0, .rows = 1, .columns = 2 },
    };
    const actual: Size = .{ .inline_64 = 230 * unit, .block_64 = 230 * unit };
    const host: Size = .{ .inline_64 = 240 * unit, .block_64 = 230 * unit };
    var staged: Stage = .{ .widths = .{ 5, 5 }, .snap = .chromium_dpr1_opaque_rect, .grid_span_source = .{ .owner = 3, .cells = 2 } };
    try staged.installGridSpanBreaks(3, &tracks, &tracks, &original, actual, host);
    const before = staged.batch.?;
    try std.testing.expect(staged.grid_span_applied and staged.grid_overhang == null);
    try std.testing.expectEqualSlices(Rule, &.{
        .{ .axis = .column, .x_64 = 53 * unit, .y_64 = 0, .width_64 = 5 * unit, .height_64 = 50 * unit },
        .{ .axis = .column, .x_64 = 53 * unit, .y_64 = 120 * unit, .width_64 = 5 * unit, .height_64 = 50 * unit },
    }, before.rules()[0..2]);
    try std.testing.expectEqual(Axis.row, before.rules()[before.count - 1].axis);
    var collision = original;
    collision[1].row = 1;
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, staged.installGridSpanBreaks(3, &tracks, &tracks, &collision, actual, host));
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, staged.installGridSpanBreaks(99, &tracks, &tracks, &original, actual, host));
    staged.widths[0] = 11;
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, staged.installGridSpanBreaks(3, &tracks, &tracks, &original, actual, host));
    try std.testing.expectEqualSlices(Rule, before.rules(), staged.batch.?.rules());
    try std.testing.expect(staged.grid_span_applied);
}
