const std = @import("std");
const svg = @import("svg.zig");
const xml = @import("xml.zig");
const path = @import("path.zig");
const transform = @import("transform.zig");

pub const Image = struct {
    width: u32,
    height: u32,
    pixels: []u8,
    allocator: std.mem.Allocator,

    pub fn deinit(self: *Image) void {
        self.allocator.free(self.pixels);
    }

    pub fn getPixel(self: Image, x: u32, y: u32) svg.Color {
        if (x >= self.width or y >= self.height) return svg.Color.transparent;
        const idx = (@as(usize, y) * @as(usize, self.width) + @as(usize, x)) * 4;
        return .{
            .r = self.pixels[idx],
            .g = self.pixels[idx + 1],
            .b = self.pixels[idx + 2],
            .a = self.pixels[idx + 3],
        };
    }
};

const BBox = struct {
    min_x: f32,
    min_y: f32,
    max_x: f32,
    max_y: f32,

    fn width(self: BBox) f32 {
        return self.max_x - self.min_x;
    }

    fn height(self: BBox) f32 {
        return self.max_y - self.min_y;
    }
};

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

const RenderContext = struct {
    allocator: std.mem.Allocator,
    doc: *const svg.Document,
    image: *Image,
    limits: svg.Limits,
    cov_buf: []f32,
    edges: std.ArrayList(Edge) = .empty,
    crossings: std.ArrayList(Crossing) = .empty,
    use_stack: std.ArrayList(usize) = .empty,
    render_ops: usize = 0,

    fn deinit(self: *RenderContext) void {
        self.allocator.free(self.cov_buf);
        self.edges.deinit(self.allocator);
        self.crossings.deinit(self.allocator);
        self.use_stack.deinit(self.allocator);
    }
};

pub fn render(
    allocator: std.mem.Allocator,
    doc: *const svg.Document,
    out_width: ?u32,
    out_height: ?u32,
    limits: svg.Limits,
) svg.SvgError!Image {
    const w: u32 = out_width orelse @max(1, @as(u32, @intFromFloat(@ceil(doc.width))));
    const h: u32 = out_height orelse @max(1, @as(u32, @intFromFloat(@ceil(doc.height))));

    if (w == 0 or h == 0 or w > limits.max_width or h > limits.max_height) {
        return error.DimensionLimitExceeded;
    }

    const byte_count = std.math.mul(usize, @as(usize, w) * @as(usize, h), 4) catch return error.DimensionLimitExceeded;
    const pixels = try allocator.alloc(u8, byte_count);
    errdefer allocator.free(pixels);
    @memset(pixels, 0);

    var image = Image{
        .width = w,
        .height = h,
        .pixels = pixels,
        .allocator = allocator,
    };

    const cov_buf = try allocator.alloc(f32, w);
    var ctx = RenderContext{
        .allocator = allocator,
        .doc = doc,
        .image = &image,
        .limits = limits,
        .cov_buf = cov_buf,
    };
    defer ctx.deinit();

    const fw: f32 = @floatFromInt(w);
    const fh: f32 = @floatFromInt(h);
    const root_matrix = if (doc.view_box) |vb|
        doc.preserve_aspect_ratio.computeMatrix(vb, fw, fh)
    else
        transform.Matrix.scale(fw / @max(1.0, doc.width), fh / @max(1.0, doc.height));

    const root_node = doc.xml_doc.nodes[doc.root_idx];
    const base_pres = svg.Presentation.inherit(.{}, root_node);
    const root_opacity = base_pres.opacity;

    var child_opt = root_node.first_child;
    while (child_opt) |cidx| : (child_opt = doc.xml_doc.nodes[cidx].next_sibling) {
        try renderNode(&ctx, cidx, root_matrix, base_pres, root_opacity, null, 0, 0);
    }

    return image;
}

