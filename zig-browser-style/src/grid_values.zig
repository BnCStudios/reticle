//! Bounded specified Grid syntax. Unsupported forms never lower to another value.
const std = @import("std");
const space = " \t\n\r\x0c";
pub const Error = error{UnsupportedValue};
pub const Flow = enum {
    row,
    column,
    row_dense,
    column_dense,

    pub fn parse(raw: []const u8) Error!Flow {
        var tokens = std.mem.tokenizeAny(u8, raw, space);
        var axis: ?bool = null;
        var dense = false;
        while (tokens.next()) |token| {
            if (std.ascii.eqlIgnoreCase(token, "dense")) {
                if (dense) return error.UnsupportedValue;
                dense = true;
            } else {
                if (axis != null) return error.UnsupportedValue;
                axis = if (std.ascii.eqlIgnoreCase(token, "column")) true else if (std.ascii.eqlIgnoreCase(token, "row")) false else return error.UnsupportedValue;
            }
        }
        if (axis == null and !dense) return error.UnsupportedValue;
        return if (axis orelse false) (if (dense) .column_dense else .column) else (if (dense) .row_dense else .row);
    }
};
pub const AutoRepeat = struct { start: u8, len: u8, collapse: bool = false };
pub const Track = struct {
    unit: enum { px64, percent },
    minimum: u32,
    /// Millionths of one fr, or null for fixed tracks.
    flex: ?u32 = null,
    minimum_is_auto: bool = false,
    auto_track: bool = false,
    min_content_track: bool = false,
    maximum: ?u32 = null,
};
// Bounded ASCII custom identifier. Names are copied by value, never
// borrowed from the deferred var() buffer or inferred by hash alone.
pub const Name = struct {
    bytes: [24]u8 = @splat(0),
    len: u8 = 0,

    fn parse(raw: []const u8) Error!Name {
        if (raw.len == 0 or raw.len > 24 or !(std.ascii.isAlphabetic(raw[0]) or raw[0] == '_'))
            return error.UnsupportedValue;
        for (raw[1..]) |ch| if (!(std.ascii.isAlphanumeric(ch) or ch == '-' or ch == '_')) return error.UnsupportedValue;
        for ([_][]const u8{ "auto", "span", "inherit", "initial", "unset", "default", "revert", "revert-layer" }) |reserved|
            if (std.ascii.eqlIgnoreCase(raw, reserved)) return error.UnsupportedValue;
        var out: Name = .{ .len = @intCast(raw.len) };
        @memcpy(out.bytes[0..raw.len], raw);
        return out;
    }
    pub fn slice(self: *const Name) []const u8 {
        return self.bytes[0..self.len];
    }
};

