const std = @import("std");
const media_query = @import("media_query.zig");
const source_text = @import("source_text.zig");
const named_colors = @import("named_colors.zig");
const color_space = @import("color_space.zig");
const tokenizer = @import("tokenizer.zig");
const component = @import("specified/component.zig");
const relative_color = @import("relative_color.zig");

const RgbaF = color_space.RgbaF;
const hslToSrgb = color_space.hslToSrgb;
const hwbToSrgb = color_space.hwbToSrgb;
const oklabToSrgb = color_space.oklabToSrgb;
const labToSrgb = color_space.labToSrgb;
const mixColors = color_space.mixColors;
const ColorSpace = color_space.ColorSpace;
const HueMethod = color_space.HueMethod;
const normHue = color_space.normHue;

pub const max_color_depth: u8 = 8;

const Channel = struct {
    val: f64 = 0.0,
    is_none: bool = false,
};

/// Parses CSS Color 4 / Color 5 color values with an explicit color-scheme for `light-dark()`.
pub fn parseColorWithScheme(raw: []const u8, scheme: media_query.ColorScheme) ?ColorValue {
    return switch (parseColorDepth(raw, scheme, 0) orelse return null) {
        .rgba => |c| .{ .rgba = c.toColor() orelse return null },
        .transparent => .transparent,
        .current_color => .current_color,
    };
}

/// The same with channels that are not cut to those of a screen. Null for `currentcolor`, as it is not known here.
pub fn parseExact(raw: []const u8, scheme: media_query.ColorScheme) ?RgbaF {
    const c = resolveMixColorToken(raw, scheme, 0) orelse return null;
    return if (c.toColor() == null) null else c;
}

/// A colour in at most a hundred bytes. The channels outside of sRGB stay there.
pub fn exactText(a: std.mem.Allocator, c: RgbaF) std.mem.Allocator.Error![]const u8 {
    const largest = 1e6;
    for ([_]f64{ c.r, c.g, c.b }) |v| {
        if (v * 255 < -0.5 or v * 255 >= 255.5) break;
    } else if (c.toColor()) |known| return std.fmt.allocPrint(a, "#{x:0>2}{x:0>2}{x:0>2}{x:0>2}", .{ known.r, known.g, known.b, known.a });
    return std.fmt.allocPrint(a, "color(srgb {d:.6} {d:.6} {d:.6} / {d:.6})", .{
        std.math.clamp(c.r, -largest, largest),
        std.math.clamp(c.g, -largest, largest),
        std.math.clamp(c.b, -largest, largest),
        std.math.clamp(c.a, 0, 1),
    });
}

/// A colour while others are made of it.
const ExactValue = union(enum) { rgba: RgbaF, transparent, current_color };

fn parseColorDepth(raw: []const u8, scheme: media_query.ColorScheme, depth: u8) ?ExactValue {
    if (depth >= max_color_depth) return null;
    const s = source_text.trimCss(raw);
    if (s.len == 0) return null;

    if (std.ascii.eqlIgnoreCase(s, "transparent")) return .transparent;
    if (std.ascii.eqlIgnoreCase(s, "currentcolor")) return .current_color;
    if (s[0] == '#') return .{ .rgba = .fromColor(parseHexColor(s[1..]) orelse return null) };

    if (std.mem.findScalar(u8, s, '(')) |open| {
        const name = s[0..open];
        if (source_text.startsWithWordIgnoreCase(source_text.trimCss(s[open + 1 ..]), "from")) {
            return .{ .rgba = parseRelativeFunc(s, scheme, depth + 1) orelse return null };
        }
        if (std.ascii.eqlIgnoreCase(name, "color-mix")) return .{ .rgba = parseColorMixFunc(s, scheme, depth + 1) orelse return null };
        if (std.ascii.eqlIgnoreCase(name, "light-dark")) return parseLightDarkFunc(s, scheme, depth + 1);
        if (std.ascii.eqlIgnoreCase(name, "contrast-color")) return .{ .rgba = parseContrastFunc(s, scheme, depth + 1) orelse return null };
        return .{ .rgba = parseChannels(s, true) orelse return null };
    }
    return .{ .rgba = .fromColor(named_colors.lookupNamedColor(s) orelse named_colors.lookupSystemColor(s, scheme) orelse return null) };
}

