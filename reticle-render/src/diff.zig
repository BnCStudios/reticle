const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");
const transform = @import("transform.zig");
const stacking = @import("stacking.zig");
const raster = @import("raster.zig");
const clip_state = @import("clip_state.zig");
const page_mod = @import("page.zig");
const framebuffer = @import("framebuffer.zig");
const gradient_stops = @import("gradient_stops.zig");
const corner_radii = @import("corner_radii.zig");
const filters = @import("filters.zig");
const paint_fill = @import("paint_fill.zig");
const background_image = @import("background_image.zig");
const image_fit = @import("image_fit.zig");
const Percentages = @import("percentages.zig").Percentages;

pub const max_dirty_rects: usize = 16;

/// Integer pixel-aligned dirty rectangle `[x0, x1) x [y0, y1)`.
pub const DirtyRect = struct {
    x0: i32 = 0,
    y0: i32 = 0,
    x1: i32 = 0,
    y1: i32 = 0,

    pub const empty: DirtyRect = .{};

    pub fn full(w: u32, h: u32) DirtyRect {
        return .{ .x0 = 0, .y0 = 0, .x1 = @intCast(w), .y1 = @intCast(h) };
    }

    pub fn isEmpty(self: DirtyRect) bool {
        return self.x0 >= self.x1 or self.y0 >= self.y1;
    }

    pub fn width(self: DirtyRect) u32 {
        if (self.isEmpty()) return 0;
        return @intCast(self.x1 - self.x0);
    }

    pub fn height(self: DirtyRect) u32 {
        if (self.isEmpty()) return 0;
        return @intCast(self.y1 - self.y0);
    }

    pub fn area(self: DirtyRect) u64 {
        return @as(u64, self.width()) * @as(u64, self.height());
    }

    pub fn eql(a: DirtyRect, b: DirtyRect) bool {
        if (a.isEmpty() and b.isEmpty()) return true;
        return a.x0 == b.x0 and a.y0 == b.y0 and a.x1 == b.x1 and a.y1 == b.y1;
    }

    pub fn fromRect(r: layout_mod.Rect) DirtyRect {
        if (!std.math.isFinite(r.x) or !std.math.isFinite(r.y) or
            !std.math.isFinite(r.w) or !std.math.isFinite(r.h) or
            r.w <= 0.0 or r.h <= 0.0)
        {
            return empty;
        }
        const fx0 = std.math.clamp(@floor(r.x), -1_000_000.0, 1_000_000.0);
        const fy0 = std.math.clamp(@floor(r.y), -1_000_000.0, 1_000_000.0);
        const fx1 = std.math.clamp(@ceil(r.x + r.w), -1_000_000.0, 1_000_000.0);
        const fy1 = std.math.clamp(@ceil(r.y + r.h), -1_000_000.0, 1_000_000.0);
        return .{
            .x0 = @intFromFloat(fx0),
            .y0 = @intFromFloat(fy0),
            .x1 = @intFromFloat(fx1),
            .y1 = @intFromFloat(fy1),
        };
    }

    pub fn expand(self: DirtyRect, pad: i32) DirtyRect {
        if (self.isEmpty()) return empty;
        const p = @max(0, pad);
        return .{
            .x0 = self.x0 -| p,
            .y0 = self.y0 -| p,
            .x1 = self.x1 +| p,
            .y1 = self.y1 +| p,
        };
    }

    pub fn intersect(a: DirtyRect, b: DirtyRect) DirtyRect {
        const res: DirtyRect = .{
            .x0 = @max(a.x0, b.x0),
            .y0 = @max(a.y0, b.y0),
            .x1 = @min(a.x1, b.x1),
            .y1 = @min(a.y1, b.y1),
        };
        return if (res.isEmpty()) empty else res;
    }

    pub fn unite(a: DirtyRect, b: DirtyRect) DirtyRect {
        if (a.isEmpty()) return b;
        if (b.isEmpty()) return a;
        return .{
            .x0 = @min(a.x0, b.x0),
            .y0 = @min(a.y0, b.y0),
            .x1 = @max(a.x1, b.x1),
            .y1 = @max(a.y1, b.y1),
        };
    }

    pub fn intersectsOrTouches(a: DirtyRect, b: DirtyRect) bool {
        if (a.isEmpty() or b.isEmpty()) return false;
        return a.x0 <= b.x1 and b.x0 <= a.x1 and a.y0 <= b.y1 and b.y0 <= a.y1;
    }

    pub fn toIntClip(self: DirtyRect) clip_state.IntClip {
        return .{ .x0 = self.x0, .y0 = self.y0, .x1 = self.x1, .y1 = self.y1 };
    }
};

