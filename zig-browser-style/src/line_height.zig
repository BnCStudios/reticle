//! Bounded line-height value semantics (not line-box layout):
//! https://www.w3.org/TR/css-inline-3/#propdef-line-height
//! https://www.w3.org/TR/css-values-4/#absolute-lengths
//! CSS-wide keywords, variables and token preprocessing belong to the caller.
const std = @import("std");
const font = @import("font_length.zig");

pub const max_source_bytes = 128;
pub const max_px: f64 = font.max_px;

pub const Error = error{ InvalidSyntax, UnsupportedUnit, UnsupportedFunction, UnsupportedSyntax, LineHeightLimit, InvalidFontBasis };
pub const Unit = enum { px, em, rem, percent, cm, mm, q, inch, pt, pc, lh, rlh };
pub const Dimension = struct { magnitude: f64, unit: Unit };
pub const Basis = struct { element_font_px: f64, root_font_px: f64, line_units: ?*const font.LineUnits = null };
const unavailable_line_units: font.LineUnits = .{};

fn basisLines(basis: Basis) *const font.LineUnits {
    return basis.line_units orelse &unavailable_line_units;
}

pub const Specified = union(enum) {
    normal,
    number: f64,
    dimension: Dimension,
    calc: font.NonnegativeCalc,
    pending_line_math: []const u8,

    pub fn compute(self: Specified, basis: Basis) Error!Computed {
        return switch (self) {
            .normal => .normal,
            .number => |factor| .{ .number = try nonnegativeFinite(factor) },
            .pending_line_math => |raw| (try parseScoped(raw, .{ .winning = basisLines(basis) })).compute(basis),
            .calc => |value| switch (value) {
                .number => |factor| .{ .number = try nonnegativeFinite(factor) },
                .length => |expression| .{ .px = expression.evaluate(.{
                    .parent_font_px = try checkedBasis(basis.element_font_px),
                    .root_font_px = try checkedBasis(basis.root_font_px),
                }) catch |err| return switch (err) {
                    error.NoViewportBasis, error.NoLineHeightBasis => error.UnsupportedUnit,
                    else => error.LineHeightLimit,
                } },
            },
            .dimension => |dimension| .{ .px = try boundedPx(switch (dimension.unit) {
                .px => dimension.magnitude,
                .em => dimension.magnitude * try checkedBasis(basis.element_font_px),
                .rem => dimension.magnitude * try checkedBasis(basis.root_font_px),
                .percent => (dimension.magnitude / 100) * try checkedBasis(basis.element_font_px),
                .cm => dimension.magnitude * (96.0 / 2.54),
                .mm => dimension.magnitude * (96.0 / 25.4),
                .q => dimension.magnitude * (96.0 / 101.6),
                .inch => dimension.magnitude * 96,
                .pt => dimension.magnitude * (96.0 / 72.0),
                .pc => dimension.magnitude * 16,
                .lh => try relative(dimension.magnitude, basisLines(basis).local_px),
                .rlh => try relative(dimension.magnitude, basisLines(basis).root_px),
            }) },
        };
    }
};

/// Inherit this union unchanged. Only the unitless branch uses the inheriting
/// element's font size later; lengths and percentages already computed to px.
pub const Computed = union(enum) {
    normal,
    number: f64,
    px: f64,

    pub fn used(self: Computed, element_font_px: f64) Error!Used {
        return switch (self) {
            .normal => .font_metrics,
            .number => |factor| .{ .px = try boundedPx(try nonnegativeFinite(factor) * try checkedBasis(element_font_px)) },
            .px => |px| .{ .px = try boundedPx(px) },
        };
    }
};

fn relative(magnitude: f64, basis_px: ?f64) Error!f64 {
    if (magnitude == 0) return 0;
    return magnitude * (font.LineUnits.pixels(basis_px) catch |err| return switch (err) {
        error.NoLineHeightBasis => error.UnsupportedUnit,
        else => error.LineHeightLimit,
    });
}

