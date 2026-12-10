//! Bounded native CSS Typed OM numeric objects (CSS Typed OM Level 1).
//! Authored numbers and dimensions never resolve through layout implicitly.
const std = @import("std");
const Values = @import("cssom_values.zig");
const Decl = @import("cssom_declarations.zig");

pub const Fault = error{ TypeError, SyntaxError, Unsupported };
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
