//! Bounded native CSS Typed OM numeric objects (CSS Typed OM Level 1).
//! Authored numbers and dimensions never resolve through layout implicitly.
const std = @import("std");
const Values = @import("cssom_values.zig");
const Decl = @import("cssom_declarations.zig");

pub const Fault = error{ TypeError, SyntaxError, RangeError, Unsupported };
pub const Base = enum { length, angle, time, frequency, resolution, flex, percent };
pub const Type = struct {
    powers: [7]i8 = @splat(0),
    percent_hint: ?Base = null,

    pub fn unit(base: ?Base) Type {
        var t: Type = .{};
        if (base) |b| t.powers[@backingInt(b)] = 1;
        return t;
    }

    fn hint(self: Type, base: Base) Fault!Type {
        if (self.percent_hint) |previous| if (previous != base) return error.TypeError;
        var result = self;
        if (base != .percent) {
            const i = @backingInt(base);
            const p = @backingInt(Base.percent);
            result.powers[i] = std.math.add(i8, result.powers[i], result.powers[p]) catch return error.Unsupported;
            result.powers[p] = 0;
        }
        result.percent_hint = base;
        return result;
    }

    fn samePowers(a: Type, b: Type) bool {
        return std.mem.eql(i8, &a.powers, &b.powers);
    }

    pub fn add(a: Type, b: Type) Fault!Type {
        if (a.percent_hint orelse b.percent_hint) |h| {
            const x = try a.hint(h);
            const y = try b.hint(h);
            if (!x.samePowers(y)) return error.TypeError;
            return x;
        }
        if (a.samePowers(b)) return a;
        // Without a percentage power there is no alternate basis to try.
        const p = @backingInt(Base.percent);
        if (a.powers[p] == 0 and b.powers[p] == 0) return error.TypeError;
        for (std.enums.values(Base)) |h| {
            if (h == .percent) continue;
            const x = try a.hint(h);
            const y = try b.hint(h);
            if (x.samePowers(y)) return x;
        }
        return error.TypeError;
    }

    pub fn product(a: Type, b: Type) Fault!Type {
        const basis = a.percent_hint orelse b.percent_hint;
        var result = if (basis) |h| try a.hint(h) else a;
        const rhs = if (basis) |h| try b.hint(h) else b;
        for (&result.powers, rhs.powers) |*value, rhs_power|
            value.* = std.math.add(i8, value.*, rhs_power) catch return error.Unsupported;
        return result;
    }

    pub fn inverse(t: Type) Fault!Type {
        var result = t;
        for (&result.powers) |*power| power.* = std.math.negate(power.*) catch return error.Unsupported;
        return result;
    }
};

pub const Unit = enum {
    number,
    percent,
    px,
    cm,
    mm,
    q,
    in,
    pc,
    pt,
    em,
    ex,
    cap,
    ch,
    ic,
    rem,
    rex,
    rcap,
    rch,
    ric,
    lh,
    rlh,
    vw,
    vh,
    vi,
    vb,
    vmin,
    vmax,
    svw,
    svh,
    svi,
    svb,
    svmin,
    svmax,
    lvw,
    lvh,
    lvi,
    lvb,
    lvmin,
    lvmax,
    dvw,
    dvh,
    dvi,
    dvb,
    dvmin,
    dvmax,
    cqw,
    cqh,
    cqi,
    cqb,
    cqmin,
    cqmax,
    deg,
    rad,
    grad,
    turn,
    s,
    ms,
    hz,
    khz,
    dpi,
    dpcm,
    dppx,
    fr,

    pub fn lookup(name: []const u8) ?Unit {
        for (std.enums.values(Unit)) |unit| if (std.ascii.eqlIgnoreCase(name, @tagName(unit))) return unit;
        return null;
    }

    pub fn base(unit: Unit) ?Base {
        return switch (unit) {
            .number => null,
            .percent => .percent,
            .deg, .rad, .grad, .turn => .angle,
            .s, .ms => .time,
            .hz, .khz => .frequency,
            .dpi, .dpcm, .dppx => .resolution,
            .fr => .flex,
            else => .length,
        };
    }

    fn factor(unit: Unit) ?f64 {
        return switch (unit) {
            .number, .percent, .px, .deg, .s, .hz, .dppx, .fr => 1,
            .cm => 96.0 / 2.54,
            .mm => 96.0 / 25.4,
            .q => 96.0 / 101.6,
            .in => 96,
            .pc => 16,
            .pt => 4.0 / 3.0,
            .rad => 180.0 / std.math.pi,
            .grad => 0.9,
            .turn => 360,
            .ms => 0.001,
            .khz => 1000,
            .dpi => 1.0 / 96.0,
            .dpcm => 2.54 / 96.0,
            else => null,
        };
    }

    fn suffix(unit: Unit) []const u8 {
        return switch (unit) {
            .number => "",
            .percent => "%",
            else => @tagName(unit),
        };
    }

    /// Factory identifiers are the actual case-sensitive JS namespace keys.
    pub fn factoryName(unit: Unit) []const u8 {
        return switch (unit) {
            .q => "Q",
            .hz => "Hz",
            .khz => "kHz",
            else => @tagName(unit),
        };
    }
};

