//! Bind a sparse auto/1fr grid to the actual ordinary parent and its whole
//! direct CSS item roster before measuring. This stage never grants paint.
const std = @import("std");
const cascade = @import("cascade");
const dom = @import("dom");
const grid = @import("step_triplet_grid.zig");

const px64 = 64;
const cap = 18;
pub const max_roster = cap;
pub const Error = error{ UnprovedParent, UnprovedGrid, UnprovedMember, UnprovedPlacement };

/// DOM indices are zero-based; renderer plan identities are one-based.
pub const Parent = struct {
    node: u16,
    plan_slot: usize,
    plan_source: u32,
};

pub const Item = struct {
    node: u16,
    role: grid.Role,
    lines: grid.Lines,
    margin: grid.Margins = .{},
};

pub const Roster = struct {
    owner: u16,
    parent: Parent,
    mode: grid.Mode,
    column_gap: u32,
    row_gap: u32,
    len: usize = 0,
    members: [cap]Item = undefined,

    pub fn items(self: *const Roster) []const Item {
        return self.members[0..self.len];
    }
};

pub const Winner = struct {
    node: u16,
    style: cascade.Style,
    generated: bool = false,
};

pub fn columns(optional: ?cascade.Grid.List) bool {
    const list = optional orelse return false;
    if (list.expandedLen() != 6 or list.named_len != 0 or list.subgrid or list.auto_repeat != null) return false;
    const first = list.trackAt(0);
    if (!first.auto_track or first.min_content_track or first.flex != null or first.maximum != null or first.minimum != 0) return false;
    for (1..6) |i| {
        const track = list.trackAt(i);
        if (track.unit != .px64 or track.minimum != 0 or track.flex != 1_000_000 or track.auto_track or
            track.min_content_track or track.minimum_is_auto or track.maximum != null) return false;
    }
    return true;
}

fn autoLine(line: ?cascade.Grid.Line) bool {
    return line == null or line.? == .auto;
}

fn lineIs(line: ?cascade.Grid.Line, wanted: cascade.Grid.Line) bool {
    return line != null and std.meta.eql(line.?, wanted);
}

fn autoInsets(style: cascade.Style) bool {
    for ([_]?cascade.Offset{ style.top, style.right, style.bottom, style.left, style.inset_inline_start, style.inset_inline_end, style.inset_block_start, style.inset_block_end }) |edge| {
        if (edge != null and edge.? != .auto) return false;
    }
    return true;
}

fn plainBox(style: cascade.Style) bool {
    return (style.overflow_x orelse .visible) == .visible and (style.overflow_y orelse .visible) == .visible and
        (style.opacity orelse 1) == 1 and style.transform == null and style.translate == null and
        style.animation_effect != .possible and style.z_index == null and style.clip == null and style.clip_path == null and
        (style.float orelse .none) == .none and (style.clear orelse .none) == .none and
        style.container_type == null and std.meta.eql(style.contain orelse cascade.Containment{}, cascade.Containment{}) and
        !style.hasColumns() and (style.direction orelse .ltr) == .ltr and
        (style.visibility orelse .visible) == .visible and style.isolation != .isolate and style.backdrop_filter == null and
        (style.filter == null or style.filter.? == .none);
}

fn zeroPaddingAndBorders(style: cascade.Style) bool {
    for ([_]?cascade.PaddingLength{ style.padding_top, style.padding_right, style.padding_bottom, style.padding_left, style.padding_inline_start, style.padding_inline_end, style.padding_block_start, style.padding_block_end }) |edge| {
        if (edge != null and (edge.? != .px or edge.?.px != 0)) return false;
    }
    if ((style.border_width orelse 0) != 0) return false;
    if (style.borders) |borders| for (borders.edges) |edge| {
        if (edge.width != 0 and edge.style != .none and edge.style != .hidden) return false;
    };
    return true;
}

fn autoSizing(style: cascade.Style) bool {
    return style.width == null and style.min_width == null and style.max_width == null and
        style.height == null and style.min_height == null and style.max_height == null and style.aspect_ratio == null;
}