/// Borrow only the stable authored source string, never variable scratch.
pub const Areas = struct {
    raw: []const u8 = "",
    rows: u8 = 0,
    columns: u8 = 0,

    const max_side = 8;
    const Cells = struct { names: [max_side]?[]const u8 = @splat(null), len: usize = 0 };

    fn row(input: *[]const u8) Error!?Cells {
        const raw = std.mem.trimStart(u8, input.*, space);
        if (raw.len == 0) return null;
        const quote = raw[0];
        if (quote != '\'' and quote != '"') return error.UnsupportedValue;
        const end = std.mem.indexOfScalarPos(u8, raw, 1, quote) orelse return error.UnsupportedValue;
        const content = raw[1..end];
        input.* = raw[end + 1 ..];
        var cells: Cells = .{};
        var i: usize = 0;
        while (i < content.len) {
            const c = content[i];
            if (std.mem.indexOfScalar(u8, space, c) != null) {
                if (c != ' ' and c != '\t') return error.UnsupportedValue;
                i += 1;
                continue;
            }
            if (cells.len == max_side) return error.UnsupportedValue;
            const start = i;
            if (c == '.') {
                while (i < content.len and content[i] == '.') i += 1;
            } else {
                while (i < content.len and (std.ascii.isAlphanumeric(content[i]) or
                    content[i] == '-' or content[i] == '_')) i += 1;
                if (i == start) return error.UnsupportedValue;
                const token = content[start..i];
                _ = try Name.parse(token);
                cells.names[cells.len] = token;
            }
            cells.len += 1;
        }
        if (cells.len == 0) return error.UnsupportedValue;
        return cells;
    }

    pub fn parse(value: []const u8) Error!Areas {
        const text = std.mem.trim(u8, value, space);
        if (std.ascii.eqlIgnoreCase(text, "none")) return .{};
        if (text.len == 0 or text.len > 2048) return error.UnsupportedValue;
        var rest = text;
        var matrix: [max_side]Cells = undefined;
        var height: usize = 0;
        var width: usize = 0;
        while (try row(&rest)) |cells| {
            if (height == max_side or (height != 0 and cells.len != width)) return error.UnsupportedValue;
            matrix[height] = cells;
            height += 1;
            width = cells.len;
        }
        if (height == 0) return error.UnsupportedValue;
        for (0..height) |y| for (0..width) |x| {
            const token = matrix[y].names[x] orelse continue;
            var down = y;
            var right = x;
            var count: usize = 0;
            var ox = x;
            var oy = y;
            for (0..height) |j| for (0..width) |i| {
                if (matrix[j].names[i]) |n| if (std.mem.eql(u8, n, token)) {
                    ox = @min(ox, i);
                    oy = @min(oy, j);
                    right = @max(right, i);
                    down = @max(down, j);
                    count += 1;
                };
            };
            if ((down - oy + 1) * (right - ox + 1) != count) return error.UnsupportedValue;
        };
        return .{ .raw = text, .rows = @intCast(height), .columns = @intCast(width) };
    }

    fn edge(self: Areas, name: []const u8, inline_axis: bool, start: bool) ?u8 {
        if (name.len == 0) return null;
        var rest = self.raw;
        var low: usize = max_side;
        var high: usize = 0;
        for (0..self.rows) |y| {
            const cells = (row(&rest) catch unreachable) orelse unreachable;
            for (cells.names[0..cells.len], 0..) |maybe, x| if (maybe) |n| {
                if (std.mem.eql(u8, name, n)) {
                    const coordinate = if (inline_axis) x else y;
                    low = @min(low, coordinate);
                    high = @max(high, coordinate);
                }
            };
        }
        if (low == max_side) return null;
        return @intCast(if (start) low + 1 else high + 2);
    }

    fn first(a: ?u8, b: ?u8) ?u8 {
        return if (a) |x| if (b) |y| @min(x, y) else x else b;
    }

    /// Bare names prefer the suffixed area-like line. Explicit and implicit
    /// names with identical spelling are searched in grid line order.
    pub fn resolve(self: Areas, lines: ?List, name: Name, inline_axis: bool, from_start: bool) ?u8 {
        const suffix = if (from_start) "-start" else "-end";
        const word = name.slice();
        var inferred = self.edge(word, inline_axis, from_start);
        if (lines) |track_list| for (track_list.names[0..track_list.named_len]) |entry| {
            const name_with_edge = entry.name.slice();
            if (name_with_edge.len == word.len + suffix.len and std.mem.startsWith(u8, name_with_edge, word) and
                std.mem.eql(u8, name_with_edge[word.len..], suffix)) inferred = first(inferred, entry.line);
        };
        if (inferred != null) return inferred;
        inline for (.{ "-start", "-end" }, 0..) |edge_suffix, i| {
            if (std.mem.endsWith(u8, word, edge_suffix))
                inferred = first(inferred, self.edge(word[0 .. word.len - edge_suffix.len], inline_axis, i == 0));
        }
        if (lines) |track_list| for (track_list.names[0..track_list.named_len]) |entry| {
            if (std.mem.eql(u8, entry.name.slice(), word)) inferred = first(inferred, entry.line);
        };
        return inferred;
    }
};

