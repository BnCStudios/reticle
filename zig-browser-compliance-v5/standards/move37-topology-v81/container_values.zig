//! Bounded CSS Conditional 5 container *size* query evaluator.
//! The host supplies nearest-first, computed ancestor facts, not the subject,
//! a viewport, border box, or guessed pre-layout dimensions. Only a true
//! result activates a rule. This module is not integrated into layout.
const std = @import("std");

pub const State = enum {
    matches,
    does_not_match,
    unknown,

    pub fn negate(self: State) State {
        return switch (self) {
            .matches => .does_not_match,
            .does_not_match => .matches,
            .unknown => .unknown,
        };
    }
};

pub const WritingMode = enum { horizontal, vertical };
pub const SizeContainment = enum { none, inline_size, size };
pub const ContentBox = struct { width: f64, height: f64 };
pub const Ancestor = struct {
    names: []const []const u8 = &.{},
    containment: SizeContainment = .none,
    writing_mode: WritingMode = .horizontal,
    // Missing box or unavailable proved layout: keep the result unknown.
    content_box: ?ContentBox = null,
};

const Axis = enum {
    width,
    height,
    inline_size,
    block_size,
    fn physical(self: Axis, mode: WritingMode) Axis {
        return switch (self) {
            .width, .height => self,
            .inline_size => if (mode == .horizontal) .width else .height,
            .block_size => if (mode == .horizontal) .height else .width,
        };
    }
};
const Comparison = enum { equal, min, max, greater, less };
const Length = struct {
    value: f64,
    unit: enum { px, rem },
};
const Atom = struct { axis: Axis, comparison: Comparison, length: Length };
const Operator = enum { one, all, either };
const ws = " \t\r\n\x0c";
const max_ancestors = 512;
const max_names = 16;
const max_atoms = 8;
const max_px: f64 = 16_777_216;

pub const Query = struct {
    // Query borrows a slice of the original stylesheet's verified prelude.
    name: ?[]const u8 = null,
    atoms: [max_atoms]Atom = undefined,
    count: usize = 0,
    op: Operator = .one,
    negated: bool = false,

    pub const Dependencies = struct { width: bool = false, height: bool = false, root_font: bool = false };

    pub fn requirements(self: Query, mode: WritingMode) Dependencies {
        var out: Dependencies = .{};
        for (self.atoms[0..self.count]) |atom| {
            switch (atom.axis.physical(mode)) {
                .width => out.width = true,
                .height => out.height = true,
                else => unreachable,
            }
            out.root_font = out.root_font or atom.length.unit == .rem;
        }
        return out;
    }

    pub fn eligible(self: Query, ancestor: Ancestor) bool {
        if (self.count == 0 or self.count > max_atoms or ancestor.names.len > max_names) return false;
        if (self.name) |name| {
            var found = false;
            for (ancestor.names) |n| if (std.mem.eql(u8, name, n)) {
                found = true;
                break;
            };
            if (!found) return false;
        }
        if (ancestor.containment == .none) return false;
        if (ancestor.containment == .inline_size) {
            const contained_axis = Axis.inline_size.physical(ancestor.writing_mode);
            for (self.atoms[0..self.count]) |atom|
                if (atom.axis.physical(ancestor.writing_mode) != contained_axis) return false;
        }
        return true;
    }

    pub fn evaluate(self: Query, ancestors: []const Ancestor, root_font_px: ?f64) State {
        if (ancestors.len > max_ancestors or self.count == 0 or self.count > max_atoms) return .unknown;
        for (ancestors) |ancestor| {
            if (ancestor.names.len > max_names) return .unknown;
            if (!self.eligible(ancestor)) continue;
            const box = ancestor.content_box orelse return .unknown;
            var result: State = if (self.op == .either) .does_not_match else .matches;
            for (self.atoms[0..self.count]) |atom| {
                const actual = if (atom.axis.physical(ancestor.writing_mode) == .width) box.width else box.height;
                const branch = resolveLength(atom.length, root_font_px, actual, atom.comparison);
                result = combine(result, branch, self.op == .either);
            }
            return if (self.negated) result.negate() else result;
        }
        return .unknown;
    }
};

fn combine(a: State, b: State, either: bool) State {
    const decisive: State = if (either) .matches else .does_not_match;
    if (a == decisive or b == decisive) return decisive;
    if (a == .unknown or b == .unknown) return .unknown;
    return if (either) .does_not_match else .matches;
}

fn finiteSize(x: f64) bool {
    return std.math.isFinite(x) and x >= 0 and x <= max_px;
}

