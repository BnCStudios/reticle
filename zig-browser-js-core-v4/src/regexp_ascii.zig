//! Bounded ASCII RegExp search. Epsilon edges always descend in state ID;
//! an unbounded atomic repeat has one self-edge that consumes a byte.
//! Both Boolean and ordered-span matching use this same graph.
//! RegExpExec and JS observable state are separate.
const std = @import("std");
const ordered = @import("regexp_ascii_span.zig");
const atoms = @import("regexp_ascii_atoms.zig");
const assertions = @import("regexp_ascii_assertion.zig");
const modes = @import("regexp_ascii_flags.zig");

pub const Error = atoms.Error || error{ UnsupportedFlags, UnsupportedSubject, WorkLimit };

// Existing pattern, depth, capture and graph bounds are not raised.
// Finite repeats spend this same node budget, never a source-sized backtrack stack.
pub const max_pattern_bytes = atoms.max_bytes;
pub const max_group_depth = atoms.max_depth;
pub const max_captures = atoms.max_captures;
const node_capacity = max_pattern_bytes + 1;
const Id = u8;
const CaptureId = u8;
const Set = std.StaticBitSet(node_capacity);

pub const Flags = modes.Flags;
pub const Search = ordered.Search;
pub const Span = ordered.Span;
pub const Match = ordered.Match(max_captures);

const Node = union(enum) {
    accept,
    literal: struct { byte: u8, next: Id },
    dot: Id,
    char_class: struct { mask: u8, next: Id },
    repeat: struct { atom: atoms.Atom, greedy: bool, next: Id },
    assertion: struct { kind: assertions.Kind, next: Id },
    choice: struct { left: Id, right: Id },
    capture: struct { group: CaptureId, entry: bool, next: Id },
};

pub const Program = struct {
    nodes: [node_capacity]Node,
    masks: [atoms.max_masks]atoms.Mask,
    count: usize,
    start: Id,
    flags: Flags,
    capture_count: usize,
    max_width: usize,
    has_loops: bool,
    has_assertions: bool,

    /// First viable start, then first viable branch in source order.
    /// Captures are byte ranges, which equal UTF-16 indices in this domain.
    pub fn findMatch(self: *const Program, input: []const u8, work: *usize) Error!?Match {
        return self.findMatchFrom(input, .{}, work);
    }

    /// Search the full checked subject, with an absolute start constraint.
    /// Never slice at the cursor: zero-width assertions may see its left side.
    pub fn findMatchFrom(self: *const Program, input: []const u8, search: Search, work: *usize) Error!?Match {
        try validateInput(input, work);
        if (search.start > input.len) return null;
        if (self.has_loops) return ordered.findLoop(Match, Set, max_pattern_bytes, Error, spend, canonical, self, input, search, work);
        return ordered.find(Match, Set, max_pattern_bytes, Error, spend, canonical, self, input, search, work);
    }

    /// Search the complete already-converted subject. Charge input-domain
    /// validation and every considered state against the caller's budget.
    /// Non-ASCII input is refused, even if an earlier prefix could match.
    pub fn hasMatch(self: *const Program, input: []const u8, work: *usize) Error!bool {
        try validateInput(input, work);

        var active = Set.empty;
        var offset: usize = 0;
        while (true) {
            // Also try a fresh start at each code-unit boundary, including
            // the end. That admits real unanchored and empty matches.
            active.set(self.start);
            const byte: ?u8 = if (offset < input.len) canonical(input[offset], self.flags.ignore_case) else null;
            const boundary: assertions.Context =
                if (self.has_assertions) assertions.Context.at(input, offset, self.flags.multiline) else .{};
            var next = Set.empty;

            // Every epsilon edge targets a lower ID. Repeat edges only
            // return to the same ID in the next byte row, never this row.
            var id = self.count;
            while (id > 0) {
                id -= 1;
                try spend(work, 1);
                if (!active.isSet(id)) continue;
                switch (self.nodes[id]) {
                    .accept => return true,
                    .choice => |choice| {
                        active.set(choice.left);
                        active.set(choice.right);
                    },
                    .literal => |literal| {
                        if (byte == literal.byte) next.set(literal.next);
                    },
                    .dot => |continuation| {
                        if (byte) |c| if (atoms.dotMatches(c)) next.set(continuation);
                    },
                    .char_class => |atom| {
                        if (byte) |c| if (atoms.accepts(self.masks[atom.mask], c)) next.set(atom.next);
                    },
                    .repeat => |loop| {
                        active.set(loop.next);
                        if (atoms.consumes(loop.atom, &self.masks, byte)) next.set(id);
                    },
                    .assertion => |edge| if (boundary.matches(edge.kind)) active.set(edge.next),
                    .capture => |capture| active.set(capture.next),
                }
            }
            if (byte == null) return false;
            active = next;
            offset += 1;
        }
    }
};

fn validateInput(input: []const u8, work: *usize) Error!void {
    try spend(work, input.len);
    for (input) |c| if (!std.ascii.isAscii(c)) return error.UnsupportedSubject;
}

fn spend(work: *usize, amount: usize) Error!void {
    if (amount > work.*) return error.WorkLimit;
    work.* -= amount;
}

fn canonical(c: u8, ignore_case: bool) u8 {
    return if (ignore_case) std.ascii.toLower(c) else c;
}

