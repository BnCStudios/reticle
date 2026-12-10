//! Trusted local TrueType outlines at default variation coordinates. Coordinates are twice design units,
//! so implied quadratic midpoints are exact. No scaling, hinting, or rasterizing.
const std = @import("std");
const Metrics = @import("sfnt_metrics.zig").Font;
pub const Point = struct { x: i32, y: i32 };
pub const Quadratic = struct { control: Point, end: Point };
pub const Segment = union(enum) { move: Point, line: Point, quad: Quadratic, close };
pub const OutlineError = error{ InvalidSfnt, MissingTable, UnsupportedCmap, UnsupportedComposite, OutlineLimit, BufferTooSmall, UnknownGlyph };
pub const max_points = 2048;
pub const max_contours = 256;
const max_depth = 8;
const max_components = 256;
const max_segments = 4096;

pub const OutlineFont = struct {
    glyph_count: u16,
    long_loca: bool,
    loca: []const u8,
    glyf: []const u8,

    pub fn parse(bytes: []const u8) OutlineError!OutlineFont {
        const metrics = try Metrics.parse(bytes);
        if (u32be(bytes, 0) != 0x10000) return error.InvalidSfnt;
        const head = try table(bytes, "head");
        const loca = try table(bytes, "loca");
        const glyf = try table(bytes, "glyf");
        const raw_format = u16be(head, 50);
        if (raw_format > 1 or u16be(head, 52) != 0) return error.InvalidSfnt;
        const long = raw_format == 1;
        const expected = (@as(usize, metrics.glyph_count) + 1) * @as(usize, if (long) 4 else 2);
        if (loca.len != expected) return error.InvalidSfnt;
        const result: OutlineFont = .{ .glyph_count = metrics.glyph_count, .long_loca = long, .loca = loca, .glyf = glyf };
        var previous: usize = 0;
        for (0..@as(usize, metrics.glyph_count) + 1) |i| {
            const offset = result.glyphOffset(i);
            if (offset < previous or offset > glyf.len or (i == 0 and offset != 0)) return error.InvalidSfnt;
            previous = offset;
        }
        return result;
    }

    fn glyphOffset(self: OutlineFont, i: usize) usize {
        return if (self.long_loca) u32be(self.loca, i * 4) else @as(usize, u16be(self.loca, i * 2)) * 2;
    }

    pub const DesignBounds = struct { x_min: i16, y_min: i16, x_max: i16, y_max: i16 };

    /// A SHA-pinned static face supplies the design-space header. This
    /// cannot infer outlines for absent glyphs or variable instance data.
    pub fn designBounds(self: OutlineFont, id: u16) OutlineError!?DesignBounds {
        if (id >= self.glyph_count) return error.UnknownGlyph;
        const bytes = self.glyphBytes(id);
        if (bytes.len == 0) return null;
        if (bytes.len < 10) return error.InvalidSfnt;
        const out: DesignBounds = .{ .x_min = i16be(bytes, 2), .y_min = i16be(bytes, 4), .x_max = i16be(bytes, 6), .y_max = i16be(bytes, 8) };
        if (out.x_min > out.x_max or out.y_min > out.y_max) return error.InvalidSfnt;
        return out;
    }

    /// Errors leave the output untouched.
    pub fn glyphSegments(self: OutlineFont, id: u16, out: []Segment) OutlineError![]const Segment {
        if (id >= self.glyph_count) return error.UnknownGlyph;
        const bytes = self.glyphBytes(id);
        if (bytes.len < 2 or i16be(bytes, 0) != -1) return decode(bytes, out);
        var chain: [max_depth]Transform = undefined;
        var ancestors: [max_depth]u16 = undefined;
        var dry: Visit = .{};
        try self.visit(id, 0, &chain, &ancestors, &dry);
        if (dry.count > out.len) return error.BufferTooSmall;
        var writing: Visit = .{ .out = out };
        // Immutable input; every span, command, and transform passed the dry run.
        self.visit(id, 0, &chain, &ancestors, &writing) catch unreachable;
        return out[0..writing.count];
    }

    fn glyphBytes(self: OutlineFont, id: u16) []const u8 {
        return self.glyf[self.glyphOffset(id)..self.glyphOffset(@as(usize, id) + 1)];
    }

    fn visit(self: OutlineFont, id: u16, depth: usize, chain: *[max_depth]Transform, ancestors: *[max_depth]u16, state: *Visit) OutlineError!void {
        if (id >= self.glyph_count) return error.InvalidSfnt;
        const b = self.glyphBytes(id);
        if (b.len < 2 or i16be(b, 0) != -1) return emitLeaf(b, chain[0..depth], state);
        if (depth >= max_depth) return error.OutlineLimit;
        if (std.mem.indexOfScalar(u16, ancestors[0..depth], id) != null) return error.InvalidSfnt;
        ancestors[depth] = id;
        if (b.len < 10 or i16be(b, 2) > i16be(b, 6) or i16be(b, 4) > i16be(b, 8)) return error.InvalidSfnt;
        var c: Cursor = .{ .rest = b[10..] };
        var instructions = false;
        while (true) {
            if (state.components == max_components) return error.OutlineLimit;
            state.components += 1;
            const flags = u16be(try c.take(2), 0);
            const child = u16be(try c.take(2), 0);
            instructions = instructions or flags & 0x0100 != 0;
            chain[depth] = try readTransform(&c, flags);
            try self.visit(child, depth + 1, chain, ancestors, state);
            if (flags & 0x0020 == 0) break;
        }
        if (instructions) {
            const len = u16be(try c.take(2), 0);
            _ = try c.take(len);
        }
    }
};

