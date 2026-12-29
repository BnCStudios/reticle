const std = @import("std");
const trig = @import("trig.zig");

pub const Point = struct {
    x: f32,
    y: f32,
};

/// The length of a vector. Squares that do not fit into single precision, and
/// those that vanish in it, are taken in double.
pub fn length(dx: f32, dy: f32) f32 {
    const square = dx * dx + dy * dy;
    if (square >= std.math.floatMin(f32) and std.math.isFinite(square)) return @sqrt(square);
    const x: f64 = dx;
    const y: f64 = dy;
    return @floatCast(@sqrt(x * x + y * y));
}

/// The direction of a vector as one of length one, or null if it has none.
pub fn direction(dx: f32, dy: f32) ?Point {
    const x: f64 = dx;
    const y: f64 = dy;
    const len = @sqrt(x * x + y * y);
    if (!(len > 0.0 and std.math.isFinite(len))) return null;
    return .{ .x = @floatCast(x / len), .y = @floatCast(y / len) };
}

/// 2D affine matrix representing:
/// | a c e |
/// | b d f |
/// | 0 0 1 |
pub const Matrix = struct {
    a: f32 = 1.0,
    b: f32 = 0.0,
    c: f32 = 0.0,
    d: f32 = 1.0,
    e: f32 = 0.0,
    f: f32 = 0.0,

    pub const identity: Matrix = .{};

    pub fn multiply(self: Matrix, other: Matrix) Matrix {
        return .{
            .a = self.a * other.a + self.c * other.b,
            .b = self.b * other.a + self.d * other.b,
            .c = self.a * other.c + self.c * other.d,
            .d = self.b * other.c + self.d * other.d,
            .e = self.a * other.e + self.c * other.f + self.e,
            .f = self.b * other.e + self.d * other.f + self.f,
        };
    }

    pub fn apply(self: Matrix, p: Point) Point {
        return .{
            .x = self.a * p.x + self.c * p.y + self.e,
            .y = self.b * p.x + self.d * p.y + self.f,
        };
    }

    pub fn inverse(self: Matrix) ?Matrix {
        const det = self.a * self.d - self.b * self.c;
        // Tiny and huge scales, whose products do not fit.
        if (!(@abs(det) >= 1e-12 and std.math.isFinite(det))) return self.inverseWide();
        const inv = 1.0 / det;
        return .{
            .a = self.d * inv,
            .b = -self.b * inv,
            .c = -self.c * inv,
            .d = self.a * inv,
            .e = (self.c * self.f - self.d * self.e) * inv,
            .f = (self.b * self.e - self.a * self.f) * inv,
        };
    }

    fn inverseWide(self: Matrix) ?Matrix {
        const a: f64 = self.a;
        const b: f64 = self.b;
        const c: f64 = self.c;
        const d: f64 = self.d;
        const e: f64 = self.e;
        const f: f64 = self.f;
        const det = a * d - b * c;
        if (det == 0.0) return null;
        const out: Matrix = .{
            .a = @floatCast(d / det),
            .b = @floatCast(-b / det),
            .c = @floatCast(-c / det),
            .d = @floatCast(a / det),
            .e = @floatCast((c * f - d * e) / det),
            .f = @floatCast((b * e - a * f) / det),
        };
        for ([_]f32{ out.a, out.b, out.c, out.d, out.e, out.f }) |v| if (!std.math.isFinite(v)) return null;
        return out;
    }

    /// The most this lengthens anything: its larger singular value. Infinite or
    /// NaN if the matrix is, or if it does not fit.
    pub fn largestScale(self: Matrix) f32 {
        const a: f64 = self.a;
        const b: f64 = self.b;
        const c: f64 = self.c;
        const d: f64 = self.d;
        const first = a * a + b * b;
        const second = c * c + d * d;
        const mixed = 2.0 * (a * c + b * d);
        const spread = first - second;
        return @floatCast(@sqrt((first + second + @sqrt(spread * spread + mixed * mixed)) * 0.5));
    }

    pub fn translate(tx: f32, ty: f32) Matrix {
        return .{ .e = tx, .f = ty };
    }

    pub fn scale(sx: f32, sy: f32) Matrix {
        return .{ .a = sx, .d = sy };
    }

    pub fn rotate(deg: f32) Matrix {
        const rad = deg * (std.math.pi / 180.0);
        const cs = trig.cos(rad);
        const sn = trig.sin(rad);
        return .{ .a = cs, .b = sn, .c = -sn, .d = cs };
    }

    pub fn rotateAround(deg: f32, cx: f32, cy: f32) Matrix {
        return translate(cx, cy).multiply(rotate(deg)).multiply(translate(-cx, -cy));
    }

    pub fn skewX(deg: f32) Matrix {
        const rad = deg * (std.math.pi / 180.0);
        return .{ .c = trig.tan(rad) };
    }

    pub fn skewY(deg: f32) Matrix {
        const rad = deg * (std.math.pi / 180.0);
        return .{ .b = trig.tan(rad) };
    }

    pub fn parseList(raw: []const u8) Matrix {
        var result = Matrix.identity;
        var i: usize = 0;

        while (i < raw.len) {
            skipSep(raw, &i);
            if (i >= raw.len) break;

            const name_start = i;
            while (i < raw.len and std.ascii.isAlphabetic(raw[i])) : (i += 1) {}
            const name = raw[name_start..i];
            if (name.len == 0) {
                i += 1;
                continue;
            }

            skipWs(raw, &i);
            if (i >= raw.len or raw[i] != '(') break;
            i += 1;

            const args_start = i;
            while (i < raw.len and raw[i] != ')') : (i += 1) {}
            const args_str = raw[args_start..i];
            if (i < raw.len and raw[i] == ')') i += 1;

            var args: [6]f32 = undefined;
            const n = parseNumbers(args_str, &args);

            const m: Matrix = if (std.ascii.eqlIgnoreCase(name, "matrix") and n == 6)
                .{ .a = args[0], .b = args[1], .c = args[2], .d = args[3], .e = args[4], .f = args[5] }
            else if (std.ascii.eqlIgnoreCase(name, "translate") and n >= 1)
                translate(args[0], if (n >= 2) args[1] else 0.0)
            else if (std.ascii.eqlIgnoreCase(name, "scale") and n >= 1)
                scale(args[0], if (n >= 2) args[1] else args[0])
            else if (std.ascii.eqlIgnoreCase(name, "rotate") and n >= 1)
                if (n >= 3) rotateAround(args[0], args[1], args[2]) else rotate(args[0])
            else if (std.ascii.eqlIgnoreCase(name, "skewX") and n >= 1)
                skewX(args[0])
            else if (std.ascii.eqlIgnoreCase(name, "skewY") and n >= 1)
                skewY(args[0])
            else
                Matrix.identity;

            result = result.multiply(m);
        }

        return result;
    }
};

