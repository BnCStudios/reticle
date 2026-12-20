const std = @import("std");
const parser = @import("parser.zig");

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
};

pub const CalcTerms = struct {
    px: f32 = 0.0,
    em: f32 = 0.0,
    rem: f32 = 0.0,
    percent: f32 = 0.0,
    vw: f32 = 0.0,
    vh: f32 = 0.0,

    pub fn add(self: CalcTerms, other: CalcTerms) CalcTerms {
        return .{
            .px = self.px + other.px,
            .em = self.em + other.em,
            .rem = self.rem + other.rem,
            .percent = self.percent + other.percent,
            .vw = self.vw + other.vw,
            .vh = self.vh + other.vh,
        };
    }

    pub fn sub(self: CalcTerms, other: CalcTerms) CalcTerms {
        return .{
            .px = self.px - other.px,
            .em = self.em - other.em,
            .rem = self.rem - other.rem,
            .percent = self.percent - other.percent,
            .vw = self.vw - other.vw,
            .vh = self.vh - other.vh,
        };
    }

    pub fn scale(self: CalcTerms, factor: f32) CalcTerms {
        return .{
            .px = self.px * factor,
            .em = self.em * factor,
            .rem = self.rem * factor,
            .percent = self.percent * factor,
            .vw = self.vw * factor,
            .vh = self.vh * factor,
        };
    }

    pub fn isFinite(self: CalcTerms) bool {
        return std.math.isFinite(self.px) and
            std.math.isFinite(self.em) and
            std.math.isFinite(self.rem) and
            std.math.isFinite(self.percent) and
            std.math.isFinite(self.vw) and
            std.math.isFinite(self.vh);
    }
};

pub const max_math_nodes: usize = 48;
pub const max_math_depth: u8 = 16;

pub const MathNodeKind = enum(u8) {
    number,
    length,
    add,
    sub,
    mul,
    div,
    neg,
    min_fn,
    max_fn,
    clamp_fn,
};

pub const MathNode = struct {
    value: f32 = 0.0,
    kind: MathNodeKind = .number,
    unit: LengthUnit = .px,
    a: u8 = 0,
    b: u8 = 0,
    c: u8 = 0,
    next: u8 = 0xff,
};

pub const MathExpr = struct {
    nodes: [max_math_nodes]MathNode = @splat(.{}),
    len: u8 = 0,
    root: u8 = 0,

    pub fn evalPx(self: *const MathExpr, ctx: LengthContext) ?f32 {
        if (self.len == 0 or self.root >= self.len or self.len > max_math_nodes) return null;
        return self.evalNode(self.root, ctx, 0);
    }

    fn evalNode(self: *const MathExpr, idx: u8, ctx: LengthContext, depth: u8) ?f32 {
        if (depth >= max_math_depth or idx >= self.len) return null;
        const node = self.nodes[idx];
        const result: f32 = switch (node.kind) {
            .number => node.value,
            .length => switch (node.unit) {
                .px => node.value,
                .em => node.value * ctx.em_px,
                .rem => node.value * ctx.rem_px,
                .percent => (node.value / 100.0) * ctx.percent_base,
                .vh => (node.value / 100.0) * ctx.viewport_height,
                .vw => (node.value / 100.0) * ctx.viewport_width,
                .pt => node.value * (96.0 / 72.0),
            },
            .neg => blk: {
                const v = self.evalNode(node.a, ctx, depth + 1) orelse return null;
                break :blk -v;
            },
            .add => blk: {
                const l = self.evalNode(node.a, ctx, depth + 1) orelse return null;
                const r = self.evalNode(node.b, ctx, depth + 1) orelse return null;
                break :blk l + r;
            },
            .sub => blk: {
                const l = self.evalNode(node.a, ctx, depth + 1) orelse return null;
                const r = self.evalNode(node.b, ctx, depth + 1) orelse return null;
                break :blk l - r;
            },
            .mul => blk: {
                const l = self.evalNode(node.a, ctx, depth + 1) orelse return null;
                const r = self.evalNode(node.b, ctx, depth + 1) orelse return null;
                break :blk l * r;
            },
            .div => blk: {
                const l = self.evalNode(node.a, ctx, depth + 1) orelse return null;
                const r = self.evalNode(node.b, ctx, depth + 1) orelse return null;
                if (r == 0.0 or !std.math.isFinite(r)) return null;
                break :blk l / r;
            },
            .min_fn => blk: {
                var cur = node.a;
                if (cur >= self.len) return null;
                var best = self.evalNode(cur, ctx, depth + 1) orelse return null;
                var steps: usize = 0;
                cur = self.nodes[cur].next;
                while (cur != 0xff and steps < max_math_nodes) : (steps += 1) {
                    if (cur >= self.len) return null;
                    const v = self.evalNode(cur, ctx, depth + 1) orelse return null;
                    if (v < best) best = v;
                    cur = self.nodes[cur].next;
                }
                break :blk best;
            },
            .max_fn => blk: {
                var cur = node.a;
                if (cur >= self.len) return null;
                var best = self.evalNode(cur, ctx, depth + 1) orelse return null;
                var steps: usize = 0;
                cur = self.nodes[cur].next;
                while (cur != 0xff and steps < max_math_nodes) : (steps += 1) {
                    if (cur >= self.len) return null;
                    const v = self.evalNode(cur, ctx, depth + 1) orelse return null;
                    if (v > best) best = v;
                    cur = self.nodes[cur].next;
                }
                break :blk best;
            },
            .clamp_fn => blk: {
                const lo = self.evalNode(node.a, ctx, depth + 1) orelse return null;
                const val = self.evalNode(node.b, ctx, depth + 1) orelse return null;
                const hi = self.evalNode(node.c, ctx, depth + 1) orelse return null;
                // Per CSS Values 4: clamp(MIN, VAL, MAX) == max(MIN, min(VAL, MAX)).
                const capped = if (val < hi) val else hi;
                break :blk if (lo > capped) lo else capped;
            },
        };
        if (!std.math.isFinite(result)) return null;
        return result;
    }
};

pub const Length = struct {
    value: f32,
    unit: LengthUnit,
    is_calc: bool = false,
    calc_terms: CalcTerms = .{},
    has_math_expr: bool = false,
    math_expr: MathExpr = .{},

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

pub const PropertyDecl = struct {
    property: []const u8,
    value: []const u8,
};

pub const VarError = error{
    VarCycle,
    VarDepthExceeded,
    VarOutputTooLarge,
    VarNotFound,
    InvalidVarSyntax,
    OutOfMemory,
};

pub fn parseColor(raw: []const u8) ?ColorValue {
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

    if (lookupNamedColor(s)) |c| {
        return .{ .rgba = c };
    }
    return null;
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

fn parseRgbFunc(s: []const u8) ?Color {
    const open = std.mem.indexOfScalar(u8, s, '(') orelse return null;
    if (s[s.len - 1] != ')') return null;
    const inner = parser.trimCss(s[open + 1 .. s.len - 1]);

    var args_buf: [4][]const u8 = undefined;
    const count = splitColorArgs(inner, &args_buf) orelse return null;
    if (count != 3 and count != 4) return null;

    const r = parseRgbChannel(args_buf[0]) orelse return null;
    const g = parseRgbChannel(args_buf[1]) orelse return null;
    const b = parseRgbChannel(args_buf[2]) orelse return null;
    const a: u8 = if (count == 4) (parseAlpha(args_buf[3]) orelse return null) else 255;
    return .{ .r = r, .g = g, .b = b, .a = a };
}

fn parseHslFunc(s: []const u8) ?Color {
    const open = std.mem.indexOfScalar(u8, s, '(') orelse return null;
    if (s[s.len - 1] != ')') return null;
    const inner = parser.trimCss(s[open + 1 .. s.len - 1]);

    var args_buf: [4][]const u8 = undefined;
    const count = splitColorArgs(inner, &args_buf) orelse return null;
    if (count != 3 and count != 4) return null;

    const h_deg = parseHueDeg(args_buf[0]) orelse return null;
    const sat = parsePercent01(args_buf[1]) orelse return null;
    const lit = parsePercent01(args_buf[2]) orelse return null;
    const a: u8 = if (count == 4) (parseAlpha(args_buf[3]) orelse return null) else 255;

    const rgb = hslToRgb(h_deg, sat, lit);
    return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = a };
}

fn splitColorArgs(inner: []const u8, out: *[4][]const u8) ?usize {
    var count: usize = 0;
    if (std.mem.indexOfScalar(u8, inner, ',') != null) {
        var it = std.mem.splitScalar(u8, inner, ',');
        while (it.next()) |part| {
            if (count >= 4) return null;
            const t = parser.trimCss(part);
            if (t.len == 0) return null;
            out[count] = t;
            count += 1;
        }
        return count;
    }

    var slash_parts = std.mem.splitScalar(u8, inner, '/');
    const main = parser.trimCss(slash_parts.next() orelse return null);
    var ws_it = std.mem.tokenizeAny(u8, main, " \t\n\r\x0c");
    while (ws_it.next()) |part| {
        if (count >= 3) return null;
        out[count] = part;
        count += 1;
    }
    if (slash_parts.next()) |alpha_raw| {
        if (count >= 4) return null;
        const at = parser.trimCss(alpha_raw);
        if (at.len == 0) return null;
        out[count] = at;
        count += 1;
    }
    if (slash_parts.next() != null) return null;
    return count;
}

fn parseRgbChannel(raw: []const u8) ?u8 {
    const s = parser.trimCss(raw);
    if (s.len == 0) return null;
    if (s[s.len - 1] == '%') {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 1]) catch return null;
        return clampByte((v / 100.0) * 255.0);
    }
    const v = std.fmt.parseFloat(f32, s) catch return null;
    return clampByte(v);
}

