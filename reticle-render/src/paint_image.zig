const std = @import("std");
const layout_mod = @import("layout");
const image_fit = @import("image_fit.zig");
const page = @import("page.zig");
const page_images = @import("page_images.zig");
const layers = @import("layers.zig");
const corner_radii = @import("corner_radii.zig");
const clip_state_mod = @import("clip_state.zig");
const transform = @import("transform.zig");
const box_sdf = @import("box_sdf.zig");
const background_image = @import("background_image.zig");
const framebuffer = @import("framebuffer.zig");
const pixel_ops = @import("pixel_ops.zig");
const Outline = @import("shape_mask.zig").Outline;

const RenderTarget = layers.RenderTarget;
const ClipState = clip_state_mod.ClipState;
const TransformEntry = clip_state_mod.TransformEntry;
const IntClip = clip_state_mod.IntClip;
const roundedRectSdf = box_sdf.roundedRectSdf;
const rectSdf = box_sdf.rectSdf;
const clampByte = framebuffer.clampByte;

fn sampleImageResampled(
    img: *const page.DecodedImage,
    u: f32,
    v: f32,
    rendering: image_fit.ImageRendering,
) layout_mod.Color {
    const sw_f: f32 = @floatFromInt(img.width);
    const sh_f: f32 = @floatFromInt(img.height);

    if (rendering.isNearest()) {
        const sx_f = std.math.clamp(@floor(u * sw_f), 0.0, sw_f - 1.0);
        const sy_f = std.math.clamp(@floor(v * sh_f), 0.0, sh_f - 1.0);
        return sampleImg(img, @intFromFloat(sx_f), @intFromFloat(sy_f));
    }

    const sx_f = std.math.clamp(u * sw_f - 0.5, 0.0, sw_f - 1.0);
    const sy_f = std.math.clamp(v * sh_f - 0.5, 0.0, sh_f - 1.0);
    const sx0: u32 = @intFromFloat(@floor(sx_f));
    const sy0: u32 = @intFromFloat(@floor(sy_f));
    const sx1: u32 = @min(sx0 + 1, img.width - 1);
    const sy1: u32 = @min(sy0 + 1, img.height - 1);
    const fx = sx_f - @as(f32, @floatFromInt(sx0));
    const fy = sy_f - @as(f32, @floatFromInt(sy0));

    const c00 = sampleImg(img, sx0, sy0);
    const c10 = sampleImg(img, sx1, sy0);
    const c01 = sampleImg(img, sx0, sy1);
    const c11 = sampleImg(img, sx1, sy1);
    return bilerpColor(c00, c10, c01, c11, fx, fy);
}

/// Which pixels an image in `rect` can change.
fn imageBounds(rect: layout_mod.Rect, clip_state: ClipState, xf: TransformEntry) IntClip {
    const bounds = if (xf.is_identity) IntClip.fromRect(rect) else IntClip.fromRect(xf.mat.transformRectBounds(rect)).expand(1);
    return bounds.intersect(clip_state.bounds());
}

/// Fit the intrinsic image once. Rounding a reduced decode to whole samples
/// can change its aspect ratio, but must not move the painted edges.
pub const Placement = struct {
    content: layout_mod.Rect,
    rendering: image_fit.ImageRendering,

    pub fn of(img: *const page.DecodedImage, box: layout_mod.Rect, extra: ?*const page.NodePaintExtra) Placement {
        const fit = if (extra) |ex| ex.object_fit else image_fit.ObjectFit.fill;
        const pos = if (extra) |ex| ex.object_position else image_fit.Position2D.center;
        return .{
            .content = image_fit.placeObjectFit(box, @floatFromInt(img.width), @floatFromInt(img.height), fit, pos),
            .rendering = if (extra) |ex| ex.image_rendering else .auto,
        };
    }

    pub fn size(self: Placement, img: *const page.DecodedImage, mat: transform.Affine2D) page.Loader.Size {
        // Nearest-neighbour rendering selects individual source pixels.
        if (self.rendering.isNearest()) return .{ .width = img.width, .height = img.height };
        // Measure along the image axes even when they are rotated.
        return .{
            .width = std.math.lossyCast(u32, @ceil(self.content.w * std.math.hypot(mat.a, mat.b))),
            .height = std.math.lossyCast(u32, @ceil(self.content.h * std.math.hypot(mat.c, mat.d))),
        };
    }
};

