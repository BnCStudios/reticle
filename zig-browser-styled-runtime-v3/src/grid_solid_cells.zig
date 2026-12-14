//! Bind current production Grid cells to one known opaque prior tile.
//! Geometric Grid or border-plane proof is required upstream. No other
//! opacity group, foreign paint, or palette assumptions are inherited.
const std = @import("std");
const intake = @import("intake");
const cascade = @import("cascade");
const layout = @import("layout");
const panel = @import("uniform_solid_panel.zig");

pub const Projected = struct { background: cascade.Color, edges: intake.BorderEdges };
const Error = error{UnprovedGridSolidMaterial};

fn area(rect: layout.Rect) panel.Area {
    return .{ .x = rect.x, .y = rect.y, .width = rect.width, .height = rect.height };
}

fn rgb(value: cascade.Color) panel.Rgb {
    return .{ value.r, value.g, value.b };
}

fn color(rgb8: panel.Rgb) cascade.Color {
    return .{ .r = rgb8[0], .g = rgb8[1], .b = rgb8[2], .a = 255 };
}

fn underlay(page: *const intake.Frame, actual: panel.Area, options: layout.Options) Error!panel.Tile {
    const viewport: panel.Area = .{ .x = 0, .y = 0, .width = options.width, .height = options.height };
    if (!viewport.contains(actual)) return error.UnprovedGridSolidMaterial;
    const canvas = page.canvas_color orelse return error.UnprovedGridSolidMaterial;
    if (canvas.a != 255) return error.UnprovedGridSolidMaterial;
    if (page.body_paint) |body| {
        const tile = area(body.rect);
        if (tile.intersects(actual)) {
            if (body.precise != null or body.color.a != 255 or !tile.contains(actual))
                return error.UnprovedGridSolidMaterial;
            return .{ .occupied = tile, .rgb = rgb(body.color) };
        }
    }
    return .{ .occupied = viewport, .rgb = rgb(canvas) };
}

fn sharp(box: layout.Box) bool {
    if (box.precise != null or box.visible_precise != null or box.continuations != null or box.actionable or box.line_count != 0)
        return false;
    if (box.horizontal) |h| if (h.x_px64 != box.rect.x * layout.subpixels_per_px or h.width_px64 != box.rect.width * layout.subpixels_per_px)
        return false;
    return true;
}

pub fn project(page: *const intake.Frame, slot: usize, item: intake.StyledBox, options: layout.Options) Error!?Projected {
    const scene = page.grid_solid_cell_scene orelse return null;
    if (scene.cells == 0 or scene.host_slot >= page.result.boxes_written or scene.cells > page.result.boxes_written - scene.host_slot - 1)
        return error.UnprovedGridSolidMaterial;
    if (slot <= scene.host_slot or slot - scene.host_slot > scene.cells) return null;
    if (item.opacity == 1) return null;
    const fill = item.background_color orelse return null;
    const edges = item.border_edges orelse return null;
    const widths = edges.widths();
    const horizontal = @as(u64, widths.left) + widths.right;
    const vertical = @as(u64, widths.top) + widths.bottom;
    if (horizontal == 0 and vertical == 0) return null;

    const box = item.geometry;
    const visible = box.visible orelse return null;
    const actual = area(box.rect);
    const screen = area(visible);
    const host = page.boxes[scene.host_slot];
    const first = scene.host_slot + 1;
    const end = first + scene.cells;
    if (host.geometry.id != scene.source or host.opacity != 1 or host.background_color != null or
        (if (host.border_edges) |e| !std.meta.eql(e.widths(), layout.Insets{}) else false) or
        host.border_width != 0 or host.outline != null or !sharp(host.geometry) or
        host.exterior_shadow != null or host.inset_shadow != null or page.background_svgs[scene.host_slot] != null or
        page.svg_graphics[scene.host_slot] != null or page.backdrops.count != 0 or page.scale_paint.ink_count != 0 or
        page.local_polygon != null or page.card_raster_count != 0 or page.retained_scrollbar_chrome != null or page.retained_scrollbar_none != null)
        return error.UnprovedGridSolidMaterial;
    if (!sharp(box) or item.control or item.hidden_box_paint or item.outline != null or item.exterior_shadow != null or
        item.inset_shadow != null or item.border_image != null or item.inline_bands != null or item.gap_rules != null or
        item.border_width != 0 or item.background_clip != .border_box or !cascade.PaintRadius.squareAll(item.radii) or
        page.background_svgs[slot] != null or page.svg_graphics[slot] != null or fill.a != 255 or
        horizontal >= box.rect.width or vertical >= box.rect.height)
        return error.UnprovedGridSolidMaterial;
    const edge = edges.top.color orelse return error.UnprovedGridSolidMaterial;
    if (edge.a != 255) return error.UnprovedGridSolidMaterial;
    for ([_]intake.BorderEdge{ edges.top, edges.right, edges.bottom, edges.left }) |border| {
        if (border.width == 0 or border.width > 128 or border.style != .solid or border.color == null or
            !std.meta.eql(border.color.?, edge)) return error.UnprovedGridSolidMaterial;
    }
    for (page.boxes[0..page.result.boxes_written], 0..) |other, next_slot| {
        if (next_slot == scene.host_slot or next_slot == slot) continue;
        if (next_slot >= first and next_slot < end) {
            if (!sharp(other.geometry) or actual.intersects(area(other.geometry.rect))) return error.UnprovedGridSolidMaterial;
        } else if (other.stock_root_border_band) |stripe| {
            if (actual.intersects(area(stripe.documentPaint(other.geometry) catch return error.UnprovedGridSolidMaterial)))
                return error.UnprovedGridSolidMaterial;
        } else return error.UnprovedGridSolidMaterial;
    }
    const resolved = panel.project(screen, try underlay(page, screen, options), rgb(fill), rgb(edge), item.opacity) orelse
        return error.UnprovedGridSolidMaterial;
    var new_edges = edges;
    const mixed = color(resolved.edge);
    new_edges.top.color = mixed;
    new_edges.right.color = mixed;
    new_edges.bottom.color = mixed;
    new_edges.left.color = mixed;
    return .{ .background = color(resolved.fill), .edges = new_edges };
}
