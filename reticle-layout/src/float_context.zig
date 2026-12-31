const std = @import("std");
const box = @import("box.zig");
const style = @import("style.zig");
const writing_mode = @import("writing_mode.zig");

const Frame = writing_mode.Frame;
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

pub const FloatSlot = struct {
    y: f32,
    left_x: f32,
    right_x: f32,
};

const part_len = 64;

pub const FloatContext = struct {
    floats: std.ArrayList(FloatBox) = .empty,
    /// The lowest bottom of each `part_len` floats, to pass over those that end above a place.
    part_bottoms: std.ArrayList(f32) = .empty,
    /// How many floats the whole page may still look at. After that
    /// boxes go below all floats.
    checks_left: ?*u64 = null,
    last_float_y: f32 = -std.math.inf(f32),
    left_bottom: f32 = -std.math.inf(f32),
    right_bottom: f32 = -std.math.inf(f32),

    pub fn deinit(self: *FloatContext, allocator: std.mem.Allocator) void {
        self.floats.deinit(allocator);
        self.part_bottoms.deinit(allocator);
    }

    pub fn add(self: *FloatContext, allocator: std.mem.Allocator, side: FloatSide, margin_rect: box.Rect) LayoutError!void {
        const bottom = if (side == .left) &self.left_bottom else &self.right_bottom;
        bottom.* = @max(bottom.*, margin_rect.bottom());
        if (self.floats.items.len % part_len == 0) try self.part_bottoms.append(allocator, -std.math.inf(f32));
        const part_bottom = &self.part_bottoms.items[self.part_bottoms.items.len - 1];
        part_bottom.* = @max(part_bottom.*, margin_rect.bottom());
        try self.floats.append(allocator, .{
            .side = side,
            .rect = margin_rect,
        });
        self.last_float_y = @max(self.last_float_y, margin_rect.y);
    }

    /// Says where the floats are in a frame whose lines start at the other side.
    pub fn mirror(self: *FloatContext, from: Frame, to: Frame) void {
        for (self.floats.items) |*f| {
            f.rect = writing_mode.between(from, to, f.rect);
            f.side = if (f.side == .left) .right else .left;
        }
        std.mem.swap(f32, &self.left_bottom, &self.right_bottom);
    }

    pub fn clearY(self: *const FloatContext, clear: style.Clear, current_y: f32) f32 {
        return switch (clear) {
            .none => current_y,
            .left => @max(current_y, self.left_bottom),
            .right => @max(current_y, self.right_bottom),
            .both => @max(current_y, self.left_bottom, self.right_bottom),
        };
    }

    pub fn maxBottom(self: *const FloatContext) ?f32 {
        return if (self.floats.items.len > 0) @max(self.left_bottom, self.right_bottom) else null;
    }

    pub fn availableSpan(self: *const FloatContext, y: f32, band_h: f32, container_x: f32, container_w: f32) AvailableSpan {
        var left_x = container_x;
        var right_x = container_x + container_w;
        var next_y: ?f32 = null;
        const band_bottom = y + @max(band_h, 0.001);

        if (self.checks_left) |left| {
            if (left.* == 0) {
                const bottom = @max(self.left_bottom, self.right_bottom);
                return if (bottom <= y) .{ .left_x = left_x, .right_x = right_x, .next_y = null } else .{ .left_x = left_x, .right_x = left_x, .next_y = bottom };
            }
            left.* -|= self.part_bottoms.items.len;
        }
        for (self.part_bottoms.items, 0..) |part_bottom, part| {
            if (part_bottom <= y) continue;
            if (self.checks_left) |left| left.* -|= part_len;
            const from = part * part_len;
            for (self.floats.items[from..@min(from + part_len, self.floats.items.len)]) |fb| {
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
        }
        if (right_x < left_x) right_x = left_x;
        return .{ .left_x = left_x, .right_x = right_x, .next_y = next_y };
    }

    pub fn findSlot(self: *const FloatContext, start_y: f32, box_w: f32, box_h: f32, container_x: f32, container_w: f32) FloatSlot {
        var y = start_y;
        // Each step goes on to where another float ends.
        for (0..self.floats.items.len + 1) |_| {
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
