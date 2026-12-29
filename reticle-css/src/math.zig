const std = @import("std");
const length_value = @import("length_value.zig");
const tokenizer = @import("tokenizer.zig");
const source_text = @import("source_text.zig");

const LengthUnit = length_value.LengthUnit;
const LengthContext = length_value.LengthContext;
const Length = length_value.Length;

pub const CalcTerms = struct {
    px: f32 = 0.0,
    em: f32 = 0.0,
    rem: f32 = 0.0,
    percent: f32 = 0.0,
    vw: f32 = 0.0,
    vh: f32 = 0.0,

    pub fn add(self: CalcTerms, other: CalcTerms) CalcTerms {
        return .{
            .px = self.px + other.px,
            .em = self.em + other.em,
            .rem = self.rem + other.rem,
            .percent = self.percent + other.percent,
            .vw = self.vw + other.vw,
            .vh = self.vh + other.vh,
        };
    }

    pub fn sub(self: CalcTerms, other: CalcTerms) CalcTerms {
        return .{
            .px = self.px - other.px,
            .em = self.em - other.em,
            .rem = self.rem - other.rem,
            .percent = self.percent - other.percent,
            .vw = self.vw - other.vw,
            .vh = self.vh - other.vh,
        };
    }

    pub fn scale(self: CalcTerms, factor: f32) CalcTerms {
        return .{
            .px = self.px * factor,
            .em = self.em * factor,
            .rem = self.rem * factor,
            .percent = self.percent * factor,
            .vw = self.vw * factor,
            .vh = self.vh * factor,
        };
    }

    pub fn isFinite(self: CalcTerms) bool {
        return std.math.isFinite(self.px) and
            std.math.isFinite(self.em) and
            std.math.isFinite(self.rem) and
            std.math.isFinite(self.percent) and
            std.math.isFinite(self.vw) and
            std.math.isFinite(self.vh);
    }
};

pub const max_math_nodes: usize = 48;
pub const max_math_depth: u8 = 16;

pub const MathNodeKind = enum(u8) {
    number,
    length,
    add,
    sub,
    mul,
    div,
    neg,
    min_fn,
    max_fn,
    clamp_fn,
};

pub const MathNode = struct {
    value: f32 = 0.0,
    kind: MathNodeKind = .number,
    unit: LengthUnit = .px,
    a: u8 = 0,
    b: u8 = 0,
    c: u8 = 0,
    next: u8 = 0xff,
};