pub fn definitePx(computed: ?Computed, font_px: f64) ?f64 {
    const line = computed orelse return null;
    const selected_height = line.used(font_px) catch return null;
    return switch (selected_height) {
        .px => |px| px,
        .font_metrics => null,
    };
}

pub const Used = union(enum) {
    /// The font/layout subsystem must determine metrics; no guessed multiplier.
    font_metrics,
    px: f64,
};

fn nonnegativeFinite(value: f64) Error!f64 {
    if (!std.math.isFinite(value)) return error.LineHeightLimit;
    if (value < 0) return error.InvalidSyntax;
    return if (value == 0) 0 else value;
}

fn boundedPx(value: f64) Error!f64 {
    if (value > max_px) return error.LineHeightLimit;
    return nonnegativeFinite(value);
}

fn checkedBasis(value: f64) Error!f64 {
    if (!std.math.isFinite(value) or value < 0 or value > font.max_px) return error.InvalidFontBasis;
    return value;
}

fn sign(ch: u8) bool {
    return ch == '-' or ch == '+';
}

fn whitespace(ch: u8) bool {
    return switch (ch) {
        ' ', '\t', '\r', '\n', '\x0c' => true,
        else => false,
    };
}

fn skipSeparators(raw: []const u8, start: usize) Error!usize {
    var i = start;
    while (i < raw.len) {
        if (whitespace(raw[i])) {
            i += 1;
        } else if (std.mem.startsWith(u8, raw[i..], "/*")) {
            const end = std.mem.indexOfPos(u8, raw, i + 2, "*/") orelse return error.InvalidSyntax;
            i = end + 2;
        } else break;
    }
    return i;
}

pub fn singleToken(raw: []const u8) Error![]const u8 {
    if (raw.len > max_source_bytes) return error.LineHeightLimit;
    const start = try skipSeparators(raw, 0);
    var token_end = start;
    while (token_end < raw.len) : (token_end += 1) {
        const ch = raw[token_end];
        if (ch == '(') return error.UnsupportedFunction;
        if (ch == '\\' or ch == 0 or ch >= 0x80) return error.UnsupportedSyntax;
        if (whitespace(ch) or std.mem.startsWith(u8, raw[token_end..], "/*")) break;
    }
    if (try skipSeparators(raw, token_end) != raw.len) return error.InvalidSyntax;
    return raw[start..token_end];
}

pub fn startsCalc(raw: []const u8) bool {
    const start = skipSeparators(raw, 0) catch return false;
    return font.startsMath(raw[start..]);
}

pub fn parse(raw: []const u8) Error!Specified {
    return parseScoped(raw, .syntax);
}

