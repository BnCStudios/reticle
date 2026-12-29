//! From the tree of a pattern to instructions. The work still to do is on a
//! list, so that nesting takes no native stack.

const std = @import("std");
const casing = @import("casing.zig");
const reader = @import("reader.zig");
const regexp = @import("../regexp.zig");
const sets = @import("sets.zig");
const syntax = @import("syntax.zig");

const Allocator = std.mem.Allocator;
const Atom = syntax.Atom;
const none = syntax.none;

pub const Op = union(enum) {
    match,
    atom: Atom,
    /// Reads the character before the position.
    atom_back: Atom,
    /// The longest of some strings: a place in `Compiled.string_sets`.
    strings: u32,
    /// An atom that is repeated: a place in `Compiled.runs`.
    run: u32,
    line_start: struct { multiline: bool },
    line_end: struct { multiline: bool },
    word_boundary: struct { negated: bool, folded: bool },
    /// Remember the position in a register.
    save: u32,
    jump: u32,
    /// Go on after this, and later at the target if that fails.
    split: u32,
    /// Go on at the target, and later after this if that fails.
    split_lazy: u32,
    /// Begin, continue or leave a loop: places in `Compiled.loops`.
    loop_init: u32,
    loop: u32,
    loop_body: u32,
    loop_next: u32,
    /// The groups from `start` of `Compiled.groups`, of which one can have matched.
    backref: struct { start: u32, len: u32, ignore_case: bool, back: bool },
    /// What a look around ends with needs two registers from this one on.
    look: u32,
    look_end: u32,
    /// `target` is where to go on when nothing matches inside.
    look_not: struct { reg: u32, target: u32 },
    look_not_end: u32,
};

pub const Run = struct { atom: Atom, min: u32, max: u32, lazy: bool, back: bool };

/// Strings, and the characters of `atom`, any of which can match.
pub const StringSet = struct {
    atom: Atom,
    has_empty: bool,
    back: bool,
    /// The first characters: a part of `Compiled.tries`.
    first: u32,
    len: u32,
};

/// A character of a string, and those that can follow it, sorted.
pub const TrieNode = struct { char: u21, ends: bool, first: u32 = 0, len: u32 = 0 };

pub const Loop = struct {
    min: u32,
    max: u32,
    lazy: bool,
    /// Where to go on after the loop, and where it starts over.
    exit: u32 = none,
    head: u32 = none,
    /// Counts the repetitions; not needed for `*`.
    counter: u32,
    /// Where the repetition started; not needed when it cannot be empty.
    mark: u32,
    groups_from: u32,
    groups_to: u32,
};

pub const Compiled = struct {
    ops: []const Op = &.{},
    runs: []const Run = &.{},
    loops: []const Loop = &.{},
    classes: []const sets.Class = &.{},
    ranges: []const sets.Range = &.{},
    string_sets: []const StringSet = &.{},
    tries: []const TrieNode = &.{},
    /// Numbers of groups: what names and back references are for.
    groups: []const u32 = &.{},
    names: []const syntax.Name = &.{},
    name_text: []const u8 = &.{},
    flags: regexp.Flags,
    /// Counts the whole match as group 0.
    capture_count: u32 = 1,
    register_count: u32 = 2,
    /// What the classes took to make, in ranges.
    class_work: usize = 0,
    /// ASCII characters that a match can start with; null when it can start with anything.
    first: ?reader.AsciiSet = null,

    pub fn deinit(self: *Compiled, allocator: Allocator) void {
        inline for (comptime std.meta.fieldNames(Compiled)) |name| {
            const field = @field(self, name);
            if (@typeInfo(@TypeOf(field)) == .pointer) allocator.free(field);
        }
        self.* = undefined;
    }

    /// Which of `len` nodes from `first` on is for the character `c`.
    pub fn findNext(self: *const Compiled, first: u32, len: u32, atom: Atom, c: u21) ?*const TrieNode {
        const wanted = if (atom == .folded_class) casing.canonicalize(c, true) else c;
        const nodes = self.tries[first..][0..len];
        const i = std.sort.partitionPoint(TrieNode, nodes, wanted, struct {
            fn before(char: u21, node: TrieNode) bool {
                return node.char < char;
            }
        }.before);
        return if (i < nodes.len and nodes[i].char == wanted) &nodes[i] else null;
    }

    pub fn groupsOf(self: *const Compiled, name: syntax.Name) []const u32 {
        return self.groups[name.start..][0..name.len];
    }

    /// What it took to make, for its price.
    pub fn cost(self: *const Compiled) usize {
        return self.ops.len + self.class_work + self.tries.len + self.groups.len;
    }
};

