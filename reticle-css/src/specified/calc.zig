//! Math functions: their type, what they simplify to and how that is written.

const std = @import("std");
const component = @import("component.zig");
const computed_math = @import("../computed_math.zig");
const LengthContext = @import("../length_value.zig").LengthContext;
const serialize = @import("../serialize.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;

/// What a value measures. The fields are exponents: a product adds them up.
pub const Type = struct {
    length: i8 = 0,
    angle: i8 = 0,
    time: i8 = 0,
    resolution: i8 = 0,
    flex: i8 = 0,
    percent: i8 = 0,

    pub const number: Type = .{};

    /// Whether a value of it can be written without a function.
    fn isOfOneValue(self: Type) bool {
        var ones: usize = 0;
        inline for (comptime std.meta.fieldNames(Type)) |name| switch (@field(self, name)) {
            0 => {},
            1 => ones += 1,
            else => return false,
        };
        return ones < 2;
    }

    fn combined(a: Type, b: Type, sign: i8) ?Type {
        var out: Type = undefined;
        inline for (comptime std.meta.fieldNames(Type)) |name| {
            @field(out, name) = std.math.add(i8, @field(a, name), std.math.mul(i8, @field(b, name), sign) catch return null) catch return null;
        }
        return out;
    }
};

pub const Value = struct {
    number: f64,
    /// Empty for a number and `%` for a percentage.
    unit: []const u8 = "",
};

const Node = union(enum) {
    value: Value,
    sum: []const Node,
    product: []const Node,
    negated: *const Node,
    inverted: *const Node,
    function: struct { name: []const u8, before: []const u8 = "", args: []const Node },
    /// Something with a value that is not known yet.
    opaque_value: []const u8,
};

const Typed = struct { node: Node, type: Type };

pub const Result = struct {
    text: []const u8,
    type: Type,
    /// Set when the whole is one number.
    number: ?f64 = null,
    /// Whether there is a percentage in it, also when the type does not say so.
    has_percentage: bool = false,
};

const functions = std.StaticStringMap(Function).initComptime(.{
    .{ "calc", .calc },   .{ "-webkit-calc", .calc }, .{ "min", .min },           .{ "max", .max },   .{ "clamp", .clamp },
    .{ "round", .round }, .{ "mod", .mod },           .{ "rem", .rem },           .{ "sin", .sin },   .{ "cos", .cos },
    .{ "tan", .tan },     .{ "asin", .asin },         .{ "acos", .acos },         .{ "atan", .atan }, .{ "atan2", .atan2 },
    .{ "pow", .pow },     .{ "sqrt", .sqrt },         .{ "hypot", .hypot },       .{ "log", .log },   .{ "exp", .exp },
    .{ "abs", .abs },     .{ "sign", .sign },         .{ "progress", .progress },
});

const Function = enum { calc, min, max, clamp, round, mod, rem, sin, cos, tan, asin, acos, atan, atan2, pow, sqrt, hypot, log, exp, abs, sign, progress };

pub fn isMath(c: Component) bool {
    return c.kind == .function and (functions.has(c.text) or isTreeCount(c));
}

/// Whether the name of a math function is at the end of `text`.
pub fn endsInFunction(text: []const u8) bool {
    var start = text.len;
    while (start > 0 and (std.ascii.isAlphanumeric(text[start - 1]) or text[start - 1] == '-')) start -= 1;
    var buf: [16]u8 = undefined;
    const name = text[start..];
    return name.len <= buf.len and functions.has(std.ascii.lowerString(&buf, name));
}

pub fn isTreeCount(c: Component) bool {
    return c.children.len == 0 and (c.isFunction("sibling-index") or c.isFunction("sibling-count"));
}

/// Null when `c` is not a valid math function. `percent_is_length`: whether a percentage stands for
/// a length here.
pub fn parse(a: Allocator, c: Component, percent_is_length: bool) Error!?Result {
    var parser: Parser = .{ .a = a, .percent_is_length = percent_is_length };
    const typed = try parser.leaf(c) orelse return null;
    return .{
        .text = try whole(a, typed.node),
        .type = typed.type,
        .number = switch (typed.node) {
            .value => |v| v.number,
            else => null,
        },
        .has_percentage = parser.has_percentage,
    };
}

fn whole(a: Allocator, node: Node) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    switch (node) {
        .function, .opaque_value => try write(a, &out, node, false),
        else => {
            try out.appendSlice(a, "calc(");
            try write(a, &out, node, false);
            try out.append(a, ')');
        },
    }
    return out.items;
}

