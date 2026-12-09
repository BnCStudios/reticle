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

    pub fn fromStyle(style: cascade.Style, parent: ?usize) Placement {
        return .{
            .position = style.position orelse .static,
            .top = style.top,
            .right = style.right,
            .bottom = style.bottom,
            .left = style.left,
            .level = if (style.z_index) |z| if (z == .level) z.level else null else null,
            .parent = parent,
        };
    }

    pub fn paintOrder(self: Placement) i64 {
        if (self.position == .static) return 0;
        const z = self.level orelse 0;
        return @as(i64, z) * 2 + 1;
    }
};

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
