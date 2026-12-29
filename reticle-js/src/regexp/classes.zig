//! Classes in patterns: `[…]`, `\d`, `\s`, `\w` and their complements.

const std = @import("std");
const casing = @import("casing.zig");
const class_sets = @import("class_sets.zig");
const escapes = @import("escapes.zig");
const reader = @import("reader.zig");
const regexp = @import("../regexp.zig");
const sets = @import("sets.zig");
const properties = @import("properties.zig");
const syntax = @import("syntax.zig");

const Error = regexp.CompileError;
const Parser = syntax.Parser;

/// The classes of a pattern.
pub const List = struct {
    classes: std.ArrayListUnmanaged(sets.Class) = .empty,
    ranges: std.ArrayListUnmanaged(sets.Range) = .empty,
    scratch: std.ArrayListUnmanaged(sets.Range) = .empty,
    /// Those of the escapes that were used, by `shorthandIndex`.
    shorthands: [12]?u32 = @splat(null),
    /// The ranges of the properties that were used, by what is in the braces.
    properties: std.StringHashMapUnmanaged([]const sets.Range) = .empty,
    /// The classes for those outside of a class.
    property_atoms: std.StringHashMapUnmanaged(syntax.Atom) = .empty,
    /// How many ranges and strings were handled to make them.
    spent: usize = 0,
    stay_empty: bool = false,

    fn begin(self: *List, arena: std.mem.Allocator) sets.Builder {
        self.scratch.clearRetainingCapacity();
        return .{ .allocator = arena, .ranges = self.scratch, .stays_empty = self.stay_empty };
    }

    /// A pattern can ask for far more work than its length says.
    pub fn spend(self: *List, count: usize) Error!void {
        self.spent += count;
        if (self.spent > sets.max_ranges) return error.PatternTooComplex;
    }

    pub fn finish(self: *List, arena: std.mem.Allocator, set: *sets.Builder, negated: bool) Error!u32 {
        set.normalize();
        self.scratch = set.ranges;
        const ranges = set.ranges.items;
        try self.spend(ranges.len);
        var ascii: reader.AsciiSet = .{};
        for (ranges) |r| {
            var c = r.lo;
            while (c < 0x80 and c <= r.hi) : (c += 1) ascii.add(@intCast(c));
        }
        const start: u32 = @intCast(self.ranges.items.len);
        try self.ranges.appendSlice(arena, ranges);
        try self.classes.append(arena, .{ .ascii = ascii, .start = start, .len = @intCast(ranges.len), .negated = negated });
        return @intCast(self.classes.items.len - 1);
    }
};

/// The class of `\d`, `\w` and so on. The same without regard to case.
pub fn shorthand(p: *Parser, letter: u8) Error!u32 {
    const folded = p.unicode and p.modifiers.ignore_case;
    const at = 2 * @as(usize, std.mem.indexOfScalar(u8, "dDsSwW", letter).?) + @intFromBool(folded);
    if (p.sets.shorthands[at] == null) {
        var set = p.sets.begin(p.arena);
        try addShorthand(&set, letter, folded);
        p.sets.shorthands[at] = try p.sets.finish(p.arena, &set, false);
    }
    return p.sets.shorthands[at].?;
}

pub fn addShorthand(set: *sets.Builder, letter: u8, folded: bool) Error!void {
    const ranges: []const sets.Range = switch (letter) {
        'd', 'D' => &sets.digits,
        's', 'S' => &sets.space,
        else => if (folded) &sets.folded_word else &sets.word,
    };
    if (std.ascii.isLower(letter)) try set.addAll(ranges) else try set.addOthers(ranges);
}

