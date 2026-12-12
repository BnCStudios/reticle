const std = @import("std");
const css_math = @import("css_math.zig");

pub const initial_px: f64 = 16;
pub const max_px: f64 = 32768;
pub const ViewportSize = struct { width: u32, height: u32 };
pub const Viewport = struct {
    width: u32,
    height: u32,
    small: ?ViewportSize = null,
    large: ?ViewportSize = null,
    dynamic: ?ViewportSize = null,

    /// The embedding must own and certify the static browser chrome.
    pub fn fixed(width: u32, height: u32) Viewport {
        const size: ViewportSize = .{ .width = width, .height = height };
        return .{ .width = width, .height = height, .small = size, .large = size, .dynamic = size };
    }
};
pub const Unit = enum { px, em, rem, percent };
pub const Length = struct {
    magnitude: f64,
    unit: Unit,

    pub fn resolve(self: Length, em: f64, rem: f64) f64 {
        return switch (self.unit) {
            .px => self.magnitude,
            .em => self.magnitude * em,
            .rem => self.magnitude * rem,
            .percent => (self.magnitude / 100) * em,
        };
    }
};

/// CSS decimal spelling with optional sign and exponent. Reject Zig-only
/// spellings (underscores, hex, inf, NaN), including through var().
pub fn number(raw: []const u8) ?f64 {
    return numberAs(f64, raw);
}

fn numberAs(comptime Float: type, raw: []const u8) ?Float {
    var i: usize = 0;
    if (raw.len > 0 and (raw[0] == '+' or raw[0] == '-')) i += 1;
    const start = i;
    while (i < raw.len and std.ascii.isDigit(raw[i])) : (i += 1) {}
    const integral_digits = i - start;
    if (i + 1 < raw.len and raw[i] == '.' and std.ascii.isDigit(raw[i + 1])) {
        i += 2;
        while (i < raw.len and std.ascii.isDigit(raw[i])) : (i += 1) {}
    } else if (integral_digits == 0) return null;
    if (i < raw.len and (raw[i] == 'e' or raw[i] == 'E')) {
        i += 1;
        if (i < raw.len and (raw[i] == '+' or raw[i] == '-')) i += 1;
        const exponent_start = i;
        while (i < raw.len and std.ascii.isDigit(raw[i])) : (i += 1) {}
        if (i == exponent_start) return null;
    }
    if (i != raw.len) return null;
    const n = std.fmt.parseFloat(Float, raw) catch return null;
    return if (std.math.isFinite(n)) n else null;
}

// CSS Values and Units §6.2, with CSS px as the canonical unit:
// https://www.w3.org/TR/css-values-4/#absolute-lengths
const physical_scales = [_]struct { suffix: []const u8, px: f128 }{
    .{ .suffix = "in", .px = 96 },
    .{ .suffix = "cm", .px = 96.0 / 2.54 },
    .{ .suffix = "mm", .px = 96.0 / 25.4 },
    .{ .suffix = "q", .px = 96.0 / 101.6 },
    .{ .suffix = "pt", .px = 96.0 / 72.0 },
    .{ .suffix = "pc", .px = 16 },
};

/// Match a physical length token, not a unitless number or px spelling.
/// Normalize exactly once without coercing a fractional CSS pixel to int.
pub fn parsePhysical(raw: []const u8) ?Length {
    for (physical_scales) |entry| {
        if (raw.len <= entry.suffix.len or !std.ascii.eqlIgnoreCase(raw[raw.len - entry.suffix.len ..], entry.suffix)) continue;
        // Don't round the authored decimal and its unit ratio separately
        // at layout precision. Products such as 1.5875cm are exactly
        // 60 CSS px, not a 1/64 px short font strut after quantization.
        const wide = (numberAs(f128, raw[0 .. raw.len - entry.suffix.len]) orelse return null) * entry.px;
        const value: f64 = @floatCast(wide);
        return if (std.math.isFinite(value)) .{ .magnitude = value, .unit = .px } else null;
    }
    return null;
}

pub fn parse(raw: []const u8) ?Length {
    for ([_]struct { suffix: []const u8, unit: Unit }{
        .{ .suffix = "rem", .unit = .rem },
        .{ .suffix = "em", .unit = .em },
        .{ .suffix = "px", .unit = .px },
        .{ .suffix = "%", .unit = .percent },
    }) |unit| {
        if (raw.len > unit.suffix.len and std.ascii.eqlIgnoreCase(raw[raw.len - unit.suffix.len ..], unit.suffix)) {
            return .{ .magnitude = number(raw[0 .. raw.len - unit.suffix.len]) orelse return null, .unit = unit.unit };
        }
    }
    if (parsePhysical(raw)) |length| return length;
    return if ((number(raw) orelse return null) == 0) .{ .magnitude = 0, .unit = .px } else null;
}