pub const List = struct {
    tracks: [8]Track = undefined,
    len: u8 = 0,
    subgrid: bool = false,
    auto_repeat: ?AutoRepeat = null,
    /// Larger sole fixed repeat keeps the reusable specified pattern by
    /// value. The exact used track list is expanded once during intake.
    fixed_repeats: u8 = 1,
    names: [8]struct { line: u8 = 0, name: Name = .{} } = @splat(.{}),
    named_len: u8 = 0,

    const max_fixed_repeat_tracks = 32;

    pub fn expandedLen(self: *const List) usize {
        return @as(usize, self.len) * self.fixed_repeats;
    }

    pub fn trackAt(self: *const List, at: usize) Track {
        std.debug.assert(at < self.expandedLen());
        return self.tracks[at % self.len];
    }

    // A bare custom ident first tries its area-like edge name, then the
    // first exact bare name. Implicit unknown named lines remain outside
    // this bounded implementation; the caller must fail atomically.
    pub fn resolveName(self: *const List, name: Name, startward: bool) ?u8 {
        const word = name.slice();
        const suffix = if (startward) "-start" else "-end";
        for (self.names[0..self.named_len]) |entry| {
            const actual = entry.name.slice();
            if (actual.len == word.len + suffix.len and std.mem.startsWith(u8, actual, word) and
                std.mem.eql(u8, actual[word.len..], suffix)) return entry.line;
        }
        for (self.names[0..self.named_len]) |entry| if (std.mem.eql(u8, entry.name.slice(), word)) return entry.line;
        return null;
    }

    pub fn parse(raw: []const u8) Error!List {
        return parseComputed(raw, null);
    }

    pub fn parseComputed(raw: []const u8, root_font_px: ?f64) Error!List {
        const text = std.mem.trim(u8, raw, space);
        if (std.ascii.eqlIgnoreCase(text, "none")) return .{};
        if (std.ascii.eqlIgnoreCase(text, "subgrid")) return .{ .subgrid = true };
        return parseTracks(text, true, root_font_px);
    }

    pub fn autoTracks(raw: []const u8) Error!List {
        // The auto-track pattern doesn't accept repeat() or 'none'.
        return parseTracks(std.mem.trim(u8, raw, space), false, null);
    }

    fn functionEnd(text: []const u8) Error!usize {
        var depth: usize = 0;
        for (text, 0..) |byte, i| switch (byte) {
            '(' => {
                depth += 1;
                // Only the minmax() inside a fixed-count repeat() is supported.
                if (depth > 2) return error.UnsupportedValue;
            },
            ')' => {
                if (depth == 0) return error.UnsupportedValue;
                depth -= 1;
                if (depth == 0) return i + 1;
            },
            else => {},
        };
        return error.UnsupportedValue;
    }

    fn parseTracks(text: []const u8, allow_repeat: bool, root_font_px: ?f64) Error!List {
        var out: List = .{};
        var tail = text;
        while (tail.len != 0) {
            if (tail[0] == '[') {
                if (!allow_repeat or out.auto_repeat != null) return error.UnsupportedValue;
                const end = std.mem.indexOfScalar(u8, tail, ']') orelse return error.UnsupportedValue;
                if (end + 1 < tail.len and std.mem.indexOfScalar(u8, space, tail[end + 1]) == null)
                    return error.UnsupportedValue;
                var names = std.mem.tokenizeAny(u8, tail[1..end], space);
                while (names.next()) |name| {
                    if (out.named_len == out.names.len) return error.UnsupportedValue;
                    out.names[out.named_len] = .{ .line = out.len + 1, .name = try Name.parse(name) };
                    out.named_len += 1;
                }
                tail = std.mem.trimStart(u8, tail[end + 1 ..], space);
                continue;
            }
            if (out.len == out.tracks.len) return error.UnsupportedValue;
            const start = tail;
            const repeat = start.len >= 7 and std.ascii.eqlIgnoreCase(start[0..7], "repeat(");
            const minmax = start.len >= 7 and std.ascii.eqlIgnoreCase(start[0..7], "minmax(");
            const next = if (repeat or minmax)
                try functionEnd(start)
            else
                std.mem.indexOfAny(u8, start, space) orelse start.len;
            if (next < start.len and std.mem.indexOfScalar(u8, space, start[next]) == null)
                return error.UnsupportedValue;
            if (repeat) {
                if (!allow_repeat) return error.UnsupportedValue;
                // repeat(count, list); commas inside a minmax() belong to
                // its body, not the count, which must be the first argument.
                const args = start[7 .. next - 1];
                const comma = std.mem.indexOfScalar(u8, args, ',') orelse return error.UnsupportedValue;
                const first = std.mem.trim(u8, args[0..comma], space);
                const list = try parseTracks(std.mem.trim(u8, args[comma + 1 ..], space), false, root_font_px);
                const auto_fit = std.ascii.eqlIgnoreCase(first, "auto-fit");
                const auto_fill = std.ascii.eqlIgnoreCase(first, "auto-fill");
                const count = if (auto_fill or auto_fit) concrete: {
                    if (out.auto_repeat != null or out.named_len != 0) return error.UnsupportedValue;
                    for (list.tracks[0..list.len]) |item| {
                        // Resolve only a definite pattern in this profile.
                        if (item.unit != .px64 or item.minimum_is_auto or item.min_content_track or item.minimum < 64)
                            return error.UnsupportedValue;
                    }
                    out.auto_repeat = .{ .start = out.len, .len = list.len, .collapse = auto_fit };
                    break :concrete 1;
                } else try Line.positive(first);
                const expanded = @as(usize, count) * list.len;
                if (expanded > out.tracks.len - out.len) {
                    // A compact sole fixed repeat is independent of
                    // named line and auto-repeat indexing. Continue to
                    // hold combinations rather than silently drop them.
                    if (out.len != 0 or out.named_len != 0 or out.auto_repeat != null or
                        std.mem.trim(u8, start[next..], space).len != 0 or
                        expanded > max_fixed_repeat_tracks) return error.UnsupportedValue;
                    out.tracks = list.tracks;
                    out.len = list.len;
                    out.fixed_repeats = count;
                    return out;
                }
                for (0..count) |_| {
                    @memcpy(out.tracks[out.len..][0..list.len], list.tracks[0..list.len]);
                    out.len += list.len;
                }
            } else {
                out.tracks[out.len] = try track(start[0..next], root_font_px);
                out.len += 1;
            }
            tail = std.mem.trimStart(u8, start[next..], space);
        }
        if (out.len == 0) return error.UnsupportedValue;
        return out;
    }
};

