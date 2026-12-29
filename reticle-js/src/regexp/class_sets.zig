//! `[…]` with the flag `v`: ECMA-262 `ClassSetExpression`. Classes in classes are on a
//! list of their own, so that nesting takes no native stack.

const std = @import("std");
const casing = @import("casing.zig");
const classes = @import("classes.zig");
const escapes = @import("escapes.zig");
const properties = @import("properties.zig");
const regexp = @import("../regexp.zig");
const sets = @import("sets.zig");
const syntax = @import("syntax.zig");

const Error = regexp.CompileError;
const Parser = syntax.Parser;

/// Characters, and strings of none or several. With the flag `i` it holds what they
/// are compared as; whether it holds other characters means nothing then.
pub const Set = struct {
    p: *Parser,
    chars: sets.Builder,
    /// In WTF-8.
    strings: std.StringArrayHashMapUnmanaged(void) = .empty,
    /// Whether the characters are canonical ones already.
    is_folded: bool = false,

    pub fn init(p: *Parser) Set {
        return .{ .p = p, .chars = .{ .allocator = p.arena, .stays_empty = p.sets.stay_empty } };
    }

    pub fn addChars(self: *Set, ranges: []const sets.Range) Error!void {
        try self.p.sets.spend(ranges.len);
        try self.chars.addAll(ranges);
    }

    pub fn addString(self: *Set, codes: []const u21) Error!void {
        if (codes.len == 1) return try self.addChars(&.{.{ .lo = codes[0], .hi = codes[0] }});
        try self.p.sets.spend(1 + codes.len / 4);
        if (self.chars.stays_empty) return;
        var text: std.ArrayListUnmanaged(u8) = .empty;
        for (codes) |code| {
            var buf: [4]u8 = undefined;
            const char = if (self.p.modifiers.ignore_case) casing.canonicalize(code, true) else code;
            try text.appendSlice(self.p.arena, buf[0 .. std.unicode.wtf8Encode(char, &buf) catch unreachable]);
        }
        try self.strings.put(self.p.arena, text.items, {});
    }

    /// To be called when all has been added and before it is combined with another.
    pub fn finish(self: *Set) Error!void {
        self.chars.normalize();
        if (!self.p.modifiers.ignore_case or self.is_folded) return;
        try casing.addCanonical(&self.chars, true);
        self.chars.normalize();
        self.is_folded = true;
    }

    fn combine(self: *Set, op: Op, other: *const Set) Error!void {
        if (self.chars.stays_empty) return;
        const others = other.chars.ranges.items;
        try self.p.sets.spend(others.len + other.strings.count());
        if (op == .unite) {
            // They are sorted when the class is closed, and not for each one.
            try self.chars.addAll(others);
            for (other.strings.keys()) |text| try self.strings.put(self.p.arena, text, {});
            return;
        }
        try self.p.sets.spend(self.chars.ranges.items.len + self.strings.count());
        if (op == .intersect) try self.chars.intersect(others) else try self.chars.subtract(others);
        var i = self.strings.count();
        while (i > 0) {
            i -= 1;
            if (other.strings.contains(self.strings.keys()[i]) != (op == .intersect)) self.strings.swapRemoveAt(i);
        }
    }

    pub fn toKind(self: *Set) Error!syntax.Kind {
        const p = self.p;
        const class = try p.sets.finish(p.arena, &self.chars, false);
        const atom: syntax.Atom = if (p.modifiers.ignore_case) .{ .folded_class = class } else .{ .class = class };
        if (self.strings.count() == 0) return .{ .atom = atom };
        try p.string_sets.append(p.arena, self.strings.keys());
        return .{ .strings = .{ .atom = atom, .strings = @intCast(p.string_sets.items.len - 1) } };
    }
};

const Op = enum { unite, intersect, subtract };

/// What stands between two operators, and whether it could hold strings by its form alone.
const Operand = struct { set: Set, may_have_strings: bool = false };

/// A class that is not closed yet.
const Open = struct {
    set: Set,
    negated: bool,
    /// Null until the second operand or a range.
    op: ?Op = null,
    count: usize = 0,
    may_have_strings: bool = false,
    /// Whether an operator has just been read.
    is_waiting: bool = false,

    fn add(self: *Open, operand: *Operand) Error!void {
        try operand.set.finish();
        self.is_waiting = false;
        self.count += 1;
        if (self.count == 1) {
            self.set = operand.set;
            self.may_have_strings = operand.may_have_strings;
            return;
        }
        if (self.op == null) self.op = .unite;
        try self.set.combine(self.op.?, &operand.set);
        self.may_have_strings = switch (self.op.?) {
            .unite => self.may_have_strings or operand.may_have_strings,
            .intersect => self.may_have_strings and operand.may_have_strings,
            .subtract => self.may_have_strings,
        };
    }

    fn setOp(self: *Open, op: Op) Error!void {
        if (self.is_waiting or self.count == 0 or (self.op != null and self.op != op)) return error.InvalidPattern;
        self.op = op;
        self.is_waiting = true;
    }

    fn close(self: *Open) Error!Operand {
        if (self.is_waiting) return error.InvalidPattern;
        try self.set.finish();
        if (self.negated) {
            if (self.may_have_strings) return error.InvalidPattern;
            try self.set.p.sets.spend(self.set.chars.ranges.items.len);
            try self.set.chars.complement();
        }
        return .{ .set = self.set, .may_have_strings = self.may_have_strings };
    }
};

