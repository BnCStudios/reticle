//! How often the tracks of `repeat(auto-fill)` and `repeat(auto-fit)` appear.

const std = @import("std");
const block_tests = @import("block_tests.zig");
const layout = @import("root.zig");

const fallback = block_tests.makeFallback();

const Size = struct { w: f32, h: f32, cols: usize, rows: usize };

/// Lays out a grid in a box of 600 by 250 px, with tracks of 100 px by 50 px.
fn repeated(around: layout.LayoutStyle, given: layout.LayoutStyle, columns: []const u8) !Size {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tree: layout.LayoutTree = .init(a, 800, 600);
    const root = try tree.addNode(.document, .{});
    var outer = around;
    outer.width = .{ .px = 600 };
    const parent = try tree.addNode(.element, outer);
    var style = given;
    style.display = .grid;
    style.grid_template_columns_spec = columns;
    style.grid_template_rows_spec = "repeat(auto-fill, 50px)";
    const grid = try tree.addNode(.element, style);
    try tree.appendChild(parent, grid);
    try tree.appendChild(root, parent);
    try layout.layoutTree(&tree, fallback.measurer());
    const g = tree.nodes.items[grid].geom.border;
    const tracks = tree.used_tracks.get(grid).?;
    return .{ .w = g.w, .h = g.h, .cols = tracks.columns.len, .rows = tracks.rows.len };
}

const tall: layout.LayoutStyle = .{ .height = .{ .px = 250 } };

test "the largest size of a grid tells how often its tracks repeat" {
    const cases = [_]struct { layout.LayoutStyle, Size }{
        .{ .{ .max_width = .{ .px = 320 }, .max_height = .{ .px = 220 }, .float = .left }, .{ .w = 300, .h = 200, .cols = 3, .rows = 4 } },
        .{ .{ .max_width = .{ .pct = 50 }, .max_height = .{ .pct = 80 }, .width = .min_content }, .{ .w = 300, .h = 200, .cols = 3, .rows = 4 } },
        // Borders count.
        .{ .{ .max_width = .{ .px = 320 }, .max_height = .{ .px = 220 }, .float = .left, .box_sizing = .border_box, .border = .all(15) }, .{ .w = 230, .h = 180, .cols = 2, .rows = 3 } },
        // The least size is stronger.
        .{ .{ .max_width = .{ .px = 100 }, .min_width = .{ .px = 250 }, .max_height = .{ .px = 50 }, .min_height = .{ .px = 125 }, .float = .left }, .{ .w = 250, .h = 125, .cols = 2, .rows = 2 } },
        .{ .{ .max_width = .stretch, .float = .left, .margin = .{ .left = 100 } }, .{ .w = 500, .h = 50, .cols = 5, .rows = 1 } },
    };
    for (cases) |case| try std.testing.expectEqual(case[1], try repeated(tall, case[0], "repeat(auto-fill, 100px)"));
}

test "tracks repeat until they fill the least size of a grid" {
    const cases = [_]struct { layout.LayoutStyle, Size }{
        .{ .{ .min_width = .{ .px = 220 }, .min_height = .{ .px = 120 }, .float = .left }, .{ .w = 300, .h = 150, .cols = 3, .rows = 3 } },
        .{ .{ .min_width = .{ .pct = 50 }, .min_height = .{ .pct = 80 }, .float = .left }, .{ .w = 300, .h = 200, .cols = 3, .rows = 4 } },
        .{ .{ .min_width = .{ .px = 220 }, .column_gap = 20, .float = .left }, .{ .w = 220, .h = 50, .cols = 2, .rows = 1 } },
        .{ .{ .min_height = .{ .px = 160 }, .aspect_ratio = 1, .float = .left }, .{ .w = 200, .h = 200, .cols = 2, .rows = 4 } },
    };
    for (cases) |case| try std.testing.expectEqual(case[1], try repeated(tall, case[0], "repeat(auto-fill, 100px)"));
}

test "a repeated track counts with its largest size" {
    const grid: layout.LayoutStyle = .{ .width = .{ .px = 400 } };
    try std.testing.expectEqual(4, (try repeated(tall, grid, "repeat(auto-fill, minmax(50px, 100px))")).cols);
    try std.testing.expectEqual(4, (try repeated(tall, grid, "repeat(auto-fill, minmax(100px, 50px))")).cols);
    try std.testing.expectEqual(8, (try repeated(tall, grid, "repeat(auto-fill, minmax(50px, 1fr))")).cols);
}

test "a grid across the lines of its parent counts its tracks in the room there" {
    const turned: layout.LayoutStyle = .{ .writing = .{ .mode = .vertical_rl } };
    const grids = [_]layout.LayoutStyle{ .{ .max_width = .{ .pct = 50 } }, .{ .max_width = .stretch }, .{ .min_width = .stretch } };
    for (grids, [_]usize{ 3, 6, 6 }) |grid, count| {
        try std.testing.expectEqual(count, (try repeated(turned, grid, "repeat(auto-fill, 100px)")).cols);
    }
}