/// Bounded, deterministic set of non-overlapping dirty rectangles.
pub const DirtyRegion = struct {
    rects: [max_dirty_rects]DirtyRect = @splat(DirtyRect.empty),
    len: usize = 0,
    full_repaint: bool = false,

    pub fn isEmpty(self: *const DirtyRegion) bool {
        return !self.full_repaint and self.len == 0;
    }

    pub fn slice(self: *const DirtyRegion) []const DirtyRect {
        return self.rects[0..self.len];
    }

    pub fn boundingRect(self: *const DirtyRegion) DirtyRect {
        var acc = DirtyRect.empty;
        for (self.rects[0..self.len]) |r| {
            acc = acc.unite(r);
        }
        return acc;
    }

    pub fn totalArea(self: *const DirtyRegion) u64 {
        var sum: u64 = 0;
        for (self.rects[0..self.len]) |r| {
            sum += r.area();
        }
        return sum;
    }

    /// Adds a dirty rectangle clamped to `viewport`, merging any overlapping or
    /// adjacent rectangles so the resulting set stays pairwise disjoint and bounded.
    pub fn addRect(self: *DirtyRegion, raw: DirtyRect, viewport: DirtyRect) void {
        if (self.full_repaint) return;
        var cur = raw.intersect(viewport);
        if (cur.isEmpty()) return;

        // Iteratively merge any existing rect that overlaps or touches `cur`.
        var merged = true;
        while (merged) {
            merged = false;
            var i: usize = 0;
            while (i < self.len) {
                if (self.rects[i].intersectsOrTouches(cur)) {
                    cur = cur.unite(self.rects[i]);
                    // Remove entry i by shifting left to preserve deterministic order.
                    var j = i;
                    while (j + 1 < self.len) : (j += 1) {
                        self.rects[j] = self.rects[j + 1];
                    }
                    self.len -= 1;
                    merged = true;
                } else {
                    i += 1;
                }
            }
        }

        if (self.len < max_dirty_rects) {
            self.rects[self.len] = cur;
            self.len += 1;
            return;
        }

        // Capacity reached: merge `cur` with the existing rect that minimizes union area increase.
        var best_idx: usize = 0;
        var best_cost: u64 = std.math.maxInt(u64);
        for (self.rects[0..self.len], 0..) |existing, idx| {
            const u_area = existing.unite(cur).area();
            const cost = u_area -| (existing.area() + cur.area());
            if (cost < best_cost) {
                best_cost = cost;
                best_idx = idx;
            }
        }
        const combined = self.rects[best_idx].unite(cur);
        // Remove best_idx and re-insert via recursive merge (bounded because len decreased).
        var j = best_idx;
        while (j + 1 < self.len) : (j += 1) {
            self.rects[j] = self.rects[j + 1];
        }
        self.len -= 1;
        self.addRect(combined, viewport);
    }
};

/// Result of deterministic display-list diffing between two `PageContext` frames.
pub const DisplayListDiff = struct {
    dirty: DirtyRegion = .{},
    changed_commands: usize = 0,
    added_commands: usize = 0,
    removed_commands: usize = 0,
    unchanged_commands: usize = 0,

    pub fn hasChanges(self: *const DisplayListDiff) bool {
        return !self.dirty.isEmpty() or self.changed_commands > 0 or
            self.added_commands > 0 or self.removed_commands > 0;
    }
};

const PaintFingerprint = struct {
    hash: u64,
    bounds: DirtyRect,
    /// The end of a group with a surface of its own. It paints nothing new, but
    /// where it stands says which commands are composited together.
    group_end: bool = false,

    fn same(a: PaintFingerprint, b: PaintFingerprint) bool {
        return a.hash == b.hash and a.group_end == b.group_end and (a.group_end or a.bounds.eql(b.bounds));
    }
};

const DiffLayerEntry = struct {
    opacity: f32 = 1.0,
    /// Of every property of this group and of those around it.
    hash: u64 = fnv_offset,
    surface: bool = false,
    filter_pad: i32 = 0,
    /// Whether this group or one around it paints beyond its content.
    spreads: bool = false,
    clip: DirtyRect,
    painted: DirtyRect = .empty,
};

const DiffClipEntry = struct {
    bounds: DirtyRect,
    hash: u64,
};