pub const Line = union(enum) {
    auto,
    line: u8,
    from_end: u8,
    span: u8,
    named: Name,

    pub fn parse(raw: []const u8) Error!Line {
        const value = std.mem.trim(u8, raw, space);
        if (std.ascii.eqlIgnoreCase(value, "auto")) return .auto;
        if (std.mem.indexOfAny(u8, value, space)) |i| {
            if (!std.ascii.eqlIgnoreCase(value[0..i], "span")) return error.UnsupportedValue;
            return .{ .span = try positive(std.mem.trim(u8, value[i..], space)) };
        }
        if (value.len > 1 and value[0] == '-' and std.ascii.isDigit(value[1]))
            return .{ .from_end = try positive(value[1..]) };
        if (value.len != 0 and (std.ascii.isAlphabetic(value[0]) or value[0] == '_'))
            return .{ .named = try Name.parse(value) };
        return .{ .line = try positive(value) };
    }

    fn positive(text: []const u8) Error!u8 {
        if (text.len == 0) return error.UnsupportedValue;
        const digits = if (text[0] == '+') text[1..] else text;
        for (digits) |c| if (!std.ascii.isDigit(c)) return error.UnsupportedValue;
        const n = std.fmt.parseInt(u8, digits, 10) catch return error.UnsupportedValue;
        if (n == 0) return error.UnsupportedValue;
        return n;
    }
};

pub fn shorthand(raw: []const u8, cap: usize) Error![4]Line {
    var parts = std.mem.splitScalar(u8, raw, '/');
    var values: [4]Line = @splat(.auto);
    var len: usize = 0;
    while (parts.next()) |part| {
        if (len >= cap or len >= values.len) return error.UnsupportedValue;
        values[len] = try Line.parse(part);
        len += 1;
    }
    if (len < 2 and values[0] == .named) values[1] = values[0];
    if (cap == 4) {
        if (len < 3 and values[0] == .named) values[2] = values[0];
        if (len < 4 and values[1] == .named) values[3] = values[1];
    }
    return values;
}

