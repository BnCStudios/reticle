//! Join full actual normal-layout owners to the original measured PRE
//! and enabled Copy material. A local Steps result never supplies page Y,
//! visible paint order, interaction identity or a completed first frame.
const std = @import("std");
const layout = @import("layout");
const geometry = @import("source_attachment.zig");
const flow = @import("source_owned_grid_flow.zig");
const old = @import("step_code_track.zig");
const hold = error.UnprovedStepsAperture;
const Rect = geometry.Rect64;

fn add(a: u32, b: u32) !u32 {
    return std.math.add(u32, a, b) catch hold;
}

fn whole(origin: Rect, row: old.Rect) !Rect {
    return .{ .x = try add(origin.x, row.x), .y = try add(origin.y, row.y), .width = row.w, .height = row.h };
}

fn inside(a: Rect, b: Rect) bool {
    return b.x >= a.x and b.y >= a.y and b.width > 0 and b.height > 0 and
        @as(u64, b.x) + b.width <= @as(u64, a.x) + a.width and
        @as(u64, b.y) + b.height <= @as(u64, a.y) + a.height;
}

fn intersection(a: Rect, b: Rect) ?Rect {
    const x = @max(a.x, b.x);
    const y = @max(a.y, b.y);
    const r = @min(@as(u64, a.x) + a.width, @as(u64, b.x) + b.width);
    const d = @min(@as(u64, a.y) + a.height, @as(u64, b.y) + b.height);
    if (x >= r or y >= d) return null;
    return .{ .x = x, .y = y, .width = @intCast(r - x), .height = @intCast(d - y) };
}

fn locate(boxes: anytype, expected: u32, bounds: Rect) !usize {
    var slot: ?usize = null;
    for (boxes, 0..) |*box, i| {
        if (box.source_node != expected and box.geometry.id != expected) continue;
        if (slot != null or !geometry.stableSource(box.source_node, box.geometry, expected) or
            !std.meta.eql(try geometry.usedRect(box.geometry), bounds) or box.hidden_box_paint)
            return hold;
        slot = i;
    }
    return slot orelse hold;
}

fn before(boxes: anytype, a: usize, b: usize) bool {
    return boxes[a].paint_order < boxes[b].paint_order or
        (boxes[a].paint_order == boxes[b].paint_order and a < b);
}

pub const Clip = struct {
    row: usize,
    port: usize,
    bounds: Rect,
    // The complete winning wide/style payload stays with its measured
    // PRE row in the live transaction. The aperture is only a reference.
    ink: *const @import("owned_code_rows.zig").Ink,
    exact_line_advance_64: u32,
};
pub const Copy = struct {
    slot: usize,
    icon_slot: usize,
    viewport_hit: ?Rect,
    original_ink_bounds: Rect,
    material: @import("owned_steps_copy_material.zig").Source,
};
pub const Set = struct {
    // At most sixteen source-owned emitted lines per original PRE.
    clips: [6 * 16]Clip = undefined,
    used_clips: usize = 0,
    actions: [6]Copy = undefined,
};