/// Computes a deterministic display-list diff and dirty-rect invalidation region
/// between `prev` and `next` for a viewport of `(viewport_w, viewport_h)`.
pub fn diffDisplayLists(
    allocator: std.mem.Allocator,
    prev: *const page_mod.PageContext,
    next: *const page_mod.PageContext,
    viewport_w: u32,
    viewport_h: u32,
) std.mem.Allocator.Error!DisplayListDiff {
    const viewport = DirtyRect.full(viewport_w, viewport_h);
    var result: DisplayListDiff = .{};
    if (viewport.isEmpty()) return result;
    // Colours round differently on the root group's own surface, on the whole page.
    result.dirty.full_repaint = raster.blendsAtRoot(prev) != raster.blendsAtRoot(next);

    var prev_fps = try buildFingerprints(allocator, prev, viewport);
    defer prev_fps.deinit(allocator);
    var next_fps = try buildFingerprints(allocator, next, viewport);
    defer next_fps.deinit(allocator);

    const a = prev_fps.items;
    const b = next_fps.items;

    // 1. Strip matching prefix.
    var prefix: usize = 0;
    while (prefix < a.len and prefix < b.len and
        a[prefix].same(b[prefix]))
    {
        prefix += 1;
    }

    // 2. Strip matching suffix.
    var suffix: usize = 0;
    while (suffix < (a.len - prefix) and suffix < (b.len - prefix)) {
        const ai = a.len - 1 - suffix;
        const bi = b.len - 1 - suffix;
        if (a[ai].same(b[bi])) {
            suffix += 1;
        } else {
            break;
        }
    }

    result.unchanged_commands = prefix + suffix;

    const a_mid = a[prefix .. a.len - suffix];
    const b_mid = b[prefix .. b.len - suffix];

    if (a_mid.len == 0 and b_mid.len == 0) {
        return result;
    }

    // 3. If both middle slices have equal length, compare element-by-element so
    //    unchanged commands between two in-place mutated nodes stay clean.
    if (a_mid.len == b_mid.len) {
        for (a_mid, b_mid) |pa, pb| {
            if (pa.same(pb)) {
                result.unchanged_commands += 1;
            } else {
                result.changed_commands += 1;
                result.dirty.addRect(pa.bounds, viewport);
                result.dirty.addRect(pb.bounds, viewport);
            }
        }
    } else {
        const common = @min(a_mid.len, b_mid.len);
        result.changed_commands = common;
        if (b_mid.len > a_mid.len) {
            result.added_commands = b_mid.len - a_mid.len;
        } else {
            result.removed_commands = a_mid.len - b_mid.len;
        }
        for (a_mid) |pa| {
            result.dirty.addRect(pa.bounds, viewport);
        }
        for (b_mid) |pb| {
            result.dirty.addRect(pb.bounds, viewport);
        }
    }

    // If dirty area covers >= 85% of viewport, coalesce to full repaint.
    const vp_area = viewport.area();
    if (vp_area > 0 and result.dirty.totalArea() * 100 >= vp_area * 85) {
        result.dirty.full_repaint = true;
    }

    return result;
}

/// Incrementally repaints only the invalidated rectangles in `dirty` into `fb`.
/// Guarantees bit-exact pixel parity with a full `raster.rasterize` pass.
pub fn rasterizeDirty(
    page: *const page_mod.PageContext,
    fb: *framebuffer.Framebuffer,
    clear_color: layout_mod.Color,
    dirty: *const DirtyRegion,
) framebuffer.RasterError!void {
    if (dirty.isEmpty()) return;
    if (dirty.full_repaint) {
        return raster.rasterize(page, fb, clear_color);
    }
    const reach = filterReach(page);
    for (dirty.slice()) |r| {
        if (r.isEmpty()) continue;
        const source = r.expand(reach).intersect(.full(fb.width, fb.height));
        if (source.eql(r)) {
            try raster.rasterizeClipped(page, fb, clear_color, r.toIntClip());
        } else {
            try rasterizeWithin(page, fb, clear_color, r, source);
        }
    }
}

/// Repaints `r` from the content of the larger `source`, which a filter needs.
fn rasterizeWithin(
    page: *const page_mod.PageContext,
    fb: *framebuffer.Framebuffer,
    clear_color: layout_mod.Color,
    r: DirtyRect,
    source: DirtyRect,
) framebuffer.RasterError!void {
    const stride = @as(usize, fb.width) * 4;
    const start = @as(usize, @intCast(source.x0)) * 4;
    const row_len = @as(usize, source.width()) * 4;
    const top: usize = @intCast(source.y0);
    const saved = try fb.allocator.alloc(u8, row_len * source.height());
    defer fb.allocator.free(saved);
    for (0..source.height()) |i| @memcpy(saved[i * row_len ..][0..row_len], fb.pixels[(top + i) * stride + start ..][0..row_len]);
    defer for (0..source.height()) |i| {
        const row = fb.pixels[(top + i) * stride + start ..][0..row_len];
        const old = saved[i * row_len ..][0..row_len];
        const y = source.y0 + @as(i32, @intCast(i));
        if (y < r.y0 or y >= r.y1) {
            @memcpy(row, old);
            continue;
        }
        const left = @as(usize, @intCast(r.x0 - source.x0)) * 4;
        const right = @as(usize, @intCast(r.x1 - source.x0)) * 4;
        @memcpy(row[0..left], old[0..left]);
        @memcpy(row[right..], old[right..]);
    };
    try raster.rasterizeClipped(page, fb, clear_color, source.toIntClip());
}

