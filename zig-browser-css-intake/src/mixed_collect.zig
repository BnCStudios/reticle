//! Adapter from real paragraph DOM owners to a measured inline tape. CSS
//! resolution and generated-content verification stay with their existing
//! owner. The arena borrows committed normalized labels for query only.
const std = @import("std");
const dom = @import("dom");
const t = @import("measured_inline_tape.zig");
pub const Source = struct { node: u16, before: u8, body: []const u8, after: u8 };
pub const Css = struct {
    ctx: *const anyopaque,
    code: *const fn (*const anyopaque, u16) anyerror!Source,
    emphasis: *const fn (*const anyopaque, u16) anyerror!void,
};
pub const Tape = struct {
    spans: [t.max_runs]t.Span = undefined,
    len: usize = 0,
    fn append(self: *Tape, s: t.Span) !void {
        if (self.len == self.spans.len or s.bytes.len == 0) return error.UnprovedMixedOwner;
        self.spans[self.len] = s;
        self.len += 1;
    }
};
/// Distinct author origins without changing the existing *shaping* spans.
/// A collapsed duplicate space is not promoted to a generated glyph.
pub const Origin = struct {
    source: ?u16, // actual text node; null only for a true CSS pseudo
    element: u16,
    kind: t.Kind,
    shape: usize,
    start: usize,
    end: usize,
};

pub const Origins = struct {
    entries: [t.max_runs]Origin = undefined,
    n: usize = 0,
    usable: bool = true,

    fn remember(book: ?*Origins, origin: Origin) void {
        const self = book orelse return;
        if (self.n == self.entries.len) {
            self.usable = false;
            return;
        }
        self.entries[self.n] = origin;
        self.n += 1;
    }

    fn finish(book: ?*Origins, out: *const Tape) void {
        const self = book orelse return;
        for (self.entries[0..self.n]) |*o| {
            if (o.shape < out.len) {
                const end = out.spans[o.shape].bytes.len;
                o.start = @min(o.start, end);
                o.end = @min(o.end, end);
            } else if (o.shape == out.len and o.kind == .body) {
                // Final discarded no-glyph run.
                o.start = 0;
                o.end = 0;
            } else self.usable = false;
        }
    }
};

const stop = error.UnprovedMixedOwner;
fn normalize(a: std.mem.Allocator, first: bool, x: []const u8) ![]const u8 {
    var buf: [t.max_text]u8 = undefined;
    if (x.len == 0 or x.len > buf.len) return stop;
    var n: usize = 0;
    for (x) |b| {
        if (b == '&') return stop;
        if (b == ' ' or b == '\t' or b == '\r' or b == '\n' or b == 0x0c) {
            if ((n == 0 and first) or (n > 0 and buf[n - 1] == ' ')) continue;
            buf[n] = ' ';
        } else buf[n] = b;
        n += 1;
    }
    return a.dupe(u8, buf[0..n]);
}
fn actualTextNode(doc: dom.Document, node: u16) ?u16 {
    var found: ?u16 = null;
    for (doc.nodes[@as(usize, node) + 1 ..], @as(usize, node) + 1..) |it, i| {
        const p = it.parent orelse break;
        if (p < node) break;
        if (p != node) continue;
        if (it.kind != .text or found != null) return null;
        found = std.math.cast(u16, i) orelse return null;
    }
    return found;
}

fn actualText(doc: dom.Document, node: u16) ![]const u8 {
    var found: ?[]const u8 = null;
    for (doc.nodes[@as(usize, node) + 1 ..]) |it| {
        const p = it.parent orelse break;
        if (p < node) break;
        if (p != node) continue;
        if (it.kind != .text or found != null) return stop;
        found = it.value;
    }
    return found orelse stop;
}

pub fn collect(allocator: std.mem.Allocator, doc: dom.Document, paragraph: u16, css: Css) !Tape {
    return collectWithOrigins(allocator, doc, paragraph, css, null);
}