fn margin(value: ?cascade.MarginLength) ?u32 {
    if (value == null) return 0;
    if (value.? != .px or value.?.px < 0 or value.?.px > 32768) return null;
    return @as(u32, @intCast(value.?.px)) * px64;
}

fn margins(style: cascade.Style) ?grid.Margins {
    return .{
        .start = margin(style.margin_left) orelse return null,
        .end = margin(style.margin_right) orelse return null,
        .before = margin(style.margin_top) orelse return null,
        .after = margin(style.margin_bottom) orelse return null,
    };
}

fn item(winner: *const Winner, role: grid.Role, mode: grid.Mode) Error!Item {
    const style = winner.style;
    if (winner.generated or !zeroPaddingAndBorders(style) or (style.display orelse .block) != .block or (style.position orelse .static) != .static or
        !plainBox(style) or !autoSizing(style) or (style.order orelse 0) != 0 or
        !autoLine(style.grid_row_start) or !autoLine(style.grid_row_end) or
        (style.align_self orelse .auto) != .auto or (style.justify_self orelse .auto) != .auto)
        return error.UnprovedMember;
    const m = margins(style) orelse return error.UnprovedMember;
    if (role != .code or mode == .adjacent) {
        if (!std.meta.eql(m, grid.Margins{})) return error.UnprovedMember;
    }
    const lines: grid.Lines = switch (role) {
        .badge => if (autoLine(style.grid_column_start) and autoLine(style.grid_column_end)) .auto else return error.UnprovedMember,
        .description => blk: {
            const span: u8 = if (mode == .adjacent) 2 else 5;
            const value: cascade.Grid.Line = .{ .span = span };
            if (!lineIs(style.grid_column_start, value) or !lineIs(style.grid_column_end, value)) return error.UnprovedMember;
            break :blk .{ .span = span };
        },
        .code => if (mode == .adjacent) blk: {
            const value: cascade.Grid.Line = .{ .span = 3 };
            if (!lineIs(style.grid_column_start, value) or !lineIs(style.grid_column_end, value)) return error.UnprovedMember;
            break :blk .{ .span = 3 };
        } else if (lineIs(style.grid_column_start, .{ .line = 1 }) and lineIs(style.grid_column_end, .{ .from_end = 1 })) .full else return error.UnprovedMember,
    };
    return .{ .node = winner.node, .role = role, .lines = lines, .margin = m };
}

/// The callback recomputes winners using the grid's actual inherited CSS.
/// It is called once for every direct element, and never for a descendant.
pub const Cascade = struct {
    ctx: *const anyopaque,
    winner: *const fn (*const anyopaque, u16) anyerror!Winner,
};

