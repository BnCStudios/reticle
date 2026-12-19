const std = @import("std");
const ttf = @import("ttf.zig");

pub const max_segments_per_curve: usize = 64;
pub const max_edges: usize = 16384;
pub const max_bitmap_dim: u32 = 512;
pub const max_bitmap_bytes: usize = 256 * 1024;
pub const max_px_size_quarter_pt: u16 = 1024;

pub const Error = error{
    InvalidSize,
    BitmapTooLarge,
    EdgeLimitExceeded,
    OutOfMemory,
};

pub const Vec2 = struct {
    x: f32,
    y: f32,
};

pub const Edge = struct {
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
};

pub const Bitmap = struct {
    width: u32 = 0,
    height: u32 = 0,
    bearing_x: i32 = 0,
    bearing_y: i32 = 0,
    advance_x: f32 = 0,
    pixels: []u8 = &.{},

    pub fn deinit(self: *Bitmap, allocator: std.mem.Allocator) void {
        if (self.pixels.len > 0) allocator.free(self.pixels);
        self.* = .{};
    }

    pub fn isEmpty(self: Bitmap) bool {
        return self.width == 0 or self.height == 0 or self.pixels.len == 0;
    }
};

pub fn flattenOutline(
    allocator: std.mem.Allocator,
    outline: ttf.Outline,
    scale: f32,
    edges: *std.ArrayList(Edge),
) Error!void {
    if (outline.isEmpty()) return;

    var contour_start: usize = 0;
    for (outline.contour_ends) |raw_end| {
        const contour_end: usize = @as(usize, raw_end) + 1;
        if (contour_end <= contour_start or contour_end > outline.points.len) break;
        const pts = outline.points[contour_start..contour_end];
        contour_start = contour_end;
        if (pts.len < 2) continue;

        const first_pt = pts[0];
        const last_pt = pts[pts.len - 1];

        var start: Vec2 = undefined;
        var idx: usize = 0;
        if (first_pt.on_curve) {
            start = scaled(first_pt, scale);
            idx = 1;
        } else if (last_pt.on_curve) {
            start = scaled(last_pt, scale);
            idx = 0;
        } else {
            const p0 = scaled(last_pt, scale);
            const p1 = scaled(first_pt, scale);
            start = .{ .x = (p0.x + p1.x) * 0.5, .y = (p0.y + p1.y) * 0.5 };
            idx = 0;
        }

        var cur = start;
        var off_curve: ?Vec2 = null;

        var step: usize = 0;
        while (step < pts.len) : (step += 1) {
            const p_idx = (idx + step) % pts.len;
            const raw = pts[p_idx];
            const p = scaled(raw, scale);
            if (raw.on_curve) {
                if (off_curve) |ctrl| {
                    try flattenQuad(allocator, cur, ctrl, p, edges);
                    off_curve = null;
                } else {
                    try pushEdge(allocator, cur, p, edges);
                }
                cur = p;
            } else {
                if (off_curve) |ctrl| {
                    const mid: Vec2 = .{ .x = (ctrl.x + p.x) * 0.5, .y = (ctrl.y + p.y) * 0.5 };
                    try flattenQuad(allocator, cur, ctrl, mid, edges);
                    cur = mid;
                }
                off_curve = p;
            }
        }

        if (off_curve) |ctrl| {
            try flattenQuad(allocator, cur, ctrl, start, edges);
        } else {
            try pushEdge(allocator, cur, start, edges);
        }
    }
}