test "decimal CSS numbers, exponent, zero and rejected spellings" {
    try std.testing.expectEqual(@as(f64, 24), parse("+1.5e0EM").?.resolve(16, 32));
    try std.testing.expectEqual(@as(f64, 4), parse(".125rem").?.resolve(16, 32));
    try std.testing.expectEqual(@as(f64, 0), parse("-0").?.resolve(16, 32));
    for ([_][]const u8{ "1.rem", "1_6px", "0x1p0em", "infpx", "1 e2em", "1e+px", "12", "em" }) |raw| {
        try std.testing.expect(parse(raw) == null);
    }
}

// CSS Values and Units Level 4 (§ viewport-relative lengths and § calc()):
// https://www.w3.org/TR/css-values-4/#viewport-relative-lengths
// https://www.w3.org/TR/css-values-4/#calc-notation
pub const Basis = struct { parent_font_px: f64, root_font_px: f64, viewport: ?Viewport = null, x_height_px: ?f64 = null };
pub const max_expression_bytes = 512;
/// The style caller provides the definite selected current/parent and root
/// line metrics. A missing basis is not a font-size approximation.
pub const LineUnits = struct {
    local_px: ?f64 = null,
    root_px: ?f64 = null,

    pub const Scope = union(enum) {
        legacy,
        syntax,
        winning: *const LineUnits,

        fn lower(self: Scope, amount: f64, is_root: bool) ExpressionError!f64 {
            return switch (self) {
                .legacy => error.UnsupportedSyntax,
                // Only validation may use this branch; never produce computed values.
                .syntax => amount,
                .winning => |basis| if (amount == 0) 0 else finite(amount * try LineUnits.pixels(if (is_root) basis.root_px else basis.local_px)),
            };
        }
    };

    pub fn pixels(value: ?f64) ExpressionError!f64 {
        const px = value orelse return error.NoLineHeightBasis;
        if (!std.math.isFinite(px) or px < 0 or px > max_px) return error.ExpressionLimit;
        return px;
    }
};

pub const max_expression_terms = 64;
pub const max_expression_depth = 12;
pub const ExpressionError = error{ InvalidSyntax, UnsupportedSyntax, ExpressionLimit, NoViewportBasis, NoLineHeightBasis };

const Coefficient = enum {
    px,
    em,
    rem,
    percent,
    vw,
    vh,
    ex,
    svw,
    svh,
    lvw,
    lvh,
    dvw,
    dvh,
};
const advanced_viewport_units = [_]Coefficient{ .svw, .svh, .lvw, .lvh, .dvw, .dvh };

/// Recognize one CSS dimension, not a calc/variable expression or suffix
/// resemblance. Default viewport units use the large viewport when known.
pub fn defaultViewportMagnitude(source: []const u8) ?f64 {
    if (source.len <= 2) return null;
    const suffix = source[source.len - 2 ..];
    if (!std.ascii.eqlIgnoreCase(suffix, "vw") and !std.ascii.eqlIgnoreCase(suffix, "vh")) return null;
    return number(source[0 .. source.len - 2]);
}

pub fn advancedViewportSuffix(source: []const u8) bool {
    inline for (advanced_viewport_units) |unit| {
        if (std.ascii.endsWithIgnoreCase(source, @tagName(unit))) return true;
    }
    return false;
}
const Linear = [std.enums.values(Coefficient).len]f64;
const Term = union(enum) { number: f64, angle: f64, length: Linear };

pub fn startsMath(raw: []const u8) bool {
    const value = std.mem.trimStart(u8, raw, " \t\r\n\x0c");
    return std.ascii.startsWithIgnoreCase(value, "calc(") or css_math.Op.starts(value) != null;
}

fn angleUnit(raw: []const u8, n: f64) ?Term {
    const ratio: f64 = if (std.ascii.eqlIgnoreCase(raw, "deg")) 1 else if (std.ascii.eqlIgnoreCase(raw, "grad")) 0.9 else if (std.ascii.eqlIgnoreCase(raw, "turn")) 360 else if (std.ascii.eqlIgnoreCase(raw, "rad")) 180.0 / std.math.pi else return null;
    return .{ .angle = n * ratio };
}