fn table(b: []const u8, tag: *const [4]u8) OutlineError![]const u8 {
    const count: usize = u16be(b, 4); // Metrics.parse already checked the directory.
    const end = 12 + count * 16;
    var found: ?[]const u8 = null;
    for (0..count) |i| {
        const r = 12 + i * 16;
        if (!std.mem.eql(u8, b[r..][0..4], tag)) continue;
        const p: usize = u32be(b, r + 8);
        const len: usize = u32be(b, r + 12);
        if (found != null or p < end or p > b.len or len > b.len - p) return error.InvalidSfnt;
        found = b[p..][0..len];
    }
    return found orelse error.MissingTable;
}

fn u16be(b: []const u8, i: usize) u16 {
    return std.mem.readInt(u16, b[i..][0..2], .big);
}
fn u32be(b: []const u8, i: usize) u32 {
    return std.mem.readInt(u32, b[i..][0..4], .big);
}
fn i16be(b: []const u8, i: usize) i16 {
    return @bitCast(u16be(b, i));
}
const Cursor = struct {
    rest: []const u8,
    fn take(c: *Cursor, n: usize) OutlineError![]const u8 {
        if (n > c.rest.len) return error.InvalidSfnt;
        const prefix = c.rest[0..n];
        c.rest = c.rest[n..];
        return prefix;
    }
    fn readDelta(c: *Cursor, f: u8, short: u8, same: u8) OutlineError!i32 {
        if (f & short != 0) {
            const mag: i32 = (try c.take(1))[0];
            return if (f & same != 0) mag else -mag;
        }
        return if (f & same != 0) 0 else i16be(try c.take(2), 0);
    }
};
const fixed_one = 16384;
const Transform = struct {
    xx: i32 = fixed_one,
    xy: i32 = 0,
    yx: i32 = 0,
    yy: i32 = fixed_one,
    dx: i32 = 0,
    dy: i32 = 0,
};
const Visit = struct {
    out: ?[]Segment = null,
    count: usize = 0,
    components: usize = 0,
};

