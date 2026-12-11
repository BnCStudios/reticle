//! Used track CSSOM for a witnessed definite zero/one-item grid axis.
//! Keep original named boundaries while sharing actual layout size/repeat
//! kernels; paint compacts empty auto-fit tracks but CSSOM emits their zeros.
const std = @import("std");
const values = @import("cssom_values.zig");
const grid = @import("grid_tracks");
const S = values.Serial;
const Fault = values.Fault;
const whitespace = " \t\r\n\x0c";

const Breadth = union(enum) { definite: u32, auto, min_content, max_content, flex: u32 };
const Track = union(enum) {
    breadth: Breadth,
    minmax: struct { min: Breadth, max: Breadth },
    fit_content,

    fn fixed(px: u32) Track {
        return .{ .breadth = .{ .definite = px } };
    }
};
const Tape = struct {
    tracks: [grid.max_tracks]Track = undefined,
    names: [grid.max_tracks + 1]S = @splat(.{}),
    len: usize = 0,

    fn addNames(self: *Tape, name: []const u8) Fault!void {
        if (name.len == 0) return;
        const current = &self.names[self.len];
        if (current.len != 0) try current.add(" ");
        try current.add(name);
    }

    fn addTrack(self: *Tape, track: Track) Fault!void {
        if (self.len == self.tracks.len) return error.Unsupported;
        self.tracks[self.len] = track;
        self.len += 1;
    }

    fn append(self: *Tape, source: *const Tape, collapse_from: ?usize) Fault!void {
        for (source.tracks[0..source.len], source.names[0..source.len], 0..) |track, *names, i| {
            try self.addNames(names.slice());
            try self.addTrack(if (collapse_from != null and i >= collapse_from.?) Track.fixed(0) else track);
        }
        try self.addNames(source.names[source.len].slice());
    }
};

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn exactU32(scaled: f64, bound: u32) Fault!u32 {
    if (!std.math.isFinite(scaled) or scaled < 0 or scaled > @as(f64, @floatFromInt(bound)))
        return error.Unsupported;
    const nearest = @round(scaled);
    if (@abs(scaled - nearest) > 1e-8) return error.Unsupported;
    return @intFromFloat(nearest);
}

pub fn basis64(px: f64) Fault!u32 {
    return exactU32(px * grid.subpixels_per_px, grid.max_extent);
}

fn definiteBreadth(computed: []const u8, basis: u32, lengths: values.LengthContext) Fault!u32 {
    if (std.mem.endsWith(u8, computed, "px")) {
        const n = std.fmt.parseFloat(f64, computed[0 .. computed.len - 2]) catch return error.Unsupported;
        return basis64(n);
    }
    if (std.mem.endsWith(u8, computed, "%")) {
        const n = std.fmt.parseFloat(f64, computed[0 .. computed.len - 1]) catch return error.Unsupported;
        const factor = try exactU32(n * (grid.scale / 100), grid.max_factor);
        return grid.resolve(.{ .percent = factor }, basis) catch return error.Unsupported;
    }
    if (std.mem.startsWith(u8, computed, "calc(")) {
        const dimension = try values.resolveLength(computed, lengths, true, @as(f64, @floatFromInt(basis)) / grid.subpixels_per_px);
        const resolved = dimension.slice();
        if (!std.mem.endsWith(u8, resolved, "px")) return error.Unsupported;
        const n = std.fmt.parseFloat(f64, resolved[0 .. resolved.len - 2]) catch return error.Unsupported;
        return basis64(n);
    }
    return error.Unsupported;
}

fn breadth(raw: []const u8, axis: u32, lengths: values.LengthContext, have_child: bool) Fault!Breadth {
    if (have_child) {
        if (eq(raw, "auto")) return .auto;
        if (eq(raw, "min-content")) return .min_content;
        if (eq(raw, "max-content")) return .max_content;
        if (std.mem.endsWith(u8, raw, "fr")) {
            const factor = std.fmt.parseFloat(f64, raw[0 .. raw.len - 2]) catch return error.Unsupported;
            return .{ .flex = try exactU32(factor * grid.scale, grid.max_factor) };
        }
    }
    return .{ .definite = try definiteBreadth(raw, axis, lengths) };
}

fn functionBody(raw: []const u8, name: []const u8) ?[]const u8 {
    if (raw.len <= name.len + 2 or !std.mem.startsWith(u8, raw, name) or
        raw[name.len] != '(' or raw[raw.len - 1] != ')') return null;
    return raw[name.len + 1 .. raw.len - 1];
}

fn commaAtTop(raw: []const u8) ?usize {
    var depth: usize = 0;
    for (raw, 0..) |b, i| switch (b) {
        '(' => depth += 1,
        ')' => depth -|= 1,
        ',' => if (depth == 0) return i,
        else => {},
    };
    return null;
}

