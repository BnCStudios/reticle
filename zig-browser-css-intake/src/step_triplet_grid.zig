//! Isolated pinned-Chromium geometry for an explicit auto + five equal
//! minmax(0, 1fr) columns and ordinary sparse row placement of a checked
//! repeating three-role source sequence. All numbers are 1/64 CSS px.
//! Contributions come from caller-owned formatting at the exact span width.
const std = @import("std");
const layout = @import("layout");
const grid_tracks = layout.grid;
const grouped = layout.grouped_grid_flow;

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

const Callback = struct {
    source: []const Source,
    inner: Measure,
    capture: ?*Replay = null,

    fn at(ctx: *const anyopaque, i: usize, inline_offer: u32) ?u32 {
        const self: *const Callback = @ptrCast(@alignCast(ctx));
        const height = self.inner.at(self.inner.ctx, self.source[i], inline_offer) orelse return null;
        if (self.capture) |capture| {
            if (!capture.record(i, self.source[i].id, inline_offer, height)) return null;
        }
        return height;
    }
};

const Authored = struct { leading: u32, sets: []const u8, items: [max_items]grouped.Item = undefined };
pub const InlineItem = struct { source_id: u32, area_x: u32, area_width: u32, used_x: u32, used_width: u32 };
fn input(g: Grid, members: []const Source) Error!Authored {
    if (members.len == 0 or members.len > max_items) return error.Capacity;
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
    const sets: []const u8 = if (g.mode == .adjacent) &.{ 2, 3 } else &.{5};
    var authored: Authored = .{ .leading = intrinsic, .sets = sets };
    for (members, authored.items[0..members.len]) |source, *out| {
        const lines: grid_tracks.AuthoredLines = switch (source.authored) {
            .auto => .{},
            .span => |n| .{ .column_start = .{ .span = n }, .column_end = .{ .span = n } },
            .full => .{ .column_start = .{ .positive = 1 }, .column_end = .{ .from_end = 1 } },
        };
        out.* = .{
            .lines = lines,
            .margin_inline = try plus(source.margins.start, source.margins.end),
            .margin_block = try plus(source.margins.before, source.margins.after),
        };
    }
    return authored;
}

pub fn offerInline(g: Grid, members: []const Source, output: []InlineItem) Error!u32 {
    if (output.len < members.len) return error.Capacity;
    const authored = try input(g, members);
    var areas: [max_items]grouped.InlineOffer = undefined;
    const leading = grouped.offerInline(g.inline_size, g.column_gap, authored.leading, authored.sets, authored.items[0..members.len], &areas) catch return error.UnprovedTrack;
    var staged: [max_items]InlineItem = undefined;
    for (members, areas[0..members.len], staged[0..members.len]) |m, a, *slot| slot.* = .{ .source_id = m.id, .area_x = a.x, .area_width = a.width, .used_x = try plus(a.x, m.margins.start), .used_width = a.content };
    @memcpy(output[0..members.len], staged[0..members.len]);
    return leading;
}

pub fn format(g: Grid, members: []const Source, measure: Measure, output: []Item) Error!Result {
    return formatMeasured(g, members, measure, output, null);
}

fn formatMeasured(g: Grid, members: []const Source, measure: Measure, output: []Item, capture: ?*Replay) Error!Result {
    if (output.len < members.len) return error.Capacity;
    const authored = try input(g, members);
    const cb: Callback = .{ .source = members, .inner = measure, .capture = capture };
    var areas: [max_items]grid_tracks.Rect = undefined;
    const result = grouped.format(g.inline_size, g.column_gap, g.row_gap, authored.leading, authored.sets, authored.items[0..members.len], .{
        .ctx = &cb,
        .at = Callback.at,
    }, &areas) catch |err| return switch (err) {
        error.MissingMeasurement => error.MissingMeasurement,
        error.ExtentLimit => error.GeometryOverflow,
        error.Capacity => error.Capacity,
        else => error.UnprovedTrack,
    };
    if (result.height > max) return error.GeometryOverflow;
    var staged: [max_items]Item = undefined;
    for (members, areas[0..members.len], staged[0..members.len]) |source, area, *out| out.* = try box(source, .{
        .x = area.x,
        .y = area.y,
        .width = area.width,
        .height = area.height,
    });
    @memcpy(output[0..members.len], staged[0..members.len]);
    return .{ .auto_track = result.first_track_width, .block_size = result.height };
}

