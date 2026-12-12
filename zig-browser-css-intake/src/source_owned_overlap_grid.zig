//! Source ownership and final-rank closure for the small ordinary overlap
//! geometry. The caller must still supply actual computed selectors, a
//! real wrapper offer, authenticated font and independently retained ink.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");
const grid = @import("layout").grid;
const geometry = @import("nested_one_track_overlap.zig");
const stop = error.UnprovedOneTrackOverlapSource;

pub const Roster = struct {
    source: geometry.Source,
    label: []const u8,
    source_end: usize,

    pub fn read(doc: dom.Document, generation: u64, wrapper: u16, root: u16) !Roster {
        if (generation == 0 or wrapper >= root or root >= doc.nodes.len or
            doc.nodes[wrapper].kind != .element or doc.nodes[root].parent != wrapper)
            return stop;
        var found: [5]u16 = undefined;
        var n: usize = 0;
        var seen_end = false;
        var source_end: usize = root;
        const end = @min(doc.nodes.len, @as(usize, root) + 33);
        for (doc.nodes[root..end], root..) |node, i| {
            if (i != root and (node.parent == null or node.parent.? < root)) {
                seen_end = true;
                break;
            }
            source_end = i + 1;
            const parent = node.parent orelse return stop;
            if (parent >= i) return stop;
            if (node.kind == .text and dom.trim(node.value).len == 0) continue;
            if (n == found.len) return stop;
            const wanted = switch (n) {
                0 => wrapper,
                1, 3 => found[0],
                2 => found[1],
                4 => found[3],
                else => unreachable,
            };
            if (parent != wanted) return stop;
            if (n == 4) {
                if (node.kind != .text or node.value.len == 0 or node.value.len > 24 or
                    dom.trim(node.value).len != node.value.len) return stop;
                for (node.value) |b| if (!std.ascii.isAlphanumeric(b)) return stop;
            } else if (node.kind != .element or !dom.eq(node.value, "div")) return stop;
            found[n] = @intCast(i);
            n += 1;
        }
        if (n != found.len or (end < doc.nodes.len and !seen_end)) return stop;
        return .{
            .source = .{
                .parent = @as(u32, wrapper) + 1,
                .outer = @as(u32, found[0]) + 1,
                .carrier = @as(u32, found[1]) + 1,
                .stripe = @as(u32, found[2]) + 1,
                .foreground = @as(u32, found[3]) + 1,
                .text = @as(u32, found[4]) + 1,
                .generation = generation,
            },
            .label = doc.nodes[found[4]].value,
            .source_end = source_end,
        };
    }
};

pub const FlowOwner = struct {
    id: u32,
    direct_parent: u32,
    ordinary_item_of: u32,
    generation: u64,
    offered: geometry.Size,
};

pub const GeometryWinner = struct {
    id: u32,
    computed: *const css.Computed,
    has_generated_part: bool,
};

pub const TextMeasure = struct {
    owner: u32,
    text: u32,
    face: u32,
    generation: u64,
    raw: []const u8,
    advance: u32,
    strut: u32,
    above: u32,
};

fn px(value: u32) !u32 {
    return std.math.mul(u32, value, grid.subpixels_per_px) catch stop;
}

fn dimensions(s: *const css.Style) !geometry.Size {
    const width = s.width orelse return stop;
    const height = s.height orelse return stop;
    if (width != .px or height != .px) return stop;
    return .{ .width = try px(width.px), .height = try px(height.px) };
}

fn oneTrack(candidate: *const css.Grid.List) !grid.Track {
    if (candidate.subgrid or candidate.auto_repeat != null or candidate.expandedLen() != 1 or candidate.named_len != 0)
        return stop;
    const t = candidate.trackAt(0);
    if (t.unit != .px64 or t.minimum != 0 or t.flex != grid.scale or t.minimum_is_auto or
        t.auto_track or t.min_content_track or t.maximum != null)
        return stop;
    return .{ .flex = .{ .minimum = .{ .px_64 = t.minimum }, .factor = t.flex.? } };
}