fn isWs(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r';
}

fn skipWs(s: []const u8, i: *usize) void {
    while (i.* < s.len and isWs(s[i.*])) : (i.* += 1) {}
}

fn skipSep(s: []const u8, i: *usize) void {
    while (i.* < s.len and (isWs(s[i.*]) or s[i.*] == ',')) : (i.* += 1) {}
}

fn parseNumbers(s: []const u8, out: *[6]f32) usize {
    var count: usize = 0;
    var i: usize = 0;
    while (i < s.len and count < 6) {
        skipSep(s, &i);
        if (i >= s.len) break;
        const start = i;
        if (s[i] == '+' or s[i] == '-') i += 1;
        while (i < s.len and std.ascii.isDigit(s[i])) : (i += 1) {}
        if (i < s.len and s[i] == '.') {
            i += 1;
            while (i < s.len and std.ascii.isDigit(s[i])) : (i += 1) {}
        }
        if (i < s.len and (s[i] == 'e' or s[i] == 'E')) {
            var look = i + 1;
            if (look < s.len and (s[look] == '+' or s[look] == '-')) look += 1;
            if (look < s.len and std.ascii.isDigit(s[look])) {
                i = look;
                while (i < s.len and std.ascii.isDigit(s[i])) : (i += 1) {}
            }
        }
        if (i == start) {
            i += 1;
            continue;
        }
        out[count] = std.fmt.parseFloat(f32, s[start..i]) catch 0.0;
        count += 1;
    }
    return count;
}