pub const Value = struct {
    magnitude: f64,
    unit: Unit,

    pub fn init(magnitude: f64, name: []const u8) Fault!Value {
        if (!std.math.isFinite(magnitude)) return error.TypeError;
        return .{ .magnitude = magnitude, .unit = Unit.lookup(name) orelse return error.TypeError };
    }

    pub fn factory(name: []const u8, magnitude: f64) Fault!Value {
        const unit = Unit.lookup(name) orelse return error.TypeError;
        if (!std.mem.eql(u8, name, unit.factoryName())) return error.TypeError;
        return init(magnitude, name);
    }

    pub fn set(self: *Value, magnitude: f64) Fault!void {
        if (!std.math.isFinite(magnitude)) return error.TypeError;
        self.magnitude = magnitude;
    }

    pub fn numericType(self: Value) Type {
        return Type.unit(self.unit.base());
    }

    pub fn to(self: Value, name: []const u8) Fault!Value {
        const unit = Unit.lookup(name) orelse return error.SyntaxError;
        if (unit == self.unit) return self;
        if (self.unit.base() != unit.base()) return error.TypeError;
        const src = self.unit.factor() orelse return error.TypeError;
        const dst = unit.factor() orelse return error.TypeError;
        return init(self.magnitude * (src / dst), @tagName(unit));
    }

    pub fn serialize(self: Value) Fault!Values.Serial {
        var out: Values.Serial = .{};
        out.num(self.magnitude) catch return error.Unsupported;
        out.add(self.unit.suffix()) catch return error.Unsupported;
        return out;
    }
};

fn parseCanonical(source: []const u8) Fault!Value {
    if (std.mem.endsWith(u8, source, "%")) {
        return .{ .magnitude = @import("font_length.zig").number(source[0 .. source.len - 1]) orelse return error.Unsupported, .unit = .percent };
    }
    var cut = source.len;
    while (cut != 0 and std.ascii.isAlphabetic(source[cut - 1])) cut -= 1;
    const name = if (cut == source.len) "number" else source[cut..];
    const magnitude = @import("font_length.zig").number(source[0..cut]) orelse return error.Unsupported;
    return initValue(magnitude, name);
}

fn initValue(magnitude: f64, name: []const u8) Fault!Value {
    return Value.init(magnitude, name) catch return error.Unsupported;
}

/// Only the numeric-object lane: keyword, resource and compound values must
/// use different Typed OM subclasses, not masquerade as CSSUnitValue.
pub fn parseProperty(property: []const u8, source: []const u8) Fault!Value {
    switch (@import("cascade.zig").specifiedValue(property, source)) {
        .valid => |canonical| return parseCanonical(canonical.slice()),
        .invalid => return error.TypeError,
        .unsupported => return error.Unsupported,
    }
}

