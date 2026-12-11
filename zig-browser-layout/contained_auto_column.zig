//! The immediate contain:content owner is a real auto-height flex column.
//! Use the existing native solver; no inner roster/layout or ink is guessed.
const std = @import("std");
const flex = @import("flex_advanced.zig");
const boundary = @import("contained_flex_boundary.zig");
const hold = error.UnprovedContainedAutoColumn;
pub const Row = struct {
    owner: u32,
    parent: u32,
    parent_available_inline_64: u32,
    /// Scoped CSS: definite full parent width in an independently sized,
    /// ordinary auto-height column; no cyclic shrink-to-fit or size containment.
    definite_parent_inline: bool,
    ordinary_auto_height: bool,
    host_border: boundary.Borders,
};
pub const MeasuredDirect = struct {
    source: u32,
    parent: u32,
    /// Supplied only by a complete owner-proved native descendant layout,
    /// not from an expected screenshot/P pixels or synthetic blank block.
    exact_auto_block_64: u32,
    resolved_inline_64: u32,
    margin_top_64: u32,
    margin_bottom_64: u32,
    ordinary_full_content_inline: bool,
};
pub const Answer = struct { source: u32, child_source: u32, outer_inline_64: u32, outer_block_64: u32, child_y_64: u32, child_block_64: u32 };

pub fn measure(row: Row, child: MeasuredDirect) !Answer {
    if (row.parent == 0 or row.parent >= row.owner or child.parent != row.owner or child.source <= row.owner or
        !row.definite_parent_inline or !row.ordinary_auto_height or !child.ordinary_full_content_inline or
        row.parent_available_inline_64 == 0 or row.parent_available_inline_64 > 262144 or child.exact_auto_block_64 == 0 or
        child.exact_auto_block_64 > 1048576 or child.margin_top_64 > 65536 or child.margin_bottom_64 > 65536) return hold;
    const edge_inline = @as(u32, row.host_border.left) + row.host_border.right;
    if (row.parent_available_inline_64 <= edge_inline or child.resolved_inline_64 != row.parent_available_inline_64 - edge_inline) return hold;
    const child_item: flex.Item = .{ .base = child.exact_auto_block_64, .inner_base = child.exact_auto_block_64, .min_main = child.exact_auto_block_64, .max_main = child.exact_auto_block_64, .cross = child.resolved_inline_64, .cross_auto = false, .grow = 1, .shrink = 1, .order = 0, .main_before = child.margin_top_64, .main_after = child.margin_bottom_64, .cross_before = 0, .cross_after = 0, .alignment_override = null };
    var slots: [1]flex.Slot = undefined;
    const measured = try flex.place(&.{child_item}, .{ .main = null, .cross = child.resolved_inline_64 }, &slots);
    const slot = slots[0];
    if (slot.cross != 0 or slot.cross_size != child.resolved_inline_64 or
        slot.main != child.margin_top_64 or slot.main_size != child.exact_auto_block_64 or
        measured.main != child.margin_top_64 + child.exact_auto_block_64 + child.margin_bottom_64 or
        measured.cross != child.resolved_inline_64) return hold;
    return .{ .source = row.owner, .child_source = child.source, .outer_inline_64 = row.parent_available_inline_64, .outer_block_64 = measured.main + row.host_border.top + row.host_border.bottom, .child_y_64 = slot.main + row.host_border.top, .child_block_64 = slot.main_size };
}

test "DOM202 native flex counts one real supplied intrinsic child plus noncollapsing vertical margins" {
    const Fixture = struct { width: u32, child_height: u32, margin: u32, outer: u32 };
    for ([_]Fixture{
        .{ .width = 768, .child_height = 54208, .margin = 80 * 64, .outer = 64512 },
        .{ .width = 1024, .child_height = 49958, .margin = 128 * 64, .outer = 66406 },
        .{ .width = 1280, .child_height = 49958, .margin = 128 * 64, .outer = 66406 },
        .{ .width = 1918, .child_height = 49958, .margin = 128 * 64, .outer = 66406 },
    }) |f| {
        const row: Row = .{ .owner = 203, .parent = 184, .parent_available_inline_64 = f.width * 64, .definite_parent_inline = true, .ordinary_auto_height = true, .host_border = .{ .top = 64, .bottom = 0, .left = 0, .right = 0 } };
        var child: MeasuredDirect = .{ .source = 204, .parent = 203, .exact_auto_block_64 = f.child_height, .resolved_inline_64 = f.width * 64, .margin_top_64 = f.margin, .margin_bottom_64 = f.margin, .ordinary_full_content_inline = true };
        const actual = try measure(row, child);
        try std.testing.expectEqual(f.outer, actual.outer_block_64);
        try std.testing.expectEqual(f.margin + 64, actual.child_y_64);
        try std.testing.expectEqual(f.child_height, actual.child_block_64);
        child.parent = 184;
        try std.testing.expectError(hold, measure(row, child));
        child.parent = 203;
        child.exact_auto_block_64 = 0;
        try std.testing.expectError(hold, measure(row, child));
    }
}
