//! Narrow native geometry authority for the owned Steps Grid. Layout
//! consumes exact CSS winners and a real allocated width, never the URL,
//! fixture geometry or a known viewport as an inline size.
const css = @import("cascade");
const source = @import("step_outer_source.zig");
const grid = @import("step_triplet_grid.zig");
const badge = @import("step_live_badge.zig");
const std = @import("std");

pub const Reader = struct {
    ctx: *const anyopaque,
    computed: *const fn (*const anyopaque, u16) ?css.Computed,
};
pub const Error = grid.Error || error{UnprovedLiveStepStyle};
pub const Proof = struct {
    generation: u64,
    owner: source.Interval,
    mode: grid.Mode,
    col_gap: u32,
    row_gap: u32,
    members: [18]grid.Source,
    pub const Request = struct {
        generation: u64,
        source: source.Interval,
        role: grid.Role,
        area_start_64: u32,
        area_width_64: u32,
        used_start_64: u32,
        used_width_64: u32,
    };

    /// Recovers real formatted spans with no block-size or paint emission.
    pub fn inlineRequests(self: *const Proof, roster: source.Roster, content_inline_64: u32, measured: [6]badge.Badge) Error![18]Request {
        if (self.generation == 0 or roster.len != 6 or !std.meta.eql(self.owner, roster.owner))
            return error.UnprovedLiveStepStyle;
        var members = self.members;
        var requests: [18]Request = undefined;
        for (roster.triplets, measured, 0..) |tr, b, i| {
            if (b.generation != self.generation or !std.meta.eql(b.source, tr.badge_wrap) or
                b.border_inline_64 == 0 or b.glyph_inline_64 == 0 or b.glyph_inline_64 > b.border_inline_64)
                return error.MissingMeasurement;
            members[i * 3].badge_intrinsic_inline = b.border_inline_64;
        }
        const layout = try grid.planInline(.{ .inline_size = content_inline_64, .column_gap = self.col_gap,
            .row_gap = self.row_gap, .mode = self.mode }, &members);
        for (roster.triplets, 0..) |tr, i| {
            const expected = [_]source.Interval{ tr.badge_wrap, tr.description, tr.code_wrap };
            for (members[i * 3 ..][0..3], expected, 0..) |member, interval, role| {
                if (member.id != @as(u32, interval.first) + 1 or (switch (member.role) {
                    .badge => @as(usize, 0), .description => @as(usize, 1), .code => @as(usize, 2),
                }) != role) return error.UnprovedLiveStepStyle;
                const trim = @as(u64, member.margins.start) + member.margins.end;
                const room = layout.widths[role];
                if (trim >= room or @as(u64, layout.starts[role]) + room > content_inline_64)
                    return error.UnprovedTrack;
                requests[i * 3 + role] = .{
                    .generation = self.generation,
                    .source = interval, .role = member.role,
                    .area_start_64 = layout.starts[role], .area_width_64 = room,
                    .used_start_64 = layout.starts[role] + member.margins.start,
                    .used_width_64 = room - @as(u32, @intCast(trim)),
                };
            }
        }
        return requests;
    }

    pub const Provider = struct {
        ctx: *const anyopaque,
        badge: *const fn (*const anyopaque, u64, u32) ?u32,
        measure: *const fn (*const anyopaque, u64, grid.Source, u32) ?u32,
    };
    const Call = struct { provider: Provider, generation: u64 };
    pub fn format(self: *const Proof, generation: u64, content_inline_64: u32, provider: Provider, out: *[18]grid.Item) Error!grid.Result {
        if (self.generation == 0 or self.generation != generation or content_inline_64 == 0)
            return error.UnprovedLiveStepStyle;
        var members = self.members;
        for (&members) |*member| if (member.role == .badge) {
            member.badge_intrinsic_inline = provider.badge(provider.ctx, generation, member.id) orelse return error.MissingMeasurement;
        };
        const context: Call = .{ .provider = provider, .generation = generation };
        const adapter = struct {
            fn size(raw: *const anyopaque, member: grid.Source, width: u32) ?u32 {
                const bound: *const Call = @ptrCast(@alignCast(raw));
                return bound.provider.measure(bound.provider.ctx, bound.generation, member, width);
            }
        };
        return grid.format(.{ .inline_size = content_inline_64, .column_gap = self.col_gap,
            .row_gap = self.row_gap, .mode = self.mode }, &members, .{ .ctx = &context, .at = adapter.size }, out);
    }
};
fn gridColumns(cols: css.Grid.List) bool {
    if (cols.expandedLen() != 6 or cols.named_len != 0 or cols.subgrid or cols.auto_repeat != null or !cols.trackAt(0).auto_track)
        return false;
    for (1..6) |i| {
        const t = cols.trackAt(i);
        if (t.unit != .px64 or t.minimum != 0 or t.flex != 1_000_000 or t.auto_track or t.min_content_track or
            t.minimum_is_auto or t.maximum != null)
            return false;
    }
    return true;
}
fn margin(m: ?css.MarginLength) ?u32 {
    const value = m orelse return 0;
    return switch (value) { .px => |v| if (v >= 0 and v <= 64) @as(u32, @intCast(v)) * 64 else null, else => null };
}
fn noMargins(s: css.Style) bool {
    return margin(s.margin_left) == @as(?u32, 0) and margin(s.margin_right) == @as(?u32, 0) and
        margin(s.margin_top) == @as(?u32, 0) and margin(s.margin_bottom) == @as(?u32, 0);
}
fn plainContentBox(s: css.Style) bool {
    for ([_]?css.PaddingLength{ s.padding_top, s.padding_right, s.padding_bottom, s.padding_left }) |p| if (p) |v| {
        if (v != .px or v.px != 0) return false;
    };
    if (s.borders) |b| for (b.edges) |edge| {
        if (edge.width != 0 or edge.style == .hidden) return false;
    };
    return (s.border_width orelse 0) == 0 and s.width == null and s.height == null and s.min_width == null and
        s.min_height == null and s.max_width == null and s.max_height == null and s.aspect_ratio == null and
        (s.overflow_x orelse .visible) == .visible and (s.overflow_y orelse .visible) == .visible;
}
fn passive(s: css.Style) bool {
    return (s.position orelse .static) == .static and (s.float orelse .none) == .none and s.transform == null and s.translate == null and
        (s.visibility orelse .visible) == .visible and (s.opacity orelse 1) == 1 and s.grid_row_start == null and s.grid_row_end == null and
        s.order == null and s.margin_inline_start == null and s.margin_inline_end == null and s.margin_block_start == null and s.margin_block_end == null;
}
pub fn capture(roster: source.Roster, generation: u64, host: css.Computed, read: Reader) Error!Proof {
    const s = host.style;
    if (generation == 0 or roster.len != 6 or !passive(s) or s.display != .grid or !noMargins(s) or !plainContentBox(s) or
        s.grid_template_rows != null or s.grid_auto_rows != null or s.grid_auto_columns != null or s.grid_template_areas != null or
        (s.grid_auto_flow orelse .row) != .row or !gridColumns(s.grid_template_columns orelse return error.UnprovedLiveStepStyle))
        return error.UnprovedLiveStepStyle;
    const col = s.flexGridColumnGap();
    const row = s.row_gap orelse 0;
    if (col != 24 or (row != 0 and row != 40)) return error.UnprovedLiveStepStyle;
    const mode: grid.Mode = if (row == 40) .adjacent else .full_tail;
    var member: [18]grid.Source = undefined;
    for (roster.triplets, 0..) |t, i| {
        const b = (read.computed(read.ctx, t.badge_wrap.first) orelse return error.UnprovedLiveStepStyle).style;
        const d = (read.computed(read.ctx, t.description.first) orelse return error.UnprovedLiveStepStyle).style;
        const c = (read.computed(read.ctx, t.code_wrap.first) orelse return error.UnprovedLiveStepStyle).style;
        if (!passive(b) or !passive(d) or !passive(c) or !noMargins(b) or !noMargins(d) or
            b.grid_column_start != null or b.grid_column_end != null)
            return error.UnprovedLiveStepStyle;
        const d1 = d.grid_column_start orelse return error.UnprovedLiveStepStyle;
        const d2 = d.grid_column_end orelse return error.UnprovedLiveStepStyle;
        const c1 = c.grid_column_start orelse return error.UnprovedLiveStepStyle;
        const c2 = c.grid_column_end orelse return error.UnprovedLiveStepStyle;
        const span: u8 = if (mode == .adjacent) 2 else 5;
        if (d1 != .span or d2 != .span or d1.span != span or d2.span != span) return error.UnprovedLiveStepStyle;
        if (mode == .adjacent) {
            if (c1 != .span or c2 != .span or c1.span != 3 or c2.span != 3 or !noMargins(c)) return error.UnprovedLiveStepStyle;
        } else if (c1 != .line or c2 != .from_end or c1.line != 1 or c2.from_end != 1) return error.UnprovedLiveStepStyle;
        member[i * 3] = .{ .id = @as(u32, t.badge_wrap.first) + 1, .role = .badge };
        member[i * 3 + 1] = .{ .id = @as(u32, t.description.first) + 1, .role = .description, .authored = .{ .span = d1.span } };
        member[i * 3 + 2] = .{ .id = @as(u32, t.code_wrap.first) + 1, .role = .code,
            .authored = if (mode == .adjacent) .{ .span = c1.span } else .full,
            .margins = .{ .start = margin(c.margin_left) orelse return error.UnprovedLiveStepStyle,
                .end = margin(c.margin_right) orelse return error.UnprovedLiveStepStyle,
                .before = margin(c.margin_top) orelse return error.UnprovedLiveStepStyle,
                .after = margin(c.margin_bottom) orelse return error.UnprovedLiveStepStyle } };
    }
    return .{ .generation = generation, .owner = roster.owner, .mode = mode, .col_gap = col * 64, .row_gap = row * 64, .members = member };
}