pub const MathExpr = struct {
    nodes: [max_math_nodes]MathNode = @splat(.{}),
    len: u8 = 0,
    root: u8 = 0,

    pub fn evalPx(self: *const MathExpr, ctx: LengthContext) ?f32 {
        if (self.len == 0 or self.root >= self.len or self.len > max_math_nodes) return null;
        return self.evalNode(self.root, ctx, 0);
    }

    pub fn uses(self: *const MathExpr, unit: LengthUnit) bool {
        for (self.nodes[0..self.len]) |n| {
            if (n.kind == .length and n.unit == unit) return true;
        }
        return false;
    }

    fn evalNode(self: *const MathExpr, idx: u8, ctx: LengthContext, depth: u8) ?f32 {
        if (depth >= max_math_depth or idx >= self.len) return null;
        const node = self.nodes[idx];
        const result: f32 = switch (node.kind) {
            .number => node.value,
            .length => switch (node.unit) {
                .px => node.value,
                .em => node.value * ctx.em_px,
                .rem => node.value * ctx.rem_px,
                .percent => (node.value / 100.0) * ctx.percent_base,
                .vh => (node.value / 100.0) * ctx.viewport_height,
                .vw => (node.value / 100.0) * ctx.viewport_width,
                .pt => node.value * (96.0 / 72.0),
            },
            .neg => blk: {
                const v = self.evalNode(node.a, ctx, depth + 1) orelse return null;
                break :blk -v;
            },
            .add => blk: {
                const l = self.evalNode(node.a, ctx, depth + 1) orelse return null;
                const r = self.evalNode(node.b, ctx, depth + 1) orelse return null;
                break :blk l + r;
            },
            .sub => blk: {
                const l = self.evalNode(node.a, ctx, depth + 1) orelse return null;
                const r = self.evalNode(node.b, ctx, depth + 1) orelse return null;
                break :blk l - r;
            },
            .mul => blk: {
                const l = self.evalNode(node.a, ctx, depth + 1) orelse return null;
                const r = self.evalNode(node.b, ctx, depth + 1) orelse return null;
                break :blk l * r;
            },
            .div => blk: {
                const l = self.evalNode(node.a, ctx, depth + 1) orelse return null;
                const r = self.evalNode(node.b, ctx, depth + 1) orelse return null;
                if (r == 0.0 or !std.math.isFinite(r)) return null;
                break :blk l / r;
            },
            .min_fn => blk: {
                var cur = node.a;
                if (cur >= self.len) return null;
                var best = self.evalNode(cur, ctx, depth + 1) orelse return null;
                var steps: usize = 0;
                cur = self.nodes[cur].next;
                while (cur != 0xff and steps < max_math_nodes) : (steps += 1) {
                    if (cur >= self.len) return null;
                    const v = self.evalNode(cur, ctx, depth + 1) orelse return null;
                    if (v < best) best = v;
                    cur = self.nodes[cur].next;
                }
                break :blk best;
            },
            .max_fn => blk: {
                var cur = node.a;
                if (cur >= self.len) return null;
                var best = self.evalNode(cur, ctx, depth + 1) orelse return null;
                var steps: usize = 0;
                cur = self.nodes[cur].next;
                while (cur != 0xff and steps < max_math_nodes) : (steps += 1) {
                    if (cur >= self.len) return null;
                    const v = self.evalNode(cur, ctx, depth + 1) orelse return null;
                    if (v > best) best = v;
                    cur = self.nodes[cur].next;
                }
                break :blk best;
            },
            .clamp_fn => blk: {
                const lo = self.evalNode(node.a, ctx, depth + 1) orelse return null;
                const val = self.evalNode(node.b, ctx, depth + 1) orelse return null;
                const hi = self.evalNode(node.c, ctx, depth + 1) orelse return null;
                // Per CSS Values 4: clamp(MIN, VAL, MAX) == max(MIN, min(VAL, MAX)).
                const capped = if (val < hi) val else hi;
                break :blk if (lo > capped) lo else capped;
            },
        };
        if (!std.math.isFinite(result)) return null;
        return result;
    }
};

const max_calc_depth: u8 = 16;

const CalcVal = union(enum) {
    number: f32,
    length: CalcTerms,
};