/// How far filters move content at most.
fn filterReach(page: *const page_mod.PageContext) i32 {
    var pads: [raster.max_opacity_depth]i32 = undefined;
    var len: usize = 1;
    pads[0] = 0;
    var most: i32 = 0;
    for (page.render_list.commands.items) |cmd| switch (cmd.kind) {
        .push_layer => if (len < pads.len) {
            pads[len] = pads[len - 1] +| cmd.filters.extraPadPx();
            most = @max(most, pads[len]);
            len += 1;
        },
        .pop_layer => if (len > 1) {
            len -= 1;
        },
        else => {},
    };
    return most;
}

fn buildFingerprints(
    allocator: std.mem.Allocator,
    page: *const page_mod.PageContext,
    viewport: DirtyRect,
) std.mem.Allocator.Error!std.ArrayList(PaintFingerprint) {
    var out: std.ArrayList(PaintFingerprint) = .empty;
    errdefer out.deinit(allocator);

    var xform_stack: [raster.max_transform_depth]transform.Affine2D = undefined;
    var xform_len: usize = 1;
    xform_stack[0] = transform.Affine2D.identity;

    var clip_stack: [raster.max_clip_depth]DiffClipEntry = undefined;
    var clip_len: usize = 1;
    clip_stack[0] = .{ .bounds = viewport, .hash = 0 };

    var layer_stack: [raster.max_opacity_depth]DiffLayerEntry = undefined;
    var layer_len: usize = 1;
    layer_stack[0] = .{ .clip = viewport };

    const commands = page.render_list.commands.items;
    for (commands, 0..) |cmd, index| {
        const cur_xf = xform_stack[xform_len - 1];
        const cur_clip = clip_stack[clip_len - 1];
        const cur_layer = layer_stack[layer_len - 1];

        switch (cmd.kind) {
            .push_transform => {
                if (xform_len < xform_stack.len) {
                    xform_stack[xform_len] = cur_xf.multiply(cmd.matrix);
                    xform_len += 1;
                }
            },
            .pop_transform => {
                if (xform_len > 1) xform_len -= 1;
            },
            .push_clip => {
                if (clip_len < clip_stack.len) {
                    const aabb = cur_xf.transformRectBounds(if (keepsPixels(cur_xf)) paint_fill.snapToPixels(cmd.rect) else cmd.rect);
                    const next_bounds = cur_clip.bounds.intersect(DirtyRect.fromRect(aabb));
                    var h = cur_clip.hash;
                    hashRect(&h, cmd.rect);
                    hashAffine(&h, cur_xf);
                    if (page.nodeExtra(cmd.node_id)) |ex| {
                        if (!cmd.square_clip and !ex.corner_radii.isZero()) hashResolvedRadii(&h, ex.paddingRadii(cmd.rect));
                    }
                    clip_stack[clip_len] = .{ .bounds = next_bounds, .hash = h };
                    clip_len += 1;
                }
            },
            .pop_clip => {
                if (clip_len > 1) clip_len -= 1;
            },
            .push_layer => {
                if (layer_len < layer_stack.len) {
                    const surface = raster.needsSurface(page, commands[index..]);
                    const pad = cmd.filters.extraPadPx();
                    var h = cur_layer.hash;
                    hashF32(&h, cmd.opacity);
                    hashU8(&h, @backingInt(cmd.blend_mode));
                    hashFilters(&h, cmd.filters);
                    hashU8(&h, @intFromBool(cmd.isolate));
                    hashU8(&h, @intFromBool(surface));
                    layer_stack[layer_len] = .{
                        .opacity = cur_layer.opacity * std.math.clamp(cmd.opacity, 0.0, 1.0),
                        .hash = h,
                        .surface = surface,
                        .filter_pad = pad,
                        .spreads = cur_layer.spreads or pad > 0,
                        .clip = cur_clip.bounds,
                    };
                    layer_len += 1;
                }
            },
            .pop_layer => {
                if (layer_len > 1) {
                    layer_len -= 1;
                    layer_stack[layer_len - 1].painted = layer_stack[layer_len - 1].painted.unite(cur_layer.painted);
                    if (cur_layer.surface and !cur_layer.painted.isEmpty()) {
                        var h = cur_layer.hash;
                        hashU64(&h, cur_clip.hash);
                        try out.append(allocator, .{ .hash = h, .bounds = cur_layer.painted, .group_end = true });
                    }
                }
            },
            .hit_box => {},
            .fill_rect, .rounded_rect, .stroke_rect, .stroke_outline, .draw_text, .draw_image => {
                if (cur_layer.opacity <= 0.0 or cur_clip.bounds.isEmpty()) continue;

                const extra = page.nodeExtra(cmd.node_id);
                var bounds = computeCommandBounds(page, cmd, extra, cur_xf);
                // Expand conservatively by 2px for the antialiased fringe.
                bounds = bounds.expand(2).intersect(cur_clip.bounds);
                if (cur_layer.spreads) {
                    var i = layer_len;
                    while (i > 1) {
                        i -= 1;
                        const layer = layer_stack[i];
                        if (layer.filter_pad > 0) bounds = bounds.expand(layer.filter_pad).intersect(layer.clip);
                    }
                }
                if (bounds.isEmpty()) continue;
                const painted = &layer_stack[layer_len - 1].painted;
                painted.* = painted.unite(bounds);

                var h: u64 = fnv_offset;
                hashU8(&h, @backingInt(cmd.kind));
                hashRect(&h, cmd.rect);
                hashColor(&h, cmd.color);
                hashF32(&h, cmd.radius);
                hashF32(&h, cmd.stroke_width);
                inline for (.{ "top", "right", "bottom", "left" }) |side| hashU8(&h, @backingInt(@field(cmd.edges, side)));
                hashF32(&h, cmd.font.size);
                hashU32(&h, cmd.font.id);
                hashU32(&h, @intFromBool(cmd.font.rtl));
                hashF32(&h, cmd.font.letter_spacing);
                hashF32(&h, cmd.font.word_spacing);
                hashU32(&h, @backingInt(cmd.font.letters));
                hashU32(&h, @backingInt(cmd.line));
                hashU32(&h, page.font_serial);
                hashF32(&h, cmd.baseline);
                hashF32(&h, cmd.decoration_drop);
                hashBytes(&h, cmd.text);
                if (cmd.ellipsis_max_x) |ex| {
                    hashU8(&h, 1);
                    hashF32(&h, ex);
                } else {
                    hashU8(&h, 0);
                }
                hashAffine(&h, cur_xf);
                hashU64(&h, cur_clip.hash);
                hashU64(&h, cur_layer.hash);

                if (cmd.kind == .draw_image and cmd.image_id > 0) {
                    if (page.findImage(cmd.image_id)) |img| {
                        hashImage(&h, img);
                    }
                }
                if (extra) |ex| {
                    hashNodeExtra(&h, page, cmd.kind, ex);
                    const is_placed = ex.gradient_index != null or ex.bg_image.image_id > 0;
                    if (is_placed and cmd.node_id == page.tree.root) if (raster.canvasArea(page)) |area| {
                        inline for (.{ "x", "y", "w", "h" }) |side| hashF32(&h, @field(area, side));
                    };
                }

                try out.append(allocator, .{ .hash = h, .bounds = bounds });
            },
        }
    }

    return out;
}