/// A function with the numbers of a colour in it. Those of the older ones are cut to what a screen shows unless
/// they were made from another colour.
fn parseChannels(s: []const u8, cut: bool) ?RgbaF {
    const name = s[0..std.mem.findScalar(u8, s, '(').?];
    const eql = std.ascii.eqlIgnoreCase;
    if (eql(name, "rgb") or eql(name, "rgba")) return parseRgbFunc(s, cut);
    if (eql(name, "hsl") or eql(name, "hsla")) return parseHslFunc(s, cut);
    if (eql(name, "hwb")) return parseHwbFunc(s);
    if (eql(name, "oklch")) return parseOklchFunc(s);
    if (eql(name, "oklab")) return parseOklabFunc(s);
    if (eql(name, "lab")) return parseLabFunc(s);
    if (eql(name, "lch")) return parseLchFunc(s);
    return if (eql(name, "color")) parseColorFunc(s) else null;
}

fn parseContrastFunc(s: []const u8, scheme: media_query.ColorScheme, depth: u8) ?RgbaF {
    const on = resolveMixColorToken(extractFuncInner(s) orelse return null, scheme, depth) orelse return null;
    // It is for what is seen.
    var light: f64 = 0;
    for ([_]f64{ on.r, on.g, on.b }, [_]f64{ 0.2126, 0.7152, 0.0722 }) |v, share| {
        light += share * color_space.srgbToLinear(std.math.clamp(v, 0, 1));
    }
    const level: f64 = if (1.05 / (light + 0.05) >= (light + 0.05) / 0.05) 1 else 0;
    return .{ .r = level, .g = level, .b = level, .a = 1 };
}

fn parseRelativeFunc(s: []const u8, scheme: media_query.ColorScheme, depth: u8) ?RgbaF {
    var room: [8192]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&room);
    const items = (component.parse(fixed.allocator(), s) catch return null) orelse return null;
    if (items.len != 1 or items[0].kind != .function or items[0].children.len < 2) return null;
    const origin = resolveMixColorToken(items[0].children[1].source, scheme, depth) orelse return null;
    const text = (relative_color.absolute(fixed.allocator(), items[0], origin) catch return null) orelse return null;
    return parseChannels(text, false);
}

fn parseHexColor(hex: []const u8) ?Color {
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
    return source_text.trimCss(s[open + 1 .. s.len - 1]);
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
            const t = source_text.trimCss(part);
            if (t.len == 0) return null;
            out.args[out.count] = t;
            out.count += 1;
        }
        return out;
    }

    var slash_parts = std.mem.splitScalar(u8, inner, '/');
    const main = source_text.trimCss(slash_parts.next() orelse return null);
    var ws_it = std.mem.tokenizeAny(u8, main, " \t\n\r\x0c");
    while (ws_it.next()) |part| {
        if (out.count >= 3) return null;
        out.args[out.count] = part;
        out.count += 1;
    }
    if (out.count != 3) return null;
    if (slash_parts.next()) |alpha_raw| {
        const at = source_text.trimCss(alpha_raw);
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

fn parseRgbFunc(s: []const u8, cut: bool) ?RgbaF {
    const inner = extractFuncInner(s) orelse return null;
    const sa = splitColorArgs(inner, true) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;

    const r = parseRgbChannel(sa.args[0], !sa.is_legacy_comma, cut) orelse return null;
    const g = parseRgbChannel(sa.args[1], !sa.is_legacy_comma, cut) orelse return null;
    const b = parseRgbChannel(sa.args[2], !sa.is_legacy_comma, cut) orelse return null;
    const a: f64 = if (sa.count == 4)
        (parseAlpha01(sa.args[3], !sa.is_legacy_comma) orelse return null)
    else
        1.0;
    return .{ .r = r, .g = g, .b = b, .a = a };
}

fn parseHslFunc(s: []const u8, cut: bool) ?RgbaF {
    const inner = extractFuncInner(s) orelse return null;
    const sa = splitColorArgs(inner, true) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;

    const allow_none = !sa.is_legacy_comma;
    const h = parseHueChannel(sa.args[0], allow_none) orelse return null;
    const sat = parseUnitOrPercent(sa.args[1], 100.0, 1.0, allow_none, sa.is_legacy_comma) orelse return null;
    const lit = parseUnitOrPercent(sa.args[2], 100.0, 1.0, allow_none, sa.is_legacy_comma) orelse return null;
    const a: f64 = if (sa.count == 4)
        (parseAlpha01(sa.args[3], allow_none) orelse return null)
    else
        1.0;

    const saturation = @max(0, sat.val / 100.0);
    const lightness = lit.val / 100.0;
    const rgb = if (cut) hslToSrgb(h.val, @min(1, saturation), std.math.clamp(lightness, 0, 1)) else hslToSrgb(h.val, saturation, lightness);
    return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = a };
}

