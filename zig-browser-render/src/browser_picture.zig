//! Pictures of the browser itself, which Chrome paints on form controls: the cross that empties a
//! search field, and the sign beside the message about an invalid control.
//! They are Chromium's, see pictures/LICENSE.chromium.

const std = @import("std");
const layout_mod = @import("layout");
const media_mod = @import("media");
const clip_state = @import("clip_state.zig");
const drawGradient = @import("paint_gradient.zig").drawGradient;
const drawRoundedRect = @import("paint_fill.zig").drawRoundedRect;
const gradient = @import("gradient.zig");
const layers = @import("layers.zig");
const pixel_ops = @import("pixel_ops.zig");
const stacking = @import("stacking.zig");

const ClipState = clip_state.ClipState;
const Color = layout_mod.Color;
const IntClip = clip_state.IntClip;
const LayoutError = layout_mod.LayoutError;
const NodeId = layout_mod.NodeId;
const Rect = layout_mod.Rect;
const ResolvedCornerRadii = @import("corner_radii.zig").ResolvedCornerRadii;
const Rgba = pixel_ops.Rgba;

const cross_png = @embedFile("pictures/search_cross.png");
const cross_size = 28;

pub fn paintCross(allocator: std.mem.Allocator, list: *stacking.RenderDisplayList, node: NodeId, x: f32, y: f32, size: u8) LayoutError!void {
    // Nothing is to be seen so far away, and what is not finite has no pixels.
    if (!(@abs(x) < 1e6 and @abs(y) < 1e6)) return;
    var picture: Square = try .decode(allocator, cross_png, cross_size);
    defer picture.deinit(allocator);
    while (picture.size / 2 >= size) picture.halve();
    try picture.paint(list, node, x, y, size);
}

const warning_size = 23;
/// The picture has 47 units.
const unit: f32 = 23.0 / 47.0;
const orange: Color = .{ .r = 0xed, .g = 0x5d, .b = 0 };

/// Straight parts of the picture as x, y, width and height, over the orange square.
const warning_boxes = [_]struct { [4]f32, Color }{
    .{ .{ 19, 10, 9, 15 }, .{ .r = 0xdf, .g = 0x79, .b = 0 } },
    .{ .{ 20, 10, 7, 15 }, .white },
    .{ .{ 20, 9, 7, 1 }, .{ .r = 0xe0, .g = 0x72, .b = 0x17 } },
    .{ .{ 20, 25, 7, 1 }, .{ .r = 0xd5, .g = 0x6f, .b = 0x31 } },
    .{ .{ 20, 26, 7, 1 }, .{ .r = 0xd9, .g = 0x5f, .b = 0 } },
};

/// The sign on a white ground. It is drawn at its place in the layer of the bubble, which starts at
/// `origin`: the dither of its gradient depends on that. All numbers must be whole.
pub fn paintWarning(allocator: std.mem.Allocator, list: *stacking.RenderDisplayList, place: [2]f32, origin: [2]f32) LayoutError!void {
    const x = place[0] - origin[0];
    const y = place[1] - origin[1];
    if (!(@abs(x) < 1e5 and @abs(y) < 1e5)) return;
    const area: IntClip = .fromRect(.{ .x = x, .y = y, .w = warning_size, .h = warning_size });
    var layer = layers.PremulLayer.init(allocator, area, 1, .normal, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidDimensions => unreachable,
    };
    defer layer.deinit(allocator);
    @memset(layer.pixels, 255);
    const target: layers.RenderTarget = .{ .layer = &layer };
    const clip: ClipState = .{ .stack = &.{.{ .bounds = area }}, .has_complex = false };

    drawRoundedRect(target, placed(x, y, .{ 0, 0, 47, 47 }), .uniform(4 * unit, warning_size, warning_size), orange, 1, clip);
    for (warning_boxes) |box| fillBetweenPixels(target, placed(x, y, box[0]), pixel_ops.premultiply(box[1], 255));
    var around: gradient.BackgroundGradient = .{ .linear = .{ .stop_count = 2 } };
    around.linear.stops[0] = .{ .color = .{ .r = 0xe0, .g = 0x72, .b = 0x17 } };
    around.linear.stops[1] = .{ .color = .{ .r = 0xd9, .g = 0x5f, .b = 0 } };
    const outer = placed(x, y, .{ 19, 28.5, 9, 9 });
    const middle = [2]f32{ 23.5 * unit + x, 33 * unit + y };
    drawGradient(target, outer, roundAt(outer, middle), &around, outer, 1, clip);
    const inner = placed(x, y, .{ 20, 29.5, 7, 7 });
    drawRoundedRect(target, inner, roundAt(inner, middle), .white, 1, clip);

    for (0..warning_size) |row| {
        var colors: [warning_size]Rgba = undefined;
        for (&colors, 0..) |*color, column| color.* = layer.pixels[(row * warning_size + column) * 4 ..][0..4].*;
        try pushRow(list, layout_mod.box.invalid_node, place[0], place[1] + @as(f32, @floatFromInt(row)), &colors);
    }
}

