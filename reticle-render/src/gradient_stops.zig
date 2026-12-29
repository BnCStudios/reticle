const std = @import("std");
const layout_mod = @import("layout");
const css_mod = @import("css");

pub const max_stops: usize = 64;
pub const max_gradient_input_bytes: usize = 16 * 1024;

pub const StopPosition = union(enum) {
    auto,
    percent: f32,
    px: f32,
};

pub const ColorStop = struct {
    color: layout_mod.Color,
    pos: StopPosition = .auto,
};

pub const ResolvedStop = struct {
    color: layout_mod.Color,
    t: f32,
};

/// Positions as parts of the gradient line, which is `line_len` pixels long, per
/// CSS Images 3 §3.4.3. A position that is no finite number counts as missing.
pub fn resolve(stops: []const ColorStop, line_len: f32, out: *[max_stops]ResolvedStop) usize {
    const n = @min(stops.len, max_stops);
    if (n == 0) return 0;

    var specified: [max_stops]bool = @splat(false);
    for (stops[0..n], out[0..n], specified[0..n]) |stop, *to, *known| {
        const t: f32 = switch (stop.pos) {
            .auto => std.math.nan(f32),
            .percent => |p| p / 100.0,
            .px => |px| if (line_len > 1e-6) px / line_len else px * 0.0,
        };
        known.* = !std.math.isNan(t) and switch (stop.pos) {
            .auto => false,
            inline else => |v| std.math.isFinite(v),
        };
        to.* = .{ .color = stop.color, .t = if (known.*) std.math.clamp(t, -farthest, farthest) else 0.0 };
    }

    // Step 1: Default first stop to 0% and last stop to 100%.
    specified[0] = true;
    if (n > 1 and !specified[n - 1]) {
        out[n - 1].t = 1.0;
        specified[n - 1] = true;
    }

    // Step 2: Clamp specified stops to be monotonically non-decreasing.
    var max_so_far: f32 = out[0].t;
    for (out[1..n], specified[1..n]) |*stop, known| if (known) {
        max_so_far = @max(max_so_far, stop.t);
        stop.t = max_so_far;
    };

    // Step 3: Evenly space any unspecified runs between surrounding specified stops.
    var start: usize = 1;
    while (start < n) : (start += 1) {
        if (specified[start]) continue;
        var end = start + 1;
        while (!specified[end]) end += 1;
        const before = out[start - 1].t;
        const after = out[end].t;
        const parts: f32 = @floatFromInt(end - (start - 1));
        for (out[start..end], 1..) |*stop, k| {
            stop.t = before + (after - before) * (@as(f32, @floatFromInt(k)) / parts);
        }
        start = end;
    }
    return n;
}

/// Positions beyond this are moved here, so that sums of them stay finite.
const farthest = 1e30;

pub const GradientCall = struct {
    repeating: bool,
    inner: []const u8,
};

pub fn isIdentChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '-' or c == '_';
}

pub fn splitTopLevelCommas(s: []const u8, out: [][]const u8) ?usize {
    var count: usize = 0;
    var depth: usize = 0;
    var start: usize = 0;

    for (s, 0..) |c, i| {
        if (c == '(') {
            depth += 1;
        } else if (c == ')') {
            if (depth == 0) return null;
            depth -= 1;
        } else if (c == ',' and depth == 0) {
            if (count >= out.len) return null;
            const part = css_mod.parser.trimCss(s[start..i]);
            if (part.len == 0) return null;
            out[count] = part;
            count += 1;
            start = i + 1;
        }
    }
    if (depth != 0) return null;
    if (count >= out.len) return null;
    const tail = css_mod.parser.trimCss(s[start..]);
    if (tail.len == 0) return null;
    out[count] = tail;
    count += 1;
    return count;
}

const ParsedStop = struct {
    color: layout_mod.Color,
    pos1: StopPosition = .auto,
    pos2: ?StopPosition = null,
};

pub fn parseColorStop(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
) ?ParsedStop {
    var tokens: [3][]const u8 = undefined;
    const tok_count = splitTopLevelWhitespace(raw, &tokens) orelse return null;
    if (tok_count == 0) return null;

    const cv = css_mod.values.parseColorWithScheme(tokens[0], scheme) orelse return null;
    const col: layout_mod.Color = switch (cv) {
        .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
        .transparent => layout_mod.Color.transparent,
        .current_color => current_color,
    };

    var out: ParsedStop = .{ .color = col };
    if (tok_count >= 2) {
        out.pos1 = parseStopPosition(tokens[1], len_ctx) orelse return null;
    }
    if (tok_count == 3) {
        out.pos2 = parseStopPosition(tokens[2], len_ctx) orelse return null;
    }
    return out;
}

pub fn splitTopLevelWhitespace(s: []const u8, out: [][]const u8) ?usize {
    var count: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        while (i < s.len and isCssSpace(s[i])) : (i += 1) {}
        if (i >= s.len) break;
        if (count >= out.len) return null;
        const start = i;
        var depth: usize = 0;
        while (i < s.len) : (i += 1) {
            if (s[i] == '(') {
                depth += 1;
            } else if (s[i] == ')') {
                if (depth == 0) return null;
                depth -= 1;
            } else if (isCssSpace(s[i]) and depth == 0) {
                break;
            }
        }
        if (depth != 0) return null;
        out[count] = s[start..i];
        count += 1;
    }
    return count;
}

fn parseStopPosition(tok: []const u8, len_ctx: css_mod.LengthContext) ?StopPosition {
    const len = css_mod.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(len.value)) return null;
    return switch (len.unit) {
        .percent => .{ .percent = len.value },
        else => .{ .px = len.toPx(len_ctx) },
    };
}

pub fn isCssSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == '\x0c';
}
