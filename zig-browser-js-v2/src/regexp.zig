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

fn asciiLower(c: u8) u8 {
    if (c >= 'A' and c <= 'Z') return c + 32;
    return c;
}

fn isWordChar(c: u8) bool {
    return (c >= '0' and c <= '9') or
        (c >= 'A' and c <= 'Z') or
        (c >= 'a' and c <= 'z') or
        c == '_';
}

fn hexVal(c: u8) ?u8 {
    if (c >= '0' and c <= '9') return c - '0';
    if (c >= 'a' and c <= 'f') return 10 + (c - 'a');
    if (c >= 'A' and c <= 'F') return 10 + (c - 'A');
    return null;
}

fn utf8Step(bytes: []const u8, pos: usize) usize {
    if (pos >= bytes.len) return 0;
    const seq_len = std.unicode.utf8ByteSequenceLength(bytes[pos]) catch 1;
    const rem = bytes.len - pos;
    return if (seq_len <= rem) seq_len else 1;
}

const Compiler = struct {
    allocator: std.mem.Allocator,
    pattern: []const u8,
    pos: usize = 0,
    depth: usize = 0,
    flags: Flags,
    ops: std.ArrayListUnmanaged(Op) = .empty,
    classes: std.ArrayListUnmanaged(CharClass) = .empty,
    capture_count: u8 = 1, // group 0 is the full match
    guard_count: u8 = 0,

    fn deinit(self: *Compiler) void {
        self.ops.deinit(self.allocator);
        self.classes.deinit(self.allocator);
    }

    fn emit(self: *Compiler, op: Op) CompileError!void {
        if (self.ops.items.len >= MAX_OPCODES) return error.PatternTooComplex;
        try self.ops.append(self.allocator, op);
    }

    fn addClass(self: *Compiler, cc: CharClass) CompileError!u16 {
        if (self.classes.items.len >= MAX_CLASSES) return error.PatternTooComplex;
        const idx: u16 = @intCast(self.classes.items.len);
        try self.classes.append(self.allocator, cc);
        return idx;
    }

    fn allocGuard(self: *Compiler) CompileError!u8 {
        if (self.guard_count >= MAX_ZERO_GUARDS) return error.PatternTooComplex;
        const idx = self.guard_count;
        self.guard_count += 1;
        return idx;
    }

    fn parseAlternation(self: *Compiler) CompileError!void {
        if (self.depth >= MAX_PARSE_DEPTH) return error.MaxDepthExceeded;
        self.depth += 1;
        defer self.depth -= 1;

        var branches: std.ArrayListUnmanaged([]Op) = .empty;
        defer {
            for (branches.items) |b| self.allocator.free(b);
            branches.deinit(self.allocator);
        }

        const start_len = self.ops.items.len;
        try self.parseConcat();
        if (self.pos >= self.pattern.len or self.pattern[self.pos] != '|') {
            return;
        }

        // Multiple branches: extract first branch and parse remaining branches.
        const first = try self.allocator.dupe(Op, self.ops.items[start_len..]);
        self.ops.items.len = start_len;
        branches.append(self.allocator, first) catch |err| {
            self.allocator.free(first);
            return err;
        };

        while (self.pos < self.pattern.len and self.pattern[self.pos] == '|') {
            self.pos += 1;
            const b_start = self.ops.items.len;
            try self.parseConcat();
            const branch_ops = try self.allocator.dupe(Op, self.ops.items[b_start..]);
            self.ops.items.len = b_start;
            branches.append(self.allocator, branch_ops) catch |err| {
                self.allocator.free(branch_ops);
                return err;
            };
        }

        var jump_indices: std.ArrayListUnmanaged(usize) = .empty;
        defer jump_indices.deinit(self.allocator);

        for (branches.items, 0..) |b_ops, idx| {
            const is_last = idx + 1 == branches.items.len;
            if (!is_last) {
                const sec_off: i32 = @intCast(b_ops.len + 2);
                try self.emit(.{ .split = .{ .primary = 1, .secondary = sec_off } });
                if (self.ops.items.len + b_ops.len >= MAX_OPCODES) return error.PatternTooComplex;
                try self.ops.appendSlice(self.allocator, b_ops);
                try jump_indices.append(self.allocator, self.ops.items.len);
                try self.emit(.{ .jump = 0 });
            } else {
                if (self.ops.items.len + b_ops.len > MAX_OPCODES) return error.PatternTooComplex;
                try self.ops.appendSlice(self.allocator, b_ops);
            }
        }

        const end_pc = self.ops.items.len;
        for (jump_indices.items) |j_idx| {
            const delta: i32 = @intCast(@as(isize, @intCast(end_pc)) - @as(isize, @intCast(j_idx)));
            self.ops.items[j_idx] = .{ .jump = delta };
        }
    }

    fn parseConcat(self: *Compiler) CompileError!void {
        while (self.pos < self.pattern.len) {
            const ch = self.pattern[self.pos];
            if (ch == '|' or ch == ')') break;
            try self.parseQuantifiedAtom();
        }
    }

    fn parseQuantifiedAtom(self: *Compiler) CompileError!void {
        const atom_start = self.ops.items.len;
        const quantifiable = try self.parseAtom();

        const q = try self.parseQuantifier();
        if (q == null) return;
        if (!quantifiable) return error.InvalidPattern;

        const quant = q.?;
        const atom_len = self.ops.items.len - atom_start;
        const atom_copy = try self.allocator.dupe(Op, self.ops.items[atom_start..]);
        defer self.allocator.free(atom_copy);
        self.ops.items.len = atom_start;

        // Emit `min` required copies.
        if (quant.min > 0) {
            if (atom_len > 0 and quant.min > MAX_OPCODES / atom_len) return error.PatternTooComplex;
            for (0..quant.min) |_| {
                if (self.ops.items.len + atom_len > MAX_OPCODES) return error.PatternTooComplex;
                try self.ops.appendSlice(self.allocator, atom_copy);
            }
        }

        if (quant.max) |max_val| {
            const opt_count = max_val - quant.min;
            if (opt_count > 0) {
                const per_opt = atom_len + 1;
                if (opt_count > MAX_OPCODES / per_opt) return error.PatternTooComplex;
                for (0..opt_count) |_| {
                    const skip: i32 = @intCast(atom_len + 1);
                    if (quant.lazy) {
                        try self.emit(.{ .split = .{ .primary = skip, .secondary = 1 } });
                    } else {
                        try self.emit(.{ .split = .{ .primary = 1, .secondary = skip } });
                    }
                    if (self.ops.items.len + atom_len > MAX_OPCODES) return error.PatternTooComplex;
                    try self.ops.appendSlice(self.allocator, atom_copy);
                }
            }
        } else {
            // Unbounded tail (`*` semantics) with zero-width progress guard.
            const g = try self.allocGuard();
            const exit_off: i32 = @intCast(atom_len + 4);
            if (quant.lazy) {
                try self.emit(.{ .split = .{ .primary = exit_off, .secondary = 1 } });
            } else {
                try self.emit(.{ .split = .{ .primary = 1, .secondary = exit_off } });
            }
            try self.emit(.{ .zero_guard_push = g });
            if (self.ops.items.len + atom_len + 2 > MAX_OPCODES) return error.PatternTooComplex;
            try self.ops.appendSlice(self.allocator, atom_copy);
            try self.emit(.{ .zero_guard_check = g });
            const back_off: i32 = -@as(i32, @intCast(atom_len + 3));
            try self.emit(.{ .jump = back_off });
        }
    }

    const Quantifier = struct {
        min: usize,
        max: ?usize,
        lazy: bool,
    };

    fn parseQuantifier(self: *Compiler) CompileError!?Quantifier {
        if (self.pos >= self.pattern.len) return null;
        const ch = self.pattern[self.pos];
        var min: usize = 0;
        var max: ?usize = null;

        switch (ch) {
            '*' => {
                self.pos += 1;
                min = 0;
                max = null;
            },
            '+' => {
                self.pos += 1;
                min = 1;
                max = null;
            },
            '?' => {
                self.pos += 1;
                min = 0;
                max = 1;
            },
            '{' => {
                const save_pos = self.pos;
                self.pos += 1;
                const parsed_min = self.parseUint() orelse {
                    self.pos = save_pos;
                    return null;
                };
                min = parsed_min;
                if (self.pos < self.pattern.len and self.pattern[self.pos] == '}') {
                    self.pos += 1;
                    max = min;
                } else if (self.pos < self.pattern.len and self.pattern[self.pos] == ',') {
                    self.pos += 1;
                    if (self.pos < self.pattern.len and self.pattern[self.pos] == '}') {
                        self.pos += 1;
                        max = null;
                    } else {
                        const parsed_max = self.parseUint() orelse {
                            self.pos = save_pos;
                            return null;
                        };
                        if (self.pos >= self.pattern.len or self.pattern[self.pos] != '}') {
                            self.pos = save_pos;
                            return null;
                        }
                        self.pos += 1;
                        if (parsed_max < min) return error.InvalidPattern;
                        max = parsed_max;
                    }
                } else {
                    self.pos = save_pos;
                    return null;
                }
            },
            else => return null,
        }

        var lazy = false;
        if (self.pos < self.pattern.len and self.pattern[self.pos] == '?') {
            self.pos += 1;
            lazy = true;
        }
        return .{ .min = min, .max = max, .lazy = lazy };
    }

    fn parseUint(self: *Compiler) ?usize {
        var val: usize = 0;
        var digits: usize = 0;
        while (self.pos < self.pattern.len) {
            const c = self.pattern[self.pos];
            if (c < '0' or c > '9') break;
            if (val > 100_000) {
                // Consume remaining digits so caller gets a clean bound error if valid syntax.
                self.pos += 1;
                digits += 1;
                continue;
            }
            val = val * 10 + (c - '0');
            self.pos += 1;
            digits += 1;
        }
        if (digits == 0) return null;
        return val;
    }

    /// Returns true if the parsed atom can be followed by a quantifier.
    fn parseAtom(self: *Compiler) CompileError!bool {
        const ch = self.pattern[self.pos];
        switch (ch) {
            '^' => {
                self.pos += 1;
                try self.emit(.anchor_start);
                return false;
            },
            '$' => {
                self.pos += 1;
                try self.emit(.anchor_end);
                return false;
            },
            '.' => {
                self.pos += 1;
                try self.emit(.any_char);
                return true;
            },
            '*', '+', '?' => return error.InvalidPattern,
            '(' => {
                self.pos += 1;
                var capturing = true;
                if (self.pos + 1 < self.pattern.len and self.pattern[self.pos] == '?' and self.pattern[self.pos + 1] == ':') {
                    self.pos += 2;
                    capturing = false;
                } else if (self.pos < self.pattern.len and self.pattern[self.pos] == '?') {
                    return error.InvalidPattern;
                }

                var cap_idx: u8 = 0;
                if (capturing) {
                    if (self.capture_count >= MAX_CAPTURES) return error.PatternTooComplex;
                    cap_idx = self.capture_count;
                    self.capture_count += 1;
                    try self.emit(.{ .save_start = cap_idx });
                }

                try self.parseAlternation();
                if (self.pos >= self.pattern.len or self.pattern[self.pos] != ')') {
                    return error.InvalidPattern;
                }
                self.pos += 1;

                if (capturing) {
                    try self.emit(.{ .save_end = cap_idx });
                }
                return true;
            },
            '[' => {
                const cc = try self.parseCharClass();
                const idx = try self.addClass(cc);
                try self.emit(.{ .char_class = idx });
                return true;
            },
            '\\' => {
                return try self.parseEscapeAtom();
            },
            else => {
                if (self.flags.unicode and ch >= 0x80) {
                    const step = utf8Step(self.pattern, self.pos);
                    for (0..step) |k| {
                        try self.emit(.{ .literal = self.pattern[self.pos + k] });
                    }
                    self.pos += step;
                } else {
                    self.pos += 1;
                    try self.emit(.{ .literal = ch });
                }
                return true;
            },
        }
    }

    fn parseEscapeAtom(self: *Compiler) CompileError!bool {
        self.pos += 1; // skip '\'
        if (self.pos >= self.pattern.len) return error.InvalidPattern;
        const esc = self.pattern[self.pos];
        self.pos += 1;

        switch (esc) {
            'd' => {
                const idx = try self.addClass(CharClass.digits());
                try self.emit(.{ .char_class = idx });
                return true;
            },
            'D' => {
                var cc = CharClass.digits();
                cc.invert();
                const idx = try self.addClass(cc);
                try self.emit(.{ .char_class = idx });
                return true;
            },
            'w' => {
                const idx = try self.addClass(CharClass.word());
                try self.emit(.{ .char_class = idx });
                return true;
            },
            'W' => {
                var cc = CharClass.word();
                cc.invert();
                const idx = try self.addClass(cc);
                try self.emit(.{ .char_class = idx });
                return true;
            },
            's' => {
                const idx = try self.addClass(CharClass.space());
                try self.emit(.{ .char_class = idx });
                return true;
            },
            'S' => {
                var cc = CharClass.space();
                cc.invert();
                const idx = try self.addClass(cc);
                try self.emit(.{ .char_class = idx });
                return true;
            },
            'b' => {
                try self.emit(.{ .word_boundary = true });
                return false;
            },
            'B' => {
                try self.emit(.{ .word_boundary = false });
                return false;
            },
            '1'...'9' => {
                var num: usize = esc - '0';
                while (self.pos < self.pattern.len) {
                    const d = self.pattern[self.pos];
                    if (d < '0' or d > '9') break;
                    const next = num * 10 + (d - '0');
                    if (next >= MAX_CAPTURES) break;
                    num = next;
                    self.pos += 1;
                }
                if (num == 0 or num >= MAX_CAPTURES) return error.InvalidPattern;
                try self.emit(.{ .backref = @intCast(num) });
                return true;
            },
            'u' => {
                const cp = try self.decodeUnicodeCodepoint();
                var ubuf: [4]u8 = undefined;
                // Half of a surrogate pair matches nothing in a UTF-8 string.
                const ulen = std.unicode.wtf8Encode(cp, &ubuf) catch return error.InvalidPattern;
                for (ubuf[0..ulen]) |ub| {
                    try self.emit(.{ .literal = ub });
                }
                return true;
            },
            else => {
                const b = try self.decodeEscapeByte(esc);
                try self.emit(.{ .literal = b });
                return true;
            },
        }
    }

    fn decodeUnicodeCodepoint(self: *Compiler) CompileError!u21 {
        if (self.flags.unicode and self.pos < self.pattern.len and self.pattern[self.pos] == '{') {
            self.pos += 1;
            var cp: u32 = 0;
            var digits: usize = 0;
            while (self.pos < self.pattern.len and self.pattern[self.pos] != '}') {
                const hv = hexVal(self.pattern[self.pos]) orelse return error.InvalidPattern;
                cp = (cp << 4) | hv;
                if (cp > 0x10FFFF) return error.InvalidPattern;
                self.pos += 1;
                digits += 1;
            }
            if (digits == 0 or self.pos >= self.pattern.len or self.pattern[self.pos] != '}') {
                return error.InvalidPattern;
            }
            self.pos += 1;
            return @intCast(cp);
        }
        if (self.pos + 4 > self.pattern.len) return error.InvalidPattern;
        var cp: u21 = 0;
        for (0..4) |k| {
            const hv = hexVal(self.pattern[self.pos + k]) orelse return error.InvalidPattern;
            cp = (cp << 4) | hv;
        }
        self.pos += 4;
        if (cp >> 10 == 0xD800 >> 10 and std.mem.startsWith(u8, self.pattern[self.pos..], "\\u")) {
            const start = self.pos;
            self.pos += 2;
            const low = self.decodeUnicodeCodepoint() catch 0;
            if (low >> 10 == 0xDC00 >> 10) return 0x10000 + ((cp & 0x3FF) << 10) + (low & 0x3FF);
            self.pos = start;
        }
        return cp;
    }

    fn decodeEscapeByte(self: *Compiler, esc: u8) CompileError!u8 {
        return switch (esc) {
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            'f' => 0x0c,
            'v' => 0x0b,
            '0' => 0,
            'x' => blk: {
                if (self.pos + 2 > self.pattern.len) return error.InvalidPattern;
                const h1 = hexVal(self.pattern[self.pos]) orelse return error.InvalidPattern;
                const h2 = hexVal(self.pattern[self.pos + 1]) orelse return error.InvalidPattern;
                self.pos += 2;
                break :blk (h1 << 4) | h2;
            },
            'u' => blk: {
                if (self.pos + 4 > self.pattern.len) return error.InvalidPattern;
                var cp: u16 = 0;
                for (0..4) |k| {
                    const hv = hexVal(self.pattern[self.pos + k]) orelse return error.InvalidPattern;
                    cp = (cp << 4) | hv;
                }
                self.pos += 4;
                if (cp > 0xFF) return error.UnsupportedPattern;
                break :blk @intCast(cp);
            },
            else => esc,
        };
    }

    const ClassItem = union(enum) {
        single: u8,
        shorthand: CharClass,
    };

    fn parseClassItem(self: *Compiler) CompileError!ClassItem {
        if (self.pos >= self.pattern.len) return error.InvalidPattern;
        const c = self.pattern[self.pos];
        self.pos += 1;
        if (c != '\\') return .{ .single = c };
        if (self.pos >= self.pattern.len) return error.InvalidPattern;
        const esc = self.pattern[self.pos];
        self.pos += 1;
        switch (esc) {
            'd' => return .{ .shorthand = CharClass.digits() },
            'D' => {
                var cc = CharClass.digits();
                cc.invert();
                return .{ .shorthand = cc };
            },
            'w' => return .{ .shorthand = CharClass.word() },
            'W' => {
                var cc = CharClass.word();
                cc.invert();
                return .{ .shorthand = cc };
            },
            's' => return .{ .shorthand = CharClass.space() },
            'S' => {
                var cc = CharClass.space();
                cc.invert();
                return .{ .shorthand = cc };
            },
            'b' => return .{ .single = 0x08 },
            else => return .{ .single = try self.decodeEscapeByte(esc) },
        }
    }

    fn parseCharClass(self: *Compiler) CompileError!CharClass {
        self.pos += 1; // skip '['
        var cc: CharClass = .{};
        var negated = false;
        if (self.pos < self.pattern.len and self.pattern[self.pos] == '^') {
            negated = true;
            self.pos += 1;
        }

        var closed = false;
        while (self.pos < self.pattern.len) {
            if (self.pattern[self.pos] == ']') {
                self.pos += 1;
                closed = true;
                break;
            }
            const first = try self.parseClassItem();
            switch (first) {
                .shorthand => |sc| cc.unionWith(sc),
                .single => |lo| {
                    if (self.pos + 1 < self.pattern.len and self.pattern[self.pos] == '-' and self.pattern[self.pos + 1] != ']') {
                        self.pos += 1; // skip '-'
                        const second = try self.parseClassItem();
                        switch (second) {
                            .single => |hi| {
                                if (hi < lo) return error.InvalidPattern;
                                var b: u16 = lo;
                                while (b <= hi) : (b += 1) {
                                    cc.setCaseAware(@intCast(b), self.flags.ignore_case);
                                }
                            },
                            .shorthand => |sc| {
                                cc.setCaseAware(lo, self.flags.ignore_case);
                                cc.set('-');
                                cc.unionWith(sc);
                            },
                        }
                    } else {
                        cc.setCaseAware(lo, self.flags.ignore_case);
                    }
                },
            }
        }
        if (!closed) return error.InvalidPattern;
        if (negated) cc.invert();
        return cc;
    }
};

