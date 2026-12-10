//! Bounded used position coordinates for the standards-body static profile.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");

pub const Placement = struct {
    position: cascade.Position = .static,
    top: ?cascade.Offset = null,
    right: ?cascade.Offset = null,
    bottom: ?cascade.Offset = null,
    left: ?cascade.Offset = null,
    level: ?i32 = null,
    parent: ?usize = null,
    static_position_parent: ?usize = null,
    sticky_port: enum { visible, hidden, clip, unproved } = .visible,
    margin: [4]?cascade.MarginLength = @splat(null),
    auto_top: bool = false,
    auto_right: bool = false,
    auto_bottom: bool = false,
    auto_left: bool = false,

    pub fn fromStyle(style: cascade.Style, parent: ?usize) Placement {
        return .{
            .position = style.position orelse .static,
            .top = style.top,
            .right = style.right,
            .bottom = style.bottom,
            .left = style.left,
            .level = if (style.z_index) |z| if (z == .level) z.level else null else null,
            .parent = parent,
            .sticky_port = switch (style.overflow_y orelse .visible) {
                .visible => if ((style.overflow_x orelse .visible) == .visible) .visible else .unproved,
                .hidden => if (style.overflow_x == .hidden) .hidden else .unproved,
                .clip => if (style.overflow_x == .clip) .clip else .unproved,
                else => .unproved,
            },
            .margin = .{ style.margin_top, style.margin_right, style.margin_bottom, style.margin_left },
            .auto_top = isAutoMargin(style.margin_top),
            .auto_right = isAutoMargin(style.margin_right),
            .auto_bottom = isAutoMargin(style.margin_bottom),
            .auto_left = isAutoMargin(style.margin_left),
        };
    }

    pub fn absoluteMargins(self: Placement, width: u32) !layout.Margins {
        return .{
            .top = try usedMargin(self.margin[0], width),
            .right = try usedMargin(self.margin[1], width),
            .bottom = try usedMargin(self.margin[2], width),
            .left = try usedMargin(self.margin[3], width),
        };
    }

    pub fn paintOrder(self: Placement) i64 {
        if (self.position == .static) return 0;
        const z = self.level orelse 0;
        return @as(i64, z) * 2 + 1;
    }
};

fn isAutoMargin(margin: ?cascade.MarginLength) bool {
    return if (margin) |m| m == .auto else false;
}

fn usedMargin(margin: ?cascade.MarginLength, width: u32) !i32 {
    return switch (margin orelse return 0) {
        .auto => 0,
        .px => |px| px,
        .px64 => error.UnsupportedFractionalMargin,
        .percent => |percent| blk: {
            const scaled = @as(i64, percent) * width;
            if (@mod(scaled, 100) != 0) return error.UnsupportedFractionalMargin;
            const px = @divExact(scaled, 100);
            if (@abs(px) > layout.max_viewport_axis) return error.UnsupportedMarginValue;
            break :blk @intCast(px);
        },
    };
}

pub const Insets = struct {
    before: ?i64,
    after: ?i64,

    fn available(self: Insets, dimension: u32, before_margin: i64, after_margin: i64) !u32 {
        const space = @max(0, @as(i64, dimension) - (self.before orelse 0) - (self.after orelse 0) -
            before_margin - after_margin);
        if (space > layout.max_viewport_axis) return error.UnsupportedPositionSize;
        return @intCast(space);
    }
};

pub const Axis = enum { horizontal, vertical };

pub fn uniformInsets(value: u32) layout.Insets {
    return .{ .top = value, .right = value, .bottom = value, .left = value };
}