fn parseHwbFunc(s: []const u8) ?RgbaF {
    const inner = extractFuncInner(s) orelse return null;
    const sa = splitColorArgs(inner, false) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;

    const h = parseHueChannel(sa.args[0], true) orelse return null;
    const w = parseUnitOrPercent(sa.args[1], 100.0, 1.0, true, false) orelse return null;
    const b = parseUnitOrPercent(sa.args[2], 100.0, 1.0, true, false) orelse return null;
    const a: f64 = if (sa.count == 4) (parseAlpha01(sa.args[3], true) orelse return null) else 1.0;

    const rgb = hwbToSrgb(h.val, w.val / 100.0, b.val / 100.0);
    return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = a };
}

fn parseOklabFunc(s: []const u8) ?RgbaF {
    const inner = extractFuncInner(s) orelse return null;
    const sa = splitColorArgs(inner, false) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;

    const l = parseUnitOrPercent(sa.args[0], 1.0, 1.0, true, false) orelse return null;
    const ca = parseUnitOrPercent(sa.args[1], 0.4, 1.0, true, false) orelse return null;
    const cb = parseUnitOrPercent(sa.args[2], 0.4, 1.0, true, false) orelse return null;
    const alpha: f64 = if (sa.count == 4) (parseAlpha01(sa.args[3], true) orelse return null) else 1.0;

    const l_clamped = std.math.clamp(l.val, 0.0, 1.0);
    const rgb = oklabToSrgb(l_clamped, ca.val, cb.val);
    return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = alpha };
}

fn parseOklchFunc(s: []const u8) ?RgbaF {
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
    return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = alpha };
}

fn parseLabFunc(s: []const u8) ?RgbaF {
    const inner = extractFuncInner(s) orelse return null;
    const sa = splitColorArgs(inner, false) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;

    const l = parseUnitOrPercent(sa.args[0], 100.0, 1.0, true, false) orelse return null;
    const ca = parseUnitOrPercent(sa.args[1], 125.0, 1.0, true, false) orelse return null;
    const cb = parseUnitOrPercent(sa.args[2], 125.0, 1.0, true, false) orelse return null;
    const alpha: f64 = if (sa.count == 4) (parseAlpha01(sa.args[3], true) orelse return null) else 1.0;

    const l_clamped = std.math.clamp(l.val, 0.0, 100.0);
    const rgb = labToSrgb(l_clamped, ca.val, cb.val);
    return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = alpha };
}

fn parseLchFunc(s: []const u8) ?RgbaF {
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
    return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = alpha };
}

fn parseColorFunc(s: []const u8) ?RgbaF {
    const inner = extractFuncInner(s) orelse return null;
    const name_end = std.mem.indexOfAny(u8, inner, " \t\n\r\x0c") orelse return null;
    const sa = splitColorArgs(inner[name_end..], false) orelse return null;
    if (sa.count != 3 and sa.count != 4) return null;
    const alpha: f64 = if (sa.count == 4) (parseAlpha01(sa.args[3], true) orelse return null) else 1.0;

    var channels: [3]f64 = undefined;
    for (&channels, sa.args[0..3]) |*out, raw| out.* = (parseUnitOrPercent(raw, 1.0, 1.0, true, false) orelse return null).val;
    const rgb = color_space.toSrgb(inner[0..name_end], channels) orelse return null;
    return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = alpha };
}