fn readTransform(c: *Cursor, flags: u16) OutlineError!Transform {
    const modes = flags & (0x0008 | 0x0040 | 0x0080);
    if (flags & 0xe010 != 0 or @popCount(modes) > 1 or flags & 0x1800 == 0x1800) return error.InvalidSfnt;
    if (flags & 2 == 0) return error.UnsupportedComposite; // point attachment, not XY
    var x: i32 = undefined;
    var y: i32 = undefined;
    if (flags & 1 != 0) {
        x = i16be(try c.take(2), 0);
        y = i16be(try c.take(2), 0);
    } else {
        x = @as(i8, @bitCast((try c.take(1))[0]));
        y = @as(i8, @bitCast((try c.take(1))[0]));
    }
    var t: Transform = .{};
    switch (modes) {
        0x0008 => {
            t.xx = i16be(try c.take(2), 0);
            t.yy = t.xx;
        },
        0x0040 => {
            t.xx = i16be(try c.take(2), 0);
            t.yy = i16be(try c.take(2), 0);
        },
        0x0080 => {
            t.xx = i16be(try c.take(2), 0);
            t.yx = i16be(try c.take(2), 0);
            t.xy = i16be(try c.take(2), 0);
            t.yy = i16be(try c.take(2), 0);
        },
        else => {},
    }
    // Default to unscaled offsets (OpenType-recommended, including when
    // neither offset-policy flag is set). Grid fitting is not performed.
    if (flags & 0x0800 != 0) {
        const dx = 2 * (@as(i64, t.xx) * x + @as(i64, t.xy) * y);
        const dy = 2 * (@as(i64, t.yx) * x + @as(i64, t.yy) * y);
        t.dx = std.math.cast(i32, dx) orelse return error.OutlineLimit;
        t.dy = std.math.cast(i32, dy) orelse return error.OutlineLimit;
    } else {
        t.dx = x * 2 * fixed_one;
        t.dy = y * 2 * fixed_one;
    }
    return t;
}

fn moved(p: Point, chain: []const Transform) OutlineError!Point {
    // Eight 2.14 components, even at full magnitude, fit this exact
    // rational accumulator. Quantize only if the final point is exact.
    var x: i192 = p.x;
    var y: i192 = p.y;
    var bits: u8 = 0;
    var i = chain.len;
    while (i > 0) {
        i -= 1;
        const m = chain[i];
        const n = m.xx * x + m.xy * y + (@as(i192, m.dx) << bits);
        y = m.yx * x + m.yy * y + (@as(i192, m.dy) << bits);
        x = n;
        bits += 14;
    }
    const mask = (@as(i192, 1) << bits) - 1;
    if (x & mask != 0 or y & mask != 0) return error.UnsupportedComposite;
    return .{
        .x = std.math.cast(i32, x >> bits) orelse return error.OutlineLimit,
        .y = std.math.cast(i32, y >> bits) orelse return error.OutlineLimit,
    };
}

fn emitLeaf(b: []const u8, chain: []const Transform, state: *Visit) OutlineError!void {
    var buf: [max_points + max_contours * 2]Segment = undefined;
    const segments = try decode(b, &buf);
    if (segments.len > max_segments - state.count) return error.OutlineLimit;
    for (segments) |s| {
        const cmd: Segment = switch (s) {
            .move => |p| .{ .move = try moved(p, chain) },
            .line => |p| .{ .line = try moved(p, chain) },
            .quad => |q| .{ .quad = .{ .control = try moved(q.control, chain), .end = try moved(q.end, chain) } },
            .close => .close,
        };
        if (state.out) |out| out[state.count] = cmd;
        state.count += 1;
    }
}

const Vertex = struct { p: Point, on: bool };

fn decode(b: []const u8, out: []Segment) OutlineError![]const Segment {
    if (b.len == 0) return out[0..0];
    if (b.len < 10) return error.InvalidSfnt;
    const raw_count = i16be(b, 0);
    if (raw_count == -1) return error.UnsupportedComposite;
    if (raw_count < 0) return error.InvalidSfnt;
    const contours: usize = @intCast(raw_count);
    if (contours > max_contours) return error.OutlineLimit;
    const xmin = i16be(b, 2);
    const ymin = i16be(b, 4);
    const xmax = i16be(b, 6);
    const ymax = i16be(b, 8);
    if (xmin > xmax or ymin > ymax) return error.InvalidSfnt;
    var c: Cursor = .{ .rest = b[10..] };
    const ends = try c.take(contours * 2);
    var n: usize = 0;
    for (0..contours) |i| {
        const end: usize = u16be(ends, i * 2);
        if (end < n) return error.InvalidSfnt;
        n = end + 1;
    }
    if (n > max_points) return error.OutlineLimit;
    if (n == 0 and c.rest.len == 0) return out[0..0];
    const instruction_len = u16be(try c.take(2), 0);
    _ = try c.take(instruction_len);
    var flags: [max_points]u8 = undefined;
    var k: usize = 0;
    while (k < n) {
        const flag = (try c.take(1))[0];
        if (flag & 0x80 != 0) return error.InvalidSfnt;
        const repeat: usize = if (flag & 8 != 0) (try c.take(1))[0] else 0;
        if (repeat >= n - k) return error.InvalidSfnt;
        @memset(flags[k..][0 .. repeat + 1], flag);
        k += repeat + 1;
    }
    var vertices: [max_points]Vertex = undefined;
    var x: i32 = 0;
    for (flags[0..n], vertices[0..n]) |f, *v| {
        x += try c.readDelta(f, 2, 16);
        if (x < xmin or x > xmax) return error.InvalidSfnt;
        v.p.x = x * 2;
        v.on = f & 1 != 0;
    }
    var y: i32 = 0;
    for (flags[0..n], vertices[0..n]) |f, *v| {
        y += try c.readDelta(f, 4, 32);
        if (y < ymin or y > ymax) return error.InvalidSfnt;
        v.p.y = y * 2;
    }
    var count: usize = 0;
    var start: usize = 0;
    for (0..contours) |i| {
        const end = @as(usize, u16be(ends, i * 2)) + 1;
        count += contour(vertices[start..end], null);
        start = end;
    }
    if (out.len < count) return error.BufferTooSmall;
    count = 0;
    start = 0;
    for (0..contours) |i| {
        const end = @as(usize, u16be(ends, i * 2)) + 1;
        count += contour(vertices[start..end], out[count..]);
        start = end;
    }
    return out[0..count];
}

