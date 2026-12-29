//! Matching by backtracking. What to go back to is on lists of their own, whose
//! memory is limited, and every step is counted.

const std = @import("std");
const casing = @import("casing.zig");
const compile_mod = @import("compile.zig");
const reader = @import("reader.zig");
const regexp = @import("../regexp.zig");
const sets = @import("sets.zig");
const string = @import("../value/string.zig");
const syntax = @import("syntax.zig");

const Compiled = compile_mod.Compiled;
const ExecError = regexp.ExecError;
const Match = regexp.Match;
const Span = regexp.Span;
const matches = compile_mod.matches;
const unset = regexp.NO_MATCH;

/// Reading a character costs less than a step.
const chars_per_step = 4;
const skipped_per_step = 32;

/// Where to go on when a way fails.
const Frame = struct {
    pc: u32,
    pos: u32,
    undo_len: u32,
    kind: union(enum) {
        plain,
        /// A greedy run that can give characters back until this position.
        greedy: u32,
        /// A lazy run that can take so many more characters.
        lazy: u32,
    },
};

const Undo = struct { reg: u32, old: u32 };

fn Matcher(comptime Text: type) type {
    return struct {
        allocator: std.mem.Allocator,
        code: *const Compiled,
        text: Text,
        regs: []u32,
        max_bytes: usize,
        steps: *usize,
        max_steps: usize,
        /// Where the steps stop for `pause`, or for good.
        steps_end: usize,
        pause: ?regexp.Pause,
        frames: std.ArrayListUnmanaged(Frame) = .empty,
        undos: std.ArrayListUnmanaged(Undo) = .empty,

        const Self = @This();

        fn count(self: *Self, steps: usize) ExecError!void {
            if (steps > self.steps_end - self.steps.*) {
                @branchHint(.unlikely);
                try self.goOn(steps);
            }
            self.steps.* += steps;
        }

        noinline fn goOn(self: *Self, steps: usize) ExecError!void {
            if (steps > self.max_steps - self.steps.*) {
                self.steps.* = self.max_steps;
                return error.RegExpBudgetExceeded;
            }
            const pause = self.pause.?;
            if (pause.is_due(pause.ctx)) return error.RegExpBudgetExceeded;
            self.steps_end = @min(self.max_steps, self.steps.* +| steps +| pause.steps);
        }

        inline fn set(self: *Self, reg: u32, val: usize) ExecError!void {
            if (self.frames.items.len > 0) {
                if (self.undos.items.len == self.undos.capacity) try self.grow(Undo, &self.undos);
                self.undos.appendAssumeCapacity(.{ .reg = reg, .old = self.regs[reg] });
            }
            self.regs[reg] = @intCast(val);
        }

        inline fn pushFrame(self: *Self, pc: u32, pos: usize, kind: @FieldType(Frame, "kind")) ExecError!void {
            if (self.frames.items.len == self.frames.capacity) try self.grow(Frame, &self.frames);
            self.frames.appendAssumeCapacity(.{ .pc = pc, .pos = @intCast(pos), .undo_len = @intCast(self.undos.items.len), .kind = kind });
        }

        noinline fn grow(self: *Self, comptime Item: type, list: *std.ArrayListUnmanaged(Item)) ExecError!void {
            const taken = self.frames.capacity * @sizeOf(Frame) + self.undos.capacity * @sizeOf(Undo);
            // The old and the new memory are there together while the items move.
            const room = (self.max_bytes -| taken) / @sizeOf(Item);
            if (room <= list.capacity) return error.RegExpMemoryExceeded;
            try list.ensureTotalCapacityPrecise(self.allocator, @min(room, list.capacity + list.capacity / 2 + 32));
        }

        /// The character next to `pos` in one direction, if there is one.
        inline fn read(self: *const Self, pos: usize, back: bool) ?reader.Char {
            if (back) return if (pos == 0) null else self.text.prev(pos, 0);
            return if (pos == self.text.len()) null else self.text.next(pos);
        }

        fn isWordAt(self: *const Self, pos: usize, back: bool, folded: bool) bool {
            const char = self.read(pos, back) orelse return false;
            return sets.isWord(char.code, folded);
        }

        /// Match at `start`. The registers then hold the groups.
        fn matchAt(self: *Self, start: usize) ExecError!bool {
            try self.count(self.regs.len / 64);
            @memset(self.regs, unset);
            self.frames.clearRetainingCapacity();
            self.undos.clearRetainingCapacity();
            const ops = self.code.ops;
            var pc: u32 = 0;
            var pos = start;
            while (true) {
                try self.count(1);
                const ok = switch (ops[pc]) {
                    .match => {
                        self.regs[0] = @intCast(start);
                        self.regs[1] = @intCast(pos);
                        return true;
                    },
                    inline .atom, .atom_back => |atom, tag| ok: {
                        const char = self.read(pos, tag == .atom_back) orelse break :ok false;
                        if (!matches(self.code, atom, char.code)) break :ok false;
                        pos = char.pos;
                        pc += 1;
                        break :ok true;
                    },
                    .strings => |i| ok: {
                        pos = try self.takeString(&self.code.string_sets[i], pc, pos) orelse break :ok false;
                        pc += 1;
                        break :ok true;
                    },
                    .run => |i| ok: {
                        pos = try self.takeRun(&self.code.runs[i], pc, pos) orelse break :ok false;
                        pc += 1;
                        break :ok true;
                    },
                    .line_start => |x| ok: {
                        pc += 1;
                        const before = self.read(pos, true) orelse break :ok true;
                        break :ok x.multiline and sets.isLineEnd(before.code);
                    },
                    .line_end => |x| ok: {
                        pc += 1;
                        const after = self.read(pos, false) orelse break :ok true;
                        break :ok x.multiline and sets.isLineEnd(after.code);
                    },
                    .word_boundary => |x| ok: {
                        pc += 1;
                        break :ok (self.isWordAt(pos, true, x.folded) != self.isWordAt(pos, false, x.folded)) != x.negated;
                    },
                    .save => |reg| ok: {
                        try self.set(reg, pos);
                        pc += 1;
                        break :ok true;
                    },
                    .jump => |to| ok: {
                        pc = to;
                        break :ok true;
                    },
                    .split => |to| ok: {
                        try self.pushFrame(to, pos, .plain);
                        pc += 1;
                        break :ok true;
                    },
                    .split_lazy => |to| ok: {
                        try self.pushFrame(pc + 1, pos, .plain);
                        pc = to;
                        break :ok true;
                    },
                    .loop_init => |i| ok: {
                        try self.set(self.code.loops[i].counter, 0);
                        pc += 1;
                        break :ok true;
                    },
                    .loop => |i| ok: {
                        const loop = &self.code.loops[i];
                        const done = if (loop.counter == syntax.none) 0 else self.regs[loop.counter];
                        if (done >= loop.max) {
                            pc = loop.exit;
                        } else if (done < loop.min) {
                            pc += 1;
                        } else if (loop.lazy) {
                            try self.pushFrame(pc + 1, pos, .plain);
                            pc = loop.exit;
                        } else {
                            try self.pushFrame(loop.exit, pos, .plain);
                            pc += 1;
                        }
                        break :ok true;
                    },
                    .loop_body => |i| ok: {
                        const loop = &self.code.loops[i];
                        try self.count((loop.groups_to - loop.groups_from) / chars_per_step);
                        for (2 * loop.groups_from..2 * loop.groups_to) |reg| {
                            if (self.regs[reg] != unset) try self.set(@intCast(reg), unset);
                        }
                        if (loop.mark != syntax.none) try self.set(loop.mark, pos);
                        pc += 1;
                        break :ok true;
                    },
                    .loop_next => |i| ok: {
                        const loop = &self.code.loops[i];
                        pc = loop.head;
                        const done = if (loop.counter == syntax.none) 0 else self.regs[loop.counter];
                        // A repetition that is not asked for has to match something.
                        if (done >= loop.min and loop.mark != syntax.none and self.regs[loop.mark] == pos) break :ok false;
                        const enough = if (loop.max == syntax.unlimited) loop.min else loop.max;
                        if (done < enough) try self.set(loop.counter, done + 1);
                        break :ok true;
                    },
                    .backref => |*ref| ok: {
                        pc += 1;
                        const span = for (self.code.groups[ref.start..][0..ref.len]) |group| {
                            const candidate = self.captured(group);
                            if (candidate.isMatched()) break candidate;
                        } else break :ok true;
                        try self.count(ref.len / chars_per_step);
                        pos = try self.matchSpan(span, pos, ref.ignore_case, ref.back) orelse break :ok false;
                        break :ok true;
                    },
                    .look => |reg| ok: {
                        try self.set(reg, pos);
                        try self.set(reg + 1, self.frames.items.len);
                        pc += 1;
                        break :ok true;
                    },
                    .look_end => |reg| ok: {
                        // What is inside is not tried again.
                        pos = self.regs[reg];
                        self.frames.items.len = self.regs[reg + 1];
                        pc += 1;
                        break :ok true;
                    },
                    .look_not => |look| ok: {
                        try self.set(look.reg + 1, self.frames.items.len);
                        try self.pushFrame(look.target, pos, .plain);
                        pc += 1;
                        break :ok true;
                    },
                    .look_not_end => |reg| ok: {
                        // The undos stay for the frame that is on top now.
                        self.frames.items.len = self.regs[reg + 1];
                        break :ok false;
                    },
                };
                if (ok) continue;
                const next = try self.backtrack() orelse return false;
                pc = next.pc;
                pos = next.pos;
            }
        }

        fn captured(self: *const Self, number: u32) Span {
            return .{ .start = self.regs[2 * number], .end = self.regs[2 * number + 1] };
        }

        /// Match the text of a group once more; returns where that ends.
        fn matchSpan(self: *Self, span: Span, start: usize, ignore_case: bool, back: bool) ExecError!?usize {
            var pos = start;
            var at: usize = if (back) span.end else span.start;
            const end: usize = if (back) span.start else span.end;
            while (at != end) {
                try self.count(1);
                const wanted = if (back) self.text.prev(at, end) else self.text.next(at);
                const char = self.read(pos, back) orelse return null;
                if (char.code != wanted.code) {
                    const unicode = self.code.flags.readsPairs();
                    if (!ignore_case or casing.canonicalize(char.code, unicode) != casing.canonicalize(wanted.code, unicode)) return null;
                }
                at = wanted.pos;
                pos = char.pos;
            }
            return pos;
        }

        /// Repeat an atom, as often as it can be or as often as it must be.
        fn takeRun(self: *Self, run: *const compile_mod.Run, pc: u32, start: usize) ExecError!?usize {
            const wanted = if (run.lazy) run.min else run.max;
            var pos = start;
            var least = start;
            var taken: u32 = 0;
            while (taken < wanted) {
                const char = self.read(pos, run.back) orelse break;
                if (!matches(self.code, run.atom, char.code)) break;
                pos = char.pos;
                taken += 1;
                if (taken == run.min) least = pos;
            }
            try self.count(taken / chars_per_step);
            if (taken < run.min) return null;
            if (run.lazy) {
                if (run.max > run.min) try self.pushFrame(pc, pos, .{ .lazy = run.max - run.min });
            } else if (pos != least) {
                try self.pushFrame(pc, pos, .{ .greedy = @intCast(least) });
            }
            return pos;
        }

        /// The longest string of a set that is here; shorter ones are for later.
        fn takeString(self: *Self, strings: *const compile_mod.StringSet, pc: u32, start: usize) ExecError!?usize {
            var found: ?usize = if (strings.has_empty) start else null;
            var first = strings.first;
            var len = strings.len;
            var pos = start;
            while (self.read(pos, strings.back)) |char| {
                const node = self.code.findNext(first, len, strings.atom, char.code);
                const ends = if (node) |n| n.ends else false;
                const is_one = pos == start and matches(self.code, strings.atom, char.code);
                pos = char.pos;
                try self.count(1);
                if (ends or is_one) {
                    if (found) |shorter| try self.pushFrame(pc + 1, shorter, .plain);
                    found = pos;
                }
                const n = node orelse break;
                if (n.len == 0) break;
                first = n.first;
                len = n.len;
            }
            return found;
        }

        const Place = struct { pc: u32, pos: usize };

        /// The next way to try, if one is left.
        fn backtrack(self: *Self) ExecError!?Place {
            while (self.frames.items.len > 0) {
                const frame = &self.frames.items[self.frames.items.len - 1];
                while (self.undos.items.len > frame.undo_len) {
                    const undo = self.undos.pop().?;
                    self.regs[undo.reg] = undo.old;
                }
                const pc = frame.pc;
                var pos: usize = frame.pos;
                switch (frame.kind) {
                    .plain => {
                        self.frames.items.len -= 1;
                        return .{ .pc = pc, .pos = pos };
                    },
                    .greedy => |least| {
                        const back = self.code.runs[self.code.ops[pc].run].back;
                        var given: usize = 0;
                        while (pos != least) {
                            // Give one character back, seen from the other side.
                            pos = if (back) self.text.next(pos).pos else self.text.prev(pos, least).pos;
                            given += 1;
                            if (self.canGoOn(pc + 1, pos)) break;
                        }
                        if (pos == least) self.frames.items.len -= 1 else frame.pos = @intCast(pos);
                        try self.count(given / chars_per_step);
                        return .{ .pc = pc + 1, .pos = pos };
                    },
                    .lazy => |left| {
                        const run = &self.code.runs[self.code.ops[pc].run];
                        const char = self.read(pos, run.back);
                        if (char == null or !matches(self.code, run.atom, char.?.code)) {
                            self.frames.items.len -= 1;
                            try self.count(1);
                            continue;
                        }
                        pos = char.?.pos;
                        frame.pos = @intCast(pos);
                        if (left == 1) self.frames.items.len -= 1 else frame.kind = .{ .lazy = if (left == syntax.unlimited) left else left - 1 };
                        return .{ .pc = pc + 1, .pos = pos };
                    },
                }
            }
            return null;
        }

        /// Whether the instruction at `pc` does not fail for sure.
        inline fn canGoOn(self: *const Self, pc: u32, pos: usize) bool {
            return switch (self.code.ops[pc]) {
                .atom => |atom| if (self.read(pos, false)) |char| matches(self.code, atom, char.code) else false,
                else => true,
            };
        }

        /// The first match from `from` on, or only at `from` when it has to be there.
        fn search(self: *Self, from: usize, only_here: bool) ExecError!bool {
            var pos = from;
            while (true) {
                if (!only_here) if (self.code.first) |first| {
                    const start = self.text.skipTo(pos, first);
                    try self.count((start - pos) / skipped_per_step);
                    // The end does not match either, as every match reads a character.
                    if (start == self.text.len()) return false;
                    pos = start;
                };
                if (try self.matchAt(pos)) return true;
                if (only_here or pos == self.text.len()) return false;
                pos = self.text.next(pos).pos;
            }
        }
    };
}

