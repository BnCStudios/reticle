//! Publish retained signed source ink for a complete, proven passive scale
//! subtree. This bounded first owner profile uses existing CSS stacking
//! contexts, no shadow/fixed descendants, and only untransformed source
//! border geometry. Ordinary layout and clipping remain separate.
const std = @import("std");
const c = @import("cascade");
const html = @import("dom");
const layout = @import("layout");
const paint = c.ScalePaint;

fn enabled(style: c.Style) bool {
    return if (style.scale) |value| value == .ratios else false;
}
fn under(doc: html.Document, id: u32, ancestor: u32) bool {
    if (id == 0 or id > doc.nodes.len) return false;
    var node: ?u16 = std.math.cast(u16, id - 1) orelse return false;
    while (node) |index| : (node = doc.nodes[index].parent) if (@as(u32, index) + 1 == ancestor) return true;
    return false;
}
fn ordinaryClip(s: c.Style) bool {
    return (s.overflow_x orelse .visible) == .visible and (s.overflow_y orelse .visible) == .visible and
        (s.visibility orelse .visible) == .visible and (s.content_visibility orelse .visible) == .visible and
        (s.clip orelse .auto) == .auto and (s.clip_path == null or s.clip_path.? == .none) and
        (s.contain == null or !s.contain.?.active()) and
        (s.filter == null or s.filter.? == .none) and (s.backdrop_filter == null or s.backdrop_filter.? == .none) and
        (s.mix_blend_mode orelse .normal) == .normal;
}
fn noOtherTransform(s: c.Style) bool {
    return (s.translate == null or !s.translate.?.enabled) and (s.transform == null or !s.transform.?.enabled);
}
fn signedBox(box: layout.Box) paint.Rect {
    const unit = @as(f64, layout.subpixels_per_px);
    return .{
        .left = if (box.horizontal) |x| @as(f64, @floatFromInt(x.x_px64)) / unit else @floatFromInt(box.rect.x),
        .top = if (box.precise) |y| @as(f64, @floatFromInt(y.y_64)) / unit else @floatFromInt(box.rect.y),
        .width = if (box.horizontal) |x| @as(f64, @floatFromInt(x.width_px64)) / unit else @floatFromInt(box.rect.width),
        .height = if (box.precise) |y| @as(f64, @floatFromInt(y.height_64)) / unit else @floatFromInt(box.rect.height),
    };
}
const Seed = struct { slot: u16, source: u32, first: u16 = 0, last: u16 = 0, next_ordinal: u16 = 0 };