/// attributeStyleMap reads a detached snapshot. Object mutation does not
/// write back to the declaration block unless later explicitly set.
pub fn fromDeclaration(block: *const Decl.Block, property: []const u8) Fault!Value {
    const entry = block.get(property) catch return error.Unsupported;
    if (entry.value.len == 0) return error.TypeError;
    return parseCanonical(entry.value.slice());
}

pub const Op = enum { unit, sum, product, negate, invert, min, max, clamp };
pub const Index = u8;
const Node = struct {
    kind: Op,
    value: Value = .{ .magnitude = 0, .unit = .number },
    args: [8]Index = undefined,
    len: usize = 0,
    depth: u8 = 0,
    numeric_type: Type,
};

/// A polynomial over *specific* retained units. Relative units never acquire
/// a contextual length; compatible absolute units share the canonical unit.
const UnitMap = [std.enums.values(Unit).len]i8;
const Term = struct {
    number: f64,
    units: UnitMap = @splat(0),

    fn primitive(v: Value) Term {
        var term: Term = .{ .number = v.magnitude };
        if (v.unit == .number) return term;
        const normalized: Unit = if (v.unit.factor()) |factor| canon: {
            term.number *= factor;
            break :canon switch (v.unit.base().?) {
                .length => .px,
                .angle => .deg,
                .time => .s,
                .frequency => .hz,
                .resolution => .dppx,
                .flex => .fr,
                .percent => .percent,
            };
        } else v.unit;
        term.units[@backingInt(normalized)] = 1;
        return term;
    }

    fn primitiveValue(t: Term) Fault!Value {
        var unit: Unit = .number;
        for (t.units, 0..) |power, i| {
            if (power == 0) continue;
            if (power != 1 or unit != .number) return error.TypeError;
            unit = @fromBackingInt(@intCast(i));
        }
        return .{ .magnitude = t.number, .unit = unit };
    }

    fn equalMap(a: Term, b: Term) bool {
        return std.mem.eql(i8, &a.units, &b.units);
    }
};

const Polynomial = struct {
    items: [16]Term = undefined,
    len: usize = 0,

    fn collect(self: *Polynomial, item: Term) Fault!void {
        if (!std.math.isFinite(item.number)) return error.TypeError;
        for (self.items[0..self.len]) |*existing| {
            if (existing.equalMap(item)) {
                const next = existing.number + item.number;
                if (!std.math.isFinite(next)) return error.TypeError;
                existing.number = next;
                return;
            }
        }
        if (self.len == self.items.len) return error.Unsupported;
        self.items[self.len] = item;
        self.len += 1;
    }

    fn product(a: Polynomial, b: Polynomial) Fault!Polynomial {
        var out: Polynomial = .{};
        for (a.items[0..a.len]) |x| for (b.items[0..b.len]) |y| {
            var q: Term = .{ .number = x.number * y.number };
            for (&q.units, x.units, y.units) |*u, m, n|
                u.* = std.math.add(i8, m, n) catch return error.Unsupported;
            try out.collect(q);
        };
        return out;
    }
};

pub const ConvertedSum = struct {
    items: [16]Value = undefined,
    len: usize = 0,

    pub fn values(self: *const ConvertedSum) []const Value {
        return self.items[0..self.len];
    }

    fn byUnit(_: void, a: Value, b: Value) bool {
        return std.mem.order(u8, @tagName(a.unit), @tagName(b.unit)) == .lt;
    }
};