fn parseAlpha(raw: []const u8) ?u8 {
    const s = parser.trimCss(raw);
    if (s.len == 0) return null;
    if (s[s.len - 1] == '%') {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 1]) catch return null;
        return clampByte((v / 100.0) * 255.0);
    }
    const v = std.fmt.parseFloat(f32, s) catch return null;
    return clampByte(v * 255.0);
}

fn parsePercent01(raw: []const u8) ?f32 {
    const s = parser.trimCss(raw);
    if (s.len < 2 or s[s.len - 1] != '%') return null;
    const v = std.fmt.parseFloat(f32, s[0 .. s.len - 1]) catch return null;
    return std.math.clamp(v / 100.0, 0.0, 1.0);
}

fn parseHueDeg(raw: []const u8) ?f32 {
    const s = parser.trimCss(raw);
    if (s.len == 0) return null;
    var deg: f32 = undefined;
    if (std.ascii.endsWithIgnoreCase(s, "deg")) {
        deg = std.fmt.parseFloat(f32, s[0 .. s.len - 3]) catch return null;
    } else if (std.ascii.endsWithIgnoreCase(s, "rad")) {
        const r = std.fmt.parseFloat(f32, s[0 .. s.len - 3]) catch return null;
        deg = r * (180.0 / std.math.pi);
    } else if (std.ascii.endsWithIgnoreCase(s, "turn")) {
        const t = std.fmt.parseFloat(f32, s[0 .. s.len - 4]) catch return null;
        deg = t * 360.0;
    } else if (std.ascii.endsWithIgnoreCase(s, "grad")) {
        const g = std.fmt.parseFloat(f32, s[0 .. s.len - 4]) catch return null;
        deg = g * 0.9;
    } else {
        deg = std.fmt.parseFloat(f32, s) catch return null;
    }
    deg = @mod(deg, 360.0);
    if (deg < 0.0) deg += 360.0;
    return deg;
}

fn hslToRgb(h_deg: f32, s: f32, l: f32) [3]u8 {
    const c = (1.0 - @abs(2.0 * l - 1.0)) * s;
    const h = h_deg / 60.0;
    const x = c * (1.0 - @abs(@mod(h, 2.0) - 1.0));
    const m = l - c / 2.0;

    var r1: f32 = 0.0;
    var g1: f32 = 0.0;
    var b1: f32 = 0.0;
    if (h < 1.0) {
        r1 = c;
        g1 = x;
    } else if (h < 2.0) {
        r1 = x;
        g1 = c;
    } else if (h < 3.0) {
        g1 = c;
        b1 = x;
    } else if (h < 4.0) {
        g1 = x;
        b1 = c;
    } else if (h < 5.0) {
        r1 = x;
        b1 = c;
    } else {
        r1 = c;
        b1 = x;
    }
    return .{
        clampByte((r1 + m) * 255.0),
        clampByte((g1 + m) * 255.0),
        clampByte((b1 + m) * 255.0),
    };
}

fn clampByte(v: f32) u8 {
    if (std.math.isNan(v)) return 0;
    const clamped = std.math.clamp(v, 0.0, 255.0);
    return @intFromFloat(@round(clamped));
}