pub fn stage(doc: dom.Document, parent: Parent, owner: u16, grid_style: cascade.Style, host_style: cascade.Style, css: Cascade) !Roster {
    if (parent.node >= owner or owner >= doc.nodes.len or parent.plan_source != @as(u32, parent.node) + 1 or
        doc.nodes[owner].kind != .element or doc.nodes[owner].parent != parent.node or doc.nodes[parent.node].kind != .element)
        return error.UnprovedParent;
    if ((host_style.display orelse .block) != .block or host_style.position != .relative or !autoInsets(host_style) or
        !plainBox(host_style) or !autoSizing(host_style))
        return error.UnprovedParent;
    if (grid_style.display != .grid or (grid_style.position orelse .static) != .static or
        !plainBox(grid_style) or !autoSizing(grid_style) or !columns(grid_style.grid_template_columns) or
        grid_style.grid_template_rows != null or grid_style.grid_template_areas != null or
        grid_style.grid_auto_rows != null or grid_style.grid_auto_columns != null or
        (grid_style.grid_auto_flow orelse .row) != .row or (grid_style.justify_content orelse .normal) != .normal or
        (grid_style.align_content orelse .normal) != .normal or (grid_style.align_items orelse .normal) != .normal or
        (grid_style.justify_items orelse .normal) != .normal or
        !zeroPaddingAndBorders(grid_style) or grid_style.hasCornerPaint())
        return error.UnprovedGrid;
    const gap = grid_style.flexGridColumnGap();
    if (gap > 32768) return error.UnprovedGrid;
    const row_gap = grid_style.row_gap orelse 0;
    if (row_gap > 32768) return error.UnprovedGrid;
    const outer = margins(grid_style) orelse return error.UnprovedGrid;
    if (!std.meta.eql(outer, grid.Margins{})) return error.UnprovedGrid;
    var roster: Roster = .{ .owner = owner, .parent = parent, .mode = .adjacent, .column_gap = gap * px64, .row_gap = row_gap * px64 };
    for (doc.nodes[@as(usize, owner) + 1 ..], @as(usize, owner) + 1..) |node, i| {
        const up = node.parent orelse break;
        // Documents are in preorder. The subtree ends at the first node
        // whose parent precedes this grid. Skip nested owned item content.
        if (up < owner) break;
        if (up != owner) continue;
        if (node.kind == .text) {
            if (std.mem.trim(u8, node.value, " \t\r\n\x0c").len != 0) return error.UnprovedMember;
            continue;
        }
        if (roster.len == cap or i > std.math.maxInt(u16)) return error.UnprovedMember;
        const winner = try css.winner(css.ctx, @intCast(i));
        if (winner.node != i) return error.UnprovedMember;
        if (roster.len == 1 and lineIs(winner.style.grid_column_start, .{ .span = 5 })) {
            if (row_gap != 0) return error.UnprovedGrid;
            roster.mode = .full_tail;
        }
        const role: grid.Role = switch (roster.len % 3) {
            0 => .badge,
            1 => .description,
            2 => .code,
            else => unreachable,
        };
        roster.members[roster.len] = try item(&winner, role, roster.mode);
        roster.len += 1;
    }
    if (roster.len < 3 or roster.len % 3 != 0) return error.UnprovedMember;
    return roster;
}

/// Resolved by the normal flow owner in this same render transaction.
/// The local grid does not compute the earlier siblings' position.
pub const Offer = struct {
    owner: u16,
    parent: Parent,
    inline_size: u32,
};

/// A sibling measures itself at its real assigned border-box width.
/// A false success for a different source or an older offer is rejected;
/// an absent, empty, or unsupported child never sizes a tracks row.
pub const Contribution = struct {
    source: u16,
    inline_size: u32,
    block_size: u32,
};

pub const Content = struct {
    ctx: *const anyopaque,
    description: *const fn (*const anyopaque, u16, u32) ?Contribution,
    code: *const fn (*const anyopaque, u16, u32) ?Contribution,
};

const Badge = struct { owner: u16, inline_size: u32, block: u32 };

fn positiveWidth(w: ?cascade.Width) ?u32 {
    return if (w) |v| if (v == .px and v.px > 0 and v.px <= 32768) v.px * px64 else null else null;
}

fn positiveHeight(h: ?cascade.Height) ?u32 {
    return if (h) |v| if (v == .px and v.px > 0 and v.px <= 32768) v.px * px64 else null else null;
}

fn badgeFor(doc: dom.Document, owner: u16, css: Cascade) !Badge {
    var child: ?u16 = null;
    for (doc.nodes[@as(usize, owner) + 1 ..], @as(usize, owner) + 1..) |part, i| {
        const parent = part.parent orelse break;
        if (parent < owner) break;
        if (parent != owner) continue;
        if (part.kind == .text) {
            if (std.mem.trim(u8, part.value, " \t\r\n\x0c").len != 0) return error.UnprovedMember;
        } else {
            if (child != null or i > std.math.maxInt(u16)) return error.UnprovedMember;
            child = @intCast(i);
        }
    }
    const n = child orelse return error.UnprovedMember;
    const winner = try css.winner(css.ctx, n);
    const style = winner.style;
    if (winner.node != n or winner.generated or !plainBox(style) or style.display != .grid or
        (style.position orelse .static) != .static or
        style.min_height != null or style.max_height != null or style.min_width != null or style.max_width != null or
        style.aspect_ratio != null or style.box_sizing != .border_box or
        !std.meta.eql(margins(style) orelse return error.UnprovedMember, grid.Margins{}))
        return error.UnprovedMember;
    // Definite border-box dimensions establish the in-flow contribution,
    // not its glyphs, overflow paint, descendant support, or publication.
    return .{
        .owner = owner,
        .inline_size = positiveWidth(style.width) orelse return error.UnprovedMember,
        .block = positiveHeight(style.height) orelse return error.UnprovedMember,
    };
}

