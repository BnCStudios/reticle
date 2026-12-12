//! Layout for a contained vertical list of no-wrap thumbnail/label/control
//! rows. This does not choose a content-visibility phase or authorize paint.
const std = @import("std");
const preview = @import("contained_preview.zig");
pub const Rect = preview.Rect;
pub const Edges = preview.Edges;
pub const Error = error{ UnprovedListGeometry, StaleListMeasurement };

/// Same-source measured title and detail bands, not paint or hit grants.
pub const Caption = struct {
    source: u16,
    epoch: u32,
    offer: i32,
    minimum: i32,
    bands: [2]Band,
    pub const Band = struct {
        count: u8 = 0,
        advances: [8]i32 = @splat(0),
        fn block(b: Band, offer: i32, strut: i32) Error!i32 {
            if (b.count == 0 or b.count > b.advances.len) return error.UnprovedListGeometry;
            for (b.advances, 0..) |width, i| if (i < b.count) {
                if (!positive(width) or width > offer) return error.UnprovedListGeometry;
            } else if (width != 0) return error.UnprovedListGeometry;
            const h = std.math.mul(i32, strut, b.count) catch return error.UnprovedListGeometry;
            if (!positive(h)) return error.UnprovedListGeometry;
            return h;
        }
    };
};
pub const Row = struct {
    source: u16,
    art_source: u16,
    label_source: u16,
    button_source: u16,
    art_inline: i32,
    art_ratio_wide: u16,
    art_ratio_tall: u16,
    thumbnail_inline: i32,
    thumbnail_block: i32,
    label_max: i32,
    label_struts: [2]i32,
    wrapped: ?Caption = null,
    label_gap: i32,
    action_inline: i32,
    action_block: i32,
    gap: i32,
};
pub const UsedRow = struct {
    source: u16,
    art: Rect,
    thumbnail: Rect,
    label: Rect,
    lines: [2]Rect,
    button: Rect,
};
pub const Input = struct {
    inner: u16,
    heading: u16,
    list: u16,
    live_epoch: u32,
    measured_epoch: u32,
    inner_inline: i32,
    margins: Edges,
    heading_strut: i32,
    heading_after: i32,
    gap: i32,
    /// These are live CSS used maxima, not DOM labels or archived dimensions.
    heading_max: i32,
};
pub const Used = struct {
    heading: Rect,
    inner_block: i32,
};

const limit = 8192 * 64;
fn positive(x: i32) bool {
    return x > 0 and x <= limit;
}
fn space(x: i32) bool {
    return x >= 0 and x <= 512 * 64;
}
fn centered(y: i32, outer: i32, inner: i32) Error!i32 {
    if (outer < inner or @rem(outer - inner, 2) != 0) return error.UnprovedListGeometry;
    return y + @divExact(outer - inner, 2);
}

pub fn place(input: Input, rows: []const Row, out: []UsedRow) Error!Used {
    const guard = error.UnprovedListGeometry;
    if (input.live_epoch == 0 or input.live_epoch != input.measured_epoch) return error.StaleListMeasurement;
    if (input.inner == 0 or input.inner >= input.heading or input.heading >= input.list or
        !positive(input.inner_inline) or !positive(input.heading_strut) or
        !space(input.heading_after) or !space(input.gap) or rows.len == 0 or rows.len > 32 or out.len != rows.len or
        !space(input.margins.left) or !space(input.margins.right) or !space(input.margins.top) or !space(input.margins.bottom))
        return guard;
    const w = input.inner_inline - input.margins.left - input.margins.right;
    if (w <= 0 or !positive(input.heading_max) or input.heading_max > w) return guard;
    const x = input.margins.left;
    const heading: Rect = .{ .x = x, .y = input.margins.top, .w = w, .h = input.heading_strut };
    var y = heading.y + heading.h + input.heading_after;
    var previous = input.list;
    // Keep caller's paint slot untouched until the entire source and layout
    // roster passes. A stale row cannot partially publish earlier rows.
    var staged: [32]UsedRow = undefined;
    for (rows, 0..) |row, i| {
        if (!(previous < row.source and row.source < row.art_source and row.art_source < row.label_source and row.label_source < row.button_source)) return guard;
        previous = row.button_source;
        if (!positive(row.art_inline) or row.art_ratio_wide == 0 or row.art_ratio_tall == 0 or
            !positive(row.thumbnail_inline) or !positive(row.thumbnail_block) or !positive(row.label_max) or
            !positive(row.label_struts[0]) or !positive(row.label_struts[1]) or !space(row.label_gap) or
            !positive(row.action_inline) or !positive(row.action_block) or !space(row.gap)) return guard;
        const art_raw = @as(i64, row.art_inline) * row.art_ratio_tall;
        if (@rem(art_raw, row.art_ratio_wide) != 0) return guard;
        const art_block_i64 = @divExact(art_raw, row.art_ratio_wide);
        if (art_block_i64 <= 0 or art_block_i64 > limit) return guard;
        const art_block: i32 = @intCast(art_block_i64);
        const label_inline = w - row.art_inline - row.action_inline - 2 * row.gap;
        // This scope needs proof of no flex min-content clamp or wrap; do
        // not pretend the max-content labels fit when a line needs breaking.
        if (!positive(label_inline)) return guard;
        const bands = if (row.wrapped) |c| measured: {
            if (c.source != row.label_source or !positive(c.minimum) or c.minimum > row.label_max or c.minimum > label_inline)
                return guard;
            if (c.epoch != input.live_epoch or c.offer != label_inline) return error.StaleListMeasurement;
            break :measured [2]i32{ try c.bands[0].block(label_inline, row.label_struts[0]), try c.bands[1].block(label_inline, row.label_struts[1]) };
        } else strict: {
            if (label_inline < row.label_max) return guard;
            break :strict row.label_struts;
        };
        const label_block = bands[0] + row.label_gap + bands[1];
        const block = @max(art_block, label_block, row.action_block);
        const art_y = try centered(y, block, art_block);
        const label_x = x + row.art_inline + row.gap;
        const label_y = try centered(y, block, label_block);
        staged[i] = .{
            .source = row.source,
            .art = .{ .x = x, .y = art_y, .w = row.art_inline, .h = art_block },
            .thumbnail = .{
                .x = try centered(x, row.art_inline, row.thumbnail_inline),
                .y = try centered(art_y, art_block, row.thumbnail_block),
                .w = row.thumbnail_inline,
                .h = row.thumbnail_block,
            },
            .label = .{ .x = label_x, .y = label_y, .w = label_inline, .h = label_block },
            .lines = .{
                .{ .x = label_x, .y = label_y, .w = label_inline, .h = bands[0] },
                .{ .x = label_x, .y = label_y + bands[0] + row.label_gap, .w = label_inline, .h = bands[1] },
            },
            .button = .{ .x = label_x + label_inline + row.gap, .y = try centered(y, block, row.action_block), .w = row.action_inline, .h = row.action_block },
        };
        y += block;
        if (i + 1 < rows.len) y += input.gap;
        if (y > limit) return guard;
    }
    const inner_block = y + input.margins.bottom;
    if (!positive(inner_block)) return guard;
    @memcpy(out, staged[0..rows.len]);
    return .{ .heading = heading, .inner_block = inner_block };
}

