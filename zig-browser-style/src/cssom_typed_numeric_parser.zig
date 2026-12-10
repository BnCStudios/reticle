//! CSS numeric token parsing and math-value reification, without a layout
//! basis. The caller's Store is appended to only by a successful parse.
const std = @import("std");
const typed = @import("cssom_typed_numeric.zig");
const escapes = @import("css_name_escape.zig");
const Serial = @import("cssom_values.zig").Serial;
const Fault = typed.Fault;
const Index = typed.Index;
const Unit = typed.Unit;
const Value = typed.Value;
const Store = typed.Store;

pub fn parse(store: *Store, source: []const u8) Fault!Index {
    if (source.len > 4096) return error.Unsupported;
    const checkpoint = store.len;
    errdefer store.len = checkpoint;
    var p: Parser = .{ .source = source, .store = store };
    _ = p.space();
    const id = if (p.startsNumber()) try p.number(false) else try p.function(0, true);
    _ = p.space();
    if (p.at != source.len) return error.SyntaxError;
    return id;
}

const Parser = struct {
    source: []const u8,
    store: *Store,
    at: usize = 0,

    fn peek(p: Parser, ahead: usize) u8 {
        return if (p.at + ahead < p.source.len) p.source[p.at + ahead] else 0;
    }

    fn take(p: *Parser, c: u8) bool {
        if (p.at == p.source.len or p.peek(0) != c) return false;
        p.at += 1;
        return true;
    }

    // CSS Syntax drops comments; they do not supply the whitespace required
    // by the calc-sum grammar. A comment running to EOF is also consumed.
    fn space(p: *Parser) bool {
        var found_space = false;
        while (p.at < p.source.len) {
            switch (p.peek(0)) {
                ' ', '\t', '\n', '\r', '\x0c' => {
                    p.at += 1;
                    found_space = true;
                },
                '/' => {
                    if (p.peek(1) != '*') break;
                    const n = std.mem.indexOf(u8, p.source[p.at + 2 ..], "*/") orelse {
                        p.at = p.source.len;
                        break;
                    };
                    p.at += n + 4;
                },
                else => break,
            }
        }
        return found_space;
    }

    fn startsNumber(p: Parser) bool {
        const start: usize = if (p.peek(0) == '+' or p.peek(0) == '-') 1 else 0;
        return std.ascii.isDigit(p.peek(start)) or (p.peek(start) == '.' and std.ascii.isDigit(p.peek(start + 1)));
    }

    fn ident(p: *Parser, out: []u8) Fault![]const u8 {
        var len: usize = 0;
        while (p.at < p.source.len) {
            const next = p.peek(0);
            if (next == '\\') {
                const part = escapes.consume(p.source, p.at) catch return error.SyntaxError;
                if (part.len > out.len - len) return error.Unsupported;
                @memcpy(out[len..][0..part.len], part.bytes[0..part.len]);
                len += part.len;
                p.at = part.next;
            } else if (std.ascii.isAlphanumeric(next) or next == '-' or next == '_' or next >= 128) {
                if (len == out.len) return error.Unsupported;
                out[len] = next;
                len += 1;
                p.at += 1;
            } else break;
        }
        if (len == 0) return error.SyntaxError;
        return out[0..len];
    }

    fn push(p: *Parser, v: Value) Fault!Index {
        if (!std.math.isFinite(v.magnitude) or @abs(v.magnitude) > std.math.floatMax(f32)) return error.Unsupported;
        return p.store.append(v);
    }

    fn number(p: *Parser, math: bool) Fault!Index {
        const start = p.at;
        if (p.peek(0) == '+' or p.peek(0) == '-') p.at += 1;
        while (std.ascii.isDigit(p.peek(0))) p.at += 1;
        if (p.peek(0) == '.' and std.ascii.isDigit(p.peek(1))) {
            p.at += 1;
            while (std.ascii.isDigit(p.peek(0))) p.at += 1;
        }
        if (p.peek(0) == 'e' or p.peek(0) == 'E') {
            const gap: usize = if (p.peek(1) == '+' or p.peek(1) == '-') 2 else 1;
            if (std.ascii.isDigit(p.peek(gap))) {
                p.at += gap;
                while (std.ascii.isDigit(p.peek(0))) p.at += 1;
            }
        }
        const n = std.fmt.parseFloat(f64, p.source[start..p.at]) catch return error.SyntaxError;
        const unit: Unit = if (p.take('%')) .percent else pick: {
            const c = p.peek(0);
            if (!(std.ascii.isAlphabetic(c) or c == '-' or c == '_' or c == '\\' or c >= 128)) break :pick .number;
            var buf: [64]u8 = undefined;
            const name = try p.ident(&buf);
            const dimension = Unit.lookup(name) orelse return error.SyntaxError;
            if (dimension == .percent or dimension == .number) return error.SyntaxError;
            break :pick dimension;
        };
        if (math and unit == .fr) return error.SyntaxError;
        const v: Value = .{ .magnitude = n, .unit = unit };
        return p.push(if (math) v.to(@tagName(canonical(unit))) catch v else v);
    }

    fn compose(p: *Parser, op: typed.Op, args: []const Index) Fault!Index {
        const id = p.store.make(op, args) catch |e| return if (e == error.TypeError) error.SyntaxError else e;
        // CSS calc percentages use a length hint, not arbitrary Typed OM
        // constructors' percentage polymorphism.
        if ((try p.store.numericType(id)).percent_hint) |hint| if (hint != .length) return error.SyntaxError;
        return id;
    }

    fn close(p: *Parser) Fault!void {
        _ = p.space();
        // CSS Syntax's simple block/function consumers implicitly close at EOF.
        if (!p.take(')') and p.at != p.source.len) return error.SyntaxError;
    }

    fn function(p: *Parser, depth: u8, root: bool) Fault!Index {
        if (depth > 12) return error.Unsupported;
        var buf: [64]u8 = undefined;
        const name = try p.ident(&buf);
        if (!p.take('(')) return error.SyntaxError;
        const ci = std.ascii.eqlIgnoreCase;
        if (ci(name, "calc") or ci(name, "-webkit-calc")) {
            const id = try p.sum(depth + 1);
            try p.close();
            if (root and ci(name, "calc") and try p.store.kind(id) == .unit) return p.compose(.sum, &.{id});
            return id;
        }
        if (ci(name, "abs") or ci(name, "sign")) {
            if (root) return error.SyntaxError;
            const id = try p.sum(depth + 1);
            try p.close();
            const v = p.store.value(id) catch return error.SyntaxError;
            if (!comparable(v.unit)) return error.SyntaxError;
            if (ci(name, "abs")) return p.push(.{ .magnitude = @abs(v.magnitude), .unit = v.unit });
            return p.push(.{ .magnitude = if (v.magnitude == 0) v.magnitude else if (v.magnitude < 0) -1 else 1, .unit = .number });
        }
        if (!root) {
            var fn_names = std.mem.tokenizeScalar(u8, "sin cos tan asin acos atan atan2 pow sqrt hypot log exp round mod rem", ' ');
            while (fn_names.next()) |other| {
                if (ci(name, other)) return error.Unsupported;
            }
        }
        const op: typed.Op = if (ci(name, "min")) .min else if (ci(name, "max")) .max else if (ci(name, "clamp")) .clamp else return error.SyntaxError;
        var args: [8]Index = undefined;
        var n: usize = 0;
        while (true) {
            if (n == args.len) return error.Unsupported;
            args[n] = try p.sum(depth + 1);
            n += 1;
            _ = p.space();
            if (!p.take(',')) break;
        }
        try p.close();
        if (op == .clamp and n != 3) return error.SyntaxError;
        if (n == 1) return args[0];
        const first = p.store.value(args[0]) catch return p.compose(op, args[0..n]);
        if (!comparable(first.unit)) return p.compose(op, args[0..n]);
        var result = first;
        var operands: [8]f64 = undefined;
        operands[0] = first.magnitude;
        for (args[1..n], 1..) |id, i| {
            const v = p.store.value(id) catch return p.compose(op, args[0..n]);
            if (v.unit != first.unit) return p.compose(op, args[0..n]);
            operands[i] = v.magnitude;
        }
        result.magnitude = switch (op) {
            .min => std.mem.min(f64, operands[0..n]),
            .max => std.mem.max(f64, operands[0..n]),
            .clamp => @max(operands[0], @min(operands[1], operands[2])),
            else => unreachable,
        };
        return p.push(result);
    }

    fn atom(p: *Parser, depth: u8) Fault!Index {
        if (depth > 12) return error.Unsupported;
        _ = p.space();
        if (p.startsNumber()) return p.number(true);
        if (p.take('(')) {
            const id = try p.sum(depth + 1);
            try p.close();
            return id;
        }
        const checkpoint = p.at;
        var buf: [64]u8 = undefined;
        const name = try p.ident(&buf);
        if (p.peek(0) != '(') {
            const ci = std.ascii.eqlIgnoreCase;
            if (ci(name, "pi")) return p.push(.{ .magnitude = std.math.pi, .unit = .number });
            if (ci(name, "e")) return p.push(.{ .magnitude = std.math.e, .unit = .number });
            if (ci(name, "NaN") or ci(name, "infinity") or ci(name, "-infinity")) return error.Unsupported;
            return error.SyntaxError;
        }
        p.at = checkpoint;
        return p.function(depth, false);
    }

    fn product(p: *Parser, depth: u8) Fault!Index {
        var lhs = try p.atom(depth);
        while (true) {
            const before = p.at;
            _ = p.space();
            const division = p.take('/');
            if (!division and !p.take('*')) {
                p.at = before;
                return lhs;
            }
            const rhs = try p.atom(depth);
            if (p.store.value(rhs)) |v| {
                if (v.unit == .number) {
                    if (division and v.magnitude == 0) return error.Unsupported;
                    if (try p.scale(lhs, if (division) 1 / v.magnitude else v.magnitude)) |scaled| {
                        lhs = scaled;
                        continue;
                    }
                }
            } else |_| {}
            if (!division) {
                if (p.store.value(lhs)) |v| {
                    if (v.unit == .number) if (try p.scale(rhs, v.magnitude)) |scaled| {
                        lhs = scaled;
                        continue;
                    };
                } else |_| {}
            }
            const factor = if (division) factor: {
                if (p.store.value(rhs)) |v| {
                    if (v.unit == .number) break :factor try p.push(.{ .magnitude = 1 / v.magnitude, .unit = .number });
                } else |_| {}
                break :factor try p.compose(.invert, &.{rhs});
            } else rhs;
            if (try p.store.kind(lhs) == .product) {
                const existing = try p.store.childIndexes(lhs);
                if (existing.len == 8) return error.Unsupported;
                var factors: [8]Index = undefined;
                @memcpy(factors[0..existing.len], existing);
                factors[existing.len] = factor;
                lhs = try p.compose(.product, factors[0 .. existing.len + 1]);
            } else lhs = try p.compose(.product, &.{ lhs, factor });
        }
    }

    fn scale(p: *Parser, id: Index, factor: f64) Fault!?Index {
        if (p.store.value(id)) |v| return try p.push(.{ .unit = v.unit, .magnitude = v.magnitude * factor }) else |_| {}
        if (try p.store.kind(id) != .sum) return null;
        const children = try p.store.childIndexes(id);
        var values: Terms = .{};
        for (children) |child| try values.collect(p.store, child, factor);
        for (values.items[0..values.len]) |term| if (term.value == null) return null;
        return try values.finish(p);
    }

    fn sum(p: *Parser, depth: u8) Fault!Index {
        const first = try p.product(depth);
        var terms: Terms = .{};
        while (true) {
            const separated = p.space();
            const minus = p.take('-');
            if (!minus and !p.take('+')) break;
            if (!separated or !p.space()) return error.SyntaxError;
            if (terms.len == 0) try terms.collect(p.store, first, 1);
            try terms.collect(p.store, try p.product(depth), if (minus) -1 else 1);
        }
        if (terms.len == 0) return first;
        return terms.finish(p);
    }
};

