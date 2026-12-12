//! Immutable document ownership and its current presentation aperture.
//! Owned storage stays with the caller, and all keys are local to that
//! frame revision. A visible slice or paint rank is never a source ID.
const std = @import("std");
const layout = @import("layout");

pub const Key = struct {
    slot: usize,
    source_node: u32,
    geometry_id: u32,
};
pub const Extent = struct {
    document_px: u32,
    exact_document_64: ?u32,
    visible_child_overflow_end_64: ?u32,
};

pub fn View(comptime T: type) type {
    return struct {
        const Self = @This();

        // Only initialized, uncropped rows of one immutable layout. These
        // slots index same-owner text, geometry and action sidecars.
        boxes: []const T,
        lines: []const layout.Line,
        extent: Extent,

        pub fn borrow(box_storage: []const T, line_storage: []const layout.Line, result: layout.Result) !Self {
            if (result.boxes_written > box_storage.len or result.lines_written > line_storage.len)
                return error.InconsistentLayout;
            return .{
                .boxes = box_storage[0..result.boxes_written],
                .lines = line_storage[0..result.lines_written],
                .extent = .{
                    .document_px = result.document_height,
                    .exact_document_64 = result.document_height_64,
                    .visible_child_overflow_end_64 = result.visible_child_overflow_end_64,
                },
            };
        }

        /// Source IDs intentionally need not be unique (generated boxes and
        /// fragments may share a source). The local slot distinguishes them
        /// without rewriting metadata or inventing a cross-frame identity.
        pub fn key(doc: Self, slot: usize) !Key {
            if (slot >= doc.boxes.len) return error.InconsistentLayout;
            const actual = &doc.boxes[slot];
            return .{ .slot = slot, .source_node = actual.source_node, .geometry_id = actual.geometry.id };
        }

        pub fn lineRange(doc: Self, slot: usize) ![]const layout.Line {
            if (slot >= doc.boxes.len) return error.InconsistentLayout;
            const box = &doc.boxes[slot].geometry;
            if (box.line_count == 0) return &.{};
            if (box.first_line > doc.lines.len or box.line_count > doc.lines.len - box.first_line)
                return error.InconsistentLayout;
            return doc.lines[box.first_line..][0..box.line_count];
        }

        pub fn presentation(doc: Self, options: layout.Options) Aperture {
            return .{ .document = doc, .width = options.width, .height = options.height, .scroll_y = options.scroll_y };
        }

        pub const Aperture = struct {
            document: Self,
            width: u32,
            height: u32,
            scroll_y: u32,

            /// Stable legacy layer ordering; a rectangle being clipped out
            /// does not remove its owner/paint event from this roster.
            /// Capacity is checked before touching the caller's scratch.
            pub fn paintOrder(view: Aperture, storage: []usize) ![]const usize {
                const boxes = view.document.boxes;
                if (storage.len < boxes.len) return error.PresentationOwnerCapacity;
                const order = storage[0..boxes.len];
                for (order, 0..) |*entry, i| entry.* = i;
                for (order, 0..) |index, i| {
                    var cursor = i;
                    while (cursor > 0 and boxes[order[cursor - 1]].paint_order > boxes[index].paint_order) : (cursor -= 1)
                        order[cursor] = order[cursor - 1];
                    order[cursor] = index;
                }
                return order;
            }

            /// The owner-account path must not turn the complete logical
            /// document length into quadratic insertion work. The slot tie
            /// makes this heap sort identical to the existing stable order.
            pub fn paintOrderOwned(view: Aperture, storage: []usize) ![]const usize {
                const boxes = view.document.boxes;
                if (storage.len < boxes.len) return error.PresentationOwnerCapacity;
                const order = storage[0..boxes.len];
                for (order, 0..) |*entry, i| entry.* = i;
                const compare = struct {
                    fn less(rows: []const T, left: usize, right: usize) bool {
                        const a = rows[left].paint_order;
                        const b = rows[right].paint_order;
                        return a < b or (a == b and left < right);
                    }
                };
                std.sort.heap(usize, order, boxes, compare.less);
                return order;
            }

            pub fn paintOrderWork(view: Aperture) !usize {
                const n = view.document.boxes.len;
                const levels = @bitSizeOf(usize) - @as(usize, @clz(n));
                return std.math.mul(usize, n, 8 * (levels + 1)) catch error.PresentationOwnerCapacity;
            }
        };
    };
}

test "extent and stable owner keys survive aperture setup and capacity refuses without touching scratch" {
    const Item = struct {
        source_node: u32,
        geometry: struct { id: u32, first_line: usize, line_count: usize },
        paint_order: i64,
    };
    const Rows = View(Item);
    const boxes: [4]Item = .{
        .{ .source_node = 4, .geometry = .{ .id = 22, .first_line = 0, .line_count = 1 }, .paint_order = 2 },
        .{ .source_node = 4, .geometry = .{ .id = 23, .first_line = 999, .line_count = 0 }, .paint_order = 2 },
        .{ .source_node = 2, .geometry = .{ .id = 17, .first_line = 0, .line_count = 1 }, .paint_order = -1 },
        undefined,
    };
    const lines: [2]layout.Line = .{
        .{ .node_id = 22, .byte_start = 0, .byte_end = 1, .rect = .{ .x = 1, .y = 2, .width = 8, .height = 12 } },
        undefined,
    };
    var result: layout.Result = .{
        .boxes_written = 3,
        .lines_written = 1,
        .document_height = 1760,
        .document_height_64 = 112603,
        .visible_child_overflow_end_64 = 123123,
    };
    const owners = try Rows.borrow(&boxes, &lines, result);
    const view = owners.presentation(.{ .width = 320, .height = 180, .scroll_y = 400 });
    try std.testing.expectEqual(Extent{ .document_px = 1760, .exact_document_64 = 112603, .visible_child_overflow_end_64 = 123123 }, view.document.extent);
    try std.testing.expectEqual(@as(u32, 400), view.scroll_y);
    try std.testing.expectEqual(Key{ .slot = 0, .source_node = 4, .geometry_id = 22 }, try owners.key(0));
    try std.testing.expectEqual(Key{ .slot = 1, .source_node = 4, .geometry_id = 23 }, try owners.key(1));
    try std.testing.expectEqualSlices(layout.Line, lines[0..1], try owners.lineRange(0));
    try std.testing.expectEqual(@as(usize, 0), (try owners.lineRange(1)).len);
    try std.testing.expectError(error.InconsistentLayout, owners.key(3));
    var scratch: [4]usize = @splat(99);
    try std.testing.expectError(error.PresentationOwnerCapacity, view.paintOrder(scratch[0..2]));
    try std.testing.expectEqual([4]usize{ 99, 99, 99, 99 }, scratch);
    try std.testing.expectEqualSlices(usize, &.{ 2, 0, 1 }, try view.paintOrder(&scratch));
    try std.testing.expectEqual(@as(usize, 99), scratch[3]);
    result.lines_written = lines.len + 1;
    try std.testing.expectError(error.InconsistentLayout, Rows.borrow(&boxes, &lines, result));
}