const CalcParser = struct {
    input: []const u8,
    pos: usize = 0,

    fn skipWs(self: *CalcParser) bool {
        const start = self.pos;
        while (self.pos < self.input.len and tokenizer.isWhitespace(self.input[self.pos])) : (self.pos += 1) {}
        return self.pos > start;
    }

    fn parseExpr(self: *CalcParser, depth: u8) ?CalcVal {
        if (depth >= max_calc_depth) return null;
        var acc = self.parseTerm(depth) orelse return null;

        while (true) {
            const ws_before = self.skipWs();
            if (self.pos >= self.input.len) break;
            const op = self.input[self.pos];
            if (op != '+' and op != '-') break;
            // CSS Values 4 requires whitespace on both sides of binary + and -.
            if (!ws_before) return null;
            self.pos += 1;
            const ws_after = self.skipWs();
            if (!ws_after) return null;

            const rhs = self.parseTerm(depth) orelse return null;
            acc = switch (acc) {
                .number => |ln| switch (rhs) {
                    .number => |rn| blk: {
                        const res = if (op == '+') ln + rn else ln - rn;
                        if (!std.math.isFinite(res)) return null;
                        break :blk .{ .number = res };
                    },
                    .length => return null,
                },
                .length => |ll| switch (rhs) {
                    .length => |rl| blk: {
                        const res = if (op == '+') ll.add(rl) else ll.sub(rl);
                        if (!res.isFinite()) return null;
                        break :blk .{ .length = res };
                    },
                    .number => return null,
                },
            };
        }
        return acc;
    }

    fn parseTerm(self: *CalcParser, depth: u8) ?CalcVal {
        var acc = self.parseFactor(depth) orelse return null;

        while (true) {
            const saved_pos = self.pos;
            _ = self.skipWs();
            if (self.pos >= self.input.len) {
                self.pos = saved_pos;
                break;
            }
            const op = self.input[self.pos];
            if (op != '*' and op != '/') {
                self.pos = saved_pos;
                break;
            }
            self.pos += 1;
            _ = self.skipWs();

            const rhs = self.parseFactor(depth) orelse return null;
            if (op == '*') {
                acc = switch (acc) {
                    .number => |ln| switch (rhs) {
                        .number => |rn| blk: {
                            const res = ln * rn;
                            if (!std.math.isFinite(res)) return null;
                            break :blk .{ .number = res };
                        },
                        .length => |rl| blk: {
                            const res = rl.scale(ln);
                            if (!res.isFinite()) return null;
                            break :blk .{ .length = res };
                        },
                    },
                    .length => |ll| switch (rhs) {
                        .number => |rn| blk: {
                            const res = ll.scale(rn);
                            if (!res.isFinite()) return null;
                            break :blk .{ .length = res };
                        },
                        .length => return null,
                    },
                };
            } else {
                const denom = switch (rhs) {
                    .number => |rn| rn,
                    .length => return null,
                };
                if (denom == 0.0 or !std.math.isFinite(denom)) return null;
                acc = switch (acc) {
                    .number => |ln| blk: {
                        const res = ln / denom;
                        if (!std.math.isFinite(res)) return null;
                        break :blk .{ .number = res };
                    },
                    .length => |ll| blk: {
                        const res = ll.scale(1.0 / denom);
                        if (!res.isFinite()) return null;
                        break :blk .{ .length = res };
                    },
                };
            }
        }
        return acc;
    }

    fn parseFactor(self: *CalcParser, depth: u8) ?CalcVal {
        _ = self.skipWs();
        if (self.pos >= self.input.len) return null;

        if (self.pos + 5 <= self.input.len and std.ascii.eqlIgnoreCase(self.input[self.pos .. self.pos + 5], "calc(")) {
            self.pos += 5;
            const val = self.parseExpr(depth + 1) orelse return null;
            _ = self.skipWs();
            if (self.pos >= self.input.len or self.input[self.pos] != ')') return null;
            self.pos += 1;
            return val;
        }

        if (self.input[self.pos] == '(') {
            self.pos += 1;
            const val = self.parseExpr(depth + 1) orelse return null;
            _ = self.skipWs();
            if (self.pos >= self.input.len or self.input[self.pos] != ')') return null;
            self.pos += 1;
            return val;
        }

        if ((self.input[self.pos] == '+' or self.input[self.pos] == '-') and
            self.pos + 1 < self.input.len and
            (self.input[self.pos + 1] == '(' or
                (self.pos + 6 <= self.input.len and std.ascii.eqlIgnoreCase(self.input[self.pos + 1 .. self.pos + 6], "calc("))))
        {
            const neg = (self.input[self.pos] == '-');
            self.pos += 1;
            const inner = self.parseFactor(depth + 1) orelse return null;
            if (!neg) return inner;
            return switch (inner) {
                .number => |n| .{ .number = -n },
                .length => |l| .{ .length = l.scale(-1.0) },
            };
        }

        return self.parseNumericOrDimension();
    }

    fn parseNumericOrDimension(self: *CalcParser) ?CalcVal {
        const start = self.pos;
        if (self.pos < self.input.len and (self.input[self.pos] == '+' or self.input[self.pos] == '-')) {
            self.pos += 1;
        }
        const digits_start = self.pos;
        while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
        var has_digits = self.pos > digits_start;
        if (self.pos < self.input.len and self.input[self.pos] == '.') {
            self.pos += 1;
            const frac_start = self.pos;
            while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
            if (self.pos > frac_start) has_digits = true;
        }
        if (!has_digits) return null;

        if (self.pos < self.input.len and (self.input[self.pos] == 'e' or self.input[self.pos] == 'E')) {
            var look = self.pos + 1;
            if (look < self.input.len and (self.input[look] == '+' or self.input[look] == '-')) look += 1;
            if (look < self.input.len and std.ascii.isDigit(self.input[look])) {
                self.pos = look;
                while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
            }
        }

        const num_str = self.input[start..self.pos];
        const num = std.fmt.parseFloat(f32, num_str) catch return null;
        if (!std.math.isFinite(num)) return null;

        if (self.pos < self.input.len and self.input[self.pos] == '%') {
            self.pos += 1;
            return .{ .length = .{ .percent = num } };
        }

        const unit_start = self.pos;
        while (self.pos < self.input.len and std.ascii.isAlphabetic(self.input[self.pos])) : (self.pos += 1) {}
        const unit = self.input[unit_start..self.pos];
        if (unit.len == 0) {
            return .{ .number = num };
        }
        if (std.ascii.eqlIgnoreCase(unit, "px")) return .{ .length = .{ .px = num } };
        if (std.ascii.eqlIgnoreCase(unit, "pt")) return .{ .length = .{ .px = num * (96.0 / 72.0) } };
        if (std.ascii.eqlIgnoreCase(unit, "pc")) return .{ .length = .{ .px = num * 16.0 } };
        if (std.ascii.eqlIgnoreCase(unit, "in")) return .{ .length = .{ .px = num * 96.0 } };
        if (std.ascii.eqlIgnoreCase(unit, "cm")) return .{ .length = .{ .px = num * (96.0 / 2.54) } };
        if (std.ascii.eqlIgnoreCase(unit, "mm")) return .{ .length = .{ .px = num * (96.0 / 25.4) } };
        if (std.ascii.eqlIgnoreCase(unit, "em")) return .{ .length = .{ .em = num } };
        if (std.ascii.eqlIgnoreCase(unit, "rem")) return .{ .length = .{ .rem = num } };
        if (std.ascii.eqlIgnoreCase(unit, "vw")) return .{ .length = .{ .vw = num } };
        if (std.ascii.eqlIgnoreCase(unit, "vh")) return .{ .length = .{ .vh = num } };
        return null;
    }
};

