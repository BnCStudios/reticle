const std = @import("std");
const path = @import("path.zig");
const svg = @import("svg.zig");

pub fn expandStroke(
    allocator: std.mem.Allocator,
    subpaths: []const path.Subpath,
    pres: svg.Presentation,
    plimits: path.PathLimits,
) ![]path.Subpath {
    var out: std.ArrayList(path.Subpath) = .empty;
    errdefer {
        for (out.items) |sp| allocator.free(sp.points);
        out.deinit(allocator);
    }

    const hw = pres.stroke_width * 0.5;
    if (hw <= 1e-5) return out.toOwnedSlice(allocator);

    for (subpaths) |sp| {
        if (sp.points.len < 2) continue;

        if (pres.stroke_dasharray.len > 0) {
            const dashed = try applyDashArray(allocator, sp, pres.stroke_dasharray, plimits.max_total_points);
            defer path.freeSubpaths(allocator, dashed);
            for (dashed) |dsp| {
                try expandOpenSubpath(allocator, &out, dsp, hw, pres.stroke_linecap, pres.stroke_linejoin, pres.stroke_miterlimit);
            }
        } else {
            try expandOpenSubpath(allocator, &out, sp, hw, pres.stroke_linecap, pres.stroke_linejoin, pres.stroke_miterlimit);
        }
    }

    return out.toOwnedSlice(allocator);
}

fn applyDashArray(
    allocator: std.mem.Allocator,
    sp: path.Subpath,
    dash: svg.DashArray,
    max_points: usize,
) ![]path.Subpath {
    var out: std.ArrayList(path.Subpath) = .empty;
    errdefer {
        for (out.items) |s| allocator.free(s.points);
        out.deinit(allocator);
    }

    var total_pat: f32 = 0.0;
    for (dash.values[0..dash.len]) |v| total_pat += v;
    if (total_pat <= 1e-5) return out.toOwnedSlice(allocator);

    const pat_len = if (dash.len % 2 == 1) dash.len * 2 else dash.len;
    const period = if (dash.len % 2 == 1) total_pat * 2.0 else total_pat;

    var off = @mod(dash.offset, period);
    if (off < 0.0) off += period;

    var pat_idx: usize = 0;
    var rem: f32 = dash.values[0];
    while (off > rem) {
        off -= rem;
        pat_idx = (pat_idx + 1) % pat_len;
        rem = dash.values[pat_idx % dash.len];
    }
    rem -= off;
    var drawing = (pat_idx % 2 == 0);

    var cur_pts: std.ArrayList(path.Point) = .empty;
    defer cur_pts.deinit(allocator);

    const seg_count = if (sp.closed) sp.points.len else sp.points.len - 1;
    var produced_pts: usize = 0;
    var si: usize = 0;
    while (si < seg_count and produced_pts < max_points) : (si += 1) {
        const p0 = sp.points[si];
        const p1 = sp.points[(si + 1) % sp.points.len];
        const dx = p1.x - p0.x;
        const dy = p1.y - p0.y;
        const seg_len = @sqrt(dx * dx + dy * dy);
        if (seg_len < 1e-5) continue;

        var pos: f32 = 0.0;
        while (pos < seg_len and produced_pts < max_points) {
            const step = @min(rem, seg_len - pos);
            const t0 = pos / seg_len;
            const t1 = (pos + step) / seg_len;
            const a = path.Point{ .x = p0.x + dx * t0, .y = p0.y + dy * t0 };
            const b = path.Point{ .x = p0.x + dx * t1, .y = p0.y + dy * t1 };

            if (drawing) {
                if (cur_pts.items.len == 0) {
                    try cur_pts.append(allocator, a);
                    produced_pts += 1;
                }
                try cur_pts.append(allocator, b);
                produced_pts += 1;
            }

            pos += step;
            rem -= step;
            if (rem <= 1e-5) {
                if (drawing and cur_pts.items.len >= 2) {
                    const owned = try cur_pts.toOwnedSlice(allocator);
                    out.append(allocator, .{ .points = owned, .closed = false }) catch |err| {
                        allocator.free(owned);
                        return err;
                    };
                } else {
                    cur_pts.clearRetainingCapacity();
                }
                pat_idx = (pat_idx + 1) % pat_len;
                rem = dash.values[pat_idx % dash.len];
                drawing = (pat_idx % 2 == 0);
            }
        }
    }

    if (drawing and cur_pts.items.len >= 2) {
        const owned = try cur_pts.toOwnedSlice(allocator);
        out.append(allocator, .{ .points = owned, .closed = false }) catch |err| {
            allocator.free(owned);
            return err;
        };
    }

    return out.toOwnedSlice(allocator);
}

