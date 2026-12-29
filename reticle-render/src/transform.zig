const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");

pub const max_transform_ops: usize = 16;

/// 2D affine transformation matrix:
///   | a  c  e |   | x |   | a*x + c*y + e |
///   | b  d  f | * | y | = | b*x + d*y + f |
///   | 0  0  1 |   | 1 |   |       1       |
pub const Affine2D = struct {
    a: f32 = 1.0,
    b: f32 = 0.0,
    c: f32 = 0.0,
    d: f32 = 1.0,
    e: f32 = 0.0,
    f: f32 = 0.0,

    pub const identity: Affine2D = .{};

    pub fn translation(tx: f32, ty: f32) Affine2D {
        return .{ .a = 1.0, .b = 0.0, .c = 0.0, .d = 1.0, .e = tx, .f = ty };
    }

    pub fn scaling(sx: f32, sy: f32) Affine2D {
        return .{ .a = sx, .b = 0.0, .c = 0.0, .d = sy, .e = 0.0, .f = 0.0 };
    }

    pub fn rotation(rad: f32) Affine2D {
        const cs = exactly(@cos(rad));
        const sn = exactly(@sin(rad));
        return .{ .a = cs, .b = sn, .c = -sn, .d = cs, .e = 0.0, .f = 0.0 };
    }

    pub fn skew(ax: f32, ay: f32) Affine2D {
        const tx = clampTan(ax);
        const ty = clampTan(ay);
        return .{ .a = 1.0, .b = ty, .c = tx, .d = 1.0, .e = 0.0, .f = 0.0 };
    }

    pub fn multiply(lhs: Affine2D, rhs: Affine2D) Affine2D {
        return .{
            .a = lhs.a * rhs.a + lhs.c * rhs.b,
            .b = lhs.b * rhs.a + lhs.d * rhs.b,
            .c = lhs.a * rhs.c + lhs.c * rhs.d,
            .d = lhs.b * rhs.c + lhs.d * rhs.d,
            .e = lhs.a * rhs.e + lhs.c * rhs.f + lhs.e,
            .f = lhs.b * rhs.e + lhs.d * rhs.f + lhs.f,
        };
    }

    pub fn isFinite(self: Affine2D) bool {
        return std.math.isFinite(self.a) and std.math.isFinite(self.b) and
            std.math.isFinite(self.c) and std.math.isFinite(self.d) and
            std.math.isFinite(self.e) and std.math.isFinite(self.f);
    }

    pub fn isIdentity(self: Affine2D) bool {
        return @abs(self.a - 1.0) <= 1e-6 and @abs(self.b) <= 1e-6 and
            @abs(self.c) <= 1e-6 and @abs(self.d - 1.0) <= 1e-6 and
            @abs(self.e) <= 1e-6 and @abs(self.f) <= 1e-6;
    }

    pub fn determinant(self: Affine2D) f32 {
        return self.a * self.d - self.b * self.c;
    }

    pub fn invert(self: Affine2D) ?Affine2D {
        if (!self.isFinite()) return null;
        const det = self.determinant();
        if (!std.math.isFinite(det) or @abs(det) <= 1e-9) return null;
        const inv_det = 1.0 / det;
        const inv: Affine2D = .{
            .a = self.d * inv_det,
            .b = -self.b * inv_det,
            .c = -self.c * inv_det,
            .d = self.a * inv_det,
            .e = (self.c * self.f - self.d * self.e) * inv_det,
            .f = (self.b * self.e - self.a * self.f) * inv_det,
        };
        if (!inv.isFinite()) return null;
        return inv;
    }

    pub fn apply(self: Affine2D, x: f32, y: f32) struct { x: f32, y: f32 } {
        return .{
            .x = self.a * x + self.c * y + self.e,
            .y = self.b * x + self.d * y + self.f,
        };
    }

    pub fn transformRectBounds(self: Affine2D, r: layout_mod.Rect) layout_mod.Rect {
        const p0 = self.apply(r.x, r.y);
        const p1 = self.apply(r.x + r.w, r.y);
        const p2 = self.apply(r.x, r.y + r.h);
        const p3 = self.apply(r.x + r.w, r.y + r.h);

        const min_x = @min(@min(p0.x, p1.x), @min(p2.x, p3.x));
        const max_x = @max(@max(p0.x, p1.x), @max(p2.x, p3.x));
        const min_y = @min(@min(p0.y, p1.y), @min(p2.y, p3.y));
        const max_y = @max(@max(p0.y, p1.y), @max(p2.y, p3.y));

        if (!std.math.isFinite(min_x) or !std.math.isFinite(max_x) or
            !std.math.isFinite(min_y) or !std.math.isFinite(max_y))
        {
            return .{};
        }
        return .{
            .x = min_x,
            .y = min_y,
            .w = @max(0.0, max_x - min_x),
            .h = @max(0.0, max_y - min_y),
        };
    }

    pub fn approxScale(self: Affine2D) f32 {
        const sx = @sqrt(self.a * self.a + self.b * self.b);
        const sy = @sqrt(self.c * self.c + self.d * self.d);
        const s = @max(sx, sy);
        if (!std.math.isFinite(s) or s <= 1e-6) return 1.0;
        return s;
    }
};

