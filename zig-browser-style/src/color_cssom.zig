//! Typed CSS Color specified/computed serialization, independent of the bounded painter.
const std = @import("std");
const num = @import("rgb.zig").number;
const named = @import("named_colors.zig");
const platform = @import("system_color.zig");
const Absolute = @import("absolute_color.zig");
const Variables = @import("variables.zig");
const Scheme = @import("color_scheme.zig").Scheme;
const ws = " \r\n\t\x0c";
const Fault = error{ Invalid, Unsupported };

pub const Context = struct {
    current: ?[]const u8 = null,
    font_px: ?f64 = null,
    container_width_px: ?f64 = null,
    variables: []const Variables.Property = &.{},
    scheme: ?Scheme = null,
};
pub const Serial = struct {
    bytes: [256]u8 = undefined,
    len: usize = 0,
    pub fn slice(s: *const Serial) []const u8 {
        return s.bytes[0..s.len];
    }
    fn add(s: *Serial, value: []const u8) Fault!void {
        if (value.len > s.bytes.len - s.len) return error.Unsupported;
        @memcpy(s.bytes[s.len..][0..value.len], value);
        s.len += value.len;
    }
    fn numeric(s: *Serial, value: f64) Fault!void {
        if (std.math.isNan(value)) return s.add("NaN");
        if (std.math.isInf(value)) return s.add(if (value > 0) "infinity" else "-infinity");
        if (value == 0) return s.add("0");
        // CSSOM serialization needs a short significant decimal, not a
        // binary approximation trail after percent/unit conversions.
        const exponent = @floor(@log10(@abs(value)));
        if (exponent > 18 or exponent < -18) return error.Unsupported;
        const exp = 5 - exponent;
        const scaled = std.math.pow(f64, 10.0, @abs(exp));
        const rounded = if (exp >= 0) @round(value * scaled) / scaled else @round(value / scaled) * scaled;
        var scratch: [96]u8 = undefined;
        const result = std.fmt.bufPrint(&scratch, "{d}", .{rounded}) catch return error.Unsupported;
        return s.add(result);
    }
};
pub const Answer = union(enum) { valid: Serial, invalid, unsupported };

