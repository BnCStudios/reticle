const std = @import("std");
const block_tests = @import("block_tests.zig");
const layout = @import("root.zig");

const makeFallback = block_tests.makeFallback;

test "cycle prevention, invalid track specs, and OOM sweep leave zero leaks" {
    const base = std.testing.allocator;
    const fb = makeFallback();

    try std.testing.expectError(error.InvalidTrackSpec, layout.parseTrackList(base, "repeat(0, 1fr)"));
    try std.testing.expectError(error.InvalidTrackSpec, layout.parseTrackList(base, "10em"));

    var cycle_tree = layout.LayoutTree.init(base, 400, 300);
    defer cycle_tree.deinit();
    const a = try cycle_tree.addNode(.document, .{});
    const b = try cycle_tree.addNode(.element, .{});
    try cycle_tree.appendChild(a, b);
    try std.testing.expectError(error.InvalidNode, cycle_tree.appendChild(b, a));
    try std.testing.expectError(error.InvalidNode, cycle_tree.appendChild(a, a));

    // FailingAllocator sweep across layout + DisplayList emission.
    var fail_idx: usize = 0;
    while (fail_idx < 48) : (fail_idx += 1) {
        var failing = std.testing.FailingAllocator.init(base, .{ .fail_index = fail_idx });
        const alloc = failing.allocator();
        var t = layout.LayoutTree.init(alloc, 400, 300);
        defer t.deinit();

        const r = t.addNode(.document, .{ .display = .flex, .column_gap = 8 }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const c1 = t.addNode(.element, .{ .flex_grow = 1, .height = .{ .px = 30 } }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.appendChild(r, c1) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        layout.layoutTree(&t, fb.measurer()) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        var dl = layout.DisplayList.init(alloc);
        defer dl.deinit();
        layout.buildDisplayList(&t, &dl) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        break;
    }
    try std.testing.expect(fail_idx < 48);
}

test "OOM sweep across sticky, overflow-x/y, aspect-ratio, flex, and grid leaves zero leaks" {
    const base = std.testing.allocator;
    const fb = makeFallback();
    const col_tracks = try layout.parseTrackList(base, "80px 1fr");
    defer base.free(col_tracks);
    const row_tracks = try layout.parseTrackList(base, "auto 1fr");
    defer base.free(row_tracks);

    var fail_idx: usize = 0;
    while (fail_idx < 128) : (fail_idx += 1) {
        var failing = std.testing.FailingAllocator.init(base, .{ .fail_index = fail_idx });
        const alloc = failing.allocator();

        var t = layout.LayoutTree.init(alloc, 400, 300);
        defer t.deinit();

        const doc = t.addNode(.document, .{}) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const scroller = t.addNode(.element, .{
            .width = .{ .px = 300 },
            .height = .{ .px = 120 },
            .overflow_x = .hidden,
            .overflow_y = .scroll,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const sticky = t.addNode(.element, .{
            .position = .sticky,
            .top = .{ .px = 5 },
            .width = .{ .px = 200 },
            .aspect_ratio = 4.0,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const flex_box = t.addNode(.element, .{
            .display = .flex,
            .width = .{ .px = 280 },
            .height = .{ .px = 80 },
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const flex_item = t.addNode(.element, .{
            .flex_basis = .{ .pct = 50 },
            .height = .{ .px = 30 },
            .align_self = .center,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const grid_box = t.addNode(.element, .{
            .display = .grid,
            .width = .{ .px = 280 },
            .height = .{ .px = 140 },
            .grid_template_columns = col_tracks,
            .grid_template_rows = row_tracks,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        const grid_item = t.addNode(.element, .{
            .grid_row_start = 1,
            .grid_row_span = 2,
            .grid_column_start = 1,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };

        t.appendChild(doc, scroller) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.appendChild(scroller, sticky) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.appendChild(scroller, flex_box) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.appendChild(flex_box, flex_item) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.appendChild(scroller, grid_box) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.appendChild(grid_box, grid_item) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };

        layout.layoutTree(&t, fb.measurer()) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        _ = layout.scrollBy(&t, scroller, 0, 40);
        _ = layout.hitTest(&t, 20, 20);

        var dl = layout.DisplayList.init(alloc);
        defer dl.deinit();
        layout.buildDisplayList(&t, &dl) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        break;
    }
    try std.testing.expect(fail_idx < 128);
}

test "hardening: checkAllAllocationFailures OOM coverage for flex freeze and grid fr/pct paths" {
    const Run = struct {
        fn run(allocator: std.mem.Allocator) !void {
            const fb = makeFallback();
            const cols = try layout.parseTrackList(allocator, "100px 1fr");
            defer allocator.free(cols);
            const rows = try layout.parseTrackList(allocator, "1fr 1fr");
            defer allocator.free(rows);

            var tree = layout.LayoutTree.init(allocator, 400, 300);
            defer tree.deinit();

            const doc = try tree.addNode(.document, .{});
            const flex_row = try tree.addNode(.element, .{
                .display = .flex,
                .width = .{ .px = 300 },
                .height = .{ .px = 40 },
            });
            const f1 = try tree.addNode(.element, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 }, .max_width = .{ .px = 80 } });
            const f2 = try tree.addNode(.element, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 } });
            try tree.appendChild(doc, flex_row);
            try tree.appendChild(flex_row, f1);
            try tree.appendChild(flex_row, f2);

            const grid = try tree.addNode(.element, .{
                .display = .grid,
                .width = .{ .px = 300 },
                .height = .{ .px = 200 },
                .grid_template_columns = cols,
                .grid_template_rows = rows,
            });
            const g1 = try tree.addNode(.element, .{ .height = .{ .px = 120 } });
            const g2 = try tree.addNode(.element, .{ .height = .{ .pct = 50 } });
            try tree.appendChild(doc, grid);
            try tree.appendChild(grid, g1);
            try tree.appendChild(grid, g2);

            try layout.layoutTree(&tree, fb.measurer());

            var dl = layout.DisplayList.init(allocator);
            defer dl.deinit();
            try layout.buildDisplayList(&tree, &dl);
        }
    };

    try std.testing.checkAllAllocationFailures(std.testing.allocator, Run.run, .{});
}

test "every number of a style may be without sense" {
    const Style = layout.LayoutStyle;
    const numbers = [_]f32{ 2e9, -2e9, 3e38, -3e38, 1e-40, std.math.inf(f32), -std.math.inf(f32), std.math.nan(f32) };
    const displays = [_]layout.Display{ .block, .flex, .grid, .inline_block, .table };
    inline for (@typeInfo(Style).@"struct".field_names) |name| {
        const T = @FieldType(Style, name);
        if (T != f32 and T != ?f32 and T != layout.Length) continue;
        for (numbers) |number| for (displays) |display| {
            errdefer std.debug.print("{s} = {d} in {t}\n", .{ name, number, display });
            const value: T = if (T == layout.Length) .{ .px = number } else number;
            var tree: layout.LayoutTree = .init(std.testing.allocator, 400, 300);
            defer tree.deinit();
            var outer: Style = .{ .display = display };
            @field(outer, name) = value;
            var inner: Style = .{};
            @field(inner, name) = value;
            const root = try tree.addNode(.document, .{});
            const box = try tree.addNode(.element, outer);
            try tree.appendChild(root, box);
            for (0..2) |_| {
                const child = try tree.addNode(.element, inner);
                try tree.appendChild(box, child);
                try tree.appendChild(child, try tree.addText("ab cd", inner));
            }
            try layout.layoutTree(&tree, makeFallback().measurer());
            var list: layout.DisplayList = .init(std.testing.allocator);
            defer list.deinit();
            try layout.buildDisplayList(&tree, &list);
        };
    }
}

test "boxes deeper than layout goes have no size and do not fail the others" {
    const fb = makeFallback();
    for ([_]layout.Display{ .block, .flex, .grid }) |display| {
        var tree = layout.LayoutTree.init(std.testing.allocator, 400, 300);
        defer tree.deinit();
        const root = try tree.addNode(.document, .{});
        var parent = root;
        for (0..layout.box.max_depth + 20) |_| {
            const child = try tree.addNode(.element, .{ .display = display });
            try tree.appendChild(parent, child);
            parent = child;
        }
        const deepest = try tree.addNode(.element, .{ .height = .{ .px = 9 } });
        try tree.appendChild(parent, deepest);
        const next = try tree.addNode(.element, .{ .height = .{ .px = 5 } });
        try tree.appendChild(root, next);
        try layout.layoutTree(&tree, fb.measurer());
        try std.testing.expectEqual(0, tree.nodes.items[deepest].geom.border.h);
        const b = tree.nodes.items[next].geom.border;
        try std.testing.expectEqual([4]f32{ 0, 0, 400, 5 }, [4]f32{ b.x, b.y, b.w, b.h });
    }
}