/// What a math function is for an element: one number, or what remains with a percentage in it.
pub const Computed = union(enum) { value: Value, text: []const u8 };

/// Null when `c` is not valid, or something in it is still not known.
pub fn compute(a: Allocator, c: Component, percent_is_length: bool, ctx: LengthContext) Error!?Computed {
    var parser: Parser = .{ .a = a, .percent_is_length = percent_is_length, .ctx = ctx };
    const typed = try parser.leaf(c) orelse return null;
    if (typed.node == .value) return .{ .value = typed.node.value };
    return if (parser.has_unknown) null else .{ .text = try whole(a, typed.node) };
}

const Parser = struct {
    a: Allocator,
    percent_is_length: bool,
    /// Set for an element, where fonts and the viewport have a size.
    ctx: ?LengthContext = null,
    has_unknown: bool = false,
    has_percentage: bool = false,

    fn sum(self: *Parser, items: []const Component) Error!?Typed {
        var terms: std.ArrayList(Node) = .empty;
        var type_of: ?Type = null;
        var at: usize = 0;
        var minus = false;
        while (true) {
            const typed = try self.product(items, &at) orelse return null;
            if (type_of) |t| {
                if (!std.meta.eql(t, typed.type)) return null;
            } else type_of = typed.type;
            try terms.append(self.a, if (minus) try self.negate(typed.node) else typed.node);
            if (at == items.len) break;
            const sign = items[at];
            if (!(sign.isDelim('+') or sign.isDelim('-')) or !sign.space_before or !sign.space_after) return null;
            minus = sign.isDelim('-');
            at += 1;
        }
        return .{ .node = try self.sumOf(terms.items), .type = type_of.? };
    }

    fn product(self: *Parser, items: []const Component, at: *usize) Error!?Typed {
        var factors: std.ArrayList(Node) = .empty;
        var type_of: Type = .number;
        var divide = false;
        while (true) {
            if (at.* == items.len) return null;
            const typed = try self.leaf(items[at.*]) orelse return null;
            at.* += 1;
            type_of = type_of.combined(typed.type, if (divide) -1 else 1) orelse return null;
            try factors.append(self.a, if (divide) try self.invert(typed.node) else typed.node);
            if (at.* == items.len) break;
            const sign = items[at.*];
            divide = sign.kind == .slash;
            if (!divide and !sign.isDelim('*')) break;
            at.* += 1;
        }
        return .{ .node = try self.productOf(factors.items), .type = type_of };
    }

    fn leaf(self: *Parser, c: Component) Error!?Typed {
        switch (c.kind) {
            .number => return .{ .node = .{ .value = .{ .number = c.number } }, .type = .number },
            .percentage => {
                self.has_percentage = true;
                return .{
                    .node = .{ .value = .{ .number = c.number, .unit = "%" } },
                    .type = if (self.percent_is_length) .{ .length = 1 } else .{ .percent = 1 },
                };
            },
            .dimension => {
                const type_of = typeOfUnit(c.text) orelse return null;
                var value = canonical(.{ .number = c.number, .unit = c.text });
                if (self.ctx) |ctx| if (type_of.length == 1) {
                    if (computed_math.pixelsPer(value.unit, ctx)) |px| {
                        value = .{ .number = value.number * px, .unit = "px" };
                    } else self.has_unknown = true;
                };
                return .{ .node = .{ .value = value }, .type = type_of };
            },
            .ident => return .{ .node = .{ .value = .{ .number = constant(c.text) orelse return null } }, .type = .number },
            .parens => return self.sum(c.children),
            .function => return self.call(c),
            else => return null,
        }
    }

    fn call(self: *Parser, c: Component) Error!?Typed {
        if (isTreeCount(c)) {
            self.has_unknown = true;
            return .{ .node = .{ .opaque_value = try std.fmt.allocPrint(self.a, "{s}()", .{c.text}) }, .type = .number };
        }
        const function = functions.get(c.text) orelse return null;
        if (function == .calc) return self.sum(c.children);

        var args: std.ArrayList(Typed) = .empty;
        var limits = [2]bool{ true, true };
        // What stands before the first argument, as it is written.
        var before: []const u8 = "";
        var rest = c.children;
        var index: usize = 0;
        while (true) : (index += 1) {
            const end = for (rest, 0..) |item, i| {
                if (item.kind == .comma) break i;
            } else rest.len;
            const arg = rest[0..end];
            if (function == .round and index == 0 and arg.len == 1 and arg[0].isAny(&.{ "nearest", "up", "down", "to-zero" })) {
                before = if (arg[0].is("nearest")) "" else try std.fmt.allocPrint(self.a, "{s}, ", .{try std.ascii.allocLowerString(self.a, arg[0].text)});
            } else if (function == .progress and index == 0 and arg.len > 1 and arg[0].is("no-clamp")) {
                before = "no-clamp ";
                try args.append(self.a, try self.sum(arg[1..]) orelse return null);
            } else if (function == .clamp and (index == 0 or index == 2) and arg.len == 1 and arg[0].is("none")) {
                limits[index / 2] = false;
            } else try args.append(self.a, try self.sum(arg) orelse return null);
            if (end == rest.len) break;
            rest = rest[end + 1 ..];
        }
        const count: [2]usize = switch (function) {
            .calc => unreachable,
            .min, .max, .hypot => .{ 1, std.math.maxInt(usize) },
            .clamp => blk: {
                if (index != 2) return null;
                break :blk .{ 1, 3 };
            },
            .round, .log => .{ 1, 2 },
            .mod, .rem, .atan2, .pow => .{ 2, 2 },
            .progress => .{ 3, 3 },
            else => .{ 1, 1 },
        };
        if (args.items.len < count[0] or args.items.len > count[1]) return null;
        const first = args.items[0].type;
        for (args.items[1..]) |arg| if (!std.meta.eql(arg.type, first)) return null;
        const is_number = std.meta.eql(first, Type.number);
        switch (function) {
            .round => if (args.items.len == 1 and !is_number) return null,
            .sin, .cos, .tan => if (!is_number and !std.meta.eql(first, Type{ .angle = 1 })) return null,
            .asin, .acos, .atan, .pow, .sqrt, .log, .exp => if (!is_number) return null,
            .progress => if (!first.isOfOneValue()) return null,
            else => {},
        }
        const type_of: Type = switch (function) {
            .asin, .acos, .atan, .atan2 => .{ .angle = 1 },
            .sin, .cos, .tan, .sign, .progress => .number,
            else => first,
        };
        const nodes = try self.a.alloc(Node, args.items.len);
        for (nodes, args.items) |*node, arg| node.* = arg.node;
        return .{ .node = try self.evaluated(function, c.text, nodes, limits, before), .type = type_of };
    }

    /// The value of the function when all arguments are known in the same unit.
    fn evaluated(self: *Parser, function: Function, name: []const u8, args: []const Node, limits: [2]bool, before: []const u8) Error!Node {
        const known = for (args) |arg| {
            if (arg != .value or !isKnown(arg.value.unit, self.percent_is_length)) break false;
            if (!std.mem.eql(u8, arg.value.unit, args[0].value.unit)) break false;
        } else true;
        if (known) {
            const v = try self.a.alloc(f64, args.len);
            for (v, args) |*to, arg| to.* = arg.value.number;
            const unit = args[0].value.unit;
            const in_radians = if (std.mem.eql(u8, unit, "deg")) std.math.degreesToRadians(v[0]) else v[0];
            const result: Value = switch (function) {
                .calc => unreachable,
                .min => .{ .number = extreme(v, .lt), .unit = unit },
                .max => .{ .number = extreme(v, .gt), .unit = unit },
                .clamp => blk: {
                    var value = v[@intFromBool(limits[0])];
                    if (limits[1]) value = extreme(&.{ value, v[v.len - 1] }, .lt);
                    if (limits[0]) value = extreme(&.{ value, v[0] }, .gt);
                    break :blk .{ .number = value, .unit = unit };
                },
                .round => .{ .number = round(v[0], if (v.len == 2) v[1] else 1, std.mem.trimEnd(u8, before, ", ")), .unit = unit },
                .mod => .{ .number = if (std.math.isInf(v[1]) and std.math.isFinite(v[0]))
                    (if (std.math.signbit(v[0]) == std.math.signbit(v[1])) v[0] else std.math.nan(f64))
                else
                    withSignAtZero(v[0] - v[1] * @floor(v[0] / v[1]), v[1]), .unit = unit },
                .rem => .{ .number = if (std.math.isInf(v[1]) and std.math.isFinite(v[0])) v[0] else withSignAtZero(v[0] - v[1] * @trunc(v[0] / v[1]), v[0]), .unit = unit },
                .sin => .{ .number = sine(in_radians) },
                .cos => .{ .number = sine(in_radians + std.math.pi / 2.0) },
                .tan => .{ .number = tangent(in_radians) },
                .asin => .{ .number = std.math.radiansToDegrees(std.math.asin(v[0])), .unit = "deg" },
                .acos => .{ .number = std.math.radiansToDegrees(std.math.acos(v[0])), .unit = "deg" },
                .atan => .{ .number = std.math.radiansToDegrees(std.math.atan(v[0])), .unit = "deg" },
                .atan2 => .{ .number = std.math.radiansToDegrees(std.math.atan2(v[0], v[1])), .unit = "deg" },
                .pow => .{ .number = std.math.pow(f64, v[0], v[1]) },
                .sqrt => .{ .number = @sqrt(v[0]) },
                .hypot => blk: {
                    var total: f64 = 0;
                    for (v) |x| total += x * x;
                    break :blk .{ .number = @sqrt(total), .unit = unit };
                },
                .log => .{ .number = if (v.len == 2) @log(v[0]) / @log(v[1]) else @log(v[0]) },
                .exp => .{ .number = @exp(v[0]) },
                .abs => .{ .number = @abs(v[0]), .unit = unit },
                .sign => .{ .number = if (v[0] > 0) 1 else if (v[0] < 0) -1 else v[0] },
                .progress => .{ .number = progress(v[0], v[1], v[2], before.len == 0) },
            };
            return .{ .value = result };
        }
        if ((function == .min or function == .max or function == .clamp) and args.len == 1) return args[0];
        if (function == .clamp and args.len == 2) {
            return .{ .function = .{ .name = if (limits[0]) "max" else "min", .args = args } };
        }
        return .{ .function = .{ .name = name, .before = before, .args = args } };
    }

    fn negate(self: *Parser, node: Node) Error!Node {
        switch (node) {
            .value => |v| return .{ .value = .{ .number = -v.number, .unit = v.unit } },
            .negated => |inner| return inner.*,
            .sum => |terms| if (allValues(terms)) return self.scaled(terms, -1),
            .product => |factors| if (factors[0] == .value) {
                const out = try self.a.dupe(Node, factors);
                out[0].value.number = -out[0].value.number;
                return .{ .product = out };
            },
            else => {},
        }
        return .{ .negated = try self.boxed(node) };
    }

    fn invert(self: *Parser, node: Node) Error!Node {
        switch (node) {
            .value => |v| if (v.unit.len == 0) return .{ .value = .{ .number = 1 / v.number } },
            .inverted => |inner| return inner.*,
            else => {},
        }
        return .{ .inverted = try self.boxed(node) };
    }

    fn boxed(self: *Parser, node: Node) Error!*const Node {
        const out = try self.a.create(Node);
        out.* = node;
        return out;
    }

    fn scaled(self: *Parser, terms: []const Node, factor: f64) Error!Node {
        const out = try self.a.dupe(Node, terms);
        for (out) |*term| term.value.number *= factor;
        return .{ .sum = out };
    }

    /// One term for each unit, in the order in which they are written.
    fn sumOf(self: *Parser, terms: []const Node) Error!Node {
        var known: std.StringArrayHashMapUnmanaged(f64) = .empty;
        var others: std.ArrayList(Node) = .empty;
        for (terms) |term| {
            const inner: []const Node = if (term == .sum) term.sum else &.{term};
            for (inner) |t| switch (t) {
                .value => |v| {
                    const entry = try known.getOrPut(self.a, v.unit);
                    entry.value_ptr.* = if (entry.found_existing) entry.value_ptr.* + v.number else v.number;
                },
                else => try others.append(self.a, t),
            };
        }
        const Order = struct {
            keys: []const []const u8,
            pub fn lessThan(ctx: @This(), x: usize, y: usize) bool {
                return std.mem.lessThan(u8, ctx.keys[x], ctx.keys[y]);
            }
        };
        known.sort(Order{ .keys = known.keys() });
        var out: std.ArrayList(Node) = .empty;
        for (known.keys(), known.values()) |unit, number| try out.append(self.a, .{ .value = .{ .number = number, .unit = unit } });
        try out.appendSlice(self.a, others.items);
        return if (out.items.len == 1) out.items[0] else .{ .sum = out.items };
    }

    fn productOf(self: *Parser, factors: []const Node) Error!Node {
        var number: f64 = 1;
        var dimension: ?Value = null;
        var others: std.ArrayList(Node) = .empty;
        for (factors) |factor| {
            const inner: []const Node = if (factor == .product) factor.product else &.{factor};
            for (inner) |f| switch (f) {
                .value => |v| if (v.unit.len == 0) {
                    number *= v.number;
                } else if (dimension == null) {
                    dimension = v;
                } else try others.append(self.a, f),
                .negated => |n| {
                    number = -number;
                    try others.append(self.a, n.*);
                },
                else => {
                    // One length divided by another of the same unit is a number.
                    if (f == .inverted and f.inverted.* == .value and dimension != null and
                        std.mem.eql(u8, f.inverted.value.unit, dimension.?.unit))
                    {
                        number *= dimension.?.number / f.inverted.value.number;
                        dimension = null;
                    } else try others.append(self.a, f);
                },
            };
        }
        if (dimension) |*d| {
            d.number *= number;
            if (others.items.len == 0) return .{ .value = d.* };
        } else {
            if (others.items.len == 0) return .{ .value = .{ .number = number } };
            if (others.items.len == 1) {
                if (others.items[0] == .sum and allValues(others.items[0].sum)) return self.scaled(others.items[0].sum, number);
                if (number == 1 and others.items[0] != .inverted) return others.items[0];
            }
        }
        var out: std.ArrayList(Node) = .empty;
        if (dimension) |d| {
            try out.append(self.a, .{ .value = d });
        } else if (number != 1 or others.items[0] == .inverted) try out.append(self.a, .{ .value = .{ .number = number } });
        try out.appendSlice(self.a, others.items);
        return .{ .product = out.items };
    }
};

