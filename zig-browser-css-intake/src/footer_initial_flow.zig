//! Layout-only projection of a fresh ordinary explicit-grid footer.
//! Unavailable replacements and actionable anchors are retained as
//! obligations. This does not confer permission to publish their paint/hits.
const std = @import("std");
const lay = @import("layout");
const g = lay.grid;
const hold = error.UnprovedFooterFlow;

pub const Replaced = struct {
    source: u16,
    css_inline64: u32,
    preferred_inline: u16,
    preferred_block: u16,
    failed_or_unavailable: bool,
    authored_auto_block: bool,
    explicit_empty_alt: bool,
};
pub const Size = struct { inline64: u32, block64: u32 };

pub fn unresolvedReplacedGeometry(m: Replaced, available64: u32) !Size {
    if (m.source == 0 or m.css_inline64 == 0 or m.css_inline64 > 4096 * 64 or
        m.preferred_inline == 0 or m.preferred_block == 0 or available64 == 0 or
        !m.failed_or_unavailable or !m.authored_auto_block or !m.explicit_empty_alt) return hold;
    const used = @min(m.css_inline64, available64);
    // The unloaded size uses the HTML width:height hint, not a guessed
    // natural ratio and not the size of the later failure ink.
    const block = @as(u64, used) * m.preferred_block / m.preferred_inline;
    if (block == 0 or block > 4096 * 64) return hold;
    return .{ .inline64 = used, .block64 = @intCast(block) };
}

pub const Support = struct {
    // Relative to the column's border edge and validated from computed
    // layout/ink sources. Signed bleed is never replaced by zero.
    top64: i32,
    bottom64: i32,
};
pub const Column = struct {
    source: u16,
    parent: u16,
    before64: u32,
    natural_block64: u32,
    inline_support64: u32,
    support: Support,
    action_count: u8,
};
pub const Input = struct {
    grid_source: u16,
    layout_epoch: u32,
    material_epoch: u32,
    grid_inline64: u32,
    column_gap64: u32,
    padding_top64: u32,
    padding_bottom64: u32,
    tracks: []const g.Track,
    columns: []const Column,
};
pub const Used = struct {
    columns: [8]g.Slice,
    count: u8,
    row_block64: u32,
    block64: u32,
    support: Support,
    action_count: u16,
};

pub fn place(s: Input) !Used {
    if (s.grid_source == 0 or s.layout_epoch == 0 or s.layout_epoch != s.material_epoch or
        s.tracks.len < 2 or s.tracks.len > 8 or s.tracks.len != s.columns.len or s.column_gap64 > 128 * 64 or
        s.padding_top64 > 128 * 64 or s.padding_bottom64 > 128 * 64 or s.grid_inline64 > 4096 * 64)
        return hold;
    for (s.tracks) |t| if (t != .flex or t.flex.factor != g.scale or t.flex.minimum_is_auto or
        t.flex.minimum != .px_64 or t.flex.minimum.px_64 != 0) return hold;
    var out: Used = .{
        .columns = undefined,
        .count = @intCast(s.columns.len),
        .row_block64 = 0,
        .block64 = 0,
        .support = .{ .top64 = 0, .bottom64 = 0 },
        .action_count = 0,
    };
    _ = try g.sizeTracks(.{ .tracks = s.tracks, .available = s.grid_inline64, .gap = .{ .px_64 = s.column_gap64 }, .pinned_equal_flex_rounding = true }, out.columns[0..out.count]);
    var prev = s.grid_source;
    for (s.columns, out.columns[0..out.count]) |column, track| {
        if (column.source <= prev or column.parent != s.grid_source or column.before64 > 128 * 64 or
            column.natural_block64 == 0 or column.natural_block64 > 4096 * 64 or
            column.inline_support64 == 0 or column.inline_support64 > track.size or
            column.support.top64 < -128 * 64 or column.support.bottom64 < column.support.top64 or
            column.support.bottom64 > 4224 * 64) return hold;
        out.row_block64 = @max(out.row_block64, column.before64 + column.natural_block64);
        const offset: i32 = @intCast(s.padding_top64 + column.before64);
        out.support.top64 = @min(out.support.top64, offset + column.support.top64);
        out.support.bottom64 = @max(out.support.bottom64, offset + column.support.bottom64);
        out.action_count += column.action_count;
        prev = column.source;
    }
    out.block64 = out.row_block64 + s.padding_top64 + s.padding_bottom64;
    out.support.bottom64 = @max(out.support.bottom64, @as(i32, @intCast(out.block64)));
    return out;
}

