const std = @import("std");
const parser = @import("parser.zig");
const values = @import("values.zig");

pub const max_color_depth: u8 = 8;

pub const ColorSpace = enum {
    srgb,
    srgb_linear,
    oklch,
    oklab,
    lab,
    lch,
    hsl,
    hwb,
};

pub const HueMethod = enum {
    shorter,
    longer,
    increasing,
    decreasing,
};

const RgbaF = struct {
    r: f64,
    g: f64,
    b: f64,
    a: f64,

    fn toColor(self: RgbaF) ?values.Color {
        if (!std.math.isFinite(self.r) or !std.math.isFinite(self.g) or
            !std.math.isFinite(self.b) or !std.math.isFinite(self.a))
        {
            return null;
        }
        return .{
            .r = clampByteF64(self.r * 255.0),
            .g = clampByteF64(self.g * 255.0),
            .b = clampByteF64(self.b * 255.0),
            .a = clampByteF64(self.a * 255.0),
        };
    }

    fn fromColor(c: values.Color) RgbaF {
        return .{
            .r = @as(f64, @floatFromInt(c.r)) / 255.0,
            .g = @as(f64, @floatFromInt(c.g)) / 255.0,
            .b = @as(f64, @floatFromInt(c.b)) / 255.0,
            .a = @as(f64, @floatFromInt(c.a)) / 255.0,
        };
    }
};

const Channel = struct {
    val: f64 = 0.0,
    is_none: bool = false,
};

/// Parses CSS Color 4 / Color 5 color values with an explicit color-scheme for `light-dark()`.
pub fn parseColorWithScheme(raw: []const u8, scheme: parser.ColorScheme) ?values.ColorValue {
    return parseColorDepth(raw, scheme, 0);
}

fn parseColorDepth(raw: []const u8, scheme: parser.ColorScheme, depth: u8) ?values.ColorValue {
    if (depth >= max_color_depth) return null;
    const s = parser.trimCss(raw);
    if (s.len == 0) return null;

    if (std.ascii.eqlIgnoreCase(s, "transparent")) return .transparent;
    if (std.ascii.eqlIgnoreCase(s, "currentcolor")) return .current_color;

    if (s[0] == '#') {
        const c = parseHexColor(s[1..]) orelse return null;
        return .{ .rgba = c };
    }

    if (std.ascii.startsWithIgnoreCase(s, "rgb(") or std.ascii.startsWithIgnoreCase(s, "rgba(")) {
        const c = parseRgbFunc(s) orelse return null;
        return .{ .rgba = c };
    }

    if (std.ascii.startsWithIgnoreCase(s, "hsl(") or std.ascii.startsWithIgnoreCase(s, "hsla(")) {
        const c = parseHslFunc(s) orelse return null;
        return .{ .rgba = c };
    }

    if (std.ascii.startsWithIgnoreCase(s, "hwb(")) {
        const c = parseHwbFunc(s) orelse return null;
        return .{ .rgba = c };
    }

    if (std.ascii.startsWithIgnoreCase(s, "oklch(")) {
        const c = parseOklchFunc(s) orelse return null;
        return .{ .rgba = c };
    }

    if (std.ascii.startsWithIgnoreCase(s, "oklab(")) {
        const c = parseOklabFunc(s) orelse return null;
        return .{ .rgba = c };
    }

    if (std.ascii.startsWithIgnoreCase(s, "lab(")) {
        const c = parseLabFunc(s) orelse return null;
        return .{ .rgba = c };
    }

    if (std.ascii.startsWithIgnoreCase(s, "lch(")) {
        const c = parseLchFunc(s) orelse return null;
        return .{ .rgba = c };
    }

    if (std.ascii.startsWithIgnoreCase(s, "color-mix(")) {
        const c = parseColorMixFunc(s, scheme, depth + 1) orelse return null;
        return .{ .rgba = c };
    }

    if (std.ascii.startsWithIgnoreCase(s, "light-dark(")) {
        return parseLightDarkFunc(s, scheme, depth + 1);
    }

    if (values.lookupNamedColor(s)) |c| {
        return .{ .rgba = c };
    }
    return null;
}

fn parseHexColor(hex: []const u8) ?values.Color {
    return switch (hex.len) {
        3 => .{
            .r = expandHexNibble(hex[0]) orelse return null,
            .g = expandHexNibble(hex[1]) orelse return null,
            .b = expandHexNibble(hex[2]) orelse return null,
            .a = 255,
        },
        4 => .{
            .r = expandHexNibble(hex[0]) orelse return null,
            .g = expandHexNibble(hex[1]) orelse return null,
            .b = expandHexNibble(hex[2]) orelse return null,
            .a = expandHexNibble(hex[3]) orelse return null,
        },
        6 => .{
            .r = std.fmt.parseInt(u8, hex[0..2], 16) catch return null,
            .g = std.fmt.parseInt(u8, hex[2..4], 16) catch return null,
            .b = std.fmt.parseInt(u8, hex[4..6], 16) catch return null,
            .a = 255,
        },
        8 => .{
            .r = std.fmt.parseInt(u8, hex[0..2], 16) catch return null,
            .g = std.fmt.parseInt(u8, hex[2..4], 16) catch return null,
            .b = std.fmt.parseInt(u8, hex[4..6], 16) catch return null,
            .a = std.fmt.parseInt(u8, hex[6..8], 16) catch return null,
        },
        else => null,
    };
}