/// Intrinsic contributions recorded during the genuine Grid solve,
/// indexed by original direct source, not by the final painted box.
/// Holding this tape doesn't authorize a different offer or any skip.
pub const Replay = struct {
    const Measurement = struct { source: u32, inline_size: u32, natural_block: u32 };

    style: Grid,
    source: [max_items]Source = undefined,
    measured: [max_items]Measurement = undefined,
    count: usize = 0,
    ordered: usize = 0,
    usable: bool = false,

    pub fn begin(self: *Replay, style: Grid, source: []const Source) Error!void {
        if (source.len == 0 or source.len > self.source.len) return error.Capacity;
        self.style = style;
        self.count = source.len;
        self.ordered = 0;
        self.usable = false;
        @memcpy(self.source[0..source.len], source);
    }

    fn record(self: *Replay, index: usize, source: u32, width: u32, natural: u32) bool {
        if (index >= self.count or index != self.ordered or source != self.source[index].id or width == 0 or natural == 0)
            return false;
        self.measured[index] = .{ .source = source, .inline_size = width, .natural_block = natural };
        self.ordered += 1;
        return true;
    }

    fn take(raw: *const anyopaque, source: Source, width: u32) ?u32 {
        const read: *Replay.Cursor = @ptrCast(@alignCast(@constCast(raw)));
        if (read.next >= read.tape.count) return null;
        const given = read.tape.measured[read.next];
        if (source.id != given.source or width != given.inline_size) return null;
        read.next += 1;
        return given.natural_block;
    }

    const Cursor = struct { tape: *const Replay, next: usize = 0 };

    /// Repeat native track placement only at the identical actual
    /// containing offer. A changed width requires real new text/PRE
    /// formatting; neither saved visual geometry nor old widths are input.
    pub noinline fn solve(self: *const Replay, actual_inline: u32, output: []Item) Error!Result {
        if (!self.usable or self.count != self.ordered or self.style.inline_size != actual_inline or output.len != self.count)
            return error.MissingMeasurement;
        var cursor: Cursor = .{ .tape = self };
        const result = try format(self.style, self.source[0..self.count], .{ .ctx = &cursor, .at = take }, output);
        if (cursor.next != self.count) return error.MissingMeasurement;
        return result;
    }
};

pub noinline fn formatOwned(g: Grid, members: []const Source, measure: Measure, output: []Item, tape: *Replay) Error!Result {
    try tape.begin(g, members);
    const result = try formatMeasured(g, members, measure, output, tape);
    if (tape.ordered != members.len) return error.MissingMeasurement;
    tape.usable = true;
    return result;
}

test "native mixed grid retains measured wrap and pane height at the actual offer only" {
    const Demo = struct {
        fn measure(raw: *const anyopaque, src: Source, width: u32) ?u32 {
            const mode: *const bool = @ptrCast(@alignCast(raw));
            if (mode.* and src.id == 7) return null;
            return switch (src.role) {
                .badge => 512,
                .description => if (width >= 1600) 640 else 1280,
                .code => 1920,
            };
        }
    };
    const style: Grid = .{ .inline_size = 7200, .column_gap = 64, .row_gap = 128, .mode = .adjacent };
    const source = [_]Source{
        .{ .id = 5, .role = .badge, .badge_intrinsic_inline = 512 },
        .{ .id = 6, .role = .description, .authored = .{ .span = 2 } },
        .{ .id = 7, .role = .code, .authored = .{ .span = 3 } },
    };
    const fine = false;
    var tape: Replay = undefined;
    var initial: [3]Item = undefined;
    const measured = try formatOwned(style, &source, .{ .ctx = &fine, .at = Demo.measure }, &initial, &tape);
    var replay: [3]Item = undefined;
    const result = try tape.solve(7200, &replay);
    try std.testing.expectEqualDeep(measured, result);
    try std.testing.expectEqualDeep(initial, replay);
    try std.testing.expectError(error.MissingMeasurement, tape.solve(7201, &replay));
    var changed = tape;
    changed.measured[1].inline_size += 64;
    try std.testing.expectError(error.MissingMeasurement, changed.solve(7200, &replay));
    const missing = true;
    try std.testing.expectError(error.MissingMeasurement, formatOwned(style, &source, .{ .ctx = &missing, .at = Demo.measure }, &initial, &tape));
    try std.testing.expectError(error.MissingMeasurement, tape.solve(7200, &replay));
}