fn midpoint(a: Point, b: Point) Point {
    return .{ .x = @divExact(a.x + b.x, 2), .y = @divExact(a.y + b.y, 2) };
}
fn emit(out: ?[]Segment, k: *usize, seg: Segment) void {
    if (out) |s| s[k.*] = seg;
    k.* += 1;
}
fn contour(v: []const Vertex, out: ?[]Segment) usize {
    var initial_on: ?usize = null;
    for (v, 0..) |point, i| {
        if (!point.on) continue;
        initial_on = i;
        break;
    }
    const origin = if (initial_on) |i| v[i].p else midpoint(v[v.len - 1].p, v[0].p);
    const begin = if (initial_on) |i| i + 1 else 0;
    const count = v.len - @as(usize, @intFromBool(initial_on != null));
    var k: usize = 0;
    emit(out, &k, .{ .move = origin });
    var control: ?Point = null;
    for (0..count) |i| {
        const p = v[(begin + i) % v.len];
        if (p.on) {
            if (control) |q| emit(out, &k, .{ .quad = .{ .control = q, .end = p.p } }) else emit(out, &k, .{ .line = p.p });
            control = null;
        } else {
            if (control) |q| emit(out, &k, .{ .quad = .{ .control = q, .end = midpoint(q, p.p) } });
            control = p.p;
        }
    }
    if (control) |q| emit(out, &k, .{ .quad = .{ .control = q, .end = origin } });
    emit(out, &k, .close);
    return k;
}

