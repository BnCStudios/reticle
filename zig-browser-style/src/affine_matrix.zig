//! Shared six-term affine matrix and signed material footprints. Geometry only.
//! Paint transaction and hit-testing require separate clip/ordering owners.
const std = @import("std");
pub const Error = error{ UnsupportedScalePaintClip, UnsupportedScalePaintMatrix };
pub const Rect = struct {
    left: f64,
    top: f64,
    width: f64,
    height: f64,
};
pub const Matrix = struct {
    sx: f64,
    sy: f64,
    tx: f64,
    ty: f64,
    /// SVG matrix a,b,c,d,e,f: x from y is c; y from x is b.
    xy: f64 = 0,
    yx: f64 = 0,

    pub const Point = struct { x: f64, y: f64 };
    pub const Linear = struct { sx: f64, sy: f64, xy: f64 = 0, yx: f64 = 0 };

    /// The native paint queue uses untransformed document x and
    /// untransformed document y minus scroll. Origin was already bound
    /// against the owner's used border box. Rebase before encoding.
    pub fn fromLocalToDocument(sx: f64, sy: f64, tx: f64, ty: f64, border_left: f64, border_top: f64, scroll: f64) Error!Matrix {
        return fromLocalDocumentAffine(.{ .sx = sx, .sy = sy }, .{ .x = tx, .y = ty }, .{ .x = border_left, .y = border_top }, scroll);
    }

    /// Same retained transform tape supports off-diagonal rotation once
    /// the caller owns actual source pivots and clips in both spaces.
    /// This is not an action-shape or paint-order witness.
    pub fn fromLocalDocumentAffine(matrix: Linear, offset: Point, border: Point, scroll: f64) Error!Matrix {
        const m: Matrix = .{
            .sx = matrix.sx,
            .sy = matrix.sy,
            .xy = matrix.xy,
            .yx = matrix.yx,
            .tx = offset.x - matrix.sx * border.x - matrix.xy * border.y + matrix.xy * scroll,
            .ty = offset.y - matrix.yx * border.x - matrix.sy * border.y + (matrix.sy - 1) * scroll,
        };
        try m.validate();
        return m;
    }
    pub fn map(m: Matrix, p: Point) Point {
        return .{ .x = p.x * m.sx + p.y * m.xy + m.tx, .y = p.x * m.yx + p.y * m.sy + m.ty };
    }

    /// The four signed computed border corners are the footprint. Do not
    /// replace a rotated hit region with its axis-aligned outer rectangle.
    pub fn corners(m: Matrix, source: Rect) Error![4]Point {
        try m.validate();
        try validateRect(source);
        return .{
            m.map(.{ .x = source.left, .y = source.top }),
            m.map(.{ .x = source.left + source.width, .y = source.top }),
            m.map(.{ .x = source.left + source.width, .y = source.top + source.height }),
            m.map(.{ .x = source.left, .y = source.top + source.height }),
        };
    }

    pub fn validate(m: Matrix) Error!void {
        for ([_]f64{ m.sx, m.sy, m.xy, m.yx }) |v|
            if (!std.math.isFinite(v) or @abs(v) > 64) return error.UnsupportedScalePaintMatrix;
        for ([_]f64{ m.tx, m.ty }) |v|
            if (!std.math.isFinite(v) or @abs(v) > 10_000_000) return error.UnsupportedScalePaintMatrix;
        const det = m.sx * m.sy - m.xy * m.yx;
        if (@abs(det) < 1e-12) return error.UnsupportedScalePaintMatrix;
    }
};
fn validateRect(rect: Rect) Error!void {
    for ([_]f64{ rect.left, rect.top, rect.width, rect.height }) |value|
        if (!std.math.isFinite(value) or @abs(value) > 10_000_000) return error.UnsupportedScalePaintClip;
    if (rect.width <= 0 or rect.height <= 0 or
        @abs(rect.left + rect.width) > 10_000_000 or @abs(rect.top + rect.height) > 10_000_000)
        return error.UnsupportedScalePaintClip;
}

/// Place CSS 2D rotation about the *used* reference box origin; the
/// ancestor translation is applied after rotation (not inside its pivot).
pub fn rotateAbout(rad: f64, source: Rect, local_origin: Matrix.Point, ancestor: Matrix.Point, scroll: f64) Error!Matrix {
    try validateRect(source);
    if (!std.math.isFinite(rad) or !std.math.isFinite(scroll) or @abs(rad) > 1024)
        return error.UnsupportedScalePaintMatrix;
    const c = @cos(rad);
    const sn = @sin(rad);
    return Matrix.fromLocalDocumentAffine(.{ .sx = c, .sy = c, .xy = -sn, .yx = sn }, .{
        .x = source.left + ancestor.x + local_origin.x - c * local_origin.x + sn * local_origin.y,
        .y = source.top + ancestor.y + local_origin.y - sn * local_origin.x - c * local_origin.y,
    }, .{ .x = source.left, .y = source.top }, scroll);
}

/// Conservative axis envelope only; retain corners for actual coverage.
pub fn enclosing(corners: [4]Matrix.Point) Error!Rect {
    var l = corners[0].x;
    var r = l;
    var t = corners[0].y;
    var b = t;
    for (corners) |q| {
        if (!std.math.isFinite(q.x) or !std.math.isFinite(q.y)) return error.UnsupportedScalePaintMatrix;
        l = @min(l, q.x);
        r = @max(r, q.x);
        t = @min(t, q.y);
        b = @max(b, q.y);
    }
    const result: Rect = .{ .left = l, .top = t, .width = r - l, .height = b - t };
    try validateRect(result);
    return result;
}

test "CSS composed rotation keeps the actual stretched wrapper corners and post-rotation parent clip option" {
    const raw: Rect = .{ .left = 569.6875, .top = 7797.28125, .width = 460.625, .height = 345.46875 };
    const m = try rotateAbout(std.math.pi / 90.0, raw, .{ .x = raw.width / 2, .y = raw.height / 2 }, .{ .x = 0, .y = 0 }, 0);
    const result = try enclosing(try m.corners(raw));
    try std.testing.expectApproxEqAbs(@as(f64, 563.7994384765625), result.left, 0.001);
    try std.testing.expectApproxEqAbs(@as(f64, 7789.348693847656), result.top, 0.001);
    try std.testing.expectApproxEqAbs(@as(f64, 472.401123046875), result.width, 0.001);
    try std.testing.expectApproxEqAbs(@as(f64, 361.3338623046875), result.height, 0.001);
    const wrapped = try rotateAbout(std.math.pi / 90.0, raw, .{ .x = raw.width / 2, .y = raw.height / 2 }, .{ .x = 2560, .y = 0 }, 128);
    const rotated_at_scroll = try enclosing(try wrapped.corners(.{ .left = raw.left, .top = raw.top - 128, .width = raw.width, .height = raw.height }));
    try std.testing.expectApproxEqAbs(@as(f64, result.left + 2560), rotated_at_scroll.left, 1.e-8);
    try std.testing.expectApproxEqAbs(@as(f64, result.top - 128), rotated_at_scroll.top, 1.e-8);
}