/// Compile printable raw pattern body bytes (no slash delimiters) and flags.
pub fn compile(pattern: []const u8, flags: []const u8) Error!Program {
    return compileImpl(pattern, flags, null);
}

/// The caller already charges linear lexing/source work. Charge only synthetic
/// graph nodes over that existing authored-byte baseline, before each emission.
pub fn compileOwned(pattern: []const u8, flags: []const u8, work: *usize) Error!Program {
    return compileImpl(pattern, flags, work);
}

fn compileImpl(pattern: []const u8, flags: []const u8, work: ?*usize) Error!Program {
    const mode = modes.decode(flags) catch return error.UnsupportedFlags;
    const scanned = try atoms.scan(pattern, mode.ignore_case);
    var parser: Parser = .{
        .tokens = scanned.tokens[0..scanned.len],
        .at = scanned.len,
        .authored_nodes = pattern.len + 1,
        .work = work,
        .program = .{
            .nodes = undefined,
            .masks = undefined,
            .count = 0,
            .start = undefined,
            .flags = mode,
            .capture_count = scanned.capture_count,
            .max_width = 0,
            .has_loops = false,
            .has_assertions = false,
        },
    };
    @memcpy(parser.program.masks[0..scanned.mask_len], scanned.masks[0..scanned.mask_len]);
    const accept = try parser.emit(.accept);
    parser.program.start = try parser.disjunction(accept, 0);
    if (parser.at != 0) return error.InvalidPattern;
    return parser.program;
}

const Parser = struct {
    tokens: []const atoms.Token,
    at: usize,
    authored_nodes: usize,
    work: ?*usize,
    program: Program,

    fn previous(self: *const Parser) ?atoms.Token {
        return if (self.at == 0) null else self.tokens[self.at - 1];
    }

    fn emit(self: *Parser, node: Node) Error!Id {
        const at = self.program.count;
        if (at == self.program.nodes.len) return error.PatternLimit;
        if (at >= self.authored_nodes) {
            if (self.work) |fuel| try spend(fuel, 1);
        }
        const id: Id = @intCast(at);
        self.program.nodes[at] = node;
        self.program.count += 1;
        return id;
    }

    fn atom(self: *Parser, value: atoms.Atom, continuation: Id) Error!Id {
        const id = try self.emit(switch (value) {
            .literal => |byte| .{ .literal = .{ .byte = canonical(byte, self.program.flags.ignore_case), .next = continuation } },
            .dot => .{ .dot = continuation },
            .class => |mask| .{ .char_class = .{ .mask = mask, .next = continuation } },
        });
        self.program.max_width += 1;
        return id;
    }

    fn term(self: *Parser, value: atoms.Term, continuation: Id) Error!Id {
        var current = continuation;
        const rep = value.repeat;
        if (rep.max) |max| {
            // Optional finite iterations still descend along both branches.
            for (0..@as(usize, max - rep.min)) |_| {
                const take = try self.atom(value.atom, current);
                current = try self.emit(.{ .choice = .{
                    .left = if (rep.greedy) take else continuation,
                    .right = if (rep.greedy) continuation else take,
                } });
            }
        } else {
            self.program.has_loops = true;
            const compiled: atoms.Atom = switch (value.atom) {
                .literal => |byte| .{ .literal = canonical(byte, self.program.flags.ignore_case) },
                else => value.atom,
            };
            // One epsilon exit to the outer continuation; retrying this
            // exact atom is only possible in the next input-byte row.
            current = try self.emit(.{ .repeat = .{
                .atom = compiled,
                .greedy = rep.greedy,
                .next = continuation,
            } });
        }
        for (0..@as(usize, rep.min)) |_| current = try self.atom(value.atom, current);
        return current;
    }

    fn disjunction(self: *Parser, continuation: Id, depth: usize) Error!Id {
        var right = try self.sequence(continuation, depth);
        while (self.previous()) |token| {
            if (token != .choice) break;
            self.at -= 1;
            const left = try self.sequence(continuation, depth);
            right = try self.emit(.{ .choice = .{ .left = left, .right = right } });
        }
        return right;
    }

    fn sequence(self: *Parser, continuation: Id, depth: usize) Error!Id {
        var current = continuation;
        while (self.previous()) |token| {
            switch (token) {
                .open, .choice => break,
                .close => |group| {
                    if (depth == max_group_depth) return error.NestingLimit;
                    self.at -= 1;
                    const leave = if (group) |id|
                        try self.emit(.{ .capture = .{ .group = id, .entry = false, .next = current } })
                    else
                        current;
                    const inner = try self.disjunction(leave, depth + 1);
                    const open = self.previous() orelse return error.InvalidPattern;
                    if (open != .open) return error.InvalidPattern;
                    self.at -= 1;
                    current = if (group) |id|
                        try self.emit(.{ .capture = .{ .group = id, .entry = true, .next = inner } })
                    else
                        inner;
                },
                .term => |value| {
                    self.at -= 1;
                    current = try self.term(value, current);
                },
                .assertion => |kind| {
                    self.at -= 1;
                    self.program.has_assertions = true;
                    current = try self.emit(.{ .assertion = .{ .kind = kind, .next = current } });
                },
            }
        }
        return current;
    }
};

test {
    _ = @import("regexp_ascii_test.zig");
    _ = @import("regexp_ascii_span_test.zig");
}
