//! Patterns: ECMA-262 `Pattern`, with Annex B when the flag `u` is not set.
//! Open groups are on a list of their own, so that nesting takes no native stack.

const std = @import("std");
const casing = @import("casing.zig");
const class_sets = @import("class_sets.zig");
const classes = @import("classes.zig");
const escapes = @import("escapes.zig");
const regexp = @import("../regexp.zig");
const sets = @import("sets.zig");
const string = @import("../value/string.zig");

const Error = regexp.CompileError;

pub const none = std.math.maxInt(u32);
/// Stands for no limit; a pattern that asks for more repetitions gets this many.
pub const unlimited = std.math.maxInt(u32);

pub const Node = struct {
    /// The next term of an alternative, or the next alternative.
    next: u32 = none,
    /// Whether it can match nothing. True when that is not known.
    can_be_empty: bool,
    kind: Kind,
};

pub const Kind = union(enum) {
    atom: Atom,
    /// The longest of the strings in `Pattern.string_sets`, or the atom.
    strings: struct { atom: Atom, strings: u32 },
    line_start: struct { multiline: bool },
    line_end: struct { multiline: bool },
    word_boundary: struct { negated: bool, folded: bool },
    backref: struct { group: u32, ignore_case: bool },
    /// To whichever group of this name has matched.
    named_backref: struct { name: u32, ignore_case: bool },
    /// Holds its first alternative. `capture` is 0 when it is not remembered.
    group: struct { first: u32, capture: u32 },
    look: struct { first: u32, behind: bool, negated: bool },
    /// Holds its first term.
    alternative: struct { first: u32 },
    /// Remembers the groups from `groups_from` up to `groups_to`.
    repeat: struct { term: u32, min: u32, max: u32, lazy: bool, groups_from: u32, groups_to: u32 },
};

/// What matches one character.
pub const Atom = union(enum) {
    char: u21,
    /// Compared by canonical characters; this is one.
    folded_char: u21,
    class: u32,
    folded_class: u32,
    /// `.`, and with the flag `s`.
    not_line_end,
    any,
};

pub const Name = struct {
    text: []const u8,
    /// The groups of that name in `Pattern.name_groups`.
    start: u32,
    len: u32,
};

pub const Pattern = struct {
    nodes: []const Node,
    root: u32,
    classes: []const sets.Class,
    ranges: []const sets.Range,
    /// Counts the whole match as group 0.
    group_count: u32,
    /// Strings that a class has besides its characters.
    string_sets: []const []const []const u8,
    /// What the classes cost to make.
    class_work: usize,
    names: []const Name,
    name_groups: []const u32,
};

fn unitsOf(arena: std.mem.Allocator, text: []const u8) Error!string.Units {
    if (string.asciiLen(text) == text.len) return .{ .ascii = text };
    const units = try arena.alloc(u16, text.len);
    const len = std.unicode.wtf8ToWtf16Le(units, text) catch return error.InvalidPattern;
    return .{ .wide = units[0..len] };
}

/// A group that is not closed yet.
const Open = struct {
    node: u32,
    alternative: u32 = none,
    last_term: u32 = none,
    alternative_is_empty: bool = true,
    can_be_empty: bool = false,
    groups_before: u32,
    outer: Modifiers,
    /// Where the names of this alternative begin in `active`, and those of the
    /// earlier ones in `inactive`.
    active_from: usize,
    inactive_from: usize,
};

const Modifiers = struct { ignore_case: bool, multiline: bool, dot_all: bool };

const NamedGroup = struct { name: u32, group: u32 };

