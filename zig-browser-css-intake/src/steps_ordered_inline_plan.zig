//! Keep real normalized sources and separately bound native shape runs.
//! No final layout identity, paint, action, CSS authority, or glyph offsets
//! are created here. Consecutive body source pieces may share shaping.
const std = @import("std");
const dom = @import("dom");
const collect = @import("mixed_collect.zig");
const tape = @import("measured_inline_tape.zig");
pub const held = error.UnprovedOrderedInlinePlan;

pub const Typeface = enum { body_face, code_face, ua_emphasis_face };
pub const Shape = struct {
    face: u32,
    size: f64,
    family: Typeface,
    metrics: tape.Metrics,
};
pub const Reader = struct {
    ctx: *const anyopaque,
    at: *const fn (*const anyopaque, tape.Span, []const u8) ?Shape,
};
pub const Span = struct {
    start: u16,
    end: u16,
    kind: tape.Kind,
    element: u16,
    face: Shape,
};
pub const Origin = struct {
    source: ?u16,
    element: u16,
    shape: u8,
    kind: tape.Kind,
    start: u16,
    end: u16,
};

pub const Plan = struct {
    member: u16,
    paragraph: u16,
    heading: u16,
    width_64: u32,
    bytes: [tape.max_text]u8 = undefined,
    len: usize = 0,
    shapes: [tape.max_runs]Span = undefined,
    shape_count: usize = 0,
    origins: [tape.max_runs]Origin = undefined,
    origin_count: usize = 0,
    painted_fragment_count: usize = 0,

    /// A future normal consumer must compare the exact paragraph source
    /// and the same authored width and normalized text, not similarly
    /// printed chars from another code/emphasis owner.
    pub fn checkLabel(p: *const Plan, member: u16, paragraph: u16, width_64: u32, text: []const u8) !void {
        if (p.member != member or p.paragraph != paragraph or p.width_64 != width_64 or
            !std.mem.eql(u8, p.bytes[0..p.len], text))
            return held;
    }

    /// Equal visible text is not authority to replace the real source
    /// tape, fold pseudo fragments into authored text, or relabel spans.
    pub fn checkOrigins(p: *const Plan, published: []const Origin) !void {
        if (published.len != p.origin_count) return held;
        for (published, p.origins[0..p.origin_count]) |a, b| {
            if (!std.meta.eql(a, b)) return held;
        }
    }
};

fn expectedFamily(role: tape.Kind) Typeface {
    return switch (role) {
        .body => .body_face,
        .emphasis => .ua_emphasis_face,
        .code, .code_before, .code_after => .code_face,
    };
}

fn exact(s: Shape, kind: tape.Kind) bool {
    return s.face != 0 and s.family == expectedFamily(kind) and std.math.isFinite(s.size) and s.size > 0 and
        s.metrics.width != 0 and s.metrics.above <= 4096 and s.metrics.below <= 4096 and s.metrics.above + s.metrics.below != 0;
}

fn nodeFits(doc: dom.Document, p: u16, o: collect.Origin) bool {
    if (o.element >= doc.nodes.len) return false;
    if (o.kind == .body) {
        const s = o.source orelse return false;
        return o.element == p and s < doc.nodes.len and doc.nodes[s].kind == .text and doc.nodes[s].parent == p;
    }
    if (doc.nodes[o.element].kind != .element or doc.nodes[o.element].parent != p) return false;
    const tag = if (o.kind == .emphasis) "em" else "code";
    if (!dom.eq(doc.nodes[o.element].value, tag)) return false;
    if (o.kind == .code_before or o.kind == .code_after) return o.source == null;
    const s = o.source orelse return false;
    return s > o.element and s < doc.nodes.len and doc.nodes[s].kind == .text and doc.nodes[s].parent == o.element;
}