const Transaction = struct {
    badges: []const Badge,
    content: Content,

    fn at(raw: *const anyopaque, part: grid.Source, offer: u32) ?u32 {
        const self: *const Transaction = @ptrCast(@alignCast(raw));
        const source: u16 = @intCast(part.id - 1);
        if (part.role == .badge) {
            for (self.badges) |b| {
                if (b.owner == source) return if (b.inline_size <= offer) b.block else null;
            }
            return null;
        }
        const measure_content = if (part.role == .description) self.content.description else self.content.code;
        const answer = measure_content(self.content.ctx, source, offer) orelse return null;
        if (answer.source != source or answer.inline_size != offer or answer.block_size == 0) return null;
        return answer.block_size;
    }
};

/// Covers every in-flow direct item or holds the entire result. This returns
/// local geometry only; it confers no native DOM mutation, raster or input
/// authority, and never creates a substitute paint record.
const Inputs = struct { panel: grid.Grid, badges: [cap / 3]Badge = undefined, sources: [cap]grid.Source = undefined };
fn ownedInputs(roster: *const Roster, doc: dom.Document, offer: Offer, css: Cascade) !Inputs {
    if (roster.len < 3 or roster.len > cap or roster.len % 3 != 0 or
        !std.meta.eql(offer.parent, roster.parent) or offer.owner != roster.owner or
        offer.inline_size == 0 or roster.owner >= doc.nodes.len or
        doc.nodes[roster.owner].parent != roster.parent.node)
        return error.UnprovedPlacement;
    var end: usize = 0;
    for (doc.nodes[@as(usize, roster.owner) + 1 ..], @as(usize, roster.owner) + 1..) |part, i| {
        const parent = part.parent orelse break;
        if (parent < roster.owner) break;
        if (parent != roster.owner) continue;
        if (part.kind == .text) {
            if (std.mem.trim(u8, part.value, " \t\r\n\x0c").len != 0) return error.UnprovedMember;
            continue;
        }
        if (end >= roster.len or roster.members[end].node != i) return error.UnprovedMember;
        end += 1;
    }
    if (end != roster.len) return error.UnprovedMember;

    var inputs: Inputs = .{ .panel = .{ .inline_size = offer.inline_size, .column_gap = roster.column_gap, .row_gap = roster.row_gap, .mode = roster.mode } };
    for (roster.items(), inputs.sources[0..roster.len], 0..) |m, *s, i| {
        const expected: grid.Role = switch (i % 3) {
            0 => .badge,
            1 => .description,
            2 => .code,
            else => unreachable,
        };
        if (m.role != expected) return error.UnprovedMember;
        const intrinsic = if (m.role == .badge) held: {
            inputs.badges[i / 3] = try badgeFor(doc, m.node, css);
            break :held inputs.badges[i / 3].inline_size;
        } else null;
        s.* = .{
            .id = @as(u32, m.node) + 1,
            .role = m.role,
            .authored = m.lines,
            .margins = m.margin,
            .badge_intrinsic_inline = intrinsic,
        };
    }
    return inputs;
}

pub fn queryInline(roster: *const Roster, doc: dom.Document, offer: Offer, css: Cascade, out: []grid.InlineItem) !u32 {
    if (out.len < roster.len) return error.UnprovedPlacement;
    const ready = try ownedInputs(roster, doc, offer, css);
    return grid.offerInline(ready.panel, ready.sources[0..roster.len], out);
}

pub fn query(roster: *const Roster, doc: dom.Document, offer: Offer, css: Cascade, content: Content, out: []grid.Item) !grid.Result {
    if (out.len < roster.len) return error.UnprovedPlacement;
    const ready = try ownedInputs(roster, doc, offer, css);
    const tx: Transaction = .{ .badges = ready.badges[0 .. roster.len / 3], .content = content };
    return grid.format(ready.panel, ready.sources[0..roster.len], .{ .ctx = &tx, .at = Transaction.at }, out);
}

