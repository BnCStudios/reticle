const std = @import("std");
const style = @import("style.zig");
const box = @import("box.zig");
const sizing = @import("sizing.zig");

const TrackSize = style.TrackSize;
const LayoutError = box.LayoutError;
const TrackBreadth = style.TrackBreadth;

/// A line with a name. Lines count from 0.
pub const NamedLine = struct { name: []const u8, line: u32 };

/// The value of `grid-template-columns` or `grid-template-rows`.
pub const Template = struct {
    tracks: []const TrackSize = &.{},
    names: []const NamedLine = &.{},
    /// Tracks of `tracks` that repeat as often as they fit.
    repeat_at: usize = 0,
    repeat_len: usize = 0,
    /// The names among `names` that appear with each repetition.
    repeated_names: Names = .{},
    /// Whether repeated tracks without items take no space.
    collapses: bool = false,

    const Names = struct { start: usize = 0, end: usize = 0 };

    pub fn deinit(self: Template, allocator: std.mem.Allocator) void {
        allocator.free(self.tracks);
        allocator.free(self.names);
    }

    /// How large a grid is or may be, which tells how often its tracks repeat (CSS Grid 7.2.3.2).
    pub const Room = struct {
        /// The size, or the largest one if that is all that is known.
        most: f32 = style.indefinite,
        /// What to fill if there is no such limit.
        least: f32 = 0,
    };

    /// How often the repeated tracks fit into `room`, or fill the least of it, and at least once.
    pub fn repeats(self: *const Template, room: Room, gap: f32) usize {
        if (self.repeat_len == 0) return 1;
        const most = @max(1, (box.max_grid_tracks -| (self.tracks.len - self.repeat_len)) / self.repeat_len);
        const has_limit = std.math.isFinite(room.most);
        const space = if (has_limit) room.most else room.least;
        if (!std.math.isFinite(space)) return 1;
        var others: f32 = 0;
        var repeated: f32 = 0;
        for (self.tracks, 0..) |track, i| {
            const size = knownSize(track, space) + gap;
            if (i >= self.repeat_at and i < self.repeat_at + self.repeat_len) repeated += size else others += size;
        }
        // Chrome treats a repeated track as at least one pixel wide.
        const wanted = (space + gap - others) / @max(repeated, 1);
        const count = if (has_limit) @floor(wanted + 0.001) else @ceil(wanted - 0.001);
        return if (count < 1) 1 else @intFromFloat(@min(count, @as(f32, @floatFromInt(most))));
    }

    /// Names of lines in their order: those before the repeated tracks, in them or after them.
    pub const Group = struct {
        names: []const NamedLine,
        /// How often the group appears, each time `step` lines later.
        times: usize = 1,
        step: usize = 0,
        shift: usize = 0,
    };

    pub fn nameGroups(self: *const Template, count: usize) [3]Group {
        const inside = self.repeated_names;
        return .{
            .{ .names = self.names[0..inside.start] },
            .{ .names = self.names[inside.start..inside.end], .times = count, .step = self.repeat_len },
            .{ .names = self.names[inside.end..], .shift = if (self.repeat_len > 0) (count - 1) * self.repeat_len else 0 },
        };
    }
};

/// A named rectangle of `grid-template-areas`, in lines that count from 0.
pub const Area = struct {
    name: []const u8,
    row: u32,
    col: u32,
    row_end: u32,
    col_end: u32,
};

/// The grid of a container as its style describes it.
pub const Grid = struct {
    columns: Template = .{},
    rows: Template = .{},
    /// The sizes that implicit tracks take in turn.
    auto_columns: []const TrackSize = &.{},
    auto_rows: []const TrackSize = &.{},
    areas: []const Area = &.{},
    area_columns: usize = 0,
    area_rows: usize = 0,
};

/// Parses a list of tracks in `px`, `%` and `fr`. Tracks of `repeat(auto-fill, ...)` appear once.
pub fn parseTrackList(allocator: std.mem.Allocator, spec: []const u8) LayoutError![]TrackSize {
    const template = try parseTemplate(allocator, spec, .{});
    allocator.free(template.names);
    return @constCast(template.tracks);
}

/// Turns a length in any other unit, or a calculation, into a track size.
pub const Lengths = struct {
    ctx: ?*anyopaque = null,
    resolve_fn: *const fn (ctx: ?*anyopaque, text: []const u8) error{OutOfMemory}!?style.Length = unknown,

    fn unknown(_: ?*anyopaque, _: []const u8) error{OutOfMemory}!?style.Length {
        return null;
    }
};

/// The names in the result point into `spec`.
pub fn parseTemplate(allocator: std.mem.Allocator, spec: []const u8, lengths: Lengths) LayoutError!Template {
    var parser: Parser = .{ .allocator = allocator, .lengths = lengths };
    defer parser.tracks.deinit(allocator);
    defer parser.names.deinit(allocator);
    try parser.list(spec, true);

    const tracks = try parser.tracks.toOwnedSlice(allocator);
    errdefer allocator.free(tracks);
    return .{
        .tracks = tracks,
        .names = try parser.names.toOwnedSlice(allocator),
        .repeat_at = parser.repeat_at,
        .repeat_len = parser.repeat_len,
        .repeated_names = parser.repeated_names,
        .collapses = parser.collapses,
    };
}

