const std = @import("std");
const style = @import("style.zig");
const box = @import("box.zig");
const sizing = @import("sizing.zig");

const TrackSize = style.TrackSize;
const LayoutError = box.LayoutError;
const TrackBreadth = style.TrackBreadth;

pub const ExpandedTrackList = struct {
    tracks: []TrackSize,
    auto_fit_start: usize = 0,
    auto_fit_end: usize = 0,

    pub fn deinit(self: *ExpandedTrackList, allocator: std.mem.Allocator) void {
        if (self.tracks.len > 0) allocator.free(self.tracks);
        self.* = .{ .tracks = &.{} };
    }
};

/// Parses a CSS grid track template string such as:
/// - `"100px 1fr 2fr auto"`
/// - `"repeat(3, 1fr)"`
/// - `"repeat(2, minmax(80px, 1fr))"`
/// - `"min-content max-content fit-content(120px)"`
/// For `repeat(auto-fill|auto-fit, ...)`, use `expandTrackTemplate` which resolves
/// the repeat count against the container's available size.
pub fn parseTrackList(allocator: std.mem.Allocator, spec: []const u8) LayoutError![]TrackSize {
    const expanded = try expandTrackTemplate(allocator, spec, 0, 0);
    return expanded.tracks;
}

/// Parses and expands a CSS grid track template string including `repeat(auto-fill|auto-fit, ...)`,
/// `repeat(N, ...)`, `minmax(min, max)`, `min-content`, `max-content`, and `fit-content(len)`.
pub fn expandTrackTemplate(
    allocator: std.mem.Allocator,
    spec: []const u8,
    available_size: f32,
    gap: f32,
) LayoutError!ExpandedTrackList {
    var prefix: std.ArrayList(TrackSize) = .empty;
    defer prefix.deinit(allocator);
    var auto_pattern: std.ArrayList(TrackSize) = .empty;
    defer auto_pattern.deinit(allocator);
    var suffix: std.ArrayList(TrackSize) = .empty;
    defer suffix.deinit(allocator);

    var auto_mode: style.GridAutoRepeatMode = .none;

    var i: usize = 0;
    while (i < spec.len) {
        while (i < spec.len and isSpace(spec[i])) : (i += 1) {}
        if (i >= spec.len) break;

        if (startsWithIgnoreCase(spec[i..], "repeat(")) {
            const open_paren = i + "repeat".len;
            const close_paren = findMatchingParen(spec, open_paren) orelse return error.InvalidTrackSpec;
            const inner = spec[open_paren + 1 .. close_paren];
            const comma = findTopLevelComma(inner) orelse return error.InvalidTrackSpec;
            const count_str = std.mem.trim(u8, inner[0..comma], " \t\r\n");
            const body_str = std.mem.trim(u8, inner[comma + 1 ..], " \t\r\n");
            if (body_str.len == 0) return error.InvalidTrackSpec;

            var body_tracks: std.ArrayList(TrackSize) = .empty;
            defer body_tracks.deinit(allocator);
            try parseFlatTrackSequence(allocator, body_str, &body_tracks);
            if (body_tracks.items.len == 0) return error.InvalidTrackSpec;

            if (std.ascii.eqlIgnoreCase(count_str, "auto-fill") or std.ascii.eqlIgnoreCase(count_str, "auto-fit")) {
                if (auto_mode != .none) return error.InvalidTrackSpec;
                auto_mode = if (std.ascii.eqlIgnoreCase(count_str, "auto-fit")) .auto_fit else .auto_fill;
                for (body_tracks.items) |tr| {
                    try auto_pattern.append(allocator, tr);
                }
            } else {
                const count = std.fmt.parseInt(usize, count_str, 10) catch return error.InvalidTrackSpec;
                if (count == 0) return error.InvalidTrackSpec;
                if (count > box.max_grid_tracks) return error.TooManyTracks;
                const dest = if (auto_mode == .none) &prefix else &suffix;
                for (0..count) |_| {
                    for (body_tracks.items) |tr| {
                        if (dest.items.len >= box.max_grid_tracks) return error.TooManyTracks;
                        try dest.append(allocator, tr);
                    }
                }
            }
            i = close_paren + 1;
            continue;
        }

        const tok = nextTopLevelToken(spec, &i) orelse return error.InvalidTrackSpec;
        const tr = parseSingleTrack(tok) orelse return error.InvalidTrackSpec;
        const dest = if (auto_mode == .none) &prefix else &suffix;
        if (dest.items.len >= box.max_grid_tracks) return error.TooManyTracks;
        try dest.append(allocator, tr);
    }

    var result: std.ArrayList(TrackSize) = .empty;
    errdefer result.deinit(allocator);

    for (prefix.items) |tr| {
        if (result.items.len >= box.max_grid_tracks) return error.TooManyTracks;
        try result.append(allocator, tr);
    }

    var auto_fit_start: usize = 0;
    var auto_fit_end: usize = 0;

    if (auto_mode != .none and auto_pattern.items.len > 0) {
        const avail = sizing.sanitizeNonNeg(available_size);
        const eff_gap = sizing.sanitizeNonNeg(gap);

        var fixed_outer: f32 = 0;
        for (prefix.items) |tr| fixed_outer += trackMinContribution(tr, avail);
        for (suffix.items) |tr| fixed_outer += trackMinContribution(tr, avail);
        const outer_count = prefix.items.len + suffix.items.len;

        var pattern_min: f32 = 0;
        for (auto_pattern.items) |tr| pattern_min += trackMinContribution(tr, avail);
        if (auto_pattern.items.len > 1) {
            pattern_min += eff_gap * @as(f32, @floatFromInt(auto_pattern.items.len - 1));
        }

        var repeats: usize = 1;
        if (avail > 0 and pattern_min > 0) {
            const outer_gaps = if (outer_count > 0) eff_gap * @as(f32, @floatFromInt(outer_count)) else 0.0;
            const rem = @max(0.0, avail - fixed_outer - outer_gaps);
            const denom = pattern_min + eff_gap;
            if (denom > 0) {
                const raw = @floor((rem + eff_gap) / denom);
                if (raw >= 1.0) {
                    const max_slots = (box.max_grid_tracks -| (prefix.items.len + suffix.items.len)) / auto_pattern.items.len;
                    const clamped: usize = @intFromFloat(@min(raw, @as(f32, @floatFromInt(@max(1, max_slots)))));
                    repeats = @max(1, clamped);
                }
            }
        }

        const start_idx = result.items.len;
        for (0..repeats) |_| {
            for (auto_pattern.items) |tr| {
                if (result.items.len + suffix.items.len >= box.max_grid_tracks) break;
                try result.append(allocator, tr);
            }
        }
        if (auto_mode == .auto_fit) {
            auto_fit_start = start_idx;
            auto_fit_end = result.items.len;
        }
    }

    for (suffix.items) |tr| {
        if (result.items.len >= box.max_grid_tracks) return error.TooManyTracks;
        try result.append(allocator, tr);
    }

    return .{
        .tracks = try result.toOwnedSlice(allocator),
        .auto_fit_start = auto_fit_start,
        .auto_fit_end = auto_fit_end,
    };
}

