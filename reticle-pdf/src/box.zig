//! Backgrounds, shadows, borders and pictures.

const std = @import("std");
const layout = @import("layout");
const render = @import("render");
const painter_mod = @import("painter.zig");
const plan = @import("plan.zig");

const Color = layout.Color;
const Error = painter_mod.Error;
const Extra = render.NodePaintExtra;
const Painter = painter_mod.Painter;
const Radii = render.ResolvedCornerRadii;
const Rect = layout.Rect;
const RenderCommand = render.RenderCommand;

/// More pictures than this in one background become one.
const max_tiles = 2000;

pub fn fill(to: *Painter, command: RenderCommand) Error!void {
    const page = to.page;
    var box = render.snapToPixels(command.rect);
    // What lies below the document has the colour of the page too.
    if (command.node_id == page.tree.root and to.open.items.len == 0) box.h = @max(box.h, to.window.h - box.y);
    if (!(box.w > 0 and box.h > 0)) return;
    const maybe_extra = page.nodeExtra(command.node_id);
    const radii = render.placing.cornerRadii(maybe_extra, command, box);
    const extra = (maybe_extra orelse return fillBox(to, box, radii, command.color)).*;
    const shadows = page.getShadows(extra.shadows);
    var clear = command;
    clear.color = .transparent;

    var i = shadows.len;
    while (i > 0) {
        i -= 1;
        const shadow = shadows[i];
        if (shadow.inset or shadow.color.a == 0) continue;
        if (shadow.blur_radius <= 0) {
            try sharpShadow(to, box, radii, shadow);
        } else {
            var place = plan.grown(box, plan.shadowReach(shadow));
            place.x += shadow.offset_x;
            place.y += shadow.offset_y;
            try to.paintPixels(place, .{ .one = .{ .command = clear, .extra = .{ .corner_radii = extra.corner_radii, .has_solid_bg = false }, .shadows = shadows[i..][0..1] } });
        }
    }

    const inside, const inside_radii = extra.backgroundUnderBorder(box, radii) orelse .{ box, radii };
    if (extra.has_solid_bg) try fillBox(to, inside, inside_radii, command.color);

    if (extra.gradient_index != null) {
        var placement = extra.bg_image;
        placement.image_id = 0;
        try clipTo(to, inside, inside_radii);
        try to.paintPixels(box, .{ .one = .{ .command = clear, .extra = .{ .has_solid_bg = false, .gradient_index = extra.gradient_index, .bg_image = placement, .border_widths = extra.border_widths } } });
        try to.content.op("Q", .{});
    }
    if (page.findImage(extra.bg_image.image_id)) |found| {
        try clipTo(to, box, radii);
        if (!try tiles(to, found.*, box, &extra)) {
            try to.paintPixels(box, .{ .one = .{ .command = clear, .extra = .{ .has_solid_bg = false, .bg_image = extra.bg_image, .image_rendering = extra.image_rendering } } });
        }
        try to.content.op("Q", .{});
    }

    i = shadows.len;
    while (i > 0) {
        i -= 1;
        if (!shadows[i].inset or shadows[i].color.a == 0) continue;
        try to.paintPixels(box, .{ .one = .{
            .command = clear,
            .extra = .{ .corner_radii = extra.corner_radii, .has_solid_bg = false, .border_widths = extra.border_widths },
            .shadows = shadows[i..][0..1],
        } });
    }
}

fn fillBox(to: *Painter, rect: Rect, radii: Radii, color: Color) Error!void {
    if (color.a == 0) return;
    try begin(to, color);
    try to.content.fillColor(color);
    try to.content.box(rect, radii);
    try to.content.op("f", .{});
    try end(to, color);
}

/// Only what lets something through needs a state of its own.
fn begin(to: *Painter, color: Color) Error!void {
    if (color.a == 255) return;
    try to.content.op("q", .{});
    try to.setOpacity(@as(f32, @floatFromInt(color.a)) / 255);
}

fn end(to: *Painter, color: Color) Error!void {
    if (color.a != 255) try to.content.op("Q", .{});
}