/// The sorted ranges of `\p` or `\P`, or null when there is no such property of characters.
pub fn propertyRanges(p: *Parser, property: escapes.Property, negated: bool) Error!?[]const sets.Range {
    const key = try std.fmt.allocPrint(p.arena, "{s}{s}={s}", .{ if (negated) "^" else "", property.name, property.value orelse "=" });
    const entry = try p.sets.properties.getOrPut(p.arena, key);
    if (entry.found_existing) return entry.value_ptr.*;
    _ = p.sets.properties.remove(key);
    var set: sets.Builder = .{ .allocator = p.arena, .stays_empty = p.sets.stay_empty };
    if (!try properties.addCharacters(&set, property.name, property.value)) return null;
    if (negated) try set.complement();
    try p.sets.spend(set.ranges.items.len);
    try p.sets.properties.put(p.arena, key, set.ranges.items);
    return set.ranges.items;
}

/// What follows `\p` or `\P` outside of a class.
pub fn parseProperty(p: *Parser, negated: bool) Error!syntax.Kind {
    const property = try escapes.parseProperty(p);
    const key = try std.fmt.allocPrint(p.arena, "{c}{c}{s}={s}", .{
        @as(u8, if (negated) 'P' else 'p'),
        @as(u8, if (p.modifiers.ignore_case) 'i' else ' '),
        property.name,
        property.value orelse "=",
    });
    if (p.sets.property_atoms.get(key)) |atom| return .{ .atom = atom };
    const kind: syntax.Kind = if (p.has_sets) kind: {
        var set: class_sets.Set = .init(p);
        _ = try class_sets.addProperty(p, &set, property, negated);
        try set.finish();
        break :kind try set.toKind();
    } else kind: {
        var set = p.sets.begin(p.arena);
        try set.addAll(try propertyRanges(p, property, negated) orelse return error.InvalidPattern);
        break :kind .{ .atom = try finishAtom(p, &set, false) };
    };
    if (kind == .atom) try p.sets.property_atoms.put(p.arena, key, kind.atom);
    return kind;
}

/// What follows a `[`.
pub fn parse(p: *Parser) Error!syntax.Atom {
    var set = p.sets.begin(p.arena);
    const negated = p.takeText("^");
    while (!p.takeText("]")) {
        const first = try parseMember(p, &set);
        if (!p.takeText("-")) {
            if (first) |c| try set.add(c, c);
            continue;
        }
        if (p.peek() == ']') {
            if (first) |c| try set.add(c, c);
            try set.add('-', '-');
            continue;
        }
        const last = try parseMember(p, &set);
        if (first != null and last != null) {
            if (first.? > last.?) return error.InvalidPattern;
            try set.add(first.?, last.?);
            continue;
        }
        // An escape such as `\d` is no end of a range.
        if (p.unicode) return error.InvalidPattern;
        if (first orelse last) |c| try set.add(c, c);
        try set.add('-', '-');
    }
    return try finishAtom(p, &set, negated);
}

fn finishAtom(p: *Parser, set: *sets.Builder, negated: bool) Error!syntax.Atom {
    if (!p.modifiers.ignore_case) return .{ .class = try p.sets.finish(p.arena, set, negated) };
    set.normalize();
    try casing.addCanonical(set, p.unicode);
    return .{ .folded_class = try p.sets.finish(p.arena, set, negated) };
}

/// A character, or null when it was an escape such as `\d`, which is now in `set`.
fn parseMember(p: *Parser, set: *sets.Builder) Error!?u21 {
    const c = try p.take();
    if (c != '\\') return c;
    switch (p.peek()) {
        inline 'd', 'D', 's', 'S', 'w', 'W' => |letter| {
            p.pos += 1;
            try addShorthand(set, letter, p.unicode and p.modifiers.ignore_case);
            return null;
        },
        'p', 'P' => |letter| if (p.unicode) {
            p.pos += 1;
            const ranges = try propertyRanges(p, try escapes.parseProperty(p), letter == 'P') orelse return error.InvalidPattern;
            try p.sets.spend(ranges.len);
            try set.addAll(ranges);
            return null;
        },
        else => {},
    }
    return try escapes.parseCharacter(p, true);
}
