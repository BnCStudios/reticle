const std = @import("std");
const numeric = @import("rgb.zig");

const ws = " \t\r\n\x0c";
const Channels = [3]f64;
const Matrix = [3]Channels;

fn transform(m: Matrix, value: Channels) Channels {
    var out: Channels = undefined;
    for (m, &out) |row, *v| {
        v.* = 0;
        for (row, value) |coefficient, input| v.* += coefficient * input;
    }
    return out;
}

fn powerSigned(x: f64, exponent: f64) f64 {
    return std.math.copysign(std.math.pow(f64, @abs(x), exponent), x);
}

fn decodeSrgb(value: f64) f64 {
    if (@abs(value) <= 0.04045) return value / 12.92;
    return std.math.copysign(std.math.pow(f64, (@abs(value) + 0.055) / 1.055, 2.4), value);
}

pub fn encodeExtendedSrgb(value: f64) f64 {
    return std.math.copysign(encodeSrgb(@abs(value)), value);
}

fn encodeSrgb(value: f64) f64 {
    if (value <= 0.0031308) return value * 12.92;
    return 1.055 * std.math.pow(f64, value, 1.0 / 2.4) - 0.055;
}

const d50_d65: Matrix = .{
    .{ 0.9554734214880750, -0.02309845494876471, 0.06325924320057072 },
    .{ -0.0283697093338637, 1.0099953980813041, 0.02104144119191732 },
    .{ 0.012314014864481998, -0.020507649298898964, 1.330365926242124 },
};

const xyz_srgb: Matrix = .{
    .{ 12831.0 / 3959.0, -329.0 / 214.0, -1974.0 / 3959.0 },
    .{ -851781.0 / 878810.0, 1648619.0 / 878810.0, 36519.0 / 878810.0 },
    .{ 705.0 / 12673.0, -2585.0 / 12673.0, 705.0 / 667.0 },
};

pub fn labToLinearSrgb(v: Channels) Channels {
    const white: Channels = .{ 0.3457 / 0.3585, 1, (1.0 - 0.3457 - 0.3585) / 0.3585 };
    const kappa = 24389.0 / 27.0;
    const epsilon = 216.0 / 24389.0;
    const f = (v[0] + 16) / 116.0;
    const components: Channels = .{ f + v[1] / 500.0, f, f - v[2] / 200.0 };
    var xyz: Channels = undefined;
    for (components, white, &xyz) |channel, white_channel, *output| {
        const cube = channel * channel * channel;
        output.* = white_channel * (if (cube > epsilon) cube else (116 * channel - 16) / kappa);
    }
    return transform(xyz_srgb, transform(d50_d65, xyz));
}

pub fn okLabToLinearSrgb(v: Channels) Channels {
    const projected = transform(.{
        .{ 1, 0.3963377774, 0.2158037573 },
        .{ 1, -0.1055613458, -0.0638541728 },
        .{ 1, -0.0894841775, -1.2914855480 },
    }, v);
    var cubed: Channels = undefined;
    for (projected, &cubed) |c, *out| out.* = c * c * c;
    return transform(.{
        .{ 4.0767416621, -3.3077115913, 0.2309699292 },
        .{ -1.2684380046, 2.6097574011, -0.3413193965 },
        .{ -0.0041960863, -0.7034186147, 1.7076147010 },
    }, cubed);
}

pub const Space = enum { srgb, @"srgb-linear", @"display-p3", @"display-p3-linear", @"a98-rgb", @"prophoto-rgb", rec2020, xyz, @"xyz-d50", @"xyz-d65" };