fn resolveLength(threshold_length: Length, root_font_px: ?f64, actual: f64, op: Comparison) State {
    if (!finiteSize(actual)) return .unknown;
    const factor: f64 = switch (threshold_length.unit) {
        .px => 1,
        .rem => root_font_px orelse return .unknown,
    };
    if (!finiteSize(factor) or factor == 0) return .unknown;
    const threshold = threshold_length.value * factor;
    if (!finiteSize(threshold)) return .unknown;
    const match = switch (op) {
        .equal => actual == threshold,
        .min => actual >= threshold,
        .max => actual <= threshold,
        .greater => actual > threshold,
        .less => actual < threshold,
    };
    return if (match) .matches else .does_not_match;
}

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, ws);
}
fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn eatWord(rest: *[]const u8, expected: []const u8) bool {
    const raw = rest.*;
    if (raw.len <= expected.len or !eq(raw[0..expected.len], expected) or
        std.mem.indexOfScalar(u8, ws, raw[expected.len]) == null) return false;
    rest.* = trim(raw[expected.len..]);
    return true;
}
fn isIdent(s: []const u8) bool {
    if (s.len == 0 or s.len > 48) return false;
    const start: usize = if (s[0] == '-') 1 else 0;
    if (start == s.len or !(std.ascii.isAlphabetic(s[start]) or s[start] == '_' or s[start] == '-')) return false;
    for (s[start + 1 ..]) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) return false;
    for ([_][]const u8{ "none", "not", "and", "or", "default", "initial", "inherit", "unset", "revert", "revert-layer" }) |reserved|
        if (eq(s, reserved)) return false;
    return true;
}

fn axis(s: []const u8) ?Axis {
    if (eq(s, "width")) return .width;
    if (eq(s, "height")) return .height;
    if (eq(s, "inline-size")) return .inline_size;
    if (eq(s, "block-size")) return .block_size;
    return null;
}
fn length(raw: []const u8) ?Length {
    const s = trim(raw);
    var i: usize = 0;
    if (i < s.len and s[i] == '+') i += 1;
    const start = i;
    while (i < s.len and std.ascii.isDigit(s[i])) : (i += 1) {}
    if (i < s.len and s[i] == '.') {
        i += 1;
        const fraction = i;
        while (i < s.len and std.ascii.isDigit(s[i])) : (i += 1) {}
        if (i == fraction) return null;
    }
    if (i == start or i > 24) return null;
    const value = std.fmt.parseFloat(f64, s[0..i]) catch return null;
    if (!finiteSize(value)) return null;
    if (eq(s[i..], "px") or (s[i..].len == 0 and value == 0)) return .{ .value = value, .unit = .px };
    if (eq(s[i..], "rem")) return .{ .value = value, .unit = .rem };
    return null;
}
fn parseAtom(raw: []const u8) ?Atom {
    if (std.mem.indexOfScalar(u8, raw, ':')) |colon| {
        var name = trim(raw[0..colon]);
        const cmp: Comparison = if (std.ascii.startsWithIgnoreCase(name, "min-")) min: {
            name = name[4..];
            break :min .min;
        } else if (std.ascii.startsWithIgnoreCase(name, "max-")) max: {
            name = name[4..];
            break :max .max;
        } else .equal;
        return .{ .axis = axis(name) orelse return null, .comparison = cmp, .length = length(raw[colon + 1 ..]) orelse return null };
    }
    const at = std.mem.indexOfAny(u8, raw, "<>=") orelse return null;
    const feature = axis(trim(raw[0..at])) orelse return null;
    var pos = at + 1;
    const inclusive = pos < raw.len and raw[pos] == '=';
    if (inclusive) pos += 1;
    const cmp: Comparison = switch (raw[at]) {
        '>' => if (inclusive) .min else .greater,
        '<' => if (inclusive) .max else .less,
        '=' => if (inclusive) return null else .equal,
        else => unreachable,
    };
    return .{ .axis = feature, .comparison = cmp, .length = length(raw[pos..]) orelse return null };
}