fn placed(x: f32, y: f32, r: [4]f32) Rect {
    const left = r[0] * unit + x;
    const top = r[1] * unit + y;
    return .{ .x = left, .y = top, .w = (r[0] + r[2]) * unit + x - left, .h = (r[1] + r[3]) * unit + y - top };
}

/// The corners that make a circle around `middle` of a box.
fn roundAt(box: Rect, middle: [2]f32) ResolvedCornerRadii {
    const left = middle[0] - box.x;
    const right = box.right() - middle[0];
    const top = middle[1] - box.y;
    const bottom = box.bottom() - middle[1];
    return .{ .tl_x = left, .tl_y = top, .tr_x = right, .tr_y = top, .br_x = right, .br_y = bottom, .bl_x = left, .bl_y = bottom };
}

/// A box whose sides lie between pixels, as Skia draws it when it is no path: in 1/256 of a pixel.
fn fillBetweenPixels(target: layers.RenderTarget, rect: Rect, color: Rgba) void {
    const columns: Reach = .of(rect.x, rect.right());
    const rows: Reach = .of(rect.y, rect.bottom());
    var y = rows.first();
    while (y <= rows.last()) : (y += 1) {
        const down = rows.at(y);
        const span = target.span(y, columns.first(), columns.last() + 1) orelse continue;
        for (0..span.len()) |i| {
            const across = columns.at(span.x0 + @as(i32, @intCast(i)));
            const coverage: u8 = @intCast(@min(255, if (down == 256) across else if (across == 256) down else (down * across) >> 8));
            if (coverage > 0) span.store(i, pixel_ops.overCovered(color, span.load(i), coverage));
        }
    }
}

const Reach = struct {
    from: i32,
    to: i32,

    fn of(from: f32, to: f32) Reach {
        return .{ .from = @intFromFloat(@round(from * 256)), .to = @intFromFloat(@round(to * 256)) };
    }

    fn first(self: Reach) i32 {
        return self.from >> 8;
    }

    fn last(self: Reach) i32 {
        return (self.to - 1) >> 8;
    }

    /// How much of a pixel is covered.
    fn at(self: Reach, pixel: i32) u32 {
        // Skia takes one off where both sides are in the same pixel.
        if (self.first() == self.last()) return @intCast(@max(0, self.to - self.from - 1));
        return @intCast(@min(self.to, (pixel + 1) << 8) - @max(self.from, pixel << 8));
    }
};

/// Pushes one row of premultiplied pixels, neighbours of the same colour as one.
fn pushRow(list: *stacking.RenderDisplayList, node: NodeId, x: f32, y: f32, colors: []const Rgba) LayoutError!void {
    var start: usize = 0;
    for (1..colors.len + 1) |i| {
        const color = colors[start];
        if (i < colors.len and @reduce(.And, colors[i] == color)) continue;
        if (color[3] > 0) {
            const c = pixel_ops.unpremultiply(color);
            try list.push(.{
                .kind = .fill_rect,
                .node_id = node,
                .rect = .{ .x = x + @as(f32, @floatFromInt(start)), .y = y, .w = @floatFromInt(i - start), .h = 1 },
                .color = .{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] },
            });
        }
        start = i;
    }
}