pub fn rasterizeOutline(
    allocator: std.mem.Allocator,
    outline: ttf.Outline,
    units_per_em: u16,
    advance_width: u16,
    px_size_quarter_pt: u16,
) Error!Bitmap {
    if (px_size_quarter_pt == 0 or px_size_quarter_pt > max_px_size_quarter_pt) {
        return error.InvalidSize;
    }
    if (units_per_em < 16 or units_per_em > 16384) {
        return error.InvalidSize;
    }
    const px_size: f32 = @as(f32, @floatFromInt(px_size_quarter_pt)) * 0.25;
    const scale: f32 = px_size / @as(f32, @floatFromInt(units_per_em));
    const advance_x: f32 = @as(f32, @floatFromInt(advance_width)) * scale;

    if (outline.isEmpty()) {
        return .{ .advance_x = advance_x };
    }

    var edges: std.ArrayList(Edge) = .empty;
    defer edges.deinit(allocator);
    try flattenOutline(allocator, outline, scale, &edges);

    if (edges.items.len == 0) {
        return .{ .advance_x = advance_x };
    }

    var min_x = edges.items[0].x0;
    var min_y = edges.items[0].y0;
    var max_x = edges.items[0].x0;
    var max_y = edges.items[0].y0;
    for (edges.items) |e| {
        min_x = @min(min_x, @min(e.x0, e.x1));
        min_y = @min(min_y, @min(e.y0, e.y1));
        max_x = @max(max_x, @max(e.x0, e.x1));
        max_y = @max(max_y, @max(e.y0, e.y1));
    }

    const bx0: i32 = @intFromFloat(@floor(min_x));
    const by0: i32 = @intFromFloat(@floor(min_y));
    const bx1: i32 = @intFromFloat(@ceil(max_x));
    const by1: i32 = @intFromFloat(@ceil(max_y));

    if (bx1 <= bx0 or by1 <= by0) {
        return .{ .advance_x = advance_x };
    }

    const w_i32 = bx1 - bx0;
    const h_i32 = by1 - by0;
    if (w_i32 <= 0 or h_i32 <= 0) return .{ .advance_x = advance_x };
    const width: u32 = @intCast(w_i32);
    const height: u32 = @intCast(h_i32);
    if (width > max_bitmap_dim or height > max_bitmap_dim) return error.BitmapTooLarge;
    const pixel_count = std.math.mul(usize, width, height) catch return error.BitmapTooLarge;
    if (pixel_count > max_bitmap_bytes) return error.BitmapTooLarge;

    const pixels = try allocator.alloc(u8, pixel_count);
    errdefer allocator.free(pixels);
    @memset(pixels, 0);

    const row_buf_len = @as(usize, width) + 1;
    const area_row = try allocator.alloc(f32, row_buf_len);
    defer allocator.free(area_row);
    const cover_row = try allocator.alloc(f32, row_buf_len);
    defer allocator.free(cover_row);

    const origin_x: f32 = @floatFromInt(bx0);
    const origin_y: f32 = @floatFromInt(by0);
    const w_usize: usize = width;

    var y_idx: usize = 0;
    while (y_idx < @as(usize, height)) : (y_idx += 1) {
        @memset(area_row, 0);
        @memset(cover_row, 0);

        const row_top: f32 = origin_y + @as(f32, @floatFromInt(y_idx));
        const row_bot: f32 = row_top + 1.0;

        for (edges.items) |raw_e| {
            var e = raw_e;
            if (e.y0 == e.y1) continue;

            var dir: f32 = 1.0;
            if (e.y0 > e.y1) {
                dir = -1.0;
                const tx = e.x0;
                const ty = e.y0;
                e.x0 = e.x1;
                e.y0 = e.y1;
                e.x1 = tx;
                e.y1 = ty;
            }

            if (e.y1 <= row_top or e.y0 >= row_bot) continue;

            const dy_full = e.y1 - e.y0;
            const sy0 = @max(e.y0, row_top);
            const sy1 = @min(e.y1, row_bot);
            const height_frac = sy1 - sy0;
            if (height_frac <= 0.0) continue;

            const inv_slope = (e.x1 - e.x0) / dy_full;
            const x_start = e.x0 + (sy0 - e.y0) * inv_slope - origin_x;
            const x_end = e.x0 + (sy1 - e.y0) * inv_slope - origin_x;

            accumulateSegment(area_row, cover_row, w_usize, x_start, x_end, height_frac * dir);
        }

        const dst_row = pixels[y_idx * w_usize .. (y_idx + 1) * w_usize];
        var winding: f32 = 0.0;
        for (0..w_usize) |x| {
            const coverage = @abs(winding + area_row[x]);
            const clamped = std.math.clamp(coverage, 0.0, 1.0);
            dst_row[x] = @intFromFloat(@round(clamped * 255.0));
            winding += cover_row[x];
        }
    }

    return .{
        .width = width,
        .height = height,
        .bearing_x = bx0,
        .bearing_y = -by0,
        .advance_x = advance_x,
        .pixels = pixels,
    };
}

