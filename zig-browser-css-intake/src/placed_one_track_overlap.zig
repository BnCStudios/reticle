//! Bridge measured overlap formatting to actual ordinary native slots.
//! It consumes a finalized wrapper from the parent grid; never paints,
//! changes rank, injects DOM, or substitutes a guessed absolute position.
const std = @import("std");
const dom = @import("dom");
const layout = @import("layout");
const attachment = @import("source_attachment.zig");
const native = @import("nested_one_track_overlap.zig");
const source = @import("source_owned_overlap_grid.zig");
const font = @import("browser_font_contract");
const unit = layout.subpixels_per_px;
const held = error.UnprovedMeasuredStepsBadgeLayout;

pub const MeasuredRun = struct {
    text: source.TextMeasure,
    pixels: f64,
    glyphs: []const font.PositionedAsciiGlyph,
};

pub const Placed = struct {
    id: [4]u32,
    slot: [4]usize,
    rect: [4]attachment.Rect64,
    text_slot: usize,
    label: []const u8,
    run: layout.LineFont,
};

fn add(a: u32, b: u32) !u32 {
    return std.math.add(u32, a, b) catch held;
}

fn checkedRect(base: attachment.Rect64, r: native.Rect) !attachment.Rect64 {
    const answer: attachment.Rect64 = .{ .x = try add(base.x, r.x), .y = try add(base.y, r.y), .width = r.width, .height = r.height };
    // Visible overflow inside the local formatting context does not add
    // to the direct wrapper's track contribution.
    if (r.width == 0 or r.height == 0 or
        try add(r.x, r.width) > base.width or try add(r.y, r.height) > base.height) return held;
    return answer;
}

pub noinline fn place(doc: dom.Document, grid_anchor: attachment.Anchor, wrapper_slot: usize, wrapper: layout.Box, tape: source.NormalTape, used: *const native.Used, run: MeasuredRun) !Placed {
    const src = used.source;
    if (!src.valid() or !std.meta.eql(src, tape.source) or tape.parent_slot != wrapper_slot or
        !attachment.stableSource(wrapper.id, wrapper, src.parent) or wrapper.actionable or wrapper.line_count != 0 or
        grid_anchor.owner == 0 or grid_anchor.owner >= src.parent or src.text > doc.nodes.len or
        doc.nodes[src.parent - 1].parent != @as(u16, @intCast(grid_anchor.owner - 1)) or
        doc.nodes[src.text - 1].parent != @as(u16, @intCast(src.foreground - 1)))
        return held;
    const basis = try attachment.usedRect(wrapper);
    if (basis.width != used.offer.width or basis.height != used.offer.height or basis.x < grid_anchor.used.x or basis.y < grid_anchor.used.y or
        try add(basis.x, basis.width) > try add(grid_anchor.used.x, grid_anchor.used.width) or
        try add(basis.y, basis.height) > try add(grid_anchor.used.y, grid_anchor.used.height))
        return held;

    // Borrow the original, independently shaped source, including tracking;
    // a replacement digit run with the same aggregate width is not evidence.
    const read = run.text;
    const raw = doc.nodes[src.text - 1];
    if (raw.kind != .text or raw.value.ptr != read.raw.ptr or !std.mem.eql(u8, raw.value, read.raw) or read.raw.len == 0 or
        read.raw.len != run.glyphs.len or read.face == 0 or read.owner != src.foreground or read.text != src.text or
        read.generation != src.generation or read.advance != used.run.width or read.strut != used.run.height or
        try add(used.run.y, read.above) != used.baseline or !std.math.isFinite(run.pixels) or run.pixels <= 0 or run.pixels > 128)
        return held;
    var advance: u32 = 0;
    var pen: u64 = 0;
    for (read.raw, run.glyphs, 0..) |c, glyph, i| {
        if (!std.ascii.isAlphanumeric(c) or glyph.substitute_glyph != 0 or
            glyph.layout_advance_64 == 0 or (i == 0 and glyph.draw_pen_65536 != 0) or
            glyph.draw_pen_65536 < pen or glyph.draw_pen_65536 >= @as(u64, read.advance) * 1024)
            return held;
        pen = glyph.draw_pen_65536;
        advance = try add(advance, glyph.layout_advance_64);
    }
    if (advance != read.advance) return held;
    const line = try checkedRect(basis, used.run);
    const slots = try tape.materialSlots();
    var out: Placed = .{
        .id = undefined,
        .slot = slots,
        .rect = undefined,
        .text_slot = slots[3],
        .label = read.raw,
        // Do not place again inside the already centered foreground
        // box: its real overflowing strut can rise above its content y.
        .run = .{ .x_64 = line.x, .top_64 = line.y, .advance_64 = line.width, .line_height_64 = line.height, .face_id = read.face, .baseline_64 = try add(basis.y, used.baseline), .font_px = run.pixels },
    };
    for (used.rects, &out.id, &out.rect, 0..) |r, *id, *phys, i| {
        id.* = src.id(@fromBackingInt(@intCast(i)));
        phys.* = try checkedRect(basis, r);
    }
    return out;
}