fn expandOpenSubpath(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(path.Subpath),
    sp: path.Subpath,
    hw: f32,
    cap: svg.LineCap,
    join: svg.LineJoin,
    miter_limit: f32,
) !void {
    const seg_count = if (sp.closed) sp.points.len else sp.points.len - 1;
    var i: usize = 0;
    while (i < seg_count) : (i += 1) {
        const p0 = sp.points[i];
        const p1 = sp.points[(i + 1) % sp.points.len];
        const dx = p1.x - p0.x;
        const dy = p1.y - p0.y;
        const len = @sqrt(dx * dx + dy * dy);
        if (len < 1e-5) continue;

        const ux = dx / len;
        const uy = dy / len;
        const nx = -uy * hw;
        const ny = ux * hw;

        const ext0: f32 = if (!sp.closed and i == 0 and cap == .square) hw else 0.0;
        const ext1: f32 = if (!sp.closed and i + 1 == seg_count and cap == .square) hw else 0.0;

        const s0 = path.Point{ .x = p0.x - ux * ext0, .y = p0.y - uy * ext0 };
        const s1 = path.Point{ .x = p1.x + ux * ext1, .y = p1.y + uy * ext1 };

        const quad = try allocator.alloc(path.Point, 4);
        quad[0] = .{ .x = s0.x + nx, .y = s0.y + ny };
        quad[1] = .{ .x = s1.x + nx, .y = s1.y + ny };
        quad[2] = .{ .x = s1.x - nx, .y = s1.y - ny };
        quad[3] = .{ .x = s0.x - nx, .y = s0.y - ny };
        out.append(allocator, .{ .points = quad, .closed = true }) catch |err| {
            allocator.free(quad);
            return err;
        };

        if (!sp.closed and i == 0 and cap == .round) {
            try appendDisc(allocator, out, p0, hw);
        }
        if (!sp.closed and i + 1 == seg_count and cap == .round) {
            try appendDisc(allocator, out, p1, hw);
        }

        // Join between segment i and segment (i+1)
        if (sp.closed or i + 1 < seg_count) {
            const p2 = sp.points[(i + 2) % sp.points.len];
            try appendJoin(allocator, out, p0, p1, p2, hw, join, miter_limit);
        }
    }
}

fn appendDisc(allocator: std.mem.Allocator, out: *std.ArrayList(path.Subpath), center: path.Point, r: f32) !void {
    const segs: usize = 12;
    const pts = try allocator.alloc(path.Point, segs);
    var k: usize = 0;
    while (k < segs) : (k += 1) {
        const ang = (2.0 * std.math.pi) * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(segs));
        pts[k] = .{ .x = center.x + r * @cos(ang), .y = center.y + r * @sin(ang) };
    }
    out.append(allocator, .{ .points = pts, .closed = true }) catch |err| {
        allocator.free(pts);
        return err;
    };
}

fn appendJoin(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(path.Subpath),
    p0: path.Point,
    p1: path.Point,
    p2: path.Point,
    hw: f32,
    join: svg.LineJoin,
    miter_limit: f32,
) !void {
    if (join == .round) {
        try appendDisc(allocator, out, p1, hw);
        return;
    }

    const dx1 = p1.x - p0.x;
    const dy1 = p1.y - p0.y;
    const l1 = @sqrt(dx1 * dx1 + dy1 * dy1);
    const dx2 = p2.x - p1.x;
    const dy2 = p2.y - p1.y;
    const l2 = @sqrt(dx2 * dx2 + dy2 * dy2);
    if (l1 < 1e-5 or l2 < 1e-5) return;

    const u1x = dx1 / l1;
    const u1y = dy1 / l1;
    const u2x = dx2 / l2;
    const u2y = dy2 / l2;
    const cross = u1x * u2y - u1y * u2x;
    if (@abs(cross) < 1e-4) return;

    const sign: f32 = if (cross > 0.0) -1.0 else 1.0;
    const n1 = path.Point{ .x = -u1y * hw * sign, .y = u1x * hw * sign };
    const n2 = path.Point{ .x = -u2y * hw * sign, .y = u2x * hw * sign };
    const a = path.Point{ .x = p1.x + n1.x, .y = p1.y + n1.y };
    const b = path.Point{ .x = p1.x + n2.x, .y = p1.y + n2.y };

    if (join == .miter) {
        const dot = std.math.clamp(u1x * u2x + u1y * u2y, -1.0, 1.0);
        const half_sin = @sqrt(@max(0.0, (1.0 + dot) * 0.5));
        if (half_sin > 1e-4 and (1.0 / half_sin) <= miter_limit) {
            const denom = u1x * u2y - u1y * u2x;
            if (@abs(denom) > 1e-5) {
                const t = ((b.x - a.x) * u2y - (b.y - a.y) * u2x) / denom;
                const m = path.Point{ .x = a.x + u1x * t, .y = a.y + u1y * t };
                const quad = try allocator.alloc(path.Point, 4);
                quad[0] = p1;
                quad[1] = a;
                quad[2] = m;
                quad[3] = b;
                out.append(allocator, .{ .points = quad, .closed = true }) catch |err| {
                    allocator.free(quad);
                    return err;
                };
                return;
            }
        }
    }

    const tri = try allocator.alloc(path.Point, 3);
    tri[0] = p1;
    tri[1] = a;
    tri[2] = b;
    out.append(allocator, .{ .points = tri, .closed = true }) catch |err| {
        allocator.free(tri);
        return err;
    };
}