fn expandHexNibble(c: u8) ?u8 {
    const d = std.fmt.charToDigit(c, 16) catch return null;
    return d * 17;
}

fn extractFuncInner(s: []const u8) ?[]const u8 {
    const open = std.mem.indexOfScalar(u8, s, '(') orelse return null;
    if (s.len == 0 or s[s.len - 1] != ')') return null;
    return parser.trimCss(s[open + 1 .. s.len - 1]);
}

const SplitArgs = struct {
    args: [4][]const u8 = undefined,
    count: usize = 0,
    is_legacy_comma: bool = false,
};

fn splitColorArgs(inner: []const u8, allow_comma: bool) ?SplitArgs {
    var out = SplitArgs{};
    if (std.mem.indexOfScalar(u8, inner, ',') != null) {
        if (!allow_comma) return null;
        if (std.mem.indexOfScalar(u8, inner, '/') != null) return null;
        out.is_legacy_comma = true;
        var it = std.mem.splitScalar(u8, inner, ',');
        while (it.next()) |part| {
            if (out.count >= 4) return null;
            const t = parser.trimCss(part);
            if (t.len == 0) return null;
            out.args[out.count] = t;
            out.count += 1;
        }
        return out;
    }

    var slash_parts = std.mem.splitScalar(u8, inner, '/');
    const main = parser.trimCss(slash_parts.next() orelse return null);
    var ws_it = std.mem.tokenizeAny(u8, main, " \t\n\r\x0c");
    while (ws_it.next()) |part| {
        if (out.count >= 3) return null;
        out.args[out.count] = part;
        out.count += 1;
    }
    if (out.count != 3) return null;
    if (slash_parts.next()) |alpha_raw| {
        const at = parser.trimCss(alpha_raw);
        if (at.len == 0) return null;
        // Reject extra whitespace-separated tokens after '/'.
        var a_ws = std.mem.tokenizeAny(u8, at, " \t\n\r\x0c");
        const first_a = a_ws.next() orelse return null;
        if (a_ws.next() != null) return null;
        out.args[out.count] = first_a;
        out.count += 1;
    }
    if (slash_parts.next() != null) return null;
    return out;
}

fn parseRgbFunc(s: []const u8) ?values.Color {
    const inner = extractFuncInner(s) orelse return null;
    const sa = splitColorArgs(inner, true) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;

    const r = parseRgbChannel(sa.args[0], !sa.is_legacy_comma) orelse return null;
    const g = parseRgbChannel(sa.args[1], !sa.is_legacy_comma) orelse return null;
    const b = parseRgbChannel(sa.args[2], !sa.is_legacy_comma) orelse return null;
    const a: f64 = if (sa.count == 4)
        (parseAlpha01(sa.args[3], !sa.is_legacy_comma) orelse return null)
    else
        1.0;
    return (RgbaF{ .r = r, .g = g, .b = b, .a = a }).toColor();
}

fn parseHslFunc(s: []const u8) ?values.Color {
    const inner = extractFuncInner(s) orelse return null;
    const sa = splitColorArgs(inner, true) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;

    const allow_none = !sa.is_legacy_comma;
    const h = parseHueChannel(sa.args[0], allow_none) orelse return null;
    const sat = parseUnitOrPercent(sa.args[1], 100.0, 100.0, allow_none, sa.is_legacy_comma) orelse return null;
    const lit = parseUnitOrPercent(sa.args[2], 100.0, 100.0, allow_none, sa.is_legacy_comma) orelse return null;
    const a: f64 = if (sa.count == 4)
        (parseAlpha01(sa.args[3], allow_none) orelse return null)
    else
        1.0;

    const rgb = hslToSrgb(h.val, std.math.clamp(sat.val / 100.0, 0.0, 1.0), std.math.clamp(lit.val / 100.0, 0.0, 1.0));
    return (RgbaF{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = a }).toColor();
}

fn parseHwbFunc(s: []const u8) ?values.Color {
    const inner = extractFuncInner(s) orelse return null;
    const sa = splitColorArgs(inner, false) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;

    const h = parseHueChannel(sa.args[0], true) orelse return null;
    const w = parseUnitOrPercent(sa.args[1], 100.0, 100.0, true, false) orelse return null;
    const b = parseUnitOrPercent(sa.args[2], 100.0, 100.0, true, false) orelse return null;
    const a: f64 = if (sa.count == 4) (parseAlpha01(sa.args[3], true) orelse return null) else 1.0;

    const rgb = hwbToSrgb(h.val, w.val / 100.0, b.val / 100.0);
    return (RgbaF{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = a }).toColor();
}