pub fn queryRetainingSolve(roster: *const Roster, doc: dom.Document, offer: Offer, css: Cascade, content: Content, output: []grid.Item, replay: *grid.Replay) !grid.Result {
    if (output.len < roster.len) return error.UnprovedPlacement;
    const ready = try ownedInputs(roster, doc, offer, css);
    const tx: Transaction = .{ .badges = ready.badges[0 .. roster.len / 3], .content = content };
    return grid.formatOwned(ready.panel, ready.sources[0..roster.len], .{ .ctx = &tx, .at = Transaction.at }, output, replay);
}

const Fixture = struct {
    owner: u16,
    mode: grid.Mode = .adjacent,
    cursor: usize = 0,
    fail_at: ?usize = null,
    fault: enum { generated, wrong_node, reordered, margin, row, mixed } = .generated,

    fn winner(raw: *const anyopaque, node: u16) !Winner {
        const slot: *Fixture = @ptrCast(@alignCast(@constCast(raw)));
        const i = slot.cursor;
        slot.cursor += 1;
        std.debug.assert(node > slot.owner);
        const inline_span: u8 = if (slot.mode == .adjacent) 2 else 5;
        const style: cascade.Style = switch (i % 3) {
            0 => .{},
            1 => .{ .grid_column_start = .{ .span = inline_span }, .grid_column_end = .{ .span = inline_span } },
            2 => if (slot.mode == .adjacent)
                .{ .grid_column_start = .{ .span = 3 }, .grid_column_end = .{ .span = 3 } }
            else
                .{ .grid_column_start = .{ .line = 1 }, .grid_column_end = .{ .from_end = 1 }, .margin_left = .{ .px = 52 }, .margin_top = .{ .px = 24 }, .margin_bottom = .{ .px = 64 } },
            else => unreachable,
        };
        var out: Winner = .{ .node = node, .style = style };
        if (i == slot.fail_at) switch (slot.fault) {
            .generated => out.generated = true,
            .wrong_node => out.node -= 1,
            .reordered => out.style.order = 1,
            .margin => out.style.margin_left = .{ .px = -1 },
            .row => out.style.grid_row_start = .{ .line = 1 },
            .mixed => out.style.grid_column_end = .{ .span = 6 },
        };
        return out;
    }
};

const TestOwner = struct {
    fail: enum { none, wrong_id, wrong_offer, missing } = .none,

    fn css(raw: *const anyopaque, node: u16) !Winner {
        _ = raw;
        const style: cascade.Style = switch (node) {
            3 => .{},
            4 => .{ .display = .grid, .box_sizing = .border_box, .width = .{ .px = 28 }, .height = .{ .px = 28 } },
            6 => .{ .grid_column_start = .{ .span = 2 }, .grid_column_end = .{ .span = 2 } },
            8 => .{ .grid_column_start = .{ .span = 3 }, .grid_column_end = .{ .span = 3 } },
            else => return error.UnprovedMember,
        };
        return .{ .node = node, .style = style };
    }

    fn description(_: *const anyopaque, src: u16, width: u32) ?Contribution {
        return .{ .source = src, .inline_size = width, .block_size = width / 2 };
    }

    fn code(raw: *const anyopaque, src: u16, width: u32) ?Contribution {
        const self: *const TestOwner = @ptrCast(@alignCast(raw));
        return switch (self.fail) {
            .none => .{ .source = src, .inline_size = width, .block_size = width / 4 },
            .wrong_id => .{ .source = src - 1, .inline_size = width, .block_size = width / 4 },
            .wrong_offer => .{ .source = src, .inline_size = width - 1, .block_size = width / 4 },
            .missing => null,
        };
    }
};

