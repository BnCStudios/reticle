//! What the instructions of a TrueType font work on: points in two zones, the
//! vectors along which they are measured and moved, and how distances round.
//!
//! Derived from skrifa's interpreter, Copyright 2023 Fontations Developers (see
//! LICENSE.skrifa beside this package's sources), which follows FreeType's.

const std = @import("std");

/// The program cannot go on. What it did so far counts.
pub const Error = error{Stopped};

pub const Point = struct {
    x: i32 = 0,
    y: i32 = 0,

    fn minus(a: Point, b: Point) Point {
        return .{ .x = a.x -% b.x, .y = a.y -% b.y };
    }
};

pub const Axis = enum { both, x, y };

pub const Flags = packed struct(u8) {
    on_curve: bool = false,
    touched_x: bool = false,
    touched_y: bool = false,
    _: u5 = 0,
};

const one = 0x4000;

pub fn floor(v: i32) i32 {
    return v & ~@as(i32, 63);
}

pub fn round(v: i32) i32 {
    return floor(v +% 32);
}

pub fn ceil(v: i32) i32 {
    return floor(v +% 63);
}

fn low(v: i64) i32 {
    return @truncate(v);
}

/// a * b, one of them with 16 fraction bits.
pub fn mul(a: i32, b: i32) i32 {
    const p = @as(i64, a) * b;
    return low((p + 0x8000 - @intFromBool(p < 0)) >> 16);
}

fn withSign(magnitude: u64, negative: bool) i32 {
    const v: i32 = @bitCast(@as(u32, @truncate(magnitude)));
    return if (negative) 0 -% v else v;
}

/// a / b with 16 fraction bits.
fn div(a: i32, b: i32) i32 {
    const divisor: u64 = @abs(b);
    const q = if (divisor == 0) 0x7FFFFFFF else ((@as(u64, @abs(a)) << 16) + (divisor >> 1)) / divisor;
    return withSign(q, (a < 0) != (b < 0));
}

pub fn mulDiv(a: i32, b: i32, c: i32) i32 {
    const divisor: u64 = @abs(c);
    const q = if (divisor == 0) 0x7FFFFFFF else (@as(u64, @abs(a)) * @abs(b) + (divisor >> 1)) / divisor;
    return withSign(q, ((a < 0) != (b < 0)) != (c < 0));
}

pub fn mulDivDown(a: i32, b: i32, c: i32) i32 {
    const divisor: u64 = @abs(c);
    const q = if (divisor == 0) 0x7FFFFFFF else @as(u64, @abs(a)) * @abs(b) / divisor;
    return withSign(q, ((a < 0) != (b < 0)) != (c < 0));
}

/// a * b, one of them with 14 fraction bits.
fn mul14(a: i32, b: i32) i32 {
    const p = @as(i64, a) * b;
    return low((p + 0x2000 + (p >> 63)) >> 14);
}

fn dot14(a: Point, b: Point) i32 {
    const p = @as(i64, a.x) * b.x + @as(i64, a.y) * b.y;
    return low((p + 0x2000 + (p >> 63)) >> 14);
}

/// The unit vector of a direction, with 14 fraction bits.
pub fn normalize(x: i32, y: i32) Point {
    if (x == 0) return .{ .x = 0, .y = if (y == 0) 0 else if (y > 0) one else -one };
    if (y == 0) return .{ .x = if (x > 0) one else -one, .y = 0 };
    var ux: u32 = @abs(x);
    var uy: u32 = @abs(y);
    var len = if (ux > uy) ux +% (uy >> 1) else uy +% (ux >> 1);
    var shift: i32 = @as(i32, @clz(len)) - 15;
    if (shift + 15 < 32 and len >= @as(u32, 0xAAAAAAAA) >> @intCast(shift + 15)) shift -= 1;
    if (shift > 0) {
        ux <<= @intCast(shift);
        uy <<= @intCast(shift);
        len = if (ux > uy) ux +% (uy >> 1) else uy +% (ux >> 1);
    } else {
        ux >>= @intCast(-shift);
        uy >>= @intCast(-shift);
        len >>= @intCast(-shift);
    }
    // Newton's iterations for the inverse of the length.
    var b: i32 = 0x10000 -% @as(i32, @bitCast(len));
    const px: i32 = @bitCast(ux);
    const py: i32 = @bitCast(uy);
    var u: u32 = 0;
    var v: u32 = 0;
    while (true) {
        u = @bitCast(px +% ((px *% b) >> 16));
        v = @bitCast(py +% ((py *% b) >> 16));
        var z: i32 = @divTrunc(0 -% @as(i32, @bitCast(u *% u +% v *% v)), 0x200);
        z = @divTrunc(z *% ((0x10000 +% b) >> 8), 0x10000);
        b +%= z;
        if (z <= 0) break;
    }
    const sx: i32 = if (x < 0) -1 else 1;
    const sy: i32 = if (y < 0) -1 else 1;
    return .{
        .x = @divTrunc(@as(i32, @bitCast(u)) *% sx, 4),
        .y = @divTrunc(@as(i32, @bitCast(v)) *% sy, 4),
    };
}