const Scalar = struct {
    value: f64,
    basis: ?usize = null,
};

fn basisScalar(term: Term) ExpressionError!Scalar {
    switch (term) {
        .angle => |n| return .{ .value = n },
        .number => |n| return .{ .value = n },
        .length => |parts| {
            var basis: ?usize = null;
            for (parts, 0..) |amount, index| {
                if (amount == 0) continue;
                if (basis != null) return error.UnsupportedSyntax;
                basis = index;
            }
            return .{ .value = if (basis) |b| parts[b] else 0, .basis = basis };
        },
    }
}

pub const LengthPercentage = struct {
    px: f64,
    percent: f64,
};

pub const Expression = struct {
    pub fn needsXHeight(self: Expression) bool {
        return self.coefficients[@backingInt(Coefficient.ex)] != 0;
    }

    coefficients: Linear,
    /// Only a math expression clamps a negative result at computed-value
    /// time. Negative literal sizes cannot take a cascade slot.
    clamp_negative: bool = false,

    /// Preserve the containing-block term while resolving environment units.
    /// Unlike font-size, an inset is signed and its percentage basis is not
    /// the element's font size.
    pub fn forPosition(self: Expression, basis: Basis) ExpressionError!LengthPercentage {
        const coefficient = @backingInt(Coefficient.percent);
        var scalar = self;
        scalar.coefficients[coefficient] = 0;
        const px = try scalar.evaluateUnclamped(basis);
        const percent = self.coefficients[coefficient];
        if (!std.math.isFinite(px) or @abs(px) > max_px or @abs(percent) > max_px) return error.ExpressionLimit;
        return .{ .px = px, .percent = percent };
    }

    pub fn evaluate(self: Expression, basis: Basis) ExpressionError!f64 {
        const raw = try self.evaluateUnclamped(basis);
        const value = if (self.clamp_negative) @max(0.0, raw) else raw;
        if (value < 0 or value > max_px) return error.ExpressionLimit;
        return value;
    }

    fn evaluateUnclamped(self: Expression, basis: Basis) ExpressionError!f64 {
        if (!std.math.isFinite(basis.parent_font_px) or !std.math.isFinite(basis.root_font_px) or
            basis.parent_font_px < 0 or basis.root_font_px < 0)
            return error.ExpressionLimit;
        const c = self.coefficients;
        var value = c[@backingInt(Coefficient.px)] + c[@backingInt(Coefficient.em)] * basis.parent_font_px +
            c[@backingInt(Coefficient.rem)] * basis.root_font_px +
            c[@backingInt(Coefficient.percent)] * (basis.parent_font_px / 100);
        if (self.needsXHeight()) {
            const x = basis.x_height_px orelse return error.UnsupportedSyntax;
            if (!std.math.isFinite(x) or x <= 0 or x > max_px) return error.ExpressionLimit;
            value += c[@backingInt(Coefficient.ex)] * x;
        }
        if (c[@backingInt(Coefficient.vw)] != 0 or c[@backingInt(Coefficient.vh)] != 0) {
            const viewport = basis.viewport orelse return error.NoViewportBasis;
            value += c[@backingInt(Coefficient.vw)] * @as(f64, @floatFromInt(viewport.width)) / 100;
            value += c[@backingInt(Coefficient.vh)] * @as(f64, @floatFromInt(viewport.height)) / 100;
        }
        inline for (advanced_viewport_units) |unit| {
            const coefficient = c[@backingInt(unit)];
            if (coefficient != 0) {
                const viewport = basis.viewport orelse return error.NoViewportBasis;
                const size = (switch (unit) {
                    .svw, .svh => viewport.small,
                    .lvw, .lvh => viewport.large,
                    .dvw, .dvh => viewport.dynamic,
                    else => unreachable,
                }) orelse return error.NoViewportBasis;
                const axis = switch (unit) {
                    .svw, .lvw, .dvw => size.width,
                    .svh, .lvh, .dvh => size.height,
                    else => unreachable,
                };
                value += coefficient * @as(f64, @floatFromInt(axis)) / 100;
            }
        }
        if (!std.math.isFinite(value)) return error.ExpressionLimit;
        return value;
    }
};