/// The same decision as `TransformEntry.wholePixels`.
fn keepsPixels(xf: transform.Affine2D) bool {
    return (clip_state.TransformEntry{ .mat = xf }).wholePixels() != null;
}

fn computeCommandBounds(
    page: *const page_mod.PageContext,
    cmd: stacking.RenderCommand,
    extra: ?*const page_mod.NodePaintExtra,
    xf: transform.Affine2D,
) DirtyRect {
    // Everything but text is painted on whole pixels of its own coordinates.
    const box = if (cmd.kind == .draw_text) cmd.rect else paint_fill.snapToPixels(cmd.rect);
    var local = box;

    switch (cmd.kind) {
        .fill_rect, .rounded_rect => {
            if (extra) |ex| {
                const shadows = page.getShadows(ex.shadows);
                for (shadows) |sh| {
                    if (sh.inset or sh.color.a == 0) continue;
                    const blur_pad: f32 = if (sh.blur_radius > 0.0) @ceil(sh.blur_radius * 1.5) + 2.0 else 1.0;
                    const expand = @max(0.0, sh.spread_radius) + blur_pad;
                    const sr: layout_mod.Rect = .{
                        .x = box.x + sh.offset_x - expand,
                        .y = box.y + sh.offset_y - expand,
                        .w = box.w + 2.0 * expand,
                        .h = box.h + 2.0 * expand,
                    };
                    local = unionRectF(local, sr);
                }
            }
        },
        .stroke_outline => {
            const extent: f32 = if (extra) |ex|
                ex.outline.outerExtent()
            else
                @max(0.0, cmd.stroke_width);
            if (extent > 0.0) {
                local = .{
                    .x = box.x - extent,
                    .y = box.y - extent,
                    .w = box.w + 2.0 * extent,
                    .h = box.h + 2.0 * extent,
                };
            }
        },
        .draw_text => {
            // Text ascenders/descenders and text-shadows can extend slightly beyond line box.
            var pad_x: f32 = @max(2.0, cmd.font.size * 0.5);
            var pad_y: f32 = @max(2.0, cmd.font.size * 0.5);
            if (std.math.isFinite(cmd.decoration_drop)) pad_y += @abs(cmd.decoration_drop);
            if (extra) |ex| {
                const tshadows = page.getTextShadows(ex.text_shadows);
                for (tshadows) |ts| {
                    const bp = @abs(ts.blur_radius) * 1.5 + 2.0;
                    pad_x = @max(pad_x, @abs(ts.offset_x) + bp);
                    pad_y = @max(pad_y, @abs(ts.offset_y) + bp);
                }
            }
            local = .{
                .x = box.x - pad_x,
                .y = box.y - pad_y,
                .w = box.w + 2.0 * pad_x,
                .h = box.h + 2.0 * pad_y,
            };
        },
        else => {},
    }

    const screen = if (xf.isIdentity()) local else xf.transformRectBounds(local);
    return DirtyRect.fromRect(screen);
}

