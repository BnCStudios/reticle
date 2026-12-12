//! Independent SVG mask definition admission. Source identity/cascade
//! competition here grants no used-mask geometry, layout or paint authority.
const std = @import("std");
const dom = @import("dom");
const owner = @import("grouped_mask_source.zig");
const inline_style = @import("svg_mask_inline.zig");
const no_writer = @import("linked_mask_type_scope.zig");
const Sha = std.crypto.hash.sha2.Sha256;
const Digest = [32]u8;
const Held = error{UnprovedIndependentMaskDefinition};

pub const Tape = struct {
    doc: Digest,
    transcript: Sha,
    entries: []Digest,
    last_node: ?usize = null,
    count: usize = 0,
    linked: usize = 0,
    pending: bool = false,

    pub fn init(source: []const u8, entries: []Digest) Tape {
        const doc = sha(source);
        var transcript = Sha.init(.{});
        transcript.update("linked-mask-source-coverage/v1\x00");
        transcript.update(&doc);
        return .{ .doc = doc, .transcript = transcript, .entries = entries };
    }

    pub fn begin(self: *Tape, node: usize, linked: bool, ordinal: usize, locator: []const u8, raw: []const u8, preamble: usize, actual: anytype) Held!void {
        const location = sha(locator);
        const body = sha(raw);
        if (self.pending or locator.len == 0 or raw.len == 0 or preamble > raw.len or self.count == self.entries.len or
            (linked and !canonicalSheetPath(locator)) or (!linked and !std.mem.startsWith(u8, locator, "inline-source/")) or
            (if (self.last_node) |p| node <= p else false) or ordinal != self.count or
            actual.ordinal != ordinal or actual.preamble != preamble or actual.total_len != raw.len or
            !same(location, actual.path_sha) or !same(body, actual.body_sha))
            return error.UnprovedIndependentMaskDefinition;
        // Static subset: duplicate location ownership is not an attested
        // independent occurrence even if its bytes match.
        for (self.entries[0..self.count]) |prior| if (same(prior, location)) return error.UnprovedIndependentMaskDefinition;
        no_writer.proveNoWriter(raw[preamble..]) catch return error.UnprovedIndependentMaskDefinition;
        int(&self.transcript, node);
        int(&self.transcript, ordinal);
        int(&self.transcript, preamble);
        int(&self.transcript, raw.len);
        self.transcript.update(&.{@intFromBool(linked)});
        self.transcript.update(&location);
        self.transcript.update(&body);
        self.entries[self.count] = location;
        self.last_node = node;
        self.count += 1;
        if (linked) self.linked += 1;
        self.pending = true;
    }

    pub fn end(self: *Tape) Held!void {
        if (!self.pending) return error.UnprovedIndependentMaskDefinition;
        self.pending = false;
    }

    pub fn finish(self: Tape, actual_occurrences: usize) Held!Coverage {
        if (self.pending or self.count != actual_occurrences or self.linked == 0)
            return error.UnprovedIndependentMaskDefinition;
        var transcript = self.transcript;
        return .{ .document = self.doc, .transcript = transcript.finalResult(), .sheets = self.count, .linked = self.linked };
    }
};

pub const Coverage = struct {
    document: Digest,
    transcript: Digest,
    sheets: usize,
    linked: usize,
};

pub const Summary = struct {
    document: Digest,
    generation: u64,
    node: u16,
    circles: usize,
    mode: @TypeOf(@as(inline_style.Witness, undefined).mode),
    transcript: Digest,
    sheets: usize,
    linked: usize,
};

pub const Definition = struct {
    epoch: owner.Epoch,
    owner: inline_style.Witness,
    group_node: u16,
    svg_host: u16,
    consumer: u16,
    circle_nodes: [5]u16,
    coverage: Coverage,

    pub fn summary(def: Definition) Summary {
        return .{
            .document = def.epoch.document_sha256,
            .generation = def.epoch.generation,
            .node = def.owner.node,
            .circles = def.circle_nodes.len,
            .mode = def.owner.mode,
            .transcript = def.coverage.transcript,
            .sheets = def.coverage.sheets,
            .linked = def.coverage.linked,
        };
    }
};

