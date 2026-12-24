const std = @import("std");
const color = @import("color.zig");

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

pub const RgbaF = struct {
    r: f64,
    g: f64,
    b: f64,
    a: f64,

    pub fn toColor(self: RgbaF) ?color.Color {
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

    pub fn fromColor(c: color.Color) RgbaF {
        return .{
            .r = @as(f64, @floatFromInt(c.r)) / 255.0,
            .g = @as(f64, @floatFromInt(c.g)) / 255.0,
            .b = @as(f64, @floatFromInt(c.b)) / 255.0,
            .a = @as(f64, @floatFromInt(c.a)) / 255.0,
        };
    }
};

pub fn mixColors(space: ColorSpace, hue_method: HueMethod, c1: RgbaF, w1: f64, c2: RgbaF, w2: f64, alpha_mult: f64) RgbaF {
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

pub fn normHue(deg: f64) f64 {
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