fn unionRectF(a: layout_mod.Rect, b: layout_mod.Rect) layout_mod.Rect {
    const x0 = @min(a.x, b.x);
    const y0 = @min(a.y, b.y);
    const x1 = @max(a.x + a.w, b.x + b.w);
    const y1 = @max(a.y + a.h, b.y + b.h);
    return .{ .x = x0, .y = y0, .w = @max(0.0, x1 - x0), .h = @max(0.0, y1 - y0) };
}

const fnv_offset: u64 = 14695981039346656037;
const fnv_prime: u64 = 1099511628211;

fn hashU8(h: *u64, v: u8) void {
    h.* ^= v;
    h.* *%= fnv_prime;
}

fn hashBytes(h: *u64, bytes: []const u8) void {
    hashU64(h, bytes.len);
    for (bytes) |b| hashU8(h, b);
}

fn hashU32(h: *u64, v: u32) void {
    hashU8(h, @truncate(v));
    hashU8(h, @truncate(v >> 8));
    hashU8(h, @truncate(v >> 16));
    hashU8(h, @truncate(v >> 24));
}

fn hashU64(h: *u64, v: u64) void {
    hashU32(h, @truncate(v));
    hashU32(h, @truncate(v >> 32));
}

fn hashF32(h: *u64, v: f32) void {
    // Normalize -0.0 to +0.0 and NaN to a canonical sentinel for determinism.
    const bits: u32 = if (!std.math.isFinite(v))
        0x7fc0_0000
    else if (v == 0.0)
        0
    else
        @bitCast(v);
    hashU32(h, bits);
}

fn hashColor(h: *u64, c: layout_mod.Color) void {
    hashU8(h, c.r);
    hashU8(h, c.g);
    hashU8(h, c.b);
    hashU8(h, c.a);
}

fn hashOptColor(h: *u64, oc: ?layout_mod.Color) void {
    if (oc) |c| {
        hashU8(h, 1);
        hashColor(h, c);
    } else {
        hashU8(h, 0);
    }
}

fn hashRect(h: *u64, r: layout_mod.Rect) void {
    hashF32(h, r.x);
    hashF32(h, r.y);
    hashF32(h, r.w);
    hashF32(h, r.h);
}

fn hashAffine(h: *u64, m: transform.Affine2D) void {
    hashF32(h, m.a);
    hashF32(h, m.b);
    hashF32(h, m.c);
    hashF32(h, m.d);
    hashF32(h, m.e);
    hashF32(h, m.f);
}

fn hashStopPos(h: *u64, sp: gradient_stops.StopPosition) void {
    switch (sp) {
        .auto => hashU8(h, 0),
        .percent => |v| {
            hashU8(h, 1);
            hashF32(h, v);
        },
        .px => |v| {
            hashU8(h, 2);
            hashF32(h, v);
        },
    }
}

fn hashCornerRadii(h: *u64, cr: corner_radii.CornerRadiiSpec) void {
    const corners = [4]corner_radii.CornerSpec{ cr.tl, cr.tr, cr.br, cr.bl };
    for (corners) |c| {
        hashF32(h, c.x.value);
        hashF32(h, c.y.value);
        hashU8(h, if (c.x.is_percent) 1 else 0);
        hashU8(h, if (c.y.is_percent) 1 else 0);
    }
}

fn hashResolvedRadii(h: *u64, radii: corner_radii.ResolvedCornerRadii) void {
    for ([_]f32{ radii.tl_x, radii.tl_y, radii.tr_x, radii.tr_y, radii.br_x, radii.br_y, radii.bl_x, radii.bl_y }) |r| hashF32(h, r);
}

fn hashFilters(h: *u64, fl: filters.FilterList) void {
    hashU8(h, fl.len);
    for (fl.ops[0..fl.len]) |op| {
        hashU8(h, @backingInt(op));
        switch (op) {
            .blur => |v| hashF32(h, v),
            .brightness => |v| hashF32(h, v),
            .contrast => |v| hashF32(h, v),
            .grayscale => |v| hashF32(h, v),
            .opacity => |v| hashF32(h, v),
            .drop_shadow => |ds| {
                hashF32(h, ds.offset_x);
                hashF32(h, ds.offset_y);
                hashF32(h, ds.blur_radius);
                hashColor(h, ds.color);
            },
        }
    }
}

