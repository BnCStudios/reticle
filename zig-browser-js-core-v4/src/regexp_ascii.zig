//! Bounded, ASCII-only RegExp search kernel. The accepted grammar is
//! disjunction, concatenation, ordinary parenthesized grouping and printable
//! literal characters. The same acyclic graph supports boolean membership
//! and ordered spans. RegExpExec and JS observable state are separate.
const std = @import("std");
const ordered = @import("regexp_ascii_span.zig");

pub const Error = error{
    UnsupportedPattern,
    InvalidPattern,
    UnsupportedFlags,
    UnsupportedSubject,
    PatternLimit,
    NestingLimit,
    WorkLimit,
};

// These component-local caps do not adjust the source, token or work limits
// of the caller. One node per literal, "|" or group delimiter, plus accept.
pub const max_pattern_bytes = 255;
pub const max_group_depth = 32;
pub const max_captures = max_pattern_bytes / 2;
const node_capacity = max_pattern_bytes + 1;
const Id = u8;
const CaptureId = u8;
const Set = std.StaticBitSet(node_capacity);

pub const Span = ordered.Span;
pub const Match = ordered.Match(max_captures);

const Node = union(enum) {
    accept,
    literal: struct { byte: u8, next: Id },
    choice: struct { left: Id, right: Id },
    capture: struct { group: CaptureId, entry: bool, next: Id },
};

pub const Program = struct {
    nodes: [node_capacity]Node,
    count: usize,
    start: Id,
    ignore_case: bool,
    capture_count: usize,
    max_width: usize,

    /// First viable start, then first viable branch in source order.
    /// Captures are byte ranges, which equal UTF-16 indices in this domain.
    pub fn findMatch(self: *const Program, input: []const u8, work: *usize) Error!?Match {
        try validateInput(input, work);
        return ordered.find(Match, Set, max_pattern_bytes, Error, spend, canonical, self, input, work);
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
            const byte: ?u8 = if (offset < input.len) canonical(input[offset], self.ignore_case) else null;
            var next = Set.empty;

            // Every edge targets a lower ID. Thus one descending pass
            // obtains the epsilon closure without recursion or a worklist.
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

fn acceptsByte(c: u8) bool {
    if (!std.ascii.isPrint(c)) return false;
    return switch (c) {
        // Group/subexpression syntax handled by the parser itself.
        '(', ')', '|' => true,
        // Other metacharacters, delimiter, escapes, and legacy constructs
        // are not silently reinterpreted as literal bytes.
        '^', '$', '\\', '.', '*', '+', '?', '[', ']', '{', '}', '/' => false,
        else => true,
    };
}

/// Compile raw literal body bytes (no slash delimiters) and raw flags.
/// Pre-classify bytes so e.g. an escaped ")" is not a spurious group error.
pub fn compile(pattern: []const u8, flags: []const u8) Error!Program {
    const ignore_case = switch (flags.len) {
        0 => false,
        1 => if (flags[0] == 'i') true else return error.UnsupportedFlags,
        else => return error.UnsupportedFlags,
    };
    if (pattern.len > max_pattern_bytes) return error.PatternLimit;
    for (pattern) |byte| if (!acceptsByte(byte)) return error.UnsupportedPattern;
    const shape = try captureShape(pattern);

    var parser: Parser = .{
        .pattern = pattern,
        .at = pattern.len,
        .closing_captures = &shape.closing_captures,
        .program = .{
            .nodes = undefined,
            .count = 0,
            .start = undefined,
            .ignore_case = ignore_case,
            .capture_count = shape.capture_count,
            .max_width = shape.max_width,
        },
    };
    const accept = try parser.emit(.accept);
    parser.program.start = try parser.disjunction(accept, 0);
    if (parser.at != 0) return error.InvalidPattern;
    return parser.program;
}

const Shape = struct {
    closing_captures: [max_pattern_bytes]CaptureId = undefined,
    capture_count: usize = 0,
    max_width: usize = 0,
};

fn captureShape(pattern: []const u8) Error!Shape {
    var shape: Shape = .{};
    var open: [max_group_depth]CaptureId = undefined;
    var depth: usize = 0;
    for (pattern, 0..) |byte, i| {
        switch (byte) {
            '(' => {
                if (depth == open.len) return error.NestingLimit;
                if (shape.capture_count == max_captures) return error.PatternLimit;
                open[depth] = @intCast(shape.capture_count);
                shape.capture_count += 1;
                depth += 1;
            },
            ')' => {
                if (depth == 0) return error.InvalidPattern;
                depth -= 1;
                shape.closing_captures[i] = open[depth];
            },
            '|' => {},
            else => shape.max_width += 1,
        }
    }
    if (depth != 0) return error.InvalidPattern;
    return shape;
}

const Parser = struct {
    pattern: []const u8,
    at: usize,
    closing_captures: *const [max_pattern_bytes]CaptureId,
    program: Program,

    fn previous(self: *const Parser) ?u8 {
        return if (self.at == 0) null else self.pattern[self.at - 1];
    }

    fn emit(self: *Parser, node: Node) Error!Id {
        const at = self.program.count;
        if (at == self.program.nodes.len) return error.PatternLimit;
        const id: Id = @intCast(at);
        self.program.nodes[at] = node;
        self.program.count += 1;
        return id;
    }

    // Compile from right to left carrying the already-built continuation.
    // Both branches share that same continuation; no instruction patching
    // or dynamic allocation. Capture edges do not consume input.
    fn disjunction(self: *Parser, continuation: Id, depth: usize) Error!Id {
        var right = try self.sequence(continuation, depth);
        while (self.previous() == '|') {
            self.at -= 1;
            const left = try self.sequence(continuation, depth);
            right = try self.emit(.{ .choice = .{ .left = left, .right = right } });
        }
        return right;
    }

    fn sequence(self: *Parser, continuation: Id, depth: usize) Error!Id {
        var current = continuation;
        while (self.previous()) |c| {
            switch (c) {
                '(', '|' => break,
                ')' => {
                    if (depth == max_group_depth) return error.NestingLimit;
                    self.at -= 1;
                    const group = self.closing_captures[self.at];
                    const leave = try self.emit(.{ .capture = .{ .group = group, .entry = false, .next = current } });
                    const inner = try self.disjunction(leave, depth + 1);
                    if (self.previous() != '(') return error.InvalidPattern;
                    self.at -= 1;
                    current = try self.emit(.{ .capture = .{ .group = group, .entry = true, .next = inner } });
                },
                else => {
                    self.at -= 1;
                    current = try self.emit(.{ .literal = .{
                        .byte = canonical(c, self.program.ignore_case),
                        .next = current,
                    } });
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
