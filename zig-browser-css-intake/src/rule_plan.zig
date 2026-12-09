//! Detached CSS structural plan for bounded, authored size @container rules.
//! Immutably binds source spans and outer layer/media context. This parser
//! does not resolve selectors, cascade layers, media, or container truth.
const std = @import("std");
const conditions = @import("container_values.zig");

pub const max_source = 1280 * 1024;
pub const max_marks = 384;
const max_depth = 8;
const max_tokens = 32;
const spaces = " \t\r\n\x0c";

pub const Failure = error{ SourceLimit, NestingLimit, MarkLimit, MalformedSource, UnprovedAtRule, UnprovedCondition, UnprovedDeclarationBody, UnprovedLayerOrder, WrongSource };

pub const Span = struct {
    start: u32,
    end: u32,

    fn at(start: usize, end: usize) Span {
        return .{ .start = @intCast(start), .end = @intCast(end) };
    }
};
pub const Id = u16;
pub const Kind = enum { qualified, layer_scope, layer_order, media_scope, container_scope };

pub const Mark = struct {
    kind: Kind,
    parent: ?Id,
    // Preorder visit number preserves authored positions (including layer
    // statements). It is not computed layer rank or selector specificity.
    order: Id,
    whole: Span,
    // Exact selector or at-rule prelude; excludes source boundary braces.
    prelude: Span,
    body: ?Span,

    pub fn requiresContextProof(self: Mark) bool {
        return self.parent != null or self.kind != .qualified;
    }

    pub fn requiresSelectorAndDeclarationProof(self: Mark) bool {
        return self.kind == .qualified;
    }
};
pub const Plan = struct {
    sha256: [32]u8,
    source_len: usize,
    count: usize = 0,
    marks: [max_marks]Mark = undefined,

    pub fn entries(self: *const Plan) []const Mark {
        return self.marks[0..self.count];
    }

    /// Rebind on every caller-owned source revision. Marks have no borrowed
    /// selectors or names, and changing one byte invalidates the entire plan.
    pub fn bind(self: *const Plan, source: []const u8) Failure!Bound {
        var digest: [32]u8 = undefined;
        if (source.len != self.source_len) return error.WrongSource;
        std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
        if (!std.mem.eql(u8, &digest, &self.sha256)) return error.WrongSource;
        return .{ .plan = self, .source = source };
    }
};
pub const Bound = struct {
    plan: *const Plan,
    // Borrowed, immutable for the duration; do not change between bind/read.
    source: []const u8,

    pub fn slice(self: Bound, span: Span) Failure![]const u8 {
        if (span.start > span.end or span.end > self.source.len) return error.WrongSource;
        return self.source[span.start..span.end];
    }

    pub fn mark(self: Bound, id: Id) Failure!Mark {
        if (id >= self.plan.count) return error.WrongSource;
        return self.plan.marks[id];
    }

    // Typed grammar; optional name borrowed from exact bound prelude only.
    pub fn query(self: Bound, id: Id) Failure!conditions.Query {
        const item = try self.mark(id);
        if (item.kind != .container_scope) return error.UnprovedCondition;
        return conditions.parse(try self.slice(item.prelude)) orelse error.UnprovedCondition;
    }
};
pub fn parseInto(source: []const u8, destination: *Plan) Failure!void {
    // No partial plan or hidden prefiltered CSS when unknown input is met.
    destination.* = try parse(source);
}
pub fn parse(source: []const u8) Failure!Plan {
    if (source.len > max_source) return error.SourceLimit;
    if (!std.unicode.utf8ValidateSlice(source) or std.mem.indexOfScalar(u8, source, 0) != null)
        return error.MalformedSource;
    var dst: Plan = .{ .sha256 = undefined, .source_len = source.len };
    std.crypto.hash.sha2.Sha256.hash(source, &dst.sha256, .{});
    var scan: Parser = .{ .source = source, .dst = &dst };
    try scan.list(0, source.len, null, 0);
    return dst;
}