fn allValues(nodes: []const Node) bool {
    for (nodes) |node| if (node != .value) return false;
    return true;
}

fn isKnown(unit: []const u8, percent_is_length: bool) bool {
    if (unit.len == 1 and unit[0] == '%') return !percent_is_length;
    for ([_][]const u8{ "", "px", "deg", "s", "dppx" }) |known| if (std.mem.eql(u8, unit, known)) return true;
    return false;
}

fn extreme(values: []const f64, comptime order: std.math.CompareOperator) f64 {
    var out = values[0];
    for (values[1..]) |v| {
        if (std.math.isNan(v) or std.math.isNan(out)) return std.math.nan(f64);
        // A negative zero is less than a positive one.
        const signs_differ = v == 0 and out == 0 and std.math.signbit(v) != std.math.signbit(out);
        if (if (signs_differ) std.math.signbit(v) == (order == .lt) else std.math.compare(v, order, out)) out = v;
    }
    return out;
}

fn withSignAtZero(value: f64, sign: f64) f64 {
    return if (value == 0) std.math.copysign(@as(f64, 0), sign) else value;
}

/// How far `value` is on the way from `start` to `end`.
fn progress(value: f64, start: f64, end: f64, clamped: bool) f64 {
    const share = if (start != end)
        (value - start) / (end - start)
    else if (value == start or clamped)
        0
    else
        std.math.copysign(std.math.inf(f64), value - start);
    return if (clamped and !std.math.isNan(share)) std.math.clamp(share, 0, 1) else share;
}