pub const Parser = struct {
    /// For everything, also the result.
    arena: std.mem.Allocator,
    text: string.Units,
    pos: usize = 0,
    /// Whether the flag `u` or `v` is set, and whether that is `v`.
    unicode: bool,
    has_sets: bool,
    modifiers: Modifiers,
    nodes: std.ArrayListUnmanaged(Node) = .empty,
    open: std.ArrayListUnmanaged(Open) = .empty,
    sets: classes.List = .{},
    string_sets: std.ArrayListUnmanaged([]const []const u8) = .empty,
    group_count: u32 = 1,
    /// How many groups the whole pattern has, and whether one of them has a name.
    total_groups: u32 = 1,
    has_names: bool = false,

    names: std.StringArrayHashMapUnmanaged(void) = .empty,
    named: std.ArrayListUnmanaged(NamedGroup) = .empty,
    /// Names that can have matched together with what comes next, and by name
    /// whether they are among those.
    active: std.ArrayListUnmanaged(u32) = .empty,
    is_active: std.ArrayListUnmanaged(bool) = .empty,
    /// Names in other alternatives of the open groups.
    inactive: std.ArrayListUnmanaged(u32) = .empty,
    /// Back references by a name; their nodes hold the place in this list until the end.
    references: std.ArrayListUnmanaged([]const u8) = .empty,

    /// `text` is WTF-8. Only its syntax matters when the classes are to stay empty.
    pub fn parse(arena: std.mem.Allocator, text: []const u8, flags: regexp.Flags, with_empty_classes: bool) Error!Pattern {
        var self: Parser = .{
            .arena = arena,
            .text = try unitsOf(arena, text),
            .unicode = flags.readsPairs(),
            .has_sets = flags.unicode_sets,
            .sets = .{ .stay_empty = with_empty_classes },
            .modifiers = .{ .ignore_case = flags.ignore_case, .multiline = flags.multiline, .dot_all = flags.dot_all },
        };
        self.countGroups();
        const root = try self.newNode(.{ .can_be_empty = false, .kind = .{ .group = .{ .first = none, .capture = 0 } } });
        try self.openGroup(root, self.modifiers);
        while (!self.atEnd()) try self.parseTerm();
        if (self.open.items.len != 1) return error.InvalidPattern;
        try self.closeAlternative();
        return try self.finish(root);
    }

    fn finish(self: *Parser, root: u32) Error!Pattern {
        const names = try self.arena.alloc(Name, self.names.count());
        for (names, self.names.keys()) |*name, text| name.* = .{ .text = text, .start = 0, .len = 0 };
        for (self.named.items) |g| names[g.name].len += 1;
        var start: u32 = 0;
        for (names) |*name| {
            name.start = start;
            start += name.len;
            name.len = 0;
        }
        const name_groups = try self.arena.alloc(u32, self.named.items.len);
        for (self.named.items) |g| {
            const name = &names[g.name];
            name_groups[name.start + name.len] = g.group;
            name.len += 1;
        }
        if (self.references.items.len > 0) for (self.nodes.items) |*node| {
            if (node.kind != .named_backref) continue;
            const text = self.references.items[node.kind.named_backref.name];
            node.kind.named_backref.name = @intCast(self.names.getIndex(text) orelse return error.InvalidPattern);
        };
        return .{
            .nodes = self.nodes.items,
            .root = root,
            .classes = self.sets.classes.items,
            .ranges = self.sets.ranges.items,
            .group_count = self.group_count,
            .string_sets = self.string_sets.items,
            .class_work = self.sets.spent,
            .names = names,
            .name_groups = name_groups,
        };
    }

    /// Look ahead for the groups, as what `\1` and `\k` are depends on them.
    fn countGroups(self: *Parser) void {
        switch (self.text) {
            inline else => |units| self.countGroupsIn(units),
        }
    }

    fn countGroupsIn(self: *Parser, units: anytype) void {
        var in_class = false;
        var i: usize = 0;
        while (i < units.len) : (i += 1) switch (units[i]) {
            '\\' => i += 1,
            '[' => in_class = true,
            ']' => in_class = false,
            '(' => if (!in_class) {
                const rest = units[i + 1 ..];
                const is_named = rest.len > 2 and rest[0] == '?' and rest[1] == '<' and rest[2] != '=' and rest[2] != '!';
                if (is_named) self.has_names = true;
                if (is_named or rest.len == 0 or rest[0] != '?') self.total_groups += 1;
            },
            else => {},
        };
    }

    // Reading the text. All syntax characters are ASCII.

    pub fn atEnd(self: *const Parser) bool {
        return self.pos >= self.text.len();
    }

    /// The next character, or 0 at the end, when that does no harm.
    pub fn peek(self: *const Parser) u21 {
        return if (self.atEnd()) 0 else self.text.at(self.pos);
    }

    pub fn take(self: *Parser) Error!u21 {
        if (self.atEnd()) return error.InvalidPattern;
        const code = if (self.unicode) self.text.codePointAt(self.pos) else self.text.at(self.pos);
        self.pos += if (code > 0xFFFF) 2 else 1;
        return code;
    }

    pub fn takeText(self: *Parser, comptime wanted: []const u8) bool {
        if (self.text.len() - self.pos < wanted.len or !self.text.matchesAt(self.pos, .{ .ascii = wanted })) return false;
        self.pos += wanted.len;
        return true;
    }

    // Building the tree.

    fn newNode(self: *Parser, node: Node) Error!u32 {
        const i: u32 = @intCast(self.nodes.items.len);
        try self.nodes.append(self.arena, node);
        return i;
    }

    fn openGroup(self: *Parser, node: u32, outer: Modifiers) Error!void {
        try self.open.append(self.arena, .{
            .node = node,
            .groups_before = self.group_count,
            .outer = outer,
            .active_from = self.active.items.len,
            .inactive_from = self.inactive.items.len,
        });
        try self.openAlternative();
    }

    fn openAlternative(self: *Parser) Error!void {
        const alternative = try self.newNode(.{ .can_be_empty = true, .kind = .{ .alternative = .{ .first = none } } });
        const group = &self.open.items[self.open.items.len - 1];
        if (group.alternative != none) {
            self.nodes.items[group.alternative].next = alternative;
        } else switch (self.nodes.items[group.node].kind) {
            inline .group, .look => |*g| g.first = alternative,
            else => unreachable,
        }
        group.alternative = alternative;
        group.last_term = none;
        group.alternative_is_empty = true;
    }

    fn closeAlternative(self: *Parser) Error!void {
        const group = &self.open.items[self.open.items.len - 1];
        if (group.alternative_is_empty) group.can_be_empty = true;
        for (self.active.items[group.active_from..]) |name| {
            self.is_active.items[name] = false;
            try self.inactive.append(self.arena, name);
        }
        self.active.items.len = group.active_from;
    }

    fn closeGroup(self: *Parser) Error!void {
        if (self.open.items.len == 1) return error.InvalidPattern;
        try self.closeAlternative();
        const group = self.open.pop().?;
        for (self.inactive.items[group.inactive_from..]) |name| {
            // Alternatives can share a name.
            if (self.is_active.items[name]) continue;
            self.is_active.items[name] = true;
            try self.active.append(self.arena, name);
        }
        self.inactive.items.len = group.inactive_from;
        self.modifiers = group.outer;
        const node = &self.nodes.items[group.node];
        const can_repeat = switch (node.kind) {
            .group => can: {
                node.can_be_empty = group.can_be_empty;
                break :can true;
            },
            .look => |look| !self.unicode and !look.behind,
            else => unreachable,
        };
        try self.addTerm(group.node, can_repeat, group.groups_before);
    }

    /// Append a term with the quantifier that follows, if there is one.
    fn addTerm(self: *Parser, term: u32, can_repeat: bool, groups_before: u32) Error!void {
        var node = term;
        if (try self.parseQuantifier()) |q| {
            if (!can_repeat) return error.InvalidPattern;
            node = try self.newNode(.{
                .can_be_empty = q.min == 0 or self.nodes.items[term].can_be_empty,
                .kind = .{ .repeat = .{
                    .term = term,
                    .min = q.min,
                    .max = q.max,
                    .lazy = q.lazy,
                    .groups_from = groups_before,
                    .groups_to = self.group_count,
                } },
            });
        }
        const group = &self.open.items[self.open.items.len - 1];
        if (group.last_term == none) {
            self.nodes.items[group.alternative].kind.alternative.first = node;
        } else {
            self.nodes.items[group.last_term].next = node;
        }
        group.last_term = node;
        if (!self.nodes.items[node].can_be_empty) group.alternative_is_empty = false;
    }

    fn addKind(self: *Parser, kind: Kind, can_repeat: bool) Error!void {
        const can_be_empty = switch (kind) {
            .atom => false,
            .strings => |s| for (self.string_sets.items[s.strings]) |text| {
                if (text.len == 0) break true;
            } else false,
            else => true,
        };
        const node = try self.newNode(.{ .can_be_empty = can_be_empty, .kind = kind });
        try self.addTerm(node, can_repeat, self.group_count);
    }

    fn addChar(self: *Parser, code: u21) Error!void {
        const folded = casing.canonicalize(code, self.unicode);
        try self.addKind(.{ .atom = if (self.modifiers.ignore_case) .{ .folded_char = folded } else .{ .char = code } }, true);
    }

    // The grammar.

    fn parseTerm(self: *Parser) Error!void {
        const start = self.pos;
        const c = try self.take();
        switch (c) {
            '|' => {
                try self.closeAlternative();
                try self.openAlternative();
            },
            '^' => try self.addKind(.{ .line_start = .{ .multiline = self.modifiers.multiline } }, false),
            '$' => try self.addKind(.{ .line_end = .{ .multiline = self.modifiers.multiline } }, false),
            '(' => try self.parseGroup(),
            ')' => try self.closeGroup(),
            '.' => try self.addKind(.{ .atom = if (self.modifiers.dot_all) .any else .not_line_end }, true),
            '[' => try self.addKind(if (self.has_sets) try class_sets.parse(self) else .{ .atom = try classes.parse(self) }, true),
            '\\' => try self.parseEscape(),
            '*', '+', '?' => return error.InvalidPattern,
            '{' => {
                if (self.unicode) return error.InvalidPattern;
                self.pos = start;
                if (try self.parseQuantifier() != null) return error.InvalidPattern;
                self.pos = start + 1;
                try self.addChar(c);
            },
            '}', ']' => {
                if (self.unicode) return error.InvalidPattern;
                try self.addChar(c);
            },
            else => try self.addChar(c),
        }
    }

    const Quantifier = struct { min: u32, max: u32, lazy: bool };

    /// Null, with nothing taken, when no quantifier follows.
    fn parseQuantifier(self: *Parser) Error!?Quantifier {
        var q: Quantifier = switch (self.peek()) {
            '*' => .{ .min = 0, .max = unlimited, .lazy = false },
            '+' => .{ .min = 1, .max = unlimited, .lazy = false },
            '?' => .{ .min = 0, .max = 1, .lazy = false },
            '{' => {
                const start = self.pos;
                var braced = try self.parseBraces() orelse {
                    // Without `u` this is text.
                    if (self.unicode) return error.InvalidPattern;
                    self.pos = start;
                    return null;
                };
                braced.lazy = self.takeText("?");
                return braced;
            },
            else => return null,
        };
        self.pos += 1;
        q.lazy = self.takeText("?");
        return q;
    }

    fn parseBraces(self: *Parser) Error!?Quantifier {
        self.pos += 1;
        const min = self.parseCount() orelse return null;
        var max = min;
        if (self.takeText(",")) max = self.parseCount() orelse std.math.maxInt(u64);
        if (!self.takeText("}")) return null;
        if (min > max) return error.InvalidPattern;
        return .{ .min = std.math.lossyCast(u32, min), .max = std.math.lossyCast(u32, max), .lazy = false };
    }

    fn parseCount(self: *Parser) ?u64 {
        var count: ?u64 = null;
        while (self.peek() >= '0' and self.peek() <= '9') : (self.pos += 1) {
            count = (count orelse 0) *| 10 +| (self.peek() - '0');
        }
        return count;
    }

    fn parseGroup(self: *Parser) Error!void {
        const outer = self.modifiers;
        if (!self.takeText("?")) return try self.openCapture(outer);
        if (self.takeText(":")) {
            return try self.openPlain(outer);
        }
        inline for (.{
            .{ "=", false, false },
            .{ "!", false, true },
            .{ "<=", true, false },
            .{ "<!", true, true },
        }) |form| if (self.takeText(form[0])) {
            const look = try self.newNode(.{ .can_be_empty = true, .kind = .{ .look = .{ .first = none, .behind = form[1], .negated = form[2] } } });
            return try self.openGroup(look, outer);
        };
        if (self.takeText("<")) {
            const name = try escapes.parseGroupName(self);
            const entry = try self.names.getOrPut(self.arena, name);
            const id: u32 = @intCast(entry.index);
            if (!entry.found_existing) {
                try self.is_active.append(self.arena, false);
            } else if (self.is_active.items[id]) return error.InvalidPattern;
            self.is_active.items[id] = true;
            try self.active.append(self.arena, id);
            try self.named.append(self.arena, .{ .name = id, .group = self.group_count });
            return try self.openCapture(outer);
        }
        self.modifiers = try self.parseModifiers();
        try self.openPlain(outer);
    }

    fn openCapture(self: *Parser, outer: Modifiers) Error!void {
        const group = try self.newNode(.{ .can_be_empty = false, .kind = .{ .group = .{ .first = none, .capture = self.group_count } } });
        try self.openGroup(group, outer);
        self.group_count += 1;
    }

    fn openPlain(self: *Parser, outer: Modifiers) Error!void {
        const group = try self.newNode(.{ .can_be_empty = false, .kind = .{ .group = .{ .first = none, .capture = 0 } } });
        try self.openGroup(group, outer);
    }

    /// `ims-ims:`
    fn parseModifiers(self: *Parser) Error!Modifiers {
        var result = self.modifiers;
        var seen: Modifiers = .{ .ignore_case = false, .multiline = false, .dot_all = false };
        var adds = true;
        var count: usize = 0;
        while (true) {
            const field = switch (try self.take()) {
                inline 'i', 'm', 's' => |c| .{
                    switch (c) {
                        'i' => &seen.ignore_case,
                        'm' => &seen.multiline,
                        else => &seen.dot_all,
                    },
                    switch (c) {
                        'i' => &result.ignore_case,
                        'm' => &result.multiline,
                        else => &result.dot_all,
                    },
                },
                '-' => {
                    if (!adds) return error.InvalidPattern;
                    adds = false;
                    continue;
                },
                ':' => return if (count > 0) result else error.InvalidPattern,
                else => return error.InvalidPattern,
            };
            if (field[0].*) return error.InvalidPattern;
            field[0].* = true;
            field[1].* = adds;
            count += 1;
        }
    }

    fn parseEscape(self: *Parser) Error!void {
        const c = self.peek();
        switch (c) {
            'b', 'B' => {
                self.pos += 1;
                const folded = self.unicode and self.modifiers.ignore_case;
                return try self.addKind(.{ .word_boundary = .{ .negated = c == 'B', .folded = folded } }, false);
            },
            'd', 'D', 's', 'S', 'w', 'W' => {
                self.pos += 1;
                return try self.addKind(.{ .atom = .{ .class = try classes.shorthand(self, @intCast(c)) } }, true);
            },
            'p', 'P' => if (self.unicode) {
                self.pos += 1;
                return try self.addKind(try classes.parseProperty(self, c == 'P'), true);
            },
            'k' => if (self.unicode or self.has_names) {
                self.pos += 1;
                if (!self.takeText("<")) return error.InvalidPattern;
                const name = try escapes.parseGroupName(self);
                try self.references.append(self.arena, name);
                return try self.addKind(.{ .named_backref = .{
                    .name = @intCast(self.references.items.len - 1),
                    .ignore_case = self.modifiers.ignore_case,
                } }, true);
            },
            '1'...'9' => {
                const start = self.pos;
                const group = self.parseCount().?;
                if (group < self.total_groups) return try self.addKind(.{ .backref = .{
                    .group = @intCast(group),
                    .ignore_case = self.modifiers.ignore_case,
                } }, true);
                if (self.unicode) return error.InvalidPattern;
                self.pos = start;
            },
            else => {},
        }
        try self.addChar(try escapes.parseCharacter(self, false));
    }
};