/// A premultiplied picture, scaled as Skia does: from the smallest halved picture that is not
/// smaller than the target, between its four nearest pixels, in sixteenths of a pixel.
const Square = struct {
    size: usize,
    pixels: []Rgba,

    fn decode(allocator: std.mem.Allocator, png: []const u8, size: usize) error{OutOfMemory}!Square {
        const surface = media_mod.decodeImage(allocator, png, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => std.debug.panic("a picture of the browser cannot be read: {t}", .{err}),
        };
        defer allocator.free(surface.pixels);
        std.debug.assert(surface.width == size and surface.height == size);
        const pixels = try allocator.alloc(Rgba, size * size);
        for (pixels, 0..) |*p, i| {
            const c = surface.pixels[i * 4 ..][0..4];
            p.* = pixel_ops.premultiply(.{ .r = c[0], .g = c[1], .b = c[2] }, c[3]);
        }
        return .{ .size = size, .pixels = pixels };
    }

    fn deinit(self: *Square, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }

    fn at(self: *const Square, x: usize, y: usize) @Vector(4, u32) {
        return @as(@Vector(4, u8), self.pixels[y * self.size + x]);
    }

    fn halve(self: *Square) void {
        const half = self.size / 2;
        for (0..half) |y| for (0..half) |x| {
            const sum = self.at(2 * x, 2 * y) + self.at(2 * x + 1, 2 * y) + self.at(2 * x, 2 * y + 1) + self.at(2 * x + 1, 2 * y + 1);
            self.pixels[y * half + x] = @as(@Vector(4, u8), @intCast(sum >> @splat(2)));
        };
        self.size = half;
    }

    fn paint(self: *const Square, list: *stacking.RenderDisplayList, node: NodeId, x: f32, y: f32, size: u8) LayoutError!void {
        const across: Axis = .init(self.size, size, x);
        const down: Axis = .init(self.size, size, y);
        for (0..size) |row| {
            // Skia finds each row on its own, but steps along it.
            const v = down.sample(@floatFromInt(row), 0);
            var colors: [std.math.maxInt(u8)]Rgba = undefined;
            for (colors[0..size], 0..) |*color, column| color.* = self.between(across.sample(0, @floatFromInt(column)), v);
            try pushRow(list, node, x, y + @as(f32, @floatFromInt(row)), colors[0..size]);
        }
    }

    fn between(self: *const Square, u: Axis.Sample, v: Axis.Sample) Rgba {
        // Zig 0.17.1 reports a wrong overflow on aarch64 when these are taken off as vectors.
        const left: @Vector(4, u32) = @splat(16 - u.part);
        const right: @Vector(4, u32) = @splat(u.part);
        const above: @Vector(4, u32) = @splat(16 - v.part);
        const below: @Vector(4, u32) = @splat(v.part);
        const upper = self.at(u.first, v.first) * left + self.at(u.second, v.first) * right;
        const lower = self.at(u.first, v.second) * left + self.at(u.second, v.second) * right;
        return @as(@Vector(4, u8), @intCast((upper * above + lower * below) >> @splat(8)));
    }
};

/// Where the pixels of a scaled picture lie in it. The rounding is that of Skia's matrix.
const Axis = struct {
    size: usize,
    origin: f32,
    step: f32,
    offset: f32,

    const Sample = struct { first: usize, second: usize, part: u32 };

    fn init(size: usize, target: u8, origin: f32) Axis {
        const step = 1 / (@as(f32, @floatFromInt(target)) / @as(f32, @floatFromInt(size)));
        return .{ .size = size, .origin = origin, .step = step, .offset = -origin * step };
    }

    /// The pixel `steps` after the one at `start`.
    fn sample(self: Axis, start: f32, steps: f64) Sample {
        const first = @floor(@as(f64, (self.origin + start + 0.5) * self.step + self.offset) * 65536);
        const fixed = @floor(first + steps * self.step * 65536) - 32768;
        const pixel = @floor(fixed / 65536);
        const last: f64 = @floatFromInt(self.size - 1);
        return .{
            .first = @intFromFloat(std.math.clamp(pixel, 0, last)),
            .second = @intFromFloat(std.math.clamp(pixel + 1, 0, last)),
            .part = @intFromFloat(@floor((fixed - pixel * 65536) / 4096)),
        };
    }
};