fn parseOklabFunc(s: []const u8) ?values.Color {
    const inner = extractFuncInner(s) orelse return null;
    const sa = splitColorArgs(inner, false) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;

    const l = parseUnitOrPercent(sa.args[0], 1.0, 1.0, true, false) orelse return null;
    const ca = parseUnitOrPercent(sa.args[1], 0.4, 1.0, true, false) orelse return null;
    const cb = parseUnitOrPercent(sa.args[2], 0.4, 1.0, true, false) orelse return null;
    const alpha: f64 = if (sa.count == 4) (parseAlpha01(sa.args[3], true) orelse return null) else 1.0;

    const l_clamped = std.math.clamp(l.val, 0.0, 1.0);
    const rgb = oklabToSrgb(l_clamped, ca.val, cb.val);
    return (RgbaF{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = alpha }).toColor();
}

fn parseOklchFunc(s: []const u8) ?values.Color {
    const inner = extractFuncInner(s) orelse return null;
    const sa = splitColorArgs(inner, false) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;

    const l = parseUnitOrPercent(sa.args[0], 1.0, 1.0, true, false) orelse return null;
    const c = parseUnitOrPercent(sa.args[1], 0.4, 1.0, true, false) orelse return null;
    const h = parseHueChannel(sa.args[2], true) orelse return null;
    const alpha: f64 = if (sa.count == 4) (parseAlpha01(sa.args[3], true) orelse return null) else 1.0;

    const l_clamped = std.math.clamp(l.val, 0.0, 1.0);
    const c_clamped = @max(0.0, c.val);
    const rad = h.val * (std.math.pi / 180.0);
    const rgb = oklabToSrgb(l_clamped, c_clamped * @cos(rad), c_clamped * @sin(rad));
    return (RgbaF{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = alpha }).toColor();
}

fn parseLabFunc(s: []const u8) ?values.Color {
    const inner = extractFuncInner(s) orelse return null;
    const sa = splitColorArgs(inner, false) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;

    const l = parseUnitOrPercent(sa.args[0], 100.0, 1.0, true, false) orelse return null;
    const ca = parseUnitOrPercent(sa.args[1], 125.0, 1.0, true, false) orelse return null;
    const cb = parseUnitOrPercent(sa.args[2], 125.0, 1.0, true, false) orelse return null;
    const alpha: f64 = if (sa.count == 4) (parseAlpha01(sa.args[3], true) orelse return null) else 1.0;

    const l_clamped = std.math.clamp(l.val, 0.0, 100.0);
    const rgb = labToSrgb(l_clamped, ca.val, cb.val);
    return (RgbaF{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = alpha }).toColor();
}

fn parseLchFunc(s: []const u8) ?values.Color {
    const inner = extractFuncInner(s) orelse return null;
    const sa = splitColorArgs(inner, false) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;

    const l = parseUnitOrPercent(sa.args[0], 100.0, 1.0, true, false) orelse return null;
    const c = parseUnitOrPercent(sa.args[1], 150.0, 1.0, true, false) orelse return null;
    const h = parseHueChannel(sa.args[2], true) orelse return null;
    const alpha: f64 = if (sa.count == 4) (parseAlpha01(sa.args[3], true) orelse return null) else 1.0;

    const l_clamped = std.math.clamp(l.val, 0.0, 100.0);
    const c_clamped = @max(0.0, c.val);
    const rad = h.val * (std.math.pi / 180.0);
    const rgb = labToSrgb(l_clamped, c_clamped * @cos(rad), c_clamped * @sin(rad));
    return (RgbaF{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = alpha }).toColor();
}

fn parseLightDarkFunc(s: []const u8, scheme: parser.ColorScheme, depth: u8) ?values.ColorValue {
    const inner = extractFuncInner(s) orelse return null;
    var parts: [3][]const u8 = undefined;
    const count = splitTopLevelCommas(inner, &parts) orelse return null;
    if (count != 2) return null;
    // Validate both branches so invalid syntax in the inactive branch is still rejected.
    const light_c = parseColorDepth(parts[0], .light, depth) orelse return null;
    const dark_c = parseColorDepth(parts[1], .dark, depth) orelse return null;
    return switch (scheme) {
        .light => light_c,
        .dark => dark_c,
    };
}

const MixArg = struct {
    color: RgbaF,
    percent: ?f64,
};

fn parseColorMixFunc(s: []const u8, scheme: parser.ColorScheme, depth: u8) ?values.Color {
    const inner = extractFuncInner(s) orelse return null;
    var parts: [4][]const u8 = undefined;
    const count = splitTopLevelCommas(inner, &parts) orelse return null;
    if (count != 3) return null;

    const method = parseColorMixMethod(parts[0]) orelse return null;
    const a1 = parseColorMixArg(parts[1], scheme, depth) orelse return null;
    const a2 = parseColorMixArg(parts[2], scheme, depth) orelse return null;

    var p1: f64 = undefined;
    var p2: f64 = undefined;
    if (a1.percent == null and a2.percent == null) {
        p1 = 50.0;
        p2 = 50.0;
    } else if (a1.percent != null and a2.percent == null) {
        p1 = a1.percent.?;
        p2 = 100.0 - p1;
    } else if (a1.percent == null and a2.percent != null) {
        p2 = a2.percent.?;
        p1 = 100.0 - p2;
    } else {
        p1 = a1.percent.?;
        p2 = a2.percent.?;
    }

    if (p1 < 0.0 or p1 > 100.0 or p2 < 0.0 or p2 > 100.0) return null;
    const sum = p1 + p2;
    if (sum <= 0.0 or !std.math.isFinite(sum)) return null;

    var alpha_mult: f64 = 1.0;
    if (sum < 100.0) {
        alpha_mult = sum / 100.0;
    }
    const w1 = p1 / sum;
    const w2 = p2 / sum;

    const mixed = mixColors(method.space, method.hue, a1.color, w1, a2.color, w2, alpha_mult);
    return mixed.toColor();
}