fn number(text: []const u8, scale: u64, cap: u32) Error!u32 {
    if (text.len == 0 or text.len > 13) return error.UnsupportedValue;
    var value: u64 = 0;
    var divisor: u64 = 1;
    var decimal = false;
    var saw_digit = false;
    for (text, 0..) |c, i| {
        if (c == '+' and i == 0) continue;
        if (c == '.' and !decimal and i + 1 < text.len) {
            decimal = true;
            continue;
        }
        if (!std.ascii.isDigit(c)) return error.UnsupportedValue;
        saw_digit = true;
        value = value * 10 + c - '0';
        if (decimal) divisor *= 10;
    }
    if (!saw_digit) return error.UnsupportedValue;
    const product = std.math.mul(u64, value, scale) catch return error.UnsupportedValue;
    if (product % divisor != 0 or product / divisor > cap) return error.UnsupportedValue;
    return @intCast(product / divisor);
}

const DecimalRem = struct {
    fn parse(raw: []const u8) ?f64 {
        const number_token = @import("rgb.zig").number(raw) orelse return null;
        if (number_token.percent or number_token.value < 0) return null;
        return number_token.value;
    }
};

fn fixed(value: []const u8, root_font_px: ?f64) Error!Track {
    if (std.ascii.endsWithIgnoreCase(value, "rem")) {
        const basis = root_font_px orelse return error.UnsupportedValue;
        if (!std.math.isFinite(basis) or basis <= 0 or basis > 4096) return error.UnsupportedValue;
        // Resolve in the winning computed stage without string-splicing
        // px or independently rounding fractions in minmax/repeats.
        const amount = DecimalRem.parse(value[0 .. value.len - 3]) orelse return error.UnsupportedValue;
        const units = amount * basis * 64;
        if (!std.math.isFinite(units) or units != @floor(units) or units > (1 << 28))
            return error.UnsupportedValue;
        return .{ .unit = .px64, .minimum = @intFromFloat(units) };
    }
    if (std.ascii.endsWithIgnoreCase(value, "px")) return .{
        .unit = .px64,
        .minimum = try number(value[0 .. value.len - 2], 64, 1 << 28),
    };
    if (std.mem.endsWith(u8, value, "%")) return .{
        .unit = .percent,
        .minimum = try number(value[0 .. value.len - 1], 10_000, 1 << 28),
    };
    if (try number(value, 1, 0) == 0) return .{ .unit = .px64, .minimum = 0 };
    return error.UnsupportedValue;
}

fn track(value: []const u8, root_font_px: ?f64) Error!Track {
    if (std.ascii.eqlIgnoreCase(value, "min-content")) return .{ .unit = .px64, .minimum = 0, .min_content_track = true };
    if (std.ascii.eqlIgnoreCase(value, "auto")) return .{ .unit = .px64, .minimum = 0, .auto_track = true, .minimum_is_auto = true };
    if (value.len >= 8 and std.ascii.eqlIgnoreCase(value[0..7], "minmax(")) {
        if (value[value.len - 1] != ')') return error.UnsupportedValue;
        const args = value[7 .. value.len - 1];
        const comma = std.mem.indexOfScalar(u8, args, ',') orelse return error.UnsupportedValue;
        const minimum = std.mem.trim(u8, args[0..comma], space);
        var t: Track = if (std.ascii.eqlIgnoreCase(minimum, "auto"))
            .{ .unit = .px64, .minimum = 0, .minimum_is_auto = true }
        else
            try fixed(minimum, root_font_px);
        const flex = std.mem.trim(u8, args[comma + 1 ..], space);
        if (std.ascii.eqlIgnoreCase(flex, "auto") and t.unit == .px64) {
            t.auto_track = true;
            return t;
        }
        if (!std.ascii.endsWithIgnoreCase(flex, "fr")) {
            const maximum = try fixed(flex, root_font_px);
            if (t.minimum_is_auto or maximum.unit != t.unit) return error.UnsupportedValue;
            // Equal or inverted bounds collapse to the minimum. A
            // genuine higher cap survives to the maximize-tracks phase.
            t.maximum = if (maximum.minimum > t.minimum) maximum.minimum else null;
            return t;
        }
        t.flex = try number(flex[0 .. flex.len - 2], 1_000_000, 1_000_000_000);
        return t;
    }
    if (std.ascii.endsWithIgnoreCase(value, "fr")) return .{
        .unit = .px64,
        .minimum = 0,
        .flex = try number(value[0 .. value.len - 2], 1_000_000, 1_000_000_000),
        .minimum_is_auto = true,
    };
    return fixed(value, root_font_px);
}

