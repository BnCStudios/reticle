//! Placed geometry check, not HTML/CSS admission. Caller must have already
//! closed the source census and proved these three semantic owners.
const std = @import("std");
const layout = @import("layout");
const origin = @import("positioned_svg_origin.zig");

pub const Slots = struct { owner: usize, svg: usize, leaf: usize };
pub const Placed = struct {
    owner: layout.Box,
    svg: layout.Box,
    leaf: layout.Box,
    phase: origin.Fact,
};

pub fn disjoint(placed: Placed, opts: layout.Options) bool {
    const owner = placed.owner;
    const svg = placed.svg;
    const leaf = placed.leaf;
    const phase = placed.phase;
    if (phase.child_id != svg.id or phase.parent_id != owner.id or !phase.default_svg_clip or
        !phase.agrees(svg.rect.x, svg.rect.y, svg.rect.width, svg.rect.height)) return false;
    for ([_]layout.Box{ leaf, svg, owner }) |b| {
        if (b.horizontal != null or b.precise != null or b.visible_precise != null or b.actionable or b.line_count != 0 or
            !fullyVisibleBoundedRgb8(b, opts)) return false;
    }
    return !intersects(leaf.rect, svg.rect) and !intersects(leaf.rect, owner.rect);
}

fn intersects(a: layout.Rect, b: layout.Rect) bool {
    return @as(u64, a.x) < @as(u64, b.x) + b.width and @as(u64, b.x) < @as(u64, a.x) + a.width and
        @as(u64, a.y) < @as(u64, b.y) + b.height and @as(u64, b.y) < @as(u64, a.y) + a.height;
}

pub fn fullyVisibleBoundedRgb8(box: layout.Box, options: layout.Options) bool {
    const r = box.rect;
    const vis = box.visible orelse return false;
    if (!std.meta.eql(r, vis) or r.width == 0 or r.height == 0 or r.width > 128 or r.height > 128 or
        r.width * r.height > 4096 or @as(u64, r.x) + r.width > options.width or
        @as(u64, r.y) + r.height > options.height or r.x > 32768 or r.y > 32768 or
        box.continuations != null or box.visible_text_overflow) return false;
    if (box.horizontal) |h| if (h.x_px64 != r.x * 64 or h.width_px64 != r.width * 64) return false;
    if (box.precise) |v| if (!std.meta.eql(v, layout.VerticalGeometry.fromRect(r))) return false;
    if (box.visible_precise) |v| if (!std.meta.eql(v, layout.VerticalGeometry.fromRect(r))) return false;
    return true;
}