fn whitespace(ch: u8) bool {
    return switch (ch) {
        ' ', '\r', '\n', '\t', '\x0c' => true,
        else => false,
    };
}

fn signed(ch: u8) bool {
    return ch == '+' or ch == '-';
}

fn unitTerm(amount: f64, suffix: []const u8, allow_ex: bool) ?Term {
    if (allow_ex and std.ascii.eqlIgnoreCase(suffix, "ex")) {
        var result: Linear = @splat(0);
        result[@backingInt(Coefficient.ex)] = amount;
        return .{ .length = result };
    }
    if (suffix.len == 0) return .{ .number = amount };
    for ([_]struct { []const u8, Coefficient }{
        .{ "px", .px }, .{ "em", .em }, .{ "rem", .rem }, .{ "%", .percent }, .{ "vw", .vw }, .{ "vh", .vh },
    }) |entry| {
        if (std.ascii.eqlIgnoreCase(suffix, entry[0])) {
            var result: Linear = @splat(0);
            result[@backingInt(entry[1])] = amount;
            return .{ .length = result };
        }
    }
    inline for (advanced_viewport_units) |unit| {
        if (std.ascii.eqlIgnoreCase(suffix, @tagName(unit))) {
            var result: Linear = @splat(0);
            result[@backingInt(unit)] = amount;
            return .{ .length = result };
        }
    }
    return null;
}

