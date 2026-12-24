const std = @import("std");
const box = @import("box.zig");

const LayoutError = box.LayoutError;

pub fn ensureGridRows(allocator: std.mem.Allocator, occupied: *std.ArrayList(bool), cols: usize, rows: usize) LayoutError!void {
    const needed = cols * rows;
    if (needed > box.max_grid_cells) return error.TooManyCells;
    if (occupied.items.len < needed) {
        const old = occupied.items.len;
        try occupied.resize(allocator, needed);
        @memset(occupied.items[old..needed], false);
    }
}

pub fn isFree(occupied: []const bool, cols: usize, row: usize, col: usize, r_span: usize, c_span: usize) bool {
    for (row..row + r_span) |r| {
        for (col..col + c_span) |c| {
            if (occupied[r * cols + c]) return false;
        }
    }
    return true;
}

pub fn markOccupied(occupied: []bool, cols: usize, row: usize, col: usize, r_span: usize, c_span: usize) void {
    for (row..row + r_span) |r| {
        for (col..col + c_span) |c| {
            occupied[r * cols + c] = true;
        }
    }
}