const fixture = Input{
    .inner = 2,
    .heading = 4,
    .list = 6,
    .live_epoch = 9,
    .measured_epoch = 9,
    .inner_inline = 590 * 64,
    .margins = .{ .top = 16 * 64, .right = 16 * 64, .bottom = 16 * 64, .left = 16 * 64 },
    .heading_max = 210 * 64,
    .heading_strut = 1760,
    .heading_after = 16 * 64,
    .gap = 16 * 64,
};
fn exampleRow(base: u16) Row {
    return .{
        .source = base,
        .art_source = base + 1,
        .label_source = base + 2,
        .button_source = base + 3,
        .art_inline = 144 * 64,
        .art_ratio_wide = 16,
        .art_ratio_tall = 9,
        .thumbnail_inline = 36 * 64,
        .thumbnail_block = 36 * 64,
        .label_max = 148 * 64,
        .label_struts = .{ 1200, 1144 },
        .label_gap = 2 * 64,
        .action_inline = 40 * 64,
        .action_block = 40 * 64,
        .gap = 12 * 64,
    };
}
test "fixed-aspect thumbnail with two no-wrap label lines and a separate action" {
    var out: [3]UsedRow = undefined;
    const result = try place(fixture, &.{ exampleRow(7), exampleRow(12), exampleRow(17) }, &out);
    try std.testing.expectEqual(@as(i32, 22432), result.inner_block);
    try std.testing.expectEqual(Rect{ .x = 4480, .y = 5248, .w = 2304, .h = 2304 }, out[0].thumbnail);
    try std.testing.expectEqual(Rect{ .x = 11008, .y = 5164, .w = 22400, .h = 2472 }, out[0].label);
    try std.testing.expectEqual(@as(i32, 97 * 64), out[1].art.y - out[0].art.y);
    try std.testing.expectEqual(@as(i32, 194 * 64), out[2].button.y - out[0].button.y);
}
test "refuse reflow, misordered DOM, and stale measurements without partial writes" {
    const sentinel: UsedRow = .{
        .source = 0,
        .art = undefined,
        .thumbnail = undefined,
        .label = undefined,
        .lines = undefined,
        .button = undefined,
    };
    var out = [_]UsedRow{ sentinel, sentinel };
    var bad = exampleRow(12);
    bad.label_max = 351 * 64;
    try std.testing.expectError(error.UnprovedListGeometry, place(fixture, &.{ exampleRow(7), bad }, &out));
    try std.testing.expectEqual(@as(u16, 0), out[0].source);
    try std.testing.expectError(error.UnprovedListGeometry, place(fixture, &.{ exampleRow(7), exampleRow(8) }, &out));
    var stale = fixture;
    stale.live_epoch += 1;
    try std.testing.expectError(error.StaleListMeasurement, place(stale, &.{ exampleRow(7), exampleRow(12) }, &out));
}
