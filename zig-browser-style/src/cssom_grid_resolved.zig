//! Used track CSSOM for a witnessed empty, definite grid axis.
//! Keep original named boundaries while sharing actual layout size/repeat
//! kernels; paint compacts empty auto-fit tracks but CSSOM emits their zeros.
const std = @import("std");
const values = @import("cssom_values.zig");
const grid = @import("grid_tracks");
const S = values.Serial;
const Fault = values.Fault;
const whitespace = " \t\r\n\x0c";

const Tape = struct {
    tracks: [grid.max_tracks]grid.Track = undefined,
    names: [grid.max_tracks + 1]S = @splat(.{}),
    len: usize = 0,

    fn addNames(self: *Tape, name: []const u8) Fault!void {
        if (name.len == 0) return;
        const current = &self.names[self.len];
        if (current.len != 0) try current.add(" ");
        try current.add(name);
    }

    fn addTrack(self: *Tape, track: grid.Track) Fault!void {
        if (self.len == self.tracks.len) return error.Unsupported;
        self.tracks[self.len] = track;
        self.len += 1;
    }

    fn append(self: *Tape, source: *const Tape, collapsed: bool) Fault!void {
        for (source.tracks[0..source.len], source.names[0..source.len]) |track, *names| {
            try self.addNames(names.slice());
            try self.addTrack(if (collapsed) .{ .fixed = .{ .px_64 = 0 } } else track);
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

fn resolvedTrack(computed: []const u8, basis: u32) Fault!grid.Track {
    if (std.mem.endsWith(u8, computed, "px")) {
        const n = std.fmt.parseFloat(f64, computed[0 .. computed.len - 2]) catch return error.Unsupported;
        return .{ .fixed = .{ .px_64 = try basis64(n) } };
    }
    if (std.mem.endsWith(u8, computed, "%")) {
        const n = std.fmt.parseFloat(f64, computed[0 .. computed.len - 1]) catch return error.Unsupported;
        const factor = try exactU32(n * (grid.scale / 100), grid.max_factor);
        const measured = grid.resolve(.{ .percent = factor }, basis) catch return error.Unsupported;
        return .{ .fixed = .{ .px_64 = measured } };
    }
    // Intrinsic, flex and mixed calc tracks require actual track contributions.
    return error.Unsupported;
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

fn appendAtom(out: *Tape, token: []const u8, basis: u32) Fault!void {
    if (token[0] == '[') {
        try out.addNames(token[1 .. token.len - 1]);
        return;
    }
    try out.addTrack(try resolvedTrack(token, basis));
}

fn pattern(input: []const u8, basis: u32, out: *Tape) Fault!void {
    var cursor: Cursor = .{ .raw = input };
    while (try cursor.next()) |part| try appendAtom(out, part, basis);
    if (out.len == 0) return error.Invalid;
}

/// Input is the existing track parser's canonical computed value. DOM and
/// cascade authority must prove the actual grid is childless and supply its
/// definite content axis; the use of 1 CSS px here is only the auto-repeat
/// calculation floor, never a replacement dimension for the grid.
pub fn value(computed: []const u8, axis: u32) Fault!S {
    if (eq(computed, "none")) return values.one("none");
    var prefix: Tape = .{};
    var auto: Tape = .{};
    var suffix: Tape = .{};
    var have_auto = false;
    var collapse = false;
    var cursor: Cursor = .{ .raw = computed };
    while (try cursor.next()) |item| {
        const out = if (have_auto) &suffix else &prefix;
        if (std.mem.startsWith(u8, item, "repeat(")) {
            if (item.len < 9 or item[item.len - 1] != ')') return error.Invalid;
            const comma = std.mem.indexOfScalar(u8, item, ',') orelse return error.Invalid;
            const count = std.mem.trim(u8, item[7..comma], whitespace);
            const inner = item[comma + 1 .. item.len - 1];
            if (eq(count, "auto-fill") or eq(count, "auto-fit")) {
                if (have_auto) return error.Invalid;
                try pattern(inner, axis, &auto);
                have_auto = true;
                collapse = eq(count, "auto-fit");
            } else {
                const n = std.fmt.parseInt(usize, count, 10) catch return error.Unsupported;
                if (n == 0) return error.Invalid;
                if (n > grid.max_tracks) return error.Unsupported;
                var fixed: Tape = .{};
                try pattern(inner, axis, &fixed);
                for (0..n) |_| try out.append(&fixed, false);
            }
        } else try appendAtom(out, item, axis);
    }
    var merged: Tape = .{};
    try merged.append(&prefix, false);
    if (have_auto) {
        var unit_pattern: Tape = .{};
        try unit_pattern.append(&prefix, false);
        try unit_pattern.append(&auto, false);
        try unit_pattern.append(&suffix, false);
        var repeated: [grid.max_tracks]grid.Track = undefined;
        const measured = grid.expandAutoRepeat(unit_pattern.tracks[0..unit_pattern.len], .{ .start = prefix.len, .len = auto.len, .collapse = collapse }, axis, 0, grid.subpixels_per_px, &repeated) catch return error.Unsupported;
        const repeated_len = measured - prefix.len - suffix.len;
        if (repeated_len % auto.len != 0) return error.Unsupported;
        const count = repeated_len / auto.len;
        for (0..count) |_| try merged.append(&auto, collapse);
    }
    try merged.append(&suffix, false);
    if (merged.len == 0) return error.Invalid;
    var slots: [grid.max_tracks]grid.Slice = undefined;
    _ = grid.sizeTracks(.{ .tracks = merged.tracks[0..merged.len], .available = axis }, &slots) catch return error.Unsupported;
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
