//! Standalone diagnostic for the bounded shadow proof algebra. This code is
//! not imported by any renderer and does not parse or change CSS.
const std = @import("std");

const Facts = u8;
const Rank = struct {
    id: u8 = 0,
    class: u8 = 0,
    tag: u8 = 0,

    fn max(a: Rank, b: Rank) Rank {
        if (a.id != b.id) return if (a.id > b.id) a else b;
        if (a.class != b.class) return if (a.class > b.class) a else b;
        return if (a.tag > b.tag) a else b;
    }

    fn add(a: Rank, b: Rank) ?Rank {
        return .{
            .id = std.math.add(u8, a.id, b.id) catch return null,
            .class = std.math.add(u8, a.class, b.class) catch return null,
            .tag = std.math.add(u8, a.tag, b.tag) catch return null,
        };
    }
};
const Syntax = enum { valid, invalid, uncertain };
const Match = union(enum) { may_match, held, absent: Facts };
const Result = struct {
    syntax: Syntax = .valid,
    status: Match = .may_match,
    rank: ?Rank = .{},
};

const Mode = enum { and_compound, strict_list, is_group, where_group };
const all_held: Result = .{ .syntax = .uncertain, .status = .held, .rank = null };

fn combine(mode: Mode, arms: []const Result) Result {
    if (arms.len == 0 or arms.len > 16) return all_held;
    const forgiving = mode == .is_group or mode == .where_group;
    var rank: ?Rank = .{};
    var status: Match = if (mode == .and_compound) .may_match else .{ .absent = 0 };
    var uncertain = false;
    for (arms) |arm| {
        if (arm.syntax == .invalid) {
            if (forgiving) continue;
            return .{ .syntax = .invalid, .status = .held, .rank = null };
        }
        if (arm.syntax == .uncertain) uncertain = true;
        if (rank) |a| {
            if (arm.rank) |b| {
                rank = if (mode == .and_compound) a.add(b) else a.max(b);
            } else rank = null;
        }
        if (mode == .and_compound) {
            // One independent witness suffices. Deterministically use first.
            status = switch (status) {
                .absent => status,
                .held => if (arm.status == .absent) arm.status else .held,
                .may_match => arm.status,
            };
        } else {
            // Any live arm defeats absence; any opaque arm otherwise holds it.
            status = switch (status) {
                .may_match => .may_match,
                .held => if (arm.status == .may_match) .may_match else .held,
                .absent => |used| switch (arm.status) {
                    .may_match => .may_match,
                    .held => .held,
                    .absent => |new| .{ .absent = used | new },
                },
            };
        }
    }
    // Dependencies and grammar certainty remain independent. Keeping this
    // conservative ensures a grammar-unknown slot never authorizes projection.
    if (uncertain) return all_held;
    // Each matching top-level selector keeps its own specificity. Since the
    // arms are immutable inputs, no aggregate rank may be exported here.
    return .{ .status = status, .rank = switch (mode) {
        .strict_list => null,
        .where_group => .{},
        else => rank,
    } };
}

fn expectAbsent(value: Result, used: Facts) !void {
    try std.testing.expectEqual(Syntax.valid, value.syntax);
    try std.testing.expectEqual(Match{ .absent = used }, value.status);
}

test "is keeps specificity of an absent ID, where never adds specificity" {
    const absent_id: Result = .{ .status = .{ .absent = 1 }, .rank = .{ .id = 1 } };
    const live_class: Result = .{ .rank = .{ .class = 1 } };
    const terms = &.{ absent_id, live_class };
    try std.testing.expectEqual(Rank{ .id = 1 }, combine(.is_group, terms).rank.?);
    try std.testing.expectEqual(Rank{}, combine(.where_group, terms).rank.?);
    try std.testing.expectEqual(Match.may_match, combine(.is_group, terms).status);
}

test "forgiving invalid arms are not unknown arms; strict invalid is not absence" {
    const invalid: Result = .{ .syntax = .invalid, .status = .held, .rank = null };
    const absent: Result = .{ .status = .{ .absent = 2 }, .rank = .{ .class = 1 } };
    try expectAbsent(combine(.is_group, &.{ invalid, absent }), 2);
    try expectAbsent(combine(.where_group, &.{invalid}), 0);
    try std.testing.expectEqual(Syntax.invalid, combine(.strict_list, &.{ invalid, absent }).syntax);
    try std.testing.expectEqual(Match.held, combine(.is_group, &.{ all_held, absent }).status);
}

test "conjunction needs one necessary positive fact and disjunction needs all" {
    const first: Result = .{ .status = .{ .absent = 2 }, .rank = .{ .class = 1 } };
    const second: Result = .{ .status = .{ .absent = 4 }, .rank = .{ .class = 1 } };
    const opaque_valid: Result = .{ .status = .held, .rank = null };
    try expectAbsent(combine(.is_group, &.{ first, second }), 6);
    try expectAbsent(combine(.and_compound, &.{ first, second }), 2);
    try expectAbsent(combine(.and_compound, &.{ opaque_valid, second }), 4);
    try std.testing.expectEqual(Match.held, combine(.is_group, &.{ opaque_valid, second }).status);
    // Mutation witness: previously absent leaves may now match; not proved.
    try std.testing.expectEqual(Match.may_match, combine(.and_compound, &.{ .{}, .{} }).status);
}

test "bounded arms and saturated specificity never promote parse certainty" {
    var arms: [17]Result = undefined;
    @memset(&arms, .{});
    const held = combine(.strict_list, &arms);
    try std.testing.expectEqual(Syntax.uncertain, held.syntax);
    try std.testing.expectEqual(Match.held, held.status);
    try std.testing.expectEqual(@as(?Rank, null), combine(.and_compound,
        &.{ .{ .rank = .{ .id = 255 } }, .{ .rank = .{ .id = 1 } } }).rank);
}


test "a strict list never lets an unmatched arm raise the matching arm's rank" {
    const unmatched: Result = .{ .status = .{ .absent = 1 }, .rank = .{ .id = 1 } };
    const matched: Result = .{ .rank = .{ .class = 1 } };
    const arms = [2]Result{ unmatched, matched };
    const strict = combine(.strict_list, &arms);
    try std.testing.expectEqual(Match.may_match, strict.status);
    try std.testing.expectEqual(@as(?Rank, null), strict.rank);
    try std.testing.expectEqual(Rank{ .class = 1 }, arms[1].rank.?);
    try std.testing.expectEqual(Rank{ .id = 1 }, combine(.is_group, &arms).rank.?);
}

test "all-invalid forgiving arms make a valid no-match group, not an invalid rule" {
    const invalid: Result = .{ .syntax = .invalid, .status = .held, .rank = null };
    try expectAbsent(combine(.is_group, &.{ invalid, invalid }), 0);
    try expectAbsent(combine(.where_group, &.{ invalid, invalid }), 0);
    try std.testing.expectEqual(Syntax.invalid, combine(.strict_list, &.{ invalid, invalid }).syntax);
}
