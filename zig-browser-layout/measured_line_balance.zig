//! Pick balanced line boundaries in one already-measured ordinary paragraph.
//! The caller owns shaping, soft opportunities and the unmodified greedy line
//! count. This does not resize the paragraph, measure DOM, or paint anything.
const std = @import("std");

pub const max_lines = 6;
pub const max_opportunities = 96;

pub const Opportunity = struct {
    // The original measured stream can trim the same gap twice: following
    // text starts at next_byte, while a wrapped line stops at end_byte.
    end_byte: u16,
    next_byte: u16,
    end_64: u32,
    next_64: u32,
};

pub const Plan = struct {
    count: u8,
    lines: [max_lines]Line,
    pub const Line = struct { begin: u16, end: u16, used_64: u32 };
};

pub const Error = error{ UnownedOpportunity, UnownedGreedy, AmbiguousBalance };
const scale_per_css_px: u64 = 64;
const orphan_cost = 10_000 * scale_per_css_px * scale_per_css_px;
const infinity = std.math.maxInt(u64);
const invalid = std.math.maxInt(u8);

const Cell = struct {
    cost: u64 = infinity,
    previous: u8 = invalid,
    // Distinct equally scoring partitions, even when greedy is optimal, are not certified
    // without the shaping/Browser oracle for that tie.
    ways: u2 = 0,
};

fn cost(slack_64: u32, ends_before_last_word: bool) u64 {
    const slack: u64 = slack_64;
    return slack * slack + if (ends_before_last_word) orphan_cost else 0;
}

fn lineWidth(values: []const Opportunity, begin: usize, end: usize, width_64: u32) ?u32 {
    const used = values[end].end_64 - values[begin].next_64;
    return if (used <= width_64) used else null;
}

fn validate(values: []const Opportunity, width_64: u32) Error!void {
    if (width_64 == 0 or width_64 > 32_768 * scale_per_css_px or values.len < 2 or
        values.len > max_opportunities or !std.meta.eql(values[0], Opportunity{
        .end_byte = 0,
        .next_byte = 0,
        .end_64 = 0,
        .next_64 = 0,
    })) return error.UnownedOpportunity;
    for (values[1..], values[0 .. values.len - 1], 1..) |p, previous, i| {
        const terminal = i + 1 == values.len;
        if (p.end_byte <= previous.next_byte or p.end_64 <= previous.next_64 or
            p.next_byte < p.end_byte or p.next_64 < p.end_64 or
            (terminal and (p.end_byte != p.next_byte or p.end_64 != p.next_64)) or
            (!terminal and (p.next_byte == p.end_byte or p.next_64 == p.end_64)))
            return error.UnownedOpportunity;
    }
}

fn originalCost(values: []const Opportunity, width_64: u32, greedy: []const u16) Error!u64 {
    if (greedy.len == 0) return error.UnownedGreedy;
    var cursor: usize = 0;
    var score: u64 = 0;
    for (greedy) |at| {
        if (cursor + 1 >= values.len) return error.UnownedGreedy;
        var end = cursor + 1;
        while (end < values.len and values[end].end_byte < at) : (end += 1) {}
        if (end >= values.len or values[end].end_byte != at or
            (end + 1 < values.len and lineWidth(values, cursor, end + 1, width_64) != null))
            return error.UnownedGreedy;
        const used = lineWidth(values, cursor, end, width_64) orelse return error.UnownedGreedy;
        score += cost(width_64 - used, end + 2 == values.len);
        cursor = end;
    }
    if (cursor + 1 != values.len) return error.UnownedGreedy;
    return score;
}

