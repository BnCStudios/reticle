const std = @import("std");
const font_mod = @import("font");
const layout_mod = @import("layout");
const page_mod = @import("page.zig");
const framebuffer = @import("framebuffer.zig");
const clip_state_mod = @import("clip_state.zig");
const layers = @import("layers.zig");
const corner_radii = @import("corner_radii.zig");
const filters = @import("filters.zig");
const paint_shadow = @import("paint_shadow.zig");
const paint_fill = @import("paint_fill.zig");
const paint_gradient = @import("paint_gradient.zig");
const paint_image = @import("paint_image.zig");
const border_style = @import("border_style.zig");
const paint_border = @import("paint_border.zig");
const paint_text = @import("paint_text.zig");
const image_fit = @import("image_fit.zig");

const Framebuffer = framebuffer.Framebuffer;
const RasterError = framebuffer.RasterError;
const IntClip = clip_state_mod.IntClip;
const ClipEntry = clip_state_mod.ClipEntry;
const TransformEntry = clip_state_mod.TransformEntry;
const LayerEntry = layers.LayerEntry;
const ClipState = clip_state_mod.ClipState;
const activeTarget = layers.activeTarget;
const computeAaScale = clip_state_mod.computeAaScale;
const RoundedClip = clip_state_mod.RoundedClip;
const PremulLayer = layers.PremulLayer;
const compositePremulLayer = layers.compositePremulLayer;
const drawOuterBoxShadow = paint_shadow.drawOuterBoxShadow;
const drawOuterBoxShadowTransformed = paint_shadow.drawOuterBoxShadowTransformed;
const drawRoundedRect = paint_fill.drawRoundedRect;
const drawRoundedRectTransformed = paint_fill.drawRoundedRectTransformed;
const drawLinearGradient = paint_gradient.drawLinearGradient;
const drawLinearGradientTransformed = paint_gradient.drawLinearGradientTransformed;
const drawRadialGradient = paint_gradient.drawRadialGradient;
const drawRadialGradientTransformed = paint_gradient.drawRadialGradientTransformed;
const drawBackgroundImage = paint_image.drawBackgroundImage;
const drawInsetBoxShadow = paint_shadow.drawInsetBoxShadow;
const drawStrokeRect = paint_border.drawStrokeRect;
const drawStrokeRectTransformed = paint_border.drawStrokeRectTransformed;
const drawTextEnhanced = paint_text.drawTextEnhanced;
const drawImageEnhanced = paint_image.drawImageEnhanced;

pub const max_clip_depth: usize = 128;
pub const max_opacity_depth: usize = 128;
pub const max_transform_depth: usize = 64;
pub const max_offscreen_layers: usize = 16;

/// Software-rasterizes `page.render_list` into `fb`.
pub fn rasterize(
    page: *const page_mod.PageContext,
    fb: *Framebuffer,
    clear_color: layout_mod.Color,
) RasterError!void {
    return rasterizeClipped(page, fb, clear_color, null);
}

