//! The instructions that measure and move points.
//!
//! Derived from skrifa's interpreter, Copyright 2023 Fontations Developers (see
//! LICENSE.skrifa beside this package's sources), which follows FreeType's.

const std = @import("std");
const state = @import("bytecode_state.zig");
const Machine = @import("bytecode.zig").Machine;

const Error = state.Error;
const Graphics = state.Graphics;
const Point = state.Point;

const phantom_points = 4;

fn magnitude(v: i32) i32 {
    return if (v < 0) 0 -% v else v;
}

/// How often the instruction applies; the next one applies once again.
fn takeLoop(m: *Machine) Error!u32 {
    defer m.graphics.loop = 1;
    try m.spend(m.graphics.loop);
    return m.graphics.loop;
}

pub fn setVector(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    switch (op) {
        0x00...0x05 => {
            const v: Point = if (op & 1 != 0) .{ .x = 0x4000 } else .{ .y = 0x4000 };
            if (op < 4) {
                g.projection = v;
                g.dual = v;
            }
            if (op & 2 == 0) g.freedom = v;
        },
        0x06...0x09 => {
            const a = m.popIndex();
            const b = m.popIndex();
            const v = lineVector((try g.zone(1).point(b)).*, (try g.zone(2).point(a)).*, op & 1 == 0);
            if (op < 8) {
                g.projection = v;
                g.dual = v;
            } else g.freedom = v;
        },
        0x0A, 0x0B => {
            const y: i16 = @truncate(m.pop());
            const x: i16 = @truncate(m.pop());
            if (x != 0 or y != 0) {
                const v = state.normalize(x, y);
                if (op == 0x0A) g.projection = v else g.freedom = v;
            }
            if (op == 0x0A) g.dual = g.projection;
        },
        else => {
            const v = if (op == 0x0C) g.projection else g.freedom;
            try m.push(v.x);
            return m.push(v.y);
        },
    }
    g.vectorsChanged();
}

pub fn setDualVector(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    const a = m.popIndex();
    const b = m.popIndex();
    const parallel = op & 1 == 0;
    g.dual = lineVector((try g.zone(1).before(b)).*, (try g.zone(2).before(a)).*, parallel);
    g.projection = lineVector((try g.zone(1).point(b)).*, (try g.zone(2).point(a)).*, parallel);
    g.vectorsChanged();
}

fn lineVector(a: Point, b: Point, parallel: bool) Point {
    const x = a.x -% b.x;
    const y = a.y -% b.y;
    if (x == 0 and y == 0) return .{ .x = 0x4000 };
    return if (parallel) state.normalize(x, y) else state.normalize(0 -% y, x);
}

pub fn intersect(m: *Machine) Error!void {
    const g = &m.graphics;
    const b1 = m.popIndex();
    const b0 = m.popIndex();
    const a1 = m.popIndex();
    const a0 = m.popIndex();
    const i = m.popIndex();
    const pa0 = (try g.zone(1).point(a0)).*;
    const pa1 = (try g.zone(1).point(a1)).*;
    const pb0 = (try g.zone(0).point(b0)).*;
    const pb1 = (try g.zone(0).point(b1)).*;
    const p = try g.zone(2).point(i);
    const dbx = pb1.x -% pb0.x;
    const dby = pb1.y -% pb0.y;
    const dax = pa1.x -% pa0.x;
    const day = pa1.y -% pa0.y;
    const dx = pb0.x -% pa0.x;
    const dy = pb0.y -% pa0.y;
    const across = state.mulDiv(dax, 0 -% dby, 64) +% state.mulDiv(day, dbx, 64);
    const along = state.mulDiv(dax, dbx, 64) +% state.mulDiv(day, dby, 64);
    if (magnitude(across) *% 19 > magnitude(along)) {
        const v = state.mulDiv(dx, 0 -% dby, 64) +% state.mulDiv(dy, dbx, 64);
        p.* = .{ .x = pa0.x +% state.mulDiv(v, dax, across), .y = pa0.y +% state.mulDiv(v, day, across) };
    } else {
        // The lines are almost parallel.
        p.* = .{
            .x = @divTrunc(pa0.x +% pa1.x +% pb0.x +% pb1.x, 4),
            .y = @divTrunc(pa0.y +% pa1.y +% pb0.y +% pb1.y, 4),
        };
    }
    const flags = try g.zone(2).flag(i);
    flags.touched_x = true;
    flags.touched_y = true;
}