pub fn placeResponsive(grid_source: u16, cells: g.Placement, tracks: []const g.Slice, source: []const Column, row_gap: u32, pad_top: u32, pad_bottom: u32) !Used {
    if (grid_source == 0 or source.len == 0 or source.len > 8 or cells.rows == 0 or cells.rows > 8 or
        cells.columns != tracks.len or row_gap > 128 * 64 or pad_top > 128 * 64 or pad_bottom > 128 * 64) return hold;
    var out: Used = .{ .columns = undefined, .count = @intCast(source.len), .row_block64 = 0, .block64 = 0, .support = .{ .top64 = 0, .bottom64 = 0 }, .action_count = 0 };
    var heights: [8]u32 = @splat(0);
    var offsets: [8]u32 = @splat(0);
    var previous = grid_source;
    for (source, cells.cells[0..source.len], out.columns[0..source.len]) |c, cell, *target| {
        if (c.source <= previous or c.parent != grid_source or cell.column >= tracks.len or cell.row >= cells.rows or
            c.before64 > 128 * 64 or c.natural_block64 == 0 or c.natural_block64 > 4096 * 64 or
            c.inline_support64 == 0 or c.inline_support64 > tracks[cell.column].size or c.support.top64 < -128 * 64 or
            c.support.bottom64 < c.support.top64 or c.support.bottom64 > 4224 * 64) return hold;
        target.* = tracks[cell.column];
        heights[cell.row] = @max(heights[cell.row], c.before64 + c.natural_block64);
        previous = c.source;
        out.action_count += c.action_count;
    }
    for (heights[0..cells.rows], offsets[0..cells.rows], 0..) |height, *at, i| {
        if (height == 0) return hold;
        if (i != 0) out.row_block64 += row_gap;
        at.* = out.row_block64;
        out.row_block64 += height;
    }
    out.block64 = pad_top + out.row_block64 + pad_bottom;
    for (source, cells.cells[0..source.len]) |c, cell| {
        const at: i32 = @intCast(pad_top + offsets[cell.row] + c.before64);
        out.support.top64 = @min(out.support.top64, at + c.support.top64);
        out.support.bottom64 = @max(out.support.bottom64, at + c.support.bottom64);
    }
    out.support.bottom64 = @max(out.support.bottom64, @as(i32, @intCast(out.block64)));
    return out;
}

pub fn provesNoInitialAperture(s: Used, document_top64: i64, aperture_bottom64: i64, scroll64: i64, fresh: bool) bool {
    if (!fresh or scroll64 != 0 or aperture_bottom64 <= 0 or document_top64 < 0 or document_top64 > 32768 * 64) return false;
    return document_top64 + s.support.top64 >= aperture_bottom64;
}

test "ordinary track fractions and failed image intrinsic hint remain separate from ink and hit permission" {
    const src: Replaced = .{ .source = 12, .css_inline64 = 160 * 64, .preferred_inline = 455, .preferred_block = 137, .failed_or_unavailable = true, .authored_auto_block = true, .explicit_empty_alt = true };
    const inferred = try unresolvedReplacedGeometry(src, 12697);
    try std.testing.expectEqual(Size{ .inline64 = 10240, .block64 = 3083 }, inferred);
    try std.testing.expectEqual(Size{ .inline64 = 8000, .block64 = 2408 }, try unresolvedReplacedGeometry(src, 8000));
    const tr: g.Track = .{ .flex = .{ .factor = g.scale, .minimum = .{ .px_64 = 0 } } };
    const track: [5]g.Track = @splat(tr);
    var col: [5]Column = undefined;
    for (&col, 0..) |*c, n| c.* = .{ .source = @intCast(10 + n), .parent = 9, .before64 = if (n == 0) 896 else 0, .natural_block64 = if (n == 4) 16928 else 15552, .inline_support64 = 10240, .support = .{ .top64 = 0, .bottom64 = 16928 }, .action_count = 1 };
    var input: Input = .{ .grid_source = 9, .layout_epoch = 1, .material_epoch = 1, .grid_inline64 = 1184 * 64, .column_gap64 = 48 * 64, .padding_top64 = 0, .padding_bottom64 = 56 * 64, .tracks = &track, .columns = &col };
    const r = try place(input);
    try std.testing.expectEqual(@as(u32, 16928), r.row_block64);
    try std.testing.expectEqual(@as(u32, 20512), r.block64);
    const widths = [5]u32{ 12697, 12698, 12697, 12698, 12697 };
    for (r.columns[0..5], widths) |actual, expected| try std.testing.expectEqual(expected, actual.size);
    try std.testing.expectEqual(@as(u16, 5), r.action_count);
    try std.testing.expect(provesNoInitialAperture(r, 801 * 64, 800 * 64, 0, true));
    try std.testing.expect(!provesNoInitialAperture(r, 801 * 64, 800 * 64, 64, true));
    try std.testing.expect(!provesNoInitialAperture(r, 801 * 64, 800 * 64, 0, false));
    col[0].support.top64 = -16 * 64;
    const extended = try place(input);
    try std.testing.expect(!provesNoInitialAperture(extended, 801 * 64, 800 * 64, 0, true));
    input.material_epoch += 1;
    try std.testing.expectError(hold, place(input));
}