pub fn inspect(tape: Coverage, group: owner.Owner, doc: dom.Document, raw: ?[]const u8) Held!Definition {
    const style = raw orelse return error.UnprovedIndependentMaskDefinition;
    if (tape.sheets == 0 or tape.linked == 0 or group.epoch.generation == 0 or !same(tape.document, group.epoch.document_sha256) or
        group.mask >= doc.nodes.len or group.defs >= doc.nodes.len or group.host >= doc.nodes.len or
        !dom.eq(doc.nodes[group.mask].value, "mask") or !dom.eq(doc.nodes[group.defs].value, "defs") or
        !dom.eq(doc.nodes[group.host].value, "svg") or doc.nodes[group.mask].parent != group.defs or
        doc.nodes[group.defs].parent != group.host or style.ptr != group.source_style.ptr or style.len != group.source_style.len)
        return error.UnprovedIndependentMaskDefinition;
    // Reject possible animation everywhere, not just in the local subtree.
    for (doc.nodes) |node| if (node.kind == .element and
        (dom.eq(node.value, "animate") or dom.eq(node.value, "set") or dom.eq(node.value, "animateTransform") or
            dom.eq(node.value, "animateMotion") or dom.eq(node.value, "animateColor") or dom.eq(node.value, "discard")))
        return error.UnprovedIndependentMaskDefinition;
    const mode = inline_style.parse(style) catch return error.UnprovedIndependentMaskDefinition;
    return .{
        .epoch = group.epoch,
        .owner = .{ .node = group.mask, .raw = style, .mode = mode },
        .group_node = group.group,
        .svg_host = group.host,
        .consumer = group.consumer,
        .circle_nodes = group.circles,
        .coverage = tape,
    };
}

fn canonicalSheetPath(path: []const u8) bool {
    // This optional witness never equates authored alias spellings that
    // could have been coalesced to one remote binding by the loader.
    if (path.len < 2 or path[0] != '/') return false;
    var parts = std.mem.splitScalar(u8, path[1..], '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
        for (part) |c| if (!std.ascii.isAlphanumeric(c) and c != '.' and c != '-' and c != '_') return false;
    }
    return true;
}

fn int(h: *Sha, n: usize) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, @intCast(n), .little);
    h.update(&bytes);
}
fn sha(raw: []const u8) Digest {
    var h: Digest = undefined;
    Sha.hash(raw, &h, .{});
    return h;
}
fn same(a: Digest, b: Digest) bool {
    return std.mem.eql(u8, &a, &b);
}

test "exact ordered CSS tape rejects missing/coalesced rows and competing writers" {
    const a = "svg mask { all:initial }";
    const b = "p { color: red }";
    const Identity = struct { ordinal: usize, preamble: usize = 0, total_len: usize, path_sha: Digest, body_sha: Digest };
    const first_identity: Identity = .{ .ordinal = 0, .total_len = a.len, .path_sha = sha("/theme.css"), .body_sha = sha(a) };
    const second_identity: Identity = .{ .ordinal = 1, .total_len = b.len, .path_sha = sha("inline-source/test/7"), .body_sha = sha(b) };
    var rows: [2]Digest = undefined;
    var tape = Tape.init("<svg><mask style='mask-type:luminance'></mask></svg>", &rows);
    try tape.begin(5, true, 0, "/theme.css", a, 0, first_identity);
    try std.testing.expectError(error.UnprovedIndependentMaskDefinition, tape.finish(1));
    try tape.end();
    try std.testing.expectError(error.UnprovedIndependentMaskDefinition, tape.finish(2));
    try std.testing.expectError(error.UnprovedIndependentMaskDefinition, tape.begin(5, false, 1, "inline-source/test/7", b, 0, second_identity));
    try std.testing.expectError(error.UnprovedIndependentMaskDefinition, tape.begin(7, true, 1, "/theme.css", b, 0, second_identity));
    try tape.begin(7, false, 1, "inline-source/test/7", b, 0, second_identity);
    try tape.end();
    try std.testing.expect(!canonicalSheetPath("/css/../theme.css"));
    try std.testing.expect(!canonicalSheetPath("/%74heme.css"));
    try std.testing.expect(!canonicalSheetPath("/theme.css?v=1"));
    try std.testing.expect(canonicalSheetPath("/_next/static/theme.1.css"));
    const found = try tape.finish(2);
    try std.testing.expectEqual(@as(usize, 1), found.linked);
    for ([_][]const u8{ "mask { mask-type:alpha!important }", "* { all:initial!important }", "@keyframes x { to { all:unset } }", "@import '/extra.css';" }) |bad| {
        var denied = Tape.init("same source", &rows);
        try std.testing.expectError(error.UnprovedIndependentMaskDefinition, denied.begin(5, true, 0, "/theme.css", bad, 0, Identity{
            .ordinal = 0,
            .total_len = bad.len,
            .path_sha = sha("/theme.css"),
            .body_sha = sha(bad),
        }));
    }
}