pub fn parseLength(raw: []const u8) ?Length {
    const s = parser.trimCss(raw);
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

const max_calc_depth: u8 = 16;

const CalcVal = union(enum) {
    number: f32,
    length: CalcTerms,
};

const CalcParser = struct {
    input: []const u8,
    pos: usize = 0,

    fn skipWs(self: *CalcParser) bool {
        const start = self.pos;
        while (self.pos < self.input.len and parser.isWhitespace(self.input[self.pos])) : (self.pos += 1) {}
        return self.pos > start;
    }

    fn parseExpr(self: *CalcParser, depth: u8) ?CalcVal {
        if (depth >= max_calc_depth) return null;
        var acc = self.parseTerm(depth) orelse return null;

        while (true) {
            const ws_before = self.skipWs();
            if (self.pos >= self.input.len) break;
            const op = self.input[self.pos];
            if (op != '+' and op != '-') break;
            // CSS Values 4 requires whitespace on both sides of binary + and -.
            if (!ws_before) return null;
            self.pos += 1;
            const ws_after = self.skipWs();
            if (!ws_after) return null;

            const rhs = self.parseTerm(depth) orelse return null;
            acc = switch (acc) {
                .number => |ln| switch (rhs) {
                    .number => |rn| blk: {
                        const res = if (op == '+') ln + rn else ln - rn;
                        if (!std.math.isFinite(res)) return null;
                        break :blk .{ .number = res };
                    },
                    .length => return null,
                },
                .length => |ll| switch (rhs) {
                    .length => |rl| blk: {
                        const res = if (op == '+') ll.add(rl) else ll.sub(rl);
                        if (!res.isFinite()) return null;
                        break :blk .{ .length = res };
                    },
                    .number => return null,
                },
            };
        }
        return acc;
    }

    fn parseTerm(self: *CalcParser, depth: u8) ?CalcVal {
        var acc = self.parseFactor(depth) orelse return null;

        while (true) {
            const saved_pos = self.pos;
            _ = self.skipWs();
            if (self.pos >= self.input.len) {
                self.pos = saved_pos;
                break;
            }
            const op = self.input[self.pos];
            if (op != '*' and op != '/') {
                self.pos = saved_pos;
                break;
            }
            self.pos += 1;
            _ = self.skipWs();

            const rhs = self.parseFactor(depth) orelse return null;
            if (op == '*') {
                acc = switch (acc) {
                    .number => |ln| switch (rhs) {
                        .number => |rn| blk: {
                            const res = ln * rn;
                            if (!std.math.isFinite(res)) return null;
                            break :blk .{ .number = res };
                        },
                        .length => |rl| blk: {
                            const res = rl.scale(ln);
                            if (!res.isFinite()) return null;
                            break :blk .{ .length = res };
                        },
                    },
                    .length => |ll| switch (rhs) {
                        .number => |rn| blk: {
                            const res = ll.scale(rn);
                            if (!res.isFinite()) return null;
                            break :blk .{ .length = res };
                        },
                        .length => return null,
                    },
                };
            } else {
                const denom = switch (rhs) {
                    .number => |rn| rn,
                    .length => return null,
                };
                if (denom == 0.0 or !std.math.isFinite(denom)) return null;
                acc = switch (acc) {
                    .number => |ln| blk: {
                        const res = ln / denom;
                        if (!std.math.isFinite(res)) return null;
                        break :blk .{ .number = res };
                    },
                    .length => |ll| blk: {
                        const res = ll.scale(1.0 / denom);
                        if (!res.isFinite()) return null;
                        break :blk .{ .length = res };
                    },
                };
            }
        }
        return acc;
    }

    fn parseFactor(self: *CalcParser, depth: u8) ?CalcVal {
        _ = self.skipWs();
        if (self.pos >= self.input.len) return null;

        if (self.pos + 5 <= self.input.len and std.ascii.eqlIgnoreCase(self.input[self.pos .. self.pos + 5], "calc(")) {
            self.pos += 5;
            const val = self.parseExpr(depth + 1) orelse return null;
            _ = self.skipWs();
            if (self.pos >= self.input.len or self.input[self.pos] != ')') return null;
            self.pos += 1;
            return val;
        }

        if (self.input[self.pos] == '(') {
            self.pos += 1;
            const val = self.parseExpr(depth + 1) orelse return null;
            _ = self.skipWs();
            if (self.pos >= self.input.len or self.input[self.pos] != ')') return null;
            self.pos += 1;
            return val;
        }

        if ((self.input[self.pos] == '+' or self.input[self.pos] == '-') and
            self.pos + 1 < self.input.len and
            (self.input[self.pos + 1] == '(' or
                (self.pos + 6 <= self.input.len and std.ascii.eqlIgnoreCase(self.input[self.pos + 1 .. self.pos + 6], "calc("))))
        {
            const neg = (self.input[self.pos] == '-');
            self.pos += 1;
            const inner = self.parseFactor(depth + 1) orelse return null;
            if (!neg) return inner;
            return switch (inner) {
                .number => |n| .{ .number = -n },
                .length => |l| .{ .length = l.scale(-1.0) },
            };
        }

        return self.parseNumericOrDimension();
    }

    fn parseNumericOrDimension(self: *CalcParser) ?CalcVal {
        const start = self.pos;
        if (self.pos < self.input.len and (self.input[self.pos] == '+' or self.input[self.pos] == '-')) {
            self.pos += 1;
        }
        const digits_start = self.pos;
        while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
        var has_digits = self.pos > digits_start;
        if (self.pos < self.input.len and self.input[self.pos] == '.') {
            self.pos += 1;
            const frac_start = self.pos;
            while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
            if (self.pos > frac_start) has_digits = true;
        }
        if (!has_digits) return null;

        if (self.pos < self.input.len and (self.input[self.pos] == 'e' or self.input[self.pos] == 'E')) {
            var look = self.pos + 1;
            if (look < self.input.len and (self.input[look] == '+' or self.input[look] == '-')) look += 1;
            if (look < self.input.len and std.ascii.isDigit(self.input[look])) {
                self.pos = look;
                while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
            }
        }

        const num_str = self.input[start..self.pos];
        const num = std.fmt.parseFloat(f32, num_str) catch return null;
        if (!std.math.isFinite(num)) return null;

        if (self.pos < self.input.len and self.input[self.pos] == '%') {
            self.pos += 1;
            return .{ .length = .{ .percent = num } };
        }

        const unit_start = self.pos;
        while (self.pos < self.input.len and std.ascii.isAlphabetic(self.input[self.pos])) : (self.pos += 1) {}
        const unit = self.input[unit_start..self.pos];
        if (unit.len == 0) {
            return .{ .number = num };
        }
        if (std.ascii.eqlIgnoreCase(unit, "px")) return .{ .length = .{ .px = num } };
        if (std.ascii.eqlIgnoreCase(unit, "pt")) return .{ .length = .{ .px = num * (96.0 / 72.0) } };
        if (std.ascii.eqlIgnoreCase(unit, "pc")) return .{ .length = .{ .px = num * 16.0 } };
        if (std.ascii.eqlIgnoreCase(unit, "in")) return .{ .length = .{ .px = num * 96.0 } };
        if (std.ascii.eqlIgnoreCase(unit, "cm")) return .{ .length = .{ .px = num * (96.0 / 2.54) } };
        if (std.ascii.eqlIgnoreCase(unit, "mm")) return .{ .length = .{ .px = num * (96.0 / 25.4) } };
        if (std.ascii.eqlIgnoreCase(unit, "em")) return .{ .length = .{ .em = num } };
        if (std.ascii.eqlIgnoreCase(unit, "rem")) return .{ .length = .{ .rem = num } };
        if (std.ascii.eqlIgnoreCase(unit, "vw")) return .{ .length = .{ .vw = num } };
        if (std.ascii.eqlIgnoreCase(unit, "vh")) return .{ .length = .{ .vh = num } };
        return null;
    }
};

fn parseCalcLength(inner: []const u8) ?Length {
    const trimmed = parser.trimCss(inner);
    if (trimmed.len == 0) return null;

    var p = CalcParser{ .input = trimmed };
    const val = p.parseExpr(0) orelse return null;
    _ = p.skipWs();
    if (p.pos != p.input.len) return null;

    const terms = switch (val) {
        .length => |t| t,
        .number => return null,
    };
    if (!terms.isFinite()) return null;

    var nonzero_count: u8 = 0;
    var single_unit: LengthUnit = .px;
    var single_val: f32 = 0.0;

    if (terms.px != 0.0) {
        nonzero_count += 1;
        single_unit = .px;
        single_val = terms.px;
    }
    if (terms.em != 0.0) {
        nonzero_count += 1;
        single_unit = .em;
        single_val = terms.em;
    }
    if (terms.rem != 0.0) {
        nonzero_count += 1;
        single_unit = .rem;
        single_val = terms.rem;
    }
    if (terms.percent != 0.0) {
        nonzero_count += 1;
        single_unit = .percent;
        single_val = terms.percent;
    }
    if (terms.vw != 0.0) {
        nonzero_count += 1;
        single_unit = .vw;
        single_val = terms.vw;
    }
    if (terms.vh != 0.0) {
        nonzero_count += 1;
        single_unit = .vh;
        single_val = terms.vh;
    }

    if (nonzero_count == 0) {
        return .{ .value = 0.0, .unit = .px };
    }
    if (nonzero_count == 1) {
        return .{ .value = single_val, .unit = single_unit };
    }
    return .{
        .value = 0.0,
        .unit = .px,
        .is_calc = true,
        .calc_terms = terms,
    };
}

const MathType = enum {
    number,
    length,
};

const MathResult = struct {
    idx: u8,
    ty: MathType,
};

const MathParser = struct {
    input: []const u8,
    pos: usize = 0,
    expr: MathExpr = .{},

    fn allocNode(self: *MathParser, node: MathNode) ?u8 {
        if (self.expr.len >= max_math_nodes) return null;
        const idx = self.expr.len;
        self.expr.nodes[idx] = node;
        self.expr.len += 1;
        return idx;
    }

    fn skipWs(self: *MathParser) bool {
        const start = self.pos;
        while (self.pos < self.input.len and parser.isWhitespace(self.input[self.pos])) : (self.pos += 1) {}
        return self.pos > start;
    }

    fn matchPrefixIgnoreCase(self: *const MathParser, prefix: []const u8) bool {
        if (self.pos + prefix.len > self.input.len) return false;
        return std.ascii.eqlIgnoreCase(self.input[self.pos .. self.pos + prefix.len], prefix);
    }

    fn parseExpr(self: *MathParser, depth: u8) ?MathResult {
        if (depth >= max_math_depth) return null;
        var acc = self.parseTerm(depth) orelse return null;

        while (true) {
            const ws_before = self.skipWs();
            if (self.pos >= self.input.len) break;
            const op = self.input[self.pos];
            if (op != '+' and op != '-') break;
            // CSS Values 4 requires whitespace on both sides of binary + and -.
            if (!ws_before) return null;
            self.pos += 1;
            const ws_after = self.skipWs();
            if (!ws_after) return null;

            const rhs = self.parseTerm(depth) orelse return null;
            if (acc.ty != rhs.ty) return null;

            const node_idx = self.allocNode(.{
                .kind = if (op == '+') .add else .sub,
                .a = acc.idx,
                .b = rhs.idx,
            }) orelse return null;
            acc = .{ .idx = node_idx, .ty = acc.ty };
        }
        return acc;
    }

    fn parseTerm(self: *MathParser, depth: u8) ?MathResult {
        var acc = self.parseFactor(depth) orelse return null;

        while (true) {
            const saved_pos = self.pos;
            _ = self.skipWs();
            if (self.pos >= self.input.len) {
                self.pos = saved_pos;
                break;
            }
            const op = self.input[self.pos];
            if (op != '*' and op != '/') {
                self.pos = saved_pos;
                break;
            }
            self.pos += 1;
            _ = self.skipWs();

            const rhs = self.parseFactor(depth) orelse return null;
            if (op == '*') {
                if (acc.ty == .length and rhs.ty == .length) return null;
                const res_ty: MathType = if (acc.ty == .length or rhs.ty == .length) .length else .number;
                const node_idx = self.allocNode(.{
                    .kind = .mul,
                    .a = acc.idx,
                    .b = rhs.idx,
                }) orelse return null;
                acc = .{ .idx = node_idx, .ty = res_ty };
            } else {
                if (rhs.ty != .number) return null;
                // Fail closed at parse time if the scalar divisor evaluates to 0 or non-finite.
                const denom = self.expr.evalNode(rhs.idx, .{}, 0) orelse return null;
                if (denom == 0.0 or !std.math.isFinite(denom)) return null;
                const node_idx = self.allocNode(.{
                    .kind = .div,
                    .a = acc.idx,
                    .b = rhs.idx,
                }) orelse return null;
                acc = .{ .idx = node_idx, .ty = acc.ty };
            }
        }
        return acc;
    }

    fn parseFactor(self: *MathParser, depth: u8) ?MathResult {
        if (depth >= max_math_depth) return null;
        _ = self.skipWs();
        if (self.pos >= self.input.len) return null;

        if (self.matchPrefixIgnoreCase("calc(")) {
            self.pos += 5;
            const val = self.parseExpr(depth + 1) orelse return null;
            _ = self.skipWs();
            if (self.pos >= self.input.len or self.input[self.pos] != ')') return null;
            self.pos += 1;
            return val;
        }

        if (self.matchPrefixIgnoreCase("min(")) {
            self.pos += 4;
            return self.parseMinMaxArgs(.min_fn, depth + 1);
        }

        if (self.matchPrefixIgnoreCase("max(")) {
            self.pos += 4;
            return self.parseMinMaxArgs(.max_fn, depth + 1);
        }

        if (self.matchPrefixIgnoreCase("clamp(")) {
            self.pos += 6;
            return self.parseClampArgs(depth + 1);
        }

        if (self.input[self.pos] == '(') {
            self.pos += 1;
            const val = self.parseExpr(depth + 1) orelse return null;
            _ = self.skipWs();
            if (self.pos >= self.input.len or self.input[self.pos] != ')') return null;
            self.pos += 1;
            return val;
        }

        if ((self.input[self.pos] == '+' or self.input[self.pos] == '-') and
            self.pos + 1 < self.input.len and
            !std.ascii.isDigit(self.input[self.pos + 1]) and
            self.input[self.pos + 1] != '.')
        {
            const neg = (self.input[self.pos] == '-');
            self.pos += 1;
            const inner = self.parseFactor(depth + 1) orelse return null;
            if (!neg) return inner;
            const node_idx = self.allocNode(.{
                .kind = .neg,
                .a = inner.idx,
            }) orelse return null;
            return .{ .idx = node_idx, .ty = inner.ty };
        }

        return self.parseNumericOrDimension();
    }

    fn parseMinMaxArgs(self: *MathParser, kind: MathNodeKind, depth: u8) ?MathResult {
        if (depth >= max_math_depth) return null;
        _ = self.skipWs();
        if (self.pos >= self.input.len or self.input[self.pos] == ')') return null;

        const first = self.parseExpr(depth) orelse return null;
        var last_idx = first.idx;
        const expected_ty = first.ty;

        while (true) {
            _ = self.skipWs();
            if (self.pos >= self.input.len) return null;
            if (self.input[self.pos] == ')') {
                self.pos += 1;
                break;
            }
            if (self.input[self.pos] != ',') return null;
            self.pos += 1;
            const arg = self.parseExpr(depth) orelse return null;
            if (arg.ty != expected_ty) return null;
            self.expr.nodes[last_idx].next = arg.idx;
            last_idx = arg.idx;
        }

        const fn_idx = self.allocNode(.{
            .kind = kind,
            .a = first.idx,
        }) orelse return null;
        return .{ .idx = fn_idx, .ty = expected_ty };
    }

    fn parseClampArgs(self: *MathParser, depth: u8) ?MathResult {
        if (depth >= max_math_depth) return null;
        _ = self.skipWs();
        if (self.pos >= self.input.len or self.input[self.pos] == ')') return null;

        const lo = self.parseExpr(depth) orelse return null;
        _ = self.skipWs();
        if (self.pos >= self.input.len or self.input[self.pos] != ',') return null;
        self.pos += 1;

        const val = self.parseExpr(depth) orelse return null;
        if (val.ty != lo.ty) return null;
        _ = self.skipWs();
        if (self.pos >= self.input.len or self.input[self.pos] != ',') return null;
        self.pos += 1;

        const hi = self.parseExpr(depth) orelse return null;
        if (hi.ty != lo.ty) return null;
        _ = self.skipWs();
        if (self.pos >= self.input.len or self.input[self.pos] != ')') return null;
        self.pos += 1;

        const fn_idx = self.allocNode(.{
            .kind = .clamp_fn,
            .a = lo.idx,
            .b = val.idx,
            .c = hi.idx,
        }) orelse return null;
        return .{ .idx = fn_idx, .ty = lo.ty };
    }

    fn parseNumericOrDimension(self: *MathParser) ?MathResult {
        const start = self.pos;
        if (self.pos < self.input.len and (self.input[self.pos] == '+' or self.input[self.pos] == '-')) {
            self.pos += 1;
        }
        const digits_start = self.pos;
        while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
        var has_digits = self.pos > digits_start;
        if (self.pos < self.input.len and self.input[self.pos] == '.') {
            self.pos += 1;
            const frac_start = self.pos;
            while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
            if (self.pos > frac_start) has_digits = true;
        }
        if (!has_digits) return null;

        if (self.pos < self.input.len and (self.input[self.pos] == 'e' or self.input[self.pos] == 'E')) {
            var look = self.pos + 1;
            if (look < self.input.len and (self.input[look] == '+' or self.input[look] == '-')) look += 1;
            if (look < self.input.len and std.ascii.isDigit(self.input[look])) {
                self.pos = look;
                while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
            }
        }

        const num_str = self.input[start..self.pos];
        const num = std.fmt.parseFloat(f32, num_str) catch return null;
        if (!std.math.isFinite(num)) return null;

        if (self.pos < self.input.len and self.input[self.pos] == '%') {
            self.pos += 1;
            const idx = self.allocNode(.{ .kind = .length, .unit = .percent, .value = num }) orelse return null;
            return .{ .idx = idx, .ty = .length };
        }

        const unit_start = self.pos;
        while (self.pos < self.input.len and std.ascii.isAlphabetic(self.input[self.pos])) : (self.pos += 1) {}
        const unit = self.input[unit_start..self.pos];
        if (unit.len == 0) {
            const idx = self.allocNode(.{ .kind = .number, .value = num }) orelse return null;
            return .{ .idx = idx, .ty = .number };
        }

        const resolved: struct { v: f32, u: LengthUnit } = if (std.ascii.eqlIgnoreCase(unit, "px"))
            .{ .v = num, .u = .px }
        else if (std.ascii.eqlIgnoreCase(unit, "pt"))
            .{ .v = num, .u = .pt }
        else if (std.ascii.eqlIgnoreCase(unit, "pc"))
            .{ .v = num * 16.0, .u = .px }
        else if (std.ascii.eqlIgnoreCase(unit, "in"))
            .{ .v = num * 96.0, .u = .px }
        else if (std.ascii.eqlIgnoreCase(unit, "cm"))
            .{ .v = num * (96.0 / 2.54), .u = .px }
        else if (std.ascii.eqlIgnoreCase(unit, "mm"))
            .{ .v = num * (96.0 / 25.4), .u = .px }
        else if (std.ascii.eqlIgnoreCase(unit, "em"))
            .{ .v = num, .u = .em }
        else if (std.ascii.eqlIgnoreCase(unit, "rem"))
            .{ .v = num, .u = .rem }
        else if (std.ascii.eqlIgnoreCase(unit, "vw"))
            .{ .v = num, .u = .vw }
        else if (std.ascii.eqlIgnoreCase(unit, "vh"))
            .{ .v = num, .u = .vh }
        else
            return null;

        if (!std.math.isFinite(resolved.v)) return null;
        const idx = self.allocNode(.{ .kind = .length, .unit = resolved.u, .value = resolved.v }) orelse return null;
        return .{ .idx = idx, .ty = .length };
    }
};

fn parseMathLength(raw: []const u8) ?Length {
    const trimmed = parser.trimCss(raw);
    if (trimmed.len == 0) return null;

    var p = MathParser{ .input = trimmed };
    const root = p.parseFactor(0) orelse return null;
    _ = p.skipWs();
    if (p.pos != p.input.len) return null;
    if (root.ty != .length) return null;

    p.expr.root = root.idx;
    // Smoke-check evaluation with a default finite context to reject overflow/NaN expressions.
    _ = p.expr.evalPx(.{}) orelse return null;
    return .{
        .value = 0.0,
        .unit = .px,
        .is_calc = true,
        .has_math_expr = true,
        .math_expr = p.expr,
    };
}

pub fn resolveVars(
    allocator: std.mem.Allocator,
    raw: []const u8,
    custom_props: *const std.StringHashMap([]const u8),
    limits: parser.Limits,
) VarError![]u8 {
    var visited: [32][]const u8 = undefined;
    var hit_root_cycle = false;
    return resolveVarsInner(allocator, raw, custom_props, &visited, 0, 0, false, &hit_root_cycle, limits);
}

pub fn resolveCustomProp(
    allocator: std.mem.Allocator,
    prop_name: []const u8,
    raw: []const u8,
    custom_props: *const std.StringHashMap([]const u8),
    limits: parser.Limits,
) VarError![]u8 {
    var visited: [32][]const u8 = undefined;
    visited[0] = prop_name;
    var hit_root_cycle = false;
    return resolveVarsInner(allocator, raw, custom_props, &visited, 1, 0, true, &hit_root_cycle, limits);
}

fn isValidCustomPropName(name: []const u8) bool {
    if (!std.mem.startsWith(u8, name, "--") or name.len <= 2) return false;
    for (name[2..]) |c| {
        if (parser.isWhitespace(c)) return false;
        if (c == '(' or c == ')' or c == ',' or c == ';' or c == ':' or c == '"' or c == '\'' or c == '{' or c == '}') {
            return false;
        }
        if (c < 0x20 or c == 0x7f) return false;
    }
    return true;
}

fn resolveVarsInner(
    allocator: std.mem.Allocator,
    raw: []const u8,
    custom_props: *const std.StringHashMap([]const u8),
    visited: *[32][]const u8,
    visited_len: usize,
    depth: u8,
    strict_cycle: bool,
    hit_root_cycle: *bool,
    limits: parser.Limits,
) VarError![]u8 {
    if (depth > limits.max_var_depth or visited_len >= visited.len) return error.VarDepthExceeded;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < raw.len) {
        if (i + 4 <= raw.len and std.ascii.eqlIgnoreCase(raw[i .. i + 4], "var(") and
            (i == 0 or !isIdentLike(raw[i - 1])))
        {
            const close = findMatchingParen(raw, i + 3) orelse return error.InvalidVarSyntax;
            const inner = parser.trimCss(raw[i + 4 .. close]);
            i = close + 1;

            const comma = findTopLevelComma(inner);
            const var_name = parser.trimCss(if (comma) |ci| inner[0..ci] else inner);
            const fallback: ?[]const u8 = if (comma) |ci| parser.trimCss(inner[ci + 1 ..]) else null;

            if (!isValidCustomPropName(var_name)) {
                return error.InvalidVarSyntax;
            }

            var is_cycle = false;
            for (visited[0..visited_len]) |v| {
                if (std.mem.eql(u8, v, var_name)) {
                    is_cycle = true;
                    break;
                }
            }

            if (is_cycle) {
                if (strict_cycle and visited_len > 0 and std.mem.eql(u8, visited[0], var_name)) {
                    hit_root_cycle.* = true;
                    return error.VarCycle;
                }
                if (!strict_cycle) {
                    if (fallback) |fb| {
                        const resolved_fb = try resolveVarsInner(allocator, fb, custom_props, visited, visited_len, depth + 1, strict_cycle, hit_root_cycle, limits);
                        defer allocator.free(resolved_fb);
                        if (out.items.len + resolved_fb.len > limits.max_var_bytes) return error.VarOutputTooLarge;
                        try out.appendSlice(allocator, resolved_fb);
                        continue;
                    }
                }
                return error.VarCycle;
            }

            if (custom_props.get(var_name)) |val| {
                visited[visited_len] = var_name;
                const resolved_val = resolveVarsInner(allocator, val, custom_props, visited, visited_len + 1, depth + 1, strict_cycle, hit_root_cycle, limits) catch |err| {
                    if (err == error.VarCycle and hit_root_cycle.*) return error.VarCycle;
                    if (err == error.VarNotFound or err == error.VarCycle) {
                        if (fallback) |fb| {
                            const rfb = try resolveVarsInner(allocator, fb, custom_props, visited, visited_len, depth + 1, strict_cycle, hit_root_cycle, limits);
                            defer allocator.free(rfb);
                            if (out.items.len + rfb.len > limits.max_var_bytes) return error.VarOutputTooLarge;
                            try out.appendSlice(allocator, rfb);
                            continue;
                        }
                    }
                    return err;
                };
                defer allocator.free(resolved_val);
                if (out.items.len + resolved_val.len > limits.max_var_bytes) return error.VarOutputTooLarge;
                try out.appendSlice(allocator, resolved_val);
            } else if (fallback) |fb| {
                const resolved_fb = try resolveVarsInner(allocator, fb, custom_props, visited, visited_len, depth + 1, strict_cycle, hit_root_cycle, limits);
                defer allocator.free(resolved_fb);
                if (out.items.len + resolved_fb.len > limits.max_var_bytes) return error.VarOutputTooLarge;
                try out.appendSlice(allocator, resolved_fb);
            } else {
                return error.VarNotFound;
            }
        } else {
            if (out.items.len + 1 > limits.max_var_bytes) return error.VarOutputTooLarge;
            try out.append(allocator, raw[i]);
            i += 1;
        }
    }

    return out.toOwnedSlice(allocator);
}