pub fn collectWithOrigins(allocator: std.mem.Allocator, doc: dom.Document, paragraph: u16, css: Css, origins: ?*Origins) !Tape {
    if (origins) |o| o.* = .{};
    if (paragraph >= doc.nodes.len or doc.nodes[paragraph].kind != .element or !dom.eq(doc.nodes[paragraph].value, "p")) return stop;
    var out: Tape = .{};
    for (doc.nodes[@as(usize, paragraph) + 1 ..], @as(usize, paragraph) + 1..) |child, i| {
        const p = child.parent orelse break;
        if (p < paragraph) break;
        if (p != paragraph) continue;
        if (i > std.math.maxInt(u16)) return stop;
        const id: u16 = @intCast(i);
        if (child.kind == .text) {
            const bytes = try normalize(allocator, out.len == 0, child.value);
            if (bytes.len == 0) continue;
            if (out.len != 0 and out.spans[out.len - 1].kind == .body) {
                const prior = &out.spans[out.len - 1];
                const skip: usize = @intFromBool(prior.bytes[prior.bytes.len - 1] == ' ' and bytes[0] == ' ');
                const start = prior.bytes.len;
                prior.bytes = try std.mem.concat(allocator, u8, &.{ prior.bytes, bytes[skip..] });
                Origins.remember(origins, .{ .source = id, .element = paragraph, .kind = .body, .shape = out.len - 1, .start = start, .end = prior.bytes.len });
            } else {
                Origins.remember(origins, .{ .source = id, .element = paragraph, .kind = .body, .shape = out.len, .start = 0, .end = bytes.len });
                try out.append(.{ .source = id, .kind = .body, .bytes = bytes });
            }
        } else if (child.kind != .element) {
            return stop;
        } else if (dom.eq(child.value, "code")) {
            const code = try css.code(css.ctx, id);
            if (code.node != id) return stop;
            Origins.remember(origins, .{ .source = null, .element = id, .kind = .code_before, .shape = out.len, .start = 0, .end = 1 });
            try out.append(.{ .source = id, .kind = .code_before, .bytes = try allocator.dupe(u8, &.{code.before}) });
            if (origins) |o| {
                if (actualTextNode(doc, id)) |child_text| {
                    Origins.remember(origins, .{ .source = child_text, .element = id, .kind = .code, .shape = out.len, .start = 0, .end = code.body.len });
                } else o.usable = false;
            }
            try out.append(.{ .source = id, .kind = .code, .bytes = code.body });
            Origins.remember(origins, .{ .source = null, .element = id, .kind = .code_after, .shape = out.len, .start = 0, .end = 1 });
            try out.append(.{ .source = id, .kind = .code_after, .bytes = try allocator.dupe(u8, &.{code.after}) });
        } else if (dom.eq(child.value, "em")) {
            try css.emphasis(css.ctx, id);
            const bytes = try normalize(allocator, false, try actualText(doc, id));
            if (origins) |o| {
                if (actualTextNode(doc, id)) |child_text| {
                    Origins.remember(origins, .{ .source = child_text, .element = id, .kind = .emphasis, .shape = out.len, .start = 0, .end = bytes.len });
                } else o.usable = false;
            }
            try out.append(.{ .source = id, .kind = .emphasis, .bytes = bytes });
        } else return stop;
    }
    if (out.len == 0) return stop;
    const tail = &out.spans[out.len - 1];
    if (tail.kind == .body) tail.bytes = std.mem.trimEnd(u8, tail.bytes, " ");
    if (tail.bytes.len == 0) out.len -= 1;
    if (out.len == 0) return stop;
    Origins.finish(origins, &out);
    return out;
}

const Probe = struct {
    mismatch: bool = false,

    fn code(raw: *const anyopaque, id: u16) !Source {
        const self: *const Probe = @ptrCast(@alignCast(raw));
        return .{ .node = id + @intFromBool(self.mismatch), .before = '[', .body = "run dev", .after = ']' };
    }

    fn emphasis(_: *const anyopaque, _: u16) !void {}
};

test "collector ties both generated markers and content to the same actual code node" {
    var memory = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer memory.deinit();
    const a = memory.allocator();
    const doc = try dom.parse(a, "<p>Run <code>run dev</code> and <em>wait</em>.</p>", .{});
    var probe: Probe = .{};
    const provider: Css = .{ .ctx = &probe, .code = Probe.code, .emphasis = Probe.emphasis };
    const out = try collect(a, doc, 0, provider);
    try std.testing.expectEqual(@as(usize, 7), out.len);
    try std.testing.expectEqual(t.Kind.code_before, out.spans[1].kind);
    try std.testing.expectEqual(t.Kind.code, out.spans[2].kind);
    try std.testing.expectEqual(t.Kind.code_after, out.spans[3].kind);
    for (out.spans[1..4]) |piece| try std.testing.expectEqual(@as(u16, 2), piece.source);
    try std.testing.expectEqual(t.Kind.emphasis, out.spans[5].kind);
    probe.mismatch = true;
    try std.testing.expectError(stop, collect(a, doc, 0, provider));
}
