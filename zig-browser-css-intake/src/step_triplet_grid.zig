//! Isolated pinned-Chromium geometry for an explicit auto + five equal
//! minmax(0, 1fr) columns and ordinary sparse row placement of a checked
//! repeating three-role source sequence. All numbers are 1/64 CSS px.
//! Contributions come from caller-owned formatting at the exact span width.
const std = @import("std");

pub const Mode = enum { adjacent, full_tail };
pub const Role = enum { badge, description, code };
pub const Margins = struct { start: u32 = 0, end: u32 = 0, before: u32 = 0, after: u32 = 0 };
pub const Lines = union(enum) { auto, span: u8, full };
pub const Source = struct {
    id: u32,
    role: Role,
    authored: Lines = .auto,
    margins: Margins = .{},
    /// Real intrinsic contribution of the non-spanning badge wrapper.
    /// Measure its own border-box child through the caller, not the grid area.
    badge_intrinsic_inline: ?u32 = null,
};
pub const Rect = struct { x: u32, y: u32, width: u32, height: u32 };
pub const Item = struct { source_id: u32, area: Rect, used: Rect };
pub const Grid = struct { inline_size: u32, column_gap: u32, row_gap: u32, mode: Mode };
pub const Result = struct { block_size: u32, auto_track: u32 };
pub const Measure = struct { ctx: *const anyopaque, at: *const fn (*const anyopaque, Source, u32) ?u32 };
pub const Error = error{ Capacity, UnprovedPlacement, UnprovedTrack, MissingMeasurement, GeometryOverflow };
const max_items: usize = 18;
const max: u32 = 32768 * 64;

fn plus(a: u32, b: u32) Error!u32 {
    const n = @as(u64, a) + b;
    if (n > max) return error.GeometryOverflow;
    return @intCast(n);
}

fn box(source: Source, area: Rect) Error!Item {
    const m = source.margins;
    const inline_edges = try plus(m.start, m.end);
    const block = try plus(m.before, m.after);
    if (inline_edges >= area.width or block >= area.height) return error.UnprovedTrack;
    return .{
        .source_id = source.id,
        .area = area,
        .used = .{ .x = try plus(area.x, m.start), .y = try plus(area.y, m.before), .width = area.width - inline_edges, .height = area.height - block },
    };
}

fn outerBlock(source: Source, area_width: u32, measure: Measure) Error!u32 {
    const m = source.margins;
    const inline_edges = try plus(m.start, m.end);
    if (inline_edges >= area_width) return error.UnprovedTrack;
    const h = measure.at(measure.ctx, source, area_width - inline_edges) orelse return error.MissingMeasurement;
    if (h == 0) return error.MissingMeasurement;
    return plus(h, try plus(m.before, m.after));
}

pub fn format(g: Grid, members: []const Source, measure: Measure, output: []Item) Error!Result {
    if (members.len == 0 or members.len > max_items or output.len < members.len) return error.Capacity;
    if (members.len % 3 != 0 or g.column_gap > max / 5 or g.row_gap > max or g.inline_size > max)
        return error.UnprovedPlacement;
    var intrinsic: u32 = 0;
    var last: u32 = 0;
    for (members, 0..) |m, i| {
        if (m.id <= last) return error.UnprovedPlacement;
        last = m.id;
        switch (i % 3) {
            0 => {
                if (m.role != .badge or m.authored != .auto or !std.meta.eql(m.margins, Margins{})) return error.UnprovedPlacement;
                const w = m.badge_intrinsic_inline orelse return error.MissingMeasurement;
                if (w == 0) return error.MissingMeasurement;
                intrinsic = @max(intrinsic, w);
            },
            1 => {
                const expected: u8 = if (g.mode == .adjacent) 2 else 5;
                if (m.role != .description or m.authored != .span or m.authored.span != expected or
                    m.badge_intrinsic_inline != null or !std.meta.eql(m.margins, Margins{}))
                    return error.UnprovedPlacement;
            },
            2 => {
                if (m.role != .code or m.badge_intrinsic_inline != null) return error.UnprovedPlacement;
                if (g.mode == .adjacent) {
                    if (m.authored != .span or m.authored.span != 3 or !std.meta.eql(m.margins, Margins{})) return error.UnprovedPlacement;
                } else if (m.authored != .full or g.row_gap != 0) return error.UnprovedPlacement;
            },
            else => unreachable,
        }
    }
    const fixed = try plus(intrinsic, g.column_gap * 5);
    if (fixed >= g.inline_size) return error.UnprovedTrack;
    const room = g.inline_size - fixed;
    var auto = intrinsic;
    var desc: u32 = undefined;
    var code: u32 = undefined;
    switch (g.mode) {
        .adjacent => {
            // On the pinned path percentages are not involved: widen the
            // already rounded equal f32 step before truncating each edge.
            const f: f32 = @as(f32, @floatFromInt(room)) / 5.0;
            const edge2: u32 = @intFromFloat(@floor(@as(f64, f) * 2.0));
            const edge5: u32 = @intFromFloat(@floor(@as(f64, f) * 5.0));
            if (edge2 == 0 or edge2 >= edge5 or edge5 > room or room - edge5 > 1) return error.UnprovedTrack;
            auto = try plus(auto, room - edge5);
            desc = try plus(edge2, g.column_gap);
            code = try plus(edge5 - edge2, g.column_gap * 2);
        },
        .full_tail => {
            // No admitted member reads intermediate fractional edges in
            // this variant. Keep their total trailing scope truthful.
            desc = g.inline_size - intrinsic - g.column_gap;
            code = g.inline_size;
        },
    }
    const start_description = try plus(auto, g.column_gap);
    const start_code = if (g.mode == .adjacent) try plus(try plus(start_description, desc), g.column_gap) else 0;
    if (try plus(start_code, code) != g.inline_size or try plus(start_description, desc) > g.inline_size)
        return error.UnprovedTrack;

    var y: u32 = 0;
    var staged: [max_items]Item = undefined;
    var i: usize = 0;
    while (i < members.len) : (i += 3) {
        const badge_height = try outerBlock(members[i], auto, measure);
        const desc_height = try outerBlock(members[i + 1], desc, measure);
        const code_height = try outerBlock(members[i + 2], code, measure);
        const row = @max(badge_height, desc_height, if (g.mode == .adjacent) code_height else 0);
        staged[i] = try box(members[i], .{ .x = 0, .y = y, .width = auto, .height = row });
        staged[i + 1] = try box(members[i + 1], .{ .x = start_description, .y = y, .width = desc, .height = row });
        staged[i + 2] = try box(members[i + 2], .{ .x = start_code, .y = if (g.mode == .adjacent) y else try plus(y, row), .width = code, .height = if (g.mode == .adjacent) row else code_height });
        y = try plus(y, row);
        if (g.mode == .full_tail) y = try plus(y, code_height);
        if (i + 3 < members.len) y = try plus(y, g.row_gap);
    }
    @memcpy(output[0..members.len], staged[0..members.len]);
    return .{ .auto_track = auto, .block_size = y };
}