/// May be called by any ordinary Frame owner view once one exists. No
/// mutation: a layout or existing label mismatch is an atomic refusal.
pub fn matchFrame(placed: *const Placed, boxes: anytype, lines: []const layout.Line) !void {
    for (placed.slot, placed.id, placed.rect, 0..) |slot, id, rect, i| {
        if (slot >= boxes.len) return held;
        const item = &boxes[slot];
        if (!attachment.stableSource(item.source_node, item.geometry, id) or item.control or item.disabled or item.hidden_box_paint or
            item.geometry.actionable or item.geometry.visible_text_overflow or item.opacity != 1 or
            !std.meta.eql(try attachment.usedRect(item.geometry), rect)) return held;
        if (i != 0) {
            const prior = &boxes[placed.slot[i - 1]];
            if (prior.paint_order > item.paint_order or
                (prior.paint_order == item.paint_order and placed.slot[i - 1] >= slot))
                return held;
        }
        if (slot == placed.text_slot) {
            if (item.geometry.line_count != 1 or item.geometry.first_line >= lines.len) return held;
            const l = lines[item.geometry.first_line];
            if (l.node_id != id or l.byte_start != 0 or l.byte_end != placed.label.len or
                l.font == null or !std.meta.eql(l.font.?, placed.run)) return held;
        } else if (item.geometry.line_count != 0) return held;
    }
}

const FixtureItem = struct {
    geometry: layout.Box,
    source_node: u32,
    paint_order: i64,
    control: bool = false,
    disabled: bool = false,
    hidden_box_paint: bool = false,
    opacity: f64 = 1,
};

fn fixtureBox(source_id: u32, r: attachment.Rect64, line_count: usize) layout.Box {
    const h: layout.HorizontalGeometry = .{ .x_px64 = r.x, .width_px64 = r.width, .content_px64 = r.width };
    const v: layout.VerticalGeometry = .{ .y_64 = r.y, .height_64 = r.height };
    return .{ .id = source_id, .rect = h.project(v), .visible = null, .first_line = 0, .line_count = line_count, .actionable = false, .horizontal = h, .precise = v.optional() };
}

test "authored explicit overlap keeps the parent's fractional native origin and independent overflowing glyph strut" {
    const a = std.testing.allocator;
    const doc = try dom.parse(a, "<section><div><div><div><div></div></div><div>12</div></div></div></section>", .{});
    defer doc.deinit(a);
    const src: native.Source = .{ .parent = 2, .outer = 3, .carrier = 4, .stripe = 5, .foreground = 6, .text = 7, .generation = 70 };
    const t: layout.grid.Track = .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = layout.grid.scale } };
    const origin: layout.grid.AuthoredLines = .{ .column_start = .{ .positive = 1 }, .row_start = .{ .positive = 1 } };
    const used = try native.measure(&.{
        .source = src,
        .offer = .{ .width = 2252, .height = 6400 },
        .outer = .{ .width = 1792, .height = 1792 },
        .border = unit,
        .rows = t,
        .columns = t,
        .placement = .{ origin, origin },
        .stripe = .{ .width = 1280, .height = 1792 },
        .advance = 896,
        .strut = 1792,
        .above = 1088,
    });
    var tape: source.NormalTape = .{ .source = src, .parent_slot = 1 };
    const parent = [4]u32{ 2, 3, 4, 3 };
    for (parent, 0..) |p, i| try tape.observeBox(70, @intCast(3 + i), p, 2 + i, 6);
    try tape.observeText(70, 7, 6);
    const anchor: attachment.Anchor = .{ .owner = 1, .parent = 0, .used = .{ .x = 1131, .y = 2191, .width = 7200, .height = 7000 } };
    const wrapper = fixtureBox(2, .{ .x = 1144, .y = 2210, .width = 2252, .height = 6400 }, 0);
    const glyphs = [_]font.PositionedAsciiGlyph{
        .{ .draw_pen_65536 = 0, .layout_advance_64 = 448 },
        .{ .draw_pen_65536 = 448 * 1024, .layout_advance_64 = 448 },
    };
    const measure: MeasuredRun = .{
        .text = .{ .owner = 6, .text = 7, .face = 24, .generation = 70, .raw = doc.nodes[6].value, .advance = 896, .above = 1088, .strut = 1792 },
        .pixels = 14,
        .glyphs = &glyphs,
    };
    const pos = try place(doc, anchor, 1, wrapper, tape, &used, measure);
    try std.testing.expectEqual(@as(u32, 1592), pos.run.x_64);
    try std.testing.expectEqual(@as(u32, 2210), pos.run.top_64);
    try std.testing.expectEqual(@as(u32, 2274), pos.rect[3].y);
    var boxes: [6]FixtureItem = undefined;
    for (pos.id, pos.rect, pos.slot, 0..) |id, r, slot, i|
        boxes[slot] = .{ .source_node = id, .geometry = fixtureBox(id, r, @intFromBool(i == 3)), .paint_order = 8 };
    const line: layout.Line = .{ .node_id = 6, .byte_start = 0, .byte_end = 2, .rect = boxes[5].geometry.rect, .font = pos.run };
    try matchFrame(&pos, &boxes, &.{line});
    boxes[4].paint_order = 9;
    try std.testing.expectError(held, matchFrame(&pos, &boxes, &.{line}));
    boxes[4].paint_order = 8;
    var changed = line;
    changed.font.?.top_64 += 1;
    try std.testing.expectError(held, matchFrame(&pos, &boxes, &.{changed}));
}