pub fn parseScoped(raw: []const u8, scope: font.LineUnits.Scope) Error!Specified {
    if (raw.len > max_source_bytes) return error.LineHeightLimit;
    if (startsCalc(raw)) {
        const calc = font.parseLineHeightCalc(raw, scope) catch |err| return switch (err) {
            error.InvalidSyntax => error.InvalidSyntax,
            error.ExpressionLimit => error.LineHeightLimit,
            error.UnsupportedSyntax => if (std.ascii.startsWithIgnoreCase(raw[try skipSeparators(raw, 0)..], "calc("))
                error.UnsupportedSyntax
            else
                error.UnsupportedFunction,
            error.NoViewportBasis => error.UnsupportedSyntax,
            error.NoLineHeightBasis => error.UnsupportedUnit,
        };
        if (scope == .syntax) {
            if (font.parseNonnegativeCalc(raw)) |legacy| return .{ .calc = legacy } else |_| {}
            return .{ .pending_line_math = raw };
        }
        return .{ .calc = calc };
    }
    const value = try singleToken(raw);
    if (std.ascii.eqlIgnoreCase(value, "normal")) return .normal;
    if (value.len == 0) return error.InvalidSyntax;

    var end: usize = @intFromBool(sign(value[0]));
    const integral = end;
    while (end < value.len and std.ascii.isDigit(value[end])) : (end += 1) {}
    if (end + 1 < value.len and value[end] == '.' and std.ascii.isDigit(value[end + 1])) {
        end += 2;
        while (end < value.len and std.ascii.isDigit(value[end])) : (end += 1) {}
    } else if (end == integral) return error.InvalidSyntax;

    if (end < value.len and (value[end] == 'e' or value[end] == 'E')) {
        var next = end + 1;
        if (next < value.len and sign(value[next])) next += 1;
        if (next < value.len and std.ascii.isDigit(value[next])) {
            end = next + 1;
            while (end < value.len and std.ascii.isDigit(value[end])) : (end += 1) {}
        }
    }
    const n = std.fmt.parseFloat(f64, value[0..end]) catch return error.InvalidSyntax;
    const magnitude = try nonnegativeFinite(n);
    const suffix = value[end..];
    if (suffix.len == 0) return .{ .number = magnitude };
    for ([_]struct { []const u8, Unit }{
        .{ "px", .px }, .{ "em", .em }, .{ "rem", .rem }, .{ "%", .percent },
        .{ "cm", .cm }, .{ "mm", .mm }, .{ "q", .q },     .{ "in", .inch },
        .{ "pt", .pt }, .{ "pc", .pc }, .{ "lh", .lh },   .{ "rlh", .rlh },
    }) |entry| {
        if (std.ascii.eqlIgnoreCase(suffix, entry[0]))
            return .{ .dimension = .{ .magnitude = magnitude, .unit = entry[1] } };
    }
    for (suffix) |ch| if (!std.ascii.isAlphabetic(ch)) return error.InvalidSyntax;
    return error.UnsupportedUnit;
}

test "inherit numbers without freezing the used value; freeze lengths and percentages" {
    const basis: Basis = .{ .element_font_px = 16, .root_font_px = 20 };
    const unitless = try (try parse("1.5")).compute(basis);
    try std.testing.expectEqual(Computed{ .number = 1.5 }, unitless);
    try std.testing.expectEqual(Used{ .px = 24 }, try unitless.used(basis.element_font_px));
    try std.testing.expectEqual(Used{ .px = 45 }, try unitless.used(30));
    for ([_][]const u8{ "150%", "1.5em", "1.2rem", "24px", "18pt", "1.5pc", ".25in", ".635cm", "6.35mm", "25.4q" }) |raw| {
        const computed = try (try parse(raw)).compute(basis);
        try std.testing.expectApproxEqAbs(@as(f64, 24), (try computed.used(30)).px, 1e-12);
    }
    const normal = try (try parse(" \r\nNoRmAl\t")).compute(basis);
    try std.testing.expectEqual(Computed.normal, normal);
    try std.testing.expectEqual(Used.font_metrics, try normal.used(0));
}

test "numeric grammar distinguishes exponent and em and accepts CSS signed zero" {
    try std.testing.expectEqual(Specified{ .dimension = .{ .magnitude = 0.5, .unit = .em } }, try parse("+.5EM"));
    try std.testing.expectEqual(Specified{ .dimension = .{ .magnitude = 0.5, .unit = .em } }, try parse("5e-1em"));
    try std.testing.expectEqual(Specified{ .number = 100 }, try parse("1e+2"));
    try std.testing.expectEqual(Specified{ .number = 0 }, try parse("-0"));
    try std.testing.expectEqual(Specified{ .dimension = .{ .magnitude = 0, .unit = .percent } }, try parse("-0%"));
    for ([_][]const u8{ "", "normal 2", "1.", "..1", "-1", "-10%", "1 px", "1_0", "10e+", "1%em", "100%25", "inherit", "initial", "NaN", "+inf", "0x1p0" }) |raw| {
        try std.testing.expectError(error.InvalidSyntax, parse(raw));
    }
    try std.testing.expectError(error.UnsupportedUnit, (try parse("1lh")).compute(.{ .element_font_px = 16, .root_font_px = 16 }));
    try std.testing.expectError(error.UnsupportedUnit, parse("4vh"));
    try std.testing.expectError(error.UnsupportedFunction, parse("min(1px, 1em)"));
}