/// Quarter turns have no exact angle in radians, but their sines are whole numbers.
fn exactly(v: f32) f32 {
    return if (@abs(v) < 1e-6) 0 else v;
}

fn clampTan(rad: f32) f32 {
    if (!std.math.isFinite(rad)) return 0.0;
    const t = @tan(rad);
    if (!std.math.isFinite(t)) return 0.0;
    return std.math.clamp(t, -1e4, 1e4);
}

pub const OriginCoord = struct {
    pct: f32 = 0.5,
    px: f32 = 0.0,

    pub fn resolve(self: OriginCoord, extent: f32) f32 {
        return self.pct * extent + self.px;
    }
};

pub const TransformOrigin = struct {
    x: OriginCoord = .{ .pct = 0.5, .px = 0.0 },
    y: OriginCoord = .{ .pct = 0.5, .px = 0.0 },

    pub fn resolve(self: TransformOrigin, box: layout_mod.Rect) struct { x: f32, y: f32 } {
        return .{
            .x = box.x + self.x.resolve(box.w),
            .y = box.y + self.y.resolve(box.h),
        };
    }
};

pub const TransformLength = struct {
    px: f32 = 0.0,
    pct: f32 = 0.0,

    pub fn resolve(self: TransformLength, ref: f32) f32 {
        return self.px + (self.pct * 0.01) * ref;
    }
};

pub const TransformOp = union(enum) {
    translate: struct { x: TransformLength, y: TransformLength },
    scale: struct { x: f32, y: f32 },
    rotate: f32, // radians
    skew: struct { x: f32, y: f32 }, // radians
    matrix: Affine2D,
};

pub const TransformList = struct {
    ops: [max_transform_ops]TransformOp = undefined,
    len: u8 = 0,

    pub fn isEmpty(self: TransformList) bool {
        return self.len == 0;
    }

    pub fn resolve(self: TransformList, box: layout_mod.Rect, origin: TransformOrigin) Affine2D {
        if (self.len == 0) return Affine2D.identity;
        const m = self.product(box.w, box.h);
        const orig = origin.resolve(box);
        const res = Affine2D.translation(orig.x, orig.y)
            .multiply(m)
            .multiply(Affine2D.translation(-orig.x, -orig.y));
        if (!res.isFinite()) return Affine2D.identity;
        return res;
    }

    /// The matrix around the origin itself, for a box of this size.
    fn product(self: TransformList, width: f32, height: f32) Affine2D {
        var m = Affine2D.identity;
        var i: usize = 0;
        while (i < self.len) : (i += 1) {
            const op_mat: Affine2D = switch (self.ops[i]) {
                .translate => |t| Affine2D.translation(t.x.resolve(width), t.y.resolve(height)),
                .scale => |s| Affine2D.scaling(s.x, s.y),
                .rotate => |rad| Affine2D.rotation(rad),
                .skew => |sk| Affine2D.skew(sk.x, sk.y),
                .matrix => |mat| mat,
            };
            m = m.multiply(op_mat);
        }
        return m;
    }
};