/// Closed grammar: optional single ASCII name, flat and/or query, or
/// single negated term; physical/logical size, finite decimal px/rem,
/// and a left-hand feature. Nested groups, ranges requiring two bounds,
/// style/scroll state, escapes and unsupported units are unproven.
pub fn parse(raw: []const u8) ?Query {
    if (raw.len == 0 or raw.len > 512) return null;
    var rest = trim(raw);
    var out: Query = .{};
    if (rest.len == 0) return null;
    out.negated = eatWord(&rest, "not");
    if (!out.negated and rest[0] != '(') {
        const name_end = std.mem.indexOfAny(u8, rest, ws) orelse return null;
        const name = rest[0..name_end];
        if (!isIdent(name)) return null;
        out.name = name;
        rest = trim(rest[name_end..]);
        out.negated = eatWord(&rest, "not");
    }
    while (rest.len != 0 and rest[0] == '(') {
        const close = std.mem.indexOfScalar(u8, rest, ')') orelse return null;
        if (out.count == max_atoms) return null;
        out.atoms[out.count] = parseAtom(trim(rest[1..close])) orelse return null;
        out.count += 1;
        rest = trim(rest[close + 1 ..]);
        if (rest.len == 0) return out;
        if (out.negated) return null;
        if (eatWord(&rest, "and")) {
            if (out.op == .either) return null;
            out.op = .all;
        } else if (eatWord(&rest, "or")) {
            if (out.op == .all) return null;
            out.op = .either;
        } else return null;
    }
    return null;
}

pub fn evaluate(raw: []const u8, ancestors: []const Ancestor, root_font_px: ?f64) State {
    const query = parse(raw) orelse return .unknown;
    return query.evaluate(ancestors, root_font_px);
}

fn boxed(width: f64, height: f64, containment: SizeContainment) Ancestor {
    return .{ .containment = containment, .content_box = .{ .width = width, .height = height } };
}

test "exact Vercel and Tailwind queries use content box and real root rem length" {
    const vercel = "not (min-width:1200px)";
    const tailwind = "not (min-width:28rem)";
    const expect = std.testing.expectEqual;
    try expect(State.matches, evaluate(vercel, &.{boxed(1176, 20, .inline_size)}, 16));
    try expect(State.does_not_match, evaluate(vercel, &.{boxed(1200, 20, .inline_size)}, 16));
    try expect(State.matches, evaluate(tailwind, &.{boxed(500, 20, .inline_size)}, 20));
    try expect(State.does_not_match, evaluate(tailwind, &.{boxed(560, 20, .inline_size)}, 20));
    try expect(State.unknown, evaluate(tailwind, &.{boxed(500, 20, .none)}, 20));
    try expect(State.unknown, evaluate(tailwind, &.{boxed(500, 20, .inline_size)}, null));
    try expect(State.unknown, evaluate(tailwind, &.{}, 20));
}

test "nearest eligible container honors names and its own writing mode" {
    const expect = std.testing.expectEqual;
    var near = boxed(300, 240, .inline_size);
    near.names = &.{ "Main", "other" };
    var far = boxed(800, 100, .size);
    far.names = &.{"main"};
    const ancestors = [_]Ancestor{ near, far };
    try expect(State.does_not_match, evaluate("(min-width:600px)", &ancestors, 16));
    try expect(State.matches, evaluate("main (min-width:600px)", &ancestors, 16));
    try expect(State.unknown, evaluate("miss not (min-width:600px)", &ancestors, 16));
    near.writing_mode = .vertical;
    try expect(State.matches, evaluate("(inline-size >= 200px)", &.{near}, 16));
    try expect(State.matches, evaluate("(width >= 500px)", &.{ near, far }, 16));
    try expect(State.unknown, evaluate("not (block-size >= 600px)", &.{near}, 16));
}

test "all queried axes select one container even through disjunction" {
    const near = boxed(300, 900, .inline_size);
    const far = boxed(800, 100, .size);
    const expect = std.testing.expectEqual;
    try expect(State.matches, evaluate("(width > 700px) or (height > 600px)", &.{ near, far }, 16));
    try expect(State.does_not_match, evaluate("(width > 700px) and (height > 600px)", &.{ near, far }, 16));
    try expect(State.unknown, evaluate("(width > 200px) or (height > 600px)", &.{near}, 16));
    const unlaid: Ancestor = .{ .containment = .size };
    try expect(State.unknown, evaluate("not (width >= 2000px)", &.{ unlaid, far }, 16));
    try expect(State.unknown, evaluate("not (width >= 500px)", &.{boxed(std.math.nan(f64), 100, .size)}, 16));
}

test "unmodeled grammar remains unknown even under not" {
    const expect = std.testing.expectEqual;
    const ancestors = &.{boxed(500, 400, .size)};
    for ([_][]const u8{
        "not (min-width:NaNpx)",                              "not (min-width:infrem)",
        "not (min-width:1e1000px)",                           "(width >= 5vw)",
        "style(color:green)",                                 "normal style(--mode:desktop)",
        "not ((width:500px) or (color:srgb))",                "(width:500px) or (bogus:10px)",
        "(width:500px) and (height:500px) or (height:400px)",
    }) |q| try expect(State.unknown, evaluate(q, ancestors, 16));
    try expect(State.matches, evaluate("not (width > 500.5px)", ancestors, 16));
}