test "uncalculable standalone math retains its function refusal without weakening calc syntax" {
    try std.testing.expectError(error.UnsupportedFunction, parse(" /* before */ MiN(1px, 1em)"));
    try std.testing.expectError(error.UnsupportedFunction, parse("future-math(1px)"));
    try std.testing.expectError(error.UnsupportedSyntax, parse(" /* before */ CaLc(min(1px, 1em))"));
    try std.testing.expectError(error.InvalidSyntax, parse("min(1px,)"));
    const basis: Basis = .{ .element_font_px = 16, .root_font_px = 20 };
    try std.testing.expectEqual(Computed{ .px = 3 }, try (try parse("min(4px, 3px)")).compute(basis));
}

test "source and geometry bounds reject overflow and invalidate only required font bases" {
    const basis: Basis = .{ .element_font_px = 16, .root_font_px = 20 };
    try std.testing.expectError(error.LineHeightLimit, parse(&@as([max_source_bytes + 1]u8, @splat('1'))));
    try std.testing.expectError(error.LineHeightLimit, parse("1e9999999"));
    try std.testing.expectEqual(Computed{ .px = max_px }, try (try parse("32768px")).compute(basis));
    try std.testing.expectError(error.LineHeightLimit, (try parse("32768.1px")).compute(basis));
    try std.testing.expectError(error.LineHeightLimit, (try (try parse("1e308")).compute(basis)).used(16));
    const poisoned: Basis = .{ .element_font_px = -1, .root_font_px = std.math.nan(f64) };
    try std.testing.expectEqual(Computed{ .px = 12 }, try (try parse("12px")).compute(poisoned));
    try std.testing.expectError(error.InvalidFontBasis, (try parse("1em")).compute(poisoned));
    try std.testing.expectError(error.InvalidFontBasis, (try parse("1rem")).compute(poisoned));
    try std.testing.expectError(error.InvalidFontBasis, (try parse("120%")).compute(poisoned));
    try std.testing.expectEqual(Used{ .px = 24 }, try (Computed{ .px = 24 }).used(-1));
}

test "line-height math keeps numbers inheritable, resolves lengths, and clamps negative results" {
    const base: Basis = .{ .element_font_px = 12, .root_font_px = 16 };
    const length = try (try parse("calc(.25rem * 5)")).compute(base);
    try std.testing.expectEqual(Computed{ .px = 20 }, length);
    try std.testing.expectEqual(Used{ .px = 20 }, try length.used(40));
    const factor = try (try parse("calc(3 / 2)")).compute(base);
    try std.testing.expectEqual(Computed{ .number = 1.5 }, factor);
    try std.testing.expectEqual(Used{ .px = 60 }, try factor.used(40));
    try std.testing.expectEqual(Computed{ .px = 14 }, try (try parse("calc(50% + .5rem)")).compute(base));
    try std.testing.expectEqual(Computed{ .number = 0 }, try (try parse("calc(-1)")).compute(base));
    try std.testing.expectEqual(Computed{ .px = 0 }, try (try parse("calc(-1em)")).compute(base));
}

test "direct scalar calc division preserves the inherited line-height strut" {
    const value = try parse("calc(1.25 / .875)");
    const computed = try value.compute(.{ .element_font_px = 21, .root_font_px = 16 });
    try std.testing.expectEqual(Computed{ .number = 10.0 / 7.0 }, computed);
    try std.testing.expectEqual(Used{ .px = 30 }, try computed.used(21));
    try std.testing.expectEqual(Used{ .px = 20 }, try computed.used(14));
    try std.testing.expectEqual(Used{ .px = 10 }, try computed.used(7));
    try std.testing.expectError(error.UnsupportedSyntax, parse("calc(1.25 / 0)"));
    try std.testing.expectError(error.UnsupportedSyntax, parse("calc(1.25 / .875px)"));
}