fn round(value: f64, step_in: f64, strategy: []const u8) f64 {
    const step = @abs(step_in);
    if (step == 0 or std.math.isNan(step) or !std.math.isFinite(value) and std.math.isInf(step)) return std.math.nan(f64);
    if (!std.math.isFinite(value)) return value;
    const up = std.mem.eql(u8, strategy, "up");
    const down = std.mem.eql(u8, strategy, "down");
    if (std.math.isInf(step)) {
        if (up and value > 0) return std.math.inf(f64);
        if (down and value < 0) return -std.math.inf(f64);
        return std.math.copysign(@as(f64, 0), value);
    }
    const share = value / step;
    if (up) return @ceil(share) * step;
    if (down) return @floor(share) * step;
    if (std.mem.eql(u8, strategy, "to-zero")) return @trunc(share) * step;
    return @floor(share + 0.5) * step;
}

/// Exact at the quarters of the circle, where the rounding of pi would show.
fn sine(radians: f64) f64 {
    const quarters = radians / (std.math.pi / 2.0);
    const nearest = @round(quarters);
    if (std.math.isFinite(quarters) and @abs(quarters - nearest) < 1e-12) {
        return switch (@as(u2, @intFromFloat(@mod(nearest, 4)))) {
            0, 2 => 0,
            1 => 1,
            3 => -1,
        };
    }
    return @sin(radians);
}