pub fn alignPoints(m: *Machine) Error!void {
    const g = &m.graphics;
    const b = m.popIndex();
    const a = m.popIndex();
    const half = @divTrunc(g.project((try g.zone(0).point(b)).*, (try g.zone(1).point(a)).*), 2);
    try g.move(1, a, half);
    try g.move(0, b, 0 -% half);
}

pub fn untouch(m: *Machine) Error!void {
    const g = &m.graphics;
    const flags = try g.zone(0).flag(m.popIndex());
    if (g.freedom.x != 0) flags.touched_x = false;
    if (g.freedom.y != 0) flags.touched_y = false;
}

pub fn touchPoint(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    const i = m.popIndex();
    if (g.zone(0).has(i)) {
        const at = g.project(g.zone(0).points[i], .{});
        try g.move(0, i, if (op & 1 != 0) g.rounding.apply(at) -% at else 0);
    }
    g.rp[0] = i;
    g.rp[1] = i;
}

pub fn moveIndirect(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    const entry = m.popIndex();
    const i = m.popIndex();
    if (entry >= m.memory.cvt.len) return error.Stopped;
    var wanted = m.memory.cvt[entry];
    if (g.inTwilight(&.{0})) {
        const before = try g.zone(0).before(i);
        before.* = g.alongFreedom(wanted);
        (try g.zone(0).point(i)).* = before.*;
    }
    const at = g.project((try g.zone(0).point(i)).*, .{});
    if (op & 1 != 0) {
        if (magnitude(wanted -% at) > g.kept.cut_in) wanted = at;
        wanted = g.rounding.apply(wanted);
    }
    try g.move(0, i, wanted -% at);
    g.rp[0] = i;
    g.rp[1] = i;
}

pub fn moveStackIndirect(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    const wanted = m.pop();
    const i = m.popIndex();
    if (!g.zone(1).has(i) or !g.zone(0).has(g.rp[0])) return;
    if (g.inTwilight(&.{1})) {
        (try g.zone(1).before(i)).* = (try g.zone(0).before(g.rp[0])).*;
        try g.moveOriginal(1, i, wanted);
        (try g.zone(1).point(i)).* = (try g.zone(1).before(i)).*;
    }
    const at = g.project(g.zone(1).points[i], g.zone(0).points[g.rp[0]]);
    try g.move(1, i, wanted -% at);
    moved(g, i, op & 1 != 0);
}

fn moved(g: *Graphics, i: usize, becomes_reference: bool) void {
    g.rp[1] = g.rp[0];
    g.rp[2] = i;
    if (becomes_reference) g.rp[0] = i;
}

fn atLeast(minimum: i32, original: i32, wanted: i32) i32 {
    return if (original >= 0) @max(wanted, minimum) else @min(wanted, 0 -% minimum);
}

pub fn moveDirect(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    const i = m.popIndex();
    const becomes_reference = op & 16 != 0;
    if (!g.zone(1).has(i) or !g.zone(0).has(g.rp[0])) return moved(g, i, becomes_reference);
    var original = if (g.inTwilight(&.{ 0, 1 }))
        g.projectOriginal((try g.zone(1).before(i)).*, (try g.zone(0).before(g.rp[0])).*)
    else
        state.mul(g.projectOriginal(g.zone(1).unit(i), g.zone(0).unit(g.rp[0])), g.unitScale());
    const cut_in = g.kept.single_width_cut_in;
    const width = g.kept.single_width;
    if (cut_in > 0 and original < width +% cut_in and original > width -% cut_in) {
        original = if (original >= 0) width else 0 -% width;
    }
    var wanted = if (op & 4 != 0) g.rounding.apply(original) else original;
    if (op & 8 != 0) wanted = atLeast(g.kept.min_distance, original, wanted);
    const at = g.project(g.zone(1).points[i], g.zone(0).points[g.rp[0]]);
    try g.move(1, i, wanted -% at);
    moved(g, i, becomes_reference);
}