pub fn drawImageEnhanced(
    allocator: std.mem.Allocator,
    target: RenderTarget,
    source: *const page.DecodedImage,
    loader: ?page.Loader,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    extra: ?*const page.NodePaintExtra,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) error{OutOfMemory}!void {
    if (rect.w <= 0 or rect.h <= 0) return;
    const inv = xf.inv orelse return;

    const bounds = imageBounds(rect, clip_state, xf);
    if (bounds.isEmpty()) return;

    const placement = Placement.of(source, rect, extra);
    const content_rect = placement.content;
    if (content_rect.w <= 1e-4 or content_rect.h <= 1e-4) return;
    var img = source.*;
    if (source.later) |later| {
        const provider = loader orelse return;
        const pixels = try provider.loadFor(later.handle, placement.size(source, xf.mat)) orelse return;
        img.width = pixels.width;
        img.height = pixels.height;
        img.pixels = pixels.bytes;
    }
    if (img.width == 0 or img.height == 0) return;

    const has_radii = !radii.isZero();
    // The corners are smoothed as Chrome does it, unless they are turned or scaled.
    var outline: ?Outline = null;
    defer if (outline) |*known| known.deinit(allocator);
    if (has_radii) if (xf.wholePixels()) |by| {
        outline = try .init(allocator, .{ .x = rect.x + by[0], .y = rect.y + by[1], .w = rect.w, .h = rect.h }, radii, bounds.y0, bounds.y1);
    };

    if (xf.is_identity and !has_radii and !clip_state.has_complex and hasAllPixels(&img)) {
        const across: Side = .{ .start = content_rect.x, .size = content_rect.w, .pixels = img.width, .covers = .through_end, .is_nearest = placement.rendering.isNearest() };
        const down: Side = .{ .start = content_rect.y, .size = content_rect.h, .pixels = img.height, .covers = .through_end, .is_nearest = across.is_nearest };
        return scaleTiles(target, &img, across, down, bounds, opacity);
    }

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        const row = if (outline) |*known| known.row(y) else null;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const pt = if (xf.is_identity)
                transform.Affine2D.identity.apply(px, py)
            else
                inv.apply(px, py);

            var cov: f32 = 1.0;
            if (outline) |*known| {
                cov = @as(f32, @floatFromInt(known.at(row, x, y))) / 255.0;
                if (cov <= 0.0) continue;
            } else if (!xf.is_identity or has_radii) {
                const d = if (has_radii) roundedRectSdf(pt.x, pt.y, rect, radii) else rectSdf(pt.x, pt.y, rect);
                cov = std.math.clamp(0.5 - d * xf.aa_scale, 0.0, 1.0);
                if (cov <= 0.0) continue;
            }
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }

            const u = (pt.x - content_rect.x) / content_rect.w;
            const v = (pt.y - content_rect.y) / content_rect.h;
            if (u < 0.0 or u > 1.0 or v < 0.0 or v > 1.0) continue;

            const col = sampleImageResampled(&img, u, v, placement.rendering);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
            }
        }
    }
}

fn resolveBackgroundAxisLength(
    len: layout_mod.Length,
    box_dim: f32,
    img_dim: f32,
) ?f32 {
    const avail = if (std.math.isFinite(box_dim) and box_dim > 0.0) box_dim else 0.0;
    const intrinsic = if (std.math.isFinite(img_dim) and img_dim > 0.0) img_dim else 0.0;
    return switch (len) {
        .auto, .stretch => null,
        .px => |p| if (std.math.isFinite(p) and p >= 0.0) p else 0.0,
        .pct => |pc| if (std.math.isFinite(pc) and pc >= 0.0) avail * (pc * 0.01) else 0.0,
        .calc => |c| @max(0, c.eval(c, avail) orelse 0),
        .min_content, .max_content => intrinsic,
        .fit_content => |limit| blk: {
            const eff_avail = if (std.math.isFinite(limit) and limit > 0.0)
                @min(avail, limit)
            else
                avail;
            break :blk @min(intrinsic, eff_avail);
        },
    };
}

pub fn resolveBackgroundTileSize(
    box: layout_mod.Rect,
    img_w: f32,
    img_h: f32,
    size: background_image.BackgroundSize,
) TileSize {
    if (img_w <= 0.0 or img_h <= 0.0) return .{ .w = 0.0, .h = 0.0 };
    return tileSize(box, .of(img_w, img_h), size);
}

const TileSize = struct { w: f32, h: f32 };