fn hashImage(h: *u64, img: *const page_mod.DecodedImage) void {
    hashU32(h, img.width);
    hashU32(h, img.height);
    if (img.later) |later| return hashU64(h, later.hash);
    // Bounded stride sample for large images, full hash for small images.
    if (img.pixels.len <= 16384) {
        hashBytes(h, img.pixels);
    } else {
        hashU64(h, img.pixels.len);
        const step = img.pixels.len / 4096;
        var i: usize = 0;
        while (i < img.pixels.len) : (i += step) {
            hashU8(h, img.pixels[i]);
        }
    }
}

fn hashBackground(h: *u64, page: *const page_mod.PageContext, layer: page_mod.BackgroundLayer, rendering: image_fit.ImageRendering) void {
    if (layer.gradient_index) |gi| {
        hashU8(h, 1);
        if (page.getGradient(gi)) |grad| {
            switch (grad.*) {
                .linear => |lg| {
                    hashU8(h, 1);
                    switch (lg.direction) {
                        .angle_rad => |a| {
                            hashU8(h, 1);
                            hashF32(h, a);
                        },
                        .to_corner => |sc| {
                            hashU8(h, 2);
                            hashU8(h, @backingInt(sc));
                        },
                    }
                    hashU8(h, if (lg.repeating) 1 else 0);
                    hashU8(h, lg.stop_count);
                    for (lg.stops[0..lg.stop_count]) |st| {
                        hashColor(h, st.color);
                        switch (st.pos) {
                            .auto => hashU8(h, 0),
                            .percent => |v| {
                                hashU8(h, 1);
                                hashF32(h, v);
                            },
                            .px => |v| {
                                hashU8(h, 2);
                                hashF32(h, v);
                            },
                        }
                    }
                },
                .radial => |rg| {
                    hashU8(h, 2);
                    hashU8(h, @backingInt(rg.shape));
                    hashU8(h, @backingInt(rg.size));
                    switch (rg.size) {
                        .extent => |e| hashU8(h, @backingInt(e)),
                        .explicit_circle => |r| hashStopPos(h, r),
                        .explicit_ellipse => |e| {
                            hashStopPos(h, e.rx);
                            hashStopPos(h, e.ry);
                        },
                    }
                    hashU8(h, @backingInt(rg.pos_x));
                    switch (rg.pos_x) {
                        .percent => |v| hashF32(h, v),
                        .px => |v| hashF32(h, v),
                    }
                    hashU8(h, @backingInt(rg.pos_y));
                    switch (rg.pos_y) {
                        .percent => |v| hashF32(h, v),
                        .px => |v| hashF32(h, v),
                    }
                    hashU8(h, if (rg.repeating) 1 else 0);
                    hashU8(h, rg.stop_count);
                    for (rg.stops[0..rg.stop_count]) |st| {
                        hashColor(h, st.color);
                        switch (st.pos) {
                            .auto => hashU8(h, 0),
                            .percent => |v| {
                                hashU8(h, 1);
                                hashF32(h, v);
                            },
                            .px => |v| {
                                hashU8(h, 2);
                                hashF32(h, v);
                            },
                        }
                    }
                },
            }
        }
    } else {
        hashU8(h, 0);
    }
    if (layer.image.image_id > 0 or layer.gradient_index != null) {
        hashU8(h, 1);
        hashU8(h, @backingInt(layer.image.repeat));
        hashBackgroundSize(h, layer.image.size);
        hashU8(h, @intFromBool(layer.image.is_fixed));
        hashPosition(h, layer.image.position);
        if (page.findImage(layer.image.image_id)) |img| {
            hashU8(h, @backingInt(rendering));
            hashImage(h, img);
        }
    } else {
        hashU8(h, 0);
    }
}