pub fn moveIndirectRelative(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    // One more than the entry, so that -1 stands for no distance.
    const entry = std.math.cast(usize, m.pop() +% 1) orelse std.math.maxInt(usize);
    const i = m.popIndex();
    const becomes_reference = op & 16 != 0;
    if (!g.zone(1).has(i) or !g.zone(0).has(g.rp[0]) or entry > m.memory.cvt.len) return moved(g, i, becomes_reference);
    var control = if (entry == 0) 0 else m.memory.cvt[entry - 1];
    if (magnitude(control -% g.kept.single_width) < g.kept.single_width_cut_in) {
        control = if (control >= 0) g.kept.single_width else 0 -% g.kept.single_width;
    }
    if (g.inTwilight(&.{1})) {
        const from = (try g.zone(0).before(g.rp[0])).*;
        const by = g.alongFreedom(control);
        const place: Point = .{ .x = from.x +% by.x, .y = from.y +% by.y };
        (try g.zone(1).before(i)).* = place;
        g.zone(1).points[i] = place;
    }
    const original = g.projectOriginal((try g.zone(1).before(i)).*, (try g.zone(0).before(g.rp[0])).*);
    const at = g.project(g.zone(1).points[i], g.zone(0).points[g.rp[0]]);
    if (g.kept.auto_flip and original ^ control < 0) control = 0 -% control;
    var wanted = control;
    if (op & 4 != 0) {
        if (g.zp[0] == g.zp[1] and magnitude(control -% original) > g.kept.cut_in) wanted = original;
        wanted = g.rounding.apply(wanted);
    }
    if (op & 8 != 0) wanted = atLeast(g.kept.min_distance, original, wanted);
    try g.move(1, i, wanted -% at);
    moved(g, i, becomes_reference);
}

pub fn alignToReference(m: *Machine) Error!void {
    const g = &m.graphics;
    for (0..try takeLoop(m)) |_| {
        const i = m.popIndex();
        const at = g.project((try g.zone(1).point(i)).*, (try g.zone(0).point(g.rp[0])).*);
        try g.move(1, i, 0 -% at);
    }
}

pub fn interpolate(m: *Machine) Error!void {
    const g = &m.graphics;
    const count = try takeLoop(m);
    if (!g.zone(0).has(g.rp[1]) or !g.zone(1).has(g.rp[2])) return;
    const twilight = g.inTwilight(&.{ 0, 1, 2 });
    const base = if (twilight) (try g.zone(0).before(g.rp[1])).* else g.zone(0).unit(g.rp[1]);
    const now = g.zone(0).points[g.rp[1]];
    const old_range = g.projectOriginal(if (twilight) (try g.zone(1).before(g.rp[2])).* else g.zone(1).unit(g.rp[2]), base);
    const new_range = g.project(g.zone(1).points[g.rp[2]], now);
    for (0..count) |_| {
        const i = m.popIndex();
        if (!g.zone(2).has(i)) continue;
        const original = g.projectOriginal(if (twilight) (try g.zone(2).before(i)).* else g.zone(2).unit(i), base);
        const at = g.project(g.zone(2).points[i], now);
        const wanted = if (original == 0 or old_range == 0) original else state.mulDiv(original, new_range, old_range);
        try g.move(2, i, wanted -% at);
    }
}

pub fn shiftPoints(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    const d = try g.displacement(op);
    for (0..try takeLoop(m)) |_| try g.moveBy(m.popIndex(), d.by, true);
}

pub fn shiftContour(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    const contour = m.popIndex();
    const z = g.zone(2);
    if (contour >= z.contours.len) return;
    const start = if (contour == 0) 0 else @as(usize, z.contours[contour - 1]) + 1;
    const end = if (g.inTwilight(&.{2})) z.points.len else @as(usize, z.contours[contour]) + 1;
    try shiftRange(m, try g.displacement(op), start, end, true);
}

