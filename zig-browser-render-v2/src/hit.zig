const std = @import("std");
const html_v2 = @import("html_v2");
const layout_v2 = @import("layout_v2");
const gradient = @import("gradient.zig");
const transform = @import("transform.zig");
const pipeline = @import("pipeline.zig");
const raster = @import("raster.zig");

pub const HitTarget = struct {
    layout_node: layout_v2.NodeId,
    dom_node: html_v2.tree.NodeId,
    tag: []const u8,
    id: ?[]const u8,
    href: ?[]const u8,
    control_name: ?[]const u8,
    control_type: ?[]const u8,
    interactive: bool,
    local_x: f32,
    local_y: f32,
};

const HitClipEntry = struct {
    rect: layout_v2.Rect,
    inv_mat: ?transform.Affine2D,
    radii: ?gradient.ResolvedCornerRadii = null,
};

const HitTransformEntry = struct {
    mat: transform.Affine2D,
    inv: ?transform.Affine2D,
};

/// Maps a viewport coordinate `(x, y)` through the stacking-ordered `RenderDisplayList`
/// using exact inverse 2D affine transforms and per-clip local-space checks, returning
/// the topmost painted hit target with originating DOM node, enclosing `<a href>`, and
/// form control metadata.
pub fn hitTestPage(page: *const pipeline.PageContext, x: f32, y: f32) ?HitTarget {
    if (!std.math.isFinite(x) or !std.math.isFinite(y)) return null;

    var clip_stack: [raster.max_clip_depth]HitClipEntry = undefined;
    var clip_len: usize = 0;

    var xform_stack: [64]HitTransformEntry = undefined;
    var xform_len: usize = 1;
    xform_stack[0] = .{
        .mat = transform.Affine2D.identity,
        .inv = transform.Affine2D.identity,
    };

    var best_node: ?layout_v2.NodeId = null;
    var best_local_x: f32 = 0.0;
    var best_local_y: f32 = 0.0;
    var best_interactive: bool = false;

    for (page.render_list.commands.items) |cmd| {
        const cur_xf = xform_stack[xform_len - 1];

        switch (cmd.kind) {
            .push_transform => {
                if (xform_len < xform_stack.len) {
                    const next_mat = cur_xf.mat.multiply(cmd.matrix);
                    xform_stack[xform_len] = .{
                        .mat = next_mat,
                        .inv = next_mat.invert(),
                    };
                    xform_len += 1;
                }
            },
            .pop_transform => {
                if (xform_len > 1) xform_len -= 1;
            },
            .push_clip => {
                if (clip_len < clip_stack.len) {
                    var radii: ?gradient.ResolvedCornerRadii = null;
                    if (page.nodeExtra(cmd.node_id)) |extra| {
                        if (!extra.corner_radii.isZero()) {
                            const r = extra.corner_radii.resolve(cmd.rect.w, cmd.rect.h);
                            if (!r.isZero()) radii = r;
                        }
                    }
                    clip_stack[clip_len] = .{
                        .rect = cmd.rect,
                        .inv_mat = cur_xf.inv,
                        .radii = radii,
                    };
                    clip_len += 1;
                }
            },
            .pop_clip => {
                if (clip_len > 0) clip_len -= 1;
            },
            .push_layer, .pop_layer, .stroke_outline => {},
            .fill_rect, .rounded_rect, .stroke_rect, .draw_text, .draw_image => {
                if (cmd.node_id >= page.tree.nodes.items.len) continue;
                const lnode = page.tree.nodes.items[cmd.node_id];
                if (!lnode.style.pointer_events or !lnode.style.visible) continue;
                if (cmd.rect.w <= 0.0 or cmd.rect.h <= 0.0) continue;

                // Singular transform collapses the subtree to zero area.
                const inv = cur_xf.inv orelse continue;

                // Verify all active clips in their respective local spaces.
                var inside_clips = true;
                for (clip_stack[0..clip_len]) |ce| {
                    const c_inv = ce.inv_mat orelse {
                        inside_clips = false;
                        break;
                    };
                    const cpt = c_inv.apply(x, y);
                    if (!ce.rect.contains(cpt.x, cpt.y)) {
                        inside_clips = false;
                        break;
                    }
                    if (ce.radii) |r| {
                        if (raster.roundedRectSdf(cpt.x, cpt.y, ce.rect, r) > 0.0) {
                            inside_clips = false;
                            break;
                        }
                    }
                }
                if (!inside_clips) continue;

                const pt = inv.apply(x, y);
                if (!cmd.rect.contains(pt.x, pt.y)) continue;

                if (cmd.kind == .fill_rect or cmd.kind == .rounded_rect or cmd.kind == .stroke_rect or cmd.kind == .draw_image) {
                    if (page.nodeExtra(cmd.node_id)) |extra| {
                        if (!extra.corner_radii.isZero()) {
                            const r = extra.corner_radii.resolve(cmd.rect.w, cmd.rect.h);
                            if (!r.isZero() and raster.roundedRectSdf(pt.x, pt.y, cmd.rect, r) > 0.0) {
                                continue;
                            }
                        }
                    } else if (cmd.radius > 0.0) {
                        const r = gradient.ResolvedCornerRadii.uniform(cmd.radius, cmd.rect.w, cmd.rect.h);
                        if (!r.isZero() and raster.roundedRectSdf(pt.x, pt.y, cmd.rect, r) > 0.0) {
                            continue;
                        }
                    }
                }

                best_node = cmd.node_id;
                best_local_x = pt.x - cmd.rect.x;
                best_local_y = pt.y - cmd.rect.y;
                best_interactive = lnode.interactive;
            },
        }
    }

    const hit_node = best_node orelse return null;
    if (hit_node >= page.layout_to_dom.items.len) return null;

    const dom_id = page.layout_to_dom.items[hit_node];
    if (dom_id == html_v2.tree.none or dom_id >= page.doc.nodes.items.len) return null;

    const dom_node = page.doc.get(dom_id);
    // For text nodes, report the nearest element's tag/id while still preserving dom_node.
    var elem_id: html_v2.tree.NodeId = dom_id;
    if (dom_node.kind != .element) {
        elem_id = dom_node.parent;
    }

    const tag: []const u8 = if (elem_id != html_v2.tree.none and elem_id < page.doc.nodes.items.len and page.doc.get(elem_id).kind == .element)
        page.doc.get(elem_id).tag
    else
        "";
    const id_attr: ?[]const u8 = if (elem_id != html_v2.tree.none) page.doc.getAttr(elem_id, "id") else null;

    var href: ?[]const u8 = null;
    var control_name: ?[]const u8 = null;
    var control_type: ?[]const u8 = null;
    var interactive = best_interactive;

    var cur: html_v2.tree.NodeId = elem_id;
    var depth: usize = 0;
    while (cur != html_v2.tree.none and cur < page.doc.nodes.items.len and depth < 256) : (depth += 1) {
        const n = page.doc.get(cur);
        if (n.kind == .element) {
            if (href == null and std.mem.eql(u8, n.tag, "a")) {
                if (page.doc.getAttr(cur, "href")) |h| {
                    href = h;
                    interactive = true;
                }
            }
            if (control_name == null and isFormControl(n.tag)) {
                control_name = page.doc.getAttr(cur, "name");
                control_type = page.doc.getAttr(cur, "type") orelse n.tag;
                interactive = true;
            }
        }
        cur = n.parent;
    }

    return .{
        .layout_node = hit_node,
        .dom_node = dom_id,
        .tag = tag,
        .id = id_attr,
        .href = href,
        .control_name = control_name,
        .control_type = control_type,
        .interactive = interactive,
        .local_x = best_local_x,
        .local_y = best_local_y,
    };
}

/// Scrolls a scrollable container by `(dx, dy)` and rebuilds both the legacy
/// `DisplayList` and the stacking-ordered `RenderDisplayList` so subsequent
/// `rasterize` and `hitTestPage` calls reflect the new scroll offset.
pub fn scrollPage(
    page: *pipeline.PageContext,
    layout_node: layout_v2.NodeId,
    dx: f32,
    dy: f32,
) layout_v2.LayoutError!bool {
    const changed = layout_v2.scrollBy(&page.tree, layout_node, dx, dy);
    if (changed) {
        try layout_v2.buildDisplayList(&page.tree, &page.display_list);
        try page.rebuildRenderList();
    }
    return changed;
}

fn isFormControl(tag: []const u8) bool {
    return std.mem.eql(u8, tag, "input") or
        std.mem.eql(u8, tag, "button") or
        std.mem.eql(u8, tag, "select") or
        std.mem.eql(u8, tag, "textarea");
}