pub const Store = struct {
    nodes: [96]Node = undefined,
    len: usize = 0,

    fn push(self: *Store, node: Node) Fault!Index {
        if (self.len == self.nodes.len) return error.Unsupported;
        defer self.len += 1;
        self.nodes[self.len] = node;
        return @intCast(self.len);
    }

    pub fn append(self: *Store, v: Value) Fault!Index {
        if (!std.math.isFinite(v.magnitude)) return error.TypeError;
        return self.push(.{ .kind = .unit, .value = v, .numeric_type = v.numericType() });
    }

    pub fn kind(self: *const Store, index: Index) Fault!Op {
        if (index >= self.len) return error.TypeError;
        return self.nodes[index].kind;
    }

    pub fn value(self: *const Store, index: Index) Fault!Value {
        if (try self.kind(index) != .unit) return error.TypeError;
        return self.nodes[index].value;
    }

    pub fn numericType(self: *const Store, index: Index) Fault!Type {
        if (index >= self.len) return error.TypeError;
        return self.nodes[index].numeric_type;
    }

    pub fn make(self: *Store, op: Op, operands: []const Index) Fault!Index {
        if (operands.len > 8) return error.Unsupported;
        switch (op) {
            .unit => return error.TypeError,
            .negate, .invert => if (operands.len != 1) return error.TypeError,
            .clamp => if (operands.len != 3) return error.TypeError,
            else => if (operands.len == 0) return error.TypeError,
        }
        var node: Node = .{ .kind = op, .len = operands.len, .numeric_type = try self.numericType(operands[0]) };
        if (op == .invert) node.numeric_type = try node.numeric_type.inverse();
        for (operands, 0..) |index, i| {
            const rhs = try self.numericType(index);
            const depth = self.nodes[index].depth;
            if (depth == 12) return error.Unsupported;
            node.depth = @max(node.depth, depth + 1);
            if (i != 0) node.numeric_type = if (op == .product) try node.numeric_type.product(rhs) else try node.numeric_type.add(rhs);
            node.args[i] = index;
        }
        return self.push(node);
    }

    /// Operators may reduce compatible primitive values, but constructor
    /// objects preserve their original tree and are structurally comparable.
    pub fn arithmetic(self: *Store, op: Op, operands: []const Index) Fault!Index {
        if (operands.len == 0) return error.TypeError;
        if (operands.len > 8) return error.Unsupported;
        if (op != .sum and op != .product) return error.Unsupported;
        const first = self.value(operands[0]) catch return self.make(op, operands);
        var acc = first;
        for (operands[1..]) |index| {
            const rhs = self.value(index) catch return self.make(op, operands);
            if (op == .sum) {
                if (rhs.unit != first.unit) return self.make(op, operands);
                acc.magnitude += rhs.magnitude;
            } else if (rhs.unit == .number) {
                acc.magnitude *= rhs.magnitude;
            } else if (acc.unit == .number) {
                acc.magnitude *= rhs.magnitude;
                acc.unit = rhs.unit;
            } else return self.make(op, operands);
        }
        return self.append(acc);
    }

    fn polynomial(self: *const Store, at: Index, budget: *usize) Fault!Polynomial {
        if (at >= self.len) return error.TypeError;
        if (budget.* == 0) return error.Unsupported;
        budget.* -= 1;
        const n = &self.nodes[at];
        if (n.kind == .unit) {
            var out: Polynomial = .{};
            try out.collect(Term.primitive(n.value));
            return out;
        }
        var out = try self.polynomial(n.args[0], budget);
        switch (n.kind) {
            .unit => unreachable,
            .negate => for (out.items[0..out.len]) |*t| {
                t.number = -t.number;
            },
            .invert => {
                if (out.len != 1 or out.items[0].number == 0) return error.TypeError;
                const t = &out.items[0];
                t.number = 1 / t.number;
                if (!std.math.isFinite(t.number)) return error.TypeError;
                for (&t.units) |*p| p.* = std.math.negate(p.*) catch return error.Unsupported;
            },
            .product, .sum => for (n.args[1..n.len]) |next| {
                const rhs = try self.polynomial(next, budget);
                if (n.kind == .product) {
                    out = try out.product(rhs);
                } else {
                    for (rhs.items[0..rhs.len]) |t| try out.collect(t);
                }
            },
            .min, .max, .clamp => {
                if (out.len != 1) return error.TypeError;
                const first = out.items[0].number;
                var middle: f64 = 0;
                for (n.args[1..n.len], 0..) |next, i| {
                    const rhs = try self.polynomial(next, budget);
                    if (rhs.len != 1 or !out.items[0].equalMap(rhs.items[0])) return error.TypeError;
                    const v = rhs.items[0].number;
                    switch (n.kind) {
                        .min => out.items[0].number = @min(out.items[0].number, v),
                        .max => out.items[0].number = @max(out.items[0].number, v),
                        .clamp => if (i == 0) {
                            middle = v;
                        } else {
                            out.items[0].number = @max(first, @min(middle, v));
                        },
                        else => unreachable,
                    }
                }
            },
        }
        return out;
    }

    pub fn to(self: *const Store, value_index: Index, target: []const u8) Fault!Value {
        _ = Unit.lookup(target) orelse return error.SyntaxError;
        if (try self.kind(value_index) == .unit) return (try self.value(value_index)).to(target);
        var budget: usize = 4096;
        const normal = try self.polynomial(value_index, &budget);
        if (normal.len != 1) return error.TypeError;
        return (try normal.items[0].primitiveValue()).to(target);
    }

    pub fn toSum(self: *const Store, value_index: Index, order: []const []const u8) Fault!ConvertedSum {
        if (order.len > 16) return error.Unsupported;
        var target: [16]Unit = undefined;
        for (order, target[0..order.len]) |name, *unit|
            unit.* = Unit.lookup(name) orelse return error.SyntaxError;
        var budget: usize = 4096;
        const normal = try self.polynomial(value_index, &budget);
        var pending: ConvertedSum = .{ .len = normal.len };
        for (normal.items[0..normal.len], pending.items[0..pending.len]) |t, *v|
            v.* = try t.primitiveValue();
        if (order.len == 0) {
            std.mem.sort(Value, pending.items[0..pending.len], {}, ConvertedSum.byUnit);
            return pending;
        }
        var result: ConvertedSum = .{ .len = order.len };
        var used: u16 = 0;
        var type_: ?Type = null;
        for (target[0..order.len], result.items[0..order.len]) |unit, *out| {
            out.* = .{ .magnitude = 0, .unit = unit };
            const ty = out.numericType();
            type_ = if (type_) |earlier| try earlier.add(ty) else ty;
            for (pending.values(), 0..) |term, j| {
                const bit = @as(u16, 1) << @as(u4, @intCast(j));
                if (used & bit != 0) continue;
                const converted = term.to(@tagName(unit)) catch |err| switch (err) {
                    error.TypeError => continue,
                    else => return err,
                };
                out.magnitude += converted.magnitude;
                if (!std.math.isFinite(out.magnitude)) return error.TypeError;
                used |= bit;
            }
        }
        if (@popCount(used) != pending.len) return error.TypeError;
        return result;
    }

    pub const Method = enum { add, sub, mul, div, min, max };

    /// Numeric object methods differ from constructors: rectified RHS
    /// arguments are transformed, the receiver's matching list is expanded
    /// once, then compatible primitive operands may simplify.
    pub fn apply(self: *Store, method: Method, receiver: Index, arguments: []const Index) Fault!Index {
        _ = try self.kind(receiver);
        if (arguments.len == 0) return receiver;
        if (arguments.len >= 8) return error.Unsupported;
        const checkpoint = self.len;
        errdefer self.len = checkpoint;
        const op: Op = switch (method) {
            .add, .sub => .sum,
            .mul, .div => .product,
            .min => .min,
            .max => .max,
        };
        const first = &self.nodes[receiver];
        var values: [8]Index = undefined;
        var n: usize = 1;
        values[0] = receiver;
        if (first.kind == op) {
            n = first.len;
            @memcpy(values[0..n], first.args[0..n]);
        }
        if (n + arguments.len > values.len) return error.Unsupported;
        for (arguments, values[n..][0..arguments.len]) |a, *v| {
            const kind_ = try self.kind(a);
            v.* = switch (method) {
                .add, .mul, .min, .max => a,
                .sub => switch (kind_) {
                    .negate => self.nodes[a].args[0],
                    .unit => negate: {
                        var number = try self.value(a);
                        number.magnitude = -number.magnitude;
                        break :negate try self.append(number);
                    },
                    else => try self.make(.negate, &.{a}),
                },
                .div => switch (kind_) {
                    .invert => self.nodes[a].args[0],
                    .unit => invert: {
                        var number = try self.value(a);
                        if (number.unit != .number) break :invert try self.make(.invert, &.{a});
                        if (number.magnitude == 0) return error.RangeError;
                        number.magnitude = 1 / number.magnitude;
                        break :invert try self.append(number);
                    },
                    else => try self.make(.invert, &.{a}),
                },
            };
        }
        n += arguments.len;
        if (op == .sum or op == .product) return self.arithmetic(op, values[0..n]);
        var result = self.value(values[0]) catch return self.make(op, values[0..n]);
        for (values[1..n]) |a| {
            const term = self.value(a) catch return self.make(op, values[0..n]);
            if (term.unit != result.unit) return self.make(op, values[0..n]);
            result.magnitude = if (op == .min) @min(term.magnitude, result.magnitude) else @max(term.magnitude, result.magnitude);
        }
        return self.append(result);
    }

    pub fn childIndexes(self: *const Store, at: Index) Fault![]const Index {
        _ = try self.kind(at);
        return self.nodes[at].args[0..self.nodes[at].len];
    }

    pub fn equals(self: *const Store, left: Index, right: Index) bool {
        // Trees are immutable, and earlier nodes can be shared. A pair
        // table bounds work for heavily shared DAGs without losing semantics.
        var visited: [96]u128 = @splat(0);
        return self.equalNodes(left, right, &visited);
    }

    fn equalNodes(self: *const Store, left: Index, right: Index, visited: *[96]u128) bool {
        if (left >= self.len or right >= self.len) return false;
        if (left == right) return true;
        const bit = @as(u128, 1) << @as(u7, @intCast(right));
        if (visited[left] & bit != 0) return true;
        visited[left] |= bit;
        const a, const b = .{ &self.nodes[left], &self.nodes[right] };
        if (a.kind != b.kind or a.len != b.len) return false;
        if (a.kind == .unit) return a.value.unit == b.value.unit and a.value.magnitude == b.value.magnitude;
        for (a.args[0..a.len], b.args[0..b.len]) |x, y| if (!self.equalNodes(x, y, visited)) return false;
        return true;
    }
};