/// Supports one uniform inline width, unit zoom, independent soft words, no
/// hyphenation or justification. A nullable result means preserve the original
/// greedy plan. More than six actual greedy lines also keep their original
/// breaks. Inputs are source offsets and measured positions, never character
/// counts or fixture strings. At most six bounded DP passes and no heap writes.
pub fn choose(values: []const Opportunity, width_64: u32, greedy: []const u16) Error!?Plan {
    try validate(values, width_64);
    const before = try originalCost(values, width_64, greedy);
    if (greedy.len == 1 or greedy.len > max_lines or values.len < 5) return null;

    var rows: [max_lines + 1][max_opportunities]Cell = @splat(@splat(.{}));
    rows[0][0] = .{ .cost = 0, .ways = 1 };
    for (1..greedy.len + 1) |line| {
        for (line..values.len) |end| {
            var start = end;
            while (start > line - 1) {
                start -= 1;
                const used = lineWidth(values, start, end, width_64) orelse break;
                const prev = rows[line - 1][start];
                if (prev.ways == 0) continue;
                const next = prev.cost + cost(width_64 - used, end + 2 == values.len);
                const cell = &rows[line][end];
                if (next > cell.cost) continue;
                if (next == cell.cost) {
                    cell.ways = @min(@as(u2, 2), cell.ways +| prev.ways);
                } else {
                    cell.* = .{ .cost = next, .previous = @intCast(start), .ways = prev.ways };
                }
            }
        }
    }
    var end = values.len - 1;
    const best = rows[greedy.len][end];
    if (best.ways == 0 or best.cost > before) return error.UnownedGreedy;
    if (best.ways != 1) return error.AmbiguousBalance;
    if (best.cost == before) return null;
    var result: Plan = .{ .count = @intCast(greedy.len), .lines = @splat(.{ .begin = 0, .end = 0, .used_64 = 0 }) };
    var remaining = greedy.len;
    while (remaining != 0) : (remaining -= 1) {
        const start = rows[remaining][end].previous;
        if (start == invalid or start >= end) return error.UnownedOpportunity;
        result.lines[remaining - 1] = .{
            .begin = values[start].next_byte,
            .end = values[end].end_byte,
            .used_64 = lineWidth(values, start, end, width_64) orelse return error.UnownedOpportunity,
        };
        end = start;
    }
    if (end != 0) return error.UnownedOpportunity;
    return result;
}

/// Bind the existing exact shaper's per-byte px64 advances to ordinary
/// ASCII collapsed words. Only the shared native shaper provides metrics,
/// and only its ordinary no-hyphen SpanCursor supplies greedy line ends.
pub fn fromAsciiAdvances(text: []const u8, advances_64: []const u32, width_64: u32, greedy: []const u16) Error!?Plan {
    if (text.len == 0 or text.len > std.math.maxInt(u16) or text.len != advances_64.len or
        text[0] == ' ' or text[text.len - 1] == ' ') return error.UnownedOpportunity;
    var opportunities: [max_opportunities]Opportunity = undefined;
    var count: usize = 1;
    opportunities[0] = .{ .end_byte = 0, .next_byte = 0, .end_64 = 0, .next_64 = 0 };
    var x: u32 = 0;
    for (text, advances_64, 0..) |byte, advance, i| {
        if (advance == 0) return error.UnownedOpportunity;
        const next = std.math.add(u32, x, advance) catch return error.UnownedOpportunity;
        if (byte == ' ') {
            if (text[i - 1] == ' ' or count == opportunities.len - 1) return error.UnownedOpportunity;
            opportunities[count] = .{
                .end_byte = @intCast(i),
                .next_byte = @intCast(i + 1),
                .end_64 = x,
                .next_64 = next,
            };
            count += 1;
        } else if (!std.ascii.isAlphanumeric(byte)) {
            return error.UnownedOpportunity;
        }
        x = next;
    }
    const last: u16 = @intCast(text.len);
    opportunities[count] = .{ .end_byte = last, .next_byte = last, .end_64 = x, .next_64 = x };
    return choose(opportunities[0 .. count + 1], width_64, greedy);
}