/// Until the next `Q`.
fn clipTo(to: *Painter, rect: Rect, radii: Radii) Error!void {
    try to.content.op("q", .{});
    try to.content.box(rect, radii);
    try to.content.op("W n", .{});
}

/// A shadow is not seen through its box.
fn sharpShadow(to: *Painter, box: Rect, radii: Radii, shadow: render.BoxShadow) Error!void {
    var place = plan.grown(box, shadow.spread_radius);
    if (!(place.w > 0 and place.h > 0)) return;
    place.x += shadow.offset_x;
    place.y += shadow.offset_y;
    try to.content.op("q", .{});
    try to.content.rect(plan.grown(box, plan.shadowReach(shadow) + @abs(shadow.offset_x) + @abs(shadow.offset_y)));
    try to.content.box(box, radii);
    try to.content.op("W* n", .{});
    try fillBox(to, place, radii.outsetFor(box.w, box.h, shadow.spread_radius), shadow.color);
    try to.content.op("Q", .{});
}

/// False if there are too many.
fn tiles(to: *Painter, picture: render.DecodedImage, box: Rect, extra: *const Extra) Error!bool {
    if (picture.width == 0 or picture.height == 0) return true;
    const spec = extra.bg_image;
    const tile = render.placing.backgroundTile(box, @floatFromInt(picture.width), @floatFromInt(picture.height), spec.size);
    if (!(tile.w > 1e-4 and tile.h > 1e-4)) return true;
    const offset = spec.position.resolve(box.w, box.h, tile.w, tile.h);
    const inverse = to.matrix().invert() orelse return true;
    const shown = painter_mod.common(box, inverse.transformRectBounds(to.window));
    if (!(shown.w > 0 and shown.h > 0)) return true;
    const across = steps(box.x + offset.x, tile.w, shown.x, shown.w, spec.repeat == .repeat or spec.repeat == .repeat_x);
    const down = steps(box.y + offset.y, tile.h, shown.y, shown.h, spec.repeat == .repeat or spec.repeat == .repeat_y);
    if (!(across.count > 0 and down.count > 0)) return true;
    const count = across.count * down.count;
    if (!(count <= max_tiles and count <= @as(f32, @floatFromInt(to.tiles_left)))) return false;
    const name = try to.imageName(picture, !extra.image_rendering.isNearest()) orelse return true;
    to.tiles_left -= @intFromFloat(count);
    var y: f32 = 0;
    while (y < down.count) : (y += 1) {
        var x: f32 = 0;
        while (x < across.count) : (x += 1) {
            try to.putImage(name, .{ .x = across.first + x * tile.w, .y = down.first + y * tile.h, .w = tile.w, .h = tile.h });
        }
    }
    return true;
}

/// Where the first tile lies that can be seen, and how many there are.
fn steps(start: f32, size: f32, from: f32, length: f32, repeats: bool) struct { first: f32, count: f32 } {
    if (!repeats) return .{ .first = start, .count = if (start < from + length and start + size > from) 1 else 0 };
    const first = start + @floor((from - start) / size) * size;
    return .{ .first = first, .count = @ceil((from + length - first) / size) };
}

pub fn border(to: *Painter, command: RenderCommand) Error!void {
    const box = render.snapToPixels(command.rect);
    const maybe_extra = to.page.nodeExtra(command.node_id);
    const extra: Extra = if (maybe_extra) |known| known.* else .{ .border_styles = command.edges };
    const widths = render.placing.borderWidths(maybe_extra, command.stroke_width);
    try stroke(to, command, box, render.placing.cornerRadii(maybe_extra, command, box), .{
        .{ .width = widths.top, .style = extra.border_styles.top, .color = extra.border_colors.top orelse command.color },
        .{ .width = widths.right, .style = extra.border_styles.right, .color = extra.border_colors.right orelse command.color },
        .{ .width = widths.bottom, .style = extra.border_styles.bottom, .color = extra.border_colors.bottom orelse command.color },
        .{ .width = widths.left, .style = extra.border_styles.left, .color = extra.border_colors.left orelse command.color },
    });
}