fn isIdentLike(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '-' or c == '_';
}

fn findMatchingParen(s: []const u8, open_idx: usize) ?usize {
    var depth: usize = 0;
    var quote: u8 = 0;
    var i = open_idx;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (quote != 0) {
            if (c == '\\' and i + 1 < s.len) {
                i += 1;
            } else if (c == quote) {
                quote = 0;
            }
            continue;
        }
        if (c == '"' or c == '\'') {
            quote = c;
            continue;
        }
        if (c == '(') {
            depth += 1;
        } else if (c == ')') {
            depth -= 1;
            if (depth == 0) return i;
        }
    }
    return null;
}

fn findTopLevelComma(s: []const u8) ?usize {
    var depth: usize = 0;
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (quote != 0) {
            if (c == '\\' and i + 1 < s.len) {
                i += 1;
            } else if (c == quote) {
                quote = 0;
            }
            continue;
        }
        if (c == '"' or c == '\'') {
            quote = c;
            continue;
        }
        if (c == '(') {
            depth += 1;
        } else if (c == ')' and depth > 0) {
            depth -= 1;
        } else if (c == ',' and depth == 0) {
            return i;
        }
    }
    return null;
}

pub fn expandShorthand(
    allocator: std.mem.Allocator,
    property: []const u8,
    value: []const u8,
) !?[]PropertyDecl {
    if (std.ascii.eqlIgnoreCase(property, "margin")) {
        return try expandBox4(allocator, value, "margin-top", "margin-right", "margin-bottom", "margin-left");
    }
    if (std.ascii.eqlIgnoreCase(property, "padding")) {
        return try expandBox4(allocator, value, "padding-top", "padding-right", "padding-bottom", "padding-left");
    }
    if (std.ascii.eqlIgnoreCase(property, "inset")) {
        return try expandBox4(allocator, value, "top", "right", "bottom", "left");
    }
    if (std.ascii.eqlIgnoreCase(property, "border-radius")) {
        return try expandBorderRadius(allocator, value);
    }
    if (std.ascii.eqlIgnoreCase(property, "gap")) {
        return try expandGap(allocator, value);
    }
    if (std.ascii.eqlIgnoreCase(property, "border")) {
        return try expandBorder(allocator, value);
    }
    if (std.ascii.eqlIgnoreCase(property, "background")) {
        return try expandBackground(allocator, value);
    }
    if (std.ascii.eqlIgnoreCase(property, "flex")) {
        return try expandFlex(allocator, value);
    }
    if (std.ascii.eqlIgnoreCase(property, "font")) {
        return try expandFont(allocator, value);
    }
    return null;
}