fn isSpace(c: u8) bool {
    return std.mem.indexOfScalar(u8, spaces, c) != null;
}
fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, spaces);
}
fn identifier(name: []const u8) bool {
    if (name.len == 0 or name.len > 48) return false;
    const first: usize = if (name[0] == '-') 1 else 0;
    if (first >= name.len or !(std.ascii.isAlphabetic(name[first]) or name[first] == '_' or name[first] == '-')) return false;
    for (name[first + 1 ..]) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) return false;
    for ([_][]const u8{ "initial", "inherit", "unset", "revert", "revert-layer", "default" }) |reserved|
        if (eq(name, reserved)) return false;
    return true;
}
fn layerName(raw: []const u8) bool {
    var pieces = std.mem.splitScalar(u8, trim(raw), '.');
    while (pieces.next()) |p| if (!identifier(p)) return false;
    return true;
}
fn layerOrder(raw: []const u8) bool {
    var pieces = std.mem.splitScalar(u8, raw, ',');
    while (pieces.next()) |p| if (!layerName(p)) return false;
    return true;
}
// Bounded syntax only, never a media verdict. Keep environmental inputs
// outside this adapter. We recognize known plain types and the subset of
// physical size predicates shared by the detached query tokenizer.
fn mediaFrame(raw: []const u8) bool {
    var terms = trim(raw);
    var with_type = false;
    for ([_][]const u8{ "screen", "all", "print" }) |media_type| {
        if (eq(media_type, terms)) return true;
        if (terms.len <= media_type.len or !eq(terms[0..media_type.len], media_type) or !isSpace(terms[media_type.len])) continue;
        const tail = trim(terms[media_type.len..]);
        if (tail.len <= 3 or !eq(tail[0..3], "and") or !isSpace(tail[3])) return false;
        terms = trim(tail[3..]);
        with_type = true;
        break;
    }
    const parsed = conditions.parse(terms) orelse return false;
    if (parsed.name != null or (with_type and parsed.op == .either)) return false;
    // The container tokenizer also permits logical dimensions. Those are
    // not media features; do not carry a misleading sealed context.
    if (std.ascii.findIgnoreCase(terms, "inline-size") != null or std.ascii.findIgnoreCase(terms, "block-size") != null) return false;
    return true;
}
const Parser = struct {
    source: []const u8,
    dst: *Plan,

    fn skipComment(self: Parser, at: *usize, end: usize) Failure!bool {
        if (!std.mem.startsWith(u8, self.source[at.*..end], "/*")) return false;
        const close = std.mem.indexOfPos(u8, self.source[0..end], at.* + 2, "*/") orelse return error.MalformedSource;
        at.* = close + 2;
        return true;
    }

    fn trivia(self: Parser, at: *usize, end: usize) Failure!void {
        while (at.* < end) {
            if (isSpace(self.source[at.*])) {
                at.* += 1;
            } else if (!try self.skipComment(at, end)) return;
        }
    }

    fn skipEscape(self: Parser, at: *usize, end: usize, quoted: bool) Failure!void {
        at.* += 1; // backslash
        if (at.* == end) return error.MalformedSource;
        const next = self.source[at.*];
        if (next == '\n' or next == '\r' or next == '\x0c') {
            if (!quoted) return error.MalformedSource;
            at.* += 1;
            if (next == '\r' and at.* < end and self.source[at.*] == '\n') at.* += 1;
        } else if (std.ascii.isHex(next)) {
            const start = at.*;
            while (at.* < end and at.* - start < 6 and std.ascii.isHex(self.source[at.*])) at.* += 1;
            if (at.* < end and isSpace(self.source[at.*])) {
                const white = self.source[at.*];
                at.* += 1;
                if (white == '\r' and at.* < end and self.source[at.*] == '\n') at.* += 1;
            }
        } else at.* += 1;
    }

    fn skipQuoted(self: Parser, at: *usize, end: usize) Failure!void {
        const closing = self.source[at.*];
        at.* += 1;
        while (at.* < end) {
            switch (self.source[at.*]) {
                '\\' => try self.skipEscape(at, end, true),
                '\n', '\r', '\x0c' => return error.MalformedSource,
                else => |c| {
                    at.* += 1;
                    if (c == closing) return;
                },
            }
        }
        return error.MalformedSource;
    }

    const Scan = enum { prelude, group_body, declarations };

    fn structural(self: Parser, begin: usize, end: usize, mode: Scan) Failure!usize {
        var tokens: [max_tokens]u8 = undefined;
        var levels: usize = 0;
        var i = begin;
        while (i < end) {
            if (try self.skipComment(&i, end)) continue;
            const token = self.source[i];
            switch (token) {
                '\'', '"' => {
                    try self.skipQuoted(&i, end);
                    continue;
                },
                '\\' => {
                    try self.skipEscape(&i, end, false);
                    continue;
                },
                '(', '[' => {
                    if (levels == tokens.len) return error.NestingLimit;
                    tokens[levels] = if (token == '(') ')' else ']';
                    levels += 1;
                },
                '{' => {
                    if (mode == .prelude and levels == 0) return i;
                    if (mode != .group_body) return error.UnprovedDeclarationBody;
                    if (levels == tokens.len) return error.NestingLimit;
                    tokens[levels] = '}';
                    levels += 1;
                },
                ';' => {
                    if (mode == .prelude and levels == 0) return i;
                },
                ')', ']', '}' => {
                    if (levels == 0) {
                        if (token == '}' and mode != .prelude) return i;
                        return error.MalformedSource;
                    }
                    if (token != tokens[levels - 1]) return error.MalformedSource;
                    levels -= 1;
                },
                else => {},
            }
            i += 1;
        }
        return error.MalformedSource;
    }

    fn push(self: Parser, kind: Kind, parent: ?Id, whole: Span, prelude: Span, body: ?Span) Failure!Id {
        if (self.dst.count == max_marks) return error.MarkLimit;
        const id: Id = @intCast(self.dst.count);
        self.dst.marks[id] = .{ .kind = kind, .parent = parent, .order = id, .whole = whole, .prelude = prelude, .body = body };
        self.dst.count += 1;
        return id;
    }

    fn list(self: *Parser, begin: usize, end: usize, parent: ?Id, depth: usize) Failure!void {
        if (depth > max_depth) return error.NestingLimit;
        var at = begin;
        while (true) {
            try self.trivia(&at, end);
            if (at == end) break;
            const boundary = try self.structural(at, end, .prelude);
            const delimiter = self.source[boundary];
            if (self.source[at] != '@') {
                if (delimiter != '{' or trim(self.source[at..boundary]).len == 0)
                    return error.MalformedSource;
                const close = try self.structural(boundary + 1, end, .declarations);
                _ = try self.push(.qualified, parent, .at(at, close + 1), .at(at, boundary), .at(boundary + 1, close));
                at = close + 1;
                continue;
            }
            var word_end = at + 1;
            while (word_end < boundary and (std.ascii.isAlphabetic(self.source[word_end]) or self.source[word_end] == '-'))
                word_end += 1;
            const keyword = self.source[at + 1 .. word_end];
            // Never reinterpret an escaped/extended @keyword as a supported one.
            if (word_end != boundary and !isSpace(self.source[word_end]) and self.source[word_end] != '(')
                return error.UnprovedAtRule;
            const prelude = Span.at(word_end, boundary);
            const authored = trim(self.source[word_end..boundary]);
            if (delimiter == ';') {
                if (!eq(keyword, "layer")) return error.UnprovedAtRule;
                if (!layerOrder(authored)) return error.UnprovedLayerOrder;
                _ = try self.push(.layer_order, parent, .at(at, boundary + 1), prelude, null);
                at = boundary + 1;
                continue;
            }
            const kind: Kind = if (eq(keyword, "layer")) kind: {
                if (authored.len != 0 and !layerName(authored)) return error.UnprovedLayerOrder;
                break :kind .layer_scope;
            } else if (eq(keyword, "media")) kind: {
                if (!mediaFrame(authored)) return error.UnprovedCondition;
                break :kind .media_scope;
            } else if (eq(keyword, "container")) kind: {
                _ = conditions.parse(authored) orelse return error.UnprovedCondition;
                break :kind .container_scope;
            } else return error.UnprovedAtRule;
            const close = try self.structural(boundary + 1, end, .group_body);
            const scope = try self.push(kind, parent, .at(at, close + 1), prelude, .at(boundary + 1, close));
            try self.list(boundary + 1, close, scope, depth + 1);
            at = close + 1;
        }
    }
};