fn tangent(radians: f64) f64 {
    const cosine = sine(radians + std.math.pi / 2.0);
    if (cosine == 0) return if (sine(radians) > 0) std.math.inf(f64) else -std.math.inf(f64);
    return sine(radians) / cosine;
}

fn constant(name: []const u8) ?f64 {
    const eql = std.ascii.eqlIgnoreCase;
    if (eql(name, "e")) return std.math.e;
    if (eql(name, "pi")) return std.math.pi;
    if (eql(name, "infinity")) return std.math.inf(f64);
    if (eql(name, "-infinity")) return -std.math.inf(f64);
    if (eql(name, "nan")) return std.math.nan(f64);
    return null;
}

const length_units = std.StaticStringMap(void).initComptime(blk: {
    const plain = [_][]const u8{ "px", "cm", "mm", "q", "in", "pt", "pc", "em", "rem", "ex", "rex", "ch", "rch", "cap", "rcap", "ic", "ric", "lh", "rlh" };
    const viewport = [_][]const u8{ "vw", "vh", "vi", "vb", "vmin", "vmax" };
    const container = [_][]const u8{ "cqw", "cqh", "cqi", "cqb", "cqmin", "cqmax" };
    var all: [plain.len + 4 * viewport.len + container.len]struct { []const u8 } = undefined;
    var n: usize = 0;
    for (plain ++ viewport ++ container) |unit| {
        all[n] = .{unit};
        n += 1;
    }
    for ([_][]const u8{ "s", "l", "d" }) |size| for (viewport) |unit| {
        all[n] = .{size ++ unit};
        n += 1;
    };
    break :blk all;
});