/// What an image does not say of its size comes from its ratio, or else from `area` (CSS Images 3, 5.2).
fn tileSize(area: layout_mod.Rect, natural: layout_mod.Natural, size: background_image.BackgroundSize) TileSize {
    const shape: ?TileSize = if (natural.w != null and natural.h != null)
        .{ .w = natural.w.?, .h = natural.h.? }
    else if (natural.ratio) |ratio| .{ .w = ratio, .h = 1 } else null;
    switch (size) {
        .auto => {},
        .cover, .contain => {
            const s = shape orelse return .{ .w = area.w, .h = area.h };
            const across = area.w / s.w;
            const down = area.h / s.h;
            const scale = if (size == .cover) @max(across, down) else @min(across, down);
            return .{ .w = s.w * scale, .h = s.h * scale };
        },
        .explicit => |ex| {
            const w = resolveBackgroundAxisLength(ex.w, area.w, natural.w orelse area.w);
            const h = resolveBackgroundAxisLength(ex.h, area.h, natural.h orelse area.h);
            if (w != null and h != null) return .{ .w = w.?, .h = h.? };
            if (w) |known| return .{ .w = known, .h = if (shape) |s| known * (s.h / s.w) else natural.h orelse area.h };
            if (h) |known| return .{ .w = if (shape) |s| known * (s.w / s.h) else natural.w orelse area.w, .h = known };
        },
    }
    if (natural.w) |w| return .{ .w = w, .h = natural.h orelse if (natural.ratio) |ratio| w / ratio else area.h };
    if (natural.h) |h| return .{ .w = if (natural.ratio) |ratio| h * ratio else area.w, .h = h };
    return tileSize(area, natural, .contain);
}

/// Paints the image into `rect`. Its first tile is placed in `area`, and is asked for in the size
/// that it is painted in.
pub fn drawBackgroundImage(
    target: RenderTarget,
    source: *const page.DecodedImage,
    loader: ?page.Loader,
    rect: layout_mod.Rect,
    area: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    spec: background_image.BackgroundImageSpec,
    rendering: image_fit.ImageRendering,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) error{OutOfMemory}!void {
    if (source.width == 0 or source.height == 0 or rect.w <= 0.0 or rect.h <= 0.0) return;
    const inv = xf.inv orelse return;

    const tile = tileSize(area, page_images.naturalSize(source), spec.size);
    if (!(tile.w > 1e-4 and tile.h > 1e-4)) return;

    const off = spec.position.resolve(area.w, area.h, tile.w, tile.h);
    // A tile starts at a whole pixel, as in Chrome, so that one in its own size stays sharp.
    const ox = if (xf.is_identity) @round(area.x + off.x) else area.x + off.x;
    const oy = if (xf.is_identity) @round(area.y + off.y) else area.y + off.y;
    if (!std.math.isFinite(ox) or !std.math.isFinite(oy)) return;

    const rep_x = (spec.repeat == .repeat or spec.repeat == .repeat_x);
    const rep_y = (spec.repeat == .repeat or spec.repeat == .repeat_y);

    var seen = rect;
    if (!rep_x) {
        seen.x = @max(rect.x, ox);
        seen.w = @min(rect.right(), ox + tile.w) - seen.x;
    }
    if (!rep_y) {
        seen.y = @max(rect.y, oy);
        seen.h = @min(rect.bottom(), oy + tile.h) - seen.y;
    }
    if (!(seen.w > 0 and seen.h > 0)) return;
    const bounds = imageBounds(seen, clip_state, xf);
    if (bounds.isEmpty()) return;

    var img = source.*;
    if (source.later) |later| {
        const provider = loader orelse return;
        const placement: Placement = .{ .content = .{ .x = ox, .y = oy, .w = tile.w, .h = tile.h }, .rendering = rendering };
        const pixels = try provider.loadFor(later.handle, placement.size(source, xf.mat)) orelse return;
        img.width = pixels.width;
        img.height = pixels.height;
        img.pixels = pixels.bytes;
        if (img.width == 0 or img.height == 0) return;
    }

    const has_radii = !radii.isZero();
    if (xf.is_identity and !has_radii and !clip_state.has_complex and hasAllPixels(&img)) {
        const is_own_size = tile.w == @as(f32, @floatFromInt(img.width)) and tile.h == @as(f32, @floatFromInt(img.height));
        if (is_own_size and @abs(ox) < IntClip.limit and @abs(oy) < IntClip.limit) {
            return copyTiles(target, &img, .{ @intFromFloat(ox), @intFromFloat(oy) }, bounds, opacity);
        }
        const across: Side = .{ .start = ox, .size = tile.w, .pixels = img.width, .covers = if (rep_x) .everything else .up_to_end, .is_nearest = rendering.isNearest() };
        const down: Side = .{ .start = oy, .size = tile.h, .pixels = img.height, .covers = if (rep_y) .everything else .up_to_end, .is_nearest = across.is_nearest };
        return scaleTiles(target, &img, across, down, bounds, opacity);
    }

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const pt = if (xf.is_identity)
                transform.Affine2D.identity.apply(px, py)
            else
                inv.apply(px, py);

            var cov: f32 = 1.0;
            if (!xf.is_identity or has_radii) {
                const d = if (has_radii) roundedRectSdf(pt.x, pt.y, rect, radii) else rectSdf(pt.x, pt.y, rect);
                cov = std.math.clamp(0.5 - d * xf.aa_scale, 0.0, 1.0);
                if (cov <= 0.0) continue;
            }
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }

            const rel_x = pt.x - ox;
            const rel_y = pt.y - oy;
            var tx = rel_x;
            var ty = rel_y;
            if (rep_x) {
                tx = @mod(rel_x, tile.w);
            } else if (rel_x < 0.0 or rel_x >= tile.w) {
                continue;
            }
            if (rep_y) {
                ty = @mod(rel_y, tile.h);
            } else if (rel_y < 0.0 or rel_y >= tile.h) {
                continue;
            }

            const col = sampleImageResampled(&img, tx / tile.w, ty / tile.h, rendering);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
            }
        }
    }
}

