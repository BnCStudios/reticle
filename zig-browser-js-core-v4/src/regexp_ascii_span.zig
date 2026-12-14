//! Ordered observation over the ASCII compiler's byte-row graph. Epsilon
//! edges descend; repeat self-edges consume exactly one code unit.
//! Viability is independent of captures;
//! reconstructing one successful path then records captures in source order.
const std = @import("std");
const atoms = @import("regexp_ascii_atoms.zig");
const assertions = @import("regexp_ascii_assertion.zig");

pub const Span = struct { start: usize, end: usize };

/// Absolute UTF-16 unit offsets in the admitted ASCII subject domain.
pub const Search = struct {
    start: usize = 0,
    anchored: bool = false,

    fn permits(self: Search, position: usize) bool {
        return !self.anchored or position == self.start;
    }
};

pub fn Match(comptime capacity: usize) type {
    return struct {
        overall: Span,
        capture_count: usize,
        captures: [capacity]?Span = @splat(null),
    };
}

/// All epsilon edges read from this row; literal edges read the next input
/// boundary. Increasing node ID is topological order for that dependency.
fn viableAt(
    comptime Bits: type,
    comptime Fault: type,
    comptime spend: fn (*usize, usize) Fault!void,
    comptime canonical: fn (u8, bool) u8,
    graph: anytype,
    input: []const u8,
    at: usize,
    may_consume: bool,
    later: Bits,
    work: *usize,
) Fault!Bits {
    const byte: ?u8 = if (may_consume) canonical(input[at], graph.flags.ignore_case) else null;
    // A finite reconstruction window may forbid consumption at its far
    // edge. That boundary still sees the *actual* surrounding subject.
    const context: assertions.Context =
        if (graph.has_assertions) assertions.Context.at(input, at, graph.flags.multiline) else .{};
    var here = Bits.empty;
    for (graph.nodes[0..graph.count], 0..) |node, id| {
        try spend(work, 1);
        const yes = switch (node) {
            .accept => true,
            .literal => |atom| byte == atom.byte and later.isSet(atom.next),
            .dot => |continuation| if (byte) |c| atoms.dotMatches(c) and later.isSet(continuation) else false,
            .char_class => |atom| if (byte) |c| atoms.accepts(graph.masks[atom.mask], c) and later.isSet(atom.next) else false,
            .repeat => |loop| here.isSet(loop.next) or
                (atoms.consumes(loop.atom, &graph.masks, byte) and later.isSet(id)),
            .assertion => |edge| context.matches(edge.kind) and here.isSet(edge.next),
            .choice => |pair| here.isSet(pair.left) or here.isSet(pair.right),
            .capture => |edge| here.isSet(edge.next),
        };
        if (yes) here.set(id);
    }
    return here;
}

/// Nonsticky finite matching may scan later start positions. The
/// caller reconstructs just one bounded window once a start is known.
fn earliestFinite(
    comptime Bits: type,
    comptime Fault: type,
    comptime spend: fn (*usize, usize) Fault!void,
    comptime canonical: fn (u8, bool) u8,
    graph: anytype,
    input: []const u8,
    minimum: usize,
    work: *usize,
) Fault!?usize {
    var next = try viableAt(Bits, Fault, spend, canonical, graph, input, input.len, false, Bits.empty, work);
    var earliest: ?usize = null;
    if (next.isSet(graph.start)) {
        // A neutral empty path allows the earliest admissible start.
        // Any zero-width assertion instead depends on the full subject.
        if (!graph.has_assertions) return minimum;
        earliest = input.len;
    }
    var at = input.len;
    while (at > minimum) {
        at -= 1;
        next = try viableAt(Bits, Fault, spend, canonical, graph, input, at, true, next, work);
        if (next.isSet(graph.start)) earliest = at;
    }
    return earliest;
}

/// The owner has checked the entire subject's character domain before entry.
/// Search only returns ordinary endpoint/capture spans, not JS result arrays.
pub fn find(
    comptime Result: type,
    comptime Bits: type,
    comptime width_cap: usize,
    comptime Fault: type,
    comptime spend: fn (*usize, usize) Fault!void,
    comptime canonical: fn (u8, bool) u8,
    graph: anytype,
    input: []const u8,
    search: Search,
    work: *usize,
) Fault!?Result {
    const start = if (search.anchored) search.start else
        (try earliestFinite(Bits, Fault, spend, canonical, graph, input, search.start, work)) orelse return null;
    // No path consumes more than the number of consuming nodes in the graph.
    // Recompute one compact window: no source-sized table, captured history
    // queues, allocator, recursion or backtracking during matching.
    const width = @min(input.len - start, graph.max_width);
    std.debug.assert(width <= width_cap);
    var rows: [width_cap + 1]Bits = undefined;
    var offset = width;
    var next = Bits.empty;
    while (true) {
        next = try viableAt(Bits, Fault, spend, canonical, graph, input, start + offset, offset < width, next, work);
        rows[offset] = next;
        if (offset == 0) break;
        offset -= 1;
    }
    if (!rows[0].isSet(graph.start)) return null;

    var result: Result = .{ .overall = .{ .start = start, .end = start }, .capture_count = graph.capture_count };
    var id = graph.start;
    while (true) {
        std.debug.assert(offset <= width and rows[offset].isSet(id));
        try spend(work, 1);
        switch (graph.nodes[id]) {
            .accept => {
                result.overall.end = start + offset;
                return result;
            },
            .literal => |atom| {
                offset += 1;
                id = atom.next;
            },
            .dot => |continuation| {
                offset += 1;
                id = continuation;
            },
            .char_class => |atom| {
                offset += 1;
                id = atom.next;
            },
            .repeat => unreachable, // The finite path does not receive loops.
            .assertion => |edge| id = edge.next,
            .choice => |pair| {
                // Earlier alternative wins only if it can finish the full
                // continuation at this position, not merely its own prefix.
                id = if (rows[offset].isSet(pair.left)) pair.left else pair.right;
            },
            .capture => |edge| {
                const absolute = start + offset;
                if (edge.entry) {
                    result.captures[edge.group] = .{ .start = absolute, .end = absolute };
                } else if (result.captures[edge.group]) |*range| {
                    range.end = absolute;
                } else return error.InvalidPattern; // Each compiled exit has a matching entry.
                id = edge.next;
            },
        }
    }
}

