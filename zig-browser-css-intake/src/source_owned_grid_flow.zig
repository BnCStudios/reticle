//! Source-bound nested-grid recovery. No first-frame or absolute Y witness.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");
const layout = @import("layout");
const grid = layout.grid;
const triplet = @import("step_triplet_grid.zig");
const roster_api = @import("nested_steps_owner.zig");
const u = layout.subpixels_per_px;
const hold = error.UnprovedSourceGridInline;
pub const Resolved = struct { index: u16, computed: css.Computed, generated: bool = false };
pub const Resolver = struct { ctx: *const anyopaque, at: *const fn (*const anyopaque, u16, *const css.Computed) anyerror!Resolved };
const Span = struct { x: u32, width: u32 };
const Sized = struct { x: u32, width: u32, content: Span };
pub const Natural = struct {
    block: u32,
    solve_tape: ?*const triplet.Replay = null,
    members: [roster_api.max_roster]triplet.Item,
    prose: [roster_api.max_roster / 3]u32,
    prose_sources: [roster_api.max_roster / 3]?@import("owned_steps_description.zig").Sources = @splat(null),
    ordered_prose: [roster_api.max_roster / 3]?*const @import("steps_ordered_inline_plan.zig").Plan = @splat(null),
    panels: [roster_api.max_roster / 3]Panel,
};
pub const Panel = struct {
    source: u16,
    pre: u16,
    copy: u16,
    scroll_width: u32,
    clip: [4]u32,
    block: u32,
    lines: usize,
    // Owned by the same actual source/layout transaction. Unlike the local
    // copied extents this retains original authored material and actions.
    material: ?*const @import("owned_steps_code.zig").Result = null,
};
pub const NaturalOutcome = union(enum) { measured: Natural, held: []const u8 };
pub const Proof = struct {
    owner: u16,
    parent: roster_api.Parent,
    x: u32,
    width: u32,
    leading: u32,
    count: usize,
    members: [roster_api.max_roster]triplet.InlineItem,
    natural: ?NaturalOutcome = null,
};
pub const Sizer = struct {
    ctx: *const anyopaque,
    measure: *const fn (*const anyopaque, dom.Document, *const Resolved, *const roster_api.Roster, roster_api.Cascade, *const Proof, *Natural) anyerror!void,
};