pub const Rounding = struct {
    mode: Mode = .grid,
    threshold: i32 = 0,
    phase: i32 = 0,
    period: i32 = 64,

    pub const Mode = enum { grid, half_grid, double_grid, down, up, off, super, super_45 };

    pub fn apply(self: Rounding, distance: i32) i32 {
        const size = if (distance < 0) 0 -% distance else distance;
        const rounded = switch (self.mode) {
            .off => return distance,
            .grid => round(size),
            .half_grid => floor(size) +% 32,
            .double_grid => (size +% 16) & ~@as(i32, 31),
            .down => floor(size),
            .up => ceil(size),
            .super, .super_45 => blk: {
                const from = @as(i64, @abs(distance)) + self.threshold - self.phase;
                const period: i64 = @max(1, self.period);
                const grid = if (self.mode == .super) from & -period else @divTrunc(from, period) * period;
                const place = grid + self.phase;
                break :blk @as(i32, @intCast(std.math.clamp(if (place < 0) self.phase else place, -std.math.maxInt(i32), std.math.maxInt(i32))));
            },
        };
        if (self.mode == .super or self.mode == .super_45) return if (distance < 0) -rounded else rounded;
        return if (distance >= 0) @max(rounded, 0) else @min(0 -% rounded, 0);
    }

    /// `grid` has 14 fraction bits.
    pub fn choose(self: *Rounding, mode: Mode, grid: i32, selector: i32) void {
        const period = switch (selector & 0xC0) {
            0 => @divTrunc(grid, 2),
            0x80 => grid * 2,
            else => grid,
        };
        const phase = switch (selector & 0x30) {
            0 => 0,
            0x10 => @divTrunc(period, 4),
            0x20 => @divTrunc(period, 2),
            else => @divTrunc(period * 3, 4),
        };
        const threshold = if (selector & 0x0F == 0) period - 1 else @divTrunc(((selector & 0x0F) - 4) * period, 8);
        self.* = .{ .mode = mode, .period = period >> 8, .phase = phase >> 8, .threshold = threshold >> 8 };
    }
};