pub fn typeOfUnit(unit: []const u8) ?Type {
    if (length_units.has(unit)) return .{ .length = 1 };
    const others = std.StaticStringMap(Type).initComptime(.{
        .{ "deg", Type{ .angle = 1 } },       .{ "grad", Type{ .angle = 1 } },   .{ "rad", Type{ .angle = 1 } },      .{ "turn", Type{ .angle = 1 } },
        .{ "s", Type{ .time = 1 } },          .{ "ms", Type{ .time = 1 } },      .{ "dpi", Type{ .resolution = 1 } }, .{ "dpcm", Type{ .resolution = 1 } },
        .{ "dppx", Type{ .resolution = 1 } }, .{ "x", Type{ .resolution = 1 } }, .{ "fr", Type{ .flex = 1 } },
    });
    return others.get(unit);
}

/// Units that are a fixed share of another one become that one.
pub fn canonical(value: Value) Value {
    const table = std.StaticStringMap(struct { f64, []const u8 }).initComptime(.{
        .{ "cm", .{ 96.0 / 2.54, "px" } },           .{ "mm", .{ 96.0 / 25.4, "px" } },   .{ "q", .{ 96.0 / 101.6, "px" } },
        .{ "in", .{ 96.0, "px" } },                  .{ "pt", .{ 96.0 / 72.0, "px" } },   .{ "pc", .{ 16.0, "px" } },
        .{ "grad", .{ 0.9, "deg" } },                .{ "turn", .{ 360.0, "deg" } },      .{ "ms", .{ 0.001, "s" } },
        .{ "rad", .{ 180.0 / std.math.pi, "deg" } }, .{ "dpi", .{ 1.0 / 96.0, "dppx" } }, .{ "x", .{ 1.0, "dppx" } },
        .{ "dpcm", .{ 2.54 / 96.0, "dppx" } },
    });
    const factor, const unit = table.get(value.unit) orelse return value;
    return .{ .number = value.number * factor, .unit = unit };
}

