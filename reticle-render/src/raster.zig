const std = @import("std");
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
const background_image = @import("background_image.zig");
const border_style = @import("border_style.zig");
const paint_border = @import("paint_border.zig");
const paint_text = @import("paint_text.zig");
const aa_fill = @import("aa_fill.zig");
const stacking = @import("stacking.zig");

const Framebuffer = framebuffer.Framebuffer;
const RasterError = framebuffer.RasterError;
const IntClip = clip_state_mod.IntClip;
const ClipEntry = clip_state_mod.ClipEntry;
const TransformEntry = clip_state_mod.TransformEntry;
const LayerEntry = layers.LayerEntry;
const ClipState = clip_state_mod.ClipState;
const activeTarget = layers.activeTarget;
const computeAaScale = clip_state_mod.computeAaScale;
const RenderCommand = stacking.RenderCommand;
const PremulLayer = layers.PremulLayer;
const compositePremulLayer = layers.compositePremulLayer;
const drawOuterBoxShadow = paint_shadow.drawOuterBoxShadow;
const drawOuterBoxShadowTransformed = paint_shadow.drawOuterBoxShadowTransformed;
const drawRoundedRect = paint_fill.drawRoundedRect;
const drawRoundedRectTransformed = paint_fill.drawRoundedRectTransformed;
const drawTiledGradient = paint_gradient.drawTiledGradient;
const drawGradientTransformed = paint_gradient.drawGradientTransformed;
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

/// A group from this opacity on is opaque.
const opaque_from: f32 = 0.999;

/// Software-rasterizes `page.render_list` into `fb`.
pub fn rasterize(
    page: *const page_mod.PageContext,
    fb: *Framebuffer,
    clear_color: layout_mod.Color,
) RasterError!void {
    return paint(page, fb, clear_color, null, .{ 0, 0 });
}

/// `rasterize` for a picture whose top left corner is at `from`, in whole pixels.
pub fn rasterizeFrom(
    page: *const page_mod.PageContext,
    fb: *Framebuffer,
    clear_color: layout_mod.Color,
    from: [2]f32,
) RasterError!void {
    return paint(page, fb, clear_color, null, from);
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
    return paint(page, fb, clear_color, dirty_clip, .{ 0, 0 });
}

