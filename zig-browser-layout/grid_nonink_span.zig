//! Separate a real Grid contribution and area from effects that could cover
//! another item. Only the caller can bind a source-proved no-ink occupant.
//! The entire normal paintable lattice stays within the original host;
//! the neutral item's layout/scroll geometry is not clipped or erased.
const std = @import("std");
const grid = @import("grid_tracks.zig");

pub const Source = struct { owner: u32, cells: usize };

pub const Cell = struct {
    id: u32,
    area: grid.Rect,
    transparent_spanning_contributor: bool,
};

fn intersects(a: grid.Rect, b: grid.Rect) bool {
    return @as(u64, a.x) < @as(u64, b.x) + b.width and @as(u64, b.x) < @as(u64, a.x) + a.width and
        @as(u64, a.y) < @as(u64, b.y) + b.height and @as(u64, b.y) < @as(u64, a.y) + a.height;
}

/// This lane does not clip escaped ink, change paint order, or move
/// an item behind another. It recognizes only genuinely absent ink.
pub fn isContained(
    source: Source,
    host_id: u32,
    host_inline_64: u32,
    host_block_64: u32,
    extent: grid.Extent,
    cells: []const Cell,
) bool {
    if (host_id == 0 or source.owner != host_id or source.cells != cells.len or cells.len == 0 or cells.len > grid.max_items or
        host_inline_64 == 0 or host_block_64 == 0 or extent.height > host_block_64)
        return false;
    const u = grid.subpixels_per_px;
    var contributor_seen = false;
    for (cells, 0..) |cell, index| {
        if (cell.id == 0 or cell.id == host_id) return false;
        const area = cell.area;
        if (area.width == 0 or area.height == 0 or area.x % u != 0 or area.y % u != 0 or area.width % u != 0 or area.height % u != 0)
            return false;
        const end_x = @as(u64, area.x) + area.width;
        const end_y = @as(u64, area.y) + area.height;
        if (end_x > extent.width or end_y > extent.height) return false;
        if (cell.transparent_spanning_contributor) contributor_seen = true else if (end_x > host_inline_64) return false;
        for (cells[0..index]) |prior| {
            if (prior.id == cell.id or (!cell.transparent_spanning_contributor and !prior.transparent_spanning_contributor and intersects(prior.area, cell.area)))
                return false;
        }
    }
    return contributor_seen;
}

test "transparent spanning areas cannot conceal overflow or competing ink" {
    const u = grid.subpixels_per_px;
    const clip: grid.Extent = .{ .width = 200 * u, .height = 100 * u };
    const source: Source = .{ .owner = 1, .cells = 2 };
    var c = [_]Cell{
        .{ .id = 2, .area = .{ .x = 0, .y = 0, .width = 100 * u, .height = 100 * u }, .transparent_spanning_contributor = false },
        .{ .id = 3, .area = .{ .x = 0, .y = 0, .width = 200 * u, .height = 100 * u }, .transparent_spanning_contributor = true },
    };
    try std.testing.expect(isContained(source, 1, 100 * u, 100 * u, clip, &c));
    try std.testing.expect(!isContained(source, 1, 99 * u, 100 * u, clip, &c));
    try std.testing.expect(!isContained(source, 1, 100 * u, 99 * u, clip, &c));
    try std.testing.expect(!isContained(source, 9, 100 * u, 100 * u, clip, &c));
    c[1].transparent_spanning_contributor = false;
    try std.testing.expect(!isContained(source, 1, 100 * u, 100 * u, clip, &c));
}