fn canonical(unit: Unit) Unit {
    return switch (unit) {
        .in, .cm, .mm, .q, .pt, .pc => .px,
        .grad, .rad, .turn => .deg,
        .ms => .s,
        .khz => .hz,
        .dpi, .dpcm => .dppx,
        else => unit,
    };
}

fn comparable(unit: Unit) bool {
    return switch (canonical(unit)) {
        .number, .px, .deg, .s, .hz, .dppx => true,
        else => false,
    };
}

const Terms = struct {
    items: [8]struct { id: Index, value: ?Value, sign: f64 } = undefined,
    len: usize = 0,

    fn collect(t: *Terms, s: *const Store, id: Index, sign: f64) Fault!void {
        switch (try s.kind(id)) {
            .sum => for (try s.childIndexes(id)) |child| try t.collect(s, child, sign),
            .negate => try t.collect(s, (try s.childIndexes(id))[0], -sign),
            .unit => {
                var value = try s.value(id);
                value.magnitude *= sign;
                for (t.items[0..t.len]) |*item| if (item.value) |*old| {
                    if (old.unit == value.unit) {
                        old.magnitude += value.magnitude;
                        return;
                    }
                };
                if (t.len == t.items.len) return error.Unsupported;
                t.items[t.len] = .{ .id = id, .value = value, .sign = 1 };
                t.len += 1;
            },
            else => {
                if (t.len == t.items.len) return error.Unsupported;
                t.items[t.len] = .{ .id = id, .value = null, .sign = sign };
                t.len += 1;
            },
        }
    }

    fn finish(t: *const Terms, p: *Parser) Fault!Index {
        var args: [8]Index = undefined;
        for (t.items[0..t.len], args[0..t.len], 0..) |term, *out, i| {
            if (term.value) |original| {
                var v = original;
                const negate = i > 0 and v.magnitude < 0;
                if (negate) v.magnitude = -v.magnitude;
                const id = try p.push(v);
                out.* = if (negate) try p.compose(.negate, &.{id}) else id;
            } else out.* = if (term.sign < 0) try p.compose(.negate, &.{term.id}) else term.id;
        }
        if (t.len == 1) return args[0];
        return p.compose(.sum, args[0..t.len]);
    }
};

