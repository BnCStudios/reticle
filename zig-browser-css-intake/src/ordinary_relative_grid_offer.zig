//! Source-owned normal-flow offer from an ordinary relative block.
//! Proves its geometry witness independently of grid's own track sizing.
//! The current position/containing-block identity is not flattened.
//! No Frame slots, synthetic dimensions, paint, or Plan admission.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");
const hold = error.UnprovedRelativeGridOffer;

pub const Claim = struct {
    grid_source: u32,
    ordinary_parent_source: u32,
    preserved_positioning_source: u32,
    column_count: u8,
    authored_auto_lead: bool,
    equal_zero_minimum_flex_tail: u32,
};
const Eligibility = struct {
    parent_source: u32,
    child_source: u32,
    parent_is_continuous_ordinary_owner: bool,
    child_in_independent_flow: bool,
    owned_generation_clear: bool,
};

fn plain(w: *const css.Style) bool {
    const c = w.contain orelse css.Containment{};
    return (w.opacity orelse 1) == 1 and (w.direction orelse .ltr) == .ltr and
        (w.visibility orelse .visible) == .visible and (w.content_visibility orelse .visible) == .visible and
        (w.overflow_x orelse .visible) == .visible and (w.overflow_y orelse .visible) == .visible and
        (w.float orelse .none) == .none and (w.clear orelse .none) == .none and w.isolation != .isolate and
        w.clip == null and w.clip_path == null and w.transform == null and w.translate == null and
        (w.filter orelse .none) == .none and w.backdrop_filter == null and w.box_shadow == null and
        w.aspect_ratio == null and !w.hasColumns() and w.container_type == null and
        !c.size and !c.inline_size and !c.style and !c.layout and !c.paint and
        !w.hasCornerPaint() and w.outline_style == null and
        (w.z_index == null or w.z_index.? == .auto);
}
fn automatic(w: *const css.Style) bool {
    for ([_]?css.Offset{ w.left, w.right, w.top, w.bottom, w.inset_inline_start, w.inset_inline_end, w.inset_block_start, w.inset_block_end }) |offset|
        if (offset != null and offset.? != .auto) return false;
    return true;
}
fn tag(n: dom.Node) bool {
    if (n.kind != .element) return false;
    for ([_][]const u8{ "article", "aside", "div", "footer", "header", "main", "nav", "section" }) |name|
        if (dom.eq(n.value, name)) return true;
    return false;
}

/// The holder owns the relative containing block; the child participating
/// in its ordinary flow remains static in both claim and live continuation.
pub fn usesStaticChildPosition(child: *const css.Style) bool {
    return (child.position orelse .static) == .static;
}

pub fn claim(doc: dom.Document, x: Eligibility, child: *const css.Style, parent: *const css.Style) !Claim {
    if (x.parent_source == 0 or x.child_source <= x.parent_source or x.child_source > doc.nodes.len or
        !x.parent_is_continuous_ordinary_owner or !x.child_in_independent_flow or !x.owned_generation_clear)
        return hold;
    const owner = doc.nodes[x.parent_source - 1];
    const inner = doc.nodes[x.child_source - 1];
    if (!tag(owner) or !tag(inner) or inner.parent != @as(?u16, @intCast(x.parent_source - 1))) return hold;
    if (parent.position != .relative or (parent.display orelse .block) != .block or
        !automatic(parent) or !plain(parent) or parent.grid_template_columns != null or
        parent.width != null or parent.min_width != null or parent.max_width != null or
        parent.height != null or parent.min_height != null or parent.max_height != null) return hold;
    if (!usesStaticChildPosition(child) or child.display != .grid or !automatic(child) or
        !plain(child) or child.width != null or child.min_width != null or child.max_width != null or
        child.height != null or child.min_height != null or child.max_height != null or
        child.grid_template_rows != null or child.grid_auto_columns != null or child.grid_template_areas != null or
        (child.grid_auto_flow orelse .row) != .row or (child.justify_content orelse .normal) != .normal) return hold;
    const columns = child.grid_template_columns orelse return hold;
    const count = columns.expandedLen();
    if (columns.subgrid or columns.auto_repeat != null or columns.named_len != 0 or count < 2 or
        count > std.math.maxInt(u8)) return hold;
    const lead = columns.trackAt(0);
    if (!lead.auto_track or lead.minimum != 0 or lead.flex != null or lead.maximum != null or lead.min_content_track) return hold;
    const tail = columns.trackAt(1);
    const fr = tail.flex orelse return hold;
    if (fr == 0 or tail.unit != .px64 or tail.minimum != 0 or tail.minimum_is_auto or
        tail.auto_track or tail.min_content_track or tail.maximum != null) return hold;
    for (2..count) |i| if (!std.meta.eql(tail, columns.trackAt(i))) return hold;
    return .{ .grid_source = x.child_source, .ordinary_parent_source = x.parent_source, .preserved_positioning_source = x.parent_source, .column_count = @intCast(count), .authored_auto_lead = true, .equal_zero_minimum_flex_tail = fr };
}

test "zero-offset relative parent lends inline flow without surrendering positioned ownership" {
    const doc = try dom.parse(std.testing.allocator, "<main><section><div></div></section></main>", .{});
    defer doc.deinit(std.testing.allocator);
    const context: Eligibility = .{ .parent_source = 2, .child_source = 3, .parent_is_continuous_ordinary_owner = true, .child_in_independent_flow = true, .owned_generation_clear = true };
    const child: css.Style = .{ .display = .grid, .grid_template_columns = try css.Grid.List.parse("auto repeat(5,minmax(0,1fr))") };
    const parent: css.Style = .{ .display = .block, .position = .relative, .margin_bottom = .{ .px = 64 } };
    const good = try claim(doc, context, &child, &parent);
    try std.testing.expectEqual(@as(u32, 2), good.preserved_positioning_source);
    try std.testing.expectEqual(@as(u8, 6), good.column_count);
    var changed = parent;
    changed.top = .{ .px = 1 };
    try std.testing.expectError(hold, claim(doc, context, &child, &changed));
    changed = parent;
    changed.overflow_x = .hidden;
    try std.testing.expectError(hold, claim(doc, context, &child, &changed));
    changed = parent;
    changed.z_index = .{ .level = 10 };
    try std.testing.expectError(hold, claim(doc, context, &child, &changed));
    changed = child;
    changed.position = .relative;
    try std.testing.expect(!usesStaticChildPosition(&changed));
    try std.testing.expectError(hold, claim(doc, context, &changed, &parent));
    changed.position = .static;
    try std.testing.expect(usesStaticChildPosition(&changed));
    try std.testing.expectEqualDeep(good, try claim(doc, context, &changed, &parent));
    changed.grid_template_columns = try css.Grid.List.parse("auto 2fr 1fr");
    try std.testing.expectError(hold, claim(doc, context, &changed, &parent));
    var forged = context;
    forged.parent_source = 1;
    try std.testing.expectError(hold, claim(doc, forged, &child, &parent));
}
