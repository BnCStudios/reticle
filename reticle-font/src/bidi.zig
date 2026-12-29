//! The order of text that runs in both directions: the Unicode Bidirectional
//! Algorithm (UAX #9) up to the level of every character. Characters of an even
//! level run from left to right, those of an odd level from right to left.

const std = @import("std");
const tables = @import("bidi_tables.zig");

const Class = tables.Class;

pub const Direction = enum(u1) { left_to_right, right_to_left };

const max_depth = 125;
const max_open_brackets = 63;

/// Whether anything in the text may run from right to left.
pub fn isNeeded(text: []const u8) bool {
    // Hebrew and the explicit marks come after U+0580.
    for (text) |b| {
        if (b >= 0xD6) break;
    } else return false;
    var characters: Characters = .{ .text = text };
    while (characters.next()) |c| switch (tables.classOf(c.value)) {
        .r, .al, .an, .rle, .rlo, .rli, .fsi => return true,
        else => {},
    };
    return false;
}

/// The way that the first letter runs which has one of its own.
pub fn ofFirstLetter(text: []const u8) ?Direction {
    var characters: Characters = .{ .text = text };
    while (characters.next()) |c| switch (tables.classOf(c.value)) {
        .l => return .left_to_right,
        .r, .al => return .right_to_left,
        else => {},
    };
    return null;
}

/// The level of each byte. Without a direction, each paragraph takes that of
/// its first letter. White space at the end of a line that does not end the
/// paragraph is up to the caller: it has the level of the paragraph.
pub fn levels(allocator: std.mem.Allocator, text: []const u8, direction: ?Direction) error{OutOfMemory}![]u8 {
    const out = try allocator.alloc(u8, text.len);
    errdefer allocator.free(out);
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var list: std.MultiArrayList(Character) = .empty;
    var characters: Characters = .{ .text = text };
    while (characters.next()) |c| {
        const class = tables.classOf(c.value);
        try list.append(arena, .{ .value = c.value, .start = c.start, .end = characters.at, .original = class, .class = class });
    }
    const all = list.slice();
    var paragraph: Paragraph = .{
        .values = all.items(.value),
        .original = all.items(.original),
        .classes = all.items(.class),
        .levels = all.items(.level),
        .partners = all.items(.partner),
        .sequence = try arena.alloc(u32, all.len),
        .done = try .initEmpty(arena, all.len),
        .base = 0,
    };
    var first: usize = 0;
    for (0..all.len) |i| if (paragraph.original[i] == .b or i + 1 == all.len) {
        paragraph.resolve(first, i + 1, direction);
        first = i + 1;
    };
    for (all.items(.start), all.items(.end), all.items(.level)) |start, end, level| @memset(out[start..end], level);
    return out;
}

const Characters = struct {
    text: []const u8,
    at: usize = 0,

    fn next(self: *Characters) ?struct { value: u21, start: usize } {
        const start = self.at;
        if (start == self.text.len) return null;
        const rest = self.text[start..];
        const len = std.unicode.utf8ByteSequenceLength(rest[0]) catch 1;
        const value: ?u21 = if (len == 1 and rest[0] < 0x80)
            rest[0]
        else if (len > 1 and len <= rest.len)
            std.unicode.utf8Decode(rest[0..len]) catch null
        else
            null;
        self.at += if (value == null) 1 else len;
        return .{ .value = value orelse std.unicode.replacement_character, .start = start };
    }
};

const none = std.math.maxInt(u32);

const Character = struct {
    value: u21,
    start: usize,
    end: usize,
    original: Class,
    class: Class,
    level: u8 = 0,
    /// The end of an isolate for its start, and the other way round.
    partner: u32 = none,
};

fn isIsolateStart(c: Class) bool {
    return c == .lri or c == .rli or c == .fsi;
}

/// Characters that rule X9 leaves out of everything that follows it.
fn isRemoved(c: Class) bool {
    return switch (c) {
        .lre, .lro, .rle, .rlo, .pdf, .bn => true,
        else => false,
    };
}