fn resolvedTrack(computed: []const u8, axis: u32, lengths: values.LengthContext, have_child: bool) Fault!Track {
    if (have_child) {
        if (functionBody(computed, "minmax")) |args| {
            const comma = commaAtTop(args) orelse return error.Invalid;
            const lower = try breadth(std.mem.trim(u8, args[0..comma], whitespace), axis, lengths, have_child);
            if (lower == .flex) return error.Invalid;
            const upper = try breadth(std.mem.trim(u8, args[comma + 1 ..], whitespace), axis, lengths, have_child);
            return .{ .minmax = .{ .min = lower, .max = upper } };
        }
        if (functionBody(computed, "fit-content") != null) {
            // Complete fit-content syntax was admitted by gridTrackValue.
            // In this one-child proof the definite automatic minimum equals
            // max-content, so an arbitrarily fractional cap cannot alter it.
            return .fit_content;
        }
    }
    return .{ .breadth = try breadth(computed, axis, lengths, have_child) };
}

fn definiteForRepeat(track: Track) Fault!grid.Track {
    const definite = switch (track) {
        .breadth => |b| if (b == .definite) b.definite else return error.Unsupported,
        .minmax => |pair| if (pair.max == .definite)
            @max(pair.max.definite, if (pair.min == .definite) pair.min.definite else 0)
        else if (pair.min == .definite)
            pair.min.definite
        else
            return error.Unsupported,
        .fit_content => return error.Unsupported,
    };
    return .{ .fixed = .{ .px_64 = definite } };
}

const Measured = struct { track: grid.Track, stretch: bool = false };
fn occupiedBreadth(b: Breadth, intrinsic: u32) u32 {
    return switch (b) {
        .definite => |x| x,
        .auto, .min_content, .max_content => intrinsic,
        .flex => unreachable,
    };
}

fn contributes(track: Track, amount: u32) Measured {
    return switch (track) {
        .breadth => |b| if (b == .flex) .{ .track = .{ .flex = .{ .minimum = .{ .px_64 = amount }, .factor = b.flex } } } else .{ .track = .{ .fixed = .{ .px_64 = occupiedBreadth(b, amount) } }, .stretch = b == .auto },
        .minmax => |pair| blk: {
            const minimum = occupiedBreadth(pair.min, amount);
            if (pair.max == .flex) break :blk .{ .track = .{ .flex = .{ .minimum = .{ .px_64 = minimum }, .factor = pair.max.flex } } };
            const maximum = occupiedBreadth(pair.max, amount);
            break :blk .{ .track = .{ .bounded = .{ .minimum = .{ .px_64 = minimum }, .maximum = .{ .px_64 = maximum } } }, .stretch = pair.max == .auto };
        },
        // A single empty child with a definite preferred box has the same
        // automatic minimum and max-content contribution. Its fit-content
        // maximum clamp cannot force a size below that automatic minimum.
        .fit_content => .{ .track = .{ .fixed = .{ .px_64 = amount } } },
    };
}

const Cursor = struct {
    raw: []const u8,
    fn next(self: *Cursor) Fault!?[]const u8 {
        self.raw = std.mem.trimStart(u8, self.raw, whitespace);
        const rest = self.raw;
        if (rest.len == 0) return null;
        if (rest[0] == '[') {
            const close = std.mem.indexOfScalar(u8, rest, ']') orelse return error.Invalid;
            self.raw = rest[close + 1 ..];
            return rest[0 .. close + 1];
        }
        var depth: u8 = 0;
        var end: usize = 0;
        while (end < rest.len) : (end += 1) {
            const b = rest[end];
            if (depth == 0 and (std.ascii.isWhitespace(b) or b == '[')) break;
            if (b == '(') {
                if (depth == 8) return error.Unsupported;
                depth += 1;
            } else if (b == ')') {
                if (depth == 0) return error.Invalid;
                depth -= 1;
            }
        }
        if (depth != 0 or end == 0) return error.Invalid;
        self.raw = rest[end..];
        return rest[0..end];
    }
};

fn appendAtom(out: *Tape, token: []const u8, basis: u32, lengths: values.LengthContext, have_child: bool) Fault!void {
    if (token[0] == '[') {
        try out.addNames(token[1 .. token.len - 1]);
        return;
    }
    try out.addTrack(try resolvedTrack(token, basis, lengths, have_child));
}

fn pattern(input: []const u8, basis: u32, lengths: values.LengthContext, have_child: bool, out: *Tape) Fault!void {
    var cursor: Cursor = .{ .raw = input };
    while (try cursor.next()) |part| try appendAtom(out, part, basis, lengths, have_child);
    if (out.len == 0) return error.Invalid;
}