pub fn parseTransformOrigin(raw: []const u8, len_ctx: css_mod.LengthContext) TransformOrigin {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0) return .{};

    var tokens: [3][]const u8 = undefined;
    var count: usize = 0;
    var it = std.mem.tokenizeAny(u8, s, " \t\r\n");
    while (it.next()) |tok| {
        if (count < tokens.len) {
            tokens[count] = tok;
            count += 1;
        }
    }
    if (count == 0) return .{};

    if (count == 1) {
        const t0 = tokens[0];
        if (std.ascii.eqlIgnoreCase(t0, "top")) return .{ .x = .{ .pct = 0.5 }, .y = .{ .pct = 0.0 } };
        if (std.ascii.eqlIgnoreCase(t0, "bottom")) return .{ .x = .{ .pct = 0.5 }, .y = .{ .pct = 1.0 } };
        if (std.ascii.eqlIgnoreCase(t0, "left")) return .{ .x = .{ .pct = 0.0 }, .y = .{ .pct = 0.5 } };
        if (std.ascii.eqlIgnoreCase(t0, "right")) return .{ .x = .{ .pct = 1.0 }, .y = .{ .pct = 0.5 } };
        if (std.ascii.eqlIgnoreCase(t0, "center")) return .{ .x = .{ .pct = 0.5 }, .y = .{ .pct = 0.5 } };
        if (parseOriginCoord(t0, len_ctx)) |c| {
            return .{ .x = c, .y = .{ .pct = 0.5 } };
        }
        return .{};
    }

    var t0 = tokens[0];
    var t1 = tokens[1];
    // Handle reversed keyword pairs like "top left" or "bottom right".
    const t0_is_y = std.ascii.eqlIgnoreCase(t0, "top") or std.ascii.eqlIgnoreCase(t0, "bottom");
    const t1_is_x = std.ascii.eqlIgnoreCase(t1, "left") or std.ascii.eqlIgnoreCase(t1, "right");
    if (t0_is_y and (t1_is_x or std.ascii.eqlIgnoreCase(t1, "center"))) {
        const tmp = t0;
        t0 = t1;
        t1 = tmp;
    }

    const x = parseOriginAxis(t0, true, len_ctx) orelse OriginCoord{ .pct = 0.5 };
    const y = parseOriginAxis(t1, false, len_ctx) orelse OriginCoord{ .pct = 0.5 };
    return .{ .x = x, .y = y };
}

fn parseOriginAxis(tok: []const u8, is_x: bool, len_ctx: css_mod.LengthContext) ?OriginCoord {
    if (std.ascii.eqlIgnoreCase(tok, "center")) return .{ .pct = 0.5 };
    if (is_x) {
        if (std.ascii.eqlIgnoreCase(tok, "left")) return .{ .pct = 0.0 };
        if (std.ascii.eqlIgnoreCase(tok, "right")) return .{ .pct = 1.0 };
    } else {
        if (std.ascii.eqlIgnoreCase(tok, "top")) return .{ .pct = 0.0 };
        if (std.ascii.eqlIgnoreCase(tok, "bottom")) return .{ .pct = 1.0 };
    }
    return parseOriginCoord(tok, len_ctx);
}

fn parseOriginCoord(tok: []const u8, len_ctx: css_mod.LengthContext) ?OriginCoord {
    const l = css_mod.values.parseLength(tok) orelse return null;
    if (!std.math.isFinite(l.value)) return null;
    return switch (l.unit) {
        .percent => .{ .pct = l.value * 0.01, .px = 0.0 },
        else => .{ .pct = 0.0, .px = l.toPx(len_ctx) },
    };
}

/// The matrix that `raw`, a value of `transform`, is for a box of this size. Null for what is no
/// matrix of the plane.
pub fn matrixOf(raw: []const u8, len_ctx: css_mod.LengthContext, width: f32, height: f32) ?Affine2D {
    const list = parseTransform(raw, len_ctx);
    if (list.len == 0 or list.len == max_transform_ops) return null;
    const matrix = list.product(width, height);
    return if (matrix.isFinite()) matrix else null;
}

/// `translate`, `rotate` and `scale` come before `transform`.
pub fn ofStyle(cs: *const css_mod.ComputedStyle, len_ctx: css_mod.LengthContext) TransformList {
    var list: TransformList = .{};
    for ([_][]const u8{ "translate", "rotate", "scale" }) |name| {
        const raw = css_mod.parser.trimCss(cs.get(name) orelse continue);
        list.ops[list.len] = parseIndividual(name, raw, len_ctx) orelse continue;
        list.len += 1;
    }
    const rest = parseTransform(cs.get("transform") orelse return list, len_ctx);
    const count = @min(rest.len, max_transform_ops - list.len);
    @memcpy(list.ops[list.len..][0..count], rest.ops[0..count]);
    list.len += count;
    return list;
}