test "mutability does not change unit identity and invalid edits are atomic" {
    var x = try Value.init(-3.14, "PX");
    try x.set(3.14);
    try std.testing.expectError(error.TypeError, x.set(std.math.inf(f64)));
    const serialized = try x.serialize();
    try std.testing.expectEqualStrings("3.14px", serialized.slice());
    try std.testing.expectError(error.TypeError, Value.init(1, "lemon"));
    try std.testing.expectError(error.SyntaxError, x.to("lemon"));
    try std.testing.expectError(error.TypeError, x.to("em"));
    try std.testing.expectApproxEqAbs(@as(f64, 2.54), (try (try Value.init(1, "in")).to("cm")).magnitude, 1e-12);
}

test "typed products are not untyped CSS token multiplication" {
    var s: Store = .{};
    const a = try s.append(try Value.init(2, "cqw"));
    const b = try s.append(try Value.init(2, "px"));
    const c = try s.append(try Value.init(2, "percent"));
    const sum = try s.arithmetic(.sum, &.{ a, b });
    try std.testing.expectEqual(Op.sum, try s.kind(sum));
    const pct = try s.make(.sum, &.{ a, c });
    try std.testing.expectEqual(Base.length, (try s.numericType(pct)).percent_hint.?);
    const product = try s.arithmetic(.product, &.{ a, a });
    try std.testing.expectEqual(@as(i8, 2), (try s.numericType(product)).powers[@backingInt(Base.length)]);
    const inverted = try s.make(.invert, &.{product});
    try std.testing.expectEqual(@as(i8, -2), (try s.numericType(inverted)).powers[@backingInt(Base.length)]);
    try std.testing.expectEqual(Op.unit, try s.kind(try s.arithmetic(.sum, &.{ a, a })));
    try std.testing.expect(!s.equals(sum, product));
}

