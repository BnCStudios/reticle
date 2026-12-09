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
            if (!self.take(')') or !length(a.kind) or !length(b.kind)) return error.Unsupported;
            return .{ .value = .{ .v = 0 }, .sign = .{ .a = a, .b = b }, .constant = false };
        }
        if (self.ch() == '(') return error.Unsupported;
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
    if (raw.len >= 5 and same(raw[0..5], "calc(")) {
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
    const first_start = trim(body);
    if (first_start.len > 4 and same(first_start[0..4], "from") and
        std.mem.indexOfScalar(u8, ws, first_start[4]) != null) return error.Unsupported;
    const source = try parts(body);
    const wide = mode == .color or mode == .lab or mode == .lch or mode == .oklab or mode == .oklch;
    if (source.commas and (wide or mode == .hwb)) return error.Invalid;
    var start: usize = 0;
    var encoding: []const u8 = "";
    if (source.len > 0 and same(source.components[0], "from")) return error.Unsupported;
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
        if (modeOf(name)) |m| return fnColor(out, m, body, context);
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
        if (words(name, "var env attr color-layers contrast-color device-cmyk alpha")) return error.Unsupported;
        return error.Invalid;
    }
    var decoded: [128]u8 = undefined;
    const keyword = try decodedName(text, &decoded);
    const css_wide = words(keyword, "inherit initial unset revert revert-layer revert-rule");
    if (css_wide) {
        if (context != null or depth != 0) return error.Unsupported;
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
    try std.testing.expect(specified("rgb(from red r g b)") == .unsupported);
    try std.testing.expect(computed("currentcolor", .{}) == .unsupported);
}

const RGBA = struct { channels: [3]?f64, a: ?f64 };