const MixMethod = struct {
    space: ColorSpace,
    hue: HueMethod = .shorter,
};

fn parseColorMixMethod(raw: []const u8) ?MixMethod {
    var toks: [4][]const u8 = undefined;
    var n: usize = 0;
    var it = std.mem.tokenizeAny(u8, parser.trimCss(raw), " \t\n\r\x0c");
    while (it.next()) |t| {
        if (n >= 4) return null;
        toks[n] = t;
        n += 1;
    }
    if (n < 2) return null;
    if (!std.ascii.eqlIgnoreCase(toks[0], "in")) return null;

    const space: ColorSpace = if (std.ascii.eqlIgnoreCase(toks[1], "srgb"))
        .srgb
    else if (std.ascii.eqlIgnoreCase(toks[1], "srgb-linear"))
        .srgb_linear
    else if (std.ascii.eqlIgnoreCase(toks[1], "oklch"))
        .oklch
    else if (std.ascii.eqlIgnoreCase(toks[1], "oklab"))
        .oklab
    else if (std.ascii.eqlIgnoreCase(toks[1], "lab"))
        .lab
    else if (std.ascii.eqlIgnoreCase(toks[1], "lch"))
        .lch
    else if (std.ascii.eqlIgnoreCase(toks[1], "hsl"))
        .hsl
    else if (std.ascii.eqlIgnoreCase(toks[1], "hwb"))
        .hwb
    else
        return null;

    const is_polar = (space == .oklch or space == .lch or space == .hsl or space == .hwb);
    if (n == 2) return .{ .space = space, .hue = .shorter };
    if (n == 4 and is_polar and std.ascii.eqlIgnoreCase(toks[3], "hue")) {
        const hue: HueMethod = if (std.ascii.eqlIgnoreCase(toks[2], "shorter"))
            .shorter
        else if (std.ascii.eqlIgnoreCase(toks[2], "longer"))
            .longer
        else if (std.ascii.eqlIgnoreCase(toks[2], "increasing"))
            .increasing
        else if (std.ascii.eqlIgnoreCase(toks[2], "decreasing"))
            .decreasing
        else
            return null;
        return .{ .space = space, .hue = hue };
    }
    return null;
}

fn parseColorMixArg(raw: []const u8, scheme: parser.ColorScheme, depth: u8) ?MixArg {
    const s = parser.trimCss(raw);
    if (s.len == 0) return null;

    // Split top-level whitespace tokens (respecting nested parentheses).
    var toks: [3][]const u8 = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        while (i < s.len and parser.isWhitespace(s[i])) : (i += 1) {}
        if (i >= s.len) break;
        const start = i;
        var pdepth: usize = 0;
        while (i < s.len) : (i += 1) {
            if (s[i] == '(') {
                pdepth += 1;
            } else if (s[i] == ')') {
                if (pdepth == 0) return null;
                pdepth -= 1;
            } else if (pdepth == 0 and parser.isWhitespace(s[i])) {
                break;
            }
        }
        if (pdepth != 0) return null;
        if (n >= 2) return null;
        toks[n] = s[start..i];
        n += 1;
    }

    if (n == 0) return null;
    if (n == 1) {
        const c = resolveMixColorToken(toks[0], scheme, depth) orelse return null;
        return .{ .color = c, .percent = null };
    }

    // Either `<color> <percent>` or `<percent> <color>`.
    if (parseMixPercent(toks[1])) |pct| {
        const c = resolveMixColorToken(toks[0], scheme, depth) orelse return null;
        return .{ .color = c, .percent = pct };
    }
    if (parseMixPercent(toks[0])) |pct| {
        const c = resolveMixColorToken(toks[1], scheme, depth) orelse return null;
        return .{ .color = c, .percent = pct };
    }
    return null;
}

fn resolveMixColorToken(tok: []const u8, scheme: parser.ColorScheme, depth: u8) ?RgbaF {
    const cv = parseColorDepth(tok, scheme, depth) orelse return null;
    return switch (cv) {
        .rgba => |c| RgbaF.fromColor(c),
        .transparent => .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.0 },
        .current_color => null,
    };
}

fn parseMixPercent(raw: []const u8) ?f64 {
    const s = parser.trimCss(raw);
    if (s.len < 2 or s[s.len - 1] != '%') return null;
    const v = std.fmt.parseFloat(f64, s[0 .. s.len - 1]) catch return null;
    if (!std.math.isFinite(v) or v < 0.0 or v > 100.0) return null;
    return v;
}