/// Rasterizes `page` into `fb`, restricted to `dirty_clip` when non-null.
/// Only pixels inside `dirty_clip` are cleared and repainted; output inside
/// `dirty_clip` is bit-exact with a full `rasterize` pass.
pub fn rasterizeClipped(
    page: *const page_mod.PageContext,
    fb: *Framebuffer,
    clear_color: layout_mod.Color,
    dirty_clip: ?IntClip,
) RasterError!void {
    const full_clip = IntClip.full(fb.width, fb.height);
    const root_clip = if (dirty_clip) |dc| dc.intersect(full_clip) else full_clip;
    if (root_clip.isEmpty()) return;

    if (dirty_clip != null) {
        fb.clearRect(root_clip, clear_color);
    } else {
        fb.clear(clear_color);
    }

    var clip_stack: [max_clip_depth]ClipEntry = undefined;
    var clip_len: usize = 1;
    clip_stack[0] = .{ .bounds = root_clip, .rounded = null, .local_clip = null };
    var complex_clip_count: usize = 0;

    var xform_stack: [max_transform_depth]TransformEntry = undefined;
    var xform_len: usize = 1;
    xform_stack[0] = .{};

    var layer_stack: [max_opacity_depth]LayerEntry = undefined;
    var layer_len: usize = 1;
    layer_stack[0] = .{ .layer = null, .scalar_opacity = 1.0, .skip_subtree = false };
    var active_layers: usize = 0;
    defer {
        var idx: usize = 0;
        while (idx < layer_len) : (idx += 1) {
            if (layer_stack[idx].layer) |*l| l.deinit(fb.allocator);
        }
    }

    var glyph_cache: ?font_mod.GlyphCache = null;
    defer if (glyph_cache) |*gc| gc.deinit();
    if (page.font != null) {
        glyph_cache = font_mod.GlyphCache.init(fb.allocator, 512, 4 * 1024 * 1024) catch null;
    }

    for (page.render_list.commands.items) |cmd| {
        const clip_state: ClipState = .{
            .stack = clip_stack[0..clip_len],
            .has_complex = complex_clip_count > 0,
        };
        const clip = clip_state.bounds();
        const cur_xf = xform_stack[xform_len - 1];
        const cur_entry = &layer_stack[layer_len - 1];
        const cur_opacity = cur_entry.scalar_opacity;
        const skip = cur_entry.skip_subtree;
        const target = activeTarget(fb, layer_stack[0..layer_len]);

        switch (cmd.kind) {
            .push_transform => {
                if (xform_len < max_transform_depth) {
                    const next_mat = cur_xf.mat.multiply(cmd.matrix);
                    const inv_opt = next_mat.invert();
                    xform_stack[xform_len] = .{
                        .mat = next_mat,
                        .inv = inv_opt,
                        .is_identity = next_mat.isIdentity(),
                        .aa_scale = if (inv_opt) |inv| computeAaScale(inv) else 1.0,
                    };
                    xform_len += 1;
                }
            },
            .pop_transform => {
                if (xform_len > 1) xform_len -= 1;
            },
            .push_clip => {
                var radii_opt: ?corner_radii.ResolvedCornerRadii = null;
                if (page.nodeExtra(cmd.node_id)) |extra| {
                    if (!extra.corner_radii.isZero()) {
                        const r = extra.corner_radii.resolve(cmd.rect.w, cmd.rect.h);
                        if (!r.isZero()) radii_opt = r;
                    }
                }
                if (clip_len < max_clip_depth) {
                    if (cur_xf.is_identity) {
                        const next = clip.intersect(IntClip.fromRect(cmd.rect));
                        const rounded: ?RoundedClip = if (radii_opt) |r| .{ .rect = cmd.rect, .radii = r } else null;
                        clip_stack[clip_len] = .{ .bounds = next, .rounded = rounded, .local_clip = null };
                        clip_len += 1;
                        if (rounded != null) complex_clip_count += 1;
                    } else if (cur_xf.inv) |inv| {
                        const aabb = cur_xf.mat.transformRectBounds(cmd.rect);
                        const next = clip.intersect(IntClip.fromRect(aabb));
                        clip_stack[clip_len] = .{
                            .bounds = next,
                            .rounded = null,
                            .local_clip = .{
                                .rect = cmd.rect,
                                .inv = inv,
                                .aa_scale = cur_xf.aa_scale,
                                .radii = radii_opt,
                            },
                        };
                        clip_len += 1;
                        complex_clip_count += 1;
                    } else {
                        // Singular transform: collapse clip to empty.
                        clip_stack[clip_len] = .{
                            .bounds = .{ .x0 = 0, .y0 = 0, .x1 = 0, .y1 = 0 },
                            .rounded = null,
                            .local_clip = null,
                        };
                        clip_len += 1;
                    }
                }
            },
            .pop_clip => {
                if (clip_len > 1) {
                    clip_len -= 1;
                    if ((clip_stack[clip_len].rounded != null or clip_stack[clip_len].local_clip != null) and complex_clip_count > 0) {
                        complex_clip_count -= 1;
                    }
                }
            },
            .push_layer => {
                const op = std.math.clamp(cmd.opacity, 0.0, 1.0);
                const needs_offscreen = (op < 0.999) or (cmd.blend_mode != .normal) or (!cmd.filters.isEmpty()) or cmd.isolate;
                if (layer_len < max_opacity_depth) {
                    if (skip or op <= 0.0 or clip.isEmpty()) {
                        layer_stack[layer_len] = .{
                            .layer = null,
                            .scalar_opacity = 0.0,
                            .skip_subtree = true,
                        };
                        layer_len += 1;
                    } else if (!needs_offscreen) {
                        layer_stack[layer_len] = .{
                            .layer = null,
                            .scalar_opacity = cur_opacity,
                            .skip_subtree = false,
                        };
                        layer_len += 1;
                    } else if (active_layers < max_offscreen_layers) {
                        const pad = cmd.filters.extraPadPx();
                        const layer_bounds = clip.expand(pad).intersect(IntClip.full(fb.width, fb.height));
                        if (layer_bounds.isEmpty()) {
                            layer_stack[layer_len] = .{
                                .layer = null,
                                .scalar_opacity = 0.0,
                                .skip_subtree = true,
                            };
                            layer_len += 1;
                        } else {
                            const layer = try PremulLayer.init(fb.allocator, layer_bounds, op, cmd.blend_mode, cmd.filters);
                            layer_stack[layer_len] = .{
                                .layer = layer,
                                .scalar_opacity = 1.0,
                                .skip_subtree = false,
                            };
                            layer_len += 1;
                            active_layers += 1;
                        }
                    } else {
                        layer_stack[layer_len] = .{
                            .layer = null,
                            .scalar_opacity = cur_opacity * op,
                            .skip_subtree = false,
                        };
                        layer_len += 1;
                    }
                }
            },
            .pop_layer => {
                if (layer_len > 1) {
                    layer_len -= 1;
                    if (layer_stack[layer_len].layer) |*layer| {
                        defer {
                            layer.deinit(fb.allocator);
                            layer_stack[layer_len].layer = null;
                            if (active_layers > 0) active_layers -= 1;
                        }
                        if (!layer.filters.isEmpty()) {
                            try filters.applyFilterList(fb.allocator, layer.pixels, layer.width, layer.height, layer.filters);
                        }
                        const parent_target = activeTarget(fb, layer_stack[0..layer_len]);
                        compositePremulLayer(parent_target, layer, clip_state);
                    }
                }
            },
            .fill_rect, .rounded_rect => {
                if (!skip and !clip.isEmpty() and cur_opacity > 0 and cur_xf.inv != null) {
                    const extra = page.nodeExtra(cmd.node_id);
                    const radii = resolveCmdRadii(extra, cmd.rect, cmd.radius);

                    // 1. Outer CSS box-shadows (painted in reverse declaration order beneath background).
                    if (extra) |ex| {
                        const shadows = page.getShadows(ex.shadows);
                        if (shadows.len > 0) {
                            var si = shadows.len;
                            while (si > 0) {
                                si -= 1;
                                const sh = shadows[si];
                                if (!sh.inset) {
                                    if (cur_xf.is_identity) {
                                        try drawOuterBoxShadow(fb.allocator, target, cmd.rect, radii, sh, cur_opacity, clip_state);
                                    } else {
                                        drawOuterBoxShadowTransformed(target, cmd.rect, radii, sh, cur_opacity, clip_state, cur_xf);
                                    }
                                }
                            }
                        }
                    }

                    // 2. Solid background fill.
                    const draw_solid = if (extra) |ex| ex.has_solid_bg else true;
                    if (draw_solid and cmd.color.a > 0) {
                        if (cur_xf.is_identity) {
                            drawRoundedRect(target, cmd.rect, radii, cmd.color, cur_opacity, clip_state);
                        } else {
                            drawRoundedRectTransformed(target, cmd.rect, radii, cmd.color, cur_opacity, clip_state, cur_xf);
                        }
                    }

                    // 3a. Background gradient (linear-gradient or radial-gradient).
                    if (extra) |ex| {
                        if (ex.gradient_index) |gi| {
                            if (page.getGradient(gi)) |grad| {
                                switch (grad.*) {
                                    .linear => |*lg| {
                                        if (cur_xf.is_identity) {
                                            drawLinearGradient(target, cmd.rect, radii, lg, cur_opacity, clip_state);
                                        } else {
                                            drawLinearGradientTransformed(target, cmd.rect, radii, lg, cur_opacity, clip_state, cur_xf);
                                        }
                                    },
                                    .radial => |*rg| {
                                        if (cur_xf.is_identity) {
                                            drawRadialGradient(target, cmd.rect, radii, rg, cur_opacity, clip_state);
                                        } else {
                                            drawRadialGradientTransformed(target, cmd.rect, radii, rg, cur_opacity, clip_state, cur_xf);
                                        }
                                    },
                                }
                            }
                        }
                    }

                    // 3b. CSS background-image (url(...) / data: URI with repeat, size, position, rounded clip).
                    if (extra) |ex| {
                        if (ex.bg_image.image_id > 0) {
                            if (page.findImage(ex.bg_image.image_id)) |img| {
                                drawBackgroundImage(target, img, cmd.rect, radii, ex.bg_image, ex.image_rendering, cur_opacity, clip_state, cur_xf);
                            }
                        }
                    }

                    // 4. Inset CSS box-shadows (painted above background, below borders/content).
                    if (extra) |ex| {
                        const shadows = page.getShadows(ex.shadows);
                        if (shadows.len > 0) {
                            var si = shadows.len;
                            while (si > 0) {
                                si -= 1;
                                const sh = shadows[si];
                                if (sh.inset) {
                                    if (cur_xf.is_identity) {
                                        try drawInsetBoxShadow(fb.allocator, target, cmd.rect, radii, ex.border_widths, sh, cur_opacity, clip_state);
                                    }
                                }
                            }
                        }
                    }
                }
            },
            .stroke_rect => {
                if (!skip and !clip.isEmpty() and cur_opacity > 0 and cur_xf.inv != null) {
                    const extra = page.nodeExtra(cmd.node_id);
                    const radii = resolveCmdRadii(extra, cmd.rect, cmd.radius);
                    const styles = if (extra) |ex| ex.border_styles else border_style.BorderEdgeStyles{};
                    const widths = resolveBorderWidths(extra, cmd.stroke_width);
                    const colors = if (extra) |ex| ex.border_colors else border_style.BorderColors{};
                    if (cur_xf.is_identity) {
                        drawStrokeRect(target, cmd.rect, widths, styles, colors, cmd.color, radii, cur_opacity, clip_state);
                    } else {
                        drawStrokeRectTransformed(target, cmd.rect, widths, styles, colors, cmd.color, radii, cur_opacity, clip_state, cur_xf);
                    }
                }
            },
            .stroke_outline => {
                if (!skip and !clip.isEmpty() and cur_opacity > 0 and cur_xf.inv != null) {
                    const extra = page.nodeExtra(cmd.node_id);
                    const ol: border_style.OutlineSpec = if (extra) |ex| ex.outline else .{
                        .width = cmd.stroke_width,
                        .style = .solid,
                        .color = cmd.color,
                        .offset = 0.0,
                    };
                    if (ol.isVisible()) {
                        const w = ol.width;
                        const expand = ol.offset + w;
                        const outer_w = cmd.rect.w + 2.0 * expand;
                        const outer_h = cmd.rect.h + 2.0 * expand;
                        if (outer_w > 0.0 and outer_h > 0.0) {
                            const outer_rect: layout_mod.Rect = .{
                                .x = cmd.rect.x - expand,
                                .y = cmd.rect.y - expand,
                                .w = outer_w,
                                .h = outer_h,
                            };
                            const base_radii = resolveCmdRadii(extra, cmd.rect, cmd.radius);
                            const outer_radii = base_radii.adjustForSpread(expand, outer_w, outer_h);
                            const widths: border_style.BorderWidths = .{ .top = w, .right = w, .bottom = w, .left = w };
                            const styles: border_style.BorderEdgeStyles = .{
                                .top = ol.style,
                                .right = ol.style,
                                .bottom = ol.style,
                                .left = ol.style,
                            };
                            const colors: border_style.BorderColors = .{};
                            if (cur_xf.is_identity) {
                                drawStrokeRect(target, outer_rect, widths, styles, colors, cmd.color, outer_radii, cur_opacity, clip_state);
                            } else {
                                drawStrokeRectTransformed(target, outer_rect, widths, styles, colors, cmd.color, outer_radii, cur_opacity, clip_state, cur_xf);
                            }
                        }
                    }
                }
            },
            .hit_box => {},
            .draw_text => {
                if (!skip and !clip.isEmpty() and cur_opacity > 0 and cmd.text.len > 0 and cur_xf.inv != null) {
                    const extra = page.nodeExtra(cmd.node_id);
                    try drawTextEnhanced(fb.allocator, target, page, if (glyph_cache) |*gc| gc else null, cmd, extra, cur_opacity, clip_state, cur_xf);
                }
            },
            .draw_image => {
                if (!skip and !clip.isEmpty() and cur_opacity > 0 and cmd.image_id > 0 and cur_xf.inv != null) {
                    if (page.findImage(cmd.image_id)) |img| {
                        const extra = page.nodeExtra(cmd.node_id);
                        const radii = resolveCmdRadii(extra, cmd.rect, cmd.radius);
                        const rendering = if (extra) |ex| ex.image_rendering else image_fit.ImageRendering.auto;
                        const fit = if (extra) |ex| ex.object_fit else image_fit.ObjectFit.fill;
                        const pos = if (extra) |ex| ex.object_position else image_fit.Position2D.center;
                        drawImageEnhanced(target, img, cmd.rect, radii, rendering, fit, pos, cur_opacity, clip_state, cur_xf);
                    }
                }
            },
        }
    }
}

fn resolveCmdRadii(
    extra: ?*const page_mod.NodePaintExtra,
    rect: layout_mod.Rect,
    cmd_radius: f32,
) corner_radii.ResolvedCornerRadii {
    if (extra) |ex| {
        if (!ex.corner_radii.isZero()) {
            return ex.corner_radii.resolve(rect.w, rect.h);
        }
    }
    return corner_radii.ResolvedCornerRadii.uniform(cmd_radius, rect.w, rect.h);
}

fn resolveBorderWidths(extra: ?*const page_mod.NodePaintExtra, cmd_sw: f32) border_style.BorderWidths {
    if (extra) |ex| {
        if (ex.border_widths.maxWidth() > 0.0) {
            return ex.border_widths;
        }
    }
    const sw = @max(0.0, cmd_sw);
    return .{ .top = sw, .right = sw, .bottom = sw, .left = sw };
}