test "typed plan preserves authored escaped rem and px container groups" {
    const Data = struct { css: []const u8, prelude: []const u8, count: usize };
    const rows = [_]Data{
        .{ .css = @embedFile("authored-container-rem.css"), .prelude = "not (min-width:26rem)", .count = 3 },
        .{ .css = @embedFile("authored-container-px.css"), .prelude = "not (min-width:1136px)", .count = 9 },
    };
    for (rows) |row| {
        const plan = try parse(row.css);
        const bound = try plan.bind(row.css);
        try std.testing.expectEqual(row.count, plan.count);
        const first = try bound.mark(0);
        try std.testing.expectEqual(Kind.container_scope, first.kind);
        try std.testing.expectEqualStrings(row.prelude, trim(try bound.slice(first.prelude)));
        const query = try bound.query(0);
        try std.testing.expect(query.negated and query.name == null);
        try std.testing.expectEqualStrings(row.css, try bound.slice(first.whole));
        var previous = first.body.?.start;
        for (plan.entries()[1..], 1..) |mark, order| {
            try std.testing.expectEqual(@as(Id, @intCast(order)), mark.order);
            try std.testing.expectEqual(@as(?Id, 0), mark.parent);
            try std.testing.expect(mark.requiresContextProof() and mark.requiresSelectorAndDeclarationProof());
            try std.testing.expect(mark.whole.start >= previous);
            try std.testing.expect((try bound.slice(mark.prelude))[0] == '.');
            try std.testing.expect((try bound.slice(mark.body.?)).len > 0);
            previous = mark.whole.end;
        }
    }
}

