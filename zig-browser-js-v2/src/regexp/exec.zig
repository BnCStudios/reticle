const std = @import("std");
const regexp = @import("../regexp.zig");

const Compiled = regexp.Compiled;
const ExecError = regexp.ExecError;
const ExecLimits = regexp.ExecLimits;
const MAX_CAPTURES = regexp.MAX_CAPTURES;
const MAX_ZERO_GUARDS = regexp.MAX_ZERO_GUARDS;
const Match = regexp.Match;
const Span = regexp.Span;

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

pub fn utf8Step(bytes: []const u8, pos: usize) usize {
    if (pos >= bytes.len) return 0;
    const seq_len = std.unicode.utf8ByteSequenceLength(bytes[pos]) catch 1;
    const rem = bytes.len - pos;
    return if (seq_len <= rem) seq_len else 1;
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