pub fn shiftZone(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    if (m.popIndex() > 1) return error.Stopped;
    const count = g.zone(2).points.len;
    const end = if (g.inTwilight(&.{2})) count else count -| phantom_points;
    try shiftRange(m, try g.displacement(op), 0, end, false);
}

fn shiftRange(m: *Machine, d: Graphics.Displacement, start: usize, end: usize, touch: bool) Error!void {
    try m.spend(end -| start);
    var i = start;
    while (i < end) : (i += 1) {
        if (d.zone != m.graphics.zp[2] or d.point != i) try m.graphics.moveBy(i, d.by, touch);
    }
}

pub fn shiftPixels(m: *Machine) Error!void {
    const g = &m.graphics;
    const by = g.alongFreedom(m.pop());
    const twilight = g.inTwilight(&.{ 0, 1, 2 });
    for (0..try takeLoop(m)) |_| {
        const i = m.popIndex();
        const allowed = !g.compatible or twilight or !g.frozen() and
            (g.composite and g.freedom.y != 0 or (try g.zone(2).flag(i)).touched_y);
        if (allowed) try g.moveBy(i, by, true);
    }
}

pub fn deltaPoints(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    var pairs = m.popPairs();
    const wanted = m.deltaSize(if (op == 0x5D) 0 else op - 0x70) orelse return;
    try m.spend(pairs.values.len / 2);
    while (pairs.next()) |pair| {
        if (!g.zone(0).has(pair.at) or pair.argument & 0xF0 != wanted) continue;
        const allowed = !g.compatible or !g.frozen() and
            (g.composite and g.freedom.y != 0 or (try g.zone(0).flag(pair.at)).touched_y);
        if (allowed) try g.move(0, pair.at, m.deltaDistance(pair.argument));
    }
}

pub fn flip(m: *Machine) Error!void {
    const g = &m.graphics;
    for (0..try takeLoop(m)) |_| {
        const i = m.popIndex();
        if (g.frozen()) continue;
        const flags = try g.zones[Graphics.glyph_zone].flag(i);
        flags.on_curve = !flags.on_curve;
    }
}

pub fn flipRange(m: *Machine, on_curve: bool) Error!void {
    const g = &m.graphics;
    const last = m.popIndex();
    const first = m.popIndex();
    if (g.frozen()) return;
    const flags = g.zones[Graphics.glyph_zone].flags;
    if (last >= flags.len or first > last +| 1) return error.Stopped;
    try m.spend(last + 1 - first);
    for (flags[first .. last + 1]) |*f| f.on_curve = on_curve;
}

pub fn coordinate(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    const i = m.popIndex();
    if (!g.zone(2).has(i)) return m.push(0);
    try m.push(if (op & 1 != 0) g.projectOriginal((try g.zone(2).before(i)).*, .{}) else g.project(g.zone(2).points[i], .{}));
}

pub fn setCoordinate(m: *Machine) Error!void {
    const g = &m.graphics;
    const wanted = m.pop();
    const i = m.popIndex();
    const at = g.project((try g.zone(2).point(i)).*, .{});
    try g.move(2, i, wanted -% at);
    if (g.inTwilight(&.{2})) (try g.zone(2).before(i)).* = g.zone(2).points[i];
}

pub fn distance(m: *Machine, op: u8) Error!void {
    const g = &m.graphics;
    const a = m.popIndex();
    const b = m.popIndex();
    if (!g.zone(0).has(b) or !g.zone(1).has(a)) return m.push(0);
    try m.push(if (op & 1 != 0)
        g.project(g.zone(0).points[b], g.zone(1).points[a])
    else if (g.inTwilight(&.{ 0, 1 }))
        g.projectOriginal((try g.zone(0).before(b)).*, (try g.zone(1).before(a)).*)
    else
        state.mul(g.projectOriginal(g.zone(0).unit(b), g.zone(1).unit(a)), g.unitScale()));
}