/// What follows a `[`.
pub fn parse(p: *Parser) Error!syntax.Kind {
    var open: std.ArrayListUnmanaged(Open) = .empty;
    try open.append(p.arena, .{ .set = .init(p), .negated = p.takeText("^") });
    while (true) {
        const class = &open.items[open.items.len - 1];
        if (p.takeText("]")) {
            var closed = try class.close();
            _ = open.pop();
            if (open.items.len == 0) return try closed.set.toKind();
            try open.items[open.items.len - 1].add(&closed);
            continue;
        }
        if (p.takeText("&&")) {
            if (p.peek() == '&') return error.InvalidPattern;
            try class.setOp(.intersect);
            continue;
        }
        if (p.takeText("--")) {
            try class.setOp(.subtract);
            continue;
        }
        // Operands stand side by side only in a union.
        if (!class.is_waiting and class.op != null and class.op != .unite) return error.InvalidPattern;
        if (p.takeText("[")) {
            try open.append(p.arena, .{ .set = .init(p), .negated = p.takeText("^") });
            continue;
        }
        var operand: Operand = .{ .set = .init(p) };
        if (try parseEscape(p, &operand)) {
            try class.add(&operand);
            continue;
        }
        const first = try parseCharacter(p);
        var last = first;
        if (p.peek() == '-' and !(p.pos + 1 < p.text.len() and p.text.at(p.pos + 1) == '-')) {
            p.pos += 1;
            last = try parseCharacter(p);
            if (first > last or class.is_waiting) return error.InvalidPattern;
            class.op = .unite;
        }
        try operand.set.addChars(&.{.{ .lo = first, .hi = last }});
        try class.add(&operand);
    }
}

/// `\d`, `\p{…}` and `\q{…}`. False, with nothing taken, for anything else.
fn parseEscape(p: *Parser, operand: *Operand) Error!bool {
    const start = p.pos;
    if (!p.takeText("\\")) return false;
    const c = p.peek();
    switch (c) {
        'd', 'D', 's', 'S', 'w', 'W' => {
            p.pos += 1;
            try classes.addShorthand(&operand.set.chars, @intCast(c), p.modifiers.ignore_case);
            return true;
        },
        'p', 'P' => {
            p.pos += 1;
            operand.may_have_strings = try addProperty(p, &operand.set, try escapes.parseProperty(p), c == 'P');
            return true;
        },
        'q' => {
            p.pos += 1;
            if (!p.takeText("{")) return error.InvalidPattern;
            operand.may_have_strings = try parseStrings(p, &operand.set);
            return true;
        },
        else => {
            p.pos = start;
            return false;
        },
    }
}

/// Add what `\p` or `\P` stands for. Returns whether it is a property of strings.
pub fn addProperty(p: *Parser, set: *Set, property: escapes.Property, negated: bool) Error!bool {
    if (try classes.propertyRanges(p, property, negated and !p.modifiers.ignore_case)) |ranges| {
        try set.addChars(ranges);
        if (negated and p.modifiers.ignore_case) {
            // What is left is compared by canonical characters, so these come first.
            try set.finish();
            try set.chars.complement();
        }
        return false;
    }
    if (negated or property.value != null or !try properties.addStrings(p.arena, set, property.name)) return error.InvalidPattern;
    return true;
}

/// What follows `\q{`. Returns whether one of the strings is not a single character.
fn parseStrings(p: *Parser, set: *Set) Error!bool {
    var may_have_strings = false;
    var codes: std.ArrayListUnmanaged(u21) = .empty;
    while (true) {
        const at_end = p.takeText("}");
        if (at_end or p.takeText("|")) {
            if (codes.items.len != 1) may_have_strings = true;
            try set.addString(codes.items);
            if (at_end) return may_have_strings;
            codes.clearRetainingCapacity();
            continue;
        }
        try codes.append(p.arena, try parseCharacter(p));
    }
}

/// ECMA-262 `ClassSetCharacter`
fn parseCharacter(p: *Parser) Error!u21 {
    const c = try p.take();
    if (c == '\\') {
        switch (p.peek()) {
            '&', '-', '!', '#', '%', ',', ':', ';', '<', '=', '>', '@', '`', '~' => |escaped| {
                p.pos += 1;
                return escaped;
            },
            else => return try escapes.parseCharacter(p, true),
        }
    }
    return switch (c) {
        '(', ')', '[', ']', '{', '}', '/', '-', '|' => error.InvalidPattern,
        '&', '!', '#', '$', '%', '*', '+', ',', '.', ':', ';', '<', '=', '>', '?', '@', '^', '`', '~' => if (p.peek() == c) error.InvalidPattern else c,
        else => c,
    };
}
