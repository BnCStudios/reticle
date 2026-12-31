const std = @import("std");
const layout_mod = @import("layout");
const image_fit = @import("image_fit.zig");
const page = @import("page.zig");
const layers = @import("layers.zig");
const corner_radii = @import("corner_radii.zig");
const clip_state_mod = @import("clip_state.zig");
const transform = @import("transform.zig");
const box_sdf = @import("box_sdf.zig");
const background_image = @import("background_image.zig");
const framebuffer = @import("framebuffer.zig");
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
) struct { w: f32, h: f32 } {
    if (img_w <= 0.0 or img_h <= 0.0) return .{ .w = 0.0, .h = 0.0 };
    return switch (size) {
        .auto => .{ .w = img_w, .h = img_h },
        .cover => blk: {
            const scale = @max(box.w / img_w, box.h / img_h);
            break :blk .{ .w = img_w * scale, .h = img_h * scale };
        },
        .contain => blk: {
            const scale = @min(box.w / img_w, box.h / img_h);
            break :blk .{ .w = img_w * scale, .h = img_h * scale };
        },
        .explicit => |ex| blk: {
            const rw = resolveBackgroundAxisLength(ex.w, box.w, img_w);
            const rh = resolveBackgroundAxisLength(ex.h, box.h, img_h);
            if (rw != null and rh != null) {
                break :blk .{ .w = rw.?, .h = rh.? };
            } else if (rw) |w| {
                break :blk .{ .w = w, .h = w * (img_h / img_w) };
            } else if (rh) |h| {
                break :blk .{ .w = h * (img_w / img_h), .h = h };
            } else {
                break :blk .{ .w = img_w, .h = img_h };
            }
        },
    };
}

pub fn drawBackgroundImage(
    target: RenderTarget,
    img: *const page.DecodedImage,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    spec: background_image.BackgroundImageSpec,
    rendering: image_fit.ImageRendering,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    if (img.width == 0 or img.height == 0 or rect.w <= 0.0 or rect.h <= 0.0) return;
    const inv = xf.inv orelse return;

    const tile = resolveBackgroundTileSize(rect, @floatFromInt(img.width), @floatFromInt(img.height), spec.size);
    if (tile.w <= 1e-4 or tile.h <= 1e-4) return;

    const off = spec.position.resolve(rect.w, rect.h, tile.w, tile.h);
    const ox = rect.x + off.x;
    const oy = rect.y + off.y;

    const bounds = if (xf.is_identity)
        IntClip.fromRect(rect).intersect(clip_state.bounds())
    else
        IntClip.fromRect(xf.mat.transformRectBounds(rect)).expand(1).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const rep_x = (spec.repeat == .repeat or spec.repeat == .repeat_x);
    const rep_y = (spec.repeat == .repeat or spec.repeat == .repeat_y);
    const has_radii = !radii.isZero();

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

            const col = sampleImageResampled(img, tx / tile.w, ty / tile.h, rendering);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
            }
        }
    }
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