const Task = union(enum) {
    node: struct { node: u32, back: bool },
    /// This alternative and those after it. `jumps` is a list, through the
    /// targets, of the jumps to the end.
    alternatives: struct { node: u32, back: bool, jumps: u32 },
    next_alternative: struct { split: u32, node: u32, back: bool, jumps: u32 },
    emit: Op,
    /// Lead a jump or a split to what comes next.
    patch: u32,
    patch_all: u32,
    end_loop: u32,
};

const Compiler = struct {
    arena: Allocator,
    pattern: syntax.Pattern,
    ops: std.ArrayListUnmanaged(Op) = .empty,
    runs: std.ArrayListUnmanaged(Run) = .empty,
    loops: std.ArrayListUnmanaged(Loop) = .empty,
    groups: std.ArrayListUnmanaged(u32) = .empty,
    string_sets: std.ArrayListUnmanaged(StringSet) = .empty,
    tries: std.ArrayListUnmanaged(TrieNode) = .empty,
    tasks: std.ArrayListUnmanaged(Task) = .empty,
    register_count: u32,

    fn here(self: *const Compiler) u32 {
        return @intCast(self.ops.items.len);
    }

    fn emit(self: *Compiler, op: Op) Allocator.Error!void {
        try self.ops.append(self.arena, op);
    }

    fn push(self: *Compiler, task: Task) Allocator.Error!void {
        try self.tasks.append(self.arena, task);
    }

    fn newRegister(self: *Compiler) u32 {
        self.register_count += 1;
        return self.register_count - 1;
    }

    fn target(self: *Compiler, pc: u32) *u32 {
        return switch (self.ops.items[pc]) {
            .jump, .split, .split_lazy => |*to| to,
            .look_not => |*look| &look.target,
            else => unreachable,
        };
    }

    fn run(self: *Compiler) Allocator.Error!void {
        while (self.tasks.pop()) |task| switch (task) {
            .node => |t| try self.compileNode(t.node, t.back),
            .alternatives => |t| {
                const next = self.pattern.nodes[t.node].next;
                if (next == none) {
                    try self.push(.{ .patch_all = t.jumps });
                } else {
                    try self.push(.{ .next_alternative = .{ .split = self.here(), .node = next, .back = t.back, .jumps = t.jumps } });
                    try self.emit(.{ .split = none });
                }
                try self.pushTerms(t.node, t.back);
            },
            .next_alternative => |t| {
                try self.push(.{ .alternatives = .{ .node = t.node, .back = t.back, .jumps = self.here() } });
                try self.emit(.{ .jump = t.jumps });
                self.target(t.split).* = self.here();
            },
            .emit => |op| try self.emit(op),
            .patch => |pc| self.target(pc).* = self.here(),
            .patch_all => |first| {
                var pc = first;
                while (pc != none) {
                    const to = self.target(pc);
                    pc = to.*;
                    to.* = self.here();
                }
            },
            .end_loop => |i| {
                try self.emit(.{ .loop_next = i });
                self.loops.items[i].exit = self.here();
            },
        };
    }

    /// Terms are matched from the last to the first when going back.
    fn pushTerms(self: *Compiler, alternative: u32, back: bool) Allocator.Error!void {
        const start = self.tasks.items.len;
        var node = self.pattern.nodes[alternative].kind.alternative.first;
        while (node != none) : (node = self.pattern.nodes[node].next) {
            try self.push(.{ .node = .{ .node = node, .back = back } });
        }
        if (!back) std.mem.reverse(Task, self.tasks.items[start..]);
    }

    fn compileNode(self: *Compiler, node: u32, back: bool) Allocator.Error!void {
        switch (self.pattern.nodes[node].kind) {
            .atom => |atom| try self.emit(if (back) .{ .atom_back = atom } else .{ .atom = atom }),
            .strings => |s| {
                try self.addStrings(s.atom, self.pattern.string_sets[s.strings], back);
                try self.emit(.{ .strings = @intCast(self.string_sets.items.len - 1) });
            },
            .line_start => |x| try self.emit(.{ .line_start = .{ .multiline = x.multiline } }),
            .line_end => |x| try self.emit(.{ .line_end = .{ .multiline = x.multiline } }),
            .word_boundary => |x| try self.emit(.{ .word_boundary = .{ .negated = x.negated, .folded = x.folded } }),
            .backref => |ref| {
                const start: u32 = @intCast(self.groups.items.len);
                try self.groups.append(self.arena, ref.group);
                try self.emit(.{ .backref = .{ .start = start, .len = 1, .ignore_case = ref.ignore_case, .back = back } });
            },
            .named_backref => |ref| {
                const name = self.pattern.names[ref.name];
                try self.emit(.{ .backref = .{ .start = name.start, .len = name.len, .ignore_case = ref.ignore_case, .back = back } });
            },
            .group => |group| {
                if (group.capture != 0) {
                    const reg = 2 * group.capture;
                    try self.emit(.{ .save = if (back) reg + 1 else reg });
                    try self.push(.{ .emit = .{ .save = if (back) reg else reg + 1 } });
                }
                try self.push(.{ .alternatives = .{ .node = group.first, .back = back, .jumps = none } });
            },
            .look => |look| {
                const reg = self.newRegister();
                _ = self.newRegister();
                if (look.negated) {
                    try self.push(.{ .patch = self.here() });
                    try self.push(.{ .emit = .{ .look_not_end = reg } });
                    try self.emit(.{ .look_not = .{ .reg = reg, .target = none } });
                } else {
                    try self.push(.{ .emit = .{ .look_end = reg } });
                    try self.emit(.{ .look = reg });
                }
                try self.push(.{ .alternatives = .{ .node = look.first, .back = look.behind, .jumps = none } });
            },
            .repeat => |repeat| try self.compileRepeat(repeat, back),
            .alternative => unreachable,
        }
    }

    fn addStrings(self: *Compiler, atom: Atom, strings: []const []const u8, back: bool) Allocator.Error!void {
        var set: StringSet = .{ .atom = atom, .has_empty = false, .back = back, .first = 0, .len = 0 };
        var sorted: std.ArrayListUnmanaged([]const u21) = .empty;
        for (strings) |text| {
            if (text.len == 0) {
                set.has_empty = true;
                continue;
            }
            var codes: std.ArrayListUnmanaged(u21) = .empty;
            var i: usize = 0;
            while (i < text.len) {
                const len = std.unicode.utf8ByteSequenceLength(text[i]) catch unreachable;
                try codes.append(self.arena, std.unicode.wtf8Decode(text[i..][0..len]) catch unreachable);
                i += len;
            }
            if (back) std.mem.reverse(u21, codes.items);
            try sorted.append(self.arena, codes.items);
        }
        std.mem.sortUnstable([]const u21, sorted.items, {}, struct {
            fn lessThan(_: void, a: []const u21, b: []const u21) bool {
                return std.mem.order(u21, a, b) == .lt;
            }
        }.lessThan);
        // Nodes whose followers are still to be added: those that `from` up to `to` have after `depth` characters.
        const Pending = struct { node: ?usize, from: usize, to: usize, depth: usize };
        var pending: std.ArrayListUnmanaged(Pending) = .empty;
        try pending.append(self.arena, .{ .node = null, .from = 0, .to = sorted.items.len, .depth = 0 });
        while (pending.pop()) |p| {
            const first: u32 = @intCast(self.tries.items.len);
            var i = p.from;
            while (i < p.to) {
                const char = sorted.items[i][p.depth];
                const start = i;
                while (i < p.to and sorted.items[i][p.depth] == char) i += 1;
                // The shortest comes first.
                const ends = sorted.items[start].len == p.depth + 1;
                const node = self.tries.items.len;
                try self.tries.append(self.arena, .{ .char = char, .ends = ends });
                const rest = start + @intFromBool(ends);
                if (rest < i) try pending.append(self.arena, .{ .node = node, .from = rest, .to = i, .depth = p.depth + 1 });
            }
            const len = @as(u32, @intCast(self.tries.items.len)) - first;
            if (p.node) |node| {
                self.tries.items[node].first = first;
                self.tries.items[node].len = len;
            } else {
                set.first = first;
                set.len = len;
            }
        }
        try self.string_sets.append(self.arena, set);
    }

    fn compileRepeat(self: *Compiler, repeat: @FieldType(syntax.Kind, "repeat"), back: bool) Allocator.Error!void {
        if (repeat.max == 0) return;
        const term = self.pattern.nodes[repeat.term];
        const body: Task = .{ .node = .{ .node = repeat.term, .back = back } };
        if (term.kind == .atom) {
            const i: u32 = @intCast(self.runs.items.len);
            try self.runs.append(self.arena, .{ .atom = term.kind.atom, .min = repeat.min, .max = repeat.max, .lazy = repeat.lazy, .back = back });
            return try self.emit(.{ .run = i });
        }
        if (repeat.max == 1 and !term.can_be_empty) {
            if (repeat.min == 0) {
                try self.push(.{ .patch = self.here() });
                try self.emit(if (repeat.lazy) .{ .split_lazy = none } else .{ .split = none });
            }
            return try self.push(body);
        }
        const i: u32 = @intCast(self.loops.items.len);
        const is_star = repeat.min == 0 and repeat.max == syntax.unlimited;
        try self.loops.append(self.arena, .{
            .min = repeat.min,
            .max = repeat.max,
            .lazy = repeat.lazy,
            .counter = if (is_star) none else self.newRegister(),
            .mark = if (term.can_be_empty) self.newRegister() else none,
            .groups_from = repeat.groups_from,
            .groups_to = repeat.groups_to,
        });
        if (!is_star) try self.emit(.{ .loop_init = i });
        self.loops.items[i].head = self.here();
        try self.emit(.{ .loop = i });
        try self.emit(.{ .loop_body = i });
        try self.push(.{ .end_loop = i });
        try self.push(body);
    }
};