const Parser = struct {
    bytes: []const u8,
    i: usize = 0,
    terms: usize = 0,
    allow_ex: bool = false,
    line_scope: LineUnits.Scope = .legacy,

    fn peek(p: *const Parser) ?u8 {
        return if (p.i == p.bytes.len) null else p.bytes[p.i];
    }

    fn starts(p: *const Parser, literal: []const u8) bool {
        return std.ascii.startsWithIgnoreCase(p.bytes[p.i..], literal);
    }

    /// CSS comments separate tokens but do not themselves add whitespace.
    fn trivia(p: *Parser) ExpressionError!bool {
        var had_space = false;
        while (p.peek()) |ch| {
            if (whitespace(ch)) {
                had_space = true;
                p.i += 1;
            } else if (p.starts("/*")) {
                const close = std.mem.indexOfPos(u8, p.bytes, p.i + 2, "*/") orelse return error.InvalidSyntax;
                p.i = close + 2;
            } else break;
        }
        return had_space;
    }

    fn bump(p: *Parser) ExpressionError!void {
        if (p.terms == max_expression_terms) return error.ExpressionLimit;
        p.terms += 1;
    }

    fn atom(p: *Parser, depth: usize, in_math: bool) ExpressionError!Term {
        if (depth > max_expression_depth) return error.ExpressionLimit;
        try p.bump();
        _ = try p.trivia();
        if (p.starts("calc(") or (in_math and p.peek() == '(')) {
            p.i += if (p.starts("calc(")) @as(usize, 5) else 1;
            const value = try p.sum(depth + 1);
            _ = try p.trivia();
            if (p.peek() != ')') return error.InvalidSyntax;
            p.i += 1;
            return value;
        }
        if (css_math.Op.starts(p.bytes[p.i..])) |op| {
            p.i += @tagName(op).len + 1;
            return p.mathFunction(depth, op);
        }
        if (in_math) for ([_]struct { []const u8, f64 }{ .{ "pi", std.math.pi }, .{ "e", std.math.e } }) |entry| {
            if (!p.starts(entry[0])) continue;
            const end = p.i + entry[0].len;
            if (end < p.bytes.len and (std.ascii.isAlphanumeric(p.bytes[end]) or p.bytes[end] == '-' or p.bytes[end] == '_')) continue;
            p.i = end;
            return .{ .number = entry[1] };
        };
        const begin = p.i;
        if (p.peek()) |ch| if (signed(ch)) {
            p.i += 1;
        };
        const integer_start = p.i;
        while (p.peek()) |ch| {
            if (!std.ascii.isDigit(ch)) break;
            p.i += 1;
        }
        const integer_digits = p.i - integer_start;
        if (p.peek() == '.' and p.i + 1 < p.bytes.len and std.ascii.isDigit(p.bytes[p.i + 1])) {
            p.i += 1;
            while (p.peek()) |ch| {
                if (!std.ascii.isDigit(ch)) break;
                p.i += 1;
            }
        } else if (integer_digits == 0) {
            const ch = p.peek() orelse return error.InvalidSyntax;
            return if (std.ascii.isAlphabetic(ch) or ch == '\\' or ch >= 0x80) error.UnsupportedSyntax else error.InvalidSyntax;
        }
        if (p.peek()) |ch| if (ch == 'e' or ch == 'E') {
            var digits = p.i + 1;
            if (digits < p.bytes.len and signed(p.bytes[digits])) digits += 1;
            if (digits < p.bytes.len and std.ascii.isDigit(p.bytes[digits])) {
                p.i = digits + 1;
                while (p.peek()) |digit| {
                    if (!std.ascii.isDigit(digit)) break;
                    p.i += 1;
                }
            }
        };
        const scalar_value = number(p.bytes[begin..p.i]) orelse return error.ExpressionLimit;
        const start_unit = p.i;
        if (p.peek() == '%') {
            p.i += 1;
        } else {
            while (p.peek()) |ch| {
                if (ch == '\\' or ch >= 0x80) return error.UnsupportedSyntax;
                if (!std.ascii.isAlphabetic(ch)) break;
                p.i += 1;
            }
        }
        if (parsePhysical(p.bytes[begin..p.i])) |physical| {
            var result: Linear = @splat(0);
            result[@backingInt(Coefficient.px)] = physical.magnitude;
            return .{ .length = result };
        }
        const unit = p.bytes[start_unit..p.i];
        if (p.line_scope != .legacy) {
            const is_root = std.ascii.eqlIgnoreCase(unit, "rlh");
            if (is_root or std.ascii.eqlIgnoreCase(unit, "lh")) {
                var result: Linear = @splat(0);
                result[@backingInt(Coefficient.px)] = try p.line_scope.lower(scalar_value, is_root);
                return .{ .length = result };
            }
        }
        return unitTerm(scalar_value, unit, p.allow_ex) orelse if (in_math) angleUnit(unit, scalar_value) orelse error.UnsupportedSyntax else error.UnsupportedSyntax;
    }

    fn mathFunction(p: *Parser, depth: usize, op: css_math.Op) ExpressionError!Term {
        _ = try p.trivia();
        var strategy: css_math.Strategy = .nearest;
        if (op == .round) {
            const start = p.i;
            while (p.peek()) |ch| {
                if (!std.ascii.isAlphabetic(ch) and ch != '-') break;
                p.i += 1;
            }
            if (css_math.strategy(p.bytes[start..p.i])) |v| {
                strategy = v;
                _ = try p.trivia();
                if (p.peek() != ',') return error.InvalidSyntax;
                p.i += 1;
            } else p.i = start;
        }
        var item = try p.sum(depth + 1);
        const domain: css_math.Domain = switch (item) {
            .number => .number,
            .angle => .angle,
            .length => .quantity,
        };
        const output = op.result(domain) catch return error.InvalidSyntax;
        const first_kind = std.meta.activeTag(item);
        var basis: ?usize = null;
        var args: [16]f64 = undefined;
        var count: usize = 0;
        while (true) {
            if (count == args.len) return error.ExpressionLimit;
            if (std.meta.activeTag(item) != first_kind) return error.InvalidSyntax;
            const v = try basisScalar(item);
            if (v.basis) |b| {
                // An expression requiring more than one independent
                // basis cannot be reduced to linear coefficients.
                if (basis != null and basis != b) return error.UnsupportedSyntax;
                basis = b;
            }
            args[count] = v.value;
            count += 1;
            _ = try p.trivia();
            if (p.peek() != ',') break;
            p.i += 1;
            item = try p.sum(depth + 1);
        }
        if (p.peek() != ')') return error.InvalidSyntax;
        p.i += 1;
        if (domain == .quantity and output != .quantity and basis != @as(?usize, @backingInt(Coefficient.px)))
            return error.UnsupportedSyntax;
        const n = try finite(css_math.evaluate(op, domain, args[0..count], strategy) catch return error.InvalidSyntax);
        return switch (output) {
            .number => .{ .number = n },
            .angle => .{ .angle = n },
            .quantity => pos: {
                var result: Linear = @splat(0);
                if (basis) |b| result[b] = n else if (n != 0) return error.UnsupportedSyntax;
                break :pos .{ .length = result };
            },
        };
    }

    fn prod(p: *Parser, depth: usize) ExpressionError!Term {
        var value = try p.atom(depth, true);
        while (true) {
            const undo = p.i;
            _ = try p.trivia();
            const op = p.peek();
            if (op != '*' and op != '/') {
                p.i = undo;
                return value;
            }
            try p.bump();
            p.i += 1;
            value = try multiply(value, try p.atom(depth, true), op.? == '/');
        }
    }

    fn sum(p: *Parser, depth: usize) ExpressionError!Term {
        var value = try p.prod(depth);
        while (true) {
            const undo = p.i;
            const before = try p.trivia();
            const op = p.peek();
            if (op != '+' and op != '-') {
                p.i = undo;
                return value;
            }
            p.i += 1;
            if (!before or !try p.trivia()) return error.InvalidSyntax;
            try p.bump();
            value = try add(value, try p.prod(depth), op.? == '-');
        }
    }
};

