//! Regular expressions of ECMA-262 on a backtracking matcher.
//!
//!   regexp/syntax.zig      pattern to tree
//!   regexp/escapes.zig     escapes for single characters, group names
//!   regexp/classes.zig     `[…]`, `\d`, `\s`, `\w`
//!   regexp/class_sets.zig  `[…]` with the flag `v`
//!   regexp/properties.zig  `\p{…}`
//!   regexp/sets.zig        sets of characters
//!   regexp/casing.zig      comparing without regard to case
//!   regexp/compile.zig     tree to instructions
//!   regexp/exec.zig        matching
//!   regexp/reader.zig      reading characters or units
//!
//! Neither parsing, compiling nor matching nests on the native stack. The length
//! of a pattern bounds the first two; the last counts its steps and limits the
//! memory for the places to go back to.

const std = @import("std");
const compile_mod = @import("regexp/compile.zig");
const exec_mod = @import("regexp/exec.zig");
const sets = @import("regexp/sets.zig");

pub const Compiled = compile_mod.Compiled;
pub const Name = @import("regexp/syntax.zig").Name;
pub const compile = compile_mod.compile;
pub const compileWith = compile_mod.compileWith;
pub const checkSyntax = compile_mod.checkSyntax;
pub const exec = exec_mod.exec;
pub const execCounted = exec_mod.execCounted;
pub const MAX_PATTERN_BYTES: usize = 64 * 1024;
/// What a pattern that is given up for its size has cost, at most.
pub const MAX_RANGES: usize = sets.max_ranges;
pub const NO_MATCH: u32 = std.math.maxInt(u32);

pub const CompileError = error{
    OutOfMemory,
    InvalidPattern,
    InvalidFlags,
    PatternTooLarge,
    PatternTooComplex,
};

pub const ExecError = error{
    OutOfMemory,
    RegExpBudgetExceeded,
    RegExpMemoryExceeded,
};

pub const Flags = struct {
    has_indices: bool = false,
    global: bool = false,
    ignore_case: bool = false,
    multiline: bool = false,
    dot_all: bool = false,
    unicode: bool = false,
    unicode_sets: bool = false,
    sticky: bool = false,

    /// In the order of the fields.
    const letters = "dgimsuvy";
    pub const Buffer = [letters.len]u8;

    pub fn parse(raw: []const u8) CompileError!Flags {
        var self: Flags = .{};
        for (raw) |c| {
            const i = std.mem.indexOfScalar(u8, letters, c) orelse return error.InvalidFlags;
            inline for (comptime std.meta.fieldNames(Flags), 0..) |name, n| if (n == i) {
                if (@field(self, name)) return error.InvalidFlags;
                @field(self, name) = true;
            };
        }
        if (self.unicode and self.unicode_sets) return error.InvalidFlags;
        return self;
    }

    /// Whether a pair of units is one character, which both `u` and `v` ask for.
    pub inline fn readsPairs(self: Flags) bool {
        return self.unicode or self.unicode_sets;
    }

    pub fn formatCanonical(self: Flags, buf: *Buffer) []const u8 {
        var len: usize = 0;
        inline for (comptime std.meta.fieldNames(Flags), letters) |name, letter| if (@field(self, name)) {
            buf[len] = letter;
            len += 1;
        };
        return buf[0..len];
    }
};

/// Asked after every `steps` steps whether to give up.
pub const Pause = struct {
    ctx: *anyopaque,
    is_due: *const fn (ctx: *anyopaque) bool,
    steps: usize,
};

pub const ExecLimits = struct {
    /// The caller of the matcher sets this to what it can afford.
    max_steps: usize = std.math.maxInt(usize),
    /// Ends a long match before that, with the same error.
    pause: ?Pause = null,
    /// The memory for places to go back to. V8 has as much for that.
    /// At any time, also while the lists of what to go back to grow.
    max_backtrack_bytes: usize = 64 * 1024 * 1024,
};

pub const Span = struct {
    start: u32 = NO_MATCH,
    end: u32 = NO_MATCH,

    pub fn isMatched(self: Span) bool {
        return self.start != NO_MATCH and self.end != NO_MATCH;
    }
};

pub const Match = struct {
    start: usize,
    end: usize,
    /// The whole match, then the groups.
    captures: []const Span,

    /// The one group of this name that has matched, if any.
    pub fn matchedGroup(self: Match, compiled: *const Compiled, name: Name) ?u32 {
        for (compiled.groupsOf(name)) |n| if (self.captures[n].isMatched()) return n;
        return null;
    }

    pub fn deinit(self: *const Match, allocator: std.mem.Allocator) void {
        allocator.free(self.captures);
    }
};

/// A pattern as the property `source` shows it: it can stand between two `/`.
pub fn sourceText(allocator: std.mem.Allocator, pattern: []const u8) std.mem.Allocator.Error![]const u8 {
    if (pattern.len == 0) return try allocator.dupe(u8, "(?:)");
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacityPrecise(allocator, pattern.len);
    var in_class = false;
    var escaped = false;
    var i: usize = 0;
    while (i < pattern.len) {
        const rest = pattern[i..];
        const line_end: ?[]const u8 = if (rest[0] == '\n')
            "n"
        else if (rest[0] == '\r')
            "r"
        else if (std.mem.startsWith(u8, rest, "\u{2028}"))
            "u2028"
        else if (std.mem.startsWith(u8, rest, "\u{2029}"))
            "u2029"
        else
            null;
        const add_escape = !escaped and (line_end != null or (rest[0] == '/' and !in_class));
        if (add_escape) try out.append(allocator, '\\');
        if (line_end) |name| {
            try out.appendSlice(allocator, name);
            i += if (name.len > 1) 3 else 1;
        } else {
            try out.append(allocator, rest[0]);
            i += 1;
        }
        if (!escaped) {
            if (rest[0] == '[') in_class = true;
            if (rest[0] == ']') in_class = false;
        }
        escaped = !escaped and rest[0] == '\\';
    }
    return try out.toOwnedSlice(allocator);
}

test {
    _ = @import("regexp/casing.zig");
    _ = @import("regexp/properties.zig");
    _ = @import("unicode.zig");
    _ = @import("regexp/reader.zig");
    _ = sets;
}