pub fn parseCalcLength(inner: []const u8) ?Length {
    const trimmed = source_text.trimCss(inner);
    if (trimmed.len == 0) return null;

    var p = CalcParser{ .input = trimmed };
    const val = p.parseExpr(0) orelse return null;
    _ = p.skipWs();
    if (p.pos != p.input.len) return null;

    const terms = switch (val) {
        .length => |t| t,
        .number => return null,
    };
    if (!terms.isFinite()) return null;

    var nonzero_count: u8 = 0;
    var single_unit: LengthUnit = .px;
    var single_val: f32 = 0.0;

    if (terms.px != 0.0) {
        nonzero_count += 1;
        single_unit = .px;
        single_val = terms.px;
    }
    if (terms.em != 0.0) {
        nonzero_count += 1;
        single_unit = .em;
        single_val = terms.em;
    }
    if (terms.rem != 0.0) {
        nonzero_count += 1;
        single_unit = .rem;
        single_val = terms.rem;
    }
    if (terms.percent != 0.0) {
        nonzero_count += 1;
        single_unit = .percent;
        single_val = terms.percent;
    }
    if (terms.vw != 0.0) {
        nonzero_count += 1;
        single_unit = .vw;
        single_val = terms.vw;
    }
    if (terms.vh != 0.0) {
        nonzero_count += 1;
        single_unit = .vh;
        single_val = terms.vh;
    }

    if (nonzero_count == 0) {
        return .{ .value = 0.0, .unit = .px };
    }
    if (nonzero_count == 1) {
        return .{ .value = single_val, .unit = single_unit };
    }
    return .{
        .value = 0.0,
        .unit = .px,
        .is_calc = true,
        .calc_terms = terms,
    };
}

