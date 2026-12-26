//! Value definition syntax, as standards write it, and the values that match it.
//!
//! Juxtaposition, `&&`, `||`, `|`, brackets and the multipliers `*`, `+`, `?`, `#` and `{a,b}` mean
//! what they mean in CSS Values. A `~` after `{a,b}` leaves out values that repeat the first one.
//! Of the alternatives the longest match wins. A match is written in the order of the syntax.

const std = @import("std");
const component = @import("component.zig");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;

pub const Node = union(enum) {
    keyword: []const u8,
    comma,
    slash,
    type: types.Type,
    sequence: []const Node,
    /// `&&`
    all: []const Node,
    /// `||`
    some: []const Node,
    /// `|`
    one: []const Node,
    repeat: Repeat,
    function: struct { name: []const u8, args: *const Node },
    brackets: *const Node,

    const Repeat = struct {
        node: *const Node,
        min: usize = 0,
        max: usize = std.math.maxInt(usize),
        commas: bool = false,
        brief: bool = false,
    };
};

/// The syntax that `text` describes.
pub fn parse(comptime text: []const u8) *const Node {
    return comptime blk: {
        @setEvalBranchQuota(200_000);
        var parser: Parser = .{ .text = text };
        const node = parser.alternatives();
        if (parser.next() != null) @compileError("stray text in the syntax " ++ text);
        break :blk boxed(node);
    };
}

fn boxed(comptime node: Node) *const Node {
    const out = node;
    return &out;
}

fn listed(comptime nodes: []const Node) []const Node {
    const out = nodes[0..nodes.len].*;
    return &out;
}

const Parser = struct {
    text: []const u8,
    at: usize = 0,

    fn next(comptime self: *Parser) ?u8 {
        while (self.at < self.text.len and self.text[self.at] == ' ') self.at += 1;
        return if (self.at < self.text.len) self.text[self.at] else null;
    }

    fn eat(comptime self: *Parser, comptime mark: []const u8) bool {
        _ = self.next();
        if (!std.mem.startsWith(u8, self.text[self.at..], mark)) return false;
        if (mark.len == 1 and mark[0] == '|' and self.at + 1 < self.text.len and self.text[self.at + 1] == '|') return false;
        self.at += mark.len;
        return true;
    }

    fn alternatives(comptime self: *Parser) Node {
        return self.group("|", "one");
    }

    fn group(comptime self: *Parser, comptime mark: []const u8, comptime tag: []const u8) Node {
        var nodes: []const Node = &.{self.inner(mark)};
        while (self.eat(mark)) nodes = nodes ++ &[_]Node{self.inner(mark)};
        return if (nodes.len == 1) nodes[0] else @unionInit(Node, tag, listed(nodes));
    }

    fn inner(comptime self: *Parser, comptime mark: []const u8) Node {
        if (mark.len == 1) return self.group("||", "some");
        if (mark[0] == '|') return self.group("&&", "all");
        return self.sequence();
    }

    fn sequence(comptime self: *Parser) Node {
        var nodes: []const Node = &.{};
        while (self.next()) |c| {
            if (c == '|' or c == '&' or c == ']' or c == ')' or std.mem.startsWith(u8, self.text[self.at..], "']'")) break;
            nodes = nodes ++ &[_]Node{self.multiplied()};
        }
        if (nodes.len == 0) @compileError("nothing to match in the syntax " ++ self.text);
        return if (nodes.len == 1) nodes[0] else .{ .sequence = listed(nodes) };
    }

    fn multiplied(comptime self: *Parser) Node {
        var node = self.primary();
        while (self.at < self.text.len) {
            var repeat: Node.Repeat = .{ .node = undefined };
            switch (self.text[self.at]) {
                '*' => {},
                '+' => repeat.min = 1,
                '?' => repeat.max = 1,
                '#' => {
                    repeat.min = 1;
                    repeat.commas = true;
                },
                '{' => {
                    const end = std.mem.findScalarPos(u8, self.text, self.at, '}').?;
                    const range = self.text[self.at + 1 .. end];
                    const comma = std.mem.findScalar(u8, range, ',');
                    repeat.min = number(range[0 .. comma orelse range.len]);
                    repeat.max = if (comma) |c| number(range[c + 1 ..]) else repeat.min;
                    self.at = end;
                    if (end + 1 < self.text.len and self.text[end + 1] == '~') {
                        repeat.brief = true;
                        self.at += 1;
                    }
                },
                else => break,
            }
            self.at += 1;
            repeat.node = boxed(node);
            node = .{ .repeat = repeat };
        }
        return node;
    }

    fn number(comptime text: []const u8) usize {
        return std.fmt.parseInt(usize, text, 10) catch unreachable;
    }

    fn primary(comptime self: *Parser) Node {
        if (self.eat("'['")) {
            const inside = self.alternatives();
            if (!self.eat("']'")) @compileError("open bracket in the syntax " ++ self.text);
            return .{ .brackets = boxed(inside) };
        }
        if (self.eat("[")) {
            const inside = self.alternatives();
            if (!self.eat("]")) @compileError("open group in the syntax " ++ self.text);
            return inside;
        }
        if (self.eat(",")) return .comma;
        if (self.eat("/")) return .slash;
        if (self.eat("<")) {
            const end = std.mem.findScalarPos(u8, self.text, self.at, '>').?;
            defer self.at = end + 1;
            return .{ .type = types.byName(self.text[self.at..end]) };
        }
        const start = self.at;
        while (self.at < self.text.len and (std.ascii.isAlphanumeric(self.text[self.at]) or self.text[self.at] == '-')) self.at += 1;
        if (start == self.at) @compileError("unknown mark in the syntax " ++ self.text[start..]);
        const word = self.text[start..self.at];
        if (self.at < self.text.len and self.text[self.at] == '(') {
            self.at += 1;
            const args = self.alternatives();
            if (!self.eat(")")) @compileError("open function in the syntax " ++ self.text);
            return .{ .function = .{ .name = word, .args = boxed(args) } };
        }
        return .{ .keyword = word };
    }
};

