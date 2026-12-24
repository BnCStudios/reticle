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

pub fn lerpPremulColor(c0: layout_mod.Color, c1: layout_mod.Color, f: f32) layout_mod.Color {
    if (c0.a == 255 and c1.a == 255) {
        const inv = 1.0 - f;
        return .{
            .r = clampByte(@as(f32, @floatFromInt(c0.r)) * inv + @as(f32, @floatFromInt(c1.r)) * f),
            .g = clampByte(@as(f32, @floatFromInt(c0.g)) * inv + @as(f32, @floatFromInt(c1.g)) * f),
            .b = clampByte(@as(f32, @floatFromInt(c0.b)) * inv + @as(f32, @floatFromInt(c1.b)) * f),
            .a = 255,
        };
    }
    const inv = 1.0 - f;
    const a0 = @as(f32, @floatFromInt(c0.a)) / 255.0;
    const a1 = @as(f32, @floatFromInt(c1.a)) / 255.0;
    const a = a0 * inv + a1 * f;
    if (a <= 1e-6) return layout_mod.Color.transparent;
    const r = (@as(f32, @floatFromInt(c0.r)) * a0 * inv + @as(f32, @floatFromInt(c1.r)) * a1 * f) / a;
    const g = (@as(f32, @floatFromInt(c0.g)) * a0 * inv + @as(f32, @floatFromInt(c1.g)) * a1 * f) / a;
    const b = (@as(f32, @floatFromInt(c0.b)) * a0 * inv + @as(f32, @floatFromInt(c1.b)) * a1 * f) / a;
    return .{
        .r = clampByte(r),
        .g = clampByte(g),
        .b = clampByte(b),
        .a = clampByte(a * 255.0),
    };
}

fn clampByte(v: f32) u8 {
    if (!std.math.isFinite(v)) return 0;
    return @intFromFloat(@round(std.math.clamp(v, 0.0, 255.0)));
}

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