/// Absolute layout has an inset-modified available size, but percentage sizes
/// and margins retain the original containing block as their basis. Re-express
/// one auto axis in the authored box-sizing basis without changing the other axis.
pub fn sizeAbsolute(block: layout.Block, fallback_padding: u32, containing: layout.Rect, x: Insets, y: Insets, auto_x: bool, auto_y: bool, margin: layout.Margins) !layout.Block {
    const padding = block.padding orelse uniformInsets(fallback_padding);
    const border = block.border_edges orelse uniformInsets(block.border_width);
    const inline_edge = padding.left + padding.right + border.left + border.right;
    const block_edge = padding.top + padding.bottom + border.top + border.bottom;
    var detached = block;
    detached.margin = .{};
    detached.auto_margin = .{};
    const stretch = block.stretch;
    if (stretch.any()) {
        if (block.kind != .text or block.flex_row != null or block.flex_item or
            block.grid_template != null or block.aspect_ratio != null or block.percent_padding.any())
            return error.UnsupportedStretchScope;
        if (stretch.inlineAxis()) {
            const available = try x.available(containing.width, margin.left, margin.right);
            const value = try layout.stretchValue(available, 0, 0, inline_edge, block.box_sizing);
            if (stretch.width) detached.content_width = value;
            if (stretch.min_width) detached.min_width = .{ .px = value };
            if (stretch.max_width) detached.max_width = .{ .px = value };
        }
        if (stretch.blockAxis()) {
            const available = try y.available(containing.height, margin.top, margin.bottom);
            const value = try layout.stretchValue(available, 0, 0, block_edge, block.box_sizing);
            if (stretch.height) detached.content_height = value;
            if (stretch.min_height) detached.min_height = .{ .px = value };
            if (stretch.max_height) detached.max_height = .{ .px = value };
        }
        detached.stretch = .{};
    }
    if (block.relative_width == null and detached.content_width == null) {
        const available = try x.available(containing.width, margin.left, margin.right);
        if (auto_x) {
            const contribution = try layout.intrinsicInlineSize(block);
            const content_available = available -| inline_edge;
            const used_64 = @min(contribution.max_64, @max(contribution.min_64, content_available * layout.subpixels_per_px));
            if (used_64 % layout.subpixels_per_px != 0) return error.UnsupportedPositionIntrinsicWidth;
            const used_px = used_64 / layout.subpixels_per_px;
            detached.content_width = used_px + if (block.box_sizing == .border_box) inline_edge else 0;
        } else {
            detached.content_width = if (block.box_sizing == .border_box) available else available -| inline_edge;
        }
    }
    if (detached.content_height == null and block.relative_height == null and !auto_y) {
        const available = try y.available(containing.height, margin.top, margin.bottom);
        detached.content_height = if (block.box_sizing == .border_box) available else available -| block_edge;
    }
    return detached;
}

pub fn axisOrigin(inset: Insets, dimension: u32, size: u32, before_margin: i64, after_margin: i64, auto_before: bool, auto_after: bool, auto_inset: bool, axis: Axis) !i64 {
    if (inset.before) |before| {
        if (!auto_inset and auto_before) {
            const remaining = @as(i64, dimension) - before - inset.after.? - size - after_margin;
            if (!auto_after) return before + remaining;
            if (axis == .horizontal and remaining < 0) return before;
            if (@mod(remaining, 2) != 0) return error.UnsupportedFractionalMargin;
            return before + @divExact(remaining, 2);
        }
        return before + before_margin;
    }
    return @as(i64, dimension) - (inset.after orelse return error.UnsupportedPositionStaticInset) - after_margin - size;
}

pub fn used(value: ?cascade.Offset, dimension: ?u32) !?i64 {
    const v = value orelse return null;
    return switch (v) {
        .auto => null,
        .px => |n| n,
        .percent => |percent| blk: {
            const size = dimension orelse break :blk null;
            const product = @as(i64, percent) * size;
            if (@mod(product, 100) != 0) return error.UnsupportedFractionalPosition;
            break :blk @divExact(product, 100);
        },
        .length_percentage => |length| blk: {
            if (length.percent != 0 and dimension == null) break :blk null;
            const n = length.px + length.percent * @as(f64, @floatFromInt(dimension orelse 0)) / 100;
            const px = @round(n);
            if (!std.math.isFinite(n) or @abs(n) > 32768 or @abs(px - n) > 1e-8)
                return error.UnsupportedFractionalPosition;
            break :blk @intFromFloat(px);
        },
    };
}

pub fn delta(before: ?i64, after: ?i64) i64 {
    return before orelse -(after orelse 0);
}

pub fn shift(box: *layout.Box, lines: []layout.Line, x_shift: i64, y_shift: i64, opt: layout.Options) !void {
    const unit = layout.subpixels_per_px;
    var v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
    const x = @as(i64, box.rect.x) + x_shift;
    const y64 = @as(i64, v.y_64) + y_shift * unit;
    if (x < 0 or x + box.rect.width > layout.max_viewport_axis or y64 < 0 or
        y64 + v.height_64 > @as(i64, layout.max_document_height) * unit) return error.UnsupportedPositionClipping;
    v.y_64 = @intCast(y64);
    box.rect = v.toRect(@intCast(x), box.rect.width);
    box.precise = v.optional();
    const clipped = layout.clipVertical(box.rect, box.precise, opt.height, opt.scroll_y);
    box.visible = if (clipped) |c| c.rect else null;
    box.visible_precise = if (clipped) |c| c.precise else null;
    box.actionable = false;
    for (lines[box.first_line..][0..box.line_count]) |*line| {
        line.rect.x = @intCast(@as(i64, line.rect.x) + x_shift);
        line.rect.y = @intCast(@as(i64, line.rect.y) + y_shift);
        if (line.font) |*font| {
            font.x_64 = @intCast(@as(i64, font.x_64) + x_shift * unit);
            font.top_64 = @intCast(@as(i64, font.top_64) + y_shift * unit);
            font.baseline_64 += y_shift * unit;
        }
    }
}