fn parseLightDarkFunc(s: []const u8, scheme: media_query.ColorScheme, depth: u8) ?ExactValue {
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

fn parseColorMixFunc(s: []const u8, scheme: media_query.ColorScheme, depth: u8) ?RgbaF {
    const inner = extractFuncInner(s) orelse return null;
    var parts: [4][]const u8 = undefined;
    const count = splitTopLevelCommas(inner, &parts) orelse return null;
    if (count != 2 and count != 3) return null;

    const method = parseColorMixMethod(if (count == 3) parts[0] else "in oklab") orelse return null;
    const a1 = parseColorMixArg(parts[count - 2], scheme, depth) orelse return null;
    const a2 = parseColorMixArg(parts[count - 1], scheme, depth) orelse return null;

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

    return mixColors(method.space, method.hue, a1.color, w1, a2.color, w2, alpha_mult);
}

const MixMethod = struct {
    space: ColorSpace,
    hue: HueMethod = .shorter,
};

fn parseColorMixMethod(raw: []const u8) ?MixMethod {
    var toks: [4][]const u8 = undefined;
    var n: usize = 0;
    var it = std.mem.tokenizeAny(u8, source_text.trimCss(raw), " \t\n\r\x0c");
    while (it.next()) |t| {
        if (n >= 4) return null;
        toks[n] = t;
        n += 1;
    }
    if (n < 2) return null;
    if (!std.ascii.eqlIgnoreCase(toks[0], "in")) return null;

    const space: ColorSpace = if (std.ascii.eqlIgnoreCase(toks[1], "srgb"))
        .srgb
    else if (source_text.matchesAnyIgnoreCase(toks[1], &.{ "srgb-linear", "xyz", "xyz-d65", "xyz-d50", "display-p3-linear" }))
        // Light adds up the same way in all of these.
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

fn parseColorMixArg(raw: []const u8, scheme: media_query.ColorScheme, depth: u8) ?MixArg {
    const s = source_text.trimCss(raw);
    if (s.len == 0) return null;

    // Split top-level whitespace tokens (respecting nested parentheses).
    var toks: [3][]const u8 = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        while (i < s.len and tokenizer.isWhitespace(s[i])) : (i += 1) {}
        if (i >= s.len) break;
        const start = i;
        var pdepth: usize = 0;
        while (i < s.len) : (i += 1) {
            if (s[i] == '(') {
                pdepth += 1;
            } else if (s[i] == ')') {
                if (pdepth == 0) return null;
                pdepth -= 1;
            } else if (pdepth == 0 and tokenizer.isWhitespace(s[i])) {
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

fn resolveMixColorToken(tok: []const u8, scheme: media_query.ColorScheme, depth: u8) ?RgbaF {
    const cv = parseColorDepth(tok, scheme, depth) orelse return null;
    return switch (cv) {
        .rgba => |c| c,
        .transparent => .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.0 },
        .current_color => null,
    };
}

fn parseMixPercent(raw: []const u8) ?f64 {
    const s = source_text.trimCss(raw);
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
            const part = source_text.trimCss(s[start..idx]);
            if (part.len == 0) return null;
            out[count] = part;
            count += 1;
            start = idx + 1;
        }
    }
    if (pdepth != 0) return null;
    if (count >= out.len) return null;
    const last = source_text.trimCss(s[start..]);
    if (last.len == 0) return null;
    out[count] = last;
    count += 1;
    return count;
}

fn parseRgbChannel(raw: []const u8, allow_none: bool, cut: bool) ?f64 {
    const s = source_text.trimCss(raw);
    if (s.len == 0) return null;
    if (allow_none and std.ascii.eqlIgnoreCase(s, "none")) return 0.0;
    const is_share = s[s.len - 1] == '%';
    const v = std.fmt.parseFloat(f64, if (is_share) s[0 .. s.len - 1] else s) catch return null;
    if (!std.math.isFinite(v)) return null;
    const share = v / @as(f64, if (is_share) 100.0 else 255.0);
    return if (cut) std.math.clamp(share, 0.0, 1.0) else share;
}

fn parseAlpha01(raw: []const u8, allow_none: bool) ?f64 {
    const s = source_text.trimCss(raw);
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
    const s = source_text.trimCss(raw);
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
    const s = source_text.trimCss(raw);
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

pub const Color = struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8 = 255,

    pub fn eql(self: Color, other: Color) bool {
        return self.r == other.r and self.g == other.g and self.b == other.b and self.a == other.a;
    }
};

pub const ColorValue = union(enum) {
    rgba: Color,
    transparent,
    current_color,
};

pub fn parseColor(raw: []const u8) ?ColorValue {
    return parseColorWithScheme(raw, .light);
}