/// Where the first match in WTF-8 text starts and ends, in UTF-16 units.
pub fn exec(
    allocator: std.mem.Allocator,
    compiled: *const Compiled,
    input: []const u8,
    from: usize,
    limits: regexp.ExecLimits,
) ExecError!?Span {
    var wide: []u16 = &.{};
    defer allocator.free(wide);
    var units: string.Units = .{ .ascii = input };
    const shape = string.shapeOf(input);
    if (shape.units != input.len) {
        const text = try allocator.alloc(u8, shape.len);
        defer allocator.free(text);
        string.writeText(text, input);
        wide = try allocator.alloc(u16, shape.units);
        _ = std.unicode.wtf8ToWtf16Le(wide, text) catch unreachable;
        units = .{ .wide = wide };
    }
    var steps: usize = 0;
    const match = try execCounted(allocator, compiled, units, from, compiled.flags.sticky, limits, &steps) orelse return null;
    defer match.deinit(allocator);
    return match.captures[0];
}

/// The first match from `from` on with its groups, or only one that starts there.
/// Sets `steps` to how many steps it took, also when it fails.
pub fn execCounted(
    allocator: std.mem.Allocator,
    compiled: *const Compiled,
    input: string.Units,
    from: usize,
    only_here: bool,
    limits: regexp.ExecLimits,
    steps: *usize,
) ExecError!?Match {
    steps.* = 0;
    if (from > input.len()) return null;
    if (input.len() >= unset) return error.RegExpBudgetExceeded;
    return switch (input) {
        .ascii => |units| try execIn(reader.Reader(u8, false), allocator, compiled, .{ .units = units }, from, only_here, limits, steps),
        .wide => |units| if (compiled.flags.readsPairs())
            try execIn(reader.Reader(u16, true), allocator, compiled, .{ .units = units }, from, only_here, limits, steps)
        else
            try execIn(reader.Reader(u16, false), allocator, compiled, .{ .units = units }, from, only_here, limits, steps),
    };
}