/// Serialize the actual object graph, not the source string. Every nested
/// arithmetic object is parenthesized except when an outer function already
/// provides the syntactic grouping.
pub fn serialize(store: *const Store, id: Index) Fault!Serial {
    var out: Serial = .{};
    render(store, id, &out, .root) catch |err| switch (err) {
        error.Invalid, error.Unsupported => return error.Unsupported,
        error.TypeError => return error.TypeError,
        error.SyntaxError => return error.SyntaxError,
        error.RangeError => return error.RangeError,
    };
    return out;
}

const Place = enum { root, nested, grouped };

fn render(s: *const Store, id: Index, out: *Serial, place: Place) (Fault || error{Invalid})!void {
    const kind = try s.kind(id);
    const ids = try s.childIndexes(id);
    if (kind == .unit) {
        const v = try (try s.value(id)).serialize();
        return out.add(v.slice());
    }
    if (kind == .min or kind == .max or kind == .clamp) {
        try out.add(@tagName(kind));
        try out.add("(");
        for (ids, 0..) |i, n| {
            if (n != 0) try out.add(", ");
            try render(s, i, out, .grouped);
        }
        return out.add(")");
    }
    switch (place) {
        .root => try out.add("calc("),
        .nested => try out.add("("),
        .grouped => {},
    }
    switch (kind) {
        .negate, .invert => {
            try out.add(if (kind == .negate) "-" else "1 / ");
            try render(s, ids[0], out, .nested);
        },
        .sum, .product => for (ids, 0..) |child, i| {
            const special: typed.Op = if (kind == .sum) .negate else .invert;
            if (i > 0 and try s.kind(child) == special) {
                try out.add(if (kind == .sum) " - " else " / ");
                try render(s, (try s.childIndexes(child))[0], out, .nested);
            } else {
                if (i > 0) try out.add(if (kind == .sum) " + " else " * ");
                try render(s, child, out, .nested);
            }
        },
        else => unreachable,
    }
    if (place != .grouped) try out.add(")");
}