test "nested layer and media scopes preserve exact order and authored selector boundaries" {
    const css = "@layer reset, utilities;" ++
        "@layer utilities {@media screen and (min-width: 800px){" ++
        "@container Main not (min-width:28rem) { .\\@max-md\\:grid-cols-1,[data-x='{;}']{color:green;--label:'}'} }" ++
        ".later{color:blue}}}" ++
        ".after{color:black}";
    const plan = try parse(css);
    const bound = try plan.bind(css);
    try std.testing.expectEqual(@as(usize, 7), plan.count);
    try std.testing.expectEqual(Kind.layer_order, plan.marks[0].kind);
    try std.testing.expectEqualStrings(" reset, utilities", try bound.slice(plan.marks[0].prelude));
    try std.testing.expectEqual(Kind.layer_scope, plan.marks[1].kind);
    try std.testing.expectEqual(Kind.media_scope, plan.marks[2].kind);
    try std.testing.expectEqual(@as(?Id, 1), plan.marks[2].parent);
    try std.testing.expectEqual(@as(?Id, 2), plan.marks[3].parent);
    try std.testing.expectEqualStrings("Main", (try bound.query(3)).name.?);
    try std.testing.expectEqual(@as(?Id, 3), plan.marks[4].parent);
    try std.testing.expectEqualStrings(".\\@max-md\\:grid-cols-1,[data-x='{;}']", try bound.slice(plan.marks[4].prelude));
    try std.testing.expectEqualStrings("color:green;--label:'}'", try bound.slice(plan.marks[4].body.?));
    try std.testing.expectEqual(@as(?Id, 2), plan.marks[5].parent);
    try std.testing.expectEqual(@as(?Id, null), plan.marks[6].parent);
    try std.testing.expect(plan.marks[6].requiresSelectorAndDeclarationProof());
}

test "unknown syntax, malformed tokens, and source identity fail atomically" {
    const prior = "@layer main{.ok{color:green}}";
    var published = try parse(prior);
    const prior_digest = published.sha256;
    for ([_]struct { source: []const u8, expected: Failure }{
        .{ .source = ".ok{color:green}@container style(--x:a){.active{display:grid}}", .expected = error.UnprovedCondition },
        .{ .source = "@container not (imaginary:28rem){.active{display:grid}}", .expected = error.UnprovedCondition },
        .{ .source = "@container main not (min-width:){.active{display:grid}}", .expected = error.UnprovedCondition },
        .{ .source = "@container main (min-width:28rem) {.active{display:grid}", .expected = error.MalformedSource },
        .{ .source = "@media (made-up:value){@container (width:400px){.active{color:red}}}", .expected = error.UnprovedCondition },
        .{ .source = "@media screen and (width:400px) or (height:300px){.active{color:red}}", .expected = error.UnprovedCondition },
        .{ .source = "@supports (x:y){@container (width:400px){.active{color:red}}}", .expected = error.UnprovedAtRule },
        .{ .source = "@container (width:400px){.active{& .nested{color:red}}}", .expected = error.UnprovedDeclarationBody },
        .{ .source = "@container (width:400px){.active{color:blue;/*never closes}", .expected = error.MalformedSource },
    }) |row| {
        try std.testing.expectError(row.expected, parseInto(row.source, &published));
        try std.testing.expectEqual(prior_digest, published.sha256);
        try std.testing.expectEqualStrings(".ok", try (try published.bind(prior)).slice(published.marks[1].prelude));
    }
    try std.testing.expectError(error.WrongSource, published.bind("@layer main{.no{color:green}}"));
}

test "bounded planner refuses mark overflow instead of truncating a rule list" {
    const fixture = ".x{color:red}";
    const source = try std.testing.allocator.alloc(u8, fixture.len * (max_marks + 1));
    defer std.testing.allocator.free(source);
    for (0..max_marks + 1) |i| @memcpy(source[i * fixture.len ..][0..fixture.len], fixture);
    try std.testing.expectEqual(max_marks, (try parse(source[0 .. max_marks * fixture.len])).count);
    try std.testing.expectError(error.MarkLimit, parse(source));
}