fn splitValueTokens(allocator: std.mem.Allocator, raw: []const u8) ![][]const u8 {
    var tokens: std.ArrayList([]const u8) = .empty;
    errdefer tokens.deinit(allocator);

    var i: usize = 0;
    while (i < raw.len) {
        while (i < raw.len and parser.isWhitespace(raw[i])) : (i += 1) {}
        if (i >= raw.len) break;
        const start = i;
        var paren_depth: usize = 0;
        var quote: u8 = 0;
        while (i < raw.len) {
            const c = raw[i];
            if (quote != 0) {
                if (c == '\\' and i + 1 < raw.len) {
                    i += 2;
                    continue;
                }
                if (c == quote) quote = 0;
                i += 1;
                continue;
            }
            if (c == '"' or c == '\'') {
                quote = c;
                i += 1;
                continue;
            }
            if (c == '(') {
                paren_depth += 1;
                i += 1;
                continue;
            }
            if (c == ')' and paren_depth > 0) {
                paren_depth -= 1;
                i += 1;
                continue;
            }
            if (parser.isWhitespace(c) and paren_depth == 0) break;
            i += 1;
        }
        if (i > start) try tokens.append(allocator, raw[start..i]);
    }
    return tokens.toOwnedSlice(allocator);
}

fn expandBox4(
    allocator: std.mem.Allocator,
    value: []const u8,
    p0: []const u8,
    p1: []const u8,
    p2: []const u8,
    p3: []const u8,
) !?[]PropertyDecl {
    const toks = try splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0 or toks.len > 4) return null;

    const v0 = toks[0];
    const v1 = if (toks.len >= 2) toks[1] else v0;
    const v2 = if (toks.len >= 3) toks[2] else v0;
    const v3 = if (toks.len == 4) toks[3] else v1;

    const out = try allocator.alloc(PropertyDecl, 4);
    out[0] = .{ .property = p0, .value = v0 };
    out[1] = .{ .property = p1, .value = v1 };
    out[2] = .{ .property = p2, .value = v2 };
    out[3] = .{ .property = p3, .value = v3 };
    return out;
}