noinline fn nonDecoratedGeometry(s: *const css.Style) bool {
    if ((s.position orelse .static) != .static or (s.opacity orelse 1) != 1 or
        (s.visibility orelse .visible) != .visible or (s.overflow_x orelse .visible) != .visible or
        (s.overflow_y orelse .visible) != .visible or (s.direction orelse .ltr) != .ltr or
        (s.float orelse .none) != .none or (s.clear orelse .none) != .none or
        s.clip != null or s.clip_path != null or s.transform != null or s.translate != null or
        s.z_index != null or s.box_shadow != null or s.hasCornerPaint() or
        s.filter != null or s.backdrop_filter != null or s.isolation == .isolate or s.hasColumns() or
        s.container_type != null or s.contain != null or s.border_image_source != null or
        (s.pointer_events != null and s.pointer_events.? != .auto) or s.cursor != null or
        s.mix_blend_mode != null or s.content_visibility != null or
        s.text_decoration_line != null and s.text_decoration_line.? != .none or
        s.text_transform != null and s.text_transform.? != .none or
        (s.text_overflow != null and s.text_overflow.? != .clip) or
        s.aspect_ratio != null or s.min_width != null or s.max_width != null or s.min_height != null or s.max_height != null or
        s.animation_effect == .possible or (s.order orelse 0) != 0 or s.grid_template_areas != null or
        s.grid_auto_columns != null or s.grid_auto_rows != null or (s.grid_auto_flow orelse .row) != .row or
        (s.row_gap orelse 0) != 0 or s.flexGridColumnGap() != 0 or
        (s.white_space orelse .normal) != .normal)
        return false;
    for ([_]?css.MarginLength{ s.margin_top, s.margin_right, s.margin_bottom, s.margin_left, s.margin_inline_start, s.margin_inline_end, s.margin_block_start, s.margin_block_end }) |v| {
        if (v) |known| if (!css.MarginLength.isZero(known)) return false;
    }
    for ([_]?css.PaddingLength{ s.padding_top, s.padding_right, s.padding_bottom, s.padding_left, s.padding_inline_start, s.padding_inline_end, s.padding_block_start, s.padding_block_end }) |v| {
        if (v) |known| if (known != .px or known.px != 0) return false;
    }
    return true;
}

fn validCenteredBox(s: *const css.Style) bool {
    return s.display == .grid and s.justify_content == .center and s.align_content == .center and
        s.grid_template_rows == null and s.grid_template_columns == null and
        s.width == null and s.height == null and !s.hasUsedBorder() and
        s.grid_row_start != null and s.grid_column_start != null and
        lineOne(s.grid_row_start.?) and lineOne(s.grid_column_start.?) and
        (s.grid_row_end == null or s.grid_row_end.? == .auto) and
        (s.grid_column_end == null or s.grid_column_end.? == .auto);
}

fn lineOne(l: css.Grid.Line) bool {
    return l == .line and l.line == 1;
}

/// Prepared by the ordinary caller from the actual DOM, cascade and
/// current track offer, not an SVG, mini-page or detached renderer.
pub fn prepare(doc: dom.Document, root_grid_source: u32, owner: FlowOwner, roster: Roster, winners: [4]GeometryWinner, measured: TextMeasure) !geometry.Used {
    const s = roster.source;
    if (!s.valid() or root_grid_source == 0 or root_grid_source >= s.parent or owner.direct_parent != root_grid_source or
        owner.ordinary_item_of != root_grid_source or owner.id != s.parent or owner.generation != s.generation or
        s.text > doc.nodes.len or doc.nodes[s.parent - 1].parent != @as(?u16, @intCast(root_grid_source - 1)))
        return stop;
    const actual = try Roster.read(doc, s.generation, @intCast(s.parent - 1), @intCast(s.outer - 1));
    if (!std.meta.eql(actual.source, s) or !dom.eq(actual.label, roster.label) or
        !std.mem.eql(u8, actual.label, measured.raw) or measured.owner != s.foreground or
        measured.text != s.text or measured.generation != s.generation or measured.face == 0)
        return stop;
    for (winners, 0..) |w, i| {
        if (w.id != s.id(@fromBackingInt(@intCast(i))) or w.has_generated_part or !nonDecoratedGeometry(&w.computed.style))
            return stop;
    }
    const outer = &winners[0].computed.style;
    const carrier = &winners[1].computed.style;
    const stripe = &winners[2].computed.style;
    const foreground = &winners[3].computed.style;
    if (outer.display != .grid or outer.box_sizing != .border_box or outer.align_content != .center or outer.justify_content != .center or
        !validCenteredBox(carrier) or !validCenteredBox(foreground) or (stripe.display orelse .block) != .block or
        stripe.hasUsedBorder())
        return stop;
    const border = if (outer.borders) |*value| value else return stop;
    for (border.edges) |edge| if (edge.width != border.edges[0].width or edge.style != .solid) return stop;
    const c = if (outer.grid_template_columns) |*cols| cols else return stop;
    const r = if (outer.grid_template_rows) |*rows| rows else return stop;
    // Closed subset: the above check proved explicit start(1,1) for *both*.
    const origin = grid.AuthoredLines{ .row_start = .{ .positive = 1 }, .column_start = .{ .positive = 1 } };
    const input = geometry.Input{
        .source = s,
        .offer = owner.offered,
        .outer = try dimensions(outer),
        .rows = try oneTrack(r),
        .columns = try oneTrack(c),
        .placement = .{ origin, origin },
        .border = try px(border.edges[0].width),
        .stripe = try dimensions(stripe),
        .advance = measured.advance,
        .strut = measured.strut,
        .above = measured.above,
    };
    return geometry.measure(&input);
}