const std_test = std.testing;
test "contour implied half-unit point and quadratic closure" {
    const vertices = [_]Vertex{
        .{ .p = .{ .x = 0, .y = 0 }, .on = true },
        .{ .p = .{ .x = 2, .y = 6 }, .on = false },
        .{ .p = .{ .x = 4, .y = 6 }, .on = false },
    };
    var out: [4]Segment = undefined;
    try std_test.expectEqual(@as(usize, 4), contour(&vertices, &out));
    try std_test.expectEqualDeep(Segment{ .quad = .{ .control = .{ .x = 2, .y = 6 }, .end = .{ .x = 3, .y = 6 } } }, out[1]);
    try std_test.expectEqualDeep(Segment{ .quad = .{ .control = .{ .x = 4, .y = 6 }, .end = .{ .x = 0, .y = 0 } } }, out[2]);
}
test "all off-curve contour starts and ends at implied seam" {
    const vertices = [_]Vertex{
        .{ .p = .{ .x = 0, .y = -2 }, .on = false },
        .{ .p = .{ .x = -2, .y = 0 }, .on = false },
    };
    var out: [4]Segment = undefined;
    try std_test.expectEqual(@as(usize, 4), contour(&vertices, &out));
    try std_test.expectEqualDeep(Point{ .x = -1, .y = -1 }, out[0].move);
    try std_test.expectEqualDeep(out[0].move, out[2].quad.end);
}
test "mixed long signed and repeated compact flags decode exact coordinates" {
    // one contour; [-2,0], [3,4], [8,8]; latter two share flags
    const bytes = [_]u8{ 0, 1, 0xff, 0xfe, 0, 0, 0, 8, 0, 8, 0, 2, 0, 1, 0xff, 0x21, 0x3f, 1, 0xff, 0xfe, 5, 5, 4, 4 };
    var out: [4]Segment = undefined;
    const actual = try decode(&bytes, &out);
    try std_test.expectEqualDeep(&[_]Segment{
        .{ .move = .{ .x = -4, .y = 0 } },
        .{ .line = .{ .x = 6, .y = 8 } },
        .{ .line = .{ .x = 16, .y = 16 } },
        .close,
    }, actual);
    for (1..bytes.len) |i| try std_test.expectError(error.InvalidSfnt, decode(bytes[0..i], &out));
}
test "malformed repeat, unsupported composite and exhausted output are atomic" {
    var out = [_]Segment{ .close, .close, .close };
    const empty = try decode("", &out);
    try std_test.expectEqual(@as(usize, 0), empty.len);
    try std_test.expectError(error.UnsupportedComposite, decode(&.{ 0xff, 0xff, 0, 0, 0, 0, 0, 0, 0, 0 }, &out));
    const line = [_]u8{ 0, 1, 0, 0, 0, 0, 0, 3, 0, 3, 0, 1, 0, 0, 0x31, 0x37, 3, 3 };
    try std_test.expectError(error.BufferTooSmall, decode(&line, out[0..2]));
    var bad = line;
    bad[14] = 0x39;
    bad[15] = 2;
    try std_test.expectError(error.InvalidSfnt, decode(&bad, &out));
    for (out) |command| try std_test.expectEqualDeep(Segment.close, command);
}

fn compositeFixture() [38]u8 {
    // glyph 0: point (2,4); glyph 1: scale 1/2 with scaled (4,-2) offset.
    return .{
        0,    1,    0, 2, 0, 4, 0, 2, 0, 4, 0,    0,    0, 0, 0x37, 2,    4,    0,
        0xff, 0xff, 0, 0, 0, 0, 0, 9, 0, 9, 0x08, 0x0a, 0, 0, 4,    0xfe, 0x20, 0,
        0,    0,
    };
}

test "composite F2Dot14 scaled XY offset and byte arguments are exact" {
    const bytes = compositeFixture();
    const font: OutlineFont = .{ .glyph_count = 2, .long_loca = false, .loca = &.{ 0, 0, 0, 9, 0, 19 }, .glyf = &bytes };
    var out: [4]Segment = undefined;
    const path = try font.glyphSegments(1, &out);
    try std_test.expectEqualDeep(&[_]Segment{ .{ .move = .{ .x = 6, .y = 2 } }, .close }, path);
}

test "composite rejects self-cycle, attachment-point and nonrepresentable coordinates atomically" {
    var bytes = compositeFixture();
    var out: [2]Segment = @splat(.close);
    const font: OutlineFont = .{ .glyph_count = 2, .long_loca = false, .loca = &.{ 0, 0, 0, 9, 0, 19 }, .glyf = &bytes };
    bytes[31] = 1;
    try std_test.expectError(error.InvalidSfnt, font.glyphSegments(1, &out));
    bytes[31] = 0;
    bytes[29] = 8;
    try std_test.expectError(error.UnsupportedComposite, font.glyphSegments(1, &out));
    bytes[29] = 0x0a;
    bytes[34] = 0x08;
    try std_test.expectError(error.UnsupportedComposite, font.glyphSegments(1, &out));
    for (out) |command| try std_test.expectEqualDeep(Segment.close, command);
}

test "composite rejects incompatible offsets and truncated second component" {
    var bytes = compositeFixture();
    const font: OutlineFont = .{ .glyph_count = 2, .long_loca = false, .loca = &.{ 0, 0, 0, 9, 0, 19 }, .glyf = &bytes };
    var out: [4]Segment = undefined;
    bytes[28] = 0x18;
    try std_test.expectError(error.InvalidSfnt, font.glyphSegments(1, &out));
    bytes[28] = 8;
    bytes[29] = 0x2a;
    try std_test.expectError(error.InvalidSfnt, font.glyphSegments(1, &out));
}