/// Same fixed decoding window as the finite matcher, plus four suffix
/// checkpoints. For the ordinary VM String domain (at most 1024 bytes),
/// all interior 255-byte boundary rows fit. Bigger direct kernel inputs
/// recompute a suffix when necessary, bounded by the caller's unchanged
/// work budget. Neither input length nor path ambiguity allocates memory.
pub fn findLoop(
    comptime Result: type,
    comptime Bits: type,
    comptime width_cap: usize,
    comptime Fault: type,
    comptime spend: fn (*usize, usize) Fault!void,
    comptime canonical: fn (u8, bool) u8,
    graph: anytype,
    input: []const u8,
    search: Search,
    work: *usize,
) Fault!?Result {
    comptime std.debug.assert(width_cap != 0);
    const end_row = try viableAt(Bits, Fault, spend, canonical, graph, input, input.len, false, Bits.empty, work);
    var next = end_row;
    var checkpoints: [4]Bits = undefined;
    var earliest: ?usize = if (search.permits(input.len) and end_row.isSet(graph.start)) input.len else null;
    var at = input.len;
    while (at > search.start) {
        at -= 1;
        next = try viableAt(Bits, Fault, spend, canonical, graph, input, at, true, next, work);
        if (at != 0 and at % width_cap == 0) {
            const block = at / width_cap;
            if (block <= checkpoints.len) checkpoints[block - 1] = next;
        }
        if (search.permits(at) and next.isSet(graph.start)) earliest = at;
    }
    const start = earliest orelse return null;
    var result: Result = .{ .overall = .{ .start = start, .end = start }, .capture_count = graph.capture_count };
    var rows: [width_cap + 1]Bits = undefined;
    var lower: usize = 0;
    var upper: usize = 0;
    var loaded = false;
    var chosen = graph.start;
    at = start;
    while (true) {
        if (!loaded or (at == upper and at < input.len)) {
            lower = at - at % width_cap;
            upper = lower + @min(width_cap, input.len - lower);
            if (upper == input.len) {
                next = end_row;
            } else {
                std.debug.assert(upper != 0 and upper % width_cap == 0);
                const block = upper / width_cap;
                if (block <= checkpoints.len) {
                    next = checkpoints[block - 1];
                } else {
                    next = end_row;
                    var right = input.len;
                    while (right > upper) {
                        right -= 1;
                        next = try viableAt(Bits, Fault, spend, canonical, graph, input, right, true, next, work);
                    }
                }
            }
            rows[upper - lower] = next;
            var right = upper;
            while (right > lower) {
                right -= 1;
                next = try viableAt(Bits, Fault, spend, canonical, graph, input, right, true, next, work);
                rows[right - lower] = next;
            }
            loaded = true;
        }
        const offset = at - lower;
        std.debug.assert(at <= upper and rows[offset].isSet(chosen));
        try spend(work, 1);
        switch (graph.nodes[chosen]) {
            .accept => {
                result.overall.end = at;
                return result;
            },
            .literal => |atom| {
                at += 1;
                chosen = atom.next;
            },
            .dot => |continuation| {
                at += 1;
                chosen = continuation;
            },
            .char_class => |atom| {
                at += 1;
                chosen = atom.next;
            },
            .choice => |pair| {
                chosen = if (rows[offset].isSet(pair.left)) pair.left else pair.right;
            },
            .repeat => |loop| {
                // In source priority, prefer continuation for lazy and the
                // repeat for greedy, but only when that path can complete.
                const may_stop = rows[offset].isSet(loop.next);
                const may_take = at < input.len and atoms.consumes(
                    loop.atom,
                    &graph.masks,
                    canonical(input[at], graph.flags.ignore_case),
                ) and rows[offset + 1].isSet(chosen);
                std.debug.assert(may_stop or may_take);
                if (may_take and (loop.greedy or !may_stop)) {
                    at += 1; // This is the only route back to the same node.
                } else {
                    chosen = loop.next;
                }
            },
            .assertion => |edge| chosen = edge.next,
            .capture => |edge| {
                if (edge.entry) {
                    result.captures[edge.group] = .{ .start = at, .end = at };
                } else if (result.captures[edge.group]) |*range| {
                    range.end = at;
                } else return error.InvalidPattern;
                chosen = edge.next;
            },
        }
    }
}