pub fn toLinearSrgb(space: Space, v: Channels) Channels {
    var lin = v;
    switch (space) {
        .srgb, .@"display-p3" => for (&lin) |*x| {
            x.* = decodeSrgb(x.*);
        },
        .@"a98-rgb" => for (&lin) |*x| {
            x.* = powerSigned(x.*, 563.0 / 256.0);
        },
        .@"prophoto-rgb" => for (&lin) |*x| {
            x.* = if (@abs(x.*) <= 16.0 / 512.0) x.* / 16.0 else powerSigned(x.*, 1.8);
        },
        .rec2020 => for (&lin) |*x| {
            const a: f64 = 1.09929682680944;
            const b: f64 = 0.018053968510807;
            x.* = if (@abs(x.*) < b * 4.5) x.* / 4.5 else std.math.copysign(std.math.pow(f64, (@abs(x.*) + a - 1) / a, 1.0 / 0.45), x.*);
        },
        else => {},
    }
    const xyz = switch (space) {
        .srgb, .@"srgb-linear" => return lin,
        .xyz, .@"xyz-d65" => lin,
        .@"xyz-d50" => transform(d50_d65, lin),
        .@"display-p3", .@"display-p3-linear" => transform(.{
            .{ 608311.0 / 1250200.0, 189793.0 / 714400.0, 198249.0 / 1000160.0 },
            .{ 35783.0 / 156275.0, 247089.0 / 357200.0, 198249.0 / 2500400.0 },
            .{ 0, 32229.0 / 714400.0, 5220557.0 / 5000800.0 },
        }, lin),
        .@"a98-rgb" => transform(.{
            .{ 573536.0 / 994567.0, 263643.0 / 1420810.0, 187206.0 / 994567.0 },
            .{ 591459.0 / 1989134.0, 6239551.0 / 9945670.0, 374412.0 / 4972835.0 },
            .{ 53769.0 / 1989134.0, 351524.0 / 4972835.0, 4929758.0 / 4972835.0 },
        }, lin),
        .@"prophoto-rgb" => transform(d50_d65, transform(.{
            .{ 0.79776664490064230, 0.13518129740053308, 0.03134773412839220 },
            .{ 0.28807482881940130, 0.71183523424187300, 0.00008993693872564 },
            .{ 0, 0, 0.82510460251046020 },
        }, lin)),
        .rec2020 => transform(.{
            .{ 63426534.0 / 99577255.0, 20160776.0 / 139408157.0, 47086771.0 / 278816314.0 },
            .{ 26158966.0 / 99577255.0, 472592308.0 / 697040785.0, 8267143.0 / 139408157.0 },
            .{ 0, 19567812.0 / 697040785.0, 295819943.0 / 278816314.0 },
        }, lin),
    };
    return transform(xyz_srgb, xyz);
}

fn angle(raw: []const u8) ?f64 {
    const Unit = struct { suffix: []const u8, turns: f64 };
    var text = raw;
    var turns: f64 = 360;
    for ([_]Unit{
        .{ .suffix = "grad", .turns = 400 },
        .{ .suffix = "deg", .turns = 360 },
        .{ .suffix = "rad", .turns = 2 * std.math.pi },
        .{ .suffix = "turn", .turns = 1 },
    }) |unit| {
        if (!std.ascii.endsWithIgnoreCase(text, unit.suffix)) continue;
        text = text[0 .. text.len - unit.suffix.len];
        turns = unit.turns;
        break;
    }
    if (std.ascii.eqlIgnoreCase(text, "none") and turns == 360 and text.len == raw.len) return 0;
    const value = numeric.number(text) orelse return null;
    if (value.percent or !std.math.isFinite(value.value)) return null;
    return @mod(value.value, turns) * (2 * std.math.pi / turns);
}

const Model = enum { lab, lch, oklab, oklch, color };

fn number(text: []const u8, percent_reference: f64) ?f64 {
    if (std.ascii.eqlIgnoreCase(text, "none")) return 0;
    const value = numeric.number(text) orelse return null;
    const out = if (value.percent) value.value / 100.0 * percent_reference else value.value;
    if (!std.math.isFinite(out) or @abs(out) > 1e6) return null;
    return out;
}