fn toSrgb(raw: []const u8, context: Context, depth: u8) Fault!RGBA {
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
        return .{ .channels = .{ values[0], values[1], values[2] }, .a = values[3] };
    }
    const open = std.mem.indexOfScalar(u8, text, '(') orelse {
        var key_buf: [128]u8 = undefined;
        const keyword = try decodedName(text, &key_buf);
        if (same(keyword, "currentcolor")) {
            var ctx = context;
            ctx.current = null;
            return toSrgb(context.current orelse return error.Unsupported, ctx, depth + 1);
        }
        if (same(keyword, "transparent")) return .{ .channels = @splat(0), .a = 0 };
        if (named.lookup(keyword)) |rgb| {
            return .{ .channels = .{
                @as(f64, @floatFromInt((rgb >> 16) & 255)) / 255,
                @as(f64, @floatFromInt((rgb >> 8) & 255)) / 255,
                @as(f64, @floatFromInt(rgb & 255)) / 255,
            }, .a = 1 };
        }
        return error.Unsupported;
    };
    if (text[text.len - 1] != ')') return error.Invalid;
    const mode = modeOf(text[0..open]) orelse return error.Unsupported;
    const p = try parts(text[open + 1 .. text.len - 1]);
    const skip: usize = if (mode == .color) 1 else 0;
    if (p.len != skip + 3 and p.len != skip + 4) return error.Invalid;
    var v: [3]?f64 = undefined;
    for (&v, 0..) |*target, i| {
        const c = try component(p.components[skip + i]);
        if (c == .missing) target.* = null else target.* = normalize(mode, i, try pick(c, context));
    }
    const a: ?f64 = out: {
        if (p.len == skip + 3) break :out 1;
        const c = try component(p.components[skip + 3]);
        break :out if (c == .missing) null else normalize(mode, 3, try pick(c, context));
    };
    if (mode == .rgb) {
        for (&v) |*val| if (val.*) |existing| {
            val.* = existing / 255;
        };
        return .{ .channels = v, .a = a };
    }
    if (mode == .color and same(p.components[0], "srgb")) return .{ .channels = v, .a = a };
    if (mode == .hsl or mode == .hwb) {
        if (v[0] == null or v[1] == null or v[2] == null) return error.Unsupported;
        var combined = polarRGB(mode, .{ v[0].?, v[1].?, v[2].? });
        for (&combined) |*c| c.* /= 255;
        return .{ .channels = .{ combined[0], combined[1], combined[2] }, .a = a };
    }
    const is_lch = mode == .lch or mode == .oklch;
    if (v[0] == null) return error.Unsupported;
    // A missing angle is powerless when the resolved chroma is zero. None
    // channels mapped between different named spaces need general analogous
    // component tracking, except this exact powerless origin.
    if (is_lch and v[0].? == 0 and v[1] == null and v[2] == null)
        return .{ .channels = @splat(0), .a = a };
    if (v[1] == null or v[2] == null) return error.Unsupported;
    var channels: [3]f64 = .{ v[0].?, v[1].?, v[2].? };
    if (is_lch) {
        const rad = channels[2] * (std.math.pi / 180.0);
        const chroma = channels[1];
        channels[1] = chroma * @cos(rad);
        channels[2] = chroma * @sin(rad);
    }
    const lin = switch (mode) {
        .lab, .lch => Absolute.labToLinearSrgb(channels),
        .oklab, .oklch => Absolute.okLabToLinearSrgb(channels),
        .color => convert: {
            const resolved = for (std.enums.values(Absolute.Space)) |space| {
                if (same(@tagName(space), p.components[0])) break space;
            } else return error.Unsupported;
            break :convert Absolute.toLinearSrgb(resolved, channels);
        },
        else => unreachable,
    };
    for (lin, &v) |c, *result| {
        if (!std.math.isFinite(c)) return error.Unsupported;
        result.* = Absolute.encodeExtendedSrgb(c);
    }
    return .{ .channels = v, .a = a };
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
fn mix(out: *Serial, body: []const u8, context: ?Context, depth: u8) Fault!void {
    const p = try parts(body);
    if (!p.commas or p.len == 0 or p.slash_before != null) return error.Invalid;
    var space: []const u8 = "oklab";
    var direction: []const u8 = "shorter";
    var start: usize = 0;
    const head = try parts(p.components[0]);
    if (head.len > 0 and same(head.components[0], "in")) {
        start = 1;
        if (head.len != 2 and head.len != 4) return error.Invalid;
        space = head.components[1];
        const polar = words(space, "hsl hwb lch oklch");
        if (!(polar or words(space, space_names) or words(space, "lab oklab"))) return error.Invalid;
        if (head.len == 4) {
            if (!polar or !same(head.components[3], "hue") or !words(head.components[2], "shorter longer increasing decreasing")) return error.Invalid;
            direction = head.components[2];
        }
        if (same(space, "xyz")) space = "xyz-d65";
    }
    var stops: [16]MixStop = undefined;
    const count = p.len - start;
    for (p.components[start..p.len], stops[0..count]) |color, *stop| stop.* = try mixStop(color, depth);
    if (count != 2) return error.Unsupported;
    if (context) |ctx| {
        var weights: [2]f64 = .{ 0.5, 0.5 };
        const a = try numericWeight(stops[0].weight, ctx);
        const b = try numericWeight(stops[1].weight, ctx);
        if (a) |w| weights[0] = w else if (b) |w| {
            weights[0] = 1 - w;
        }
        if (b) |w| weights[1] = w else if (a) |w| {
            weights[1] = 1 - w;
        }
        const total = weights[0] + weights[1];
        const alpha_scale = @min(1, total);
        if (total != 0) {
            weights[0] /= total;
            weights[1] /= total;
        } else {
            weights = @splat(0.5);
        }
        const ca = try toSrgb(stops[0].raw, ctx, depth + 1);
        const cb = try toSrgb(stops[1].raw, ctx, depth + 1);
        if (!same(space, "srgb")) {
            // Complete endpoints are invariant under a zero weight mix in
            // the hue models. Actual hue interpolation is a separate lane.
            if (!words(space, "hsl hwb") or !same(direction, "shorter") or (weights[0] != 0 and weights[1] != 0)) return error.Unsupported;
            var winner = if (weights[1] == 0) ca else cb;
            for (winner.channels) |c| if (c == null) return error.Unsupported;
            winner.a = (winner.a orelse return error.Unsupported) * alpha_scale;
            return sampleSrgb(out, winner);
        }
        const left_a = ca.a orelse cb.a orelse 1;
        const right_a = cb.a orelse ca.a orelse 1;
        const mixed_alpha = weights[0] * left_a + weights[1] * right_a;
        var merged: RGBA = .{ .channels = @splat(null), .a = if (ca.a == null and cb.a == null) null else mixed_alpha * alpha_scale };
        for (ca.channels, cb.channels, &merged.channels) |left, right, *c| {
            if (left == null and right == null) continue;
            const lc = left orelse right.?;
            const rc = right orelse left.?;
            c.* = if (mixed_alpha == 0) lc * weights[0] + rc * weights[1] else (lc * weights[0] * left_a + rc * weights[1] * right_a) / mixed_alpha;
        }
        return sampleSrgb(out, merged);
    }
    try out.add("color-mix(");
    if (!same(space, "oklab")) {
        try out.add("in ");
        try lower(out, space);
        if (!same(direction, "shorter")) {
            try out.add(" ");
            try lower(out, direction);
            try out.add(" hue");
        }
        try out.add(", ");
    }
    const x = stops[0].weight;
    const y = stops[1].weight;
    const x_default = x == null or (x.? == .literal and x.?.literal.v == 50);
    const y_default = y == null or (y.? == .literal and y.?.literal.v == 50);
    for (stops[0..2], 0..) |stop, i| {
        if (i == 1) try out.add(", ");
        try out.add(stop.serialized.slice());
        if (x_default and y_default) continue;
        if (stop.weight) |c| {
            try out.add(" ");
            if (c == .calc) try expr(out, c.calc) else try scalar(out, c.literal);
        }
    }
    try out.add(")");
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