pub fn isProperty(property: []const u8) bool {
    return words(property, "color background-color border-top-color border-right-color border-bottom-color border-left-color border-block-start-color border-block-end-color border-inline-start-color border-inline-end-color outline-color column-rule-color text-decoration-color text-emphasis-color flood-color lighting-color stop-color -webkit-text-stroke-color -webkit-text-fill-color");
}

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, ws);
}
fn same(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn words(value: []const u8, list: []const u8) bool {
    var it = std.mem.tokenizeScalar(u8, list, ' ');
    while (it.next()) |word| if (same(value, word)) return true;
    return false;
}
fn lower(s: *Serial, value: []const u8) Fault!void {
    for (value) |c| try s.add(&.{std.ascii.toLower(c)});
}

// Whitespace preserves token boundaries: comments never manufacture a name.
fn clean(raw: []const u8, buf: []u8) Fault![]const u8 {
    if (raw.len > buf.len) return error.Unsupported;
    var i: usize = 0;
    var w: usize = 0;
    while (i < raw.len) {
        const c = raw[i];
        if (c == '/' and i + 1 < raw.len and raw[i + 1] == '*') {
            const end = std.mem.indexOfPos(u8, raw, i + 2, "*/") orelse raw.len;
            buf[w] = ' ';
            w += 1;
            i = @min(end + 2, raw.len);
            continue;
        }
        buf[w] = c;
        w += 1;
        i += 1;
    }
    return trim(buf[0..w]);
}

fn decodedName(raw: []const u8, out: []u8) Fault![]const u8 {
    if (raw.len > out.len) return error.Unsupported;
    var i: usize = 0;
    var n: usize = 0;
    while (i < raw.len) {
        const c = raw[i];
        i += 1;
        if (c != '\\') {
            out[n] = c;
        } else {
            if (i == raw.len or raw[i] == '\n' or raw[i] == '\r' or raw[i] == '\x0c') return error.Invalid;
            const at = i;
            while (i < raw.len and i - at < 6 and std.ascii.isHex(raw[i])) i += 1;
            if (i == at) {
                out[n] = raw[i];
                i += 1;
            } else {
                const value = std.fmt.parseInt(u32, raw[at..i], 16) catch unreachable;
                if (value > 127 or value == 0) return error.Invalid;
                out[n] = @intCast(value);
                if (i < raw.len and std.mem.indexOfScalar(u8, ws, raw[i]) != null) {
                    if (raw[i] == '\r' and i + 1 < raw.len and raw[i + 1] == '\n') i += 1;
                    i += 1;
                }
            }
        }
        n += 1;
    }
    return out[0..n];
}
fn alphaLegacy(a: f64) f64 {
    const alpha_byte = @round(bound(a, 0, 1) * 255);
    const hundredth = @round(alpha_byte * 100 / 255) / 100;
    if (@round(hundredth * 255) == alpha_byte) return hundredth;
    return @round(alpha_byte * 1000 / 255) / 1000;
}
fn legacy(out: *Serial, rgb: [3]f64, a: f64) Fault!void {
    const alpha = alphaLegacy(a);
    try out.add(if (alpha == 1) "rgb(" else "rgba(");
    for (rgb, 0..) |c, i| {
        if (i > 0) try out.add(", ");
        try out.numeric(@round(bound(c, 0, 255)));
    }
    if (alpha != 1) {
        try out.add(", ");
        try out.numeric(alpha);
    }
    try out.add(")");
}
fn legacyInt(out: *Serial, value: u32) Fault!void {
    return legacy(out, .{ @floatFromInt((value >> 16) & 255), @floatFromInt((value >> 8) & 255), @floatFromInt(value & 255) }, 1);
}
fn bound(value: f64, low: f64, high: f64) f64 {
    return if (std.math.isNan(value)) 0 else std.math.clamp(value, low, high);
}
fn hex(out: *Serial, value: []const u8) Fault!void {
    if (std.mem.indexOfScalar(u8, value, '\\') != null) return error.Unsupported;
    if (value.len != 3 and value.len != 4 and value.len != 6 and value.len != 8) return error.Invalid;
    for (value) |c| if (!std.ascii.isHex(c)) return error.Invalid;
    const step: usize = if (value.len > 4) 2 else 1;
    var rgba: [4]u8 = .{ 0, 0, 0, 255 };
    for (0..value.len / step) |i| {
        const w = std.fmt.parseInt(u8, value[i * step ..][0..step], 16) catch unreachable;
        rgba[i] = if (step == 1) w * 17 else w;
    }
    return legacy(out, .{ @floatFromInt(rgba[0]), @floatFromInt(rgba[1]), @floatFromInt(rgba[2]) }, @as(f64, @floatFromInt(rgba[3])) / 255);
}

const Unit = enum { number, percent, angle, px, em, cqw };
const Scalar = struct { v: f64, kind: Unit = .number };
const Expr = struct {
    value: Scalar,
    sign: ?Sign = null,
    // A symbolic coefficient without a constant does not serialize as +0.
    constant: bool = true,
};
const Sign = struct { a: Scalar, b: Scalar, coefficient: f64 = 1 };
const Angle = struct { []const u8, f64 };
fn atom(raw: []const u8) Fault!Scalar {
    if (num(raw)) |x| {
        if (!std.math.isFinite(x.value)) return error.Unsupported;
        return .{ .v = x.value, .kind = if (x.percent) .percent else .number };
    }
    for ([_]Angle{ .{ "grad", 0.9 }, .{ "deg", 1 }, .{ "turn", 360 }, .{ "rad", 180.0 / std.math.pi } }) |unit| {
        if (!std.ascii.endsWithIgnoreCase(raw, unit[0])) continue;
        const digits = raw[0 .. raw.len - unit[0].len];
        if (trim(digits).len != digits.len) return error.Invalid;
        const x = num(digits) orelse return error.Invalid;
        if (x.percent) return error.Invalid;
        const v = x.value * unit[1];
        if (!std.math.isFinite(v)) return error.Unsupported;
        return .{ .v = v, .kind = .angle };
    }
    for ([_]Unit{ .px, .em, .cqw }) |unit| {
        if (std.ascii.endsWithIgnoreCase(raw, @tagName(unit))) {
            const x = num(raw[0 .. raw.len - @tagName(unit).len]) orelse return error.Invalid;
            if (x.percent) return error.Invalid;
            if (!std.math.isFinite(x.value)) return error.Unsupported;
            return .{ .v = x.value, .kind = unit };
        }
    }
    return error.Invalid;
}

const Math = struct {
    bindings: []const Binding = &.{},
    raw: []const u8,
    pos: usize = 0,
    depth: u8 = 0,
    fn ch(self: *const Math) u8 {
        return if (self.pos == self.raw.len) 0 else self.raw[self.pos];
    }
    fn white(self: *Math) bool {
        const prev = self.pos;
        while (std.mem.indexOfScalar(u8, ws, self.ch()) != null) self.pos += 1;
        return prev != self.pos;
    }
    fn take(self: *Math, k: u8) bool {
        if (self.ch() != k) return false;
        self.pos += 1;
        return true;
    }
    fn root(self: *Math) Fault!Expr {
        if (self.depth >= 12) return error.Unsupported;
        self.depth += 1;
        defer self.depth -= 1;
        var a = try self.product();
        while (true) {
            const prev = self.pos;
            const space = self.white();
            const op = self.ch();
            if (op != '+' and op != '-') {
                self.pos = prev;
                return a;
            }
            if (!space) return error.Invalid;
            self.pos += 1;
            if (!self.white()) return error.Invalid;
            var b = try self.product();
            if (op == '-') {
                b.value.v = -b.value.v;
                if (b.sign) |*part| part.coefficient = -part.coefficient;
            }
            if (a.value.kind != b.value.kind) return error.Invalid;
            if (a.sign != null and b.sign != null) return error.Unsupported;
            a.value.v += b.value.v;
            a.sign = a.sign orelse b.sign;
            a.constant = a.constant or b.constant;
        }
    }
    fn product(self: *Math) Fault!Expr {
        var a = try self.term();
        while (true) {
            const mark = self.pos;
            _ = self.white();
            const op = self.ch();
            if (op != '*' and op != '/') {
                self.pos = mark;
                return a;
            }
            self.pos += 1;
            const b = try self.term();
            if (a.sign != null and b.sign != null) return error.Unsupported;
            if (op == '/') {
                if (b.value.kind != .number or b.sign != null) return error.Unsupported;
                a.value.v /= b.value.v;
                if (a.sign) |*part| part.coefficient /= b.value.v;
            } else {
                if (a.value.kind != .number and b.value.kind != .number) return error.Invalid;
                const a_is_constant_number = a.value.kind == .number and (a.sign == null or b.value.kind != .number);
                var left = if (a_is_constant_number) b else a;
                const right = if (a_is_constant_number) a else b;
                if (right.sign != null) {
                    if (!left.constant or left.sign != null) return error.Unsupported;
                    var s = right.sign.?;
                    s.coefficient *= left.value.v;
                    left.sign = s;
                    left.constant = right.constant;
                } else if (left.sign) |*s| s.coefficient *= right.value.v;
                left.value.v *= right.value.v;
                a = left;
            }
        }
    }
    fn token(self: *Math) Fault![]const u8 {
        _ = self.white();
        const start = self.pos;
        if (self.ch() == '+' or self.ch() == '-') self.pos += 1;
        while (self.ch() != 0 and (std.ascii.isAlphanumeric(self.ch()) or self.ch() == '.' or self.ch() == '%')) {
            const prev = self.ch();
            self.pos += 1;
            if ((prev == 'e' or prev == 'E') and (self.ch() == '+' or self.ch() == '-') and self.pos > start + 1 and std.ascii.isDigit(self.raw[self.pos - 2]))
                self.pos += 1;
        }
        if (self.pos == start) return error.Invalid;
        return self.raw[start..self.pos];
    }
    fn term(self: *Math) Fault!Expr {
        _ = self.white();
        if (self.take('(')) {
            const a = try self.root();
            _ = self.white();
            if (!self.take(')')) return error.Invalid;
            return a;
        }
        const tok = try self.token();
        if (same(tok, "calc") and self.take('(')) {
            const a = try self.root();
            _ = self.white();
            if (!self.take(')')) return error.Invalid;
            return a;
        }
        if (same(tok, "sign") and self.take('(')) {
            const a = try atom(try self.token());
            if (!self.white() or !self.take('-') or !self.white()) return error.Unsupported;
            const b = try atom(try self.token());
            _ = self.white();
            if (!self.take(')')) return error.Invalid;
            if (a.kind == .percent and length(b.kind) or b.kind == .percent and length(a.kind)) return error.Invalid;
            if (!length(a.kind) or !length(b.kind)) return error.Unsupported;
            return .{ .value = .{ .v = 0 }, .sign = .{ .a = a, .b = b }, .constant = false };
        }
        if (self.ch() == '(') return error.Unsupported;
        for (self.bindings) |binding| {
            if (same(tok, binding.name)) return .{ .value = .{ .v = binding.value orelse 0 } };
        }
        const value: Scalar = if (same(tok, "infinity"))
            .{ .v = std.math.inf(f64) }
        else if (same(tok, "-infinity"))
            .{ .v = -std.math.inf(f64) }
        else if (same(tok, "nan"))
            .{ .v = std.math.nan(f64) }
        else
            try atom(tok);
        return .{ .value = value };
    }
};
fn length(unit: Unit) bool {
    return unit == .em or unit == .px or unit == .cqw;
}
const Component = union(enum) { missing, literal: Scalar, calc: Expr };
fn component(raw: []const u8) Fault!Component {
    if (same(raw, "none")) return .missing;
    if (raw.len >= 5 and (same(raw[0..5], "calc(") or same(raw[0..5], "sign("))) {
        var parser: Math = .{ .raw = raw };
        const expression = try parser.root();
        _ = parser.white();
        if (parser.pos != raw.len) return error.Invalid;
        return .{ .calc = expression };
    }
    if (std.mem.indexOfAny(u8, raw, "(\\") != null) return error.Unsupported;
    return .{ .literal = try atom(raw) };
}
fn kind(c: Component) Unit {
    return switch (c) {
        .missing => .number,
        .literal => |v| v.kind,
        .calc => |e| e.value.kind,
    };
}
fn pick(c: Component, context: ?Context) Fault!Scalar {
    return switch (c) {
        .missing => error.Unsupported,
        .literal => |v| v,
        .calc => |e| blk: {
            var v = e.value;
            if (e.sign) |symbol| {
                const ctx = context orelse return error.Unsupported;
                const a = try usedLength(symbol.a, ctx);
                const b = try usedLength(symbol.b, ctx);
                v.v += symbol.coefficient * (if (a > b) @as(f64, 1) else if (a < b) @as(f64, -1) else 0);
            }
            break :blk v;
        },
    };
}
fn usedLength(value: Scalar, ctx: Context) Fault!f64 {
    const base = switch (value.kind) {
        .px => @as(f64, 1),
        .em => ctx.font_px orelse return error.Unsupported,
        .cqw => (ctx.container_width_px orelse return error.Unsupported) / 100,
        else => return error.Unsupported,
    };
    if (!std.math.isFinite(base) or base < 0) return error.Unsupported;
    return value.v * base;
}

fn suffix(out: *Serial, unit: Unit) Fault!void {
    return out.add(switch (unit) {
        .number => "",
        .percent => "%",
        .angle => "deg",
        .px => "px",
        .em => "em",
        .cqw => "cqw",
    });
}
fn scalar(out: *Serial, x: Scalar) Fault!void {
    try out.numeric(x.v);
    try suffix(out, x.kind);
}
fn expr(out: *Serial, x: Expr) Fault!void {
    try out.add("calc(");
    if (x.constant) try scalar(out, x.value);
    if (x.sign) |symbol| {
        if (!std.math.isFinite(symbol.coefficient)) return error.Unsupported;
        if (x.constant) try out.add(if (symbol.coefficient < 0) " - (" else " + (");
        const coeff = if (x.constant) @abs(symbol.coefficient) else symbol.coefficient;
        if (coeff != 1 or x.value.kind != .number) {
            try scalar(out, .{ .v = coeff, .kind = x.value.kind });
            try out.add(" * ");
        }
        try out.add("sign(");
        // CSS canonical ordering places relative units before px.
        const swapped = symbol.a.kind == .px and (symbol.b.kind == .em or symbol.b.kind == .cqw);
        if (swapped) {
            try scalar(out, .{ .v = -symbol.b.v, .kind = symbol.b.kind });
            try out.add(if (symbol.a.v < 0) " - " else " + ");
            try scalar(out, .{ .v = @abs(symbol.a.v), .kind = symbol.a.kind });
        } else {
            try scalar(out, symbol.a);
            try out.add(if (symbol.b.v < 0) " + " else " - ");
            try scalar(out, .{ .v = @abs(symbol.b.v), .kind = symbol.b.kind });
        }
        try out.add(if (x.constant) "))" else ")");
    }
    try out.add(")");
}

const Parts = struct {
    components: [16][]const u8 = undefined,
    len: usize = 0,
    slash_before: ?usize = null,
    commas: bool = false,
};
fn parts(raw: []const u8) Fault!Parts {
    var p: Parts = .{};
    var d: u8 = 0;
    for (raw) |c| {
        if (c == '(') {
            if (d == 12) return error.Unsupported;
            d += 1;
        } else if (c == ')') {
            if (d == 0) return error.Invalid;
            d -= 1;
        } else if (d == 0 and c == ',') p.commas = true;
    }
    if (d != 0) return error.Invalid;
    var at: usize = 0;
    var start: usize = 0;
    var opened = false;
    while (at <= raw.len) : (at += 1) {
        const end = at == raw.len;
        const c = if (end) @as(u8, 0) else raw[at];
        if (c == '(') d += 1;
        if (c == ')') d -= 1;
        if (d != 0) continue;
        const space = std.mem.indexOfScalar(u8, ws, c) != null;
        const delimiter = end or (if (p.commas) c == ',' else c == '/' or space);
        if (p.commas and c == '/') return error.Invalid;
        if (!delimiter) {
            if (!opened) start = at;
            opened = true;
            continue;
        }
        if (opened) {
            const text = trim(raw[start..at]);
            if (text.len == 0) return error.Invalid;
            if (p.len == p.components.len) return error.Unsupported;
            p.components[p.len] = text;
            p.len += 1;
            opened = false;
        } else if (p.commas) return error.Invalid;
        if (c == '/') {
            if (p.slash_before != null) return error.Invalid;
            p.slash_before = p.len;
        }
    }
    return p;
}

const Mode = enum { rgb, hsl, hwb, lab, lch, oklab, oklch, color };
const space_names = "srgb srgb-linear display-p3 display-p3-linear a98-rgb prophoto-rgb rec2020 rec2100-pq rec2100-hlg xyz xyz-d50 xyz-d65";
const system_names = "accentcolor accentcolortext activetext buttonborder buttonface buttontext canvas canvastext field fieldtext graytext highlight highlighttext linktext mark marktext visitedtext selecteditem selecteditemtext activeborder activecaption appworkspace background buttonhighlight buttonshadow captiontext inactiveborder inactivecaption inactivecaptiontext infobackground infotext menu menutext scrollbar threeddarkshadow threedface threedhighlight threedlightshadow threedshadow window windowframe windowtext";

fn modeOf(raw: []const u8) ?Mode {
    if (same(raw, "rgba")) return .rgb;
    if (same(raw, "hsla")) return .hsl;
    for (std.enums.values(Mode)) |m| if (same(raw, @tagName(m))) return m;
    return null;
}
fn hue(v: f64) f64 {
    return if (std.math.isFinite(v)) @mod(v, 360.0) else 0;
}
fn chromatic(degree: f64) [3]f64 {
    const sector = degree / 60;
    const mid = 1 - @abs(@mod(sector, 2.0) - 1);
    return switch (@as(u8, @intFromFloat(sector))) {
        0, 6 => .{ 1, mid, 0 },
        1 => .{ mid, 1, 0 },
        2 => .{ 0, 1, mid },
        3 => .{ 0, mid, 1 },
        4 => .{ mid, 0, 1 },
        5 => .{ 1, 0, mid },
        else => unreachable,
    };
}
fn polarRGB(mode: Mode, a: [3]f64) [3]f64 {
    const h = chromatic(a[0]);
    var result: [3]f64 = undefined;
    if (mode == .hwb) {
        const w = @max(0, a[1]);
        const b = @max(0, a[2]);
        if (w + b >= 100) {
            const maximum = @max(w, b);
            return @splat((w / maximum) / (w / maximum + b / maximum) * 255);
        }
        for (h, &result) |v, *target| target.* = @mulAdd(f64, v, 100 - w - b, w) * 255 / 100;
        return result;
    }
    const l = a[2];
    const c = (100 - @abs(2 * l - 100)) * (@max(0, a[1]) / 100);
    for (h, &result) |v, *target| target.* = @mulAdd(f64, v, c, l - c / 2) * 255 / 100;
    return result;
}

fn polarExtended(mode: Mode, a: [3]f64) [3]f64 {
    const h = chromatic(a[0]);
    var result: [3]f64 = undefined;
    if (mode == .hwb) {
        const w = a[1];
        const b = a[2];
        if (w + b >= 100) return @splat(w / (w + b) * 255);
        for (h, &result) |v, *target| target.* = @mulAdd(f64, v, 100 - w - b, w) * 255 / 100;
        return result;
    }
    const l = a[2];
    const c = (100 - @abs(2 * l - 100)) * (a[1] / 100);
    for (h, &result) |v, *target| target.* = @mulAdd(f64, v, c, l - c / 2) * 255 / 100;
    return result;
}

fn channelType(mode: Mode, i: usize, c: Component, legacy_syntax: bool) Fault!void {
    if (c == .missing) {
        if (legacy_syntax) return error.Invalid;
        return;
    }
    const k = kind(c);
    if (length(k)) return error.Invalid;
    if (i == 3) {
        if (k == .angle) return error.Invalid;
        return;
    }
    const is_hue = ((mode == .hsl or mode == .hwb) and i == 0) or ((mode == .lch or mode == .oklch) and i == 2);
    if (is_hue) {
        if (k == .percent) return error.Invalid;
    } else if (k == .angle) {
        return error.Invalid;
    } else if (legacy_syntax and mode == .hsl and k != .percent) return error.Invalid;
}

fn normalize(mode: Mode, i: usize, value: Scalar) f64 {
    var n = value.v;
    if (std.math.isNan(n)) n = 0;
    if (i == 3) return bound(if (value.kind == .percent) n / 100 else n, 0, 1);
    if (mode == .rgb) return bound(if (value.kind == .percent) (n * 255) / 100 else n, 0, 255);
    if (mode == .hsl or mode == .hwb) {
        if (i == 0) return hue(n);
        // Unbounded out-of-range hue-model lightness/saturation is retained
        // at specified serialization when it cannot be resolved yet.
        if (mode == .hsl and i == 2) return if (std.math.isFinite(n)) n else bound(n, 0, 100);
        return if (std.math.isFinite(n)) @max(0, n) else bound(n, 0, 100);
    }
    if (mode == .color) return if (value.kind == .percent) n / 100 else n;
    const ok = mode == .oklab or mode == .oklch;
    const lch = mode == .lch or mode == .oklch;
    if (i == 0) {
        const white: f64 = if (ok) 1 else 100;
        return bound(if (value.kind == .percent) n / 100 * white else n, 0, white);
    }
    if (i == 2 and lch) return hue(n);
    const scale: f64 = if (ok) 0.4 else if (lch) 150 else 125;
    if (value.kind == .percent) n = n / 100 * scale;
    return if (lch) @max(0, n) else n;
}

fn fnColor(out: *Serial, mode: Mode, body: []const u8, context: ?Context) Fault!void {
    const source = try parts(body);
    const wide = mode == .color or mode == .lab or mode == .lch or mode == .oklab or mode == .oklch;
    if (source.commas and (wide or mode == .hwb)) return error.Invalid;
    var start: usize = 0;
    var encoding: []const u8 = "";
    if (source.len > 0 and same(source.components[0], "from")) return error.Invalid;
    if (mode == .color) {
        if (source.len == 0) return error.Invalid;
        encoding = source.components[0];
        start = 1;
        if (std.mem.indexOfScalar(u8, encoding, '\\') != null or std.mem.startsWith(u8, encoding, "--")) return error.Unsupported;
        if (!words(encoding, space_names)) return error.Invalid;
        if (same(encoding, "xyz")) encoding = "xyz-d65";
    }
    const base = start + 3;
    if (source.len != base and source.len != base + 1) return error.Invalid;
    if (source.slash_before) |at| {
        if (at != base or source.len != base + 1) return error.Invalid;
    } else if (!source.commas and source.len != base) return error.Invalid;
    var data: [4]Component = undefined;
    data[3] = .{ .literal = .{ .v = 1 } };
    var has_none = false;
    var symbolic = false;
    for (source.components[start..source.len], 0..) |raw, i| {
        const c = try component(raw);
        try channelType(mode, i, c, source.commas);
        data[i] = c;
        has_none = has_none or c == .missing;
        symbolic = symbolic or (c == .calc and c.calc.sign != null);
    }
    if (source.commas and mode == .rgb and (kind(data[0]) != kind(data[1]) or kind(data[1]) != kind(data[2]))) return error.Invalid;
    if (context != null) symbolic = false;
    if (!wide and !has_none and !symbolic) {
        var rgb: [3]f64 = undefined;
        for (data[0..3], &rgb, 0..) |c, *value, i| value.* = normalize(mode, i, try pick(c, context));
        if (mode != .rgb) rgb = polarRGB(mode, rgb);
        return legacy(out, rgb, normalize(mode, 3, try pick(data[3], context)));
    }

    const missing_rgb = mode == .rgb and has_none and !symbolic;
    try out.add(if (missing_rgb) "color" else @tagName(mode));
    try out.add("(");
    if (mode == .color or missing_rgb) {
        try lower(out, if (missing_rgb) "srgb" else encoding);
        try out.add(" ");
    }
    for (data[0..3], 0..) |c, i| {
        if (i > 0) try out.add(" ");
        if (c == .missing) {
            try out.add("none");
        } else if (c == .calc and context == null and (wide or c.calc.sign != null)) {
            try expr(out, c.calc);
        } else {
            var n = normalize(mode, i, try pick(c, context));
            if (!std.math.isFinite(n)) {
                if (!wide or c != .calc or !std.math.isInf(n)) return error.Unsupported;
                try expr(out, .{ .value = .{ .v = n } });
                continue;
            }
            if (missing_rgb) n /= 255;
            try out.numeric(n);
            if ((mode == .hsl or mode == .hwb) and i > 0 and !symbolic) try out.add("%");
        }
    }
    const a = data[3];
    if (a == .missing) {
        try out.add(" / none");
    } else if (a == .calc and context == null and (wide or a.calc.sign != null)) {
        try out.add(" / ");
        try expr(out, a.calc);
    } else {
        const resolved = normalize(mode, 3, try pick(a, context));
        if (resolved != 1) {
            try out.add(" / ");
            try out.numeric(resolved);
        }
    }
    try out.add(")");
}

fn parse(out: *Serial, raw: []const u8, context: ?Context, depth: u8) Fault!void {
    if (depth >= 8) return error.Unsupported;
    var clean_buffer: [1024]u8 = undefined;
    const text = try clean(raw, &clean_buffer);
    if (text.len == 0) return error.Invalid;
    if (text[0] == '#') return hex(out, text[1..]);
    if (std.mem.indexOfScalar(u8, text, '(')) |opening| {
        const prefix = text[0..opening];
        if (prefix.len == 0 or trim(prefix).len != prefix.len) return error.Invalid;
        if (text[text.len - 1] != ')') return error.Invalid;
        var decoded: [64]u8 = undefined;
        const name = try decodedName(prefix, &decoded);
        const body = text[opening + 1 .. text.len - 1];
        if (modeOf(name)) |m| {
            if (relativeBody(body)) {
                const relative = try relativeInput(m, body);
                if (context) |ctx| return sample(out, try computeRelative(relative, ctx, depth));
                return specifyRelative(out, relative, depth);
            }
            return fnColor(out, m, body, context);
        }
        if (same(name, "contrast-color")) {
            const origin = try contrastInput(body, depth);
            if (context) |ctx| return legacyInt(out, if (try contrastWhite(origin, ctx, depth)) 0xffffff else 0);
            try out.add("contrast-color(");
            try out.add(origin.canonical.slice());
            return out.add(")");
        }
        if (same(name, "alpha")) {
            const input = try alphaInput(body);
            if (context) |ctx| return sample(out, try computeAlpha(input, ctx, depth));
            try out.add("alpha(from ");
            try parse(out, input.origin, null, depth + 1);
            if (input.channel) |channel| {
                if (std.ascii.startsWithIgnoreCase(channel, "var(") and channel[channel.len - 1] == ')') {
                    const custom = trim(channel[4 .. channel.len - 1]);
                    if (!Variables.isName(custom)) return error.Unsupported;
                    // Declaration parsing preserves substitution, while the
                    // computed path below resolves against actual variables.
                    try out.add(" / var(");
                    try out.add(custom);
                    try out.add(")");
                } else {
                    if (try knownChannel(channel, alpha_keys)) |c| try validateChannel(.color, 3, c);
                    try out.add(" / ");
                    try specifyChannel(out, channel, alpha_keys);
                }
            }
            return out.add(")");
        }
        if (same(name, "light-dark")) {
            const args = try parts(body);
            if (!args.commas or args.len != 2) return error.Invalid;
            if (context) |ctx| {
                const scheme = ctx.scheme orelse return error.Unsupported;
                // Even the dormant branch must be a valid CSS color.
                var validate: Serial = .{};
                try parse(&validate, args.components[if (scheme == .light) 1 else 0], null, depth + 1);
                return parse(out, args.components[if (scheme == .light) 0 else 1], ctx, depth + 1);
            }
            try out.add("light-dark(");
            try parse(out, args.components[0], null, depth + 1);
            try out.add(", ");
            try parse(out, args.components[1], null, depth + 1);
            return out.add(")");
        }
        if (same(name, "color-mix")) return mix(out, body, context, depth);
        if (words(name, "var env attr color-layers device-cmyk")) return error.Unsupported;
        return error.Invalid;
    }
    var decoded: [128]u8 = undefined;
    const keyword = try decodedName(text, &decoded);
    const css_wide = words(keyword, "inherit initial unset revert revert-layer revert-rule");
    if (css_wide) {
        if (depth != 0) return error.Invalid;
        if (context != null) return error.Unsupported;
        return lower(out, keyword);
    }
    if (same(keyword, "currentcolor")) {
        if (context) |ctx| {
            var again = ctx;
            again.current = null;
            return parse(out, ctx.current orelse return error.Unsupported, again, depth + 1);
        }
        return lower(out, keyword);
    }
    if (same(keyword, "transparent")) {
        if (context != null) return legacy(out, @splat(0), 0);
        return lower(out, keyword);
    }
    if (named.lookup(keyword)) |color| {
        if (context != null) return legacyInt(out, color);
        return lower(out, keyword);
    }
    if (words(keyword, system_names)) {
        if (context) |ctx| {
            const palette = ctx.scheme orelse return error.Unsupported;
            const rgb = (platform.SystemColor.lookup(keyword) orelse return error.Unsupported).rgb(palette);
            return legacy(out, .{ @floatFromInt(rgb[0]), @floatFromInt(rgb[1]), @floatFromInt(rgb[2]) }, 1);
        }
        return lower(out, keyword);
    }
    return error.Invalid;
}
fn run(raw: []const u8, context: ?Context) Answer {
    var result: Serial = .{};
    parse(&result, raw, context, 0) catch |err| return switch (err) {
        error.Invalid => .invalid,
        error.Unsupported => .unsupported,
    };
    return .{ .valid = result };
}
pub fn specified(raw: []const u8) Answer {
    return run(raw, null);
}
pub fn computed(raw: []const u8, context: Context) Answer {
    if (std.ascii.findIgnoreCase(raw, "var(") == null) return run(raw, context);
    var resolver = Variables.Resolver.init(context.variables) catch return .unsupported;
    var buffer: [Variables.max_tokens]u8 = undefined;
    const expanded = (resolver.resolve(raw, 0, &buffer) catch return .unsupported) orelse return .unsupported;
    return run(expanded, context);
}

test "specified clamps legacy channels, keeps modern missing components and resolves typed math separately" {
    var a = specified("rgba(250% 0 12 / .123456)");
    try std.testing.expectEqualStrings("rgba(255, 0, 12, 0.12)", a.valid.slice());
    a = specified("rgb(128 none none / none)");
    try std.testing.expectEqualStrings("color(srgb 0.501961 none none / none)", a.valid.slice());
    a = specified("oklch(calc(0.5 * 3) calc(-0.5) calc(20deg * 2) / calc(-0.5 + 1))");
    try std.testing.expectEqualStrings("oklch(calc(1.5) calc(-0.5) calc(40deg) / calc(0.5))", a.valid.slice());
    a = computed("oklch(calc(0.5 * 3) calc(-0.5) calc(20deg * 2) / calc(-0.5 + 1))", .{});
    try std.testing.expectEqualStrings("oklch(1 0 40 / 0.5)", a.valid.slice());
    a = computed("currentColor", .{ .current = "/*token*/ RED" });
    try std.testing.expectEqualStrings("rgb(255, 0, 0)", a.valid.slice());
    a = specified("lch(10 20 1.28rad)");
    try std.testing.expectEqualStrings("lch(10 20 73.3386)", a.valid.slice());
    a = specified("rgb(calc(50% + (sign(1em - 10px) * 10%)) 0 0 / .5)");
    try std.testing.expectEqualStrings("rgb(calc(50% + (10% * sign(1em - 10px))) 0 0 / 0.5)", a.valid.slice());
    for ([_][]const u8{ "rgba(255, 40%, 0, 1)", "hwb(90deg, 50%, 50%)", "color(lch 0 0 0)", "#fffff" }) |v|
        try std.testing.expect(specified(v) == .invalid);
    try std.testing.expect(specified("rgb(from red r g b)") == .valid);
    try std.testing.expect(computed("currentcolor", .{}) == .unsupported);
}

const RGBA = struct { channels: [3]?f64, a: ?f64 };
const Space = union(enum) {
    rgb: Absolute.Space,
    lab,
    lch,
    oklab,
    oklch,
    hsl,
    hwb,

    fn get(raw: []const u8) Fault!Space {
        for (std.enums.values(Absolute.Space)) |space| {
            if (same(@tagName(space), raw)) return .{ .rgb = if (space == .xyz) .@"xyz-d65" else space };
        }
        for ([_]Space{ .lab, .lch, .oklab, .oklch, .hsl, .hwb }) |space| {
            if (same(@tagName(space), raw)) return space;
        }
        return error.Unsupported;
    }
    fn key(self: Space) u32 {
        return switch (self) {
            .rgb => |r| @backingInt(r),
            else => @as(u32, @backingInt(std.meta.activeTag(self))) + 16,
        };
    }
    fn hueIndex(self: Space) ?usize {
        return switch (self) {
            .hsl, .hwb => 0,
            .lch, .oklch => 2,
            else => null,
        };
    }
    fn componentNames(self: Space) [3]Analogue {
        return switch (self) {
            .rgb => .{ .red_x, .green_y, .blue_z },
            .lab, .oklab => .{ .lightness, .lab_a, .lab_b },
            .lch, .oklch => .{ .lightness, .colorfulness, .hue },
            .hsl => .{ .hue, .colorfulness, .lightness },
            .hwb => .{ .hue, .white, .black },
        };
    }
};

const Analogue = enum { red_x, green_y, blue_z, lightness, colorfulness, hue, lab_a, lab_b, white, black };
const ColorData = struct {
    space: Space = .{ .rgb = .srgb },
    value: RGBA,

    fn linear(self: ColorData) [3]f64 {
        const c = [3]f64{ self.value.channels[0] orelse 0, self.value.channels[1] orelse 0, self.value.channels[2] orelse 0 };
        return switch (self.space) {
            .rgb => |r| Absolute.toLinearSrgb(r, c),
            .oklab => Absolute.okLabToLinearSrgb(c),
            .lab => Absolute.labToLinearSrgb(c),
            .lch, .oklch => lch: {
                const rad = c[2] * (std.math.pi / 180.0);
                const lab = [3]f64{ c[0], c[1] * @cos(rad), c[1] * @sin(rad) };
                break :lch if (self.space == .oklch) Absolute.okLabToLinearSrgb(lab) else Absolute.labToLinearSrgb(lab);
            },
            .hsl, .hwb => polar: {
                var channels = polarExtended(if (self.space == .hsl) .hsl else .hwb, c);
                for (&channels) |*channel| channel.* /= 255;
                break :polar Absolute.toLinearSrgb(.srgb, channels);
            },
        };
    }

    fn convert(self: ColorData, target: Space, powerless: bool) Fault!ColorData {
        if (self.space.key() == target.key()) return self;
        const lin = self.linear();
        const output = switch (target) {
            .rgb => |r| Absolute.fromLinearSrgb(r, lin),
            .lab => Absolute.linearSrgbToLab(lin),
            .oklab => Absolute.linearSrgbToOkLab(lin),
            .lch, .oklch => lch: {
                const lab = if (target == .oklch) Absolute.linearSrgbToOkLab(lin) else Absolute.linearSrgbToLab(lin);
                break :lch .{ lab[0], @sqrt(lab[1] * lab[1] + lab[2] * lab[2]), hue(std.math.atan2(lab[2], lab[1]) * (180.0 / std.math.pi)) };
            },
            .hsl, .hwb => polar: {
                const rgb = Absolute.fromLinearSrgb(.srgb, lin);
                const hi = @max(rgb[0], @max(rgb[1], rgb[2]));
                const lo = @min(rgb[0], @min(rgb[1], rgb[2]));
                const d = hi - lo;
                var h: f64 = 0;
                if (d > 1e-12) h = hue(60 * (if (hi == rgb[0]) (rgb[1] - rgb[2]) / d else if (hi == rgb[1]) 2 + (rgb[2] - rgb[0]) / d else 4 + (rgb[0] - rgb[1]) / d));
                const l = (hi + lo) / 2;
                if (target == .hwb) break :polar .{ h, lo * 100, (1 - hi) * 100 };
                const saturation = if (d <= 1e-12 or l == 0 or l == 1) 0 else d / (1 - @abs(2 * l - 1));
                // Extended sRGB outside its gamut can have a negative HSL
                // saturation; rotate the hue half a turn in that case.
                break :polar .{ hue(h + (if (saturation < 0) @as(f64, 180) else 0)), @abs(saturation) * 100, l * 100 };
            },
        };
        var result: ColorData = .{ .space = target, .value = .{ .channels = undefined, .a = self.value.a } };
        for (output, &result.value.channels) |c, *out| {
            if (!std.math.isFinite(c)) return error.Unsupported;
            out.* = if (@abs(c) < 1e-12) 0 else c;
        }
        const source_names = self.space.componentNames();
        const target_names = target.componentNames();
        var sets_missing = true;
        for (source_names, self.value.channels) |name, c| {
            if (std.mem.indexOfScalar(Analogue, &target_names, name) == null and c != null) sets_missing = false;
        }
        for (target_names, &result.value.channels) |name, *c| {
            if (std.mem.indexOfScalar(Analogue, &source_names, name)) |i| {
                if (self.value.channels[i] == null) c.* = null;
            } else if (sets_missing) c.* = null;
        }
        if (powerless) {
            if ((target == .hsl and output[1] < 0.00004) or (target == .hwb and output[1] + output[2] > 99.99996)) result.value.channels[0] = null;
            if ((target == .lch and output[1] < 0.0015) or (target == .oklch and output[1] < 0.000004)) result.value.channels[2] = null;
        }
        return result;
    }
};

fn parseData(raw: []const u8, context: Context, depth: u8) Fault!ColorData {
    if (depth >= 8) return error.Unsupported;
    var storage: [1024]u8 = undefined;
    const text = try clean(raw, &storage);
    if (text.len == 0) return error.Invalid;
    if (text[0] == '#') {
        const hexes = text[1..];
        if (hexes.len != 3 and hexes.len != 4 and hexes.len != 6 and hexes.len != 8) return error.Invalid;
        for (hexes) |c| if (!std.ascii.isHex(c)) return error.Invalid;
        const step: usize = if (hexes.len > 4) 2 else 1;
        var values: [4]f64 = .{ 0, 0, 0, 1 };
        for (0..hexes.len / step) |i| {
            const v = std.fmt.parseInt(u8, hexes[i * step ..][0..step], 16) catch unreachable;
            values[i] = @as(f64, @floatFromInt(if (step == 1) v * 17 else v)) / 255;
        }
        return .{ .value = .{ .channels = .{ values[0], values[1], values[2] }, .a = values[3] } };
    }
    const open = std.mem.indexOfScalar(u8, text, '(') orelse {
        var key_buf: [128]u8 = undefined;
        const keyword = try decodedName(text, &key_buf);
        if (same(keyword, "currentcolor")) {
            var ctx = context;
            ctx.current = null;
            return parseData(context.current orelse return error.Unsupported, ctx, depth + 1);
        }
        if (same(keyword, "transparent")) return .{ .value = .{ .channels = @splat(0), .a = 0 } };
        const rgb = named.lookup(keyword) orelse system: {
            const system = platform.SystemColor.lookup(keyword) orelse return error.Unsupported;
            const c = system.rgb(context.scheme orelse return error.Unsupported);
            break :system @as(u32, c[0]) << 16 | @as(u32, c[1]) << 8 | @as(u32, c[2]);
        };
        return .{ .value = .{ .channels = .{
            @as(f64, @floatFromInt((rgb >> 16) & 255)) / 255,
            @as(f64, @floatFromInt((rgb >> 8) & 255)) / 255,
            @as(f64, @floatFromInt(rgb & 255)) / 255,
        }, .a = 1 } };
    };
    if (open == 0 or text[text.len - 1] != ')') return error.Invalid;
    var name_buf: [64]u8 = undefined;
    const name = try decodedName(text[0..open], &name_buf);
    const body = text[open + 1 .. text.len - 1];
    if (same(name, "color-mix")) return computeMix(try mixInput(body, depth), context, depth);
    if (same(name, "light-dark")) {
        const args = try parts(body);
        if (!args.commas or args.len != 2) return error.Invalid;
        const scheme = context.scheme orelse return error.Unsupported;
        var omitted: Serial = .{};
        try parse(&omitted, args.components[if (scheme == .light) 1 else 0], null, depth + 1);
        return parseData(args.components[if (scheme == .light) 0 else 1], context, depth + 1);
    }
    if (same(name, "contrast-color")) {
        const white = try contrastWhite(try contrastInput(body, depth), context, depth);
        return .{ .value = .{ .channels = @splat(if (white) 1 else 0), .a = 1 } };
    }
    if (same(name, "alpha")) return computeAlpha(try alphaInput(body), context, depth);
    const mode = modeOf(name) orelse return error.Unsupported;
    if (relativeBody(body)) return computeRelative(try relativeInput(mode, body), context, depth);
    const p = try parts(body);
    const skip: usize = if (mode == .color) 1 else 0;
    if (p.len != skip + 3 and p.len != skip + 4) return error.Invalid;
    if (p.slash_before) |at| {
        if (p.len != skip + 4 or at != skip + 3) return error.Invalid;
    } else if (!p.commas and p.len != skip + 3) return error.Invalid;
    if (p.commas and mode != .rgb and mode != .hsl) return error.Invalid;
    const space: Space = switch (mode) {
        .color => try Space.get(p.components[0]),
        .rgb => .{ .rgb = .srgb },
        .hsl => .hsl,
        .hwb => .hwb,
        .lab => .lab,
        .lch => .lch,
        .oklab => .oklab,
        .oklch => .oklch,
    };
    if (mode == .color and space != .rgb) return error.Invalid;
    var data: ColorData = .{ .space = space, .value = .{ .channels = undefined, .a = 1 } };
    var prior: ?Unit = null;
    for (p.components[skip..p.len], 0..) |token, i| {
        const c = try component(token);
        try channelType(mode, i, c, p.commas);
        if (mode == .rgb and p.commas and i < 3 and prior != null and prior != kind(c)) return error.Invalid;
        prior = kind(c);
        const n: ?f64 = if (c == .missing) null else normalize(mode, i, try pick(c, context));
        if (i == 3) {
            data.value.a = n;
        } else {
            data.value.channels[i] = if (n != null and mode == .rgb) n.? / 255 else n;
        }
    }
    return data;
}

const Binding = struct { name: []const u8, value: ?f64 };
const alpha_keys = [4][]const u8{ "", "", "", "alpha" };

fn relativeBody(raw: []const u8) bool {
    const body = trim(raw);
    return body.len >= 4 and same(body[0..4], "from") and (body.len == 4 or std.mem.indexOfScalar(u8, ws, body[4]) != null);
}
const Relative = struct {
    space: Space,
    mode: Mode,
    origin: []const u8,
    channels: [3][]const u8,
    alpha: ?[]const u8,
};
fn spaceFor(mode: Mode, name: []const u8) Fault!Space {
    return switch (mode) {
        .color => space: {
            const s = Space.get(name) catch |err| {
                if (!words(name, space_names)) return error.Invalid;
                return err;
            };
            if (s != .rgb) return error.Invalid;
            break :space s;
        },
        .rgb => .{ .rgb = .srgb },
        .hsl => .hsl,
        .hwb => .hwb,
        .lab => .lab,
        .lch => .lch,
        .oklab => .oklab,
        .oklch => .oklch,
    };
}
fn keysFor(s: Space) [4][]const u8 {
    return switch (s) {
        .rgb => |space| if (space == .@"xyz-d50" or space == .@"xyz-d65") .{ "x", "y", "z", "alpha" } else .{ "r", "g", "b", "alpha" },
        .lab, .oklab => .{ "l", "a", "b", "alpha" },
        .lch, .oklch => .{ "l", "c", "h", "alpha" },
        .hsl => .{ "h", "s", "l", "alpha" },
        .hwb => .{ "h", "w", "b", "alpha" },
    };
}
fn relativeInput(mode: Mode, body: []const u8) Fault!Relative {
    const p = try parts(body);
    if (p.commas or p.len < 2 or !same(p.components[0], "from")) return error.Invalid;
    const start: usize = if (mode == .color) 3 else 2;
    const base = start + 3;
    if (p.len != base and p.len != base + 1) return error.Invalid;
    if (p.slash_before) |i| {
        if (i != base or p.len != base + 1) return error.Invalid;
    } else if (p.len != base) return error.Invalid;
    return .{
        .space = try spaceFor(mode, if (mode == .color) p.components[2] else ""),
        .mode = mode,
        .origin = p.components[1],
        .channels = p.components[start..][0..3].*,
        .alpha = if (p.len == base) null else p.components[base],
    };
}
const Alpha = struct { origin: []const u8, channel: ?[]const u8 };
fn alphaInput(body: []const u8) Fault!Alpha {
    const p = try parts(body);
    if (p.commas or p.len < 2 or p.len > 3 or !same(p.components[0], "from")) return error.Invalid;
    if (p.len == 2) return error.Invalid;
    if (p.len != 3 or p.slash_before != 2) return error.Invalid;
    return .{ .origin = p.components[1], .channel = p.components[2] };
}
fn computeAlpha(input: Alpha, ctx: Context, depth: u8) Fault!ColorData {
    var origin = try parseData(input.origin, ctx, depth + 1);
    if (input.channel) |channel| origin.value.a = try evaluateChannel(channel, .color, 3, &.{.{ .name = "alpha", .value = origin.value.a }}, ctx);
    return origin;
}

fn validateChannel(mode: Mode, index: usize, c: Component) Fault!void {
    try channelType(mode, index, c, false);
}
fn evaluateChannel(raw: []const u8, mode: Mode, index: usize, bindings: []const Binding, ctx: Context) Fault!?f64 {
    for (bindings) |binding| {
        if (same(raw, binding.name)) {
            const v = binding.value orelse return null;
            if (index == 3) return bound(v, 0, 1);
            return if (mode == .rgb) v / 255 else v;
        }
    }
    const c = c_: {
        if (raw.len > 5 and same(raw[0..5], "calc(")) {
            var m: Math = .{ .bindings = bindings, .raw = raw };
            const x = try m.root();
            _ = m.white();
            if (m.pos != raw.len) return error.Invalid;
            break :c_ Component{ .calc = x };
        }
        break :c_ try component(raw);
    };
    if (c == .missing) return null;
    try validateChannel(mode, index, c);
    const value = try pick(c, ctx);
    const n = if (std.math.isNan(value.v)) 0 else value.v;
    if (index == 3) return normalize(mode, index, value);
    // Relative RGB and hue model channels may be out of range until paint.
    // LCH/OKLCH chroma and the bounded Lab lightness still use model rules.
    if (mode == .rgb) return if (value.kind == .percent) n / 100 else n / 255;
    if (mode == .hsl or mode == .hwb) return if (index == 0) hue(n) else n;
    return normalize(mode, index, value);
}
fn computeRelative(input: Relative, ctx: Context, depth: u8) Fault!ColorData {
    const base = try (try parseData(input.origin, ctx, depth + 1)).convert(input.space, false);
    const names = keysFor(input.space);
    var bindings: [4]Binding = undefined;
    for (base.value.channels, 0..) |value, i| {
        bindings[i] = .{ .name = names[i], .value = if (input.mode == .rgb and value != null) value.? * 255 else value };
    }
    bindings[3] = .{ .name = "alpha", .value = base.value.a };
    var result = base;
    for (input.channels, &result.value.channels, 0..) |raw, *target, i| target.* = try evaluateChannel(raw, input.mode, i, &bindings, ctx);
    if (input.alpha) |raw| result.value.a = try evaluateChannel(raw, input.mode, 3, &bindings, ctx);
    return result;
}
fn directSymbol(raw: []const u8, names: [4][]const u8) ?[]const u8 {
    for (names) |name| if (name.len > 0 and same(raw, name)) return name;
    return null;
}

fn specifyChannel(out: *Serial, raw: []const u8, names: [4][]const u8) Fault!void {
    if (directSymbol(raw, names)) |name| return out.add(name);
    if (same(raw, "none")) return out.add("none");
    if (same(raw, "sibling-index()") or same(raw, "sibling-count()")) return lower(out, raw);
    if (raw.len > 5 and same(raw[0..5], "calc(")) {
        const simple = component(raw) catch |err| {
            if (err != error.Invalid and err != error.Unsupported) return err;
            if (raw[raw.len - 1] != ')') return error.Invalid;
            return specifySymbolicCalc(out, raw[5 .. raw.len - 1], names);
        };
        return expr(out, simple.calc);
    }
    if (std.mem.indexOfScalar(u8, raw, '(') != null) return error.Unsupported;
    const v = try atom(raw);
    return scalar(out, v);
}

fn unknownNumber(raw: []const u8, names: [4][]const u8) ?[]const u8 {
    if (directSymbol(raw, names)) |name| return name;
    if (same(raw, "sibling-index()")) return "sibling-index()";
    if (same(raw, "sibling-count()")) return "sibling-count()";
    return null;
}
fn specifySymbolicCalc(out: *Serial, raw_: []const u8, names: [4][]const u8) Fault!void {
    const raw = trim(raw_);
    try out.add("calc(");
    if (unknownNumber(raw, names)) |name| {
        try out.add(name);
        return out.add(")");
    }
    if (try symbolicProduct(out, raw, names)) return out.add(")");
    var level: u8 = 0;
    for (raw, 0..) |c, i| {
        if (c == '(') level += 1;
        if (c == ')') level -= 1;
        if (level != 0 or (c != '+' and c != '-') or i == 0 or i + 1 == raw.len) continue;
        if (std.mem.indexOfScalar(u8, ws, raw[i - 1]) == null or std.mem.indexOfScalar(u8, ws, raw[i + 1]) == null) continue;
        const l = trim(raw[0..i]);
        const r = trim(raw[i + 1 ..]);
        const lhs = unknownNumber(l, names);
        const rhs = unknownNumber(r, names);
        if (lhs != null and rhs != null) {
            try out.add(lhs.?);
            try out.add(if (c == '+') " + " else " - ");
            try out.add(rhs.?);
            return out.add(")");
        }
        if (lhs != null or rhs != null) {
            const token = if (lhs == null) l else r;
            var n = try atom(token);
            if (n.kind != .number) return error.Invalid;
            if (c == '-' and lhs != null) n.v = -n.v;
            try scalar(out, n);
            try out.add(if (c == '-' and lhs == null) " - " else " + ");
            try out.add(lhs orelse rhs.?);
            return out.add(")");
        }
        var x: Serial = .{};
        var y: Serial = .{};
        if (try symbolicProduct(&x, l, names) and try symbolicProduct(&y, r, names)) {
            try out.add("(");
            try out.add(x.slice());
            try out.add(if (c == '+') ") + (" else ") - (");
            try out.add(y.slice());
            return out.add("))");
        }
        return error.Unsupported;
    }
    return error.Unsupported;
}
fn symbolicProduct(out: *Serial, raw: []const u8, names: [4][]const u8) Fault!bool {
    var level: u8 = 0;
    for (raw, 0..) |c, i| {
        if (c == '(') level += 1;
        if (c == ')') level -= 1;
        if (level != 0 or (c != '*' and c != '/')) continue;
        const left = trim(raw[0..i]);
        const right = trim(raw[i + 1 ..]);
        const l = unknownNumber(left, names);
        const r = unknownNumber(right, names);
        if ((l == null and r == null) or (l != null and r != null) or (c == '/' and l == null)) return false;
        const number = atom(if (l == null) left else right) catch return false;
        if (number.kind != .number) return error.Invalid;
        if (c == '/') {
            try out.add(l.?);
            try out.add(" / ");
            try scalar(out, number);
        } else {
            try scalar(out, number);
            try out.add(" * ");
            try out.add(l orelse r.?);
        }
        return true;
    }
    return false;
}

fn specifyRelative(out: *Serial, input: Relative, depth: u8) Fault!void {
    try out.add(@tagName(input.mode));
    try out.add("(from ");
    try parse(out, input.origin, null, depth + 1);
    if (input.mode == .color) {
        try out.add(" ");
        try out.add(@tagName(input.space.rgb));
    }
    const names = keysFor(input.space);
    for (input.channels, 0..) |raw, i| {
        if (try knownChannel(raw, names)) |c| try validateChannel(input.mode, i, c);
        try out.add(" ");
        try specifyChannel(out, raw, names);
    }
    if (input.alpha) |raw| {
        if (try knownChannel(raw, names)) |c| try validateChannel(input.mode, 3, c);
        try out.add(" / ");
        try specifyChannel(out, raw, names);
    }
    return out.add(")");
}
fn knownChannel(raw: []const u8, names: [4][]const u8) Fault!?Component {
    for (names) |v| if (same(raw, v)) return null;
    if (raw.len > 5 and same(raw[0..5], "calc(")) {
        if (std.ascii.findIgnoreCase(raw, "sibling-") != null) return null;
        var bindings: [4]Binding = undefined;
        var count: usize = 0;
        for (names) |name| {
            if (name.len == 0) continue;
            bindings[count] = .{ .name = name, .value = 1 };
            count += 1;
        }
        var parser: Math = .{ .raw = raw, .bindings = bindings[0..count] };
        const value = try parser.root();
        _ = parser.white();
        if (parser.pos != raw.len) return error.Invalid;
        return .{ .calc = value };
    }
    if (same(raw, "sibling-index()") or same(raw, "sibling-count()")) return null;
    return try component(raw);
}

const Contrast = struct { raw: []const u8, canonical: Serial };
fn contrastInput(body: []const u8, depth: u8) Fault!Contrast {
    const p = try parts(body);
    if (p.commas or p.len != 1 or p.slash_before != null) return error.Invalid;
    var canonical: Serial = .{};
    try parse(&canonical, p.components[0], null, depth + 1);
    return .{ .raw = p.components[0], .canonical = canonical };
}
fn contrastWhite(input: Contrast, ctx: Context, depth: u8) Fault!bool {
    const c = try (try parseData(input.raw, ctx, depth + 1)).convert(.{ .rgb = .srgb }, false);
    var gamma: [3]f64 = undefined;
    for (c.value.channels, &gamma) |v, *out| out.* = bound(v orelse 0, 0, 1);
    const lin = Absolute.toLinearSrgb(.srgb, gamma);
    const luma = lin[0] * 0.2126 + lin[1] * 0.7152 + lin[2] * 0.0722;
    // Compare the two WCAG 2 relative-luminance contrast ratios.
    return 1.05 / (luma + 0.05) >= (luma + 0.05) / 0.05;
}

const MixStop = struct { raw: []const u8, serialized: Serial, weight: ?Component };
fn isWeight(v: []const u8) bool {
    if (num(v)) |n| return n.percent;
    return v.len > 5 and same(v[0..5], "calc(");
}
fn mixStop(raw: []const u8, depth: u8) Fault!MixStop {
    const p = try parts(raw);
    if (p.commas or p.slash_before != null or p.len == 0 or p.len > 2) return error.Invalid;
    const weight_token = if (p.len == 2)
        (if (isWeight(p.components[0])) p.components[0] else if (isWeight(p.components[1])) p.components[1] else return error.Invalid)
    else
        null;
    var weight: ?Component = null;
    if (weight_token) |t| {
        const c = try component(t);
        if (kind(c) != .percent) return error.Invalid;
        if (c == .literal and (c.literal.v < 0 or c.literal.v > 100)) return error.Invalid;
        weight = c;
    }
    const paint = p.components[if (p.len == 2 and isWeight(p.components[0])) 1 else 0];
    var canonical: Serial = .{};
    try parse(&canonical, paint, null, depth + 1);
    return .{ .raw = paint, .serialized = canonical, .weight = weight };
}
fn numericWeight(c: ?Component, context: ?Context) Fault!?f64 {
    const v = c orelse return null;
    const w = try pick(v, context);
    return bound(w.v, 0, 100) / 100;
}
fn sampleSrgb(out: *Serial, v: RGBA) Fault!void {
    try out.add("color(srgb");
    for (v.channels) |maybe| {
        try out.add(" ");
        if (maybe) |c| try out.numeric(c) else try out.add("none");
    }
    if (v.a != 1) {
        try out.add(" / ");
        if (v.a) |a| try out.numeric(a) else try out.add("none");
    }
    try out.add(")");
}
const Mix = struct {
    space: []const u8,
    direction: []const u8,
    stops: [16]MixStop,
    count: usize,
};

fn mixInput(body: []const u8, depth: u8) Fault!Mix {
    var p = try parts(body);
    if (p.len == 0 or p.slash_before != null) return error.Invalid;
    if (!p.commas) {
        p.len = 1;
        p.components[0] = trim(body);
    }
    var args: Mix = .{ .space = "oklab", .direction = "shorter", .count = undefined, .stops = undefined };
    var start: usize = 0;
    const head = try parts(p.components[0]);
    if (head.len > 0 and same(head.components[0], "in")) {
        start = 1;
        if (head.len != 2 and head.len != 4) return error.Invalid;
        args.space = head.components[1];
        const polar = words(args.space, "hsl hwb lch oklch");
        if (!(polar or words(args.space, space_names) or words(args.space, "lab oklab"))) return error.Invalid;
        if (head.len == 4) {
            if (!polar or !same(head.components[3], "hue") or !words(head.components[2], "shorter longer increasing decreasing")) return error.Invalid;
            args.direction = head.components[2];
        }
        if (same(args.space, "xyz")) args.space = "xyz-d65";
    }
    args.count = p.len - start;
    if (args.count == 0) return error.Invalid;
    for (p.components[start..p.len], args.stops[0..args.count]) |color, *stop| stop.* = try mixStop(color, depth);
    // The pinned Chromium build does not expose the draft variadic form.
    if (args.count != 2) return error.Unsupported;
    return args;
}

fn computeMix(args: Mix, ctx: Context, depth: u8) Fault!ColorData {
    const space = try Space.get(args.space);
    var weights: [16]f64 = @splat(0);
    var sum: f64 = 0;
    var missing: usize = 0;
    for (args.stops[0..args.count], weights[0..args.count]) |stop, *w| {
        w.* = (try numericWeight(stop.weight, ctx)) orelse {
            missing += 1;
            continue;
        };
        sum += w.*;
    }
    const fill = if (missing != 0) @max(0, 1 - sum) / @as(f64, @floatFromInt(missing)) else 0;
    const total = sum + fill * @as(f64, @floatFromInt(missing));
    const factor = @min(1, total);
    const uniform = 1 / @as(f64, @floatFromInt(args.count));
    for (args.stops[0..args.count], weights[0..args.count]) |stop, *w| {
        if (stop.weight == null) w.* = fill;
        w.* = if (total == 0) uniform else w.* / total;
    }
    var first = try parseData(args.stops[0].raw, ctx, depth + 1);
    if (args.count == 2 and (space == .hsl or space == .hwb) and (weights[0] == 0 or weights[1] == 0) and same(args.direction, "shorter")) {
        // Complete endpoints that require no borrowing can convert directly
        // into the serialized space without a numerically lossy hue roundtrip.
        const second = try parseData(args.stops[1].raw, ctx, depth + 1);
        var complete = first.value.a != null and second.value.a != null;
        for (first.value.channels, second.value.channels) |a, b| complete = complete and a != null and b != null;
        if (complete) {
            var winner = try (if (weights[0] == 0) second else first).convert(.{ .rgb = .srgb }, false);
            winner.value.a = winner.value.a.? * factor;
            return winner;
        }
    }
    first = try first.convert(space, true);
    var combined = first;
    var used = weights[0];
    for (args.stops[1..args.count], weights[1..args.count]) |stop, weight| {
        const next = try (try parseData(stop.raw, ctx, depth + 1)).convert(space, true);
        combined.value = interpolate(combined.value, next.value, if (used + weight == 0) 0.5 else weight / (used + weight), space.hueIndex(), args.direction);
        used += weight;
    }
    if (combined.value.a) |alpha| combined.value.a = alpha * factor;
    return combined;
}

fn interpolate(x: RGBA, y: RGBA, w: f64, hue_idx: ?usize, direction: []const u8) RGBA {
    const a = x.a orelse y.a orelse 1;
    const b = y.a orelse x.a orelse 1;
    const alpha = a * (1 - w) + b * w;
    var result: RGBA = .{ .channels = @splat(null), .a = if (x.a == null and y.a == null) null else alpha };
    for (x.channels, y.channels, &result.channels, 0..) |left, right, *out, i| {
        if (left == null and right == null) continue;
        var l = left orelse right.?;
        var r = right orelse left.?;
        if (hue_idx == i) {
            const delta = r - l;
            if (same(direction, "shorter")) {
                if (delta > 180) l += 360 else if (delta < -180) r += 360;
            } else if (same(direction, "longer")) {
                if (delta > 0 and delta < 180) l += 360 else if (delta > -180 and delta <= 0) r += 360;
            } else if (same(direction, "increasing")) {
                if (r < l) r += 360;
            } else if (same(direction, "decreasing")) {
                if (l < r) l += 360;
            }
            out.* = hue(l * (1 - w) + r * w);
        } else {
            out.* = if (alpha == 0) 0 else (l * a * (1 - w) + r * b * w) / alpha;
        }
    }
    return result;
}

fn sample(out: *Serial, data: ColorData) Fault!void {
    var d = data;
    if (d.space == .hsl or d.space == .hwb) {
        var complete = d.value.a != null;
        for (d.value.channels) |c| complete = complete and c != null;
        if (complete) d = try d.convert(.{ .rgb = .srgb }, false);
    }
    const name = switch (d.space) {
        .rgb => |space| @tagName(space),
        else => @tagName(d.space),
    };
    if (d.space == .rgb) {
        try out.add("color(");
        try out.add(name);
        try out.add(" ");
    } else {
        try out.add(name);
        try out.add("(");
    }
    for (d.value.channels, 0..) |maybe, i| {
        if (i != 0) try out.add(" ");
        if (maybe) |c| {
            try out.numeric(c);
            if ((d.space == .hsl or d.space == .hwb) and i != 0) try out.add("%");
        } else try out.add("none");
    }
    if (d.value.a != 1) {
        try out.add(" / ");
        if (d.value.a) |a| try out.numeric(a) else try out.add("none");
    }
    return out.add(")");
}

fn mix(out: *Serial, body: []const u8, context: ?Context, depth: u8) Fault!void {
    const args = try mixInput(body, depth);
    if (context) |ctx| return sample(out, try computeMix(args, ctx, depth));
    try out.add("color-mix(");
    if (!same(args.space, "oklab")) {
        try out.add("in ");
        try lower(out, args.space);
        if (!same(args.direction, "shorter")) {
            try out.add(" ");
            try lower(out, args.direction);
            try out.add(" hue");
        }
        try out.add(", ");
    }
    var sum: f64 = 0;
    var omitted: usize = 0;
    var dynamic = false;
    var effective: [16]f64 = undefined;
    for (args.stops[0..args.count], effective[0..args.count]) |stop, *w| {
        w.* = 0;
        if (stop.weight) |c| {
            if (c == .calc) dynamic = true else {
                w.* = c.literal.v;
                sum += w.*;
            }
        } else omitted += 1;
    }
    const default = 100 / @as(f64, @floatFromInt(args.count));
    const fill = if (omitted == 0) 0 else @max(0, 100 - sum) / @as(f64, @floatFromInt(omitted));
    var all_default = !dynamic;
    for (args.stops[0..args.count], effective[0..args.count]) |stop, *w| {
        if (stop.weight == null) w.* = fill;
        all_default = all_default and @abs(w.* - default) <= 0.0000005;
    }
    for (args.stops[0..args.count], effective[0..args.count], 0..) |stop, w, i| {
        if (i != 0) try out.add(", ");
        try out.add(stop.serialized.slice());
        if (all_default) continue;
        if (stop.weight == null and dynamic) continue;
        try out.add(" ");
        if (stop.weight != null and stop.weight.? == .calc) try expr(out, stop.weight.?.calc) else try scalar(out, .{ .v = w, .kind = .percent });
    }
    return out.add(")");
}

test "real sRGB premultiplied mixing preserves missing alpha, opacity scale and endpoints" {
    var result = computed("color-mix(in srgb, rgb(0 255 0 / .5), rgb(0 255 0 / none))", .{});
    try std.testing.expectEqualStrings("color(srgb 0 1 0 / 0.5)", result.valid.slice());
    result = computed("color-mix(in srgb, red 40%, blue 40%)", .{});
    try std.testing.expectEqualStrings("color(srgb 0.5 0 0.5 / 0.8)", result.valid.slice());
    result = computed("color-mix(in hsl, color(display-p3 0 1 0) 100%, black 0%)", .{});
    try std.testing.expect(std.mem.startsWith(u8, result.valid.slice(), "color(srgb -0.51"));
    try std.testing.expect(specified("color-mix(in srgb longer hue, red, blue)") == .invalid);
    try std.testing.expect(specified("color-mix(in srgb, -1% red, blue)") == .invalid);
}

/// Native SDR paint gate. Refuse unresolved contextual colors, transparency
/// and out-of-gamut colors instead of silently clipping or losing alpha.
pub fn isPaintFunction(raw: []const u8) bool {
    if (same(raw, "currentcolor")) return true;
    const open = std.mem.indexOfScalar(u8, raw, '(') orelse return false;
    const name = raw[0..open];
    return words(name, "color-mix contrast-color alpha light-dark") or (modeOf(name) != null and raw.len > open + 1 and relativeBody(raw[open + 1 ..]));
}

pub fn paintFunction(raw: []const u8) ?[3]u8 {
    return paintFunctionWithContext(raw, .{});
}

pub fn paintFunctionWithContext(raw: []const u8, context: Context) ?[3]u8 {
    if (!isPaintFunction(raw)) return null;
    const rgba = usedSdr(trim(raw), context) orelse return null;
    if (rgba[3] != 1) return null;
    return .{ quantize(rgba[0]), quantize(rgba[1]), quantize(rgba[2]) };
}

/// Invisible foreground must have exact zero alpha before paint quantization.
pub fn invisibleText(raw: []const u8, context: Context) ?[3]u8 {
    const value = parseData(trim(raw), context, 0) catch return null;
    if (value.value.a != 0) return null;
    const samples = value.convert(.{ .rgb = .srgb }, false) catch return null;
    var rgb: [3]u8 = undefined;
    for (samples.value.channels, &rgb) |c, *out| {
        const v = c orelse return null;
        if (!std.math.isFinite(v) or v < -0.00005 or v > 1.00005) return null;
        out.* = quantize(v);
    }
    return rgb;
}

fn quantize(v: f64) u8 {
    return @intFromFloat(@round(bound(v, 0, 1) * 255));
}

fn usedSdr(raw: []const u8, context: Context) ?[4]f64 {
    const value = parseData(raw, context, 0) catch return null;
    const alpha = value.value.a orelse return null;
    if (!std.math.isFinite(alpha) or alpha < 0 or alpha > 1) return null;
    if (alpha == 0) return @splat(0);
    for (value.value.channels) |c| if (c == null) return null;
    const samples = value.convert(.{ .rgb = .srgb }, false) catch return null;
    var result: [4]f64 = .{ 0, 0, 0, alpha };
    for (samples.value.channels, result[0..3]) |c, *b| {
        const v = c orelse return null;
        if (!std.math.isFinite(v) or v < -0.00005 or v > 1.00005) return null;
        b.* = bound(v, 0, 1);
    }
    return result;
}

/// Bounded solid background sample. Text, borders, gamut mapping, root
/// backgrounds and blend modes are not admitted by this entry point.
pub fn paintSdrSample(raw: []const u8, context: Context) ?[4]u8 {
    const rgba = usedSdr(trim(raw), context) orelse return null;
    return .{ quantize(rgba[0]), quantize(rgba[1]), quantize(rgba[2]), quantize(rgba[3]) };
}

/// Unquantized color for interpolation before the final device-space conversion.
pub fn paintSdrUnquantized(raw: []const u8, context: Context) ?[4]f64 {
    return usedSdr(trim(raw), context);
}

/// Bounded solid background sample.
pub const paintSolidBackground = paintSdrSample;

test "wide-gamut and polar mixing use typed components rather than clipped RGB" {
    var result = computed("color-mix(in hsl longer hue, hsl(40deg 50% 50%), hsl(60deg 50% 50%))", .{});
    try std.testing.expectEqualStrings("color(srgb 0.25 0.333333 0.75)", result.valid.slice());
    result = computed("color-mix(in srgb-linear, #000, #fff)", .{});
    try std.testing.expectEqualStrings("color(srgb-linear 0.5 0.5 0.5)", result.valid.slice());
    result = computed("color-mix(in display-p3, color(display-p3 1 0 0), color(display-p3 0 0 1))", .{});
    try std.testing.expectEqualStrings("color(display-p3 0.5 0 0.5)", result.valid.slice());
    try std.testing.expectEqual(@as(?[3]u8, .{ 188, 188, 188 }), paintFunction("color-mix(in srgb-linear, black, white)"));
    try std.testing.expectEqual(@as(?[3]u8, null), paintFunction("color-mix(in display-p3, color(display-p3 1 0 0), color(display-p3 1 0 0))"));
    try std.testing.expectEqual(@as(?[3]u8, null), paintFunction("color-mix(in srgb, red 10%, blue 10%)"));
}

test "nested relative components, alpha and selected contrast are computed" {
    var result = computed("rgb(from alpha(from #336699 / .5) calc(r * 2) g b / alpha)", .{});
    try std.testing.expectEqualStrings("color(srgb 0.4 0.4 0.6 / 0.5)", result.valid.slice());
    result = computed("alpha(from color-mix(in srgb, red, blue) / 20%)", .{});
    try std.testing.expectEqualStrings("color(srgb 0.5 0 0.5 / 0.2)", result.valid.slice());
    try std.testing.expectEqual(@as(?[3]u8, @splat(255)), paintFunction("contrast-color(#757575)"));
    try std.testing.expectEqual(@as(?[3]u8, @splat(0)), paintFunction("contrast-color(#767676)"));
    try std.testing.expectEqual(@as(?[3]u8, @splat(255)), paintFunction("contrast-color(contrast-color(white))"));
    try std.testing.expectEqual(@as(?[3]u8, null), paintFunction("contrast-color(currentcolor)"));
    try std.testing.expect(specified("alpha(from red / 1deg)") == .invalid);
}

test "specified relative alpha retains a bounded direct custom property without inventing its value" {
    const pending = specified("alpha(from red / VAR( --a ))");
    try std.testing.expect(pending == .valid);
    try std.testing.expectEqualStrings("alpha(from red / var(--a))", pending.valid.slice());
    try std.testing.expect(computed("alpha(from red / var(--a))", .{}) == .unsupported);
    try std.testing.expect(specified("alpha(from red / var(notaCustomProperty))") == .unsupported);
}

test "light-dark is a computed color, not a serialized paint substitute" {
    const source = "light-dark(currentColor, color-mix(in srgb, green, green))";
    try std.testing.expect(isPaintFunction(source));
    try std.testing.expectEqual(@as(?[3]u8, .{ 102, 51, 153 }), paintFunctionWithContext(source, .{ .scheme = .light, .current = "rebeccapurple" }));
    try std.testing.expectEqual(@as(?[3]u8, .{ 0, 128, 0 }), paintFunctionWithContext(source, .{ .scheme = .dark, .current = "rebeccapurple" }));
    try std.testing.expectEqual(@as(?[3]u8, null), paintFunctionWithContext(source, .{ .scheme = .light }));
    try std.testing.expectEqual(@as(?[3]u8, null), paintFunctionWithContext("light-dark(green, nonsense)", .{ .scheme = .light }));
    try std.testing.expectEqual(@as(?[3]u8, null), paintFunctionWithContext("light-dark(green, blue)", .{}));
}

// Device paint, not CSSOM serialization: retain extended RGB and fractional
// alpha until the exact target and prior paint sample have been bound.
pub const OpaqueSdrSourceOver = struct {
    extended_srgb: [3]f64,
    alpha: f64,

    pub fn sample(self: OpaqueSdrSourceOver, backdrop: [3]u8, coverage: u16) ?[3]u8 {
        if (!std.math.isFinite(self.alpha) or self.alpha < 0 or self.alpha > 1) return null;
        const weight = @as(f32, @floatCast(self.alpha)) * (@as(f32, @floatFromInt(coverage)) / 65535);
        var out: [3]u8 = undefined;
        for (self.extended_srgb, backdrop, &out) |source, dest, *pixel| {
            if (!std.math.isFinite(source)) return null;
            // Destination is the named opaque device; CSS extended ink
            // remains high precision through premultiplication. Premultiplied
            // device channels saturate before blending and rounding once.
            const previous: f32 = @floatFromInt(dest);
            pixel.* = @intFromFloat(@round(std.math.clamp(previous * (1 - weight) + 255 * std.math.clamp(@as(f32, @floatCast(source)) * weight, 0, 1), 0, 255)));
        }
        return out;
    }
};

pub fn resolveOpaqueSdrSourceOver(raw: []const u8, context: Context) ?OpaqueSdrSourceOver {
    const value = parseData(raw, context, 0) catch return null;
    const alpha = value.value.a orelse return null;
    if (!std.math.isFinite(alpha) or alpha < 0 or alpha > 1) return null;
    if (alpha == 0) return .{ .extended_srgb = @splat(0), .alpha = 0 };
    for (value.value.channels) |c| if (c == null) return null;
    const converted = value.convert(.{ .rgb = .srgb }, false) catch return null;
    var result: OpaqueSdrSourceOver = .{ .extended_srgb = undefined, .alpha = alpha };
    for (converted.value.channels, &result.extended_srgb) |c, *channel| {
        channel.* = c orelse return null;
        if (!std.math.isFinite(channel.*) or @abs(channel.*) > 16) return null;
    }
    return result;
}

test "typed background source over keeps fractional alpha and actual opaque samples" {
    const bg = resolveOpaqueSdrSourceOver("color-mix(in oklab, lab(70.687% -23.6078 -45.9483) 10%, transparent)", .{}).?;
    try std.testing.expect(bg.extended_srgb[2] > 1);
    try std.testing.expectEqual(@as([3]u8, .{ 0, 19, 26 }), bg.sample(.{ 0, 0, 0 }, 65535).?);
    try std.testing.expectEqual(@as([3]u8, .{ 230, 248, 255 }), bg.sample(.{ 255, 255, 255 }, 65535).?);
    try std.testing.expectEqual(@as([3]u8, .{ 15, 57, 106 }), bg.sample(.{ 17, 43, 89 }, 65535).?);
    try std.testing.expectEqual(@as([3]u8, .{ 32, 55, 76 }), bg.sample(.{ 36, 40, 56 }, 65535).?);
    try std.testing.expectEqual(@as([3]u8, .{ 0, 248, 255 }), bg.sample(.{ 0, 255, 255 }, 65535).?);
    try std.testing.expectEqual(@as([3]u8, .{ 230, 19, 255 }), bg.sample(.{ 255, 0, 255 }, 65535).?);
    try std.testing.expectEqual(@as([3]u8, .{ 215, 176, 90 }), bg.sample(.{ 239, 175, 71 }, 65535).?);
    try std.testing.expectEqual(@as([3]u8, .{ 114, 133, 140 }), bg.sample(.{ 127, 127, 127 }, 65535).?);
    try std.testing.expectEqual(@as([3]u8, .{ 1, 21, 28 }), bg.sample(.{ 1, 2, 3 }, 65535).?);
    try std.testing.expectEqual(@as([3]u8, .{ 221, 244, 253 }), bg.sample(.{ 245, 250, 253 }, 65535).?);
    try std.testing.expectEqual(@as([3]u8, .{ 18, 109, 42 }), bg.sample(.{ 20, 100, 18 }, 65535).?);
    try std.testing.expectEqual(@as([3]u8, .{ 12, 34, 56 }), bg.sample(.{ 12, 34, 56 }, 0).?);
    try std.testing.expectEqual(@as(?[3]u8, null), (OpaqueSdrSourceOver{ .alpha = 1.1, .extended_srgb = @splat(0) }).sample(@splat(0), 65535));
}

/// A fully resolved bounded perceptual color, not a device sample. The
/// original interpolation space and straight alpha survive until the
/// caller has an explicit target surface. Missing channels are not filled.
pub const WideInk = struct {
    pub const ColorSpace = enum { lab, oklab };
    space: ColorSpace,
    components: [3]f64,
    alpha: f64,

    pub fn computed(self: WideInk) ?Serial {
        if (!self.valid()) return null;
        const space: Space = switch (self.space) {
            .lab => .lab,
            .oklab => .oklab,
        };
        var text: Serial = .{};
        sample(&text, .{ .space = space, .value = .{ .channels = .{ self.components[0], self.components[1], self.components[2] }, .a = self.alpha } }) catch return null;
        return text;
    }

    /// Named opaque SDR target only. Conversion remains extended until
    /// the shared source-over operation combines prior pixels and coverage.
    pub fn opaqueSdrSourceOver(self: WideInk) ?OpaqueSdrSourceOver {
        if (!self.valid()) return null;
        const linear = switch (self.space) {
            .lab => Absolute.labToLinearSrgb(self.components),
            .oklab => Absolute.okLabToLinearSrgb(self.components),
        };
        var rgb: [3]f64 = undefined;
        for (linear, &rgb) |v, *c| {
            c.* = Absolute.encodeExtendedSrgb(v);
            if (!std.math.isFinite(c.*) or @abs(c.*) > 16) return null;
        }
        return .{ .extended_srgb = rgb, .alpha = self.alpha };
    }

    fn valid(self: WideInk) bool {
        if (!std.math.isFinite(self.alpha) or self.alpha < 0 or self.alpha > 1) return false;
        const max_l: f64 = if (self.space == .lab) 100 else 1;
        const max_c: f64 = if (self.space == .lab) 125 else 0.4;
        return std.math.isFinite(self.components[0]) and self.components[0] >= 0 and self.components[0] <= max_l and
            std.math.isFinite(self.components[1]) and @abs(self.components[1]) <= max_c and
            std.math.isFinite(self.components[2]) and @abs(self.components[2]) <= max_c;
    }
};

/// The CSS value parser performs variable and interpolation rules once;
/// do not use CSSOM's rounded string as an intermediate paint value.
pub fn resolveWideInk(raw: []const u8, context: Context) ?WideInk {
    const v = parseData(trim(raw), context, 0) catch return null;
    const paint: WideInk = .{
        .space = switch (v.space) {
            .lab => .lab,
            .oklab => .oklab,
            else => return null,
        },
        .components = .{ v.value.channels[0] orelse return null, v.value.channels[1] orelse return null, v.value.channels[2] orelse return null },
        .alpha = v.value.a orelse return null,
    };
    return if (paint.valid()) paint else null;
}

test "wide highlight keeps source space and alpha until the opaque target" {
    const border = resolveWideInk("lab(70.687% -23.6078 -45.9483)", .{}).?;
    const background = resolveWideInk("color-mix(in oklab, lab(80.3307% -20.2945 -31.385) 15%, transparent)", .{}).?;
    var ser = border.computed().?;
    try std.testing.expectEqualStrings("lab(70.687 -23.6078 -45.9483)", ser.slice());
    ser = background.computed().?;
    try std.testing.expect(std.mem.startsWith(u8, ser.slice(), "oklab("));
    try std.testing.expectEqual(WideInk.ColorSpace.oklab, background.space);
    try std.testing.expectApproxEqAbs(@as(f64, 0.15), background.alpha, 1e-15);
    const device = background.opaqueSdrSourceOver().?;
    try std.testing.expect(device.extended_srgb[2] > 1);
    const backdrop: [3]u8 = .{ 28, 32, 42 };
    const swatch = device.sample(backdrop, 65535).?;
    try std.testing.expectEqual(@as([3]u8, .{ 41, 59, 74 }), swatch);
    const edge = border.opaqueSdrSourceOver().?.sample(swatch, 65535).?;
    try std.testing.expectEqual(@as([3]u8, .{ 0, 188, 255 }), edge);
    try std.testing.expectEqual(backdrop, device.sample(backdrop, 0).?);
    const quart = resolveWideInk("lab(70 20 30 / 25%)", .{}).?;
    try std.testing.expectEqual(@as(f64, 0.25), quart.alpha);
    const zero = resolveWideInk("lab(70 20 30 / 0)", .{}).?;
    try std.testing.expectEqual(backdrop, zero.opaqueSdrSourceOver().?.sample(backdrop, 65535).?);
    for ([_][]const u8{ "lab(none 0 0)", "oklab(.5 0 0 / none)", "lab(50 999 1)", "color(display-p3 1 0 0)", "lab(50 NaN 0)", "nonsense" }) |bad|
        try std.testing.expectEqual(@as(?WideInk, null), resolveWideInk(bad, .{}));
}