pub fn outline(to: *Painter, command: RenderCommand) Error!void {
    const box = render.snapToPixels(command.rect);
    const extra = to.page.nodeExtra(command.node_id);
    const spec: @FieldType(Extra, "outline") = if (extra) |known| known.outline else .{ .width = command.stroke_width, .style = .solid };
    if (!spec.isVisible()) return;
    const reach = spec.offset + spec.width;
    const outer = plan.grown(box, reach);
    if (!(outer.w > 0 and outer.h > 0)) return;
    const radii = render.placing.cornerRadii(extra, command, box).adjustForSpread(reach, outer.w, outer.h);
    try stroke(to, command, outer, radii, @splat(.{ .width = spec.width, .style = spec.style, .color = command.color }));
}

const Edge = struct {
    width: f32,
    style: @FieldType(@FieldType(Extra, "outline"), "style"),
    color: Color,

    fn isVisible(self: Edge) bool {
        return self.style.isVisible() and self.width > 0 and self.color.a > 0;
    }
};

/// The edges are the ones at the top, at the right, at the bottom and at the left.
fn stroke(to: *Painter, command: RenderCommand, box: Rect, radii: Radii, edges: [4]Edge) Error!void {
    if (!(box.w > 0 and box.h > 0)) return;
    const top, const right, const bottom, const left = edges;
    if (radii.isZero()) {
        if (render.placing.areSidesJoined(
            .{ .top = top.width, .right = right.width, .bottom = bottom.width, .left = left.width },
            .{ .top = top.style, .right = right.style, .bottom = bottom.style, .left = left.style },
            .{ top.color, right.color, bottom.color, left.color },
        )) return joined(to, box, edges);
        const above = @min(box.h, if (top.style.isVisible()) top.width else 0);
        const below = @min(box.h - above, if (bottom.style.isVisible()) bottom.width else 0);
        const middle = box.h - above - below;
        try line(to, top, .{ .x = box.x, .y = box.y, .w = box.w, .h = above }, true);
        try line(to, bottom, .{ .x = box.x, .y = box.y + box.h - below, .w = box.w, .h = below }, true);
        try line(to, left, .{ .x = box.x, .y = box.y + above, .w = @min(left.width, box.w), .h = middle }, false);
        const w = @min(right.width, box.w);
        return line(to, right, .{ .x = box.x + box.w - w, .y = box.y + above, .w = w, .h = middle }, false);
    }
    for (edges) |edge| if (!edge.style.isUnbroken() or !std.meta.eql(edge.color, top.color)) {
        return to.paintPixels(box, .{ .one = .{ .command = command, .extra = to.page.nodeExtra(command.node_id).?.* } });
    };
    if (top.color.a == 0) return;
    const inner: Rect = .{ .x = box.x + left.width, .y = box.y + top.width, .w = box.w - left.width - right.width, .h = box.h - top.width - bottom.width };
    if (!(inner.w > 0 and inner.h > 0)) return fillBox(to, box, radii, top.color);
    try begin(to, top.color);
    try to.content.fillColor(top.color);
    try to.content.box(box, radii);
    try to.content.box(inner, radii.insetEdges(top.width, right.width, bottom.width, left.width, inner.w, inner.h));
    try to.content.op("f*", .{});
    try end(to, top.color);
}

/// Each edge goes up to the diagonals between it and the next ones.
fn joined(to: *Painter, box: Rect, edges: [4]Edge) Error!void {
    const right = box.x + box.w;
    const bottom = box.y + box.h;
    // The later ones are above the earlier ones, so that nothing shines through where they meet.
    for ([_]render.placing.Side{ .top, .bottom, .left, .right }) |side| {
        const i: usize = @backingInt(side);
        const lies = side == .top or side == .bottom;
        const edge = edges[i];
        const width = @min(edge.width, if (lies) box.h else box.w);
        if (!edge.isVisible() or !(width > 0)) continue;
        const before = edges[if (lies) 3 else 0];
        const after = edges[if (lies) 1 else 2];
        for (render.placing.borderLines(edge.style, side, width, edge.color).slice()) |part| {
            var corners: [4][2]f32 = undefined;
            for (&corners, [_]f32{ part.from, part.from, part.to, part.to }, [_]bool{ true, false, false, true }) |*at, depth, is_start| {
                const next = if (is_start) before else after;
                const under: f32 = if (lies and next.color.a == 255 and next.style != .double) 0.5 else 0;
                const inset = @max(0, @max(0, next.width) * depth / width - under);
                at.* = switch (side) {
                    .top => .{ if (is_start) box.x + inset else right - inset, box.y + depth },
                    .bottom => .{ if (is_start) box.x + inset else right - inset, bottom - depth },
                    .left => .{ box.x + depth, if (is_start) box.y + inset else bottom - inset },
                    .right => .{ right - depth, if (is_start) box.y + inset else bottom - inset },
                };
            }
            try begin(to, part.color);
            try to.content.fillColor(part.color);
            try to.content.quad(corners);
            try to.content.op("f", .{});
            try end(to, part.color);
        }
    }
}