fn execIn(
    comptime Text: type,
    allocator: std.mem.Allocator,
    compiled: *const Compiled,
    text: Text,
    from: usize,
    only_here: bool,
    limits: regexp.ExecLimits,
    steps: *usize,
) ExecError!?Match {
    const regs = try allocator.alloc(u32, compiled.register_count);
    defer allocator.free(regs);
    var matcher: Matcher(Text) = .{
        .allocator = allocator,
        .code = compiled,
        .text = text,
        .regs = regs,
        .max_bytes = @min(limits.max_backtrack_bytes, unset),
        .steps = steps,
        .max_steps = limits.max_steps,
        .steps_end = if (limits.pause) |pause| @min(limits.max_steps, pause.steps) else limits.max_steps,
        .pause = limits.pause,
    };
    defer matcher.frames.deinit(allocator);
    defer matcher.undos.deinit(allocator);

    const at_start = compiled.ops[0] == .line_start and !compiled.ops[0].line_start.multiline;
    if (at_start and from > 0) return null;
    if (!try matcher.search(from, only_here or at_start)) return null;
    const captures = try allocator.alloc(Span, compiled.capture_count);
    for (captures, 0..) |*span, i| span.* = matcher.captured(@intCast(i));
    return .{ .start = captures[0].start, .end = captures[0].end, .captures = captures };
}