/// Tiles whose pixels are those of the picture, from `origin` on. Nothing has to be worked out between them.
fn copyTiles(target: RenderTarget, img: *const page.DecodedImage, origin: [2]i32, bounds: IntClip, opacity: f32) void {
    const coverage = pixel_ops.unitToByte(opacity);
    if (coverage == 0) return;
    const width: usize = img.width;
    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const to = target.span(y, bounds.x0, bounds.x1) orelse continue;
        const row: usize = @intCast(@mod(@as(i64, y) - origin[1], img.height));
        const from = img.pixels[row * width * 4 ..][0 .. width * 4];
        var column: usize = @intCast(@mod(@as(i64, to.x0) - origin[0], img.width));
        var i: usize = 0;
        while (i < to.len()) : (column = 0) {
            const run = @min(width - column, to.len() - i);
            for (0..run) |k| put(to, i + k, from[(column + k) * 4 ..][0..4].*, coverage);
            i += run;
        }
    }
}

/// The same as `blendPixel` of the target.
inline fn put(to: layers.Span, i: usize, pixel: [4]u8, coverage: u8) void {
    if (pixel[3] == 0) return;
    if (pixel[3] == 255 and coverage == 255) {
        to.bytes[i * 4 ..][0..4].* = pixel;
        return;
    }
    const color: layout_mod.Color = .{ .r = pixel[0], .g = pixel[1], .b = pixel[2], .a = pixel[3] };
    to.store(i, pixel_ops.overCovered(pixel_ops.premultiply(color, color.a), to.load(i), coverage));
}

fn hasAllPixels(img: *const page.DecodedImage) bool {
    return img.pixels.len >= @as(usize, img.width) * img.height * 4;
}

/// How the columns or the rows of a picture lie on those of the target.
const Side = struct {
    start: f32,
    size: f32,
    /// How many the picture has.
    pixels: u32,
    covers: enum { everything, up_to_end, through_end },
    is_nearest: bool,

    /// The two that a place is between, and how far it is from the first.
    const Step = struct { first: u32, second: u32, part: f32 };

    /// Null beside the picture.
    fn at(self: *const Side, i: i32) ?Step {
        const along = @as(f32, @floatFromInt(i)) + 0.5 - self.start;
        const u = (if (self.covers == .everything) @mod(along, self.size) else along) / self.size;
        switch (self.covers) {
            .everything => {},
            .up_to_end => if (along < 0.0 or along >= self.size) return null,
            .through_end => if (u < 0.0 or u > 1.0) return null,
        }
        const count: f32 = @floatFromInt(self.pixels);
        if (self.is_nearest) {
            const only: u32 = @intFromFloat(std.math.clamp(@floor(u * count), 0.0, count - 1.0));
            return .{ .first = only, .second = only, .part = 0 };
        }
        const place = std.math.clamp(u * count - 0.5, 0.0, count - 1.0);
        const first: u32 = @intFromFloat(@floor(place));
        return .{ .first = first, .second = @min(first + 1, self.pixels - 1), .part = place - @as(f32, @floatFromInt(first)) };
    }

    /// Leaves out what is beside the picture at both ends.
    fn within(self: *const Side, from: i32, to: i32) [2]i32 {
        var a = from;
        var b = to;
        while (a < b and self.at(a) == null) a += 1;
        while (a < b and self.at(b - 1) == null) b -= 1;
        return .{ a, b };
    }
};

