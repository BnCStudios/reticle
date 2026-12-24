const std = @import("std");
const box = @import("box.zig");
const style = @import("style.zig");

const LayoutError = box.LayoutError;

pub const FloatSide = enum {
    left,
    right,
};

const FloatBox = struct {
    side: FloatSide,
    rect: box.Rect,
};

const AvailableSpan = struct {
    left_x: f32,
    right_x: f32,
    next_y: ?f32,
};

const FloatSlot = struct {
    y: f32,
    left_x: f32,
    right_x: f32,
};

pub const FloatContext = struct {
    floats: std.ArrayList(FloatBox) = .empty,
    last_float_y: f32 = -std.math.inf(f32),

    pub fn deinit(self: *FloatContext, allocator: std.mem.Allocator) void {
        self.floats.deinit(allocator);
    }

    pub fn add(self: *FloatContext, allocator: std.mem.Allocator, side: FloatSide, margin_rect: box.Rect) LayoutError!void {
        if (self.floats.items.len >= box.max_floats_per_bfc) return error.TooManyCommands;
        try self.floats.append(allocator, .{
            .side = side,
            .rect = margin_rect,
        });
        self.last_float_y = @max(self.last_float_y, margin_rect.y);
    }

    pub fn clearY(self: *const FloatContext, clear: style.Clear, current_y: f32) f32 {
        if (clear == .none) return current_y;
        var y = current_y;
        for (self.floats.items) |fb| {
            const matches = switch (clear) {
                .none => false,
                .left => fb.side == .left,
                .right => fb.side == .right,
                .both => true,
            };
            if (matches) {
                y = @max(y, fb.rect.bottom());
            }
        }
        return y;
    }

    pub fn maxBottom(self: *const FloatContext) ?f32 {
        if (self.floats.items.len == 0) return null;
        var mb: f32 = self.floats.items[0].rect.bottom();
        for (self.floats.items[1..]) |fb| {
            mb = @max(mb, fb.rect.bottom());
        }
        return mb;
    }

    pub fn availableSpan(self: *const FloatContext, y: f32, band_h: f32, container_x: f32, container_w: f32) AvailableSpan {
        var left_x = container_x;
        var right_x = container_x + container_w;
        var next_y: ?f32 = null;
        const band_bottom = y + @max(band_h, 0.001);

        for (self.floats.items) |fb| {
            const fb_bottom = fb.rect.bottom();
            if (fb_bottom <= y or fb.rect.y >= band_bottom) continue;
            if (fb.side == .left) {
                left_x = @max(left_x, fb.rect.right());
            } else {
                right_x = @min(right_x, fb.rect.x);
            }
            if (fb_bottom > y) {
                next_y = if (next_y) |ny| @min(ny, fb_bottom) else fb_bottom;
            }
        }
        if (right_x < left_x) right_x = left_x;
        return .{ .left_x = left_x, .right_x = right_x, .next_y = next_y };
    }

    pub fn findSlot(self: *const FloatContext, start_y: f32, box_w: f32, box_h: f32, container_x: f32, container_w: f32) FloatSlot {
        var y = start_y;
        var iter: usize = 0;
        while (iter <= box.max_floats_per_bfc) : (iter += 1) {
            const span = self.availableSpan(y, box_h, container_x, container_w);
            const avail = span.right_x - span.left_x;
            if (avail + 0.001 >= box_w or span.next_y == null) {
                return .{ .y = y, .left_x = span.left_x, .right_x = span.right_x };
            }
            const ny = span.next_y.?;
            if (ny <= y) {
                return .{ .y = y, .left_x = span.left_x, .right_x = span.right_x };
            }
            y = ny;
        }
        return .{ .y = y, .left_x = container_x, .right_x = container_x + container_w };
    }
};