/// Native opaque paint subset. General gamut mapping, relative colors,
/// non-opaque alpha, and serialization are not represented by this type.
pub fn parse(raw: []const u8) ?[3]u8 {
    const open = std.mem.indexOfScalar(u8, raw, '(') orelse return null;
    if (raw[raw.len - 1] != ')') return null;
    const name = raw[0..open];
    const mode = for (std.enums.values(Model)) |f| {
        if (std.ascii.eqlIgnoreCase(@tagName(f), name)) break f;
    } else return null;
    var sections = std.mem.splitScalar(u8, raw[open + 1 .. raw.len - 1], '/');
    var list = std.mem.tokenizeAny(u8, sections.next() orelse return null, ws);
    var lin: Channels = undefined;
    var exact_gamma: ?Channels = null;
    if (mode == .color) {
        const space_name = list.next() orelse return null;
        const space = for (std.enums.values(Space)) |f| {
            if (std.ascii.eqlIgnoreCase(@tagName(f), space_name)) break f;
        } else return null;
        var v: Channels = undefined;
        for (&v) |*output| output.* = number(list.next() orelse return null, 1) orelse return null;
        // sRGB is already in the destination transfer space. Equal display-P3
        // channels have the same D65 neutral axis and the same transfer curve.
        if (space == .srgb or (space == .@"display-p3" and v[0] == v[1] and v[1] == v[2]))
            exact_gamma = v;
        lin = toLinearSrgb(space, v);
    } else {
        const ok = mode == .oklab or mode == .oklch;
        const polar = mode == .lch or mode == .oklch;
        const white: f64 = if (ok) 1 else 100;
        const light = std.math.clamp(number(list.next() orelse return null, white) orelse return null, 0, white);
        const chroma_ref: f64 = if (ok) 0.4 else if (polar) 150 else 125;
        const a = number(list.next() orelse return null, chroma_ref) orelse return null;
        const third = list.next() orelse return null;
        const v: Channels = if (polar) v: {
            const h = angle(third) orelse return null;
            const c = @max(a, 0);
            break :v .{ light, c * @cos(h), c * @sin(h) };
        } else .{ light, a, number(third, chroma_ref) orelse return null };
        lin = if (ok) okLabToLinearSrgb(v) else labToLinearSrgb(v);
    }
    if (list.next() != null) return null;
    if (sections.next()) |alpha| if (!numeric.isOpaque(alpha)) return null;
    if (sections.next() != null) return null;
    var output: [3]u8 = undefined;
    for (lin, &output, 0..) |value, *channel, i| {
        // The software surface is opaque SDR sRGB. Clip only at the
        // device output, after conversion from the declared color space.
        // CSSOM and intermediate color-space conversions stay extended.
        if (!std.math.isFinite(value)) return null;
        const encoded = if (exact_gamma) |gamma| gamma[i] else encodeSrgb(std.math.clamp(value, 0, 1));
        channel.* = @intFromFloat(@round(std.math.clamp(encoded, 0, 1) * 255));
    }
    return output;
}

test "native absolute color uses real color spaces, not sRGB interpretation of source channels" {
    const eq = std.testing.expectEqual;
    try eq(@as(?[3]u8, .{ 193, 78, 121 }), parse("lab(50% 50 0)"));
    try eq(@as(?[3]u8, .{ 0, 128, 0 }), parse("lab(46.2775% -47.5621 48.5837)"));
    try eq(@as(?[3]u8, .{ 193, 78, 121 }), parse("lch(50% 50 0turn / 100.0%)"));
    try eq(@as(?[3]u8, .{ 0, 128, 0 }), parse("oklab(51.975% -0.1403 0.10768)"));
    try eq(@as(?[3]u8, .{ 99, 99, 99 }), parse("oklch(50% -1 30deg)"));
    try eq(@as(?[3]u8, .{ 128, 128, 128 }), parse("color(display-p3 .5 50% 0.5)"));
    try eq(@as(?[3]u8, .{ 188, 188, 188 }), parse("color(srgb-linear .5 .5 .5)"));
    for ([_][]const u8{
        "color(display-p3 1 0 0 / .5)", "lab(50% 50 0 / .5)",        "lab(50%,50,0)",
        "oklch(from red l c h)",        "oklab(50 0 0 / 1.0 / 1.0)", "lch(50 0 20%)",
    }) |input| try eq(@as(?[3]u8, null), parse(input));
}

/// Extended-range inverse of toLinearSrgb. The basis reconstructs the source
/// primaries after decoding, keeping the forward and inverse matrices shared.
pub fn fromLinearSrgb(space: Space, linear: Channels) Channels {
    if (space == .@"srgb-linear") return linear;
    const linear_space = switch (space) {
        .@"display-p3" => Space.@"display-p3-linear",
        else => space,
    };
    // Encoded basis values are 0 or 1, invariant under every transfer curve.
    const x = toLinearSrgb(linear_space, .{ 1, 0, 0 });
    const y = toLinearSrgb(linear_space, .{ 0, 1, 0 });
    const z = toLinearSrgb(linear_space, .{ 0, 0, 1 });
    const yz = cross(y, z);
    const det = dot(x, yz);
    var out: Channels = .{ dot(linear, yz) / det, dot(linear, cross(z, x)) / det, dot(linear, cross(x, y)) / det };
    for (&out) |*c| {
        c.* = switch (space) {
            .srgb, .@"display-p3" => encodeExtendedSrgb(c.*),
            .@"a98-rgb" => powerSigned(c.*, 256.0 / 563.0),
            .@"prophoto-rgb" => if (@abs(c.*) <= 1.0 / 512.0) c.* * 16.0 else powerSigned(c.*, 1.0 / 1.8),
            .rec2020 => rec: {
                const a: f64 = 1.09929682680944;
                const b: f64 = 0.018053968510807;
                break :rec if (@abs(c.*) < b) c.* * 4.5 else std.math.copysign(a * std.math.pow(f64, @abs(c.*), 0.45) - (a - 1), c.*);
            },
            else => c.*,
        };
    }
    return out;
}