/// Numbers count as text from right to left where only two directions matter.
fn strong(c: Class) ?Class {
    return switch (c) {
        .l => .l,
        .r, .al, .en, .an => .r,
        else => null,
    };
}

fn ofLevel(level: u8) Class {
    return if (level % 2 == 0) .l else .r;
}

const Paragraph = struct {
    values: []const u21,
    original: []const Class,
    classes: []Class,
    levels: []u8,
    partners: []u32,
    /// The characters that the rules see as neighbours, for one such stretch at a time.
    sequence: []u32,
    done: std.DynamicBitSetUnmanaged,
    base: u8,

    fn resolve(self: *Paragraph, first: usize, end: usize, direction: ?Direction) void {
        self.pairIsolates(first, end);
        self.base = if (direction) |d| @backingInt(d) else self.firstStrong(first, end) orelse 0;
        self.explicit(first, end);
        for (first..end) |i| {
            if (self.done.isSet(i) or isRemoved(self.original[i])) continue;
            self.resolveSequence(first, end, i);
        }
        for (self.levels[first..end], self.classes[first..end]) |*level, class| level.* += switch (class) {
            .l => level.* % 2,
            .r => 1 - level.* % 2,
            .an, .en => 2 - level.* % 2,
            else => 0,
        };
        self.finish(first, end);
    }

    /// Links the starts of isolates to their ends (BD9).
    fn pairIsolates(self: *Paragraph, first: usize, end: usize) void {
        var open: u32 = none;
        for (first..end) |i| {
            if (isIsolateStart(self.original[i])) {
                // Until its end is known, the partner is the start around this one.
                self.partners[i] = open;
                open = @intCast(i);
            } else if (self.original[i] == .pdi and open != none) {
                const start = open;
                open = self.partners[start];
                self.partners[start] = @intCast(i);
                self.partners[i] = start;
            }
        }
        while (open != none) {
            const start = open;
            open = self.partners[start];
            self.partners[start] = none;
        }
    }

    /// P2 and P3.
    fn firstStrong(self: *const Paragraph, first: usize, end: usize) ?u8 {
        var i = first;
        while (i < end) : (i += 1) switch (self.original[i]) {
            .l => return 0,
            .r, .al => return 1,
            .lri, .rli, .fsi => if (self.partners[i] != none) {
                i = self.partners[i];
            } else return null,
            else => {},
        };
        return null;
    }

    /// X1 to X8.
    fn explicit(self: *Paragraph, first: usize, end: usize) void {
        const Status = struct { level: u8, override: ?Class = null, isolate: bool = false };
        var stack: [max_depth + 2]Status = undefined;
        stack[0] = .{ .level = self.base };
        var top: usize = 0;
        var extra_isolates: usize = 0;
        var extra_embeddings: usize = 0;
        var isolates: usize = 0;
        for (first..end) |i| {
            const class = self.original[i];
            switch (class) {
                .rle, .lre, .rlo, .lro, .rli, .lri, .fsi => {
                    const now = stack[top];
                    self.levels[i] = now.level;
                    const isolate = isIsolateStart(class);
                    if (isolate) if (now.override) |o| {
                        self.classes[i] = o;
                    };
                    const to_right = switch (class) {
                        .rle, .rlo, .rli => false,
                        .fsi => (self.firstStrong(i + 1, if (self.partners[i] == none) end else self.partners[i]) orelse 0) == 0,
                        else => true,
                    };
                    const level = if (to_right) (now.level + 2) & ~@as(u8, 1) else (now.level + 1) | 1;
                    if (level <= max_depth and extra_isolates == 0 and extra_embeddings == 0) {
                        top += 1;
                        stack[top] = .{
                            .level = level,
                            .override = switch (class) {
                                .rlo => .r,
                                .lro => .l,
                                else => null,
                            },
                            .isolate = isolate,
                        };
                        if (isolate) isolates += 1;
                    } else if (isolate) {
                        extra_isolates += 1;
                    } else if (extra_isolates == 0) {
                        extra_embeddings += 1;
                    }
                },
                .pdi => {
                    if (extra_isolates > 0) {
                        extra_isolates -= 1;
                    } else if (isolates > 0) {
                        extra_embeddings = 0;
                        while (!stack[top].isolate) top -= 1;
                        top -= 1;
                        isolates -= 1;
                    }
                    self.levels[i] = stack[top].level;
                    if (stack[top].override) |o| self.classes[i] = o;
                },
                .pdf => {
                    self.levels[i] = stack[top].level;
                    if (extra_isolates > 0) continue;
                    if (extra_embeddings > 0) {
                        extra_embeddings -= 1;
                    } else if (top > 0 and !stack[top].isolate) top -= 1;
                },
                .b => self.levels[i] = self.base,
                .bn => self.levels[i] = stack[top].level,
                else => {
                    self.levels[i] = stack[top].level;
                    if (stack[top].override) |o| self.classes[i] = o;
                },
            }
        }
    }

    /// X10 for the isolating run sequence that starts at `start`.
    fn resolveSequence(self: *Paragraph, first: usize, end: usize, start: usize) void {
        const level = self.levels[start];
        var count: usize = 0;
        var i = start;
        var after = self.base;
        while (i < end) : (i += 1) {
            if (isRemoved(self.original[i])) continue;
            if (self.levels[i] != level) {
                const last = self.sequence[count - 1];
                if (!isIsolateStart(self.original[last])) {
                    after = self.levels[i];
                    break;
                }
                // The sequence goes on where the isolate ends.
                if (self.partners[last] == none) break;
                i = self.partners[last];
            }
            self.done.set(i);
            self.sequence[count] = @intCast(i);
            count += 1;
        }
        const before = blk: {
            var k = start;
            while (k > first) {
                k -= 1;
                if (!isRemoved(self.original[k])) break :blk self.levels[k];
            }
            break :blk self.base;
        };
        var sequence: Sequence = .{
            .paragraph = self,
            .at = self.sequence[0..count],
            .own = ofLevel(level),
            .before = ofLevel(@max(level, before)),
            .after = ofLevel(@max(level, after)),
        };
        sequence.resolveWeak();
        sequence.resolveBrackets();
        sequence.resolveNeutral();
    }

    /// The levels of what the rules left out, and L1.
    fn finish(self: *Paragraph, first: usize, end: usize) void {
        var trailing = true;
        var i = end;
        while (i > first) {
            i -= 1;
            switch (self.original[i]) {
                .b, .s => trailing = true,
                .ws, .lri, .rli, .fsi, .pdi => {},
                else => |c| if (!isRemoved(c)) {
                    trailing = false;
                },
            }
            if (trailing) self.levels[i] = self.base;
        }
        for (first..end) |k| if (isRemoved(self.original[k])) {
            self.levels[k] = if (k > first) self.levels[k - 1] else self.base;
        };
    }
};