/// Null for `none`, and for turns that are not around the axis that points at the user.
fn parseIndividual(name: []const u8, raw: []const u8, len_ctx: css_mod.LengthContext) ?TransformOp {
    var room: [4][]const u8 = undefined;
    const parts = splitParts(raw, &room);
    if (parts.len == 0) return null;
    if (std.mem.eql(u8, name, "translate")) {
        const x = parseTransformLength(parts[0], len_ctx) orelse return null;
        return .{ .translate = .{ .x = x, .y = if (parts.len > 1) parseTransformLength(parts[1], len_ctx) orelse return null else .{} } };
    }
    if (std.mem.eql(u8, name, "scale")) {
        const x = parseScaleFactor(parts[0]) orelse return null;
        return .{ .scale = .{ .x = x, .y = if (parts.len > 1) parseScaleFactor(parts[1]) orelse return null else x } };
    }
    // The axis is on either side of the angle.
    const angle, const axis = if (parseAngleRad(parts[parts.len - 1])) |last|
        .{ last, parts[0 .. parts.len - 1] }
    else
        .{ parseAngleRad(parts[0]) orelse return null, parts[1..] };
    switch (axis.len) {
        0 => return .{ .rotate = angle },
        1 => return if (std.ascii.eqlIgnoreCase(axis[0], "z")) .{ .rotate = angle } else null,
        3 => {
            var along: [3]f32 = undefined;
            for (&along, axis) |*to, text| to.* = std.fmt.parseFloat(f32, text) catch return null;
            if (along[0] != 0 or along[1] != 0 or along[2] == 0) return null;
            return .{ .rotate = if (along[2] < 0) -angle else angle };
        },
        else => return null,
    }
}

/// The first parts of a value between spaces, which also stand inside of functions.
fn splitParts(raw: []const u8, room: *[4][]const u8) []const []const u8 {
    var count: usize = 0;
    var rest = raw;
    while (rest.len > 0 and count < room.len) : (count += 1) {
        var depth: usize = 0;
        const end = for (rest, 0..) |c, i| switch (c) {
            '(' => depth += 1,
            ')' => depth -|= 1,
            ' ', '\t', '\n', '\r', '\x0c' => if (depth == 0) break i,
            else => {},
        } else rest.len;
        room[count] = rest[0..end];
        rest = css_mod.parser.trimCss(rest[end..]);
    }
    return room[0..count];
}

pub fn parseTransform(raw: []const u8, len_ctx: css_mod.LengthContext) TransformList {
    var list: TransformList = .{};
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0 or std.ascii.eqlIgnoreCase(s, "none")) return list;

    var pos: usize = 0;
    while (pos < s.len and list.len < max_transform_ops) {
        while (pos < s.len and std.ascii.isWhitespace(s[pos])) : (pos += 1) {}
        if (pos >= s.len) break;

        const name_start = pos;
        while (pos < s.len and s[pos] != '(' and !std.ascii.isWhitespace(s[pos])) : (pos += 1) {}
        const fn_name = s[name_start..pos];

        while (pos < s.len and std.ascii.isWhitespace(s[pos])) : (pos += 1) {}
        if (pos >= s.len or s[pos] != '(') return .{};
        pos += 1; // skip '('

        const args_start = pos;
        var depth: usize = 1;
        while (pos < s.len and depth > 0) : (pos += 1) {
            if (s[pos] == '(') depth += 1 else if (s[pos] == ')') depth -= 1;
        }
        if (depth != 0) return .{};
        const args = s[args_start .. pos - 1];

        const op = parseTransformFunction(fn_name, args, len_ctx) orelse return .{};
        list.ops[list.len] = op;
        list.len += 1;
    }

    return list;
}