fn paint(
    page: *const page_mod.PageContext,
    fb: *Framebuffer,
    clear_color: layout_mod.Color,
    dirty_clip: ?IntClip,
    from: [2]f32,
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
    xform_stack[0] = if (from[0] == 0 and from[1] == 0) .{} else .{
        .mat = .{ .e = -from[0], .f = -from[1] },
        .inv = .{ .e = from[0], .f = from[1] },
        .is_identity = false,
    };

    var layer_stack: [max_opacity_depth]LayerEntry = undefined;
    var layer_len: usize = 1;
    layer_stack[0] = .{ .layer = null, .scalar_opacity = 1.0, .skip_subtree = false };
    var active_layers: usize = 0;
    defer for (clip_stack[0..clip_len]) |*entry| entry.deinit(fb.allocator);
    defer {
        var idx: usize = 0;
        while (idx < layer_len) : (idx += 1) {
            if (layer_stack[idx].layer) |*l| l.deinit(fb.allocator);
        }
    }

    const commands = page.render_list.commands.items;
    if (blendsAtRoot(page)) {
        layer_stack[0].layer = try .init(fb.allocator, root_clip, 1.0, .normal, .{});
    }
    for (commands, 0..) |cmd, cmd_index| {
        const clip_state: ClipState = .{
            .stack = clip_stack[0..clip_len],
            .has_complex = complex_clip_count > 0,
            .picture = full_clip,
        };
        const clip = clip_state.bounds();
        const cur_xf = xform_stack[xform_len - 1];
        const cur_entry = &layer_stack[layer_len - 1];
        const cur_opacity = cur_entry.scalar_opacity;
        const skip = cur_entry.skip_subtree;
        const target = activeTarget(fb, layer_stack[0..layer_len]);
        // Boxes are painted on whole pixels; a transform that keeps them there needs no resampling.
        const box_xf: TransformEntry = if (cur_xf.wholePixels() != null) .{} else cur_xf;
        const box = blk: {
            var r = paint_fill.snapToPixels(cmd.rect);
            if (cur_xf.wholePixels()) |by| {
                r.x += by[0];
                r.y += by[1];
            }
            break :blk r;
        };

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
                var radii: corner_radii.ResolvedCornerRadii = .{};
                if (page.nodeExtra(cmd.node_id)) |extra| {
                    if (!cmd.square_clip and !extra.corner_radii.isZero()) radii = extra.paddingRadii(cmd.rect);
                }
                if (clip_len < max_clip_depth) {
                    var entry: ClipEntry = .{ .bounds = .{ .x0 = 0, .y0 = 0, .x1 = 0, .y1 = 0 } };
                    if (box_xf.is_identity) {
                        radii.clampToBox(box.w, box.h);
                        entry.bounds = clip.intersect(IntClip.fromRect(box));
                        if (!radii.isZero() and !entry.bounds.isEmpty()) {
                            entry.rounded = .{ .rect = box, .radii = radii };
                            if (aa_fill.supports(box)) {
                                entry.rounded.?.mask = try .init(fb.allocator, box, radii, entry.bounds.y0, entry.bounds.y1);
                            }
                        }
                    } else if (if (cmd.rect.w > 0 and cmd.rect.h > 0) cur_xf.inv else null) |inv| {
                        entry.bounds = clip.intersect(IntClip.fromRect(cur_xf.mat.transformRectBounds(cmd.rect)));
                        entry.local_clip = .{
                            .rect = cmd.rect,
                            .inv = inv,
                            .aa_scale = cur_xf.aa_scale,
                            .radii = if (radii.isZero()) null else radii,
                        };
                    }
                    clip_stack[clip_len] = entry;
                    clip_len += 1;
                    if (entry.isComplex()) complex_clip_count += 1;
                }
            },
            .pop_clip => {
                if (clip_len > 1) {
                    clip_len -= 1;
                    const entry = &clip_stack[clip_len];
                    if (entry.isComplex()) complex_clip_count -= 1;
                    entry.deinit(fb.allocator);
                }
            },
            .push_layer => {
                const op = std.math.clamp(cmd.opacity, 0.0, 1.0);
                if (layer_len < max_opacity_depth) {
                    if (skip or op <= 0.0 or clip.isEmpty()) {
                        layer_stack[layer_len] = .{
                            .layer = null,
                            .scalar_opacity = 0.0,
                            .skip_subtree = true,
                        };
                        layer_len += 1;
                    } else if (!needsSurface(page, commands[cmd_index..])) {
                        layer_stack[layer_len] = .{
                            .layer = null,
                            .scalar_opacity = if (op < opaque_from) cur_opacity * op else cur_opacity,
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
                    const radii = resolveCmdRadii(extra, cmd, box);

                    // 1. Outer CSS box-shadows (painted in reverse declaration order beneath background).
                    if (extra) |ex| {
                        const shadows = page.getShadows(ex.shadows);
                        if (shadows.len > 0) {
                            var si = shadows.len;
                            while (si > 0) {
                                si -= 1;
                                const sh = shadows[si];
                                if (!sh.inset) {
                                    if (box_xf.is_identity) {
                                        try drawOuterBoxShadow(fb.allocator, target, box, radii, sh, ex.has_solid_bg and cmd.color.a == 255, cur_opacity, clip_state);
                                    } else {
                                        drawOuterBoxShadowTransformed(target, box, radii, sh, cur_opacity, clip_state, box_xf);
                                    }
                                }
                            }
                        }
                    }

                    // 2. Solid background fill.
                    const under = if (extra) |ex| ex.backgroundUnderBorder(box, radii) else null;
                    const fill_box, const fill_radii = under orelse .{ box, radii };
                    const draw_solid = if (extra) |ex| ex.has_solid_bg else true;
                    if (draw_solid and cmd.color.a > 0) {
                        if (box_xf.is_identity) {
                            drawRoundedRect(target, fill_box, fill_radii, cmd.color, cur_opacity, clip_state);
                        } else {
                            drawRoundedRectTransformed(target, fill_box, fill_radii, cmd.color, cur_opacity, clip_state, box_xf);
                        }
                    }

                    // 3. The layers of the background, from the lowest to the topmost.
                    if (extra) |ex| {
                        const behind: Behind = .{
                            .page = page,
                            .is_canvas = cmd.node_id == page.tree.root,
                            .is_still = cur_xf.is_identity,
                            .target = target,
                            .extra = ex,
                            .box = box,
                            .radii = radii,
                            .fill_box = fill_box,
                            .fill_radii = fill_radii,
                            .is_under_border = under != null,
                            .opacity = cur_opacity,
                            .clip_state = clip_state,
                            .xf = box_xf,
                        };
                        const lower = page.getBackgrounds(ex.lower_backgrounds);
                        var layer = lower.len;
                        while (layer > 0) {
                            layer -= 1;
                            try behind.paintLayer(lower[layer]);
                        }
                        try behind.paintLayer(.{ .gradient_index = ex.gradient_index, .image = ex.bg_image });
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
                                    if (box_xf.is_identity) {
                                        try drawInsetBoxShadow(fb.allocator, target, box, radii, ex.border_widths, sh, cur_opacity, clip_state);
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
                    const radii = resolveCmdRadii(extra, cmd, box);
                    const styles = if (extra) |ex| ex.border_styles else cmd.edges;
                    const widths = resolveBorderWidths(extra, cmd.stroke_width);
                    const colors = if (extra) |ex| ex.border_colors else border_style.BorderColors{};
                    if (box_xf.is_identity) {
                        try drawStrokeRect(fb.allocator, target, box, widths, styles, colors, cmd.color, radii, cur_opacity, clip_state);
                    } else {
                        drawStrokeRectTransformed(target, box, widths, styles, colors, cmd.color, radii, cur_opacity, clip_state, box_xf);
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
                        const outer_w = box.w + 2.0 * expand;
                        const outer_h = box.h + 2.0 * expand;
                        if (outer_w > 0.0 and outer_h > 0.0) {
                            const outer_rect: layout_mod.Rect = .{
                                .x = box.x - expand,
                                .y = box.y - expand,
                                .w = outer_w,
                                .h = outer_h,
                            };
                            const base_radii = resolveCmdRadii(extra, cmd, box);
                            const outer_radii = base_radii.adjustForSpread(expand, outer_w, outer_h);
                            const widths: border_style.BorderWidths = .{ .top = w, .right = w, .bottom = w, .left = w };
                            const styles: border_style.BorderEdgeStyles = .{
                                .top = ol.style,
                                .right = ol.style,
                                .bottom = ol.style,
                                .left = ol.style,
                            };
                            const colors: border_style.BorderColors = .{};
                            if (box_xf.is_identity) {
                                try drawStrokeRect(fb.allocator, target, outer_rect, widths, styles, colors, cmd.color, outer_radii, cur_opacity, clip_state);
                            } else {
                                drawStrokeRectTransformed(target, outer_rect, widths, styles, colors, cmd.color, outer_radii, cur_opacity, clip_state, box_xf);
                            }
                        }
                    }
                }
            },
            .hit_box => {},
            .draw_text => {
                if (!skip and !clip.isEmpty() and cur_opacity > 0 and cmd.text.len > 0 and cur_xf.inv != null) {
                    const extra = page.nodeExtra(cmd.node_id);
                    try drawTextEnhanced(fb.allocator, target, page, cmd, extra, cur_opacity, clip_state, cur_xf);
                }
            },
            .draw_image => {
                if (!skip and !clip.isEmpty() and cur_opacity > 0 and cmd.image_id > 0 and cur_xf.inv != null) {
                    if (page.findImage(cmd.image_id)) |img| {
                        const extra = page.nodeExtra(cmd.node_id);
                        const geom = &page.tree.nodes.items[cmd.node_id].geom;
                        var radii: corner_radii.ResolvedCornerRadii = if (extra) |ex| ex.contentRadii(geom.border, geom.content) else .{};
                        radii.clampToBox(box.w, box.h);
                        try drawImageEnhanced(fb.allocator, target, img, page.loader, box, radii, extra, cur_opacity, clip_state, box_xf);
                    }
                }
            },
        }
    }
    if (layer_stack[0].layer) |*root| {
        compositePremulLayer(.{ .fb = fb }, root, .{ .stack = clip_stack[0..1], .has_complex = false });
    }
}

/// Whether something blends with the root group. That group is isolated: it
/// does not contain the canvas colour below the page (Compositing 1, section 3).
pub fn blendsAtRoot(page: *const page_mod.PageContext) bool {
    const commands = page.render_list.commands.items;
    var surfaces: [max_opacity_depth]bool = undefined;
    var len: usize = 1;
    var open: usize = 0;
    for (commands, 0..) |cmd, i| switch (cmd.kind) {
        .push_layer => {
            if (open == 0 and cmd.blend_mode != .normal) return true;
            if (len == surfaces.len) continue;
            surfaces[len] = needsSurface(page, commands[i..]);
            open += @intFromBool(surfaces[len]);
            len += 1;
        },
        .pop_layer => if (len > 1) {
            len -= 1;
            open -= @intFromBool(surfaces[len]);
        },
        else => {},
    };
    return false;
}

/// Whether the group that starts with `commands[0]` is painted by itself and
/// then put on what lies below it, instead of directly on it.
pub fn needsSurface(page: *const page_mod.PageContext, commands: []const RenderCommand) bool {
    const push = commands[0];
    if (push.blend_mode != .normal or !push.filters.isEmpty() or push.isolate) return true;
    return push.opacity < opaque_from and !paintsOnce(page, commands[1..]);
}

/// The radii belong to the box that layout made; they must fit the painted one.
pub fn resolveCmdRadii(
    extra: ?*const page_mod.NodePaintExtra,
    cmd: RenderCommand,
    box: layout_mod.Rect,
) corner_radii.ResolvedCornerRadii {
    var radii: corner_radii.ResolvedCornerRadii = .uniform(cmd.radius, cmd.rect.w, cmd.rect.h);
    if (extra) |ex| {
        if (!ex.corner_radii.isZero()) radii = ex.corner_radii.resolve(cmd.rect.w, cmd.rect.h);
    }
    radii.clampToBox(box.w, box.h);
    return radii;
}

/// Where the background of a box goes.
const Behind = struct {
    page: *const page_mod.PageContext,
    is_canvas: bool,
    /// Whether no transform moves the box, and with it what is fixed.
    is_still: bool,
    target: layers.RenderTarget,
    extra: *const page_mod.NodePaintExtra,
    box: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    fill_box: layout_mod.Rect,
    fill_radii: corner_radii.ResolvedCornerRadii,
    is_under_border: bool,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,

    /// It goes on under the border if it can be seen there.
    fn areaOf(self: *const Behind, spec: *const background_image.BackgroundImageSpec) layout_mod.Rect {
        if (spec.is_fixed and self.is_still) return .{ .x = 0, .y = 0, .w = self.page.tree.viewport_width, .h = self.page.tree.viewport_height };
        if (self.is_canvas) if (canvasArea(self.page)) |area| return area;
        return insideOf(self.box, self.extra.border_widths);
    }

    fn paintLayer(self: *const Behind, layer: page_mod.BackgroundLayer) error{OutOfMemory}!void {
        const across = self.areaOf(&layer.image);
        if (layer.gradient_index) |index| if (self.page.getGradient(index)) |grad| {
            if (self.xf.is_identity) {
                var inside = self.clip_state;
                if (self.is_under_border) inside.part = .rounded(across);
                var spec = layer.image;
                // Here it is repeated around that area.
                if (self.is_canvas and spec.size != .explicit) spec.size = .{ .explicit = .{} };
                drawTiledGradient(self.target, self.fill_box, self.fill_radii, grad, across, &spec, self.opacity, inside);
            } else {
                drawGradientTransformed(self.target, self.fill_box, self.fill_radii, grad, across, self.opacity, self.clip_state, self.xf);
            }
        };
        const image = self.page.findImage(layer.image.image_id) orelse return;
        try drawBackgroundImage(self.target, image, self.page.loader, self.box, across, self.radii, layer.image, self.extra.image_rendering, self.opacity, self.clip_state, self.xf);
    }
};

/// What is inside of the borders of a box.
fn insideOf(box: layout_mod.Rect, b: border_style.BorderWidths) layout_mod.Rect {
    return .{ .x = box.x + b.left, .y = box.y + b.top, .w = box.w - b.left - b.right, .h = box.h - b.top - b.bottom };
}

/// Where the background of the viewport is placed: in the root element, which scrolls (CSS Backgrounds 3, 2.11.2).
pub fn canvasArea(page: *const page_mod.PageContext) ?layout_mod.Rect {
    const id = page.root_element orelse return null;
    const canvas = &page.tree.nodes.items[page.tree.root];
    var box = page.tree.nodes.items[id].geom.border;
    box.x -= canvas.scroll_x;
    box.y -= canvas.scroll_y;
    const extra = page.nodeExtra(id) orelse return paint_fill.snapToPixels(box);
    return insideOf(paint_fill.snapToPixels(box), extra.border_widths);
}

/// Whether a group (`commands` starts after its `push_layer`) paints a single
/// thing. Then its opacity belongs to that thing and no layer is needed.
fn paintsOnce(page: *const page_mod.PageContext, commands: []const RenderCommand) bool {
    var count: usize = 0;
    for (commands) |cmd| {
        switch (cmd.kind) {
            .pop_layer => return count <= 1,
            .hit_box => {},
            .fill_rect, .rounded_rect => {
                const extra = page.nodeExtra(cmd.node_id) orelse {
                    count += 1;
                    continue;
                };
                count += extra.shadows.len;
                count += @intFromBool(extra.has_solid_bg and cmd.color.a > 0);
                count += @intFromBool(extra.gradient_index != null);
                count += @intFromBool(extra.bg_image.image_id > 0);
                count += extra.lower_backgrounds.len;
            },
            else => return false,
        }
        if (count > 1) return false;
    }
    return false;
}

pub fn resolveBorderWidths(extra: ?*const page_mod.NodePaintExtra, cmd_sw: f32) border_style.BorderWidths {
    if (extra) |ex| {
        if (ex.border_widths.maxWidth() > 0.0) {
            return ex.border_widths;
        }
    }
    const sw = @max(0.0, cmd_sw);
    return .{ .top = sw, .right = sw, .bottom = sw, .left = sw };
}