test "math values retain context-dependent terms and canonicalize compatible units" {
    var s: Store = .{};
    const id = try parse(&s, "CaLc(1in - .5e2Px + 2em + 5px - 3vh)");
    try std.testing.expectEqualStrings("calc(51px + 2em - 3vh)", (try serialize(&s, id)).slice());
    const minimum = try parse(&s, "min(1s, 500ms)");
    try std.testing.expectEqual(Value{ .magnitude = 0.5, .unit = .s }, try s.value(minimum));
    const clamp = try parse(&s, "clamp(10px, 20%, 5vw)");
    try std.testing.expectEqualStrings("clamp(10px, 20%, 5vw)", (try serialize(&s, clamp)).slice());
}

test "token boundaries, escapes and transaction rollback" {
    var s: Store = .{};
    const id = try parse(&s, "c\\61lc(1\\70x /*a*/+/*b*/ -2px)");
    try std.testing.expectEqualStrings("calc(-1px)", (try serialize(&s, id)).slice());
    const committed = s.len;
    for ([_][]const u8{ "calc(1px/**/+/**/2px)", "calc(1px + 1s)", "1px 2", "1percent", "(1px)", "clamp(1px, 2px)", "calc(1% + 2s)", "calc(1fr)" }) |src| {
        try std.testing.expectError(error.SyntaxError, parse(&s, src));
        try std.testing.expectEqual(committed, s.len);
    }
    try std.testing.expectError(error.Unsupported, parse(&s, "calc(1 / 0)"));
    try std.testing.expectEqual(committed, s.len);
    try std.testing.expectEqualStrings("calc(-1px)", (try serialize(&s, id)).slice());
}

test "nested math keeps grouping until scalar distribution is safe" {
    var s: Store = .{};
    const id = try parse(&s, "calc(2 * (1px + 1em) - 3vh + 2 * min(10px, 20%))");
    try std.testing.expectEqualStrings("calc(2px + 2em - 3vh + (2 * min(10px, 20%)))", (try serialize(&s, id)).slice());
    const division = try parse(&s, "calc(9em / 2px)");
    try std.testing.expectEqualStrings("calc(9em / 2px)", (try serialize(&s, division)).slice());
}