pub fn compile(allocator: std.mem.Allocator, pattern: []const u8, flags_str: []const u8) CompileError!Compiled {
    if (pattern.len > MAX_PATTERN_BYTES) return error.PatternTooLarge;
    const flags = try Flags.parse(flags_str);

    var comp = Compiler{
        .allocator = allocator,
        .pattern = pattern,
        .flags = flags,
    };
    defer comp.deinit();

    try comp.emit(.{ .save_start = 0 });
    try comp.parseAlternation();
    if (comp.pos != pattern.len) return error.InvalidPattern;
    try comp.emit(.{ .save_end = 0 });
    try comp.emit(.match);

    const owned_ops = try comp.ops.toOwnedSlice(allocator);
    errdefer allocator.free(owned_ops);
    const owned_classes = try comp.classes.toOwnedSlice(allocator);

    return .{
        .ops = owned_ops,
        .classes = owned_classes,
        .flags = flags,
        .capture_count = comp.capture_count,
        .guard_count = comp.guard_count,
    };
}

const BacktrackFrame = struct {
    pc: usize,
    pos: usize,
    undo_len: usize,
};

const UndoEntry = union(enum) {
    cap_start: struct { slot: u8, prev: u32 },
    cap_end: struct { slot: u8, prev: u32 },
    guard: struct { slot: u8, prev: usize },
};