test "exact fixed-point Track syntax and positive authored lines" {
    const value = try List.parse("12.5PX minmax( 0, .5fr) 20%");
    try std.testing.expectEqual(@as(u8, 3), value.len);
    try std.testing.expectEqual(@as(u32, 800), value.tracks[0].minimum);
    try std.testing.expectEqual(@as(u32, 500_000), value.tracks[1].flex.?);
    try std.testing.expectEqual(@as(u32, 200_000), value.tracks[2].minimum);
    try std.testing.expectEqual(Line{ .span = 2 }, try Line.parse("SPAN 2"));
    const auto_min = try List.parse("1fr minmax(auto, 2fr) minmax(0, 1fr)");
    try std.testing.expect(auto_min.tracks[0].minimum_is_auto);
    try std.testing.expect(auto_min.tracks[1].minimum_is_auto);
    try std.testing.expect(!auto_min.tracks[2].minimum_is_auto);
    try std.testing.expectEqual(@as(u32, 2_000_000), auto_min.tracks[1].flex.?);
    try std.testing.expectError(error.UnsupportedValue, List.parse("-1fr"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("minmax(auto, 1px)"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("1.01px"));
    try std.testing.expectEqual(Line{ .from_end = 1 }, try Line.parse("-1"));
    try std.testing.expectError(error.UnsupportedValue, Line.parse("span -1"));
    try std.testing.expectError(error.UnsupportedValue, Line.parse("-0"));
    try std.testing.expectError(error.UnsupportedValue, Line.parse("-+1"));
}

test "fixed repeats expand bounded lists without conflating automatic repeat or track minima" {
    const list = try List.parse("5px repeat(2, 10px minmax(auto,1fr)) 25%");
    try std.testing.expectEqual(@as(u8, 6), list.len);
    try std.testing.expectEqual(@as(u32, 640), list.tracks[1].minimum);
    try std.testing.expectEqual(list.tracks[1], list.tracks[3]);
    try std.testing.expectEqual(list.tracks[2], list.tracks[4]);
    try std.testing.expect(list.tracks[4].minimum_is_auto);
    try std.testing.expectError(error.UnsupportedValue, List.parse("repeat(auto-fill, 1fr)"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("repeat(2, repeat(2, 10px))"));
    try std.testing.expectEqual(@as(usize, 10), (try List.parse("repeat(5, 10px 20px)")).expandedLen());
    try std.testing.expectError(error.UnsupportedValue, List.parse("repeat(0, 10px)"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("repeat(2, )"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("repeat(2, 10px)20px"));
}

test "named explicit grid boundaries retain edge precedence, case and shorthand copying" {
    const list = try List.parse("[inline-start A] 1fr [inline A] 1fr [inline-end]");
    try std.testing.expectEqual(@as(u8, 2), list.len);
    try std.testing.expectEqual(@as(u8, 5), list.named_len);
    const area = (try Line.parse("inline")).named;
    try std.testing.expectEqual(@as(?u8, 1), list.resolveName(area, true));
    try std.testing.expectEqual(@as(?u8, 3), list.resolveName(area, false));
    try std.testing.expectEqual(@as(?u8, 1), list.resolveName((try Line.parse("A")).named, true));
    try std.testing.expectEqual(@as(?u8, null), list.resolveName((try Line.parse("a")).named, false));
    const row = try shorthand("inline", 2);
    try std.testing.expectEqualDeep(row[0], row[1]);
    const named = try shorthand("inline / A", 4);
    try std.testing.expectEqualDeep(named[0], named[2]);
    try std.testing.expectEqualDeep(named[1], named[3]);
    try std.testing.expectError(error.UnsupportedValue, List.parse("repeat(2, [x] 1fr)"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("[x] repeat(auto-fill, 20px)"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("[auto] 20px"));
    try std.testing.expectError(error.UnsupportedValue, Line.parse("2 inline"));
}

test "large fixed repeats preserve full track identity without inflating rule storage" {
    const exact = try List.parse("repeat(12,1fr)");
    try std.testing.expectEqual(@as(usize, 12), exact.expandedLen());
    try std.testing.expectEqual(@as(u8, 1), exact.len);
    for (0..exact.expandedLen()) |i| {
        const value = exact.trackAt(i);
        try std.testing.expect(value.minimum_is_auto);
        try std.testing.expectEqual(@as(?u32, 1_000_000), value.flex);
    }
    const mixed = try List.parse("repeat(5, 10px minmax(0px,2fr))");
    try std.testing.expectEqual(@as(usize, 10), mixed.expandedLen());
    try std.testing.expectEqual(@as(u32, 640), mixed.trackAt(8).minimum);
    try std.testing.expectEqual(@as(?u32, 2_000_000), mixed.trackAt(9).flex);
    for ([_][]const u8{ "repeat(33,1fr)", "repeat(12,1fr) auto", "[x] repeat(12,1fr)", "10px repeat(12,1fr)" }) |raw|
        try std.testing.expectError(error.UnsupportedValue, List.parse(raw));
}

test "named template tracks preserve rectangle shape, exact case, null runs and implicit explicit edge ordering" {
    const map = try Areas.parse("\"thumb type cat cat\" 'preview preview preview preview' \"author author author author\"");
    try std.testing.expectEqual(3, map.rows);
    try std.testing.expectEqual(4, map.columns);
    try std.testing.expectEqual(@as(?u8, 3), map.resolve(null, (try Line.parse("cat")).named, true, true));
    try std.testing.expectEqual(@as(?u8, 5), map.resolve(null, (try Line.parse("cat")).named, true, false));
    try std.testing.expectEqual(@as(?u8, 3), map.resolve(null, (try Line.parse("preview-end")).named, false, true));
    try std.testing.expectEqual(@as(?u8, null), map.resolve(null, (try Line.parse("CAT")).named, true, true));
    try std.testing.expectEqual(@as(?u8, 1), map.resolve(try List.parse("[cat-start] 20px 30px 40px 50px"), (try Line.parse("cat")).named, true, true));
    const empty = try Areas.parse("\"a...B\"");
    try std.testing.expectEqual(3, empty.columns);
    try std.testing.expectEqual(@as(?u8, 3), empty.resolve(null, (try Line.parse("B")).named, true, true));
    try std.testing.expectEqual(0, (try Areas.parse("none")).rows);
    for ([_][]const u8{ "\"\"", "\"a a\" \"a b\"", "\"a . a\"", "\"a b\" \"c\"", "\"a/b\"", "\"one two three four five six seven eight nine\"", "\"a\\\\62\"" }) |raw|
        try std.testing.expectError(error.UnsupportedValue, Areas.parse(raw));
}

test "exact computed root basis composes rem with established grid syntax" {
    const raw = "18rem 2.5rem minmax(0,1fr) 2.5rem";
    const computed = try List.parseComputed(raw, 16);
    try std.testing.expectEqualDeep(try List.parse("288px 40px minmax(0,1fr) 40px"), computed);
    try std.testing.expectEqualDeep(try List.parse("repeat(2,minmax(10px,25px))"), try List.parseComputed("repeat(2,minmax(1rem,2.5rem))", 10));
    try std.testing.expectError(error.UnsupportedValue, List.parse(raw));
    try std.testing.expectError(error.UnsupportedValue, List.parseComputed("0.0001rem", 16));
    try std.testing.expectError(error.UnsupportedValue, List.parseComputed("-1rem", 16));
}