fn splitTopLevelCommas(s: []const u8, out: [][]const u8) ?usize {
    var count: usize = 0;
    var pdepth: usize = 0;
    var start: usize = 0;
    for (s, 0..) |c, idx| {
        if (c == '(') {
            pdepth += 1;
        } else if (c == ')') {
            if (pdepth == 0) return null;
            pdepth -= 1;
        } else if (c == ',' and pdepth == 0) {
            if (count >= out.len) return null;
            const part = parser.trimCss(s[start..idx]);
            if (part.len == 0) return null;
            out[count] = part;
            count += 1;
            start = idx + 1;
        }
    }
    if (pdepth != 0) return null;
    if (count >= out.len) return null;
    const last = parser.trimCss(s[start..]);
    if (last.len == 0) return null;
    out[count] = last;
    count += 1;
    return count;
}

fn mixColors(space: ColorSpace, hue_method: HueMethod, c1: RgbaF, w1: f64, c2: RgbaF, w2: f64, alpha_mult: f64) RgbaF {
    const a1 = std.math.clamp(c1.a, 0.0, 1.0);
    const a2 = std.math.clamp(c2.a, 0.0, 1.0);
    const out_a = (a1 * w1 + a2 * w2) * alpha_mult;
    const premul_denom = a1 * w1 + a2 * w2;
    const pw1: f64 = if (premul_denom > 1e-12) (a1 * w1) / premul_denom else w1;
    const pw2: f64 = if (premul_denom > 1e-12) (a2 * w2) / premul_denom else w2;

    const rgb: [3]f64 = switch (space) {
        .srgb => .{
            c1.r * pw1 + c2.r * pw2,
            c1.g * pw1 + c2.g * pw2,
            c1.b * pw1 + c2.b * pw2,
        },
        .srgb_linear => blk: {
            const lr1 = srgbToLinear(c1.r);
            const lg1 = srgbToLinear(c1.g);
            const lb1 = srgbToLinear(c1.b);
            const lr2 = srgbToLinear(c2.r);
            const lg2 = srgbToLinear(c2.g);
            const lb2 = srgbToLinear(c2.b);
            break :blk .{
                linearToSrgb(lr1 * pw1 + lr2 * pw2),
                linearToSrgb(lg1 * pw1 + lg2 * pw2),
                linearToSrgb(lb1 * pw1 + lb2 * pw2),
            };
        },
        .oklab => blk: {
            const o1 = srgbToOklab(c1.r, c1.g, c1.b);
            const o2 = srgbToOklab(c2.r, c2.g, c2.b);
            break :blk oklabToSrgb(
                o1[0] * pw1 + o2[0] * pw2,
                o1[1] * pw1 + o2[1] * pw2,
                o1[2] * pw1 + o2[2] * pw2,
            );
        },
        .oklch => blk: {
            const o1 = srgbToOklab(c1.r, c1.g, c1.b);
            const o2 = srgbToOklab(c2.r, c2.g, c2.b);
            const ch1 = @sqrt(o1[1] * o1[1] + o1[2] * o1[2]);
            const ch2 = @sqrt(o2[1] * o2[1] + o2[2] * o2[2]);
            const h1_opt: ?f64 = if (ch1 > 1e-6) normHue(std.math.atan2(o1[2], o1[1]) * (180.0 / std.math.pi)) else null;
            const h2_opt: ?f64 = if (ch2 > 1e-6) normHue(std.math.atan2(o2[2], o2[1]) * (180.0 / std.math.pi)) else null;
            const l = o1[0] * pw1 + o2[0] * pw2;
            const c = ch1 * pw1 + ch2 * pw2;
            const h = interpHue(h1_opt, h2_opt, w2, hue_method);
            const rad = h * (std.math.pi / 180.0);
            break :blk oklabToSrgb(l, c * @cos(rad), c * @sin(rad));
        },
        .lab => blk: {
            const l1 = srgbToLab(c1.r, c1.g, c1.b);
            const l2 = srgbToLab(c2.r, c2.g, c2.b);
            break :blk labToSrgb(
                l1[0] * pw1 + l2[0] * pw2,
                l1[1] * pw1 + l2[1] * pw2,
                l1[2] * pw1 + l2[2] * pw2,
            );
        },
        .lch => blk: {
            const l1 = srgbToLab(c1.r, c1.g, c1.b);
            const l2 = srgbToLab(c2.r, c2.g, c2.b);
            const ch1 = @sqrt(l1[1] * l1[1] + l1[2] * l1[2]);
            const ch2 = @sqrt(l2[1] * l2[1] + l2[2] * l2[2]);
            const h1_opt: ?f64 = if (ch1 > 1e-4) normHue(std.math.atan2(l1[2], l1[1]) * (180.0 / std.math.pi)) else null;
            const h2_opt: ?f64 = if (ch2 > 1e-4) normHue(std.math.atan2(l2[2], l2[1]) * (180.0 / std.math.pi)) else null;
            const l = l1[0] * pw1 + l2[0] * pw2;
            const c = ch1 * pw1 + ch2 * pw2;
            const h = interpHue(h1_opt, h2_opt, w2, hue_method);
            const rad = h * (std.math.pi / 180.0);
            break :blk labToSrgb(l, c * @cos(rad), c * @sin(rad));
        },
        .hsl => blk: {
            const p1 = srgbToHsl(c1.r, c1.g, c1.b);
            const p2 = srgbToHsl(c2.r, c2.g, c2.b);
            const h1_opt: ?f64 = if (p1[1] > 1e-6) p1[0] else null;
            const h2_opt: ?f64 = if (p2[1] > 1e-6) p2[0] else null;
            const h = interpHue(h1_opt, h2_opt, w2, hue_method);
            const sat = p1[1] * pw1 + p2[1] * pw2;
            const lit = p1[2] * pw1 + p2[2] * pw2;
            break :blk hslToSrgb(h, sat, lit);
        },
        .hwb => blk: {
            const p1 = srgbToHwb(c1.r, c1.g, c1.b);
            const p2 = srgbToHwb(c2.r, c2.g, c2.b);
            const h1_opt: ?f64 = if (p1[1] + p1[2] < 1.0 - 1e-6) p1[0] else null;
            const h2_opt: ?f64 = if (p2[1] + p2[2] < 1.0 - 1e-6) p2[0] else null;
            const h = interpHue(h1_opt, h2_opt, w2, hue_method);
            const wh = p1[1] * pw1 + p2[1] * pw2;
            const bl = p1[2] * pw1 + p2[2] * pw2;
            break :blk hwbToSrgb(h, wh, bl);
        },
    };
    return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = out_a };
}