// Build synthetic metric witnesses with author-coordinate values, no
// dependency on fonts or the retained output of any site or spec case.
fn fixture(comptime widths: []const u32, gap: u32) [widths.len + 1]Opportunity {
    var values: [widths.len + 1]Opportunity = undefined;
    values[0] = .{ .end_byte = 0, .next_byte = 0, .end_64 = 0, .next_64 = 0 };
    var position: u32 = 0;
    for (widths, 1..) |width, i| {
        const separator: u32 = if (i < widths.len) gap else 0;
        position += width * 64;
        const end: u16 = @intCast(i * 2 - 1);
        values[i] = .{
            .end_byte = end,
            .next_byte = end + @as(u16, @intFromBool(i < widths.len)),
            .end_64 = position,
            .next_64 = position + separator * 64,
        };
        position = values[i].next_64;
    }
    return values;
}

test "measured balance changes only actual independent soft breaks and retains both lines" {
    const six = fixture(&.{ 16, 16, 16, 16, 16, 16 }, 4);
    const plan = (try choose(&six, 76 * 64, &.{ 7, 11 })).?;
    try std.testing.expectEqual(@as(u8, 2), plan.count);
    try std.testing.expectEqualDeep([2]Plan.Line{
        .{ .begin = 0, .end = 5, .used_64 = 56 * 64 },
        .{ .begin = 6, .end = 11, .used_64 = 56 * 64 },
    }, plan.lines[0..2].*);
    try std.testing.expect((try choose(&six, 60 * 64, &.{ 5, 11 })) == null);
    try std.testing.expect((try choose(&six, 116 * 64, &.{11})) == null);
}

test "measured balance refuses guessed source and sticky unmeasured wraps" {
    var six = fixture(&.{ 16, 16, 16, 16, 16, 16 }, 4);
    try std.testing.expectError(error.UnownedGreedy, choose(&six, 76 * 64, &.{ 5, 11 }));
    try std.testing.expectError(error.UnownedGreedy, choose(&six, 76 * 64, &.{ 6, 11 }));
    try std.testing.expectError(error.UnownedGreedy, choose(&six, 76 * 64, &.{7}));
    try std.testing.expectError(error.UnownedGreedy, choose(&six, 15 * 64, &.{ 1, 3, 5, 7, 9, 11 }));
    six[3].next_byte = six[3].end_byte;
    try std.testing.expectError(error.UnownedOpportunity, choose(&six, 76 * 64, &.{ 7, 11 }));
}

test "measured balance leaves long greedy and out-of-scope paragraph decisions alone" {
    const long = fixture(&.{ 16, 16, 16, 16, 16, 16, 16 }, 4);
    try std.testing.expect((try choose(&long, 30 * 64, &.{ 1, 3, 5, 7, 9, 11, 13 })) == null);
    try std.testing.expectError(error.UnownedOpportunity, choose(&long, 0, &.{ 1, 3, 5, 7, 9, 11, 13 }));
    try std.testing.expectError(error.UnownedOpportunity, choose(&long, 32769 * 64, &.{13}));
}

test "measured balance transports exact unequal separator advance and refuses alternate semantic breaks" {
    const actual = [_]u32{ 1024, 256, 1024, 256, 1024, 192, 1024, 256, 1024, 256, 1024 };
    const result = (try fromAsciiAdvances("A B C D E F", &actual, 76 * 64, &.{ 7, 11 })).?;
    try std.testing.expectEqualDeep([2]Plan.Line{
        .{ .begin = 0, .end = 5, .used_64 = 3584 },
        .{ .begin = 6, .end = 11, .used_64 = 3584 },
    }, result.lines[0..2].*);
    try std.testing.expectError(error.UnownedOpportunity, fromAsciiAdvances("A B-C D E F", &actual, 76 * 64, &.{ 7, 11 }));
    try std.testing.expectError(error.UnownedOpportunity, fromAsciiAdvances("A B C  E Fg", &actual, 76 * 64, &.{ 7, 11 }));
    try std.testing.expectError(error.UnownedOpportunity, fromAsciiAdvances("A B C D E F", actual[0..10], 76 * 64, &.{ 7, 11 }));
}

test "measured balance withholds certification at tied improved native partitions" {
    const seven = fixture(&.{ 16, 16, 16, 16, 16, 16, 16 }, 4);
    try std.testing.expectError(error.AmbiguousBalance, choose(&seven, 96 * 64, &.{ 9, 13 }));
}