fn finite(value: f64) ExpressionError!f64 {
    return if (std.math.isFinite(value)) value else error.ExpressionLimit;
}

fn scale(term: Term, factor: f64) ExpressionError!Term {
    return switch (term) {
        .number => |n| .{ .number = try finite(n * factor) },
        .angle => |n| .{ .angle = try finite(n * factor) },
        .length => |list| blk: {
            var next: Linear = undefined;
            for (list, 0..) |amount, i| next[i] = try finite(amount * factor);
            break :blk .{ .length = next };
        },
    };
}

fn add(left: Term, right: Term, subtract: bool) ExpressionError!Term {
    if (std.meta.activeTag(left) != std.meta.activeTag(right)) return error.InvalidSyntax;
    const sign: f64 = if (subtract) -1 else 1;
    return switch (left) {
        .number => |n| .{ .number = try finite(n + sign * right.number) },
        .angle => |n| .{ .angle = try finite(n + sign * right.angle) },
        .length => |list| blk: {
            var result: Linear = undefined;
            for (list, 0..) |value, i| result[i] = try finite(value + sign * right.length[i]);
            break :blk .{ .length = result };
        },
    };
}

fn multiply(left: Term, right: Term, divide: bool) ExpressionError!Term {
    if (divide) {
        if (right != .number or right.number == 0) return error.UnsupportedSyntax;
        // Evaluate scalar division directly. Multiplying by a rounded
        // reciprocal introduces a second rounding before the property can
        // consume the number (e.g. line-height: calc(1.25 / .875)).
        if (left == .number) return .{ .number = try finite(left.number / right.number) };
        return scale(left, try finite(1 / right.number));
    }
    if (right == .number) return scale(left, right.number);
    if (left == .number) return scale(right, left.number);
    // Values 4 defines compound dimensions, but this scoped evaluator does
    // not represent them or later cancellation of higher powers.
    return error.UnsupportedSyntax;
}

/// A property that accepts both CSS numbers and lengths must preserve
/// the dimensional result of the same bounded math parser.
pub const NonnegativeCalc = union(enum) { number: f64, length: Expression };

pub fn parseNonnegativeCalc(source: []const u8) ExpressionError!NonnegativeCalc {
    return parseNonnegativeCalcScoped(source, .legacy);
}

pub fn parseLineHeightCalc(source: []const u8, scope: LineUnits.Scope) ExpressionError!NonnegativeCalc {
    return parseNonnegativeCalcScoped(source, scope);
}

fn parseNonnegativeCalcScoped(source: []const u8, scope: LineUnits.Scope) ExpressionError!NonnegativeCalc {
    if (source.len > max_expression_bytes) return error.ExpressionLimit;
    var parser: Parser = .{ .bytes = source, .line_scope = scope };
    _ = try parser.trivia();
    if (!startsMath(source[parser.i..])) return error.InvalidSyntax;
    const token = try parser.atom(0, false);
    _ = try parser.trivia();
    if (parser.peek() != null) return error.InvalidSyntax;
    return switch (token) {
        .number => |number_value| .{ .number = @max(0, try finite(number_value)) },
        .angle => error.InvalidSyntax,
        .length => |terms| .{ .length = .{ .coefficients = terms, .clamp_negative = true } },
    };
}

pub fn parseAlphaMath(source: []const u8) ExpressionError!f64 {
    if (source.len > max_expression_bytes) return error.ExpressionLimit;
    var p: Parser = .{ .bytes = source };
    _ = try p.trivia();
    if (!startsMath(source[p.i..])) return error.InvalidSyntax;
    const value = try p.atom(0, false);
    _ = try p.trivia();
    if (p.peek() != null) return error.InvalidSyntax;
    return switch (value) {
        .number => |v| try finite(v),
        .angle => error.InvalidSyntax,
        .length => |parts| alpha: {
            const index = @backingInt(Coefficient.percent);
            for (parts, 0..) |n, i| if (n != 0 and i != index) return error.InvalidSyntax;
            const amount = parts[index];
            if (amount == 0) return error.UnsupportedSyntax;
            break :alpha try finite(amount / 100);
        },
    };
}