/// Compile a pattern in WTF-8.
pub fn compile(allocator: Allocator, pattern: []const u8, flags: []const u8) regexp.CompileError!Compiled {
    return try compileWith(allocator, allocator, pattern, flags);
}

/// Fail as `compile` does when the pattern or the flags are not valid. Costs less, and
/// does not notice when a pattern is too complex.
pub fn checkSyntax(scratch: Allocator, text: []const u8, flags_text: []const u8) regexp.CompileError!void {
    if (text.len > regexp.MAX_PATTERN_BYTES) return error.PatternTooLarge;
    const flags = try regexp.Flags.parse(flags_text);
    var arena = std.heap.ArenaAllocator.init(scratch);
    defer arena.deinit();
    _ = try syntax.Parser.parse(arena.allocator(), text, flags, true);
}

/// `compile` that takes only what stays from `allocator`.
pub fn compileWith(allocator: Allocator, scratch: Allocator, text: []const u8, flags_text: []const u8) regexp.CompileError!Compiled {
    if (text.len > regexp.MAX_PATTERN_BYTES) return error.PatternTooLarge;
    const flags = try regexp.Flags.parse(flags_text);
    var arena_state = std.heap.ArenaAllocator.init(scratch);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const pattern = try syntax.Parser.parse(arena, text, flags, false);
    var self: Compiler = .{ .arena = arena, .pattern = pattern, .register_count = 2 * pattern.group_count };
    try self.groups.appendSlice(arena, pattern.name_groups);
    try self.push(.{ .emit = .match });
    try self.push(.{ .node = .{ .node = pattern.root, .back = false } });
    try self.run();

    var name_text: std.ArrayListUnmanaged(u8) = .empty;
    for (pattern.names) |name| try name_text.appendSlice(arena, name.text);

    var result: Compiled = .{
        .flags = flags,
        .capture_count = pattern.group_count,
        .register_count = self.register_count,
        .class_work = pattern.class_work,
    };
    errdefer result.deinit(allocator);
    result.ops = try allocator.dupe(Op, self.ops.items);
    result.runs = try allocator.dupe(Run, self.runs.items);
    result.loops = try allocator.dupe(Loop, self.loops.items);
    result.classes = try allocator.dupe(sets.Class, pattern.classes);
    result.ranges = try allocator.dupe(sets.Range, pattern.ranges);
    result.string_sets = try allocator.dupe(StringSet, self.string_sets.items);
    result.tries = try allocator.dupe(TrieNode, self.tries.items);
    result.groups = try allocator.dupe(u32, self.groups.items);
    result.name_text = try allocator.dupe(u8, name_text.items);
    const names = try allocator.dupe(syntax.Name, pattern.names);
    var start: usize = 0;
    for (names) |*name| {
        name.text = result.name_text[start..][0..name.text.len];
        start += name.text.len;
    }
    result.names = names;
    result.first = firstCharacters(&result);
    return result;
}