pub fn publish(doc: html.Document, states: anytype, plans: anytype, placements: anytype, frame: anytype, options: layout.Options, fixed_stock: bool) !void {
    const fault = error.UnprovedScaleSourcePaint;
    if (frame.result.boxes_written < plans.len or placements.len != plans.len or states.len != doc.nodes.len)
        return fault;
    var seeds: [paint.max_groups]Seed = undefined;
    var n: usize = 0;
    for (plans, 0..) |item, slot| {
        const s = item.style;
        if (!enabled(s)) continue;
        // Require actual preexisting transformed stacking context, not a
        // guessed layer manufactured by an explicit identity CSS scale.
        if (!fixed_stock or n == seeds.len or item.generated or item.anonymous_body or item.id == 0 or
            s.pointer_events != .none or s.z_index == null or s.z_index.? != .level or
            (placements[slot].position != .relative and placements[slot].position != .absolute) or
            !ordinaryClip(s) or !noOtherTransform(s))
            return fault;
        const box = frame.boxes[slot];
        if (box.source_node != item.id or box.geometry.id != item.id or box.geometry.actionable)
            return fault;
        for (seeds[0..n]) |old| if (old.source == item.id) return fault;
        // The narrow initial source proof only permits ordinary ancestor
        // clip topology. Rounded/axis clips require the independent
        // source_affine_clip owner output, never inferred from an AABB.
        var parent = doc.nodes[item.id - 1].parent;
        while (parent) |up| : (parent = doc.nodes[up].parent) {
            const parent_style = states[up].computed.style;
            if (!ordinaryClip(parent_style) or !noOtherTransform(parent_style) or
                (parent_style.opacity orelse 1) != 1)
                return fault;
        }
        seeds[n] = .{ .slot = @intCast(slot), .source = item.id };
        n += 1;
    }
    // Fully owned alternate layout paths cannot discard a computed
    // visible scale merely because no ordinary frame plan represented it.
    for (doc.nodes, 0..) |node, i| {
        if (node.kind != .element or states[i].hidden or !enabled(states[i].computed.style)) continue;
        for (seeds[0..n]) |seed| {
            if (seed.source == i + 1) break;
        } else return fault;
    }
    if (n == 0) return;

    var rank_storage: [layout.max_blocks]usize = undefined;
    const ranked = rank_storage[0..frame.result.boxes_written];
    for (ranked, 0..) |*entry, index| entry.* = index;
    for (ranked, 0..) |slot, rank| {
        var at = rank;
        while (at > 0 and frame.boxes[ranked[at - 1]].paint_order > frame.boxes[slot].paint_order) : (at -= 1)
            ranked[at] = ranked[at - 1];
        ranked[at] = slot;
    }

    // No group changes the preexisting relative sibling placement. When
    // signed group descendants straddle unrelated used paint ranks the
    // stack cannot be repaired by moving them into a convenient interval.
    for (ranked, 0..) |slot, rank| {
        const box = frame.boxes[slot];
        for (seeds[0..n]) |*g| {
            if (!under(doc, box.source_node, g.source)) continue;
            if (slot >= plans.len or (g.next_ordinal == 0 and slot != g.slot) or
                (g.next_ordinal != 0 and rank != g.last))
                return fault;
            if (g.next_ordinal == 0) g.first = @intCast(rank);
            g.next_ordinal += 1;
            g.last = @intCast(rank + 1);
        }
    }
    std.mem.sort(Seed, seeds[0..n], {}, struct {
        fn earlier(_: void, a: Seed, b: Seed) bool {
            return a.first < b.first;
        }
    }.earlier);
    var result: paint.Store = .{};
    var rosters: [layout.max_blocks]paint.Owner = undefined;
    var member_claims: [layout.max_blocks]?u8 = @splat(null);
    for (seeds[0..n], 0..) |g, i| {
        if (g.next_ordinal == 0) return fault;
        const box = frame.boxes[g.slot];
        const r = signedBox(box.geometry);
        const style = plans[g.slot].style;
        const affine = try c.IndependentScale.Scale.fromFactors(style.scale.?).bindTranslations(
            .{ .x = r.left, .y = r.top, .width = r.width, .height = r.height },
            style.transform_origin,
            .{ .x = 0, .y = 0 },
            .{ .x = 0, .y = 0 },
        );
        result.groups[i] = .{
            .owner = .{ .box_slot = g.slot, .source_node = box.source_node, .geometry_id = box.geometry.id },
            .start_rank = g.first,
            .end_rank = g.last,
            .scroll_y = options.scroll_y,
            .matrix = try paint.Matrix.fromLocalToDocument(affine.x, affine.y, affine.tx, affine.ty, r.left, r.top, @floatFromInt(options.scroll_y)),
            .opacity = if (box.opacity == 1) null else box.opacity,
            .passive_action_scope = true,
        };
        result.group_count += 1;
    }
    for (frame.boxes[0..ranked.len], 0..) |box, slot| {
        const owner: paint.Owner = .{ .box_slot = @intCast(slot), .source_node = box.source_node, .geometry_id = box.geometry.id };
        rosters[slot] = owner;
        var deepest: ?u8 = null;
        for (seeds[0..n], 0..) |g, i| if (under(doc, box.source_node, g.source)) {
            deepest = @intCast(i);
        };
        const scope = deepest orelse continue;
        if (slot >= plans.len or result.ink_count == paint.max_members or box.geometry.actionable or
            box.geometry.line_count != 0 or box.geometry.continuations != null or box.control or
            plans[slot].style.pointer_events != .none or placements[slot].position == .fixed)
            return fault;
        const style = plans[slot].style;
        const graphic = frame.svg_graphics[slot];
        if (!noOtherTransform(style)) return fault;
        if (!ordinaryClip(style)) {
            // An SVG viewport itself can overflow:hidden. Its own viewBox
            // clip is already part of the retained SVG source writer.
            var neutral = style;
            neutral.overflow_x = null;
            neutral.overflow_y = null;
            if (graphic == null or (style.overflow_x orelse .visible) != .hidden or
                (style.overflow_y orelse .visible) != .hidden or !ordinaryClip(neutral)) return fault;
        }
        const record: paint.OwnedInk = .{
            .owner = owner,
            .innermost_group = scope,
            .ink = .{
                .source_rect = signedBox(box.geometry),
                .solid = if (box.background_color) |v| .{ v.r, v.g, v.b, v.a } else null,
                .vector = if (graphic != null)
                    (if (style.overflow_x == .visible and style.overflow_y == .visible) .visible else .hidden)
                else
                    null,
            },
        };
        _ = try paint.validateInk(record.ink, options.scroll_y);
        result.inks[result.ink_count] = record;
        result.ink_count += 1;
        member_claims[slot] = scope;
    }
    try paint.validateMembership(result.groups[0..result.group_count], ranked, .{
        .owners = rosters[0..ranked.len],
        .innermost = member_claims[0..ranked.len],
    }, options.scroll_y);
    frame.scale_paint = result;
}