/// Input is the existing track parser's canonical computed value. DOM and
/// cascade authority proves the actual grid occupancy and supplies its
/// definite content axis; the use of 1 CSS px here is only the auto-repeat
/// calculation floor, never a replacement dimension for the grid.
pub fn value(computed: []const u8, axis: u32, child: ?u32, lengths: values.LengthContext) Fault!S {
    const implicit = eq(computed, "none");
    if (implicit and child == null) return values.one("none");
    const have_child = child != null;
    var prefix: Tape = .{};
    var auto: Tape = .{};
    var suffix: Tape = .{};
    var have_auto = false;
    var collapse = false;
    var cursor: Cursor = .{ .raw = if (implicit) "auto" else computed };
    while (try cursor.next()) |item| {
        const out = if (have_auto) &suffix else &prefix;
        if (std.mem.startsWith(u8, item, "repeat(")) {
            if (item.len < 9 or item[item.len - 1] != ')') return error.Invalid;
            const comma = std.mem.indexOfScalar(u8, item, ',') orelse return error.Invalid;
            const count = std.mem.trim(u8, item[7..comma], whitespace);
            const inner = item[comma + 1 .. item.len - 1];
            if (eq(count, "auto-fill") or eq(count, "auto-fit")) {
                if (have_auto) return error.Invalid;
                try pattern(inner, axis, lengths, have_child, &auto);
                have_auto = true;
                collapse = eq(count, "auto-fit");
            } else {
                const n = std.fmt.parseInt(usize, count, 10) catch return error.Unsupported;
                if (n == 0) return error.Invalid;
                if (n > grid.max_tracks) return error.Unsupported;
                var fixed: Tape = .{};
                try pattern(inner, axis, lengths, have_child, &fixed);
                for (0..n) |_| try out.append(&fixed, null);
            }
        } else try appendAtom(out, item, axis, lengths, have_child);
    }
    var merged: Tape = .{};
    try merged.append(&prefix, null);
    if (have_auto) {
        var unit_pattern: Tape = .{};
        try unit_pattern.append(&prefix, null);
        try unit_pattern.append(&auto, null);
        try unit_pattern.append(&suffix, null);
        var inputs: [grid.max_tracks]grid.Track = undefined;
        for (unit_pattern.tracks[0..unit_pattern.len], inputs[0..unit_pattern.len]) |track, *measured|
            measured.* = try definiteForRepeat(track);
        var repeated: [grid.max_tracks]grid.Track = undefined;
        const measured = grid.expandAutoRepeat(inputs[0..unit_pattern.len], .{ .start = prefix.len, .len = auto.len, .collapse = collapse }, axis, 0, grid.subpixels_per_px, &repeated) catch return error.Unsupported;
        const repeated_len = measured - prefix.len - suffix.len;
        if (repeated_len % auto.len != 0) return error.Unsupported;
        const count = repeated_len / auto.len;
        for (0..count) |_| {
            // The witnessed sole unpositioned child occupies the first cell
            // before any empty auto-fit slot is collapsed, for either axis.
            const keep: usize = @intFromBool(have_child and merged.len == 0);
            try merged.append(&auto, if (collapse) keep else null);
        }
    }
    try merged.append(&suffix, null);
    if (merged.len == 0) return error.Invalid;
    var sizing: [grid.max_tracks]grid.Track = undefined;
    var stretch: [grid.max_tracks]bool = @splat(false);
    var stretchy_count: u32 = 0;
    for (merged.tracks[0..merged.len], 0..) |source, i| {
        const resolved = contributes(source, if (i == 0) child orelse 0 else 0);
        sizing[i] = resolved.track;
        if (resolved.stretch) {
            stretch[i] = true;
            stretchy_count += 1;
        }
    }
    var slots: [grid.max_tracks]grid.Slice = undefined;
    const extent = grid.sizeTracks(.{ .tracks = sizing[0..merged.len], .available = axis }, &slots) catch return error.Unsupported;
    if (stretchy_count != 0 and extent < axis) {
        const room = axis - extent;
        if (room % stretchy_count != 0) return error.Unsupported;
        const addition = room / stretchy_count;
        for (slots[0..merged.len], stretch[0..merged.len]) |*slot, expands| {
            if (expands) slot.size += addition;
        }
    }
    var serialized: S = .{};
    for (merged.names[0 .. merged.len + 1], 0..) |*names, i| {
        if (names.len != 0) {
            if (serialized.len != 0) try serialized.add(" ");
            try serialized.add("[");
            try serialized.add(names.slice());
            try serialized.add("]");
        }
        if (i < merged.len) {
            if (serialized.len != 0) try serialized.add(" ");
            try serialized.num(@as(f64, @floatFromInt(slots[i].size)) / grid.subpixels_per_px);
            try serialized.add("px");
        }
    }
    return serialized;
}
