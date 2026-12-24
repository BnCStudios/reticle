//! Bounded, pure-Zig regular expression compiler and iterative backtracking VM.
//!
//! Supports ECMAScript-style patterns (`^`, `$`, `.`, `[...]`, `[^...]`,
//! `\d`/`\D`/`\w`/`\W`/`\s`/`\S`, `\b`/`\B`, escapes, capturing `(...)` and
//! non-capturing `(?:...)` groups, alternation `|`, greedy and lazy quantifiers
//! `*`, `+`, `?`, `{m}`, `{m,}`, `{m,n}`) and flags (`g`, `i`, `m`, `s`).
//!
//! Enforces strict compile-time and execution-time budgets (pattern length,
//! parse nesting depth, opcode count, capture count, step budget, and explicit
//! backtrack stack depth) so adversarial inputs cannot hang, overflow the
//! stack, or exhaust memory.

const std = @import("std");
const compile_mod = @import("regexp/compile.zig");
const exec_mod = @import("regexp/exec.zig");

pub const compile = compile_mod.compile;
pub const exec = exec_mod.exec;
pub const execCounted = exec_mod.execCounted;
pub const MAX_PATTERN_BYTES: usize = 16 * 1024;
pub const MAX_OPCODES: usize = 4096;
pub const MAX_CLASSES: usize = 256;
pub const MAX_CAPTURES: usize = 32;
pub const MAX_PARSE_DEPTH: usize = 64;
pub const MAX_ZERO_GUARDS: usize = 32;
pub const NO_MATCH: u32 = std.math.maxInt(u32);

pub const CompileError = error{
    OutOfMemory,
    InvalidPattern,
    /// Valid, but beyond this engine: characters outside of Latin-1 in a class.
    UnsupportedPattern,
    InvalidFlags,
    PatternTooLarge,
    PatternTooComplex,
    MaxDepthExceeded,
};

pub const ExecError = error{
    OutOfMemory,
    RegExpBudgetExceeded,
};

pub const Flags = struct {
    global: bool = false,
    ignore_case: bool = false,
    multiline: bool = false,
    dot_all: bool = false,
    unicode: bool = false,

    pub fn parse(raw: []const u8) CompileError!Flags {
        var f: Flags = .{};
        for (raw) |c| {
            switch (c) {
                'g' => {
                    if (f.global) return error.InvalidFlags;
                    f.global = true;
                },
                'i' => {
                    if (f.ignore_case) return error.InvalidFlags;
                    f.ignore_case = true;
                },
                'm' => {
                    if (f.multiline) return error.InvalidFlags;
                    f.multiline = true;
                },
                's' => {
                    if (f.dot_all) return error.InvalidFlags;
                    f.dot_all = true;
                },
                'u' => {
                    if (f.unicode) return error.InvalidFlags;
                    f.unicode = true;
                },
                else => return error.InvalidFlags,
            }
        }
        return f;
    }

    pub fn formatCanonical(self: Flags, buf: *[5]u8) []const u8 {
        var n: usize = 0;
        if (self.global) {
            buf[n] = 'g';
            n += 1;
        }
        if (self.ignore_case) {
            buf[n] = 'i';
            n += 1;
        }
        if (self.multiline) {
            buf[n] = 'm';
            n += 1;
        }
        if (self.dot_all) {
            buf[n] = 's';
            n += 1;
        }
        if (self.unicode) {
            buf[n] = 'u';
            n += 1;
        }
        return buf[0..n];
    }
};

pub const ExecLimits = struct {
    max_steps: usize = 200_000,
    max_backtrack_depth: usize = 4096,
};

pub const CharClass = struct {
    bits: [4]u64 = .{ 0, 0, 0, 0 },

    pub fn set(self: *CharClass, b: u8) void {
        self.bits[b >> 6] |= (@as(u64, 1) << @intCast(b & 63));
    }

    pub fn setCaseAware(self: *CharClass, b: u8, ignore_case: bool) void {
        self.set(b);
        if (ignore_case) {
            if (b >= 'a' and b <= 'z') self.set(b - 32);
            if (b >= 'A' and b <= 'Z') self.set(b + 32);
        }
    }

    pub fn contains(self: *const CharClass, b: u8) bool {
        return (self.bits[b >> 6] & (@as(u64, 1) << @intCast(b & 63))) != 0;
    }

    pub fn invert(self: *CharClass) void {
        for (&self.bits) |*w| w.* = ~w.*;
    }

    pub fn unionWith(self: *CharClass, other: CharClass) void {
        for (&self.bits, other.bits) |*w, o| w.* |= o;
    }

    pub fn digits() CharClass {
        var cc: CharClass = .{};
        var c: u16 = '0';
        while (c <= '9') : (c += 1) cc.set(@intCast(c));
        return cc;
    }

    pub fn word() CharClass {
        var cc: CharClass = .{};
        var c: u16 = '0';
        while (c <= '9') : (c += 1) cc.set(@intCast(c));
        c = 'A';
        while (c <= 'Z') : (c += 1) cc.set(@intCast(c));
        c = 'a';
        while (c <= 'z') : (c += 1) cc.set(@intCast(c));
        cc.set('_');
        return cc;
    }

    pub fn space() CharClass {
        var cc: CharClass = .{};
        cc.set(' ');
        cc.set('\t');
        cc.set('\n');
        cc.set('\r');
        cc.set(0x0b);
        cc.set(0x0c);
        return cc;
    }
};

pub const Op = union(enum) {
    match,
    literal: u8,
    any_char,
    char_class: u16,
    anchor_start,
    anchor_end,
    word_boundary: bool, // true = \b, false = \B
    save_start: u8,
    save_end: u8,
    jump: i32,
    split: struct {
        primary: i32,
        secondary: i32,
    },
    zero_guard_push: u8,
    zero_guard_check: u8,
    backref: u8,
};

pub const Compiled = struct {
    ops: []const Op,
    classes: []const CharClass,
    flags: Flags,
    capture_count: u8,
    guard_count: u8,

    pub fn deinit(self: *Compiled, allocator: std.mem.Allocator) void {
        allocator.free(self.ops);
        allocator.free(self.classes);
        self.* = undefined;
    }
};

pub const Span = struct {
    start: u32 = NO_MATCH,
    end: u32 = NO_MATCH,

    pub fn isMatched(self: Span) bool {
        return self.start != NO_MATCH and self.end != NO_MATCH and self.start <= self.end;
    }
};

pub const Match = struct {
    start: usize,
    end: usize,
    captures: [MAX_CAPTURES]Span,
    capture_count: u8,
};