fn accumulateSegment(
    area_row: []f32,
    cover_row: []f32,
    width: usize,
    raw_x0: f32,
    raw_x1: f32,
    dh: f32,
) void {
    const x0 = std.math.clamp(raw_x0, 0.0, @as(f32, @floatFromInt(width)));
    const x1 = std.math.clamp(raw_x1, 0.0, @as(f32, @floatFromInt(width)));

    if (raw_x0 < 0.0 and raw_x1 < 0.0) {
        cover_row[0] += dh;
        area_row[0] += dh;
        return;
    }

    const left_x = @min(x0, x1);
    const right_x = @max(x0, x1);
    const left_col_i: usize = @intFromFloat(@floor(left_x));
    const right_col_i: usize = @intFromFloat(@floor(right_x));

    if (left_col_i >= width) return;

    if (left_col_i == right_col_i) {
        const col_right: f32 = @floatFromInt(left_col_i + 1);
        const avg_x = (x0 + x1) * 0.5;
        area_row[left_col_i] += dh * (col_right - avg_x);
        cover_row[left_col_i] += dh;
        return;
    }

    const dx = x1 - x0;
    const inv_dx = if (@abs(dx) > 1e-6) 1.0 / dx else 0.0;
    const end_col = @min(right_col_i + 1, width);
    var col = left_col_i;
    while (col < end_col) : (col += 1) {
        const c0: f32 = @floatFromInt(col);
        const c1: f32 = c0 + 1.0;
        const sx0 = @max(left_x, c0);
        const sx1 = @min(right_x, c1);
        if (sx1 <= sx0) continue;
        const seg_dh = dh * (sx1 - sx0) * @abs(inv_dx);
        const mid_x = (sx0 + sx1) * 0.5;
        area_row[col] += seg_dh * (c1 - mid_x);
        cover_row[col] += seg_dh;
    }

    if (right_col_i >= width) {
        // Right-clipped portion does not enter columns inside [0, width).
        return;
    }
}

fn scaled(p: ttf.Point, scale: f32) Vec2 {
    return .{
        .x = p.x * scale,
        .y = -p.y * scale,
    };
}

fn pushEdge(allocator: std.mem.Allocator, a: Vec2, b: Vec2, edges: *std.ArrayList(Edge)) Error!void {
    if (a.x == b.x and a.y == b.y) return;
    if (edges.items.len >= max_edges) return error.EdgeLimitExceeded;
    try edges.append(allocator, .{ .x0 = a.x, .y0 = a.y, .x1 = b.x, .y1 = b.y });
}

fn flattenQuad(
    allocator: std.mem.Allocator,
    p0: Vec2,
    p1: Vec2,
    p2: Vec2,
    edges: *std.ArrayList(Edge),
) Error!void {
    const dev_x = (p0.x + p2.x) * 0.5 - p1.x;
    const dev_y = (p0.y + p2.y) * 0.5 - p1.y;
    const dist = @sqrt(dev_x * dev_x + dev_y * dev_y);
    const est: usize = @intFromFloat(@ceil(@sqrt(dist * 4.0)));
    const segments: usize = std.math.clamp(est, 1, max_segments_per_curve);

    var prev = p0;
    const inv_n: f32 = 1.0 / @as(f32, @floatFromInt(segments));
    var i: usize = 1;
    while (i <= segments) : (i += 1) {
        const t = @as(f32, @floatFromInt(i)) * inv_n;
        const omt = 1.0 - t;
        const next: Vec2 = .{
            .x = omt * omt * p0.x + 2.0 * omt * t * p1.x + t * t * p2.x,
            .y = omt * omt * p0.y + 2.0 * omt * t * p1.y + t * t * p2.y,
        };
        try pushEdge(allocator, prev, next, edges);
        prev = next;
    }
}