fn trackMinContribution(tr: TrackSize, avail: f32) f32 {
    return switch (tr) {
        .px => |v| sizing.sanitizeNonNeg(v),
        .pct => |p| sizing.sanitizeNonNeg(avail * p * 0.01),
        .fit_content => |v| sizing.sanitizeNonNeg(v),
        .minmax => |mm| switch (mm.min) {
            .px => |v| sizing.sanitizeNonNeg(v),
            .pct => |p| sizing.sanitizeNonNeg(avail * p * 0.01),
            else => switch (mm.max) {
                .px => |v| sizing.sanitizeNonNeg(v),
                .pct => |p| sizing.sanitizeNonNeg(avail * p * 0.01),
                else => 0,
            },
        },
        else => 0,
    };
}

fn parseFlatTrackSequence(allocator: std.mem.Allocator, spec: []const u8, out: *std.ArrayList(TrackSize)) LayoutError!void {
    var i: usize = 0;
    while (i < spec.len) {
        while (i < spec.len and isSpace(spec[i])) : (i += 1) {}
        if (i >= spec.len) break;
        const tok = nextTopLevelToken(spec, &i) orelse return error.InvalidTrackSpec;
        const tr = parseSingleTrack(tok) orelse return error.InvalidTrackSpec;
        if (out.items.len >= box.max_grid_tracks) return error.TooManyTracks;
        try out.append(allocator, tr);
    }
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
        } else if (depth == 0 and isSpace(c)) {
            break;
        }
    }
    if (depth != 0) return null;
    pos.* = i;
    return spec[start..i];
}

fn findMatchingParen(s: []const u8, open_idx: usize) ?usize {
    if (open_idx >= s.len or s[open_idx] != '(') return null;
    var depth: usize = 0;
    var i = open_idx;
    while (i < s.len) : (i += 1) {
        if (s[i] == '(') {
            depth += 1;
        } else if (s[i] == ')') {
            depth -= 1;
            if (depth == 0) return i;
        }
    }
    return null;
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

fn parseSingleTrack(raw: []const u8) ?TrackSize {
    const t = std.mem.trim(u8, raw, " \t\r\n");
    if (t.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(t, "auto")) return .auto;
    if (std.ascii.eqlIgnoreCase(t, "min-content")) return .min_content;
    if (std.ascii.eqlIgnoreCase(t, "max-content")) return .max_content;

    if (startsWithIgnoreCase(t, "fit-content(") and t[t.len - 1] == ')') {
        const inner = std.mem.trim(u8, t["fit-content(".len .. t.len - 1], " \t\r\n");
        const num_str = if (endsWithIgnoreCase(inner, "px")) inner[0 .. inner.len - 2] else inner;
        const v = std.fmt.parseFloat(f32, num_str) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .fit_content = v };
    }

    if (startsWithIgnoreCase(t, "minmax(") and t[t.len - 1] == ')') {
        const inner = t["minmax(".len .. t.len - 1];
        const comma = findTopLevelComma(inner) orelse return null;
        const min_b = parseTrackBreadth(inner[0..comma]) orelse return null;
        const max_b = parseTrackBreadth(inner[comma + 1 ..]) orelse return null;
        // Per CSS Grid Level 1, `<flex>` is invalid as the minimum of `minmax()`.
        if (min_b == .fr) return null;
        return .{ .minmax = .{ .min = min_b, .max = max_b } };
    }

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