fn expandBorderRadius(allocator: std.mem.Allocator, value: []const u8) !?[]PropertyDecl {
    // Support CSS `border-radius: h1 h2 ... / v1 v2 ...` by expanding the horizontal radii
    // while rejecting malformed multi-slash values.
    var horiz = parser.trimCss(value);
    if (std.mem.indexOfScalar(u8, horiz, '/')) |slash| {
        const after = parser.trimCss(horiz[slash + 1 ..]);
        if (after.len == 0 or std.mem.indexOfScalar(u8, after, '/') != null) return null;
        horiz = parser.trimCss(horiz[0..slash]);
    }
    return try expandBox4(
        allocator,
        horiz,
        "border-top-left-radius",
        "border-top-right-radius",
        "border-bottom-right-radius",
        "border-bottom-left-radius",
    );
}

fn expandGap(allocator: std.mem.Allocator, value: []const u8) !?[]PropertyDecl {
    const toks = try splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0 or toks.len > 2) return null;

    const out = try allocator.alloc(PropertyDecl, 2);
    out[0] = .{ .property = "row-gap", .value = toks[0] };
    out[1] = .{ .property = "column-gap", .value = if (toks.len == 2) toks[1] else toks[0] };
    return out;
}

fn expandBorder(allocator: std.mem.Allocator, value: []const u8) !?[]PropertyDecl {
    const toks = try splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0) return null;

    var width: []const u8 = "medium";
    var style: []const u8 = "none";
    var color: []const u8 = "currentColor";

    if (toks.len == 1 and std.ascii.eqlIgnoreCase(toks[0], "none")) {
        width = "0";
        style = "none";
    } else {
        for (toks) |t| {
            if (isBorderStyle(t)) {
                style = t;
            } else if (parseLength(t) != null or isBorderWidthKeyword(t)) {
                width = t;
            } else if (parseColor(t) != null or std.ascii.startsWithIgnoreCase(t, "var(")) {
                color = t;
            }
        }
    }

    const out = try allocator.alloc(PropertyDecl, 3);
    out[0] = .{ .property = "border-width", .value = width };
    out[1] = .{ .property = "border-style", .value = style };
    out[2] = .{ .property = "border-color", .value = color };
    return out;
}

fn isBorderStyle(s: []const u8) bool {
    const styles = [_][]const u8{
        "none", "hidden", "dotted", "dashed", "solid", "double", "groove", "ridge", "inset", "outset",
    };
    for (styles) |st| {
        if (std.ascii.eqlIgnoreCase(s, st)) return true;
    }
    return false;
}

fn isBorderWidthKeyword(s: []const u8) bool {
    return std.ascii.eqlIgnoreCase(s, "thin") or
        std.ascii.eqlIgnoreCase(s, "medium") or
        std.ascii.eqlIgnoreCase(s, "thick");
}

fn expandBackground(allocator: std.mem.Allocator, value: []const u8) !?[]PropertyDecl {
    const toks = try splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0) return null;

    var color: []const u8 = "transparent";
    var image: []const u8 = "none";

    for (toks) |t| {
        if (std.ascii.startsWithIgnoreCase(t, "url(") or
            std.ascii.startsWithIgnoreCase(t, "linear-gradient(") or
            std.ascii.startsWithIgnoreCase(t, "radial-gradient("))
        {
            image = t;
        } else if (std.ascii.eqlIgnoreCase(t, "none")) {
            image = "none";
        } else if (parseColor(t) != null or std.ascii.startsWithIgnoreCase(t, "var(")) {
            color = t;
        }
    }

    const out = try allocator.alloc(PropertyDecl, 2);
    out[0] = .{ .property = "background-color", .value = color };
    out[1] = .{ .property = "background-image", .value = image };
    return out;
}

fn expandFlex(allocator: std.mem.Allocator, value: []const u8) !?[]PropertyDecl {
    const toks = try splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0 or toks.len > 3) return null;

    var grow: []const u8 = "0";
    var shrink: []const u8 = "1";
    var basis: []const u8 = "auto";

    if (toks.len == 1) {
        if (std.ascii.eqlIgnoreCase(toks[0], "none")) {
            grow = "0";
            shrink = "0";
            basis = "auto";
        } else if (std.ascii.eqlIgnoreCase(toks[0], "initial")) {
            grow = "0";
            shrink = "1";
            basis = "auto";
        } else if (std.ascii.eqlIgnoreCase(toks[0], "auto")) {
            grow = "1";
            shrink = "1";
            basis = "auto";
        } else if (isPlainNumber(toks[0])) {
            grow = toks[0];
            shrink = "1";
            basis = "0%";
        } else {
            grow = "1";
            shrink = "1";
            basis = toks[0];
        }
    } else if (toks.len == 2) {
        if (isPlainNumber(toks[0])) {
            grow = toks[0];
            if (isPlainNumber(toks[1])) {
                shrink = toks[1];
                basis = "0%";
            } else {
                shrink = "1";
                basis = toks[1];
            }
        } else {
            return null;
        }
    } else {
        grow = toks[0];
        shrink = toks[1];
        basis = toks[2];
    }

    const out = try allocator.alloc(PropertyDecl, 3);
    out[0] = .{ .property = "flex-grow", .value = grow };
    out[1] = .{ .property = "flex-shrink", .value = shrink };
    out[2] = .{ .property = "flex-basis", .value = basis };
    return out;
}

fn isPlainNumber(s: []const u8) bool {
    _ = std.fmt.parseFloat(f32, s) catch return false;
    return true;
}