pub const NormalTape = struct {
    source: geometry.Source,
    parent_slot: usize,
    in_source_order: u3 = 0,
    box_slots: [4]usize = undefined,
    text_seen: bool = false,

    pub fn observeBox(self: *NormalTape, generation: u64, source: u32, dom_parent: u32, slot: usize, plan_limit: usize) !void {
        if (self.text_seen or self.in_source_order >= self.box_slots.len or generation != self.source.generation or
            slot >= plan_limit or slot <= self.parent_slot)
            return stop;
        const role: geometry.Role = @fromBackingInt(@intCast(self.in_source_order));
        const parent = switch (role) {
            .border => self.source.parent,
            .carrier, .foreground => self.source.outer,
            .stripe => self.source.carrier,
        };
        if (source != self.source.id(role) or dom_parent != parent or
            (self.in_source_order != 0 and slot <= self.box_slots[self.in_source_order - 1]))
            return stop;
        self.box_slots[self.in_source_order] = slot;
        self.in_source_order += 1;
    }

    pub fn observeText(self: *NormalTape, generation: u64, source: u32, dom_parent: u32) !void {
        if (self.text_seen or self.in_source_order != self.box_slots.len or generation != self.source.generation or
            source != self.source.text or dom_parent != self.source.foreground)
            return stop;
        self.text_seen = true;
    }

    pub fn materialSlots(self: *const NormalTape) ![4]usize {
        if (!self.text_seen or self.in_source_order != self.box_slots.len) return stop;
        return self.box_slots;
    }
};

test "normal overlap tape never replaces the source order or claims partial material" {
    const id = geometry.Source{ .parent = 10, .outer = 11, .carrier = 12, .stripe = 13, .foreground = 14, .text = 15, .generation = 3 };
    var tape: NormalTape = .{ .source = id, .parent_slot = 5 };
    try std.testing.expectError(stop, tape.materialSlots());
    try tape.observeBox(3, 11, 10, 6, 16);
    try std.testing.expectError(stop, tape.observeBox(3, 13, 12, 7, 16));
    try tape.observeBox(3, 12, 11, 7, 16);
    try std.testing.expectError(stop, tape.observeBox(3, 13, 11, 8, 16));
    try tape.observeBox(3, 13, 12, 8, 16);
    try std.testing.expectError(stop, tape.observeBox(3, 14, 11, 16, 16));
    try tape.observeBox(3, 14, 11, 9, 16);
    try std.testing.expectError(stop, tape.observeText(4, 15, 14));
    try tape.observeText(3, 15, 14);
    try std.testing.expectEqual([4]usize{ 6, 7, 8, 9 }, try tape.materialSlots());
}

test "measured badge source closes at the true next sibling and rejects a focus owner" {
    const a = std.testing.allocator;
    const input = "<main><div><div><div><div></div></div><div>19</div></div></div><p>Next owner</p></main>";
    const doc = try dom.parse(a, input, .{});
    defer doc.deinit(a);
    const got = try Roster.read(doc, 701, 1, 2);
    try std.testing.expectEqual(@as(usize, 7), got.source_end);
    try std.testing.expectEqualStrings("p", doc.nodes[got.source_end].value);
    try std.testing.expectEqualStrings("19", got.label);
    const changed = "<main><div><div><div><div></div></div><div><button>19</button></div></div></div><p>Next owner</p></main>";
    const other = try dom.parse(a, changed, .{});
    defer other.deinit(a);
    try std.testing.expectError(stop, Roster.read(other, 701, 1, 2));
}