fn position(s: *const css.Style) bool {
    if (s.position != null and s.position.? != .static and s.position.? != .relative) return false;
    for ([_]?css.Offset{ s.left, s.right, s.top, s.bottom, s.inset_inline_start, s.inset_inline_end, s.inset_block_start, s.inset_block_end }) |p|
        if (p != null and p.? != .auto) return false;
    return true;
}
fn normal(s: *const css.Style) bool {
    const contain = s.contain orelse css.Containment{};
    return position(s) and s.transform == null and s.translate == null and (s.direction orelse .ltr) == .ltr and
        (s.float orelse .none) == .none and (s.clear orelse .none) == .none and
        (s.overflow_x orelse .visible) == .visible and (s.overflow_y orelse .visible) == .visible and
        !s.hasColumns() and s.container_type == null and !contain.size and !contain.inline_size and s.aspect_ratio == null;
}
fn padding(p: ?css.PaddingLength) !u32 {
    const v = p orelse return 0;
    if (v != .px) return hold;
    return std.math.mul(u32, v.px, u) catch hold;
}
fn width(v: css.Width, basis: u32) !u32 {
    return switch (v) {
        .px => |x| std.math.mul(u32, x, u) catch hold,
        .percent => |p| @intCast((@as(u64, p) * basis) / 100),
        else => hold,
    };
}
fn margin(v: ?css.MarginLength) !?u32 {
    const x = v orelse return 0;
    return switch (x) {
        .auto => null,
        .px => |n| if (n >= 0 and n <= 32768) @as(u32, @intCast(n)) * u else hold,
        .px64 => |n| if (n >= 0) @intCast(n) else hold,
        else => hold,
    };
}
fn edge(comptime T: type, ph: ?T, logical: ?T) !?T {
    if (ph != null and logical != null and !std.meta.eql(ph.?, logical.?)) return hold;
    return ph orelse logical;
}
fn box(offered: Span, s: *const css.Style) !Sized {
    if (!normal(s) or (s.border_width orelse 0) != 0) return hold;
    if (s.borders) |b| for (b.edges) |e| {
        if (e.width != 0 and e.style != .none and e.style != .hidden) return hold;
    };
    const p = try padding(try edge(css.PaddingLength, s.padding_left, s.padding_inline_start));
    const q = try padding(try edge(css.PaddingLength, s.padding_right, s.padding_inline_end));
    const m = try margin(try edge(css.MarginLength, s.margin_left, s.margin_inline_start));
    const n = try margin(try edge(css.MarginLength, s.margin_right, s.margin_inline_end));
    const margins = @as(u64, m orelse 0) + (n orelse 0);
    if (margins >= offered.width or @as(u64, p) + q >= offered.width - margins) return hold;
    const room = offered.width - @as(u32, @intCast(margins));
    const pad = p + q;
    const included = (s.box_sizing orelse .content_box) == .border_box;
    var w = if (s.width) |v| try width(v, offered.width) else room - if (included) @as(u32, 0) else pad;
    if (s.max_width) |v| w = @min(w, try width(v, offered.width));
    if (s.min_width) |v| w = @max(w, try width(v, offered.width));
    if (!included) w = std.math.add(u32, w, pad) catch return hold;
    if (w > room or w <= pad) return hold;
    const x = offered.x + (m orelse if (n == null) (room - w) / 2 else room - w);
    return .{ .x = x, .width = w, .content = .{ .x = x + p, .width = w - pad } };
}
fn line(v: ?css.Grid.Line) !grid.Line {
    return switch (v orelse .auto) {
        .auto => .auto,
        .line => |i| if (i > 0) .{ .positive = i } else hold,
        .span => |i| if (i > 0) .{ .span = i } else hold,
        .from_end => |i| if (i > 0) .{ .from_end = i } else hold,
        .named => hold,
    };
}
fn tracks(owner: *const css.Style, offered: Span, out: *[grid.max_tracks]grid.Slice) !usize {
    const cols = owner.grid_template_columns orelse return hold;
    const count = cols.expandedLen();
    if (cols.subgrid or cols.named_len != 0 or cols.auto_repeat != null or count == 0 or count > grid.max_tracks) return hold;
    var lengths: [grid.max_tracks]grid.Track = undefined;
    for (lengths[0..count], 0..) |*d, i| {
        const c = cols.trackAt(i);
        if (c.unit != .px64 or c.maximum != null or c.auto_track or c.minimum_is_auto or c.min_content_track) return hold;
        d.* = if (c.flex) |f| .{ .flex = .{ .minimum = .{ .px_64 = c.minimum }, .factor = f } } else .{ .fixed = .{ .px_64 = c.minimum } };
    }
    _ = try grid.sizeTracks(.{ .tracks = lengths[0..count], .available = offered.width, .gap = .{ .px_64 = owner.flexGridColumnGap() * u } }, out);
    return count;
}
const Cell = struct { selected: Resolved, area: Span, span: usize };
noinline fn gridChild(doc: dom.Document, r: Resolver, parent: *const Resolved, offered: Span, borrowed: bool, target: u16) !Cell {
    const s = &parent.computed.style;
    if (!normal(s) or s.display != .grid or s.grid_template_areas != null or s.grid_auto_columns != null or
        (s.grid_auto_flow orelse .row) != .row or (s.justify_content orelse .normal) != .normal or
        (s.justify_items orelse .normal) != .normal)
        return hold;
    const col = s.grid_template_columns orelse return hold;
    if (borrowed != col.subgrid) return hold;
    var slots: [grid.max_tracks]grid.Slice = undefined;
    const cols = if (borrowed) blk: {
        if (col.named_len != 0 or col.expandedLen() != 0) return hold;
        slots[0] = .{ .offset = 0, .size = offered.width };
        break :blk @as(usize, 1);
    } else try tracks(s, offered, &slots);
    var rows: usize = 0;
    if (s.grid_template_rows) |a| {
        if (a.subgrid or a.auto_repeat != null or a.named_len != 0) return hold;
        rows = a.expandedLen();
    }
    var authored: [32]grid.AuthoredLines = undefined;
    var count: usize = 0;
    var selected: ?usize = null;
    var held: Resolved = undefined;
    const first = @as(usize, parent.index) + 1;
    for (doc.nodes[first..], first..) |node, i| {
        const up = node.parent orelse break;
        if (up < parent.index) break;
        if (up != parent.index) continue;
        if (node.kind == .text) {
            if (std.mem.trim(u8, node.value, " \t\r\n\x0c").len != 0) return hold;
            continue;
        }
        const current = try r.at(r.ctx, @intCast(i), &parent.computed);
        const cs = &current.computed.style;
        if (current.index != i or current.generated) return hold;
        if (cs.display == .none or (cs.position orelse css.Position.static).outOfFlow()) continue;
        if (count == authored.len or (cs.order orelse 0) != 0 or (cs.justify_self orelse .auto) != .auto) return hold;
        if (i == target) {
            selected = count;
            held = current;
        }
        authored[count] = .{ .row_start = try line(cs.grid_row_start), .row_end = try line(cs.grid_row_end), .column_start = try line(cs.grid_column_start), .column_end = try line(cs.grid_column_end) };
        count += 1;
    }
    const n = selected orelse return hold;
    var items: [32]grid.Item = undefined;
    const leads = try grid.canonicalAuthored(rows, cols, authored[0..count], items[0..count]);
    if (leads.columns != 0 or leads.rows != 0) return hold;
    const placed = try grid.locateGrowing(rows, cols, items[0..count], .row_sparse, .{ .rows = true });
    if (placed.columns != cols) return hold;
    const start = placed.cells[n].column;
    const span = items[n].column_span;
    if (span == 0 or start + span > cols) return hold;
    const end = slots[start + span - 1];
    return .{ .selected = held, .area = .{ .x = offered.x + slots[start].offset, .width = end.offset + end.size - slots[start].offset }, .span = span };
}