fn execAt(
    allocator: std.mem.Allocator,
    compiled: *const Compiled,
    input: []const u8,
    start_pos: usize,
    limits: ExecLimits,
    steps_remaining: *usize,
) ExecError!?Match {
    var caps: [MAX_CAPTURES]Span = @splat(.{});
    var guards: [MAX_ZERO_GUARDS]usize = @splat(std.math.maxInt(usize));

    var frames: std.ArrayListUnmanaged(BacktrackFrame) = .empty;
    defer frames.deinit(allocator);
    var undos: std.ArrayListUnmanaged(UndoEntry) = .empty;
    defer undos.deinit(allocator);

    var pc: usize = 0;
    var pos: usize = start_pos;
    const ops = compiled.ops;

    while (true) {
        if (steps_remaining.* == 0) return error.RegExpBudgetExceeded;
        steps_remaining.* -= 1;

        var failed = false;
        switch (ops[pc]) {
            .match => {
                return .{
                    .start = caps[0].start,
                    .end = caps[0].end,
                    .captures = caps,
                    .capture_count = compiled.capture_count,
                };
            },
            .literal => |lit| {
                if (pos < input.len) {
                    const ch = input[pos];
                    const ok = if (compiled.flags.ignore_case)
                        asciiLower(ch) == asciiLower(lit)
                    else
                        ch == lit;
                    if (ok) {
                        pos += 1;
                        pc += 1;
                    } else {
                        failed = true;
                    }
                } else {
                    failed = true;
                }
            },
            .any_char => {
                if (pos < input.len) {
                    const ch = input[pos];
                    if (compiled.flags.dot_all or (ch != '\n' and ch != '\r')) {
                        pos += if (compiled.flags.unicode) utf8Step(input, pos) else 1;
                        pc += 1;
                    } else {
                        failed = true;
                    }
                } else {
                    failed = true;
                }
            },
            .char_class => |idx| {
                if (pos < input.len and compiled.classes[idx].contains(input[pos])) {
                    pos += 1;
                    pc += 1;
                } else {
                    failed = true;
                }
            },
            .anchor_start => {
                const ok = pos == 0 or (compiled.flags.multiline and pos > 0 and (input[pos - 1] == '\n' or input[pos - 1] == '\r'));
                if (ok) {
                    pc += 1;
                } else {
                    failed = true;
                }
            },
            .anchor_end => {
                const ok = pos == input.len or (compiled.flags.multiline and pos < input.len and (input[pos] == '\n' or input[pos] == '\r'));
                if (ok) {
                    pc += 1;
                } else {
                    failed = true;
                }
            },
            .word_boundary => |is_boundary| {
                const left = if (pos > 0) isWordChar(input[pos - 1]) else false;
                const right = if (pos < input.len) isWordChar(input[pos]) else false;
                if ((left != right) == is_boundary) {
                    pc += 1;
                } else {
                    failed = true;
                }
            },
            .save_start => |slot| {
                if (frames.items.len > 0) {
                    try undos.append(allocator, .{ .cap_start = .{ .slot = slot, .prev = caps[slot].start } });
                }
                caps[slot].start = @intCast(pos);
                pc += 1;
            },
            .save_end => |slot| {
                if (frames.items.len > 0) {
                    try undos.append(allocator, .{ .cap_end = .{ .slot = slot, .prev = caps[slot].end } });
                }
                caps[slot].end = @intCast(pos);
                pc += 1;
            },
            .zero_guard_push => |g| {
                if (frames.items.len > 0) {
                    try undos.append(allocator, .{ .guard = .{ .slot = g, .prev = guards[g] } });
                }
                guards[g] = pos;
                pc += 1;
            },
            .zero_guard_check => |g| {
                if (guards[g] == pos) {
                    failed = true;
                } else {
                    pc += 1;
                }
            },
            .jump => |delta| {
                pc = @intCast(@as(isize, @intCast(pc)) + delta);
            },
            .split => |sp| {
                if (frames.items.len >= limits.max_backtrack_depth) {
                    return error.RegExpBudgetExceeded;
                }
                const sec_pc: usize = @intCast(@as(isize, @intCast(pc)) + sp.secondary);
                try frames.append(allocator, .{
                    .pc = sec_pc,
                    .pos = pos,
                    .undo_len = undos.items.len,
                });
                pc = @intCast(@as(isize, @intCast(pc)) + sp.primary);
            },
            .backref => |group_idx| {
                if (group_idx >= compiled.capture_count or !caps[group_idx].isMatched()) {
                    pc += 1;
                } else {
                    const sp = caps[group_idx];
                    const ref = input[sp.start..sp.end];
                    if (pos + ref.len > input.len) {
                        failed = true;
                    } else {
                        if (ref.len > steps_remaining.*) return error.RegExpBudgetExceeded;
                        steps_remaining.* -= ref.len;
                        var matched = true;
                        for (ref, 0..) |rb, k| {
                            const ib = input[pos + k];
                            const eq = if (compiled.flags.ignore_case)
                                asciiLower(ib) == asciiLower(rb)
                            else
                                ib == rb;
                            if (!eq) {
                                matched = false;
                                break;
                            }
                        }
                        if (matched) {
                            pos += ref.len;
                            pc += 1;
                        } else {
                            failed = true;
                        }
                    }
                }
            },
        }

        if (failed) {
            if (frames.items.len == 0) return null;
            const frame = frames.pop().?;
            while (undos.items.len > frame.undo_len) {
                switch (undos.pop().?) {
                    .cap_start => |u| caps[u.slot].start = u.prev,
                    .cap_end => |u| caps[u.slot].end = u.prev,
                    .guard => |u| guards[u.slot] = u.prev,
                }
            }
            pc = frame.pc;
            pos = frame.pos;
        }
    }
}