/// Coordinates are decided by the native page layout, never the Chromium
/// receipt. Offscreen Copy rows remain real enabled DOM controls, but no
/// viewport hit can be synthesized for them.
pub fn bindInto(anchor: Rect, recovered: *const flow.Proof, boxes: anytype, view: layout.Options, out: *Set) !void {
    if (boxes.len == 0 or boxes.len > 768 or recovered.count != 18) return hold;
    const result = if (recovered.natural) |*maybe| switch (maybe.*) {
        .measured => |*rows| rows,
        .held => return hold,
    } else return hold;
    if (anchor.width != recovered.width or anchor.height != result.block) return hold;
    const screen = Rect{
        .x = 0,
        .y = std.math.mul(u32, view.scroll_y, 64) catch return hold,
        .width = std.math.mul(u32, view.width, 64) catch return hold,
        .height = std.math.mul(u32, view.height, 64) catch return hold,
    };
    out.used_clips = 0;
    for (&result.panels, 0..) |*panel, i| {
        const item = result.members[i * 3 + 2];
        const stored = panel.material orelse return hold;
        const scroll = stored.scroll orelse return hold;
        const button = stored.copy_material orelse return hold;
        if (stored.source != panel.source or item.source_id != @as(u32, panel.source) + 1 or
            stored.pre != panel.pre or button.button != panel.copy or button.disabled or
            stored.header != button.header or stored.inline_size != item.used.width or
            stored.block_size > item.used.height or stored.count != panel.lines or stored.count > stored.rows.len or
            scroll.scroll_inline != panel.scroll_width or scroll.initial_inline_scroll != 0)
            return hold;
        const item_rect = try whole(anchor, .{ .x = item.used.x, .y = item.used.y, .w = item.used.width, .h = item.used.height });
        const item_slot = try locate(boxes, item.source_id, item_rect);
        const shell_rect = Rect{ .x = item_rect.x, .y = item_rect.y, .width = stored.inline_size, .height = stored.block_size };
        const shell_slot = try locate(boxes, @as(u32, stored.shell) + 1, shell_rect);
        const port_rect = try whole(shell_rect, scroll.scrollport);
        const port_slot = try locate(boxes, @as(u32, panel.pre) + 1, port_rect);
        const button_rect = try whole(shell_rect, button.control);
        const button_slot = try locate(boxes, @as(u32, button.button) + 1, button_rect);
        if (!(before(boxes, item_slot, shell_slot) and before(boxes, shell_slot, port_slot) and before(boxes, port_slot, button_slot)) or
            !inside(item_rect, shell_rect) or !inside(shell_rect, port_rect) or !inside(shell_rect, button_rect) or
            !boxes[button_slot].control or boxes[button_slot].disabled)
            return hold;
        const ink_rect = try whole(shell_rect, button.ink);
        if (!inside(button_rect, ink_rect) or boxes[button_slot].geometry.actionable != (intersection(screen, button_rect) != null))
            return hold;
        const ink_slot = try locate(boxes, @as(u32, button.icon) + 1, ink_rect);
        if (!before(boxes, button_slot, ink_slot) or !before(boxes, port_slot, ink_slot)) return hold;
        out.actions[i] = .{ .slot = button_slot, .icon_slot = ink_slot, .viewport_hit = intersection(screen, button_rect), .original_ink_bounds = ink_rect, .material = button };
        for (stored.rows[0..stored.count]) |*row| {
            const place = row.position orelse return hold;
            const row_rect = try whole(shell_rect, place.box);
            const row_slot = try locate(boxes, @as(u32, row.node) + 1, row_rect);
            if (!before(boxes, port_slot, row_slot) or !before(boxes, row_slot, button_slot) or
                boxes[row_slot].control or out.used_clips >= out.clips.len)
                return hold;
            out.clips[out.used_clips] = .{ .row = row_slot, .port = port_slot, .bounds = port_rect, .ink = &row.paint, .exact_line_advance_64 = row.natural_width };
            out.used_clips += 1;
        }
    }
}

pub fn validate(anchor: Rect, recovered: *const flow.Proof, boxes: anytype, view: layout.Options) !void {
    var scratch: Set = undefined;
    try bindInto(anchor, recovered, boxes, view, &scratch);
}

test "final aperture borrows its independently measured PRE payload" {
    const Ink = @import("owned_code_rows.zig").Ink;
    // Guard this ABI seam: a single full styled row once consumed over
    // 6 KiB and was copied for all 96 reserved aperture records.
    try std.testing.expect(@sizeOf(Clip) <= 64);
    try std.testing.expect(@sizeOf(Set) < 8192);
    const raw: Ink = .blank;
    const clip: Clip = .{ .row = 1, .port = 0, .bounds = .{ .x = 0, .y = 0, .width = 64, .height = 64 }, .ink = &raw, .exact_line_advance_64 = 0 };
    try std.testing.expect(clip.ink == &raw and clip.ink.* == .blank);
}
