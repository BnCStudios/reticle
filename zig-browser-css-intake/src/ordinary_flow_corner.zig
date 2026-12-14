//! An ordinary rounded background's typed owner and native border-box basis.
//! This proof never installs a descendant clip or creates an action.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");

const units = layout.subpixels_per_px;
const hold = error.UnsupportedCornerPaintScope;

pub const Basis = struct {
    source: u32,
    x64: u32,
    y64: u32,
    width64: u32,
    height64: u32,
};

pub const Source = struct {
    source: u32,
    parent_source: u32,
    parent_slot: usize,

    pub fn offer(source: u32, parent_source: u32, parent_slot: usize, style: *const cascade.Style) ?Source {
        if (source <= parent_source or parent_source == 0 or !styleFits(style)) return null;
        return .{ .source = source, .parent_source = parent_source, .parent_slot = parent_slot };
    }

    pub fn bind(self: Source, source: u32, actual_parent: ?usize, parent_source: u32, style: *const cascade.Style, box: layout.Box) !Basis {
        if (self.source != source or box.id != source or actual_parent == null or actual_parent.? != self.parent_slot or
            parent_source != self.parent_source or !styleFits(style) or box.actionable or box.continuations != null or
            box.column_decoration != null or box.column_bands != null)
            return hold;
        const limit = std.math.maxInt(u32) / units;
        if (box.rect.x > limit or box.rect.y > limit or box.rect.width > limit or box.rect.height > limit)
            return hold;
        const v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
        const h = box.horizontal orelse layout.HorizontalGeometry{
            .x_px64 = box.rect.x * units,
            .width_px64 = box.rect.width * units,
            .content_px64 = box.rect.width * units,
        };
        if (h.width_px64 == 0 or v.height_64 == 0 or h.content_px64 != h.width_px64 or
            @as(u64, h.x_px64) + h.width_px64 + units > std.math.maxInt(u32) or
            @as(u64, v.y_64) + v.height_64 + units > std.math.maxInt(u32) or
            !std.meta.eql(h.project(v), box.rect))
            return hold;
        return .{ .source = source, .x64 = h.x_px64, .y64 = v.y_64, .width64 = h.width_px64, .height64 = v.height_64 };
    }
};

fn styleFits(s: *const cascade.Style) bool {
    const fill = s.background_color orelse return false;
    return fill.a == 255 and !cascade.PaintRadius.squareAll(s.paintRadii()) and
        (s.background_clip orelse .border_box) == .border_box and
        (s.position orelse .static) == .static and (s.display orelse .block) == .block and
        (s.overflow_x orelse .visible) == .visible and (s.overflow_y orelse .visible) == .visible and
        (s.opacity orelse 1) == 1 and s.isolation != .isolate and
        s.neutral_filter == null and s.backdrop_filter == null and s.border_image_source == null and
        (s.background_image == null or !cascade.StaticBackground.paints(s.background_image.?)) and
        !s.hasUsedBorder() and s.clip == null and s.clip_path == null and
        (s.outline_style orelse .none) == .none and (s.box_shadow == null or s.box_shadow.? == .none) and
        (s.z_index == null or s.z_index.? == .auto) and (s.filter == null or s.filter.? == .none);
}

test "a passive nested background keeps distinct fractional native positions" {
    const radii = try cascade.PaintRadius.shorthand("10px 0 15% 0");
    const style: cascade.Style = .{
        .background_color = .{ .r = 1, .g = 2, .b = 3, .a = 255 },
        .border_top_left_radius = radii[0],
        .border_top_right_radius = radii[1],
        .border_bottom_right_radius = radii[2],
        .border_bottom_left_radius = radii[3],
    };
    const offer = Source.offer(5, 3, 1, &style) orelse return error.TestUnexpectedResult;
    const v: layout.VerticalGeometry = .{ .y_64 = 1300, .height_64 = 6400 };
    const h: layout.HorizontalGeometry = .{ .x_px64 = 1010, .width_px64 = 6317, .content_px64 = 6317 };
    var box: layout.Box = .{ .id = 5, .rect = h.project(v), .visible = h.project(v), .precise = v, .horizontal = h, .actionable = false, .first_line = 0, .line_count = 0 };
    const basis = try offer.bind(5, 1, 3, &style, box);
    try std.testing.expectEqual(@as(u32, 1010), basis.x64);
    try std.testing.expectEqual(@as(u32, 6317), basis.width64);
    try std.testing.expectError(hold, offer.bind(5, 0, 3, &style, box));
    box.actionable = true;
    try std.testing.expectError(hold, offer.bind(5, 1, 3, &style, box));
    var clipped = style;
    clipped.overflow_x = .hidden;
    try std.testing.expect(Source.offer(5, 3, 1, &clipped) == null);
}
