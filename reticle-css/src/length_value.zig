const std = @import("std");
const math = @import("math.zig");
const source_text = @import("source_text.zig");

const CalcTerms = math.CalcTerms;
const MathExpr = math.MathExpr;
const findMatchingParen = source_text.findMatchingParen;
const parseCalcLength = math.parseCalcLength;
const parseMathLength = math.parseMathLength;

pub const LengthUnit = enum {
    px,
    em,
    rem,
    percent,
    vh,
    vw,
    pt,
};

pub const LengthContext = struct {
    em_px: f32 = 16.0,
    rem_px: f32 = 16.0,
    viewport_width: f32 = 1280.0,
    viewport_height: f32 = 720.0,
    percent_base: f32 = 0.0,
    /// Without them both are half of an `em`.
    font: ?FontUnits.Sizes = null,
    /// Of the line, and of a line of the root element.
    line_px: f32 = 19.2,
    root_line_px: f32 = 19.2,
    /// The container that lengths can be relative to. The viewport without one.
    container_width: ?f32 = null,
    container_height: ?f32 = null,
};

/// What the units of a font measure in it.
pub const FontUnits = struct {
    ctx: *const anyopaque,
    /// Another one for other fonts.
    serial: u32,
    measure: *const fn (ctx: *const anyopaque, style: *const ComputedStyle) Sizes,

    /// Pixels of `1ex` and `1ch`.
    pub const Sizes = struct { ex: f32, ch: f32 };

    const ComputedStyle = @import("computed_style.zig").ComputedStyle;
};

pub const Length = struct {
    value: f32,
    unit: LengthUnit,
    is_calc: bool = false,
    calc_terms: CalcTerms = .{},
    has_math_expr: bool = false,
    math_expr: MathExpr = .{},

    pub fn dependsOnPercentage(self: Length) bool {
        if (self.has_math_expr) return self.math_expr.uses(.percent);
        return if (self.is_calc) self.calc_terms.percent != 0 else self.unit == .percent;
    }

    /// Whether the value changes with the font size of the element or its parent.
    pub fn isRelativeToFont(self: Length) bool {
        if (self.has_math_expr) return self.math_expr.uses(.percent) or self.math_expr.uses(.em);
        if (self.is_calc) return self.calc_terms.percent != 0 or self.calc_terms.em != 0;
        return self.unit == .percent or self.unit == .em;
    }

    pub fn tryToPx(self: Length, ctx: LengthContext) ?f32 {
        if (self.has_math_expr) {
            return self.math_expr.evalPx(ctx);
        }
        const res: f32 = if (self.is_calc)
            self.calc_terms.px +
                self.calc_terms.em * ctx.em_px +
                self.calc_terms.rem * ctx.rem_px +
                (self.calc_terms.percent / 100.0) * ctx.percent_base +
                (self.calc_terms.vw / 100.0) * ctx.viewport_width +
                (self.calc_terms.vh / 100.0) * ctx.viewport_height
        else switch (self.unit) {
            .px => self.value,
            .em => self.value * ctx.em_px,
            .rem => self.value * ctx.rem_px,
            .percent => (self.value / 100.0) * ctx.percent_base,
            .vh => (self.value / 100.0) * ctx.viewport_height,
            .vw => (self.value / 100.0) * ctx.viewport_width,
            .pt => self.value * (96.0 / 72.0),
        };
        if (!std.math.isFinite(res)) return null;
        return res;
    }

    pub fn toPx(self: Length, ctx: LengthContext) f32 {
        return self.tryToPx(ctx) orelse 0.0;
    }
};

pub fn parseLength(raw: []const u8) ?Length {
    const s = source_text.trimCss(raw);
    if (s.len == 0) return null;

    if (s[s.len - 1] == ')') {
        if (std.ascii.startsWithIgnoreCase(s, "calc(")) {
            const close = findMatchingParen(s, 4) orelse return null;
            if (close != s.len - 1) return null;
            if (parseCalcLength(s[5 .. s.len - 1])) |linear| return linear;
            return parseMathLength(s);
        }
        if (std.ascii.startsWithIgnoreCase(s, "min(")) {
            const close = findMatchingParen(s, 3) orelse return null;
            if (close != s.len - 1) return null;
            return parseMathLength(s);
        }
        if (std.ascii.startsWithIgnoreCase(s, "max(")) {
            const close = findMatchingParen(s, 3) orelse return null;
            if (close != s.len - 1) return null;
            return parseMathLength(s);
        }
        if (std.ascii.startsWithIgnoreCase(s, "clamp(")) {
            const close = findMatchingParen(s, 5) orelse return null;
            if (close != s.len - 1) return null;
            return parseMathLength(s);
        }
    }

    if (std.mem.eql(u8, s, "0") or std.mem.eql(u8, s, "+0") or std.mem.eql(u8, s, "-0") or std.mem.eql(u8, s, "0.0")) {
        return .{ .value = 0.0, .unit = .px };
    }

    if (s[s.len - 1] == '%') {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 1]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return .{ .value = v, .unit = .percent };
    }
    if (std.ascii.endsWithIgnoreCase(s, "rem")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 3]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return .{ .value = v, .unit = .rem };
    }
    if (std.ascii.endsWithIgnoreCase(s, "px")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 2]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return .{ .value = v, .unit = .px };
    }
    if (std.ascii.endsWithIgnoreCase(s, "em")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 2]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return .{ .value = v, .unit = .em };
    }
    if (std.ascii.endsWithIgnoreCase(s, "vh")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 2]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return .{ .value = v, .unit = .vh };
    }
    if (std.ascii.endsWithIgnoreCase(s, "vw")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 2]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return .{ .value = v, .unit = .vw };
    }
    if (std.ascii.endsWithIgnoreCase(s, "pt")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 2]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return .{ .value = v, .unit = .pt };
    }
    if (std.ascii.endsWithIgnoreCase(s, "pc")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 2]) catch return null;
        const px = v * 16.0;
        if (!std.math.isFinite(px)) return null;
        return .{ .value = px, .unit = .px };
    }
    if (std.ascii.endsWithIgnoreCase(s, "in")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 2]) catch return null;
        const px = v * 96.0;
        if (!std.math.isFinite(px)) return null;
        return .{ .value = px, .unit = .px };
    }
    if (std.ascii.endsWithIgnoreCase(s, "cm")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 2]) catch return null;
        const px = v * (96.0 / 2.54);
        if (!std.math.isFinite(px)) return null;
        return .{ .value = px, .unit = .px };
    }
    if (std.ascii.endsWithIgnoreCase(s, "mm")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 2]) catch return null;
        const px = v * (96.0 / 25.4);
        if (!std.math.isFinite(px)) return null;
        return .{ .value = px, .unit = .px };
    }
    return null;
}
