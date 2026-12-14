//! Fragment-local preserved whitespace, independent of the body's CSS.
//! Only an ordinary canonical parser text node carrying its own complete
//! lines, with no neighboring inline contents, can borrow a body strut.
const std = @import("std");
const dom = @import("dom");
const cascade = @import("cascade");

pub const Run = struct {
    source: u16,
    lines: usize,

    pub const Mode = enum { preserve, collapse_at_breaks };

    pub fn mode(run: Run, source: usize, body: ?cascade.WhiteSpace, fragment: ?cascade.WhiteSpace) ?Mode {
        if (source != run.source or (body orelse .normal) != .normal) return null;
        return switch (fragment orelse .normal) {
            .pre => .preserve,
            .pre_line => .collapse_at_breaks,
            else => null,
        };
    }

    fn sameCollapsedSegment(source: []const u8, output: []const u8) bool {
        var words = std.mem.tokenizeScalar(u8, source, ' ');
        var at: usize = 0;
        while (words.next()) |word| {
            if (at != 0) {
                if (at == output.len or output[at] != ' ') return false;
                at += 1;
            }
            if (!std.mem.startsWith(u8, output[at..], word)) return false;
            at += word.len;
        }
        return at != 0 and at == output.len;
    }

    /// Independently prove the committed line segmentation against the
    /// canonical DOM bytes. The existing normalizer and layout do all
    /// painting work; this does not synthesize, fit or round candidate ink.
    pub fn matchesCommittedSegments(run: Run, whitespace: Mode, original: []const u8, label: []const u8, lines: anytype) bool {
        if (lines.len != run.lines) return false;
        var source = std.mem.splitScalar(u8, original, '\n');
        var start: usize = 0;
        for (lines) |line| {
            const text = source.next() orelse return false;
            const end = std.mem.indexOfScalarPos(u8, label, start, '\n') orelse label.len;
            if (end <= start or line.byte_start != start or line.byte_end != end) return false;
            const output = label[start..end];
            if (!(switch (whitespace) {
                .preserve => std.mem.eql(u8, text, output),
                .collapse_at_breaks => sameCollapsedSegment(text, output),
            })) return false;
            start = end + @as(usize, @intFromBool(end < label.len));
        }
        return start == label.len and source.next() == null;
    }

    pub fn ignoresFollowingBodyWhitespace(run: Run, at: usize, node: dom.Node, body: u16, body_mode: ?cascade.WhiteSpace) bool {
        if (at <= run.source or node.parent != body or node.kind != .text or (body_mode orelse .normal) != .normal) return false;
        for (node.value) |byte| if (!isCollapsibleSpace(byte)) return false;
        return true;
    }
};

fn isCollapsibleSpace(byte: u8) bool {
    return switch (byte) {
        ' ', '\t', '\n', '\r', '\x0c' => true,
        else => false,
    };
}

fn lineCount(text: []const u8) ?usize {
    var lines: usize = 1;
    var has_ink = false;
    for (text) |byte| switch (byte) {
        '\n' => {
            if (!has_ink) return null;
            lines += 1;
            has_ink = false;
        },
        ' ' => {},
        '!'...'~' => has_ink = true,
        // HTML already normalized CR/CRLF. Values outside the measured
        // printable ASCII subset need their own line metrics proof.
        else => return null,
    };
    return if (lines > 1 and has_ink) lines else null;
}

pub fn bind(doc: dom.Document, wrapper: u16) ?Run {
    var result: ?Run = null;
    for (doc.nodes, 0..) |node, at| {
        if (node.parent != wrapper) continue;
        if (node.kind != .text or result != null) return null;
        result = .{
            .source = std.math.cast(u16, at) orelse return null,
            .lines = lineCount(node.value) orelse return null,
        };
    }
    return result;
}

test "recovered fragment white space binds whole mandatory segments and no adjacent inline participants" {
    var nodes = [_]dom.Node{
        .{ .kind = .element, .parent = null, .value = "body" },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .text, .parent = 1, .value = "A  B\n C D\nE" },
        .{ .kind = .text, .parent = 0, .value = "\n  " },
    };
    const doc: dom.Document = .{ .nodes = &nodes };
    const actual = bind(doc, 1).?;
    try std.testing.expectEqualDeep(Run{ .source = 2, .lines = 3 }, actual);
    try std.testing.expectEqual(@as(?Run.Mode, .preserve), actual.mode(2, .normal, .pre));
    try std.testing.expectEqual(@as(?Run.Mode, .collapse_at_breaks), actual.mode(2, .normal, .pre_line));
    try std.testing.expect(actual.mode(2, .pre, .pre) == null);
    try std.testing.expect(actual.mode(2, .normal, .pre_wrap) == null);
    try std.testing.expect(actual.mode(3, .normal, .pre) == null);
    const ranges = [_]struct { byte_start: usize, byte_end: usize }{
        .{ .byte_start = 0, .byte_end = 4 },
        .{ .byte_start = 5, .byte_end = 9 },
        .{ .byte_start = 10, .byte_end = 11 },
    };
    try std.testing.expect(actual.matchesCommittedSegments(.preserve, nodes[2].value, nodes[2].value, &ranges));
    try std.testing.expect(!actual.matchesCommittedSegments(.preserve, nodes[2].value, "A B\nC D\nE", &ranges));
    const collapsed = [_]struct { byte_start: usize, byte_end: usize }{
        .{ .byte_start = 0, .byte_end = 3 },
        .{ .byte_start = 4, .byte_end = 7 },
        .{ .byte_start = 8, .byte_end = 9 },
    };
    try std.testing.expect(actual.matchesCommittedSegments(.collapse_at_breaks, nodes[2].value, "A B\nC D\nE", &collapsed));
    try std.testing.expect(!actual.matchesCommittedSegments(.collapse_at_breaks, nodes[2].value, "A B\nC X\nE", &collapsed));
    try std.testing.expect(!actual.matchesCommittedSegments(.collapse_at_breaks, nodes[2].value, nodes[2].value, &ranges));
    var trims_leading_content = ranges;
    trims_leading_content[1].byte_start += 1;
    try std.testing.expect(!actual.matchesCommittedSegments(.preserve, nodes[2].value, nodes[2].value, &trims_leading_content));
    try std.testing.expect(actual.ignoresFollowingBodyWhitespace(3, nodes[3], 0, .normal));
    try std.testing.expect(!actual.ignoresFollowingBodyWhitespace(3, nodes[3], 0, .pre));
    nodes[3].value = " adjacent text";
    try std.testing.expect(!actual.ignoresFollowingBodyWhitespace(3, nodes[3], 0, .normal));
    nodes[3].parent = 1;
    try std.testing.expect(bind(doc, 1) == null);
    nodes[3].parent = 0;
    for ([_][]const u8{ "single", "\nfirst\nsecond", "A\n\nB", "A\nB\n", "A\tB\nC", "A\n\xC3\xA9" }) |text| {
        nodes[2].value = text;
        try std.testing.expect(bind(doc, 1) == null);
    }
}