pub noinline fn prepare(scratch: std.mem.Allocator, doc: dom.Document, r: Resolver, source: u16, parent: roster_api.Parent, parent_style: *const css.Style, viewport: u32, optional: ?Sizer) !Proof {
    if (doc.nodes.len == 0 or source >= doc.nodes.len or doc.nodes[source].parent != parent.node or
        parent.plan_source != @as(u32, parent.node) + 1 or viewport == 0 or viewport > layout.max_viewport_axis * u or
        !dom.eq(doc.nodes[0].value, "html")) return hold;
    var route: [64]u16 = undefined;
    var length: usize = 0;
    var at = source;
    while (at != 0) {
        if (length == route.len or doc.nodes[at].kind != .element) return hold;
        route[length] = at;
        length += 1;
        const up = doc.nodes[at].parent orelse return hold;
        if (up >= at) return hold;
        at = up;
    }
    var current = try r.at(r.ctx, 0, &.{});
    if (current.index != 0 or current.generated) return hold;
    var here = try box(.{ .x = 0, .width = viewport }, &current.computed.style);
    var borrowed = false;
    while (length > 0) {
        length -= 1;
        const id = route[length];
        var next: Resolved = undefined;
        var area = here.content;
        var span: usize = 0;
        if (current.computed.style.display == .grid) {
            const cell = try gridChild(doc, r, &current, here.content, borrowed, id);
            next = cell.selected;
            area = cell.area;
            span = cell.span;
        } else {
            if (borrowed or (current.computed.style.display orelse .block) != .block) return hold;
            next = try r.at(r.ctx, id, &current.computed);
        }
        if (next.index != id or next.generated) return hold;
        const style = &next.computed.style;
        const display = style.display orelse .block;
        if (display != .grid and display != .block) return hold;
        borrowed = if (style.grid_template_columns) |c| c.subgrid else false;
        if (borrowed and (span != 1 or display != .grid)) return hold;
        here = try box(area, style);
        if (borrowed and (here.content.width != area.width or here.content.x != area.x)) return hold;
        if (length == 0 and current.index != parent.node) return hold;
        current = next;
    }
    if (current.index != source or borrowed) return hold;

    const Children = struct {
        doc: dom.Document,
        r: Resolver,
        root: *const Resolved,
        noinline fn read(raw: *const anyopaque, node: u16) !roster_api.Winner {
            const self: *const @This() = @ptrCast(@alignCast(raw));
            if (node >= self.doc.nodes.len or node <= self.root.index) return hold;
            const up = self.doc.nodes[node].parent orelse return hold;
            var v: Resolved = undefined;
            const owner = if (up == self.root.index) self.root else child: {
                if (self.doc.nodes[up].parent != self.root.index) return hold;
                v = try self.r.at(self.r.ctx, up, &self.root.computed);
                if (v.index != up or v.generated) return hold;
                break :child &v;
            };
            const c = try self.r.at(self.r.ctx, node, &owner.computed);
            return .{ .node = c.index, .style = c.computed.style, .generated = c.generated };
        }
    };
    const children: Children = .{ .doc = doc, .r = r, .root = &current };
    const cascade: roster_api.Cascade = .{ .ctx = &children, .winner = Children.read };
    const roster = try roster_api.stage(doc, parent, source, current.computed.style, parent_style.*, cascade);
    var proof: Proof = .{ .owner = source, .parent = parent, .x = here.content.x, .width = here.content.width, .leading = undefined, .count = roster.len, .members = undefined };
    proof.leading = try roster_api.queryInline(&roster, doc, .{ .owner = source, .parent = parent, .inline_size = proof.width }, cascade, &proof.members);
    if (optional) |next| {
        const material = try scratch.create(Natural);
        defer scratch.destroy(material);
        material.solve_tape = null;
        material.ordered_prose = @splat(null);
        if (next.measure(next.ctx, doc, &current, &roster, cascade, &proof, material)) {
            proof.natural = .{ .measured = material.* };
        } else |e| {
            if (e == error.OutOfMemory) return e;
            proof.natural = .{ .held = @errorName(e) };
        }
    }
    return proof;
}
