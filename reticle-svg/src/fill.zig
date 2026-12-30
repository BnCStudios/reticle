const std = @import("std");
const svg = @import("svg.zig");
const path = @import("path.zig");
const transform = @import("transform.zig");
const gradient_paint = @import("gradient_paint.zig");
const layer = @import("layer.zig");

const Edge = struct {
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    dir: i32,
};

const Crossing = struct {
    x: f32,
    dir: i32,
};

/// The colors of a fill.
pub const Source = union(enum) {
    color: svg.Color,
    gradient: gradient_paint.Sampler,
};

/// Fills polygons, reusing its buffers.
pub const Filler = struct {
    /// Shares of one row of the picture.
    coverage: []f32,
    edges: std.ArrayList(Edge) = .empty,
    crossings: std.ArrayList(Crossing) = .empty,

    pub fn deinit(self: *Filler, allocator: std.mem.Allocator) void {
        allocator.free(self.coverage);
        self.edges.deinit(allocator);
        self.crossings.deinit(allocator);
    }

    /// Draws into `target`, which grows to hold the shape. `clip_mask` covers the
    /// whole picture.
    pub fn fill(
        self: *Filler,
        pool: *layer.Pool,
        target: *layer.Layer,
        subpaths: []const path.Subpath,
        mat: transform.Matrix,
        fill_rule: svg.FillRule,
        source: Source,
        opacity: f32,
        clip_mask: ?[]const u8,
    ) svg.SvgError!void {
        const allocator = pool.allocator;
        self.edges.clearRetainingCapacity();

        var min_x: f32 = std.math.inf(f32);
        var max_x: f32 = -std.math.inf(f32);
        var min_y: f32 = std.math.inf(f32);
        var max_y: f32 = -std.math.inf(f32);
        var finite = true;

        for (subpaths) |sp| {
            if (sp.points.len < 2) continue;
            // Filling closes every subpath, as SVG requires.
            var i: usize = 0;
            while (i < sp.points.len) : (i += 1) {
                const p0 = mat.apply(sp.points[i]);
                const p1 = mat.apply(sp.points[(i + 1) % sp.points.len]);
                if (@abs(p1.y - p0.y) < 1e-6) continue;
                const top, const bottom, const dir: i32 = if (p0.y < p1.y) .{ p0, p1, 1 } else .{ p1, p0, -1 };
                try self.edges.append(allocator, .{ .x0 = top.x, .y0 = top.y, .x1 = bottom.x, .y1 = bottom.y, .dir = dir });
                min_y = @min(min_y, top.y);
                max_y = @max(max_y, bottom.y);
                min_x = @min(min_x, top.x, bottom.x);
                max_x = @max(max_x, top.x, bottom.x);
                finite = finite and std.math.isFinite(top.x) and std.math.isFinite(bottom.x);
            }
        }

        if (self.edges.items.len == 0) return;

        const w = pool.picture.x1;
        const h = pool.picture.y1;
        const fw: f32 = @floatFromInt(w);

        const y_start = toRow(@floor(min_y), h);
        const y_end = toRow(@ceil(max_y), h);
        try pool.work.charge(self.edges.items.len);
        if (y_start >= y_end) return;
        try pool.work.charge(@as(u64, y_end - y_start) *| (@as(u64, w) +| @as(u64, self.edges.items.len) *| 4));

        // Rounding may carry a crossing just past the points of its edge.
        const x_start = if (finite) toRow(@floor(min_x) - 1.0, w) else 0;
        const x_end = if (finite) toRow(@ceil(max_x) + 1.0, w) else w;
        if (x_start >= x_end) return;
        try target.cover(pool, .{ .x0 = x_start, .y0 = y_start, .x1 = x_end, .y1 = y_end });

        const sub_samples: usize = 4;
        const sub_weight: f32 = 1.0 / @as(f32, @floatFromInt(sub_samples));

        var y = y_start;
        while (y < y_end) : (y += 1) {
            @memset(self.coverage, 0.0);

            var sy_idx: usize = 0;
            while (sy_idx < sub_samples) : (sy_idx += 1) {
                const sy = @as(f32, @floatFromInt(y)) + (@as(f32, @floatFromInt(sy_idx)) + 0.5) * sub_weight;
                self.crossings.clearRetainingCapacity();

                for (self.edges.items) |e| {
                    if (sy >= e.y0 and sy < e.y1) {
                        const t = (sy - e.y0) / (e.y1 - e.y0);
                        // Within the picture, so that huge numbers cannot become ones without an order.
                        const x = clampToRow(e.x0 + (e.x1 - e.x0) * t, fw);
                        try self.crossings.append(allocator, .{ .x = x, .dir = e.dir });
                    }
                }

                if (self.crossings.items.len < 2) continue;
                // One pair needs just the comparison covered by the edge visits.
                // Charge the extra passes of the sort for more crossings.
                const count = self.crossings.items.len;
                if (count > 2) try pool.work.charge(count *| std.math.log2_int(usize, count - 1));
                std.mem.sort(Crossing, self.crossings.items, {}, struct {
                    fn lessThan(_: void, a: Crossing, b: Crossing) bool {
                        return a.x < b.x;
                    }
                }.lessThan);

                var winding: i32 = 0;
                var ci: usize = 0;
                while (ci + 1 < self.crossings.items.len) : (ci += 1) {
                    winding += self.crossings.items[ci].dir;
                    const inside = switch (fill_rule) {
                        .nonzero => winding != 0,
                        .evenodd => (@mod(winding, 2) != 0),
                    };
                    if (!inside) continue;

                    const x0 = self.crossings.items[ci].x;
                    const x1 = self.crossings.items[ci + 1].x;
                    if (x1 <= x0) continue;

                    const ix0: usize = @intFromFloat(@floor(x0));
                    const ix1: usize = @intFromFloat(@floor(x1));
                    if (ix0 >= w) continue;

                    if (ix0 == ix1) {
                        self.coverage[ix0] += (x1 - x0) * sub_weight;
                    } else {
                        self.coverage[ix0] += (@as(f32, @floatFromInt(ix0 + 1)) - x0) * sub_weight;
                        var ix = ix0 + 1;
                        const stop_ix = @min(ix1, w);
                        while (ix < stop_ix) : (ix += 1) {
                            self.coverage[ix] += sub_weight;
                        }
                        if (ix1 < w) {
                            self.coverage[ix1] += (x1 - @as(f32, @floatFromInt(ix1))) * sub_weight;
                        }
                    }
                }
            }

            const pixels = target.row(y);
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            for (x_start..x_end) |x| {
                var cov = std.math.clamp(self.coverage[x], 0.0, 1.0);
                if (cov <= 1e-4) continue;
                if (clip_mask) |cm| {
                    cov *= @as(f32, @floatFromInt(cm[y * w + x])) / 255.0;
                    if (cov <= 1e-4) continue;
                }

                const color = switch (source) {
                    .color => |c| c,
                    .gradient => |*g| gradient: {
                        // Mapping this pixel to the gradient and walking its stops.
                        try pool.work.charge(1 + g.stops.len);
                        break :gradient g.at(@as(f32, @floatFromInt(x)) + 0.5, py);
                    },
                };
                layer.blendPixel(pixels[(x - target.area.x0) * 4 ..][0..4], color, cov * opacity);
            }
        }
    }
};

fn toRow(value: f32, rows: usize) usize {
    if (!(value > 0.0)) return 0;
    if (value >= @as(f32, @floatFromInt(rows))) return rows;
    return @intFromFloat(value);
}

/// `value` within 0..`width`. What has no order goes to the right edge.
fn clampToRow(value: f32, width: f32) f32 {
    if (!(value < width)) return width;
    return if (value > 0.0) value else 0.0;
}