/// Follow every way from the start to what reads the first character. Null
/// when there are many ways, or one that reads none.
fn firstCharacters(code: *const Compiled) ?reader.AsciiSet {
    var result: reader.AsciiSet = .{};
    var seen: [32]u32 = undefined;
    var count: usize = 1;
    seen[0] = 0;
    var done: usize = 0;
    while (done < count) : (done += 1) {
        var ways: [2]u32 = .{ seen[done] + 1, none };
        switch (code.ops[seen[done]]) {
            .atom => |atom| {
                addFirst(code, atom, &result);
                continue;
            },
            .strings => |i| {
                const set = &code.string_sets[i];
                addFirst(code, set.atom, &result);
                for (0..0x80) |c| {
                    if (code.findNext(set.first, set.len, set.atom, @intCast(c)) != null) result.add(@intCast(c));
                }
                if (!set.has_empty) continue;
            },
            .run => |i| {
                addFirst(code, code.runs[i].atom, &result);
                if (code.runs[i].min > 0) continue;
            },
            // What looks further does not take anything away here.
            .line_start, .line_end, .word_boundary, .save, .loop_init, .loop_body => {},
            .jump => |to| ways[0] = to,
            .split, .split_lazy => |to| ways[1] = to,
            .loop => |i| if (code.loops[i].min == 0 or code.loops[i].mark != none) {
                ways[1] = code.loops[i].exit;
            },
            .loop_next => |i| ways[0] = code.loops[i].exit,
            .look_not => |look| ways[0] = look.target,
            .match, .atom_back, .backref, .look, .look_end, .look_not_end => return null,
        }
        for (ways) |way| {
            if (way == none or std.mem.indexOfScalar(u32, seen[0..count], way) != null) continue;
            if (count == seen.len) return null;
            seen[count] = way;
            count += 1;
        }
    }
    return result;
}

fn addFirst(code: *const Compiled, atom: Atom, result: *reader.AsciiSet) void {
    for (0..0x80) |c| {
        if (matches(code, atom, @intCast(c))) result.add(@intCast(c));
    }
}

pub inline fn matches(code: *const Compiled, atom: Atom, c: u21) bool {
    return switch (atom) {
        .char => |wanted| c == wanted,
        .folded_char => |wanted| c == wanted or casing.canonicalize(c, code.flags.readsPairs()) == wanted,
        .class => |i| code.classes[i].contains(code.ranges, c),
        .folded_class => |i| code.classes[i].contains(code.ranges, casing.canonicalize(c, code.flags.readsPairs())),
        .not_line_end => !sets.isLineEnd(c),
        .any => true,
    };
}