const Sequence = struct {
    paragraph: *Paragraph,
    at: []const u32,
    /// The direction of the sequence's own level, and of its two ends.
    own: Class,
    before: Class,
    after: Class,

    fn class(self: *const Sequence, i: usize) *Class {
        return &self.paragraph.classes[self.at[i]];
    }

    fn original(self: *const Sequence, i: usize) Class {
        return self.paragraph.original[self.at[i]];
    }

    /// W1 to W7.
    fn resolveWeak(self: *const Sequence) void {
        var previous = self.before;
        var letter = self.before;
        for (0..self.at.len) |i| {
            const c = self.class(i);
            if (c.* == .nsm) c.* = switch (previous) {
                .lri, .rli, .fsi, .pdi => .on,
                else => previous,
            };
            previous = c.*;
            switch (c.*) {
                .l, .r, .al => letter = c.*,
                .en => if (letter == .al) {
                    c.* = .an;
                },
                else => {},
            }
        }
        for (0..self.at.len) |i| if (self.class(i).* == .al) {
            self.class(i).* = .r;
        };
        for (0..self.at.len) |i| {
            const c = self.class(i);
            if ((c.* != .es and c.* != .cs) or i == 0 or i + 1 == self.at.len) continue;
            const left = self.class(i - 1).*;
            if (left == self.class(i + 1).* and (left == .en or (left == .an and c.* == .cs))) c.* = left;
        }
        var i: usize = 0;
        while (i < self.at.len) {
            if (self.class(i).* != .et) {
                i += 1;
                continue;
            }
            const start = i;
            while (i < self.at.len and self.class(i).* == .et) i += 1;
            const number = (start > 0 and self.class(start - 1).* == .en) or (i < self.at.len and self.class(i).* == .en);
            for (start..i) |k| self.class(k).* = if (number) .en else .on;
        }
        letter = self.before;
        for (0..self.at.len) |k| {
            const c = self.class(k);
            switch (c.*) {
                .es, .cs => c.* = .on,
                .l, .r => letter = c.*,
                .en => if (letter == .l) {
                    c.* = .l;
                },
                else => {},
            }
        }
    }

    /// N0: both brackets of a pair take one direction.
    fn resolveBrackets(self: *const Sequence) void {
        var open: [max_open_brackets]struct { value: u21, at: usize } = undefined;
        var depth: usize = 0;
        for (0..self.at.len) |i| {
            if (self.class(i).* != .on) continue;
            const value = canonical(self.paragraph.values[self.at[i]]);
            const other = tables.mirrored(value);
            if (other == value) continue;
            if (tables.isOpeningBracket(value)) {
                if (depth == open.len) break;
                open[depth] = .{ .value = other, .at = i };
                depth += 1;
            } else if (tables.isOpeningBracket(other)) {
                var k = depth;
                while (k > 0) {
                    k -= 1;
                    if (open[k].value != value) continue;
                    self.paragraph.partners[self.at[open[k].at]] = @intCast(i);
                    depth = k;
                    break;
                }
            }
        }
        var context = self.before;
        for (0..self.at.len) |i| {
            const closing = self.paragraph.partners[self.at[i]];
            if (closing != none and self.class(i).* == .on) if (self.directionOfPair(i, closing, context)) |direction| {
                self.setBracket(i, direction);
                self.setBracket(closing, direction);
            };
            context = strong(self.class(i).*) orelse context;
        }
    }

    fn directionOfPair(self: *const Sequence, opening: usize, closing: usize, context: Class) ?Class {
        var other: ?Class = null;
        for (opening + 1..closing) |i| {
            const inside = strong(self.class(i).*) orelse continue;
            if (inside == self.own) return self.own;
            other = inside;
        }
        const found = other orelse return null;
        return if (context == found) found else self.own;
    }

    /// Marks on a bracket go with it.
    fn setBracket(self: *const Sequence, i: usize, direction: Class) void {
        self.class(i).* = direction;
        for (i + 1..self.at.len) |k| {
            if (self.original(k) != .nsm) return;
            self.class(k).* = direction;
        }
    }

    /// N1 and N2: the rest goes with its two neighbours if these agree.
    fn resolveNeutral(self: *const Sequence) void {
        var left = self.before;
        var i: usize = 0;
        while (i < self.at.len) {
            if (strong(self.class(i).*)) |direction| {
                left = direction;
                i += 1;
                continue;
            }
            const start = i;
            while (i < self.at.len and strong(self.class(i).*) == null) i += 1;
            const right = if (i < self.at.len) strong(self.class(i).*).? else self.after;
            for (start..i) |k| self.class(k).* = if (left == right) left else self.own;
        }
    }

    fn canonical(c: u21) u21 {
        return switch (c) {
            0x2329 => 0x3008,
            0x232A => 0x3009,
            else => c,
        };
    }
};