const MathType = enum {
    number,
    length,
};

const MathResult = struct {
    idx: u8,
    ty: MathType,
};

const MathParser = struct {
    input: []const u8,
    pos: usize = 0,
    expr: MathExpr = .{},

    fn allocNode(self: *MathParser, node: MathNode) ?u8 {
        if (self.expr.len >= max_math_nodes) return null;
        const idx = self.expr.len;
        self.expr.nodes[idx] = node;
        self.expr.len += 1;
        return idx;
    }

    fn skipWs(self: *MathParser) bool {
        const start = self.pos;
        while (self.pos < self.input.len and tokenizer.isWhitespace(self.input[self.pos])) : (self.pos += 1) {}
        return self.pos > start;
    }

    fn matchPrefixIgnoreCase(self: *const MathParser, prefix: []const u8) bool {
        if (self.pos + prefix.len > self.input.len) return false;
        return std.ascii.eqlIgnoreCase(self.input[self.pos .. self.pos + prefix.len], prefix);
    }

    fn parseExpr(self: *MathParser, depth: u8) ?MathResult {
        if (depth >= max_math_depth) return null;
        var acc = self.parseTerm(depth) orelse return null;

        while (true) {
            const ws_before = self.skipWs();
            if (self.pos >= self.input.len) break;
            const op = self.input[self.pos];
            if (op != '+' and op != '-') break;
            // CSS Values 4 requires whitespace on both sides of binary + and -.
            if (!ws_before) return null;
            self.pos += 1;
            const ws_after = self.skipWs();
            if (!ws_after) return null;

            const rhs = self.parseTerm(depth) orelse return null;
            if (acc.ty != rhs.ty) return null;

            const node_idx = self.allocNode(.{
                .kind = if (op == '+') .add else .sub,
                .a = acc.idx,
                .b = rhs.idx,
            }) orelse return null;
            acc = .{ .idx = node_idx, .ty = acc.ty };
        }
        return acc;
    }

    fn parseTerm(self: *MathParser, depth: u8) ?MathResult {
        var acc = self.parseFactor(depth) orelse return null;

        while (true) {
            const saved_pos = self.pos;
            _ = self.skipWs();
            if (self.pos >= self.input.len) {
                self.pos = saved_pos;
                break;
            }
            const op = self.input[self.pos];
            if (op != '*' and op != '/') {
                self.pos = saved_pos;
                break;
            }
            self.pos += 1;
            _ = self.skipWs();

            const rhs = self.parseFactor(depth) orelse return null;
            if (op == '*') {
                if (acc.ty == .length and rhs.ty == .length) return null;
                const res_ty: MathType = if (acc.ty == .length or rhs.ty == .length) .length else .number;
                const node_idx = self.allocNode(.{
                    .kind = .mul,
                    .a = acc.idx,
                    .b = rhs.idx,
                }) orelse return null;
                acc = .{ .idx = node_idx, .ty = res_ty };
            } else {
                if (rhs.ty != .number) return null;
                // Fail closed at parse time if the scalar divisor evaluates to 0 or non-finite.
                const denom = self.expr.evalNode(rhs.idx, .{}, 0) orelse return null;
                if (denom == 0.0 or !std.math.isFinite(denom)) return null;
                const node_idx = self.allocNode(.{
                    .kind = .div,
                    .a = acc.idx,
                    .b = rhs.idx,
                }) orelse return null;
                acc = .{ .idx = node_idx, .ty = acc.ty };
            }
        }
        return acc;
    }

    fn parseFactor(self: *MathParser, depth: u8) ?MathResult {
        if (depth >= max_math_depth) return null;
        _ = self.skipWs();
        if (self.pos >= self.input.len) return null;

        if (self.matchPrefixIgnoreCase("calc(")) {
            self.pos += 5;
            const val = self.parseExpr(depth + 1) orelse return null;
            _ = self.skipWs();
            if (self.pos >= self.input.len or self.input[self.pos] != ')') return null;
            self.pos += 1;
            return val;
        }

        if (self.matchPrefixIgnoreCase("min(")) {
            self.pos += 4;
            return self.parseMinMaxArgs(.min_fn, depth + 1);
        }

        if (self.matchPrefixIgnoreCase("max(")) {
            self.pos += 4;
            return self.parseMinMaxArgs(.max_fn, depth + 1);
        }

        if (self.matchPrefixIgnoreCase("clamp(")) {
            self.pos += 6;
            return self.parseClampArgs(depth + 1);
        }

        if (self.input[self.pos] == '(') {
            self.pos += 1;
            const val = self.parseExpr(depth + 1) orelse return null;
            _ = self.skipWs();
            if (self.pos >= self.input.len or self.input[self.pos] != ')') return null;
            self.pos += 1;
            return val;
        }

        if ((self.input[self.pos] == '+' or self.input[self.pos] == '-') and
            self.pos + 1 < self.input.len and
            !std.ascii.isDigit(self.input[self.pos + 1]) and
            self.input[self.pos + 1] != '.')
        {
            const neg = (self.input[self.pos] == '-');
            self.pos += 1;
            const inner = self.parseFactor(depth + 1) orelse return null;
            if (!neg) return inner;
            const node_idx = self.allocNode(.{
                .kind = .neg,
                .a = inner.idx,
            }) orelse return null;
            return .{ .idx = node_idx, .ty = inner.ty };
        }

        return self.parseNumericOrDimension();
    }

    fn parseMinMaxArgs(self: *MathParser, kind: MathNodeKind, depth: u8) ?MathResult {
        if (depth >= max_math_depth) return null;
        _ = self.skipWs();
        if (self.pos >= self.input.len or self.input[self.pos] == ')') return null;

        const first = self.parseExpr(depth) orelse return null;
        var last_idx = first.idx;
        const expected_ty = first.ty;

        while (true) {
            _ = self.skipWs();
            if (self.pos >= self.input.len) return null;
            if (self.input[self.pos] == ')') {
                self.pos += 1;
                break;
            }
            if (self.input[self.pos] != ',') return null;
            self.pos += 1;
            const arg = self.parseExpr(depth) orelse return null;
            if (arg.ty != expected_ty) return null;
            self.expr.nodes[last_idx].next = arg.idx;
            last_idx = arg.idx;
        }

        const fn_idx = self.allocNode(.{
            .kind = kind,
            .a = first.idx,
        }) orelse return null;
        return .{ .idx = fn_idx, .ty = expected_ty };
    }

    fn parseClampArgs(self: *MathParser, depth: u8) ?MathResult {
        if (depth >= max_math_depth) return null;
        _ = self.skipWs();
        if (self.pos >= self.input.len or self.input[self.pos] == ')') return null;

        const lo = self.parseExpr(depth) orelse return null;
        _ = self.skipWs();
        if (self.pos >= self.input.len or self.input[self.pos] != ',') return null;
        self.pos += 1;

        const val = self.parseExpr(depth) orelse return null;
        if (val.ty != lo.ty) return null;
        _ = self.skipWs();
        if (self.pos >= self.input.len or self.input[self.pos] != ',') return null;
        self.pos += 1;

        const hi = self.parseExpr(depth) orelse return null;
        if (hi.ty != lo.ty) return null;
        _ = self.skipWs();
        if (self.pos >= self.input.len or self.input[self.pos] != ')') return null;
        self.pos += 1;

        const fn_idx = self.allocNode(.{
            .kind = .clamp_fn,
            .a = lo.idx,
            .b = val.idx,
            .c = hi.idx,
        }) orelse return null;
        return .{ .idx = fn_idx, .ty = lo.ty };
    }

    fn parseNumericOrDimension(self: *MathParser) ?MathResult {
        const start = self.pos;
        if (self.pos < self.input.len and (self.input[self.pos] == '+' or self.input[self.pos] == '-')) {
            self.pos += 1;
        }
        const digits_start = self.pos;
        while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
        var has_digits = self.pos > digits_start;
        if (self.pos < self.input.len and self.input[self.pos] == '.') {
            self.pos += 1;
            const frac_start = self.pos;
            while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
            if (self.pos > frac_start) has_digits = true;
        }
        if (!has_digits) return null;

        if (self.pos < self.input.len and (self.input[self.pos] == 'e' or self.input[self.pos] == 'E')) {
            var look = self.pos + 1;
            if (look < self.input.len and (self.input[look] == '+' or self.input[look] == '-')) look += 1;
            if (look < self.input.len and std.ascii.isDigit(self.input[look])) {
                self.pos = look;
                while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
            }
        }

        const num_str = self.input[start..self.pos];
        const num = std.fmt.parseFloat(f32, num_str) catch return null;
        if (!std.math.isFinite(num)) return null;

        if (self.pos < self.input.len and self.input[self.pos] == '%') {
            self.pos += 1;
            const idx = self.allocNode(.{ .kind = .length, .unit = .percent, .value = num }) orelse return null;
            return .{ .idx = idx, .ty = .length };
        }

        const unit_start = self.pos;
        while (self.pos < self.input.len and std.ascii.isAlphabetic(self.input[self.pos])) : (self.pos += 1) {}
        const unit = self.input[unit_start..self.pos];
        if (unit.len == 0) {
            const idx = self.allocNode(.{ .kind = .number, .value = num }) orelse return null;
            return .{ .idx = idx, .ty = .number };
        }

        const resolved: struct { v: f32, u: LengthUnit } = if (std.ascii.eqlIgnoreCase(unit, "px"))
            .{ .v = num, .u = .px }
        else if (std.ascii.eqlIgnoreCase(unit, "pt"))
            .{ .v = num, .u = .pt }
        else if (std.ascii.eqlIgnoreCase(unit, "pc"))
            .{ .v = num * 16.0, .u = .px }
        else if (std.ascii.eqlIgnoreCase(unit, "in"))
            .{ .v = num * 96.0, .u = .px }
        else if (std.ascii.eqlIgnoreCase(unit, "cm"))
            .{ .v = num * (96.0 / 2.54), .u = .px }
        else if (std.ascii.eqlIgnoreCase(unit, "mm"))
            .{ .v = num * (96.0 / 25.4), .u = .px }
        else if (std.ascii.eqlIgnoreCase(unit, "em"))
            .{ .v = num, .u = .em }
        else if (std.ascii.eqlIgnoreCase(unit, "rem"))
            .{ .v = num, .u = .rem }
        else if (std.ascii.eqlIgnoreCase(unit, "vw"))
            .{ .v = num, .u = .vw }
        else if (std.ascii.eqlIgnoreCase(unit, "vh"))
            .{ .v = num, .u = .vh }
        else
            return null;

        if (!std.math.isFinite(resolved.v)) return null;
        const idx = self.allocNode(.{ .kind = .length, .unit = resolved.u, .value = resolved.v }) orelse return null;
        return .{ .idx = idx, .ty = .length };
    }
};

pub fn parseMathLength(raw: []const u8) ?Length {
    const trimmed = source_text.trimCss(raw);
    if (trimmed.len == 0) return null;

    var p = MathParser{ .input = trimmed };
    const root = p.parseFactor(0) orelse return null;
    _ = p.skipWs();
    if (p.pos != p.input.len) return null;
    if (root.ty != .length) return null;

    p.expr.root = root.idx;
    // Smoke-check evaluation with a default finite context to reject overflow/NaN expressions.
    _ = p.expr.evalPx(.{}) orelse return null;
    return .{
        .value = 0.0,
        .unit = .px,
        .is_calc = true,
        .has_math_expr = true,
        .math_expr = p.expr,
    };
}