const Parser = struct {
    allocator: std.mem.Allocator,
    lengths: Lengths,
    tracks: std.ArrayList(TrackSize) = .empty,
    names: std.ArrayList(NamedLine) = .empty,
    repeat_at: usize = 0,
    repeat_len: usize = 0,
    repeated_names: Template.Names = .{},
    collapses: bool = false,

    fn list(self: *Parser, spec: []const u8, may_repeat: bool) LayoutError!void {
        var i: usize = 0;
        while (true) {
            while (i < spec.len and isSpace(spec[i])) i += 1;
            if (i >= spec.len) return;
            if (spec[i] == '[') {
                const end = std.mem.findScalarPos(u8, spec, i, ']') orelse return error.InvalidTrackSpec;
                var names = std.mem.tokenizeAny(u8, spec[i + 1 .. end], " \t\r\n");
                while (names.next()) |name| try self.names.append(self.allocator, .{ .name = name, .line = @intCast(self.tracks.items.len) });
                i = end + 1;
                continue;
            }
            const token = nextTopLevelToken(spec, &i) orelse return error.InvalidTrackSpec;
            if (startsWithIgnoreCase(token, "repeat(")) {
                if (!may_repeat or token[token.len - 1] != ')') return error.InvalidTrackSpec;
                try self.repeat(token["repeat(".len .. token.len - 1]);
            } else {
                if (self.tracks.items.len >= box.max_grid_tracks) return;
                try self.tracks.append(self.allocator, try self.track(token) orelse return error.InvalidTrackSpec);
            }
        }
    }

    fn repeat(self: *Parser, args: []const u8) LayoutError!void {
        const comma = findTopLevelComma(args) orelse return error.InvalidTrackSpec;
        const count = std.mem.trim(u8, args[0..comma], " \t\r\n");
        const at = self.tracks.items.len;
        const fits = std.ascii.eqlIgnoreCase(count, "auto-fit");
        if (fits or std.ascii.eqlIgnoreCase(count, "auto-fill")) {
            if (self.repeat_len > 0) return error.InvalidTrackSpec;
            const first_name = self.names.items.len;
            try self.list(args[comma + 1 ..], false);
            self.repeated_names = .{ .start = first_name, .end = self.names.items.len };
            self.repeat_at = at;
            self.repeat_len = self.tracks.items.len - at;
            self.collapses = fits;
            if (self.repeat_len == 0) return error.InvalidTrackSpec;
            return;
        }
        const times = std.fmt.parseInt(u32, count, 10) catch return error.InvalidTrackSpec;
        if (times == 0) return error.InvalidTrackSpec;
        for (0..times) |_| {
            const before = self.tracks.items.len;
            // A list that is too long ends early.
            if (before >= box.max_grid_tracks) return;
            try self.list(args[comma + 1 ..], false);
            if (self.tracks.items.len == before) return error.InvalidTrackSpec;
        }
    }

    fn track(self: *Parser, raw: []const u8) LayoutError!?TrackSize {
        if (startsWithIgnoreCase(raw, "minmax(") and raw[raw.len - 1] == ')') {
            const args = raw["minmax(".len .. raw.len - 1];
            const comma = findTopLevelComma(args) orelse return null;
            const min = try self.breadth(args[0..comma]) orelse return null;
            const max = try self.breadth(args[comma + 1 ..]) orelse return null;
            return if (min == .fr) null else .{ .minmax = .{ .min = min, .max = max } };
        }
        if (startsWithIgnoreCase(raw, "fit-content(") and raw[raw.len - 1] == ')') {
            const limit = try self.breadth(raw["fit-content(".len .. raw.len - 1]) orelse return null;
            return switch (limit) {
                .px, .pct, .calc => .{ .fit_content = limit },
                else => null,
            };
        }
        return switch (try self.breadth(raw) orelse return null) {
            inline else => |value, tag| @unionInit(TrackSize, @tagName(tag), value),
        };
    }

    fn breadth(self: *Parser, raw: []const u8) LayoutError!?TrackBreadth {
        if (parseTrackBreadth(raw)) |known| return known;
        return switch (try self.lengths.resolve_fn(self.lengths.ctx, std.mem.trim(u8, raw, " \t\r\n")) orelse return null) {
            .px => |v| if (v < 0) null else .{ .px = v },
            .pct => |v| if (v < 0) null else .{ .pct = v },
            .calc => |c| .{ .calc = c },
            else => null,
        };
    }
};