pub const Zone = struct {
    /// Font units; scaled points for a glyph made of others. Empty for the twilight zone.
    unscaled: []const Point = &.{},
    original: []Point = &.{},
    points: []Point = &.{},
    flags: []Flags = &.{},
    contours: []const u16 = &.{},

    pub fn has(self: *const Zone, i: usize) bool {
        return i < self.points.len;
    }

    pub fn point(self: *const Zone, i: usize) Error!*Point {
        return if (i < self.points.len) &self.points[i] else error.Stopped;
    }

    pub fn before(self: *const Zone, i: usize) Error!*Point {
        return if (i < self.original.len) &self.original[i] else error.Stopped;
    }

    pub fn unit(self: *const Zone, i: usize) Point {
        return if (i < self.unscaled.len) self.unscaled[i] else .{};
    }

    pub fn flag(self: *const Zone, i: usize) Error!*Flags {
        return if (i < self.flags.len) &self.flags[i] else error.Stopped;
    }

    fn touched(self: *const Zone, i: usize, comptime axis: Axis) bool {
        return if (axis == .x) self.flags[i].touched_x else self.flags[i].touched_y;
    }

    /// Moves the points that no instruction touched along with those around them.
    pub fn interpolateUntouched(self: *Zone, comptime axis: Axis) void {
        var i: usize = 0;
        for (self.contours) |contour_end| {
            if (self.points.len == 0) return;
            const end = @min(contour_end, self.points.len - 1);
            const first = i;
            while (i <= end and !self.touched(i, axis)) i += 1;
            if (i > end) continue;
            const first_touched = i;
            var last_touched = i;
            i += 1;
            while (i <= end) : (i += 1) {
                if (!self.touched(i, axis)) continue;
                self.interpolate(axis, last_touched + 1, i, last_touched, i);
                last_touched = i;
            }
            if (last_touched == first_touched) {
                self.shift(axis, first, end, last_touched);
            } else {
                self.interpolate(axis, last_touched + 1, end + 1, last_touched, first_touched);
                self.interpolate(axis, first, first_touched, last_touched, first_touched);
            }
        }
    }

    fn shift(self: *Zone, comptime axis: Axis, first: usize, last: usize, by: usize) void {
        const field = @tagName(axis);
        const delta = @field(self.points[by], field) -% @field(self.original[by], field);
        if (delta == 0) return;
        for (self.points[first .. last + 1], first..) |*p, i| {
            if (i != by) @field(p, field) +%= delta;
        }
    }

    fn interpolate(self: *Zone, comptime axis: Axis, first: usize, end: usize, a: usize, b: usize) void {
        if (first >= end) return;
        const field = @tagName(axis);
        const swap = @field(self.unscaled[a], field) > @field(self.unscaled[b], field);
        const from = if (swap) b else a;
        const to = if (swap) a else b;
        const unit_from = @field(self.unscaled[from], field);
        const unit_to = @field(self.unscaled[to], field);
        const old_from = @field(self.original[from], field);
        const old_to = @field(self.original[to], field);
        const new_from = @field(self.points[from], field);
        const new_to = @field(self.points[to], field);
        const flat = new_from == new_to or unit_from == unit_to;
        const scale = if (flat) 0 else div(new_to -% new_from, unit_to -% unit_from);
        for (self.points[first..end], self.original[first..end], self.unscaled[first..end]) |*p, old, unscaled| {
            const v = @field(old, field);
            @field(p, field) = if (v <= old_from)
                v +% (new_from -% old_from)
            else if (v >= old_to)
                v +% (new_to -% old_to)
            else if (flat)
                new_from
            else
                new_from +% mul(@field(unscaled, field) -% unit_from, scale);
        }
    }
};

/// What the control value program may set for every glyph.
pub const Kept = struct {
    auto_flip: bool = true,
    cut_in: i32 = 68,
    delta_base: u16 = 9,
    delta_shift: u3 = 3,
    control: u8 = 0,
    min_distance: i32 = 64,
    single_width_cut_in: i32 = 0,
    single_width: i32 = 0,
    scale: i32,
    ppem: i32,
};