/// One straight edge, which fills `rect`.
fn line(to: *Painter, edge: Edge, rect: Rect, across: bool) Error!void {
    if (!edge.isVisible() or !(rect.w > 0 and rect.h > 0)) return;
    if (edge.style.isUnbroken()) return fillBox(to, rect, .{}, edge.color);
    const length, const width = if (across) .{ rect.w, rect.h } else .{ rect.h, rect.w };
    const is_dotted = edge.style == .dotted;
    // The dashes come out even, as on the screen.
    const dash, const gap, const start = if (is_dotted) dots: {
        const count = @max(1, @round((length - width) / @max(2, 2 * width)));
        break :dots .{ 0, @max(0.01, (length - width) / count), width / 2 };
    } else dashes: {
        const count = @max(1, @floor((length + 1.5 * width) / (4.5 * width)));
        const one = 2 * length / (3 * count - 1);
        break :dashes .{ one, one / 2, 0 };
    };
    try to.content.op("q", .{});
    try to.setOpacity(@as(f32, @floatFromInt(edge.color.a)) / 255);
    try to.content.strokeColor(edge.color);
    try to.content.op("w", .{width});
    if (is_dotted) try to.content.op("J", .{1});
    try to.content.print("[", .{});
    try to.content.number(dash, 4);
    try to.content.number(gap, 4);
    try to.content.print("] 0 d\n", .{});
    // A little longer than its last dot, which rounding could take away otherwise.
    const last = length - start + @as(f32, if (is_dotted) 0.005 else 0);
    const middle = width / 2;
    if (across) {
        try to.content.op("m", .{ rect.x + start, rect.y + middle });
        try to.content.op("l", .{ rect.x + last, rect.y + middle });
    } else {
        try to.content.op("m", .{ rect.x + middle, rect.y + start });
        try to.content.op("l", .{ rect.x + middle, rect.y + last });
    }
    try to.content.op("S Q", .{});
}

pub fn image(to: *Painter, command: RenderCommand) Error!void {
    const page = to.page;
    const box = render.snapToPixels(command.rect);
    var picture = (page.findImage(command.image_id) orelse return).*;
    if (!(box.w > 0 and box.h > 0)) return;
    if (picture.later) |later| {
        const loader = page.loader orelse return;
        const pixels = try loader.load(loader.ctx, later.handle) orelse return;
        picture.width = pixels.width;
        picture.height = pixels.height;
        picture.pixels = pixels.bytes;
    }
    const extra: Extra = if (page.nodeExtra(command.node_id)) |known| known.* else .{};
    const geom = &page.tree.nodes.items[command.node_id].geom;
    var radii = extra.contentRadii(geom.border, geom.content);
    radii.clampToBox(box.w, box.h);
    const place = render.placing.objectFit(box, @floatFromInt(picture.width), @floatFromInt(picture.height), extra.object_fit, extra.object_position);
    if (!(place.w > 1e-4 and place.h > 1e-4)) return;
    const name = try to.imageName(picture, !extra.image_rendering.isNearest()) orelse return;
    const reaches_out = place.x < box.x or place.y < box.y or place.x + place.w > box.x + box.w or place.y + place.h > box.y + box.h;
    const is_clipped = reaches_out or !radii.isZero();
    if (is_clipped) try clipTo(to, box, radii);
    try to.putImage(name, place);
    if (is_clipped) try to.content.op("Q", .{});
}
