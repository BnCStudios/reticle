//! Binds one qualified ordinary clip host to its sole opaque block leaf.
//! Layout has already run as normal flow. Clip used paint and the measured
//! visible overflow, never either border box, sibling positions or actions.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");
const aperture = @import("passive_clip_aperture.zig");
const refused = error.UnsupportedPassiveClipScene;

pub const Binding = struct {
    host_slot: usize,
    leaf_slot: usize,
    host_source: u32,
    leaf_source: u32,
    value: cascade.PassiveClipMargin,

    /// Final coordinates include the actual body margins and padding. The
    /// pre-clip overflow witness is in the earlier body-content coordinate
    /// space. Require it to be this specific leaf before replacing it.
    pub fn close(self: Binding, placed: []layout.Box, measured: []const layout.Block, opt: layout.Options, raw_overflow_end_64: ?u32, body_shift_y: u32) !?u32 {
        if (opt.scroll_y != 0 or self.host_slot >= self.leaf_slot or self.leaf_slot >= placed.len or
            self.leaf_slot >= measured.len or measured[self.leaf_slot].flow_parent != self.host_slot or
            self.host_source == self.leaf_source) return refused;
        const host = placed[self.host_slot];
        const child = &placed[self.leaf_slot];
        const used = measured[self.host_slot];
        if (!integralPassive(host, self.host_source) or !integralPassive(child.*, self.leaf_source) or
            used.id != self.host_source or measured[self.leaf_slot].id != self.leaf_source or
            used.content_height == null or self.value.pixels > layout.max_document_height) return refused;
        // The first paint profile is not scroll overflow support. Both
        // original owners fit in the viewport even before this clip.
        for ([_]layout.Rect{ host.rect, child.rect }) |bounds| {
            if (@as(u64, bounds.x) + bounds.width > opt.width or @as(u64, bounds.y) + bounds.height > opt.height)
                return refused;
        }
        const pads = used.padding orelse layout.Insets{ .top = opt.padding, .right = opt.padding, .bottom = opt.padding, .left = opt.padding };
        if (used.percent_padding.any()) return refused;
        const boundary = aperture.resolve(.{
            .source_node = host.id,
            .origin = host.rect,
            .border = used.border_edges orelse layout.Insets{ .left = used.border_width, .right = used.border_width, .top = used.border_width, .bottom = used.border_width },
            .padding = pads,
        }, self.value) orelse return refused;
        const visible_in_document = boundary.window.intersect(aperture.Window.fromRect(child.rect));
        const u = layout.subpixels_per_px;
        // The passive topology admitted only one possible overhanging leaf.
        // Yet do not replace a different or provisional native witness.
        const extent: ?u32 = if (raw_overflow_end_64) |raw| used_extent: {
            const child_end = (@as(u64, child.rect.y) + child.rect.height) * u;
            if (@as(u64, raw) + @as(u64, body_shift_y) * u != child_end) return refused;
            const clipped = visible_in_document orelse break :used_extent null;
            if (clipped.y1 < 0 or clipped.y1 > layout.max_document_height) return refused;
            break :used_extent std.math.cast(u32, clipped.y1 * u) orelse return refused;
        } else null;
        const port = aperture.Window.fromRect(.{ .x = 0, .y = 0, .width = opt.width, .height = opt.height });
        child.visible = boundary.paintOnly(host.id, child.rect, port) catch return refused;
        // Integral proof prohibits stale precise data; never describe an
        // unclipped border width as the visible rectangle.
        child.visible_precise = null;
        return extent;
    }
};

fn integralPassive(box: layout.Box, source: u32) bool {
    return box.id == source and !box.actionable and !box.visible_text_overflow and box.line_count == 0 and
        box.continuations == null and box.precise == null and box.horizontal == null and box.visible_precise == null;
}

test "ordinary overflow clip updates leaf paint and actual overflow without moving either box" {
    const binding: Binding = .{ .host_slot = 0, .leaf_slot = 1, .host_source = 11, .leaf_source = 12, .value = .{ .pixels = 20 } };
    const host: layout.Rect = .{ .x = 8, .y = 8, .width = 100, .height = 100 };
    const leaf: layout.Rect = .{ .x = 8, .y = 8, .width = 200, .height = 200 };
    const shown: layout.Rect = .{ .x = 8, .y = 8, .width = 120, .height = 120 };
    var boxes = [_]layout.Box{
        .{ .id = 11, .rect = host, .visible = host, .first_line = 0, .line_count = 0, .actionable = false },
        .{ .id = 12, .rect = leaf, .visible = leaf, .first_line = 0, .line_count = 0, .actionable = false },
    };
    const blocks = [_]layout.Block{
        .{ .id = 11, .text = "", .content_height = 100, .padding = .{} },
        .{ .id = 12, .text = "", .content_height = 200, .flow_parent = 0 },
    };
    const opt: layout.Options = .{ .width = 240, .height = 240 };
    try std.testing.expectEqual(@as(?u32, 128 * layout.subpixels_per_px), try binding.close(&boxes, &blocks, opt, 200 * layout.subpixels_per_px, 8));
    try std.testing.expectEqual(@as(?layout.Rect, shown), boxes[1].visible);
    try std.testing.expectEqual(leaf, boxes[1].rect);
    try std.testing.expectEqual(host, boxes[0].rect);
    try std.testing.expectError(refused, binding.close(&boxes, &blocks, opt, 201 * layout.subpixels_per_px, 8));
    try std.testing.expectEqual(@as(?layout.Rect, shown), boxes[1].visible);
}