test "source, exact offers and all sibling content bind before local geometry" {
    const alloc = std.testing.allocator;
    const doc = try dom.parse(alloc, "<main><section><div><div><div>A</div></div><div>B</div><div>C</div></div></section></main>", .{});
    defer doc.deinit(alloc);
    const parent: Parent = .{ .node = 1, .plan_slot = 42, .plan_source = 2 };
    const host: cascade.Style = .{ .position = .relative };
    const style: cascade.Style = .{ .display = .grid, .grid_template_columns = try cascade.Grid.List.parse("auto repeat(5,minmax(0,1fr))"), .column_gap = .{ .px = 24 }, .row_gap = 40 };
    var m: TestOwner = .{};
    const css: Cascade = .{ .ctx = &m, .winner = TestOwner.css };
    const roster = try stage(doc, parent, 2, style, host, css);
    const req: Offer = .{ .owner = 2, .parent = parent, .inline_size = 864 * 64 };
    const provider: Content = .{ .ctx = &m, .description = TestOwner.description, .code = TestOwner.code };
    var out: [3]grid.Item = undefined;
    const result = try query(&roster, doc, req, css, provider, &out);
    try std.testing.expectEqual(@as(u32, 1793), result.auto_track);
    try std.testing.expectEqual(@as(u32, 9932), result.block_size);
    try std.testing.expectEqual(@as(u32, 30566), out[2].area.width);
    const saved = out;
    for ([_]@FieldType(TestOwner, "fail"){ .wrong_id, .wrong_offer, .missing }) |fail| {
        m.fail = fail;
        try std.testing.expectError(error.MissingMeasurement, query(&roster, doc, req, css, provider, &out));
        try std.testing.expectEqualDeep(saved, out);
    }
    var stale = req;
    stale.parent.plan_slot += 1;
    try std.testing.expectError(error.UnprovedPlacement, query(&roster, doc, stale, css, provider, &out));
    try std.testing.expectEqualDeep(saved, out);
}

test "source rejects cell ownership gaps, invalid parent and incompatible cascade states" {
    const alloc = std.testing.allocator;
    const good = try dom.parse(alloc, "<main><section><div><div>A</div><div>B</div><div>C</div></div></section></main>", .{});
    defer good.deinit(alloc);
    const anonymous_item = try dom.parse(alloc, "<main><section><div>text<div>A</div><div>B</div><div>C</div></div></section></main>", .{});
    defer anonymous_item.deinit(alloc);
    const incomplete = try dom.parse(alloc, "<main><section><div><div>A</div><div>B</div></div></section></main>", .{});
    defer incomplete.deinit(alloc);
    const p: Parent = .{ .node = 1, .plan_slot = 8, .plan_source = 2 };
    var ctx: Fixture = .{ .owner = 2, .mode = .full_tail };
    const cb: Cascade = .{ .ctx = &ctx, .winner = Fixture.winner };
    const host: cascade.Style = .{ .position = .relative };
    var g: cascade.Style = .{ .display = .grid, .grid_template_columns = try cascade.Grid.List.parse("auto repeat(5,minmax(0,1fr))") };
    const passed = try stage(good, p, 2, g, host, cb);
    try std.testing.expectEqual(grid.Mode.full_tail, passed.mode);
    try std.testing.expectEqualDeep(grid.Margins{ .before = 1536, .after = 4096, .start = 3328 }, passed.items()[2].margin);
    ctx.cursor = 0;
    try std.testing.expectError(error.UnprovedMember, stage(anonymous_item, p, 2, g, host, cb));
    try std.testing.expectError(error.UnprovedMember, stage(incomplete, p, 2, g, host, cb));
    var bad_p = p;
    bad_p.plan_source = 1;
    try std.testing.expectError(error.UnprovedParent, stage(good, bad_p, 2, g, host, cb));
    var bad_host = host;
    bad_host.right = .{ .px = 1 };
    try std.testing.expectError(error.UnprovedParent, stage(good, p, 2, g, bad_host, cb));
    g.grid_auto_flow = .row_dense;
    try std.testing.expectError(error.UnprovedGrid, stage(good, p, 2, g, host, cb));
    g.grid_auto_flow = .row;
    g.row_gap = 1;
    ctx.cursor = 0;
    try std.testing.expectError(error.UnprovedGrid, stage(good, p, 2, g, host, cb));
    g.row_gap = 0;
    for ([_]@FieldType(Fixture, "fault"){ .generated, .wrong_node, .reordered, .margin, .row, .mixed }) |bad| {
        ctx.cursor = 0;
        ctx.fail_at = 2;
        ctx.fault = bad;
        try std.testing.expectError(error.UnprovedMember, stage(good, p, 2, g, host, cb));
    }
}
