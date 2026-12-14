//! Bridges a passive corner to its already measured direct Grid item.
//! Never claims a shell, descendant clip, scroll authority, or copy action.
const std = @import("std");
const dom = @import("dom");
const layout = @import("layout");
const flow = @import("source_owned_grid_flow.zig");
const corner = @import("ordinary_flow_corner.zig");

const hold = error.UnsupportedCornerPaintScope;
const unit = layout.subpixels_per_px;

pub const Claim = struct {
    source: u32,
    parent: u32,
    width_64: u32,
    height_64: u32,

    pub fn locate(doc: dom.Document, proof: *const flow.Proof, source: u32, parent: u32, grid: u32) ?Claim {
        if (grid == 0 or grid != @as(u32, proof.owner) + 1 or
            source <= parent or parent <= grid or source > doc.nodes.len or source - 1 > std.math.maxInt(u16) or
            doc.nodes[source - 1].kind != .element or doc.nodes[parent - 1].kind != .element or
            !dom.eq(doc.nodes[source - 1].value, "div") or !dom.eq(doc.nodes[parent - 1].value, "div"))
            return null;
        const direct = doc.nodes[source - 1].parent orelse return null;
        if (@as(u32, direct) + 1 != parent or doc.nodes[direct].parent != proof.owner)
            return null;
        const natural = if (proof.natural) |*outcome| switch (outcome.*) {
            .held => return null,
            .measured => |*result| result,
        } else return null;
        if (proof.count == 0 or proof.count % 3 != 0 or proof.count > proof.members.len or
            proof.count > natural.members.len or proof.count / 3 > natural.panels.len)
            return null;

        var result: ?Claim = null;
        for (proof.members[0..proof.count], natural.members[0..proof.count], 0..) |offer, used, member| {
            if (offer.source_id != parent) continue;
            if (result != null or member % 3 != 2 or used.source_id != parent or offer.used_width == 0 or
                used.used.width != offer.used_width or used.used.x != offer.used_x or used.used.height == 0)
                return null;
            const panel = &natural.panels[member / 3];
            const original = panel.material orelse return null;
            const scroll = original.scroll orelse return null;
            const copy = original.absolute_control orelse return null;
            if (panel.source != direct or original.source != direct or original.shell >= doc.nodes.len or
                doc.nodes[original.shell].parent != @as(u16, @intCast(source - 1)) or
                original.shell <= source - 1 or panel.pre != original.pre or panel.copy != copy or
                copy <= original.shell or copy >= doc.nodes.len or doc.nodes[copy].parent != original.header or
                original.inline_size != offer.used_width or original.block_size == 0 or
                panel.block != original.block_size or panel.block > used.used.height or
                panel.lines == 0 or panel.lines != original.count or original.count > original.rows.len or
                panel.scroll_width != scroll.scroll_inline or
                !std.meta.eql(panel.clip, [4]u32{ scroll.scrollport.x, scroll.scrollport.y, scroll.scrollport.w, scroll.scrollport.h }))
                return null;
            result = .{ .source = source, .parent = parent, .width_64 = offer.used_width, .height_64 = original.block_size };
        }
        return result;
    }

    pub fn bindGeometry(self: Claim, actual: corner.Basis, parent_box: layout.Box) error{UnsupportedCornerPaintScope}!void {
        if (actual.source != self.source or parent_box.id != self.parent or parent_box.actionable or
            parent_box.continuations != null or parent_box.column_bands != null or parent_box.column_decoration != null or
            actual.width64 != self.width_64 or actual.height64 != self.height_64 or
            parent_box.rect.x > std.math.maxInt(u32) / unit or parent_box.rect.y > std.math.maxInt(u32) / unit or
            parent_box.rect.width > std.math.maxInt(u32) / unit or parent_box.rect.height > std.math.maxInt(u32) / unit)
            return hold;
        const v = parent_box.precise orelse layout.VerticalGeometry.fromRect(parent_box.rect);
        const h = parent_box.horizontal orelse layout.HorizontalGeometry{
            .x_px64 = parent_box.rect.x * unit,
            .width_px64 = parent_box.rect.width * unit,
            .content_px64 = parent_box.rect.width * unit,
        };
        if (!std.meta.eql(h.project(v), parent_box.rect) or
            h.x_px64 != actual.x64 or v.y_64 != actual.y64 or
            h.width_px64 != self.width_64 or h.content_px64 != self.width_64 or v.height_64 < self.height_64)
            return hold;
    }
};

