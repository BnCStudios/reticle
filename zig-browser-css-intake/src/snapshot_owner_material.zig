//! Same-frame source proof for initial PRE clipping and enabled native
//! Copy action material. No pixel, focus traversal, or script authority.
const std = @import("std");
const layout = @import("layout");
const cascade = @import("cascade");
const lease = @import("document_owner_lease.zig");
const attach = @import("source_attachment.zig");
const initial = @import("pre_initial_aperture.zig");
const aperture = @import("owned_steps_final_aperture.zig");
const H = std.crypto.hash.sha2.Sha256;
pub const held = error.UnprovedFinalStepsMaterial;
const Rect = attach.Rect64;
const panels = 6;

const Panel = struct {
    port: usize,
    button: usize,
    icon: usize,
    visible_hit: ?Rect,
    visible_rows: usize = 0,
};

pub const Witness = struct {
    generation: u64,
    root: usize,
    owners: usize,
    roster: [panels]Panel,
    digest: [32]u8 = undefined,

    pub fn observed(set: *const aperture.Set, parts: anytype, doc: anytype, keys: lease.View) !Witness {
        if (parts.count != panels * 3 or parts.order.len != doc.boxes.len or keys.keys.len != doc.boxes.len or
            keys.keys.ptr != parts.lease_keys.ptr or keys.generation != parts.generation)
            return held;
        var proof: Witness = .{ .generation = keys.generation, .root = parts.root_slot, .owners = keys.keys.len, .roster = undefined };
        for (set.actions, parts.copy_slots, &proof.roster) |action, expected, *record| {
            if (action.slot != expected.button or expected.pre >= doc.boxes.len or
                action.slot >= doc.boxes.len or action.icon_slot >= doc.boxes.len)
                return held;
            record.* = .{ .port = expected.pre, .button = action.slot, .icon = action.icon_slot, .visible_hit = action.viewport_hit };
        }
        for (set.clips[0..set.used_clips]) |clip| {
            if (clip.row >= doc.boxes.len) return held;
            const owner = proof.forPort(clip.port) orelse return held;
            if (clip.ink.* != .blank and doc.boxes[clip.row].geometry.visible != null) proof.roster[owner].visible_rows += 1;
        }
        return proof;
    }

    fn forPort(self: *const Witness, slot: usize) ?usize {
        for (self.roster, 0..) |p, i| if (p.port == slot) return i;
        return null;
    }

    fn forIcon(self: *const Witness, slot: usize) ?usize {
        for (self.roster, 0..) |p, i| if (p.icon == slot) return i;
        return null;
    }

    pub fn seal(self: *Witness, page: anytype, view: anytype, keys: lease.View, options: layout.Options) !void {
        self.digest = try self.current(page, view, keys, options);
    }

    pub fn verify(self: *const Witness, page: anytype, view: anytype, keys: lease.View, options: layout.Options) !void {
        const now = try self.current(page, view, keys, options);
        if (!std.mem.eql(u8, &self.digest, &now)) return held;
    }

    noinline fn current(self: *const Witness, page: anytype, view: anytype, keys: lease.View, options: layout.Options) ![32]u8 {
        if (options.scroll_y != 0 or self.generation != keys.generation or self.owners != keys.keys.len or view.boxes.len != self.owners)
            return held;
        const root = try exact(view, keys, self.root);
        var h = H.init(.{});
        h.update("native-final-steps-material-1");
        words(&h, &.{ self.generation, self.owners, self.root, root.source_node, options.width, options.height });
        var row_counts: [panels]usize = @splat(0);
        for (self.roster) |p| {
            const port = try exact(view, keys, p.port);
            const button = try exact(view, keys, p.button);
            const icon = try exact(view, keys, p.icon);
            if (p.port == p.button or p.port == p.icon or p.button == p.icon or
                !button.control or button.disabled or port.disabled or icon.control or icon.geometry.actionable or
                !preceding(port.paint_order, p.port, button.paint_order, p.button) or
                !preceding(button.paint_order, p.button, icon.paint_order, p.icon))
                return held;
            const actual_button = try attach.usedRect(button.geometry);
            const actual_hit = initial.intersection(try initial.screen(options), actual_button);
            if (!std.meta.eql(p.visible_hit, actual_hit) or button.geometry.actionable != (actual_hit != null))
                return held;
            words(&h, &.{ p.port, port.source_node, p.button, button.source_node, p.icon, icon.source_node, p.visible_rows });
            rectangle(&h, try attach.usedRect(port.geometry));
            rectangle(&h, actual_button);
            rectangle(&h, try attach.usedRect(icon.geometry));
            if (actual_hit) |hit| {
                const action_name = page.actionName(p.button, "");
                if (action_name.len == 0) return held;
                const inside = try initial.interiorHit(hit, options);
                if (page.hit(inside.x, inside.y) != button.geometry.id) return held;
                words(&h, &.{ 1, inside.x, inside.y, action_name.len });
                rectangle(&h, hit);
                h.update(action_name);
            } else words(&h, &.{0});
        }
        for (view.boxes, 0..) |*b, i| if (b.line_scroll_clip) |clip| {
            const m = self.forPort(clip.port_slot) orelse continue;
            const row = try exact(view, keys, i);
            const port = try exact(view, keys, clip.port_slot);
            const port_used = try attach.usedRect(port.geometry);
            if (row.control or row.geometry.actionable or row.geometry.visible == null or
                row.geometry.line_count != 1 or !preceding(port.paint_order, clip.port_slot, row.paint_order, i))
                return held;
            const clipped: Rect = .{ .x = clip.viewport.x, .y = clip.viewport.y, .width = clip.viewport.w, .height = clip.viewport.h };
            if (!std.meta.eql(port_used, clipped)) return held;
            const native = (try view.lineRange(i))[0];
            const text = page.label(row.geometry.id) orelse return held;
            const font = native.font orelse return held;
            if (native.byte_start > native.byte_end or native.byte_end > text.len or font.face_id == 0) return held;
            words(&h, &.{ i, clip.port_slot, row.source_node, @bitCast(row.paint_order), native.byte_start, native.byte_end, font.face_id, @bitCast(font.font_px), @bitCast(font.baseline_64), font.x_64, font.top_64, font.line_height_64, font.advance_64 });
            rectangle(&h, clipped);
            h.update(text[native.byte_start..native.byte_end]);
            row_counts[m] += 1;
        };
        for (row_counts, self.roster) |count, p| if (count != p.visible_rows) return held;
        const bands = &page.retained_wide_pre_bands;
        if (bands.count > bands.items.len) return held;
        words(&h, &.{bands.count});
        for (bands.items[0..bands.count]) |entry| {
            _ = self.forPort(entry.port_slot) orelse return held;
            const row = try exact(view, keys, entry.slot);
            const port = try exact(view, keys, entry.port_slot);
            if (row.source_node != entry.node or port.source_node != entry.port_node or row.paint_order != entry.rank or
                row.line_scroll_clip == null or row.line_scroll_clip.?.port_slot != entry.port_slot) return held;
            words(&h, &.{ entry.slot, entry.node, entry.port_slot, entry.port_node, @bitCast(entry.rank), entry.edge_width_px });
            wide(&h, entry.background);
            wide(&h, entry.rail);
        }
        const strokes = &page.retained_wide_strokes;
        if (strokes.count > strokes.data.len) return held;
        words(&h, &.{strokes.count});
        for (strokes.data[0..strokes.count]) |entry| {
            _ = self.forIcon(entry.slot) orelse return held;
            const icon = try exact(view, keys, entry.slot);
            if (icon.source_node != entry.node or icon.geometry.id != entry.box_id or icon.paint_order != entry.actual_rank) return held;
            words(&h, &.{ entry.slot, entry.node, entry.box_id, @bitCast(entry.actual_rank), @intFromBool(entry.visible_initial_ink) });
            rectangle(&h, entry.rect);
            wide(&h, entry.ink);
        }
        return h.finalResult();
    }
};

fn exact(view: anytype, keys: lease.View, slot: usize) !@TypeOf(&view.boxes[0]) {
    if (slot >= view.boxes.len) return held;
    const key = try keys.at(slot);
    const box = &view.boxes[slot];
    if (key.generation != keys.generation or key.slot != slot or key.identity.role != .authored or
        key.identity.source != box.source_node or key.identity.geometry != box.geometry.id)
        return held;
    return box;
}

fn preceding(a: i64, i: usize, b: i64, j: usize) bool {
    return a < b or (a == b and i < j);
}
fn words(h: *H, values: []const u64) void {
    for (values) |v| {
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &buf, v, .little);
        h.update(&buf);
    }
}
fn rectangle(h: *H, r: Rect) void {
    words(h, &.{ r.x, r.y, r.width, r.height });
}
fn wide(h: *H, v: cascade.ColorCSSOM.WideInk) void {
    words(h, &.{ @backingInt(v.space), @bitCast(v.components[0]), @bitCast(v.components[1]), @bitCast(v.components[2]), @bitCast(v.alpha) });
}