fn cross(a: Channels, b: Channels) Channels {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

fn dot(a: Channels, b: Channels) f64 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

pub fn linearSrgbToLab(linear: Channels) Channels {
    const xyz = fromLinearSrgb(.@"xyz-d50", linear);
    const ratios: Channels = .{ xyz[0] / (0.3457 / 0.3585), xyz[1], xyz[2] / ((1.0 - 0.3457 - 0.3585) / 0.3585) };
    var f: Channels = undefined;
    for (ratios, &f) |v, *o| o.* = if (v > 216.0 / 24389.0) std.math.cbrt(v) else ((24389.0 / 27.0) * v + 16.0) / 116.0;
    return .{ 116 * f[1] - 16, 500 * (f[0] - f[1]), 200 * (f[1] - f[2]) };
}

pub fn linearSrgbToOkLab(linear: Channels) Channels {
    const lms = transform(.{
        .{ 0.4122214708, 0.5363325363, 0.0514459929 },
        .{ 0.2119034982, 0.6806995451, 0.1073969566 },
        .{ 0.0883024619, 0.2817188376, 0.6299787005 },
    }, linear);
    var roots: Channels = undefined;
    for (lms, &roots) |v, *o| o.* = std.math.cbrt(v);
    return transform(.{
        .{ 0.2104542553, 0.7936177850, -0.0040720468 },
        .{ 1.9779984951, -2.4285922050, 0.4505937099 },
        .{ 0.0259040371, 0.7827717662, -0.8086757660 },
    }, roots);
}

test "extended RGB and Lab transforms round trip outside the sRGB cube" {
    const value: Channels = .{ -0.1, 0.3, 1.15 };
    for (std.enums.values(Space)) |space| {
        const actual = toLinearSrgb(space, fromLinearSrgb(space, value));
        for (value, actual) |x, y| try std.testing.expectApproxEqAbs(x, y, 1e-10);
    }
    for (value, labToLinearSrgb(linearSrgbToLab(value)), okLabToLinearSrgb(linearSrgbToOkLab(value))) |x, lab, ok| {
        try std.testing.expectApproxEqAbs(x, lab, 1e-10);
        try std.testing.expectApproxEqAbs(x, ok, 1e-6);
    }
}

test "opaque Lab-family output clips only after converting to linear device sRGB" {
    try std.testing.expectEqual(@as(?[3]u8, .{ 255, 133, 169 }), parse("oklab(132% .3 .1)"));
    try std.testing.expectEqual(@as(?[3]u8, .{ 0, 28, 0 }), parse("oklab(-52% .1 .25)"));
    try std.testing.expectEqual(@as(?[3]u8, .{ 0, 196, 255 }), parse("oklch(1 .55 258)"));
    try std.testing.expectEqual(@as(?[3]u8, .{ 42, 0, 109 }), parse("oklch(0 .55 317)"));

    try std.testing.expectEqual(@as(?[3]u8, null), parse("oklch(.6 .5 145 / .5)"));
}

test "opaque predefined colors clip only at the SDR device output" {
    const eq = std.testing.expectEqual;
    try eq(@as(?[3]u8, .{ 255, 0, 0 }), parse("color(display-p3 1 0 0)"));
    try eq(@as(?[3]u8, .{ 0, 255, 0 }), parse("color(a98-rgb 0 1 0)"));
    try eq(@as(?[3]u8, .{ 255, 124, 0 }), parse("color(srgb-linear 1.25 .2 -.1)"));
    try eq(@as(?[3]u8, .{ 255, 249, 244 }), parse("color(xyz 1 1 1)"));
    try eq(@as(?[3]u8, null), parse("color(prophoto-rgb 0 1 0 / .99)"));
    try eq(@as(?[3]u8, null), parse("color(rec2100-pq .7 .8 .9)"));
}