pub fn exec(
    allocator: std.mem.Allocator,
    compiled: *const Compiled,
    input: []const u8,
    from_index: usize,
    limits: ExecLimits,
) ExecError!?Match {
    var steps: usize = 0;
    return try execCounted(allocator, compiled, input, from_index, limits, &steps);
}

/// `exec` that sets `steps` to how many steps it took, also when it fails.
pub fn execCounted(
    allocator: std.mem.Allocator,
    compiled: *const Compiled,
    input: []const u8,
    from_index: usize,
    limits: ExecLimits,
    steps: *usize,
) ExecError!?Match {
    var steps_remaining = limits.max_steps;
    defer steps.* = limits.max_steps - steps_remaining;
    if (from_index > input.len) return null;

    const anchored_start = !compiled.flags.multiline and
        compiled.ops.len >= 2 and
        compiled.ops[1] == .anchor_start;

    if (anchored_start) {
        if (from_index != 0) return null;
        return try execAt(allocator, compiled, input, 0, limits, &steps_remaining);
    }

    var start = from_index;
    while (start <= input.len) {
        if (try execAt(allocator, compiled, input, start, limits, &steps_remaining)) |m| {
            return m;
        }
        if (start == input.len) break;
        start += if (compiled.flags.unicode) utf8Step(input, start) else 1;
    }
    return null;
}