test "assigned corner preserves a fractional native origin and refuses stale dimensions or owner" {
    const h: layout.HorizontalGeometry = .{ .x_px64 = 1350, .width_px64 = 2713, .content_px64 = 2713 };
    const v: layout.VerticalGeometry = .{ .y_64 = 197, .height_64 = 5120 };
    var parent: layout.Box = .{ .id = 3, .rect = h.project(v), .visible = h.project(v), .precise = v, .horizontal = h, .actionable = false, .first_line = 0, .line_count = 0 };
    const held: Claim = .{ .source = 4, .parent = 3, .width_64 = 2713, .height_64 = 4096 };
    var child: corner.Basis = .{ .source = 4, .x64 = 1350, .y64 = 197, .width64 = 2713, .height64 = 4096 };
    try held.bindGeometry(child, parent);
    child.x64 += 1;
    try std.testing.expectError(hold, held.bindGeometry(child, parent));
    child.x64 -= 1;
    child.height64 += 1;
    try std.testing.expectError(hold, held.bindGeometry(child, parent));
    child.height64 -= 1;
    parent.actionable = true;
    try std.testing.expectError(hold, held.bindGeometry(child, parent));
}

test "assigned corner accepts only the decorated source with the live direct code-member offer" {
    const doc = try dom.parse(std.testing.allocator,
        "<div><div></div><div></div><div><div><div><div><button></button></div><pre></pre></div></div></div></div>", .{});
    defer doc.deinit(std.testing.allocator);
    var panel: @import("owned_steps_code.zig").Result = .{
        .source = 3,
        .inline_size = 2713,
        .header = 6,
        .absolute_control = 7,
        .pre = 8,
        .code = 8,
        .shell = 5,
        .header_block = 800,
        .block_size = 4096,
        .count = 1,
        .scroll = .{
            .natural_block = 4096,
            .scrollport = .{ .x = 2, .y = 3, .w = 2709, .h = 4000 },
            .code = .{ .x = 2, .y = 3, .w = 2709, .h = 4000 },
            .scroll_inline = 2800,
        },
    };
    var proof: flow.Proof = .{
        .owner = 0,
        .parent = undefined,
        .x = 0,
        .width = 4800,
        .leading = 40,
        .count = 3,
        .members = undefined,
        .natural = .{ .measured = .{ .block = 5120, .members = undefined, .prose = undefined, .panels = undefined } },
    };
    for (0..3) |n| {
        const id: u32 = @intCast(if (n < 2) n + 2 else 4);
        proof.members[n] = .{ .source_id = id, .area_x = 100, .area_width = 2713, .used_x = 100, .used_width = 2713 };
        const used: @import("step_triplet_grid.zig").Rect = .{ .x = 100, .y = 11, .width = 2713, .height = 5120 };
        proof.natural.?.measured.members[n] = .{ .source_id = id, .area = used, .used = used };
    }
    proof.natural.?.measured.panels[0] = .{ .source = 3, .pre = 8, .copy = 7, .scroll_width = 2800, .clip = .{ 2, 3, 2709, 4000 }, .block = 4096, .lines = 1, .material = &panel };
    const wanted: Claim = .{ .source = 5, .parent = 4, .width_64 = 2713, .height_64 = 4096 };
    try std.testing.expectEqualDeep(@as(?Claim, wanted), Claim.locate(doc, &proof, 5, 4, 1));
    try std.testing.expect(Claim.locate(doc, &proof, 6, 4, 1) == null);
    try std.testing.expect(Claim.locate(doc, &proof, 5, 3, 1) == null);
    try std.testing.expect(Claim.locate(doc, &proof, 5, 4, 2) == null);
    panel.inline_size -= 1;
    try std.testing.expect(Claim.locate(doc, &proof, 5, 4, 1) == null);
}