fn expandFont(allocator: std.mem.Allocator, value: []const u8) !?[]PropertyDecl {
    const trimmed = parser.trimCss(value);
    if (trimmed.len == 0) return null;

    var font_style: []const u8 = "normal";
    var font_weight: []const u8 = "normal";
    var font_size: []const u8 = "16px";
    var line_height: []const u8 = "normal";
    var font_family: []const u8 = "sans-serif";

    const toks = try splitValueTokens(allocator, trimmed);
    defer allocator.free(toks);
    if (toks.len == 0) return null;

    var size_idx: ?usize = null;
    for (toks, 0..) |t, idx| {
        if (std.mem.indexOfScalar(u8, t, '/')) |slash| {
            const left = t[0..slash];
            const right = t[slash + 1 ..];
            if (parseLength(left) != null) {
                font_size = left;
                if (right.len > 0) line_height = right;
                size_idx = idx;
                break;
            }
        }
        if (parseLength(t) != null) {
            font_size = t;
            size_idx = idx;
            break;
        }
        if (std.ascii.eqlIgnoreCase(t, "italic") or std.ascii.eqlIgnoreCase(t, "oblique")) {
            font_style = t;
        } else if (std.ascii.eqlIgnoreCase(t, "bold") or std.ascii.eqlIgnoreCase(t, "bolder") or
            std.ascii.eqlIgnoreCase(t, "lighter") or isFontWeightNumber(t))
        {
            font_weight = t;
        }
    }

    if (size_idx) |si| {
        var fam_idx = si + 1;
        if (fam_idx < toks.len and std.mem.eql(u8, toks[fam_idx], "/")) {
            if (fam_idx + 1 < toks.len) {
                line_height = toks[fam_idx + 1];
                fam_idx += 2;
            } else {
                fam_idx += 1;
            }
        }
        if (fam_idx < toks.len) {
            const first_fam = toks[fam_idx];
            if (std.mem.indexOf(u8, trimmed, first_fam)) |pos| {
                font_family = parser.trimCss(trimmed[pos..]);
            }
        }
    }

    const out = try allocator.alloc(PropertyDecl, 5);
    out[0] = .{ .property = "font-style", .value = font_style };
    out[1] = .{ .property = "font-weight", .value = font_weight };
    out[2] = .{ .property = "font-size", .value = font_size };
    out[3] = .{ .property = "line-height", .value = line_height };
    out[4] = .{ .property = "font-family", .value = font_family };
    return out;
}

fn isFontWeightNumber(s: []const u8) bool {
    const n = std.fmt.parseInt(u16, s, 10) catch return false;
    return n >= 100 and n <= 900 and n % 100 == 0;
}

const NamedColor = struct { name: []const u8, color: Color };