test "typed declaration reads are isolated snapshots" {
    var block: Decl.Block = .{};
    try block.setText("width: 1px");
    var a = try fromDeclaration(&block, "width");
    try a.set(3.14);
    try std.testing.expectEqual(@as(f64, 1), (try fromDeclaration(&block, "width")).magnitude);
    try std.testing.expectEqual(@as(f64, 3.14), a.magnitude);
}

test "to preserves actual compound units through cancellation" {
    var s: Store = .{};
    const centimeters = try s.append(try Value.factory("cm", 2));
    const millis = try s.append(try Value.factory("ms", 2000));
    const twice = try s.make(.product, &.{ centimeters, millis });
    const inch = try s.append(try Value.factory("in", 1));
    const inverse = try s.make(.invert, &.{inch});
    const q = try s.make(.product, &.{ twice, inverse });
    try std.testing.expectApproxEqAbs(@as(f64, 4000.0 / 2.54), (try s.to(q, "ms")).magnitude, 1e-9);
    try std.testing.expectError(error.TypeError, s.to(twice, "ms"));
    try std.testing.expectError(error.SyntaxError, s.to(twice, "banana"));
}

test "toSum retains relative dimensions, sorted and greedy requested units" {
    var s: Store = .{};
    const px = try s.append(try Value.factory("px", 5));
    const em = try s.append(try Value.factory("em", 2));
    const vw = try s.append(try Value.factory("vw", 3));
    const mixed = try s.make(.sum, &.{ px, vw, em });
    const sorted = try s.toSum(mixed, &.{});
    try std.testing.expectEqualSlices(Value, &.{ .{ .magnitude = 2, .unit = .em }, .{ .magnitude = 5, .unit = .px }, .{ .magnitude = 3, .unit = .vw } }, sorted.values());
    try std.testing.expectError(error.TypeError, s.toSum(mixed, &.{"px"}));
    try std.testing.expectError(error.TypeError, s.toSum(px, &.{ "px", "s" }));
    const cm = try s.append(try Value.factory("cm", 2));
    const greedy = try s.toSum(cm, &.{ "em", "mm", "cm" });
    try std.testing.expectEqual(@as(Unit, .em), greedy.items[0].unit);
    try std.testing.expectEqual(@as(f64, 0), greedy.items[0].magnitude);
    try std.testing.expectApproxEqAbs(@as(f64, 20), greedy.items[1].magnitude, 1e-12);
    try std.testing.expectEqual(@as(f64, 0), greedy.items[2].magnitude);
}

test "typed arithmetic methods transform rhs without mutating a failed store" {
    var s: Store = .{};
    const two = try s.append(try Value.factory("number", 2));
    const zero = try s.append(try Value.factory("number", 0));
    const width = try s.append(try Value.factory("px", 12));
    const before = s.len;
    try std.testing.expectError(error.RangeError, s.apply(.div, two, &.{ width, zero }));
    try std.testing.expectEqual(before, s.len);
    const difference = try s.apply(.sub, width, &.{width});
    try std.testing.expectEqual(Value{ .magnitude = 0, .unit = .px }, try s.value(difference));
    const product = try s.apply(.mul, width, &.{width});
    try std.testing.expectEqual(Op.product, try s.kind(product));
    try std.testing.expectEqualSlices(Index, &.{ width, width }, try s.childIndexes(product));
    const inverted = try s.apply(.div, width, &.{two});
    try std.testing.expectEqual(Value{ .magnitude = 6, .unit = .px }, try s.value(inverted));
    try std.testing.expectEqual(product, try s.apply(.mul, product, &.{}));
    try std.testing.expectError(error.TypeError, s.apply(.min, width, &.{two}));
}
