//! Ordered observation over the ASCII compiler's acyclic graph. All edges
//! point to a lower node. Viability is independent of captures;
//! reconstructing one successful path then records captures in source order.
const std = @import("std");
const atoms = @import("regexp_ascii_atoms.zig");

pub const Span = struct { start: usize, end: usize };

pub fn Match(comptime capacity: usize) type {
    return struct {
        overall: Span,
        capture_count: usize,
        captures: [capacity]?Span = @splat(null),
    };
}

/// All epsilon edges read from this row; literal edges read the next input
/// boundary. Increasing node ID is topological order for that dependency.
fn viable(
    comptime Bits: type,
    comptime Fault: type,
    comptime spend: fn (*usize, usize) Fault!void,
    graph: anytype,
    byte: ?u8,
    later: Bits,
    work: *usize,
) Fault!Bits {
    var here = Bits.empty;
    for (graph.nodes[0..graph.count], 0..) |node, id| {
        try spend(work, 1);
        const yes = switch (node) {
            .accept => true,
            .literal => |atom| byte == atom.byte and later.isSet(atom.next),
            .dot => |continuation| if (byte) |c| atoms.dotMatches(c) and later.isSet(continuation) else false,
            .char_class => |atom| if (byte) |c| atoms.accepts(graph.masks[atom.mask], c) and later.isSet(atom.next) else false,
            .choice => |pair| here.isSet(pair.left) or here.isSet(pair.right),
            .capture => |edge| here.isSet(edge.next),
        };
        if (yes) here.set(id);
    }
    return here;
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
    work: *usize,
) Fault!?Result {
    var next = try viable(Bits, Fault, spend, graph, null, Bits.empty, work);
    // If a path matches the empty suffix, it matches at position zero
    // too. Reconstruction still checks earlier consuming alternatives.
    var earliest: ?usize = if (next.isSet(graph.start)) 0 else null;
    if (earliest == null) {
        var at = input.len;
        while (at > 0) {
            at -= 1;
            const byte = canonical(input[at], graph.ignore_case);
            next = try viable(Bits, Fault, spend, graph, byte, next, work);
            if (next.isSet(graph.start)) earliest = at;
        }
    }
    const start = earliest orelse return null;

    // No path consumes more than the number of consuming nodes in the graph.
    // Recompute one compact window: no source-sized table, captured history
    // queues, allocator, recursion or backtracking during matching.
    const width = @min(input.len - start, graph.max_width);
    std.debug.assert(width <= width_cap);
    var rows: [width_cap + 1]Bits = undefined;
    var offset = width;
    next = Bits.empty;
    while (true) {
        const byte: ?u8 = if (offset < width) canonical(input[start + offset], graph.ignore_case) else null;
        next = try viable(Bits, Fault, spend, graph, byte, next, work);
        rows[offset] = next;
        if (offset == 0) break;
        offset -= 1;
    }
    std.debug.assert(rows[0].isSet(graph.start));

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