fn interpHue(h1_opt: ?f64, h2_opt: ?f64, t: f64, method: HueMethod) f64 {
    if (h1_opt == null and h2_opt == null) return 0.0;
    if (h1_opt == null) return h2_opt.?;
    if (h2_opt == null) return h1_opt.?;

    var a = normHue(h1_opt.?);
    var b = normHue(h2_opt.?);
    switch (method) {
        .shorter => {
            const diff = b - a;
            if (diff > 180.0) {
                a += 360.0;
            } else if (diff < -180.0) {
                b += 360.0;
            }
        },
        .longer => {
            const diff = b - a;
            if (diff > 0.0 and diff < 180.0) {
                a += 360.0;
            } else if (diff > -180.0 and diff <= 0.0) {
                b += 360.0;
            }
        },
        .increasing => {
            if (b < a) b += 360.0;
        },
        .decreasing => {
            if (a < b) a += 360.0;
        },
    }
    return normHue(a + (b - a) * t);
}

fn parseRgbChannel(raw: []const u8, allow_none: bool) ?f64 {
    const s = parser.trimCss(raw);
    if (s.len == 0) return null;
    if (allow_none and std.ascii.eqlIgnoreCase(s, "none")) return 0.0;
    if (s[s.len - 1] == '%') {
        const v = std.fmt.parseFloat(f64, s[0 .. s.len - 1]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return std.math.clamp(v / 100.0, 0.0, 1.0);
    }
    const v = std.fmt.parseFloat(f64, s) catch return null;
    if (!std.math.isFinite(v)) return null;
    return std.math.clamp(v / 255.0, 0.0, 1.0);
}

fn parseAlpha01(raw: []const u8, allow_none: bool) ?f64 {
    const s = parser.trimCss(raw);
    if (s.len == 0) return null;
    if (allow_none and std.ascii.eqlIgnoreCase(s, "none")) return 0.0;
    if (s[s.len - 1] == '%') {
        const v = std.fmt.parseFloat(f64, s[0 .. s.len - 1]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return std.math.clamp(v / 100.0, 0.0, 1.0);
    }
    const v = std.fmt.parseFloat(f64, s) catch return null;
    if (!std.math.isFinite(v)) return null;
    return std.math.clamp(v, 0.0, 1.0);
}

fn parseUnitOrPercent(raw: []const u8, pct_scale: f64, num_scale: f64, allow_none: bool, require_pct: bool) ?Channel {
    const s = parser.trimCss(raw);
    if (s.len == 0) return null;
    if (allow_none and std.ascii.eqlIgnoreCase(s, "none")) {
        return .{ .val = 0.0, .is_none = true };
    }
    if (s[s.len - 1] == '%') {
        const v = std.fmt.parseFloat(f64, s[0 .. s.len - 1]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return .{ .val = (v / 100.0) * pct_scale };
    }
    if (require_pct) return null;
    const v = std.fmt.parseFloat(f64, s) catch return null;
    if (!std.math.isFinite(v)) return null;
    return .{ .val = v * num_scale };
}

fn parseHueChannel(raw: []const u8, allow_none: bool) ?Channel {
    const s = parser.trimCss(raw);
    if (s.len == 0) return null;
    if (allow_none and std.ascii.eqlIgnoreCase(s, "none")) {
        return .{ .val = 0.0, .is_none = true };
    }
    var deg: f64 = undefined;
    if (s.len >= 3 and std.ascii.eqlIgnoreCase(s[s.len - 3 ..], "deg")) {
        deg = std.fmt.parseFloat(f64, s[0 .. s.len - 3]) catch return null;
    } else if (s.len >= 4 and std.ascii.eqlIgnoreCase(s[s.len - 4 ..], "turn")) {
        const v = std.fmt.parseFloat(f64, s[0 .. s.len - 4]) catch return null;
        deg = v * 360.0;
    } else if (s.len >= 4 and std.ascii.eqlIgnoreCase(s[s.len - 4 ..], "grad")) {
        const v = std.fmt.parseFloat(f64, s[0 .. s.len - 4]) catch return null;
        deg = v * 0.9;
    } else if (s.len >= 3 and std.ascii.eqlIgnoreCase(s[s.len - 3 ..], "rad")) {
        const v = std.fmt.parseFloat(f64, s[0 .. s.len - 3]) catch return null;
        deg = v * (180.0 / std.math.pi);
    } else {
        deg = std.fmt.parseFloat(f64, s) catch return null;
    }
    if (!std.math.isFinite(deg)) return null;
    return .{ .val = normHue(deg) };
}

fn normHue(deg: f64) f64 {
    var d = @mod(deg, 360.0);
    if (d < 0.0) d += 360.0;
    return d;
}

fn clampByteF64(v: f64) u8 {
    if (!std.math.isFinite(v)) return 0;
    if (v <= 0.0) return 0;
    if (v >= 255.0) return 255;
    return @intFromFloat(@round(v));
}

fn signedCbrt(x: f64) f64 {
    if (x == 0.0) return 0.0;
    const sign: f64 = if (x < 0.0) -1.0 else 1.0;
    return sign * std.math.pow(f64, @abs(x), 1.0 / 3.0);
}

pub fn srgbToLinear(c: f64) f64 {
    const sign: f64 = if (c < 0.0) -1.0 else 1.0;
    const abs_c = @abs(c);
    if (abs_c <= 0.04045) return c / 12.92;
    return sign * std.math.pow(f64, (abs_c + 0.055) / 1.055, 2.4);
}

pub fn linearToSrgb(c: f64) f64 {
    const sign: f64 = if (c < 0.0) -1.0 else 1.0;
    const abs_c = @abs(c);
    if (abs_c <= 0.0031308) return 12.92 * c;
    return sign * (1.055 * std.math.pow(f64, abs_c, 1.0 / 2.4) - 0.055);
}

pub fn srgbToOklab(r: f64, g: f64, b: f64) [3]f64 {
    const lr = srgbToLinear(r);
    const lg = srgbToLinear(g);
    const lb = srgbToLinear(b);

    const l = 0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb;
    const m = 0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb;
    const s = 0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb;

    const l_ = signedCbrt(l);
    const m_ = signedCbrt(m);
    const s_ = signedCbrt(s);

    return .{
        0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
        1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
        0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_,
    };
}

pub fn oklabToSrgb(L: f64, a: f64, b: f64) [3]f64 {
    const l_ = L + 0.3963377774 * a + 0.2158037573 * b;
    const m_ = L - 0.1055613458 * a - 0.0638541728 * b;
    const s_ = L - 0.0894841775 * a - 1.2914855480 * b;

    const l = l_ * l_ * l_;
    const m = m_ * m_ * m_;
    const s = s_ * s_ * s_;

    const lr = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
    const lg = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
    const lb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;

    return .{
        std.math.clamp(linearToSrgb(lr), 0.0, 1.0),
        std.math.clamp(linearToSrgb(lg), 0.0, 1.0),
        std.math.clamp(linearToSrgb(lb), 0.0, 1.0),
    };
}

const d50_x: f64 = 0.3457 / 0.3585;
const d50_y: f64 = 1.0;
const d50_z: f64 = (1.0 - 0.3457 - 0.3585) / 0.3585;
const lab_epsilon: f64 = 216.0 / 24389.0;
const lab_kappa: f64 = 24389.0 / 27.0;

pub fn srgbToLab(r: f64, g: f64, b: f64) [3]f64 {
    const lr = srgbToLinear(r);
    const lg = srgbToLinear(g);
    const lb = srgbToLinear(b);

    // Linear sRGB -> XYZ D65
    const x65 = 0.4123907992659595 * lr + 0.3575843393838780 * lg + 0.1804807884018343 * lb;
    const y65 = 0.21263900587151036 * lr + 0.7151686787677560 * lg + 0.07219231536073371 * lb;
    const z65 = 0.01933081871559185 * lr + 0.11919477979462599 * lg + 0.9505321522496607 * lb;

    // XYZ D65 -> XYZ D50 (Bradford)
    const x50 = 1.0479298208405488 * x65 + 0.022946793341019088 * y65 - 0.05019222954313557 * z65;
    const y50 = 0.029627815688159344 * x65 + 0.9904344845732490 * y65 - 0.01707382502938514 * z65;
    const z50 = -0.009243058152591178 * x65 + 0.015055144896577895 * y65 + 0.7518742899580008 * z65;

    const xr = x50 / d50_x;
    const yr = y50 / d50_y;
    const zr = z50 / d50_z;

    const fx = if (xr > lab_epsilon) signedCbrt(xr) else (lab_kappa * xr + 16.0) / 116.0;
    const fy = if (yr > lab_epsilon) signedCbrt(yr) else (lab_kappa * yr + 16.0) / 116.0;
    const fz = if (zr > lab_epsilon) signedCbrt(zr) else (lab_kappa * zr + 16.0) / 116.0;

    return .{
        116.0 * fy - 16.0,
        500.0 * (fx - fy),
        200.0 * (fy - fz),
    };
}

pub fn labToSrgb(L: f64, a: f64, b: f64) [3]f64 {
    const fy = (L + 16.0) / 116.0;
    const fx = a / 500.0 + fy;
    const fz = fy - b / 200.0;

    const fx3 = fx * fx * fx;
    const fz3 = fz * fz * fz;

    const xr = if (fx3 > lab_epsilon) fx3 else (116.0 * fx - 16.0) / lab_kappa;
    const yr = if (L > lab_kappa * lab_epsilon) fy * fy * fy else L / lab_kappa;
    const zr = if (fz3 > lab_epsilon) fz3 else (116.0 * fz - 16.0) / lab_kappa;

    const x50 = xr * d50_x;
    const y50 = yr * d50_y;
    const z50 = zr * d50_z;

    // XYZ D50 -> XYZ D65 (Bradford inverse)
    const x65 = 0.9554734527042182 * x50 - 0.023098536874261423 * y50 + 0.0632593086610217 * z50;
    const y65 = -0.028369706963208136 * x50 + 1.0099954580058226 * y50 + 0.021041398966943008 * z50;
    const z65 = 0.012314001688319899 * x50 - 0.020507696433477912 * y50 + 1.3303659366080753 * z50;

    // XYZ D65 -> linear sRGB
    const lr = 3.2409699419045213 * x65 - 1.5373831775700935 * y65 - 0.4986107602930033 * z65;
    const lg = -0.9692436362808798 * x65 + 1.8759675015077206 * y65 + 0.04155505740717561 * z65;
    const lb = 0.05563007969699361 * x65 - 0.20397695888897657 * y65 + 1.0569715142428786 * z65;

    return .{
        std.math.clamp(linearToSrgb(lr), 0.0, 1.0),
        std.math.clamp(linearToSrgb(lg), 0.0, 1.0),
        std.math.clamp(linearToSrgb(lb), 0.0, 1.0),
    };
}

pub fn hslToSrgb(h_deg: f64, s: f64, l: f64) [3]f64 {
    const c = (1.0 - @abs(2.0 * l - 1.0)) * s;
    const h_prime = normHue(h_deg) / 60.0;
    const x = c * (1.0 - @abs(@mod(h_prime, 2.0) - 1.0));
    const m = l - c / 2.0;

    var r1: f64 = 0;
    var g1: f64 = 0;
    var b1: f64 = 0;
    if (h_prime < 1.0) {
        r1 = c;
        g1 = x;
    } else if (h_prime < 2.0) {
        r1 = x;
        g1 = c;
    } else if (h_prime < 3.0) {
        g1 = c;
        b1 = x;
    } else if (h_prime < 4.0) {
        g1 = x;
        b1 = c;
    } else if (h_prime < 5.0) {
        r1 = x;
        b1 = c;
    } else {
        r1 = c;
        b1 = x;
    }
    return .{
        std.math.clamp(r1 + m, 0.0, 1.0),
        std.math.clamp(g1 + m, 0.0, 1.0),
        std.math.clamp(b1 + m, 0.0, 1.0),
    };
}

pub fn srgbToHsl(r: f64, g: f64, b: f64) [3]f64 {
    const max_c = @max(r, @max(g, b));
    const min_c = @min(r, @min(g, b));
    const d = max_c - min_c;
    const l = (max_c + min_c) * 0.5;
    if (d <= 1e-9) return .{ 0.0, 0.0, l };
    const s = if (l > 0.5) d / (2.0 - max_c - min_c) else d / (max_c + min_c);
    var h: f64 = undefined;
    if (max_c == r) {
        h = (g - b) / d + (if (g < b) @as(f64, 6.0) else @as(f64, 0.0));
    } else if (max_c == g) {
        h = (b - r) / d + 2.0;
    } else {
        h = (r - g) / d + 4.0;
    }
    return .{ normHue(h * 60.0), std.math.clamp(s, 0.0, 1.0), std.math.clamp(l, 0.0, 1.0) };
}

pub fn hwbToSrgb(h_deg: f64, w_in: f64, b_in: f64) [3]f64 {
    const w = @max(0.0, w_in);
    const b = @max(0.0, b_in);
    if (w + b >= 1.0) {
        const gray = w / (w + b);
        return .{ gray, gray, gray };
    }
    const base = hslToSrgb(h_deg, 1.0, 0.5);
    const scale = 1.0 - w - b;
    return .{
        std.math.clamp(base[0] * scale + w, 0.0, 1.0),
        std.math.clamp(base[1] * scale + w, 0.0, 1.0),
        std.math.clamp(base[2] * scale + w, 0.0, 1.0),
    };
}

pub fn srgbToHwb(r: f64, g: f64, b: f64) [3]f64 {
    const hsl = srgbToHsl(r, g, b);
    const w = @min(r, @min(g, b));
    const bl = 1.0 - @max(r, @max(g, b));
    return .{ hsl[0], w, bl };
}