/// Reads the strings of `grid-template-areas` into `out`. False if they are not rectangles.
pub fn parseAreas(allocator: std.mem.Allocator, text: []const u8, out: *Grid) LayoutError!bool {
    var areas: std.ArrayList(Area) = .empty;
    defer areas.deinit(allocator);
    var by_name: std.StringHashMapUnmanaged(usize) = .empty;
    defer by_name.deinit(allocator);
    var row: u32 = 0;
    var width: ?u32 = null;
    var i: usize = 0;
    while (std.mem.findAnyPos(u8, text, i, "\"'")) |open| : (row += 1) {
        const close = std.mem.findScalarPos(u8, text, open + 1, text[open]) orelse return false;
        i = close + 1;
        if (row >= box.max_grid_tracks) return false;
        var cells = std.mem.tokenizeAny(u8, text[open + 1 .. close], " \t\r\n");
        var col: u32 = 0;
        while (cells.next()) |name| : (col += 1) {
            if (col >= box.max_grid_tracks) return false;
            if (std.mem.trim(u8, name, ".").len == 0) continue;
            const known = try by_name.getOrPut(allocator, name);
            if (!known.found_existing) {
                known.value_ptr.* = areas.items.len;
                try areas.append(allocator, .{ .name = name, .row = row, .col = col, .row_end = row + 1, .col_end = col + 1 });
                continue;
            }
            const area = &areas.items[known.value_ptr.*];
            if (area.row == row) {
                if (area.col_end != col) return false;
                area.col_end += 1;
            } else {
                if (col < area.col or col >= area.col_end or row > area.row_end) return false;
                if (col == area.col) {
                    if (area.row_end != row) return false;
                    area.row_end += 1;
                } else if (area.row_end != row + 1) return false;
            }
        }
        if (width orelse col != col or col == 0) return false;
        width = col;
        // An area that goes on in this row does so over its whole width.
        for (areas.items) |area| {
            if (area.row < row and area.row_end == row + 1 and !rowHas(text[open + 1 .. close], area)) return false;
        }
    }
    if (row == 0) return false;
    out.areas = try areas.toOwnedSlice(allocator);
    out.area_columns = width.?;
    out.area_rows = row;
    return true;
}

fn rowHas(row: []const u8, area: Area) bool {
    var cells = std.mem.tokenizeAny(u8, row, " \t\r\n");
    var col: u32 = 0;
    while (cells.next()) |name| : (col += 1) {
        if (col >= area.col and col < area.col_end and !std.mem.eql(u8, name, area.name)) return false;
    }
    return true;
}

/// The largest size that a track says, or else the least one.
fn knownSize(track: TrackSize, space: f32) f32 {
    return switch (track) {
        .px => |v| sizing.sanitizeNonNeg(v),
        .pct => |p| sizing.sanitizeNonNeg(space * p * 0.01),
        .calc => |c| sizing.sanitizeNonNeg(c.eval(c, space) orelse 0),
        .minmax => |mm| @max(knownBreadth(mm.min, space), knownBreadth(mm.max, space)),
        else => 0,
    };
}

fn knownBreadth(breadth: TrackBreadth, space: f32) f32 {
    return switch (breadth) {
        .px => |v| sizing.sanitizeNonNeg(v),
        .pct => |p| sizing.sanitizeNonNeg(space * p * 0.01),
        .calc => |c| sizing.sanitizeNonNeg(c.eval(c, space) orelse 0),
        else => 0,
    };
}

fn nextTopLevelToken(spec: []const u8, pos: *usize) ?[]const u8 {
    const start = pos.*;
    var depth: usize = 0;
    var i = start;
    while (i < spec.len) : (i += 1) {
        const c = spec[i];
        if (c == '(') {
            depth += 1;
        } else if (c == ')') {
            if (depth == 0) return null;
            depth -= 1;
        } else if (depth == 0 and (isSpace(c) or c == '[')) {
            break;
        }
    }
    if (depth != 0) return null;
    pos.* = i;
    return spec[start..i];
}

fn findTopLevelComma(s: []const u8) ?usize {
    var depth: usize = 0;
    for (s, 0..) |c, idx| {
        if (c == '(') {
            depth += 1;
        } else if (c == ')') {
            if (depth > 0) depth -= 1;
        } else if (c == ',' and depth == 0) {
            return idx;
        }
    }
    return null;
}

fn parseTrackBreadth(raw: []const u8) ?TrackBreadth {
    const t = std.mem.trim(u8, raw, " \t\r\n");
    if (t.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(t, "auto")) return .auto;
    if (std.ascii.eqlIgnoreCase(t, "min-content")) return .min_content;
    if (std.ascii.eqlIgnoreCase(t, "max-content")) return .max_content;
    if (endsWithIgnoreCase(t, "fr")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 2]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .fr = v };
    }
    if (endsWithIgnoreCase(t, "px")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 2]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .px = v };
    }
    if (std.mem.endsWith(u8, t, "%")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 1]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .pct = v };
    }
    const v = std.fmt.parseFloat(f32, t) catch return null;
    if (!std.math.isFinite(v) or v < 0) return null;
    return .{ .px = v };
}

fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\r' or c == '\n';
}

fn startsWithIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (haystack.len < needle.len) return false;
    return std.ascii.eqlIgnoreCase(haystack[0..needle.len], needle);
}

fn endsWithIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (haystack.len < needle.len) return false;
    return std.ascii.eqlIgnoreCase(haystack[haystack.len - needle.len ..], needle);
}