/// Null when `unit` is not one of an angle.
pub fn degrees(number: f64, unit: []const u8) ?f64 {
    const value = canonical(.{ .number = number, .unit = unit });
    return if (std.mem.eql(u8, value.unit, "deg")) value.number else null;
}

fn write(a: Allocator, out: *std.ArrayList(u8), node: Node, nested: bool) Error!void {
    switch (node) {
        .value => |v| try writeValue(a, out, v),
        .opaque_value => |text| try out.appendSlice(a, text),
        .negated => |inner| {
            try out.appendSlice(a, "-1 * ");
            try write(a, out, inner.*, true);
        },
        .inverted => |inner| {
            try out.appendSlice(a, "1 / ");
            try write(a, out, inner.*, true);
        },
        .sum => |terms| {
            if (nested) try out.append(a, '(');
            for (terms, 0..) |term, i| {
                if (i == 0) {
                    try write(a, out, term, true);
                } else if (term == .negated) {
                    try out.appendSlice(a, " - ");
                    try write(a, out, term.negated.*, true);
                } else if (term == .value and term.value.number < 0) {
                    try out.appendSlice(a, " - ");
                    try writeValue(a, out, .{ .number = -term.value.number, .unit = term.value.unit });
                } else {
                    try out.appendSlice(a, " + ");
                    try write(a, out, term, true);
                }
            }
            if (nested) try out.append(a, ')');
        },
        .product => |factors| {
            if (nested) try out.append(a, '(');
            for (factors, 0..) |factor, i| {
                if (i > 0) try out.appendSlice(a, if (factor == .inverted) " / " else " * ");
                try write(a, out, if (i > 0 and factor == .inverted) factor.inverted.* else factor, true);
            }
            if (nested) try out.append(a, ')');
        },
        .function => |f| {
            try out.print(a, "{s}({s}", .{ f.name, f.before });
            for (f.args, 0..) |arg, i| {
                if (i > 0) try out.appendSlice(a, ", ");
                try write(a, out, arg, false);
            }
            try out.append(a, ')');
        },
    }
}

fn writeValue(a: Allocator, out: *std.ArrayList(u8), value: Value) Error!void {
    if (std.math.isFinite(value.number)) {
        return out.appendSlice(a, try serialize.numberWith(a, asF32(value.number), value.unit));
    }
    try out.appendSlice(a, if (std.math.isNan(value.number)) "NaN" else if (value.number < 0) "-infinity" else "infinity");
    if (value.unit.len > 0) try out.print(a, " * 1{s}", .{value.unit});
}

pub fn asF32(number: f64) f32 {
    if (std.math.isNan(number)) return 0;
    return @floatCast(std.math.clamp(number, -std.math.floatMax(f32), std.math.floatMax(f32)));
}