test "source overlap admits retained zero-width universal edges but refuses any nonzero member edge" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const scratch = arena.allocator();
    // Independently authored fixture, with the same winning declaration
    // list as the archived universal selector's element arm. Used, not
    // serialized, zero-width borders keep the allocated CSS record.
    const sheet_source = "*{box-sizing:border-box;border:0 solid;margin:0;padding:0}" ++
        ".badge{display:grid;width:28px;height:28px;grid-template-columns:repeat(1,minmax(0,1fr));" ++
        "grid-template-rows:repeat(1,minmax(0,1fr));place-content:center;border:1px solid #345678}" ++
        ".overlap{display:grid;grid-column-start:1;grid-row-start:1;place-content:center}" ++
        ".stripe{display:block;width:20px;height:28px;background-color:#ffffff}" ++
        ".uniform{border:1px solid #abcdef}.asymmetric{border-inline-end:2px solid #abcdef}";
    const html = "<section><div><div class='badge'><div class='overlap'><div class='stripe'></div></div><div class='overlap'>21</div></div></div></section>";
    const doc = try dom.parse(a, html, .{});
    defer doc.deinit(a);
    const sheet = try a.create(css.Program);
    defer a.destroy(sheet);
    try css.parseInto(sheet_source, .inline_only, sheet);
    const old = css.Computed{};
    const host = try sheet.computeResolvedWithScratchForRender(.{ .tag = "div", .classes = &.{"badge"} }, &.{}, null, old, scratch, a);
    const carrier_style = try sheet.computeResolvedWithScratchForRender(.{ .tag = "div", .classes = &.{"overlap"} }, &.{}, null, host, scratch, a);
    const stripe_style = try sheet.computeResolvedWithScratchForRender(.{ .tag = "div", .classes = &.{"stripe"} }, &.{}, null, carrier_style, scratch, a);
    const foreground_style = try sheet.computeResolvedWithScratchForRender(.{ .tag = "div", .classes = &.{"overlap"} }, &.{}, null, host, scratch, a);
    for ([_]*const css.Computed{ &carrier_style, &stripe_style, &foreground_style }) |origin| {
        const border = origin.style.borders orelse return error.TestUnexpectedResult;
        for (border.edges) |edge| {
            try std.testing.expectEqual(@as(u32, 0), edge.width);
            try std.testing.expectEqual(css.BorderStyle.solid, edge.style);
        }
        try std.testing.expect(!origin.style.hasUsedBorder());
    }
    try std.testing.expect(host.style.hasUsedBorder());
    try std.testing.expectEqual(@as(u32, 1), host.style.borders.?.get(.top).width);
    const roster = try Roster.read(doc, 31, 1, 2);
    const source = roster.source;
    const offer: FlowOwner = .{ .id = source.parent, .direct_parent = 1, .ordinary_item_of = 1,
        .generation = 31, .offered = .{ .width = 1793, .height = 7424 } };
    const measure: TextMeasure = .{ .owner = source.foreground, .text = source.text, .face = 1,
        .generation = 31, .raw = roster.label, .advance = 899, .strut = 1792, .above = 1088 };
    const winners = [_]GeometryWinner{
        .{ .id = source.outer, .computed = &host, .has_generated_part = false },
        .{ .id = source.carrier, .computed = &carrier_style, .has_generated_part = false },
        .{ .id = source.stripe, .computed = &stripe_style, .has_generated_part = false },
        .{ .id = source.foreground, .computed = &foreground_style, .has_generated_part = false },
    };
    const actual = try prepare(doc, 1, offer, roster, winners, measure);
    try std.testing.expectEqual(geometry.Rect{ .x = 0, .y = 0, .width = 1792, .height = 1792 }, actual.rect(.border));
    try std.testing.expectEqual(geometry.Rect{ .x = 64, .y = 64, .width = 1664, .height = 1664 }, actual.rect(.foreground));
    try std.testing.expectEqual(geometry.Rect{ .x = 256, .y = 0, .width = 1280, .height = 1792 }, actual.rect(.stripe));
    for ([_][]const u8{ "uniform", "asymmetric" }) |kind| {
        const thick_fore = try sheet.computeResolvedWithScratchForRender(.{ .tag = "div", .classes = &.{ "overlap", kind } }, &.{}, null, host, scratch, a);
        const thick_stripe = try sheet.computeResolvedWithScratchForRender(.{ .tag = "div", .classes = &.{ "stripe", kind } }, &.{}, null, carrier_style, scratch, a);
        var denied = winners;
        try std.testing.expect(thick_fore.style.hasUsedBorder());
        try std.testing.expect(thick_stripe.style.hasUsedBorder());
        denied[3].computed = &thick_fore;
        try std.testing.expectError(stop, prepare(doc, 1, offer, roster, denied, measure));
        denied = winners;
        denied[2].computed = &thick_stripe;
        try std.testing.expectError(stop, prepare(doc, 1, offer, roster, denied, measure));
    }
}