fn parseTransformFunction(name: []const u8, args_raw: []const u8, len_ctx: css_mod.LengthContext) ?TransformOp {
    var args: [6][]const u8 = undefined;
    const argc = splitCssArgs(args_raw, &args);
    if (argc == 0) return null;

    if (std.ascii.eqlIgnoreCase(name, "translate")) {
        if (argc > 2) return null;
        const tx = parseTransformLength(args[0], len_ctx) orelse return null;
        const ty = if (argc == 2) (parseTransformLength(args[1], len_ctx) orelse return null) else TransformLength{};
        return .{ .translate = .{ .x = tx, .y = ty } };
    }
    if (std.ascii.eqlIgnoreCase(name, "translatex")) {
        if (argc != 1) return null;
        const tx = parseTransformLength(args[0], len_ctx) orelse return null;
        return .{ .translate = .{ .x = tx, .y = .{} } };
    }
    if (std.ascii.eqlIgnoreCase(name, "translatey")) {
        if (argc != 1) return null;
        const ty = parseTransformLength(args[0], len_ctx) orelse return null;
        return .{ .translate = .{ .x = .{}, .y = ty } };
    }
    if (std.ascii.eqlIgnoreCase(name, "scale")) {
        if (argc > 2) return null;
        const sx = parseScaleFactor(args[0]) orelse return null;
        const sy = if (argc == 2) (parseScaleFactor(args[1]) orelse return null) else sx;
        return .{ .scale = .{ .x = sx, .y = sy } };
    }
    if (std.ascii.eqlIgnoreCase(name, "scalex")) {
        if (argc != 1) return null;
        const sx = parseScaleFactor(args[0]) orelse return null;
        return .{ .scale = .{ .x = sx, .y = 1.0 } };
    }
    if (std.ascii.eqlIgnoreCase(name, "scaley")) {
        if (argc != 1) return null;
        const sy = parseScaleFactor(args[0]) orelse return null;
        return .{ .scale = .{ .x = 1.0, .y = sy } };
    }
    if (std.ascii.eqlIgnoreCase(name, "rotate")) {
        if (argc != 1) return null;
        const rad = parseAngleRad(args[0]) orelse return null;
        return .{ .rotate = rad };
    }
    if (std.ascii.eqlIgnoreCase(name, "skew")) {
        if (argc > 2) return null;
        const ax = parseAngleRad(args[0]) orelse return null;
        const ay = if (argc == 2) (parseAngleRad(args[1]) orelse return null) else 0.0;
        return .{ .skew = .{ .x = ax, .y = ay } };
    }
    if (std.ascii.eqlIgnoreCase(name, "skewx")) {
        if (argc != 1) return null;
        const ax = parseAngleRad(args[0]) orelse return null;
        return .{ .skew = .{ .x = ax, .y = 0.0 } };
    }
    if (std.ascii.eqlIgnoreCase(name, "skewy")) {
        if (argc != 1) return null;
        const ay = parseAngleRad(args[0]) orelse return null;
        return .{ .skew = .{ .x = 0.0, .y = ay } };
    }
    if (std.ascii.eqlIgnoreCase(name, "matrix")) {
        if (argc != 6) return null;
        var v: [6]f32 = undefined;
        for (0..6) |i| {
            const f = std.fmt.parseFloat(f32, args[i]) catch return null;
            if (!std.math.isFinite(f)) return null;
            v[i] = f;
        }
        return .{ .matrix = .{ .a = v[0], .b = v[1], .c = v[2], .d = v[3], .e = v[4], .f = v[5] } };
    }
    return null;
}

fn splitCssArgs(raw: []const u8, out: [][]const u8) usize {
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, raw, ',');
    while (it.next()) |part| {
        const t = css_mod.parser.trimCss(part);
        if (t.len == 0) continue;
        if (count >= out.len) return 0;
        out[count] = t;
        count += 1;
    }
    return count;
}

fn parseTransformLength(raw: []const u8, len_ctx: css_mod.LengthContext) ?TransformLength {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0) return null;
    if (std.mem.eql(u8, s, "0")) return .{ .px = 0.0, .pct = 0.0 };
    const l = css_mod.values.parseLength(s) orelse return null;
    if (!std.math.isFinite(l.value)) return null;
    var plain = len_ctx;
    plain.percent_base = 0;
    return switch (l.unit) {
        .percent => .{ .px = 0.0, .pct = l.value },
        // Without a base for its percentages this is only the rest of a sum.
        else => .{ .px = l.toPx(plain), .pct = if (l.is_calc and !l.has_math_expr) l.calc_terms.percent else 0.0 },
    };
}

fn parseScaleFactor(raw: []const u8) ?f32 {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0) return null;
    if (s[s.len - 1] == '%') {
        const f = std.fmt.parseFloat(f32, s[0 .. s.len - 1]) catch return null;
        if (!std.math.isFinite(f)) return null;
        return std.math.clamp(f * 0.01, -1e3, 1e3);
    }
    const f = std.fmt.parseFloat(f32, s) catch return null;
    if (!std.math.isFinite(f)) return null;
    return std.math.clamp(f, -1e3, 1e3);
}

pub fn parseAngleRad(raw: []const u8) ?f32 {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0) return null;
    if (std.mem.eql(u8, s, "0")) return 0.0;
    if (std.ascii.endsWithIgnoreCase(s, "deg")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 3]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return v * (std.math.pi / 180.0);
    }
    if (std.ascii.endsWithIgnoreCase(s, "grad")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 4]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return v * (std.math.pi / 200.0);
    }
    if (std.ascii.endsWithIgnoreCase(s, "turn")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 4]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return v * (2.0 * std.math.pi);
    }
    if (std.ascii.endsWithIgnoreCase(s, "rad")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 3]) catch return null;
        if (!std.math.isFinite(v)) return null;
        return v;
    }
    return null;
}