/// Tiles of any size. Where a column is in the picture is the same in all rows, and is worked out once.
fn scaleTiles(target: RenderTarget, img: *const page.DecodedImage, across: Side, down: Side, bounds: IntClip, opacity: f32) void {
    const coverage = pixel_ops.unitToByte(opacity);
    if (coverage == 0) return;
    const all = bounds.intersect(target.area());
    const columns = across.within(all.x0, all.x1);
    const rows = down.within(all.y0, all.y1);
    const width: usize = img.width;
    var steps: [256]Side.Step = undefined;
    var x = columns[0];
    while (x < columns[1]) {
        const end = @min(columns[1], x + @as(i32, steps.len));
        const some = steps[0..@intCast(end - x)];
        for (some, 0..) |*step, i| step.* = across.at(x + @as(i32, @intCast(i))).?;
        var y = rows[0];
        while (y < rows[1]) : (y += 1) {
            const to = target.span(y, x, end) orelse continue;
            const row = down.at(y).?;
            const upper = img.pixels[row.first * width * 4 ..][0 .. width * 4];
            const lower = img.pixels[row.second * width * 4 ..][0 .. width * 4];
            for (some, 0..) |step, i| {
                const first = step.first * @as(usize, 4);
                const second = step.second * @as(usize, 4);
                put(to, i, mix(upper[first..][0..4].*, upper[second..][0..4].*, lower[first..][0..4].*, lower[second..][0..4].*, step.part, row.part), coverage);
            }
        }
        x = end;
    }
}

/// `bilerpColor` for all channels at once.
inline fn mix(c00: [4]u8, c10: [4]u8, c01: [4]u8, c11: [4]u8, fx: f32, fy: f32) [4]u8 {
    const Channels = @Vector(4, f32);
    const Bytes = @Vector(4, u8);
    const w00: Channels = @splat((1.0 - fx) * (1.0 - fy));
    const w10: Channels = @splat(fx * (1.0 - fy));
    const w01: Channels = @splat((1.0 - fx) * fy);
    const w11: Channels = @splat(fx * fy);
    const sum = @as(Channels, @floatFromInt(@as(Bytes, c00))) * w00 + @as(Channels, @floatFromInt(@as(Bytes, c10))) * w10 +
        @as(Channels, @floatFromInt(@as(Bytes, c01))) * w01 + @as(Channels, @floatFromInt(@as(Bytes, c11))) * w11;
    return @as(Bytes, @intFromFloat(@round(@min(@max(sum, @as(Channels, @splat(0))), @as(Channels, @splat(255))))));
}

fn sampleImg(img: *const page.DecodedImage, x: u32, y: u32) layout_mod.Color {
    const off = (@as(usize, y) * @as(usize, img.width) + @as(usize, x)) * 4;
    if (off + 4 > img.pixels.len) return layout_mod.Color.transparent;
    return .{
        .r = img.pixels[off],
        .g = img.pixels[off + 1],
        .b = img.pixels[off + 2],
        .a = img.pixels[off + 3],
    };
}

fn bilerpColor(
    c00: layout_mod.Color,
    c10: layout_mod.Color,
    c01: layout_mod.Color,
    c11: layout_mod.Color,
    fx: f32,
    fy: f32,
) layout_mod.Color {
    const w00 = (1.0 - fx) * (1.0 - fy);
    const w10 = fx * (1.0 - fy);
    const w01 = (1.0 - fx) * fy;
    const w11 = fx * fy;
    return .{
        .r = clampByte(@as(f32, @floatFromInt(c00.r)) * w00 + @as(f32, @floatFromInt(c10.r)) * w10 + @as(f32, @floatFromInt(c01.r)) * w01 + @as(f32, @floatFromInt(c11.r)) * w11),
        .g = clampByte(@as(f32, @floatFromInt(c00.g)) * w00 + @as(f32, @floatFromInt(c10.g)) * w10 + @as(f32, @floatFromInt(c01.g)) * w01 + @as(f32, @floatFromInt(c11.g)) * w11),
        .b = clampByte(@as(f32, @floatFromInt(c00.b)) * w00 + @as(f32, @floatFromInt(c10.b)) * w10 + @as(f32, @floatFromInt(c01.b)) * w01 + @as(f32, @floatFromInt(c11.b)) * w11),
        .a = clampByte(@as(f32, @floatFromInt(c00.a)) * w00 + @as(f32, @floatFromInt(c10.a)) * w10 + @as(f32, @floatFromInt(c01.a)) * w01 + @as(f32, @floatFromInt(c11.a)) * w11),
    };
}