pub const Graphics = struct {
    kept: Kept,
    projection: Point = .{ .x = one },
    dual: Point = .{ .x = one },
    freedom: Point = .{ .x = one },
    projection_axis: Axis = .x,
    dual_axis: Axis = .x,
    freedom_axis: Axis = .x,
    /// The two vectors' product.
    along: i32 = one,
    rounding: Rounding = .{},
    /// The reference points.
    rp: [3]usize = @splat(0),
    loop: u32 = 1,
    /// Which zone each zone pointer means.
    zp: [3]u1 = @splat(glyph_zone),
    zones: [2]Zone,
    composite: bool = false,
    /// Text keeps its designed widths: nothing moves sideways, nor at all once
    /// the untouched points were interpolated on both axes.
    compatible: bool = true,
    done_x: bool = false,
    done_y: bool = false,

    pub const twilight = 0;
    pub const glyph_zone = 1;

    pub fn reset(self: *Graphics) void {
        self.* = .{ .kept = self.kept, .zones = self.zones, .composite = self.composite };
    }

    pub fn zone(self: *Graphics, pointer: u2) *Zone {
        return &self.zones[self.zp[pointer]];
    }

    pub fn inTwilight(self: *const Graphics, comptime pointers: []const u2) bool {
        inline for (pointers) |p| if (self.zp[p] == twilight) return true;
        return false;
    }

    pub fn frozen(self: *const Graphics) bool {
        return self.compatible and self.done_x and self.done_y;
    }

    pub fn vectorsChanged(self: *Graphics) void {
        self.along = if (self.freedom.x == one)
            self.projection.x
        else if (self.freedom.y == one)
            self.projection.y
        else
            (self.projection.x *% self.freedom.x +% self.projection.y *% self.freedom.y) >> 14;
        self.projection_axis = axisOf(self.projection);
        self.dual_axis = axisOf(self.dual);
        self.freedom_axis = if (self.along == one) axisOf(self.freedom) else .both;
        // Almost at right angles, points would fly away.
        if (@abs(self.along) < 0x400) self.along = one;
    }

    fn axisOf(v: Point) Axis {
        return if (v.x == one) .x else if (v.y == one) .y else .both;
    }

    fn measure(a: Point, b: Point, vector: Point, axis: Axis) i32 {
        const d = a.minus(b);
        return switch (axis) {
            .x => d.x,
            .y => d.y,
            .both => dot14(d, vector),
        };
    }

    pub fn project(self: *const Graphics, a: Point, b: Point) i32 {
        return measure(a, b, self.projection, self.projection_axis);
    }

    pub fn projectOriginal(self: *const Graphics, a: Point, b: Point) i32 {
        return measure(a, b, self.dual, self.dual_axis);
    }

    pub fn alongFreedom(self: *const Graphics, distance: i32) Point {
        return .{ .x = mul14(distance, self.freedom.x), .y = mul14(distance, self.freedom.y) };
    }

    /// The factor from unscaled points to pixels.
    pub fn unitScale(self: *const Graphics) i32 {
        return if (self.composite) 1 << 16 else self.kept.scale;
    }

    pub fn moveOriginal(self: *Graphics, pointer: u2, i: usize, distance: i32) Error!void {
        const p = try self.zone(pointer).before(i);
        switch (self.freedom_axis) {
            .x => p.x +%= distance,
            .y => p.y +%= distance,
            .both => {
                if (self.freedom.x != 0) p.x +%= mulDiv(distance, self.freedom.x, self.along);
                if (self.freedom.y != 0) p.y +%= mulDiv(distance, self.freedom.y, self.along);
            },
        }
    }

    pub fn move(self: *Graphics, pointer: u2, i: usize, distance: i32) Error!void {
        const z = self.zone(pointer);
        const p = try z.point(i);
        const flags = try z.flag(i);
        switch (self.freedom_axis) {
            .x => {
                if (!self.compatible) p.x +%= distance;
                flags.touched_x = true;
            },
            .y => {
                if (!self.frozen()) p.y +%= distance;
                flags.touched_y = true;
            },
            .both => {
                const horizontal = self.projection.y == 0;
                if (self.freedom.x != 0) {
                    if (!self.compatible or horizontal) p.x +%= mulDiv(distance, self.freedom.x, self.along);
                    flags.touched_x = true;
                }
                if (self.freedom.y != 0) {
                    if (!self.frozen() or horizontal) p.y +%= mulDiv(distance, self.freedom.y, self.along);
                    flags.touched_y = true;
                }
            },
        }
    }

    pub fn moveBy(self: *Graphics, i: usize, by: Point, touch: bool) Error!void {
        const z = self.zone(2);
        const p = try z.point(i);
        const flags = try z.flag(i);
        if (self.freedom.x != 0) {
            if (!self.compatible) p.x +%= by.x;
            if (touch) flags.touched_x = true;
        }
        if (self.freedom.y != 0) {
            if (!self.frozen()) p.y +%= by.y;
            if (touch) flags.touched_y = true;
        }
    }

    pub const Displacement = struct { zone: u1, point: usize, by: Point };

    /// How far the reference point was moved.
    pub fn displacement(self: *Graphics, opcode: u8) Error!Displacement {
        const pointer: u2 = if (opcode & 1 != 0) 0 else 1;
        const i = if (opcode & 1 != 0) self.rp[1] else self.rp[2];
        const z = self.zone(pointer);
        const distance = self.project((try z.point(i)).*, (try z.before(i)).*);
        return .{ .zone = self.zp[pointer], .point = i, .by = .{
            .x = mulDiv(distance, self.freedom.x, self.along),
            .y = mulDiv(distance, self.freedom.y, self.along),
        } };
    }
};
