const std = @import("std");
const layout = @import("layout");

/// Transaction-owned, count-sized native geometry. This is not a material
/// cache: it cannot prove paint order, hit ownership, or completion of a
/// source subtree that did not participate in the final layout.
pub const Store = struct {
    allocator: std.mem.Allocator,
    boxes: []layout.Box,
    index: []Entry,
    sealed: bool = false,

    pub const Error = error{ GeometryBudget, IncompleteGeometry, UnsupportedGeometryOwnership };
    pub const Budget = struct { owner_bytes: usize, index_work: usize };
    pub const Entry = struct {
        // Zero is never a source: keep its legacy slot but deny source lookup.
        source: u32,
        slot: u32,

        fn lessThan(_: void, a: Entry, b: Entry) bool {
            return a.source < b.source or (a.source == b.source and a.slot < b.slot);
        }
    };
    pub const Key = struct { source: u32, slot: u32, geometry_id: u32 };
    pub const bytes_per_owner = @sizeOf(layout.Box) + @sizeOf(Entry);
    // Retain the currently registered layout owner's admission ceiling. The
    // store itself accepts any count justified by the caller's explicit lease.
    pub const ordinary_budget: Budget = .{
        .owner_bytes = layout.max_blocks * bytes_per_owner,
        .index_work = 8 * layout.max_blocks * (@bitSizeOf(usize) - @as(usize, @clz(@as(usize, layout.max_blocks))) + 1),
    };

    pub fn init(a: std.mem.Allocator, count: usize, budget: Budget) (std.mem.Allocator.Error || Error)!Store {
        if (count > std.math.maxInt(u32)) return error.GeometryBudget;
        const bytes = std.math.mul(usize, count, bytes_per_owner) catch return error.GeometryBudget;
        // Conservative heap-sort comparisons ("two children and parent" per
        // level), plus one classification and one index write per record.
        const levels: usize = @bitSizeOf(usize) - @as(usize, @clz(count));
        const work = std.math.mul(usize, count, 8 * (levels + 1)) catch return error.GeometryBudget;
        if (bytes > budget.owner_bytes or work > budget.index_work) return error.GeometryBudget;
        const boxes = try a.alloc(layout.Box, count);
        errdefer a.free(boxes);
        return .{ .allocator = a, .boxes = boxes, .index = try a.alloc(Entry, count) };
    }

    pub fn deinit(self: *Store) void {
        self.allocator.free(self.index);
        self.allocator.free(self.boxes);
        self.* = undefined;
    }

    /// Receives the existing registered layout engine's positional writes.
    /// Caller must discard all mutable aliases at the ownership transition.
    pub fn draft(self: *Store) []layout.Box {
        std.debug.assert(!self.sealed);
        return self.boxes;
    }

    /// Only call at the end of layout and post-layout placement/clipping.
    /// classifier returns an actual authored one-based ID, or zero for a
    /// generated/anonymous/non-source legacy box. No index of DOM bounds
    /// alone can recover a generated box's semantic owner.
    pub noinline fn seal(
        self: *Store,
        result: layout.Result,
        owners: anytype,
        comptime classifier: fn (@TypeOf(owners), usize, *const layout.Box) u32,
    ) Error!View {
        if (self.sealed or result.boxes_written != self.boxes.len) return error.IncompleteGeometry;
        for (self.boxes, self.index, 0..) |*box, *entry, slot| {
            entry.* = .{ .source = classifier(owners, slot, box), .slot = @intCast(slot) };
        }
        std.sort.heap(Entry, self.index, {}, Entry.lessThan);
        self.sealed = true;
        return .{ .boxes = self.boxes, .by_source = self.index };
    }

    pub const View = struct {
        boxes: []const layout.Box,
        by_source: []const Entry,

        /// Same initialized boxes, same positional slots, no copy or reorder.
        pub fn legacy(self: View) []const layout.Box {
            return self.boxes;
        }

        fn bound(self: View, source: u32, upper: bool) usize {
            var first: usize = 0;
            var end = self.by_source.len;
            while (first < end) {
                const mid = first + (end - first) / 2;
                const at = self.by_source[mid].source;
                if (at < source or (upper and at == source)) first = mid + 1 else end = mid;
            }
            return first;
        }

        pub fn authored(self: View, source: u32) Error![]const Entry {
            if (source == 0) return error.UnsupportedGeometryOwnership;
            return self.by_source[self.bound(source, false)..self.bound(source, true)];
        }

        pub fn lookup(self: View, key: Key) Error!*const layout.Box {
            const candidates = try self.authored(key.source);
            var first: usize = 0;
            var end = candidates.len;
            while (first < end) {
                const mid = first + (end - first) / 2;
                if (candidates[mid].slot < key.slot) first = mid + 1 else end = mid;
            }
            if (first == candidates.len or candidates[first].slot != key.slot)
                return error.UnsupportedGeometryOwnership;
            const box = &self.boxes[key.slot];
            if (box.id != key.geometry_id) return error.UnsupportedGeometryOwnership;
            return box;
        }
    };
};