const named_colors = [_]NamedColor{
    .{ .name = "aliceblue", .color = .{ .r = 240, .g = 248, .b = 255 } },
    .{ .name = "antiquewhite", .color = .{ .r = 250, .g = 235, .b = 215 } },
    .{ .name = "aqua", .color = .{ .r = 0, .g = 255, .b = 255 } },
    .{ .name = "aquamarine", .color = .{ .r = 127, .g = 255, .b = 212 } },
    .{ .name = "azure", .color = .{ .r = 240, .g = 255, .b = 255 } },
    .{ .name = "beige", .color = .{ .r = 245, .g = 245, .b = 220 } },
    .{ .name = "bisque", .color = .{ .r = 255, .g = 228, .b = 196 } },
    .{ .name = "black", .color = .{ .r = 0, .g = 0, .b = 0 } },
    .{ .name = "blanchedalmond", .color = .{ .r = 255, .g = 235, .b = 205 } },
    .{ .name = "blue", .color = .{ .r = 0, .g = 0, .b = 255 } },
    .{ .name = "blueviolet", .color = .{ .r = 138, .g = 43, .b = 226 } },
    .{ .name = "brown", .color = .{ .r = 165, .g = 42, .b = 42 } },
    .{ .name = "burlywood", .color = .{ .r = 222, .g = 184, .b = 135 } },
    .{ .name = "cadetblue", .color = .{ .r = 95, .g = 158, .b = 160 } },
    .{ .name = "chartreuse", .color = .{ .r = 127, .g = 255, .b = 0 } },
    .{ .name = "chocolate", .color = .{ .r = 210, .g = 105, .b = 30 } },
    .{ .name = "coral", .color = .{ .r = 255, .g = 127, .b = 80 } },
    .{ .name = "cornflowerblue", .color = .{ .r = 100, .g = 149, .b = 237 } },
    .{ .name = "cornsilk", .color = .{ .r = 255, .g = 248, .b = 220 } },
    .{ .name = "crimson", .color = .{ .r = 220, .g = 20, .b = 60 } },
    .{ .name = "cyan", .color = .{ .r = 0, .g = 255, .b = 255 } },
    .{ .name = "darkblue", .color = .{ .r = 0, .g = 0, .b = 139 } },
    .{ .name = "darkcyan", .color = .{ .r = 0, .g = 139, .b = 139 } },
    .{ .name = "darkgoldenrod", .color = .{ .r = 184, .g = 134, .b = 11 } },
    .{ .name = "darkgray", .color = .{ .r = 169, .g = 169, .b = 169 } },
    .{ .name = "darkgreen", .color = .{ .r = 0, .g = 100, .b = 0 } },
    .{ .name = "darkgrey", .color = .{ .r = 169, .g = 169, .b = 169 } },
    .{ .name = "darkkhaki", .color = .{ .r = 189, .g = 183, .b = 107 } },
    .{ .name = "darkmagenta", .color = .{ .r = 139, .g = 0, .b = 139 } },
    .{ .name = "darkolivegreen", .color = .{ .r = 85, .g = 107, .b = 47 } },
    .{ .name = "darkorange", .color = .{ .r = 255, .g = 140, .b = 0 } },
    .{ .name = "darkorchid", .color = .{ .r = 153, .g = 50, .b = 204 } },
    .{ .name = "darkred", .color = .{ .r = 139, .g = 0, .b = 0 } },
    .{ .name = "darksalmon", .color = .{ .r = 233, .g = 150, .b = 122 } },
    .{ .name = "darkseagreen", .color = .{ .r = 143, .g = 188, .b = 143 } },
    .{ .name = "darkslateblue", .color = .{ .r = 72, .g = 61, .b = 139 } },
    .{ .name = "darkslategray", .color = .{ .r = 47, .g = 79, .b = 79 } },
    .{ .name = "darkslategrey", .color = .{ .r = 47, .g = 79, .b = 79 } },
    .{ .name = "darkturquoise", .color = .{ .r = 0, .g = 206, .b = 209 } },
    .{ .name = "darkviolet", .color = .{ .r = 148, .g = 0, .b = 211 } },
    .{ .name = "deeppink", .color = .{ .r = 255, .g = 20, .b = 147 } },
    .{ .name = "deepskyblue", .color = .{ .r = 0, .g = 191, .b = 255 } },
    .{ .name = "dimgray", .color = .{ .r = 105, .g = 105, .b = 105 } },
    .{ .name = "dimgrey", .color = .{ .r = 105, .g = 105, .b = 105 } },
    .{ .name = "dodgerblue", .color = .{ .r = 30, .g = 144, .b = 255 } },
    .{ .name = "firebrick", .color = .{ .r = 178, .g = 34, .b = 34 } },
    .{ .name = "floralwhite", .color = .{ .r = 255, .g = 250, .b = 240 } },
    .{ .name = "forestgreen", .color = .{ .r = 34, .g = 139, .b = 34 } },
    .{ .name = "fuchsia", .color = .{ .r = 255, .g = 0, .b = 255 } },
    .{ .name = "gainsboro", .color = .{ .r = 220, .g = 220, .b = 220 } },
    .{ .name = "ghostwhite", .color = .{ .r = 248, .g = 248, .b = 255 } },
    .{ .name = "gold", .color = .{ .r = 255, .g = 215, .b = 0 } },
    .{ .name = "goldenrod", .color = .{ .r = 218, .g = 165, .b = 32 } },
    .{ .name = "gray", .color = .{ .r = 128, .g = 128, .b = 128 } },
    .{ .name = "green", .color = .{ .r = 0, .g = 128, .b = 0 } },
    .{ .name = "greenyellow", .color = .{ .r = 173, .g = 255, .b = 47 } },
    .{ .name = "grey", .color = .{ .r = 128, .g = 128, .b = 128 } },
    .{ .name = "honeydew", .color = .{ .r = 240, .g = 255, .b = 240 } },
    .{ .name = "hotpink", .color = .{ .r = 255, .g = 105, .b = 180 } },
    .{ .name = "indianred", .color = .{ .r = 205, .g = 92, .b = 92 } },
    .{ .name = "indigo", .color = .{ .r = 75, .g = 0, .b = 130 } },
    .{ .name = "ivory", .color = .{ .r = 255, .g = 255, .b = 240 } },
    .{ .name = "khaki", .color = .{ .r = 240, .g = 230, .b = 140 } },
    .{ .name = "lavender", .color = .{ .r = 230, .g = 230, .b = 250 } },
    .{ .name = "lavenderblush", .color = .{ .r = 255, .g = 240, .b = 245 } },
    .{ .name = "lawngreen", .color = .{ .r = 124, .g = 252, .b = 0 } },
    .{ .name = "lemonchiffon", .color = .{ .r = 255, .g = 250, .b = 205 } },
    .{ .name = "lightblue", .color = .{ .r = 173, .g = 216, .b = 230 } },
    .{ .name = "lightcoral", .color = .{ .r = 240, .g = 128, .b = 128 } },
    .{ .name = "lightcyan", .color = .{ .r = 224, .g = 255, .b = 255 } },
    .{ .name = "lightgoldenrodyellow", .color = .{ .r = 250, .g = 250, .b = 210 } },
    .{ .name = "lightgray", .color = .{ .r = 211, .g = 211, .b = 211 } },
    .{ .name = "lightgreen", .color = .{ .r = 144, .g = 238, .b = 144 } },
    .{ .name = "lightgrey", .color = .{ .r = 211, .g = 211, .b = 211 } },
    .{ .name = "lightpink", .color = .{ .r = 255, .g = 182, .b = 193 } },
    .{ .name = "lightsalmon", .color = .{ .r = 255, .g = 160, .b = 122 } },
    .{ .name = "lightseagreen", .color = .{ .r = 32, .g = 178, .b = 170 } },
    .{ .name = "lightskyblue", .color = .{ .r = 135, .g = 206, .b = 250 } },
    .{ .name = "lightslategray", .color = .{ .r = 119, .g = 136, .b = 153 } },
    .{ .name = "lightslategrey", .color = .{ .r = 119, .g = 136, .b = 153 } },
    .{ .name = "lightsteelblue", .color = .{ .r = 176, .g = 196, .b = 222 } },
    .{ .name = "lightyellow", .color = .{ .r = 255, .g = 255, .b = 224 } },
    .{ .name = "lime", .color = .{ .r = 0, .g = 255, .b = 0 } },
    .{ .name = "limegreen", .color = .{ .r = 50, .g = 205, .b = 50 } },
    .{ .name = "linen", .color = .{ .r = 250, .g = 240, .b = 230 } },
    .{ .name = "magenta", .color = .{ .r = 255, .g = 0, .b = 255 } },
    .{ .name = "maroon", .color = .{ .r = 128, .g = 0, .b = 0 } },
    .{ .name = "mediumaquamarine", .color = .{ .r = 102, .g = 205, .b = 170 } },
    .{ .name = "mediumblue", .color = .{ .r = 0, .g = 0, .b = 205 } },
    .{ .name = "mediumorchid", .color = .{ .r = 186, .g = 85, .b = 211 } },
    .{ .name = "mediumpurple", .color = .{ .r = 147, .g = 112, .b = 219 } },
    .{ .name = "mediumseagreen", .color = .{ .r = 60, .g = 179, .b = 113 } },
    .{ .name = "mediumslateblue", .color = .{ .r = 123, .g = 104, .b = 238 } },
    .{ .name = "mediumspringgreen", .color = .{ .r = 0, .g = 250, .b = 154 } },
    .{ .name = "mediumturquoise", .color = .{ .r = 72, .g = 209, .b = 204 } },
    .{ .name = "mediumvioletred", .color = .{ .r = 199, .g = 21, .b = 133 } },
    .{ .name = "midnightblue", .color = .{ .r = 25, .g = 25, .b = 112 } },
    .{ .name = "mintcream", .color = .{ .r = 245, .g = 255, .b = 250 } },
    .{ .name = "mistyrose", .color = .{ .r = 255, .g = 228, .b = 225 } },
    .{ .name = "moccasin", .color = .{ .r = 255, .g = 228, .b = 181 } },
    .{ .name = "navajowhite", .color = .{ .r = 255, .g = 222, .b = 173 } },
    .{ .name = "navy", .color = .{ .r = 0, .g = 0, .b = 128 } },
    .{ .name = "oldlace", .color = .{ .r = 253, .g = 245, .b = 230 } },
    .{ .name = "olive", .color = .{ .r = 128, .g = 128, .b = 0 } },
    .{ .name = "olivedrab", .color = .{ .r = 107, .g = 142, .b = 35 } },
    .{ .name = "orange", .color = .{ .r = 255, .g = 165, .b = 0 } },
    .{ .name = "orangered", .color = .{ .r = 255, .g = 69, .b = 0 } },
    .{ .name = "orchid", .color = .{ .r = 218, .g = 112, .b = 214 } },
    .{ .name = "palegoldenrod", .color = .{ .r = 238, .g = 232, .b = 170 } },
    .{ .name = "palegreen", .color = .{ .r = 152, .g = 251, .b = 152 } },
    .{ .name = "paleturquoise", .color = .{ .r = 175, .g = 238, .b = 238 } },
    .{ .name = "palevioletred", .color = .{ .r = 219, .g = 112, .b = 147 } },
    .{ .name = "papayawhip", .color = .{ .r = 255, .g = 239, .b = 213 } },
    .{ .name = "peachpuff", .color = .{ .r = 255, .g = 218, .b = 185 } },
    .{ .name = "peru", .color = .{ .r = 205, .g = 133, .b = 63 } },
    .{ .name = "pink", .color = .{ .r = 255, .g = 192, .b = 203 } },
    .{ .name = "plum", .color = .{ .r = 221, .g = 160, .b = 221 } },
    .{ .name = "powderblue", .color = .{ .r = 176, .g = 224, .b = 230 } },
    .{ .name = "purple", .color = .{ .r = 128, .g = 0, .b = 128 } },
    .{ .name = "rebeccapurple", .color = .{ .r = 102, .g = 51, .b = 153 } },
    .{ .name = "red", .color = .{ .r = 255, .g = 0, .b = 0 } },
    .{ .name = "rosybrown", .color = .{ .r = 188, .g = 143, .b = 143 } },
    .{ .name = "royalblue", .color = .{ .r = 65, .g = 105, .b = 225 } },
    .{ .name = "saddlebrown", .color = .{ .r = 139, .g = 69, .b = 19 } },
    .{ .name = "salmon", .color = .{ .r = 250, .g = 128, .b = 114 } },
    .{ .name = "sandybrown", .color = .{ .r = 244, .g = 164, .b = 96 } },
    .{ .name = "seagreen", .color = .{ .r = 46, .g = 139, .b = 87 } },
    .{ .name = "seashell", .color = .{ .r = 255, .g = 245, .b = 238 } },
    .{ .name = "sienna", .color = .{ .r = 160, .g = 82, .b = 45 } },
    .{ .name = "silver", .color = .{ .r = 192, .g = 192, .b = 192 } },
    .{ .name = "skyblue", .color = .{ .r = 135, .g = 206, .b = 235 } },
    .{ .name = "slateblue", .color = .{ .r = 106, .g = 90, .b = 205 } },
    .{ .name = "slategray", .color = .{ .r = 112, .g = 128, .b = 144 } },
    .{ .name = "slategrey", .color = .{ .r = 112, .g = 128, .b = 144 } },
    .{ .name = "snow", .color = .{ .r = 255, .g = 250, .b = 250 } },
    .{ .name = "springgreen", .color = .{ .r = 0, .g = 255, .b = 127 } },
    .{ .name = "steelblue", .color = .{ .r = 70, .g = 130, .b = 180 } },
    .{ .name = "tan", .color = .{ .r = 210, .g = 180, .b = 140 } },
    .{ .name = "teal", .color = .{ .r = 0, .g = 128, .b = 128 } },
    .{ .name = "thistle", .color = .{ .r = 216, .g = 191, .b = 216 } },
    .{ .name = "tomato", .color = .{ .r = 255, .g = 99, .b = 71 } },
    .{ .name = "turquoise", .color = .{ .r = 64, .g = 224, .b = 208 } },
    .{ .name = "violet", .color = .{ .r = 238, .g = 130, .b = 238 } },
    .{ .name = "wheat", .color = .{ .r = 245, .g = 222, .b = 179 } },
    .{ .name = "white", .color = .{ .r = 255, .g = 255, .b = 255 } },
    .{ .name = "whitesmoke", .color = .{ .r = 245, .g = 245, .b = 245 } },
    .{ .name = "yellow", .color = .{ .r = 255, .g = 255, .b = 0 } },
    .{ .name = "yellowgreen", .color = .{ .r = 154, .g = 205, .b = 50 } },
};

pub fn lookupNamedColor(name: []const u8) ?Color {
    for (named_colors) |entry| {
        if (std.ascii.eqlIgnoreCase(name, entry.name)) return entry.color;
    }
    return null;
}