pub fn parseFontSize(source: []const u8) ExpressionError!Expression {
    return parseLinearLength(source, false, false, .legacy);
}

pub fn parsePosition(source: []const u8) ExpressionError!Expression {
    return parseLinearLength(source, true, false, .legacy);
}

pub fn parseOutlineLength(source: []const u8) ExpressionError!Expression {
    return parseLinearLength(source, true, true, .legacy);
}

pub fn parseFontSizeWithLineUnits(source: []const u8, scope: LineUnits.Scope) ExpressionError!Expression {
    return parseLinearLength(source, false, false, scope);
}

pub fn parseBoxSizeWithLineUnits(source: []const u8, scope: LineUnits.Scope) ExpressionError!Expression {
    return parseLinearLength(source, true, false, scope);
}

/// Identify direct numeric declarations only. Math is parsed separately.
pub fn lineUnitSuffix(source: []const u8) bool {
    if (source.len <= 2 or !std.ascii.endsWithIgnoreCase(source, "lh")) return false;
    const len: usize = if (std.ascii.endsWithIgnoreCase(source, "rlh")) 3 else 2;
    return number(source[0 .. source.len - len]) != null;
}

fn parseLinearLength(source: []const u8, signed_length: bool, allow_ex: bool, scope: LineUnits.Scope) ExpressionError!Expression {
    if (source.len > max_expression_bytes) return error.ExpressionLimit;
    var p: Parser = .{ .bytes = source, .allow_ex = allow_ex, .line_scope = scope };
    _ = try p.trivia();
    const is_math = startsMath(source[p.i..]);
    const token = try p.atom(0, false);
    _ = try p.trivia();
    if (p.peek() != null) return error.InvalidSyntax;
    if (token == .number) {
        if (is_math or token.number != 0) return error.InvalidSyntax;
        return .{ .coefficients = @splat(0) };
    }
    if (token == .angle) return error.InvalidSyntax;
    for (token.length) |coef| {
        if (!std.math.isFinite(coef)) return error.ExpressionLimit;
        if (!signed_length and !is_math and coef < 0) return error.InvalidSyntax;
    }
    return .{ .coefficients = token.length, .clamp_negative = is_math and !signed_length };
}

test "typed font calc adds length-percentage terms, preserves multiplication precedence and resolves real bases" {
    const basis: Basis = .{ .parent_font_px = 20, .root_font_px = 16, .viewport = .{ .width = 360, .height = 800 } };
    for ([_]struct { []const u8, f64 }{
        .{ "calc(1.375rem + 1.5vw)", 27.4 },
        .{ "calc(1.325rem + .9vw)", 24.44 },
        .{ "calc(1.3rem + .6vw)", 22.96 },
        .{ "calc(1.275rem + .3vw)", 21.48 },
        .{ "calc(50% + 0.5em + 1vh)", 28 },
        .{ "calc(2px + 3 * (1em - 4px) / 2)", 26 },
        .{ "calc(2*calc(.5in - 1rem))", 64 },
        .{ "+.5vw", 1.8 },
        .{ "CALC(1e1px + 1E-1vw)", 10.36 },
        .{ "calc(1px - 2rem)", 0 },
        .{ "calc(0 * 1px)", 0 },
    }) |case| {
        try std.testing.expectApproxEqAbs(case[1], try (try parseFontSize(case[0])).evaluate(basis), 1e-10);
    }
}

