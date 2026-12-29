//! The heights of the rows of a table.

const std = @import("std");
const box = @import("box.zig");
const style_mod = @import("style.zig");
const table_cells = @import("table_cells.zig");
const table_rows = @import("table_rows.zig");
const tree_mod = @import("tree.zig");

const Allocator = std.mem.Allocator;
const LayoutTree = tree_mod.LayoutTree;

/// The rows are at least as high as all cells need, with the baselines of a row at the same height,
/// and with the space between them as high as `least`. Adds to `added` what only `least` asks for.
pub fn ofRows(arena: Allocator, tree: *const LayoutTree, rows: *const table_rows.Rows, cells: []table_cells.Cell, between: f32, least: f32, added: *f32) Allocator.Error![]f32 {
    const heights = try arena.alloc(f32, rows.rows.len);
    if (heights.len == 0) return heights;
    @memset(heights, 0);
    shareBaselines(cells, heights);
    for (heights, rows.rows) |*h, *row| {
        h.* = 0;
        if (row.node_id != box.invalid_node) h.* = @max(0, tree.nodes.items[row.node_id].style.height.resolve(style_mod.indefinite) orelse 0);
    }
    for (cells) |*cell| {
        if (cell.row_span == 1) heights[cell.row] = @max(heights[cell.row], cell.natural_border_h);
    }
    const kinds = try kindsOf(arena, tree, rows, cells, heights);
    for (try table_cells.spanning(arena, cells, "row_span")) |i| {
        const cell = &cells[i];
        const spanned = heights[cell.row..][0..cell.row_span];
        var height = between * table_cells.gaps(spanned.len);
        var from = spanned.len;
        while (from > 0 and height < cell.natural_border_h) {
            from -= 1;
            height += spanned[from];
        }
        if (!tree.takeSpanSteps(spanned.len - from)) break;
        const missing = cell.natural_border_h - height;
        if (!(missing > 0) or !std.math.isFinite(missing)) continue;
        // Without a row that has any height, the last one has all of it.
        const is_empty = std.mem.allEqual(f32, spanned, 0);
        const first = if (is_empty) spanned.len - 1 else 0;
        share(spanned[first..], kinds[cell.row..][first..spanned.len], missing);
    }
    const all_least = least - between * table_cells.gaps(heights.len);
    if (all_least > 0) {
        for (heights) |h| added.* -= h;
        try stretch(arena, tree, rows, cells, heights, kinds, all_least);
        for (heights) |h| added.* += h;
    }
    return heights;
}

/// Moves the cells down that share a baseline with a lower one. Changes `lowest`.
fn shareBaselines(cells: []table_cells.Cell, lowest: []f32) void {
    for (cells) |*cell| if (cell.baseline) |own| {
        lowest[cell.row] = @max(lowest[cell.row], own);
    };
    for (cells) |*cell| if (cell.baseline) |own| {
        cell.shift = lowest[cell.row] - own;
        cell.natural_border_h = @max(cell.natural_border_h, cell.content_border_h + cell.shift);
    };
}

/// What decides on the height of a row, those that get more first.
const Kind = enum { content, nothing, length, share };

fn kindsOf(arena: Allocator, tree: *const LayoutTree, rows: *const table_rows.Rows, cells: []const table_cells.Cell, heights: []const f32) Allocator.Error![]Kind {
    const kinds = try arena.alloc(Kind, heights.len);
    for (kinds, heights) |*kind, h| kind.* = if (h > 0) .content else .nothing;
    for (rows.rows, kinds) |*row, *kind| {
        if (row.node_id != box.invalid_node) note(tree.nodes.items[row.node_id].style.height, kind);
    }
    for (cells) |*cell| {
        if (cell.row_span == 1) note(tree.nodes.items[cell.node_id].style.height, &kinds[cell.row]);
    }
    return kinds;
}

fn note(height: style_mod.Length, kind: *Kind) void {
    if (height.isRelative()) {
        kind.* = .share;
    } else if (kind.* != .share and height.resolve(style_mod.indefinite) != null) kind.* = .length;
}

/// Makes the rows higher until all of them have the height `target` (CSS Tables 3, 3.10.5).
fn stretch(arena: Allocator, tree: *const LayoutTree, rows: *const table_rows.Rows, cells: []const table_cells.Cell, heights: []f32, kinds: []const Kind, target: f32) Allocator.Error!void {
    var missing: f32 = target;
    for (heights) |h| missing -= h;
    if (!(missing > 0) or !std.math.isFinite(missing)) return;

    const wanted = try arena.alloc(f32, heights.len);
    @memset(wanted, 0);
    for (rows.rows, wanted) |*row, *w| {
        if (row.node_id != box.invalid_node) w.* = partOf(tree.nodes.items[row.node_id].style.height, target);
    }
    for (cells) |*cell| {
        if (cell.row_span == 1) wanted[cell.row] = @max(wanted[cell.row], partOf(tree.nodes.items[cell.node_id].style.height, target));
    }
    for (heights, wanted) |*h, w| {
        const more = @min(missing, w - h.*);
        if (more <= 0) continue;
        h.* += more;
        missing -= more;
    }
    if (!(missing > 0)) return;

    const has_body = rows.body_end > rows.body_start;
    const from = if (has_body) rows.body_start else 0;
    const to = if (has_body) rows.body_end else heights.len;
    share(heights[from..to], kinds[from..to], missing);
}

fn partOf(height: style_mod.Length, target: f32) f32 {
    return if (height.isRelative()) height.resolve(target) orelse 0 else 0;
}

/// Gives the rows of the first kind that there is `missing` more, by the height that they have.
fn share(heights: []f32, kinds: []const Kind, missing: f32) void {
    for (std.enums.values(Kind)) |chosen| {
        var sum: f32 = 0;
        var count: usize = 0;
        var last: usize = 0;
        for (heights, kinds, 0..) |h, kind, r| {
            if (kind != chosen) continue;
            sum += h;
            count += 1;
            last = r;
        }
        if (count == 0) continue;
        var rest = missing;
        for (heights, kinds) |*h, kind| {
            if (kind != chosen) continue;
            const more = style_mod.snap(if (sum > 0) missing * (h.* / sum) else missing / @as(f32, @floatFromInt(count)));
            h.* += more;
            rest -= more;
        }
        heights[last] += @max(0, rest);
        return;
    }
}