pub noinline fn capture(out: *Plan, doc: dom.Document, member: u16, heading: u16, paragraph: u16, offer: u32, authored: *const collect.Tape, origins: *const collect.Origins, measured: *const tape.Result, reader: Reader) !void {
    if (offer == 0 or paragraph >= doc.nodes.len or heading >= paragraph or member >= heading or
        doc.nodes[heading].parent != member or doc.nodes[paragraph].kind != .element or
        !dom.eq(doc.nodes[paragraph].value, "p") or !dom.eq(doc.nodes[heading].value, "h4") or
        authored.len == 0 or authored.len > tape.max_runs or !origins.usable or origins.n > tape.max_runs or
        measured.line_count == 0 or measured.line_count > measured.lines.len or measured.fragment_count == 0 or
        measured.fragment_count > measured.fragments.len)
        return held;
    const parent = doc.nodes[paragraph].parent orelse return held;
    if (parent >= paragraph or doc.nodes[parent].parent != member) return held;
    out.* = .{ .member = member, .paragraph = paragraph, .heading = heading, .width_64 = offer };
    for (authored.spans[0..authored.len], 0..) |s, i| {
        if (s.bytes.len == 0 or s.bytes.len > out.bytes.len - out.len or
            (i != 0 and s.source < authored.spans[i - 1].source)) return held;
        const start = out.len;
        @memcpy(out.bytes[start..][0..s.bytes.len], s.bytes);
        out.len += s.bytes.len;
        const shaped = reader.at(reader.ctx, s, s.bytes) orelse return held;
        if (!exact(shaped, s.kind)) return held;
        out.shapes[i] = .{
            .start = @intCast(start),
            .end = @intCast(out.len),
            .kind = s.kind,
            .element = if (s.kind == .body) paragraph else s.source,
            .face = shaped,
        };
    }
    out.shape_count = authored.len;
    var cross: usize = 0;
    var cursor: usize = 0;
    var last_owner: ?u16 = null;
    for (origins.entries[0..origins.n]) |o| {
        if (!nodeFits(doc, paragraph, o) or o.start > o.end or o.shape < cross or o.shape > authored.len)
            return held;
        const order = if (o.kind == .body) o.source.? else o.element;
        if (last_owner != null and order < last_owner.?) return held;
        last_owner = order;
        // One genuinely discarded final body run has no normalized
        // offsets or glyphs. It cannot own any fragment in this plan.
        if (o.shape == authored.len) {
            if (o.kind != .body or o.start != 0 or o.end != 0) return held;
            continue;
        }
        if (o.shape != cross) {
            if (cursor != authored.spans[cross].bytes.len or o.shape != cross + 1) return held;
            cross = o.shape;
            cursor = 0;
        }
        const bound = out.shapes[o.shape];
        if (bound.kind != o.kind or bound.element != o.element or o.start != cursor or
            o.end > bound.end - bound.start) return held;
        cursor = o.end;
        if (o.start == o.end) continue; // real author bytes collapsed away, not a run
        out.origins[out.origin_count] = .{
            .source = o.source,
            .element = o.element,
            .shape = @intCast(o.shape),
            .kind = o.kind,
            .start = bound.start + @as(u16, @intCast(o.start)),
            .end = bound.start + @as(u16, @intCast(o.end)),
        };
        out.origin_count += 1;
    }
    if (cross + 1 != out.shape_count or cursor != authored.spans[cross].bytes.len) return held;
    // The original line solver chose these exact shaped slices. Padding
    // spaces between lines aren't relabeled as an adjacent origin.
    for (measured.fragments[0..measured.fragment_count]) |f| {
        if (f.ordinal >= out.shape_count) return held;
        const s = authored.spans[f.ordinal];
        const whole = out.shapes[f.ordinal];
        if (f.source != s.source or f.kind != s.kind or f.start >= f.end or f.end > s.bytes.len) return held;
        const actual = reader.at(reader.ctx, s, s.bytes[f.start..f.end]) orelse return held;
        if (!exact(actual, s.kind) or actual.family != whole.face.family or actual.face != whole.face.face or
            actual.size != whole.face.size or actual.metrics.width != f.width) return held;
    }
    out.painted_fragment_count = measured.fragment_count;
}

const ReaderTest = struct {
    doc: dom.Document,
    replace_emphasis: bool = false,

    fn code(raw: *const anyopaque, i: u16) !collect.Source {
        const f: *const ReaderTest = @ptrCast(@alignCast(raw));
        const child = @as(usize, i) + 1;
        if (child >= f.doc.nodes.len or f.doc.nodes[child].parent != i) return held;
        return .{ .node = i, .before = '[', .body = f.doc.nodes[child].value, .after = ']' };
    }

    fn emphasis(_: *const anyopaque, _: u16) !void {}

    fn cast(raw: *const anyopaque, span: tape.Span, bytes: []const u8) ?Shape {
        const fixture: *const ReaderTest = @ptrCast(@alignCast(raw));
        const kind = expectedFamily(span.kind);
        const advance: u32 = if (kind == .body_face) 6 else if (kind == .code_face) 7 else 8;
        return .{
            .face = switch (kind) {
                .body_face => 11,
                .code_face => 15,
                .ua_emphasis_face => 17,
            },
            .size = if (kind == .code_face) 14 else 16,
            .family = if (fixture.replace_emphasis and kind == .ua_emphasis_face) .body_face else kind,
            .metrics = .{ .width = @as(u32, @intCast(bytes.len)) * advance * 64, .above = 14 * 64, .below = 4 * 64 },
        };
    }

    fn width(raw: *const anyopaque, span: tape.Span, bytes: []const u8) ?tape.Metrics {
        return (cast(raw, span, bytes) orelse return null).metrics;
    }
};