fn sourceAt(ids: []const u32, slot: usize, _: *const layout.Box) u32 {
    return ids[slot];
}

test "authored geometry keys never alias generated or duplicate source slots" {
    var store = try Store.init(std.testing.allocator, 4, Store.ordinary_budget);
    defer store.deinit();
    const ids = [_]u32{ 9, 0, 2, 9 };
    const draft = store.draft();
    for (draft, 0..) |*box, i| {
        box.* = .{
            .id = @intCast(20 + i),
            .rect = .{ .x = 1, .y = @intCast(i), .width = 40, .height = 19 },
            .visible = null,
            .first_line = i,
            .line_count = 0,
            .actionable = false,
        };
    }
    var result: layout.Result = .{ .boxes_written = 3, .lines_written = 0, .document_height = 22 };
    try std.testing.expectError(error.IncompleteGeometry, store.seal(result, @as([]const u32, &ids), sourceAt));
    result.boxes_written = 4;
    const view = try store.seal(result, @as([]const u32, &ids), sourceAt);
    try std.testing.expect(draft.ptr == view.legacy().ptr);
    const nine = try view.authored(9);
    try std.testing.expectEqual(@as(usize, 2), nine.len);
    try std.testing.expectEqual(@as(u32, 0), nine[0].slot);
    try std.testing.expectEqual(@as(u32, 3), nine[1].slot);
    const last = try view.lookup(.{ .source = 9, .slot = 3, .geometry_id = 23 });
    try std.testing.expectEqual(@as(u32, 3), last.rect.y);
    try std.testing.expectEqual(@as(usize, 0), (try view.authored(8)).len);
    try std.testing.expectError(error.UnsupportedGeometryOwnership, view.authored(0));
    try std.testing.expectError(error.UnsupportedGeometryOwnership, view.lookup(.{ .source = 9, .slot = 1, .geometry_id = 21 }));
    try std.testing.expectError(error.UnsupportedGeometryOwnership, view.lookup(.{ .source = 9, .slot = 3, .geometry_id = 20 }));
    try std.testing.expectError(error.IncompleteGeometry, store.seal(result, @as([]const u32, &ids), sourceAt));
}

test "geometry lease rejects capacity before allocation and unwinds a failed index allocation" {
    const cap = Store.ordinary_budget;
    try std.testing.expectError(error.GeometryBudget, Store.init(std.testing.allocator, 1, .{
        .owner_bytes = Store.bytes_per_owner - 1,
        .index_work = cap.index_work,
    }));
    try std.testing.expectError(error.GeometryBudget, Store.init(std.testing.allocator, 1, .{
        .owner_bytes = Store.bytes_per_owner,
        .index_work = 15,
    }));
    var limited: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 1 });
    try std.testing.expectError(error.OutOfMemory, Store.init(limited.allocator(), 1, cap));
    try std.testing.expectEqual(limited.allocated_bytes, limited.freed_bytes);
}

test "registered layout output and line references survive the ordinary geometry adapter" {
    const ids = [_]u32{ 8, 17, 31 };
    const blocks = [_]layout.Block{
        .{ .id = 8, .text = "one", .kind = .control },
        .{ .id = 17, .text = "middle words" },
        .{ .id = 31, .text = "last", .kind = .control },
    };
    const options: layout.Options = .{ .width = 100, .height = 40, .scroll_y = 8 };
    var baseline: [blocks.len]layout.Box = undefined;
    var baseline_lines: [16]layout.Line = undefined;
    const expected = try layout.layout(&blocks, options, &baseline, &baseline_lines);

    var store = try Store.init(std.testing.allocator, blocks.len, Store.ordinary_budget);
    defer store.deinit();
    var current_lines: [baseline_lines.len]layout.Line = undefined;
    const actual = try layout.layout(&blocks, options, store.draft(), &current_lines);
    const view = try store.seal(actual, @as([]const u32, &ids), sourceAt);
    try std.testing.expectEqualDeep(expected, actual);
    try std.testing.expectEqualDeep(baseline[0..expected.boxes_written], view.legacy());
    try std.testing.expectEqualDeep(baseline_lines[0..expected.lines_written], current_lines[0..actual.lines_written]);
    for (ids, 0..) |source, slot| {
        const box = try view.lookup(.{ .source = source, .slot = @intCast(slot), .geometry_id = source });
        try std.testing.expect(box == &view.legacy()[slot]);
        try std.testing.expectEqualDeep(baseline[slot], box.*);
        if (box.line_count != 0) try std.testing.expectEqual(source, current_lines[box.first_line].node_id);
    }
}