fn hashNodeExtra(
    h: *u64,
    page: *const page_mod.PageContext,
    kind: stacking.RenderCommandKind,
    ex: *const page_mod.NodePaintExtra,
) void {
    hashCornerRadii(h, ex.corner_radii);
    switch (kind) {
        .fill_rect, .rounded_rect => {
            hashU8(h, if (ex.has_solid_bg) 1 else 0);
            hashBackground(h, page, .{ .gradient_index = ex.gradient_index, .image = ex.bg_image }, ex.image_rendering);
            const lower = page.getBackgrounds(ex.lower_backgrounds);
            hashU64(h, lower.len);
            for (lower) |layer| hashBackground(h, page, layer, ex.image_rendering);
            const shadows = page.getShadows(ex.shadows);
            hashU64(h, shadows.len);
            for (shadows) |sh| {
                hashF32(h, sh.offset_x);
                hashF32(h, sh.offset_y);
                hashF32(h, sh.blur_radius);
                hashF32(h, sh.spread_radius);
                hashColor(h, sh.color);
                hashU8(h, if (sh.inset) 1 else 0);
            }
        },
        .stroke_rect => {
            hashU8(h, @backingInt(ex.border_styles.top));
            hashU8(h, @backingInt(ex.border_styles.right));
            hashU8(h, @backingInt(ex.border_styles.bottom));
            hashU8(h, @backingInt(ex.border_styles.left));
            hashF32(h, ex.border_widths.top);
            hashF32(h, ex.border_widths.right);
            hashF32(h, ex.border_widths.bottom);
            hashF32(h, ex.border_widths.left);
            hashOptColor(h, ex.border_colors.top);
            hashOptColor(h, ex.border_colors.right);
            hashOptColor(h, ex.border_colors.bottom);
            hashOptColor(h, ex.border_colors.left);
        },
        .stroke_outline => {
            hashF32(h, ex.outline.width);
            hashU8(h, @backingInt(ex.outline.style));
            hashOptColor(h, ex.outline.color);
            hashF32(h, ex.outline.offset);
        },
        .draw_text => {
            hashU8(h, if (ex.text_decoration.underline) 1 else 0);
            hashU8(h, if (ex.text_decoration.line_through) 1 else 0);
            hashU8(h, if (ex.text_decoration.overline) 1 else 0);
            hashOptColor(h, ex.text_decoration.color);
            hashF32(h, ex.text_decoration.thickness);
            hashU8(h, @backingInt(ex.text_overflow));
            const tshadows = page.getTextShadows(ex.text_shadows);
            hashU64(h, tshadows.len);
            for (tshadows) |ts| {
                hashF32(h, ts.offset_x);
                hashF32(h, ts.offset_y);
                hashF32(h, ts.blur_radius);
                hashColor(h, ts.color);
            }
        },
        .draw_image => {
            hashU8(h, @backingInt(ex.image_rendering));
            hashU8(h, @backingInt(ex.object_fit));
            hashPosition(h, ex.object_position);
        },
        else => {},
    }
}

fn hashPosition(h: *u64, at: image_fit.Position2D) void {
    for ([_]f32{ at.x_pct, at.x_px, at.y_pct, at.y_px }) |part| hashF32(h, part);
    for ([_]?*const layout_mod.Calc{ at.x_calc, at.y_calc }) |calc| {
        hashU8(h, @intFromBool(calc != null));
        if (calc) |c| hashCalc(h, c);
    }
}

/// The whole expression, as two of them can agree in some boxes and differ in others. Lengths count in
/// pixels, so that what they are relative to matters only where it is used.
fn hashCalc(h: *u64, calc: *const layout_mod.Calc) void {
    const own = Percentages.of(calc) orelse return hashU64(h, @intFromPtr(calc));
    hashU8(h, @intFromBool(own.is_back));
    const length = &own.length;
    hashU8(h, @intFromBool(length.has_math_expr));
    if (!length.has_math_expr) {
        var units = own.units;
        units.percent_base = 0;
        hashF32(h, if (length.is_calc) length.calc_terms.percent else 0);
        return hashF32(h, length.toPx(units));
    }
    const expr = &length.math_expr;
    hashU8(h, expr.len);
    hashU8(h, expr.root);
    for (expr.nodes[0..expr.len]) |node| {
        const is_length = node.kind == .length and node.unit != .percent;
        for ([_]u8{ @backingInt(node.kind), @intFromBool(is_length), node.a, node.b, node.c, node.next }) |part| hashU8(h, part);
        hashF32(h, if (is_length) (css_mod.Length{ .value = node.value, .unit = node.unit }).toPx(own.units) else node.value);
    }
}

fn hashBackgroundSize(h: *u64, sz: background_image.BackgroundSize) void {
    switch (sz) {
        .auto => hashU8(h, 0),
        .cover => hashU8(h, 1),
        .contain => hashU8(h, 2),
        .explicit => |ex| {
            hashU8(h, 3);
            hashLayoutLength(h, ex.w);
            hashLayoutLength(h, ex.h);
        },
    }
}

fn hashLayoutLength(h: *u64, len: layout_mod.Length) void {
    switch (len) {
        .auto => hashU8(h, 0),
        .px => |v| {
            hashU8(h, 1);
            hashF32(h, v);
        },
        .pct => |v| {
            hashU8(h, 2);
            hashF32(h, v);
        },
        .min_content => hashU8(h, 3),
        .max_content => hashU8(h, 4),
        .stretch => hashU8(h, 7),
        .fit_content => |v| {
            hashU8(h, 5);
            hashF32(h, v);
        },
        .calc => |c| {
            hashU8(h, 6);
            hashCalc(h, c);
        },
    }
}