fn renderNode(
    ctx: *RenderContext,
    node_idx: usize,
    parent_mat: transform.Matrix,
    parent_pres: svg.Presentation,
    parent_opacity: f32,
    inherited_clip: ?[]const u8,
    depth: usize,
    use_depth: usize,
) svg.SvgError!void {
    if (depth > ctx.limits.max_depth) return error.DepthLimitExceeded;
    if (use_depth > ctx.limits.max_use_depth) return error.UseDepthExceeded;
    if (ctx.render_ops >= ctx.limits.max_render_ops) return error.RenderOpLimitExceeded;
    ctx.render_ops += 1;

    const node = ctx.doc.xml_doc.nodes[node_idx];
    const tag = svg.localTag(node.tag);

    if (std.ascii.eqlIgnoreCase(tag, "defs") or
        std.ascii.eqlIgnoreCase(tag, "clipPath") or
        std.ascii.eqlIgnoreCase(tag, "linearGradient") or
        std.ascii.eqlIgnoreCase(tag, "radialGradient") or
        std.ascii.eqlIgnoreCase(tag, "stop") or
        std.ascii.eqlIgnoreCase(tag, "title") or
        std.ascii.eqlIgnoreCase(tag, "desc") or
        std.ascii.eqlIgnoreCase(tag, "metadata"))
    {
        return;
    }

    const local_mat = if (node.getAttr("transform")) |t|
        transform.Matrix.parseList(t)
    else
        transform.Matrix.identity;
    const mat = parent_mat.multiply(local_mat);
    const pres = svg.Presentation.inherit(parent_pres, node);
    const opacity = std.math.clamp(parent_opacity * pres.opacity, 0.0, 1.0);
    const active_clip = pres.clip_path orelse inherited_clip;

    if (std.ascii.eqlIgnoreCase(tag, "g") or std.ascii.eqlIgnoreCase(tag, "svg")) {
        var child_opt = node.first_child;
        while (child_opt) |cidx| : (child_opt = ctx.doc.xml_doc.nodes[cidx].next_sibling) {
            try renderNode(ctx, cidx, mat, pres, opacity, active_clip, depth + 1, use_depth);
        }
        return;
    }

    if (std.ascii.eqlIgnoreCase(tag, "use")) {
        const href = node.getAttr("href") orelse node.getAttr("xlink:href") orelse return;
        if (href.len < 2 or href[0] != '#') return;
        const target_idx = ctx.doc.getNodeById(href[1..]) orelse return;
        for (ctx.use_stack.items) |active| {
            if (active == target_idx) return error.UseCycleDetected;
        }
        try ctx.use_stack.append(ctx.allocator, target_idx);
        defer _ = ctx.use_stack.pop();

        const tx = attrLength(node, "x", 0.0);
        const ty = attrLength(node, "y", 0.0);
        const use_mat = mat.multiply(transform.Matrix.translate(tx, ty));
        try renderNode(ctx, target_idx, use_mat, pres, opacity, active_clip, depth + 1, use_depth + 1);
        return;
    }

    const subpaths = (try buildShapeSubpaths(ctx.allocator, node, ctx.limits.pathLimits())) orelse return;
    defer path.freeSubpaths(ctx.allocator, subpaths);
    if (subpaths.len == 0) return;

    const clip_mask: ?[]u8 = if (active_clip) |cid|
        try buildClipMask(ctx, cid, mat)
    else
        null;
    defer if (clip_mask) |m| ctx.allocator.free(m);

    const bbox = computeLocalBBox(subpaths);

    // Fill pass
    if (pres.fill != .none and opacity * pres.fill_opacity > 0.0) {
        try rasterizeSubpaths(
            ctx,
            subpaths,
            mat,
            pres.fill_rule,
            pres.fill,
            opacity * pres.fill_opacity,
            bbox,
            clip_mask,
        );
    }

    // Stroke pass
    if (pres.stroke != .none and pres.stroke_width > 0.0 and opacity * pres.stroke_opacity > 0.0) {
        const stroked = try expandStroke(ctx.allocator, subpaths, pres, ctx.limits.pathLimits());
        defer path.freeSubpaths(ctx.allocator, stroked);
        if (stroked.len > 0) {
            try rasterizeSubpaths(
                ctx,
                stroked,
                mat,
                .nonzero,
                pres.stroke,
                opacity * pres.stroke_opacity,
                bbox,
                clip_mask,
            );
        }
    }
}