test "authored two-code and code-emphasis keep actual node bytes and pseudo roles independently of face" {
    const a = std.testing.allocator;
    var pool = std.heap.ArenaAllocator.init(a);
    defer pool.deinit();
    const input = "<section><h4>Title</h4><div><p>Use <code>run</code> and <code>test</code>.</p></div></section>" ++
        "<section><h4>Title</h4><div><p>Try <code>go</code> <em>right now</em>.</p></div></section>";
    const doc = try dom.parse(a, input, .{});
    defer doc.deinit(a);
    var found: usize = 0;
    for (doc.nodes, 0..) |p, i| {
        if (p.kind != .element or !dom.eq(p.value, "p")) continue;
        found += 1;
        const wrapper = p.parent.?;
        const member = doc.nodes[wrapper].parent.?;
        const heading = member + 1;
        var fixture: ReaderTest = .{ .doc = doc };
        const shape: Reader = .{ .ctx = &fixture, .at = ReaderTest.cast };
        const css: collect.Css = .{ .ctx = &fixture, .code = ReaderTest.code, .emphasis = ReaderTest.emphasis };
        var origins: collect.Origins = .{};
        const original = try collect.collectWithOrigins(pool.allocator(), doc, @intCast(i), css, &origins);
        const lines = try tape.format(original.spans[0..original.len], 106 * 64, .{ .width = 1, .above = 14 * 64, .below = 4 * 64 }, .{ .ctx = &fixture, .at = ReaderTest.width });
        var out: Plan = undefined;
        try capture(&out, doc, member, heading, @intCast(i), 106 * 64, &original, &origins, &lines, shape);
        const normalized = if (found == 1) "Use [run] and [test]." else "Try [go] right now.";
        try out.checkLabel(member, @intCast(i), 106 * 64, normalized);
        var origin_copy: [tape.max_runs]Origin = undefined;
        const final_sources = origin_copy[0..out.origin_count];
        @memcpy(final_sources, out.origins[0..out.origin_count]);
        try out.checkOrigins(final_sources);
        final_sources[0].source = null;
        try std.testing.expectError(held, out.checkOrigins(final_sources));
        try std.testing.expectError(held, out.checkLabel(member, @intCast(i), 105 * 64, normalized));
        var code_count: usize = 0;
        var emph_count: usize = 0;
        var first_code: ?u16 = null;
        for (out.origins[0..out.origin_count]) |o| switch (o.kind) {
            .code_before, .code_after => try std.testing.expect(o.source == null),
            .code => {
                if (first_code) |existing| try std.testing.expect(existing != o.element) else first_code = o.element;
                try std.testing.expectEqual(o.element, doc.nodes[o.source.?].parent.?);
                try std.testing.expectEqualSlices(u8, doc.nodes[o.source.?].value, out.bytes[o.start..o.end]);
                try std.testing.expectEqual(@as(u32, 15), out.shapes[o.shape].face.face);
                code_count += 1;
            },
            .emphasis => {
                try std.testing.expectEqual(@as(u32, 17), out.shapes[o.shape].face.face);
                emph_count += 1;
            },
            .body => try std.testing.expectEqual(@as(u16, @intCast(i)), doc.nodes[o.source.?].parent.?),
        };
        try std.testing.expectEqual(@as(usize, if (found == 1) 2 else 1), code_count);
        try std.testing.expectEqual(@as(usize, if (found == 1) 0 else 1), emph_count);
        if (emph_count != 0) {
            fixture.replace_emphasis = true;
            try std.testing.expectError(held, capture(&out, doc, member, heading, @intCast(i), 106 * 64, &original, &origins, &lines, shape));
        }
    }
    try std.testing.expectEqual(@as(usize, 2), found);
}