pub const Text = std.ArrayList(u8);

/// Writes `piece` after what is there, with a space in between.
pub fn append(a: Allocator, out: *Text, piece: []const u8) Error!void {
    if (piece.len == 0) return;
    if (out.items.len > 0 and out.items[out.items.len - 1] != ' ' and piece[0] != ',') try out.append(a, ' ');
    try out.appendSlice(a, piece);
}

/// The canonical text of `items`, or null when they do not match as a whole.
pub fn match(a: Allocator, node: *const Node, items: []const Component) Error!?[]const u8 {
    var out: Text = .empty;
    const end = try matchPrefix(a, node, items, 0, &out) orelse return null;
    return if (end == items.len) out.items else null;
}

/// Matches as much as possible from `at` on, and returns where that ends. `out` is only to be used
/// when there is a match.
pub fn matchPrefix(a: Allocator, node: *const Node, items: []const Component, at: usize, out: *Text) Error!?usize {
    switch (node.*) {
        .keyword => |word| {
            if (at == items.len or !items[at].is(word)) return null;
            try append(a, out, word);
            return at + 1;
        },
        .comma => {
            if (at == items.len or items[at].kind != .comma) return null;
            try out.appendSlice(a, ", ");
            return at + 1;
        },
        .slash => {
            if (at == items.len or items[at].kind != .slash) return null;
            try append(a, out, "/");
            return at + 1;
        },
        .type => |t| {
            var used: usize = 0;
            const text = try types.match(a, t, items[at..], &used) orelse return null;
            try append(a, out, text);
            return at + used;
        },
        .sequence => |nodes| {
            var end = at;
            for (nodes) |*n| end = try matchPrefix(a, n, items, end, out) orelse return null;
            return end;
        },
        .one => |nodes| {
            var best: ?usize = null;
            var best_text: Text = .empty;
            for (nodes) |*n| {
                var text: Text = .empty;
                const end = try matchPrefix(a, n, items, at, &text) orelse continue;
                if (best != null and best.? >= end) continue;
                best = end;
                best_text = text;
            }
            if (best != null) try append(a, out, best_text.items);
            return best;
        },
        .all, .some => |nodes| {
            var texts: [16]?[]const u8 = @splat(null);
            const end = try matchAnyOrder(a, nodes, items, at, texts[0..nodes.len]);
            var count: usize = 0;
            for (texts[0..nodes.len]) |text| if (text) |t| {
                count += 1;
                try append(a, out, t);
            };
            if (node.* == .all) for (nodes, texts[0..nodes.len]) |n, text| {
                if (text == null and !(n == .repeat and n.repeat.min == 0)) return null;
            };
            return if (count == 0) null else end;
        },
        .repeat => |repeat| {
            var end = at;
            var count: usize = 0;
            var values: std.ArrayList([]const u8) = .empty;
            while (count < repeat.max) : (count += 1) {
                var from = end;
                if (repeat.commas and count > 0) {
                    if (end == items.len or items[end].kind != .comma) break;
                    from += 1;
                }
                var text: Text = .empty;
                const next = try matchPrefix(a, repeat.node, items, from, &text) orelse break;
                if (next == from) break;
                end = next;
                try values.append(a, text.items);
            }
            if (count < repeat.min) return null;
            if (repeat.brief) while (values.items.len > 1) {
                // The value of the opposite side, or of the first when there are two.
                const last = values.items.len - 1;
                if (!std.mem.eql(u8, values.items[last], values.items[if (last > 1) last - 2 else 0])) break;
                _ = values.pop();
            };
            for (values.items, 0..) |text, i| {
                if (repeat.commas and i > 0) try out.appendSlice(a, ", ");
                try append(a, out, text);
            }
            return end;
        },
        .function => |f| {
            if (at == items.len or items[at].kind != .function or !std.ascii.eqlIgnoreCase(items[at].text, f.name)) return null;
            const args = try match(a, f.args, items[at].children) orelse return null;
            try append(a, out, try std.fmt.allocPrint(a, "{s}({s})", .{ f.name, args }));
            return at + 1;
        },
        .brackets => |inside| {
            if (at == items.len or items[at].kind != .brackets) return null;
            const children = items[at].children;
            if (children.len == 0) return at + 1;
            const args = try match(a, inside, children) orelse return null;
            try append(a, out, try std.fmt.allocPrint(a, "[{s}]", .{args}));
            return at + 1;
        },
    }
}

/// Matches each of `nodes` at most once in any order. `texts` gets the ones that matched.
pub fn matchAnyOrder(a: Allocator, nodes: []const Node, items: []const Component, start: usize, texts: []?[]const u8) Error!usize {
    var at = start;
    next: while (at < items.len) {
        for (nodes, texts) |*node, *known| {
            if (known.* != null) continue;
            var text: Text = .empty;
            const end = try matchPrefix(a, node, items, at, &text) orelse continue;
            if (end == at) continue;
            known.* = text.items;
            at = end;
            continue :next;
        }
        break;
    }
    return at;
}