fn buildShapeSubpaths(
    allocator: std.mem.Allocator,
    node: xml.Node,
    plimits: path.PathLimits,
) !?[]path.Subpath {
    const tag = svg.localTag(node.tag);
    if (std.ascii.eqlIgnoreCase(tag, "path")) {
        const d = node.getAttr("d") orelse return null;
        return path.parsePathData(allocator, d, plimits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
    }
    if (std.ascii.eqlIgnoreCase(tag, "rect")) {
        const x = attrLength(node, "x", 0.0);
        const y = attrLength(node, "y", 0.0);
        const w = attrLength(node, "width", 0.0);
        const h = attrLength(node, "height", 0.0);
        const rx = attrLength(node, "rx", 0.0);
        const ry = attrLength(node, "ry", 0.0);
        return path.buildRect(allocator, x, y, w, h, rx, ry, plimits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
    }
    if (std.ascii.eqlIgnoreCase(tag, "circle")) {
        const cx = attrLength(node, "cx", 0.0);
        const cy = attrLength(node, "cy", 0.0);
        const r = attrLength(node, "r", 0.0);
        return path.buildEllipse(allocator, cx, cy, r, r, plimits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
    }
    if (std.ascii.eqlIgnoreCase(tag, "ellipse")) {
        const cx = attrLength(node, "cx", 0.0);
        const cy = attrLength(node, "cy", 0.0);
        const rx = attrLength(node, "rx", 0.0);
        const ry = attrLength(node, "ry", 0.0);
        return path.buildEllipse(allocator, cx, cy, rx, ry, plimits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
    }
    if (std.ascii.eqlIgnoreCase(tag, "line")) {
        const x1 = attrLength(node, "x1", 0.0);
        const y1 = attrLength(node, "y1", 0.0);
        const x2 = attrLength(node, "x2", 0.0);
        const y2 = attrLength(node, "y2", 0.0);
        return path.buildLine(allocator, x1, y1, x2, y2, plimits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
    }
    if (std.ascii.eqlIgnoreCase(tag, "polyline")) {
        const pts = node.getAttr("points") orelse return null;
        return path.buildPoly(allocator, pts, false, plimits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
    }
    if (std.ascii.eqlIgnoreCase(tag, "polygon")) {
        const pts = node.getAttr("points") orelse return null;
        return path.buildPoly(allocator, pts, true, plimits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
    }
    return null;
}

fn buildClipMask(ctx: *RenderContext, clip_id: []const u8, mat: transform.Matrix) !?[]u8 {
    const clip_idx = ctx.doc.getNodeById(clip_id) orelse return null;
    const clip_node = ctx.doc.xml_doc.nodes[clip_idx];
    if (!std.ascii.eqlIgnoreCase(svg.localTag(clip_node.tag), "clipPath")) return null;

    const w = ctx.image.width;
    const h = ctx.image.height;
    const mask = try ctx.allocator.alloc(u8, @as(usize, w) * @as(usize, h));
    errdefer ctx.allocator.free(mask);
    @memset(mask, 0);

    const mask_pixels = try ctx.allocator.alloc(u8, @as(usize, w) * @as(usize, h) * 4);
    defer ctx.allocator.free(mask_pixels);
    @memset(mask_pixels, 0);

    var mask_img = Image{
        .width = w,
        .height = h,
        .pixels = mask_pixels,
        .allocator = ctx.allocator,
    };

    const orig_img = ctx.image;
    ctx.image = &mask_img;
    defer ctx.image = orig_img;

    const clip_mat = if (clip_node.getAttr("transform")) |t|
        mat.multiply(transform.Matrix.parseList(t))
    else
        mat;

    var child_opt = clip_node.first_child;
    while (child_opt) |cidx| : (child_opt = ctx.doc.xml_doc.nodes[cidx].next_sibling) {
        const cnode = ctx.doc.xml_doc.nodes[cidx];
        const cmat = if (cnode.getAttr("transform")) |t|
            clip_mat.multiply(transform.Matrix.parseList(t))
        else
            clip_mat;
        const sp = (try buildShapeSubpaths(ctx.allocator, cnode, ctx.limits.pathLimits())) orelse continue;
        defer path.freeSubpaths(ctx.allocator, sp);
        if (sp.len == 0) continue;
        const bbox = computeLocalBBox(sp);
        try rasterizeSubpaths(
            ctx,
            sp,
            cmat,
            .nonzero,
            .{ .color = svg.Color.white },
            1.0,
            bbox,
            null,
        );
    }

    var idx: usize = 0;
    while (idx < mask.len) : (idx += 1) {
        mask[idx] = mask_pixels[idx * 4 + 3];
    }
    return mask;
}

fn rasterizeSubpaths(
    ctx: *RenderContext,
    subpaths: []const path.Subpath,
    mat: transform.Matrix,
    fill_rule: svg.FillRule,
    paint: svg.Paint,
    opacity: f32,
    local_bbox: ?BBox,
    clip_mask: ?[]const u8,
) !void {
    ctx.edges.clearRetainingCapacity();

    var min_y: f32 = std.math.inf(f32);
    var max_y: f32 = -std.math.inf(f32);

    for (subpaths) |sp| {
        if (sp.points.len < 2) continue;
        const count = if (sp.closed) sp.points.len else sp.points.len - 1;
        var i: usize = 0;
        while (i < count) : (i += 1) {
            const p0 = mat.apply(sp.points[i]);
            const p1 = mat.apply(sp.points[(i + 1) % sp.points.len]);
            if (@abs(p1.y - p0.y) < 1e-6) continue;
            if (p0.y < p1.y) {
                try ctx.edges.append(ctx.allocator, .{ .x0 = p0.x, .y0 = p0.y, .x1 = p1.x, .y1 = p1.y, .dir = 1 });
                min_y = @min(min_y, p0.y);
                max_y = @max(max_y, p1.y);
            } else {
                try ctx.edges.append(ctx.allocator, .{ .x0 = p1.x, .y0 = p1.y, .x1 = p0.x, .y1 = p0.y, .dir = -1 });
                min_y = @min(min_y, p1.y);
                max_y = @max(max_y, p0.y);
            }
        }
    }

    if (ctx.edges.items.len == 0) return;

    const w: usize = ctx.image.width;
    const h: usize = ctx.image.height;
    const fw: f32 = @floatFromInt(w);

    const y_start: usize = @intFromFloat(std.math.clamp(@floor(min_y), 0.0, @as(f32, @floatFromInt(h))));
    const y_end: usize = @intFromFloat(std.math.clamp(@ceil(max_y), 0.0, @as(f32, @floatFromInt(h))));
    if (y_start >= y_end) return;

    const inv_mat = mat.inverse();
    const grad: ?svg.Gradient = switch (paint) {
        .url => |id| ctx.doc.getGradient(id),
        else => null,
    };
    const solid_color: svg.Color = switch (paint) {
        .color => |c| c,
        .url => svg.Color.transparent,
        .none => return,
    };
    if (paint == .url and (grad == null or grad.?.stops.len == 0)) return;

    const sub_samples: usize = 4;
    const sub_weight: f32 = 1.0 / @as(f32, @floatFromInt(sub_samples));

    var y = y_start;
    while (y < y_end) : (y += 1) {
        @memset(ctx.cov_buf, 0.0);

        var sy_idx: usize = 0;
        while (sy_idx < sub_samples) : (sy_idx += 1) {
            const sy = @as(f32, @floatFromInt(y)) + (@as(f32, @floatFromInt(sy_idx)) + 0.5) * sub_weight;
            ctx.crossings.clearRetainingCapacity();

            for (ctx.edges.items) |e| {
                if (sy >= e.y0 and sy < e.y1) {
                    const t = (sy - e.y0) / (e.y1 - e.y0);
                    const x = e.x0 + (e.x1 - e.x0) * t;
                    try ctx.crossings.append(ctx.allocator, .{ .x = x, .dir = e.dir });
                }
            }

            if (ctx.crossings.items.len < 2) continue;
            std.mem.sort(Crossing, ctx.crossings.items, {}, struct {
                fn lessThan(_: void, a: Crossing, b: Crossing) bool {
                    return a.x < b.x;
                }
            }.lessThan);

            var winding: i32 = 0;
            var ci: usize = 0;
            while (ci + 1 < ctx.crossings.items.len) : (ci += 1) {
                winding += ctx.crossings.items[ci].dir;
                const inside = switch (fill_rule) {
                    .nonzero => winding != 0,
                    .evenodd => (@mod(winding, 2) != 0),
                };
                if (!inside) continue;

                const x0 = std.math.clamp(ctx.crossings.items[ci].x, 0.0, fw);
                const x1 = std.math.clamp(ctx.crossings.items[ci + 1].x, 0.0, fw);
                if (x1 <= x0) continue;

                const ix0: usize = @intFromFloat(@floor(x0));
                const ix1: usize = @intFromFloat(@floor(x1));
                if (ix0 >= w) continue;

                if (ix0 == ix1) {
                    ctx.cov_buf[ix0] += (x1 - x0) * sub_weight;
                } else {
                    ctx.cov_buf[ix0] += (@as(f32, @floatFromInt(ix0 + 1)) - x0) * sub_weight;
                    var ix = ix0 + 1;
                    const stop_ix = @min(ix1, w);
                    while (ix < stop_ix) : (ix += 1) {
                        ctx.cov_buf[ix] += sub_weight;
                    }
                    if (ix1 < w) {
                        ctx.cov_buf[ix1] += (x1 - @as(f32, @floatFromInt(ix1))) * sub_weight;
                    }
                }
            }
        }

        const row_off = y * w;
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x: usize = 0;
        while (x < w) : (x += 1) {
            var cov = std.math.clamp(ctx.cov_buf[x], 0.0, 1.0);
            if (cov <= 1e-4) continue;
            if (clip_mask) |cm| {
                cov *= @as(f32, @floatFromInt(cm[row_off + x])) / 255.0;
                if (cov <= 1e-4) continue;
            }

            const sample_color = if (grad) |g|
                sampleGradient(g, @as(f32, @floatFromInt(x)) + 0.5, py, inv_mat, local_bbox)
            else
                solid_color;

            blendPixel(ctx.image.pixels, (row_off + x) * 4, sample_color, cov * opacity);
        }
    }
}

fn sampleGradient(
    g: svg.Gradient,
    dev_x: f32,
    dev_y: f32,
    inv_shape_mat: ?transform.Matrix,
    local_bbox: ?BBox,
) svg.Color {
    var pt = if (inv_shape_mat) |im| im.apply(.{ .x = dev_x, .y = dev_y }) else transform.Point{ .x = dev_x, .y = dev_y };

    if (g.units == .object_bounding_box) {
        if (local_bbox) |bb| {
            const bw = bb.width();
            const bh = bb.height();
            if (bw > 1e-5 and bh > 1e-5) {
                pt.x = (pt.x - bb.min_x) / bw;
                pt.y = (pt.y - bb.min_y) / bh;
            }
        }
    }

    if (g.transform.inverse()) |inv_g| {
        pt = inv_g.apply(pt);
    }

    const raw_t: f32 = switch (g.kind) {
        .linear => blk: {
            const dx = g.x2 - g.x1;
            const dy = g.y2 - g.y1;
            const denom = dx * dx + dy * dy;
            if (denom < 1e-8) break :blk 0.0;
            break :blk ((pt.x - g.x1) * dx + (pt.y - g.y1) * dy) / denom;
        },
        .radial => blk: {
            if (g.r <= 1e-5) break :blk 1.0;
            const dx = pt.x - g.cx;
            const dy = pt.y - g.cy;
            break :blk @sqrt(dx * dx + dy * dy) / g.r;
        },
    };

    const t: f32 = switch (g.spread) {
        .pad => std.math.clamp(raw_t, 0.0, 1.0),
        .repeat => raw_t - @floor(raw_t),
        .reflect => blk: {
            const m = raw_t - 2.0 * @floor(raw_t * 0.5);
            break :blk if (m <= 1.0) m else 2.0 - m;
        },
    };

    const stops = g.stops;
    if (stops.len == 0) return svg.Color.transparent;
    if (t <= stops[0].offset or stops.len == 1) return applyStopOpacity(stops[0]);
    if (t >= stops[stops.len - 1].offset) return applyStopOpacity(stops[stops.len - 1]);

    var i: usize = 0;
    while (i + 1 < stops.len) : (i += 1) {
        const s0 = stops[i];
        const s1 = stops[i + 1];
        if (t >= s0.offset and t <= s1.offset) {
            const span = s1.offset - s0.offset;
            const u = if (span > 1e-6) (t - s0.offset) / span else 0.0;
            const c0 = applyStopOpacity(s0);
            const c1 = applyStopOpacity(s1);
            return .{
                .r = lerpU8(c0.r, c1.r, u),
                .g = lerpU8(c0.g, c1.g, u),
                .b = lerpU8(c0.b, c1.b, u),
                .a = lerpU8(c0.a, c1.a, u),
            };
        }
    }
    return applyStopOpacity(stops[stops.len - 1]);
}

fn applyStopOpacity(s: svg.GradientStop) svg.Color {
    return .{
        .r = s.color.r,
        .g = s.color.g,
        .b = s.color.b,
        .a = @intFromFloat(std.math.round(@as(f32, @floatFromInt(s.color.a)) * s.opacity)),
    };
}

fn lerpU8(a: u8, b: u8, t: f32) u8 {
    const fa: f32 = @floatFromInt(a);
    const fb: f32 = @floatFromInt(b);
    return @intFromFloat(std.math.round(std.math.clamp(fa + (fb - fa) * t, 0.0, 255.0)));
}

fn blendPixel(pixels: []u8, off: usize, src: svg.Color, factor: f32) void {
    const sa = (@as(f32, @floatFromInt(src.a)) / 255.0) * std.math.clamp(factor, 0.0, 1.0);
    if (sa <= 1e-4) return;

    const sr = @as(f32, @floatFromInt(src.r)) / 255.0;
    const sg = @as(f32, @floatFromInt(src.g)) / 255.0;
    const sb = @as(f32, @floatFromInt(src.b)) / 255.0;

    const da = @as(f32, @floatFromInt(pixels[off + 3])) / 255.0;
    const dr = @as(f32, @floatFromInt(pixels[off])) / 255.0;
    const dg = @as(f32, @floatFromInt(pixels[off + 1])) / 255.0;
    const db = @as(f32, @floatFromInt(pixels[off + 2])) / 255.0;

    const out_a = sa + da * (1.0 - sa);
    if (out_a <= 1e-5) {
        pixels[off] = 0;
        pixels[off + 1] = 0;
        pixels[off + 2] = 0;
        pixels[off + 3] = 0;
        return;
    }

    const out_r = (sr * sa + dr * da * (1.0 - sa)) / out_a;
    const out_g = (sg * sa + dg * da * (1.0 - sa)) / out_a;
    const out_b = (sb * sa + db * da * (1.0 - sa)) / out_a;

    pixels[off] = @intFromFloat(std.math.round(std.math.clamp(out_r, 0.0, 1.0) * 255.0));
    pixels[off + 1] = @intFromFloat(std.math.round(std.math.clamp(out_g, 0.0, 1.0) * 255.0));
    pixels[off + 2] = @intFromFloat(std.math.round(std.math.clamp(out_b, 0.0, 1.0) * 255.0));
    pixels[off + 3] = @intFromFloat(std.math.round(std.math.clamp(out_a, 0.0, 1.0) * 255.0));
}

fn expandStroke(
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

fn computeLocalBBox(subpaths: []const path.Subpath) ?BBox {
    var found = false;
    var bb = BBox{
        .min_x = std.math.inf(f32),
        .min_y = std.math.inf(f32),
        .max_x = -std.math.inf(f32),
        .max_y = -std.math.inf(f32),
    };
    for (subpaths) |sp| {
        for (sp.points) |p| {
            found = true;
            bb.min_x = @min(bb.min_x, p.x);
            bb.min_y = @min(bb.min_y, p.y);
            bb.max_x = @max(bb.max_x, p.x);
            bb.max_y = @max(bb.max_y, p.y);
        }
    }
    return if (found) bb else null;
}

fn attrLength(node: xml.Node, name: []const u8, default: f32) f32 {
    const raw = node.getAttr(name) orelse return default;
    return svg.parseLength(raw) orelse default;
}