test "typed font calc rejects mixed numbers, forged token whitespace and missing or unsupported bases" {
    for ([_][]const u8{
        "calc(1px+2px)",       "calc(1px +2px)", "calc(1px/*space*/+ 2px)", "calc(1px +/*space*/2px)",
        "calc(1px + 2)",       "calc(2)",        "calc(0)",                 "calc(2px + )",
        "calc((1px)",          "1 px",           "-1vw",                    "(2rem)",
        "calc(1px + 2px) 1vw",
    }) |raw| try std.testing.expectError(error.InvalidSyntax, parseFontSize(raw));
    for ([_][]const u8{
        "calc(1px / 0)", "calc(1px / 1rem)", "calc(2px * 3px)", "calc(infinity * 1px)", "calc(10vi)", "min(1rem,2em)",
    }) |raw| try std.testing.expectError(error.UnsupportedSyntax, parseFontSize(raw));
    const missing: Basis = .{ .parent_font_px = 16, .root_font_px = 16 };
    try std.testing.expectError(error.NoViewportBasis, (try parseFontSize("calc(1rem + 1vw)")).evaluate(missing));
    try std.testing.expectEqual(@as(f64, 16), try (try parseFontSize("calc(1rem + 1vh - 1vh)")).evaluate(missing));
    try std.testing.expectError(error.ExpressionLimit, (try parseFontSize("calc(40000px)")).evaluate(missing));
    const deep = "calc(" ++ "(((((((((((((1px)))))))))))))" ++ ")";
    try std.testing.expectError(error.ExpressionLimit, parseFontSize(deep));
    const overlong: [max_expression_bytes + 1]u8 = @splat('1');
    try std.testing.expectError(error.ExpressionLimit, parseFontSize(&overlong));
}

test "signed position calc does not resolve the layout percentage against font size" {
    const expression = try parsePosition("calc(25% + .5em - 2rem + 1vh)");
    const v = try expression.forPosition(.{ .parent_font_px = 20, .root_font_px = 16, .viewport = .{ .width = 320, .height = 180 } });
    try std.testing.expectApproxEqAbs(@as(f64, -20.2), v.px, 1e-9);
    try std.testing.expectEqual(@as(f64, 25), v.percent);
    try std.testing.expectError(error.NoViewportBasis, expression.forPosition(.{ .parent_font_px = 20, .root_font_px = 16 }));
}

test "CSS physical dimensions share canonical conversion with position math" {
    const basis: Basis = .{ .parent_font_px = 16, .root_font_px = 16 };
    for ([_][]const u8{ "1in", "2.54cM", "+25.4MM", "101.6Q", "7.2e1pt", "6pc" }) |raw| {
        const length = parse(raw).?;
        try std.testing.expectEqual(Unit.px, length.unit);
        const at_position = try (try parsePosition(raw)).forPosition(basis);
        try std.testing.expectEqual(length.magnitude, at_position.px);
        try std.testing.expectApproxEqAbs(@as(f64, 96), length.magnitude, 1e-12);
    }
    try std.testing.expectApproxEqAbs(@as(f64, -48), parse("-.5in").?.magnitude, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0 / 3.0), parse("1pt").?.magnitude, 1e-12);
    for ([_][]const u8{ "1. cm", "1pt/mm", "1 pc", "1enh", "1e309in", "1kHz", "1s" }) |raw| {
        try std.testing.expect(parsePhysical(raw) == null);
    }
}

test "equivalent decimal physical tokens do not cross pixel quantum boundaries" {
    for ([_][]const u8{ "0.625in", "1.5875cm", "15.875mm", "45pt", "3.75pc" }) |value|
        try std.testing.expectEqual(@as(f64, 60), parse(value).?.magnitude);
    try std.testing.expectApproxEqAbs(@as(f64, 37.79527559055118), parse("1cm").?.magnitude, 1e-12);
}

test "advanced viewport units retain distinct dimensions and axis" {
    const basis: Basis = .{ .parent_font_px = 16, .root_font_px = 16, .viewport = .{
        .width = 900,
        .height = 850,
        .small = .{ .width = 300, .height = 400 },
        .large = .{ .width = 700, .height = 800 },
        .dynamic = .{ .width = 500, .height = 600 },
    } };
    const cases = .{
        .{ "100svw", 300.0 },                     .{ "100svh", 400.0 }, .{ "100lvw", 700.0 }, .{ "100lvh", 800.0 },
        .{ "100dvw", 500.0 },                     .{ "100dvh", 600.0 }, .{ "100vw", 900.0 },  .{ "100vh", 850.0 },
        .{ "calc(50dvh + 10svw - 5lvh)", 290.0 },
    };
    inline for (cases) |case| try std.testing.expectEqual(case[1], try (try parseFontSize(case[0])).evaluate(basis));
    try std.testing.expectError(error.NoViewportBasis, (try parsePosition("10dvW")).forPosition(.{
        .parent_font_px = 16,
        .root_font_px = 16,
        .viewport = .{ .width = 19, .height = 21 },
    }));
}
