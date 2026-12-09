//! Source-backed local anchor preflight. Pure: does not perform navigation.
//! A caller binds this result to its published action/revision and selects
//! the trusted origin separately. The transport must revalidate the target.
const std = @import("std");
const html = @import("browser_tree.zig");
const target = @import("link_target");

const ns_html = "http://www.w3.org/1999/xhtml";
pub const max_source_bytes: usize = 16 * 1024;
pub const Span = html.Span;

pub const Admission = struct {
    tag: Span,
    href_name: Span,
    href_value: Span,
    href: target.Path,
    path: target.Path,
    /// An identity fingerprint, not a secret, signature, or authorization.
    source_sha256: [std.crypto.hash.sha2.Sha256.digest_length]u8,
};

fn same(left: []const u8, right: []const u8) bool {
    return std.mem.eql(u8, left, right);
}

fn matches(left: Span, right: Span) bool {
    return left.start == right.start and left.end == right.end;
}

fn enclosed(span: Span, outer: Span) bool {
    return span.start >= outer.start and span.start <= span.end and span.end <= outer.end;
}

/// Use a complete source span from the current action revision, not an
/// arbitrary substring or caller-provided URL. Source validation happens
/// before returning any destination.
pub fn admitAt(allocator: std.mem.Allocator, source: []const u8, document_path: []const u8, expected_tag: Span) !Admission {
    if (source.len > max_source_bytes) return error.InputTooLarge;
    if (expected_tag.start >= expected_tag.end or expected_tag.end > source.len)
        return error.InvalidAnchorSourceSpan;
    if (std.mem.indexOfScalar(u8, source, 0) != null) return error.InvalidAnchorSource;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const rows = try html.parseDom(arena.allocator(), source, .{ .bytes = max_source_bytes, .nodes = 512, .depth = 64 });
    var anchor: ?html.DomRow = null;
    for (rows) |row| {
        if (row.kind != .element) continue;
        if (!same(row.namespace orelse "", ns_html)) continue;
        if (same(row.value, "base")) return error.AnchorBaseNotAllowed;
        const span = row.start_tag orelse continue;
        if (!matches(span, expected_tag)) continue;
        if (!same(row.value, "a") or row.origin != .authored or anchor != null)
            return error.NotAuthoredAnchor;
        anchor = row;
    }
    const authored = anchor orelse return error.NotAuthoredAnchor;
    try target.validateOpening(source[expected_tag.start..expected_tag.end]);
    const href = try target.admittedHref(authored.attributes);
    for (authored.attributes) |attr| {
        if (!same(attr.name, "href")) continue;
        const value_span = attr.value_span orelse return error.MissingAnchorHref;
        if (attr.namespace != null or !enclosed(attr.name_span, expected_tag) or
            !enclosed(value_span, expected_tag) or value_span.start < attr.name_span.end or
            !std.ascii.eqlIgnoreCase(source[attr.name_span.start..attr.name_span.end], "href"))
            return error.InvalidAnchorSourceSpan;
        var result: Admission = .{
            .tag = expected_tag,
            .href_name = attr.name_span,
            .href_value = value_span,
            .href = .{ .len = href.len },
            .path = try target.resolve(document_path, href),
            .source_sha256 = undefined,
        };
        @memcpy(result.href.bytes[0..href.len], href);
        std.crypto.hash.sha2.Sha256.hash(source, &result.source_sha256, .{});
        return result;
    }
    return error.MissingAnchorHref;
}

test "source proof owns the decoded href and resolved path but identifies the exact original bytes" {
    const raw = "<A title='fake href=/else >' HrEF='&#x2f;guide/index' target=_SeLf>Guide</A>";
    const opening_end = std.mem.indexOf(u8, raw, ">Guide").? + 1;
    var source: [raw.len]u8 = raw.*;
    const selected = try admitAt(std.testing.allocator, &source, "/pages/home", .{ .start = 0, .end = opening_end });
    try std.testing.expectEqualStrings("HrEF", source[selected.href_name.start..selected.href_name.end]);
    try std.testing.expectEqualStrings("&#x2f;guide/index", source[selected.href_value.start..selected.href_value.end]);
    try std.testing.expectEqualStrings("/guide/index", selected.href.slice());
    try std.testing.expectEqualStrings("/guide/index", selected.path.slice());
    var expected_digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(raw, &expected_digest, .{});
    try std.testing.expectEqualSlices(u8, &expected_digest, &selected.source_sha256);
    @memset(&source, '.');
    try std.testing.expectEqualStrings("/guide/index", selected.href.slice());
}

test "duplicate, unsafe target and document base refuse admission" {
    const fixtures = [_]struct { src: []const u8, expected: anyerror }{
        .{ .src = "<a href=first HREF=second>", .expected = error.DuplicateAnchorHref },
        .{ .src = "<a href='/x' target='_blank'>", .expected = error.UnsupportedAnchorTarget },
        .{ .src = "<a href='/x' download>", .expected = error.UnsupportedAnchorBehavior },
        .{ .src = "<a href='/x' onclick='return false'>", .expected = error.UnsupportedAnchorBehavior },
        .{ .src = "<a href='JaVaScRiPt&#58;alert(1)'>", .expected = error.InvalidAnchorHref },
        .{ .src = "<a href='&#x2f;&#x2f;elsewhere/'>", .expected = error.InvalidAnchorHref },
        .{ .src = "<a href='&#47;a&#X5c;b'>", .expected = error.InvalidAnchorHref },
        .{ .src = "<a href='/ok'><base>", .expected = error.AnchorBaseNotAllowed },
        .{ .src = "<a href='/ok'><base target=_self>", .expected = error.AnchorBaseNotAllowed },
        .{ .src = "<a href='/ok'><base href=/else/>", .expected = error.AnchorBaseNotAllowed },
    };
    for (fixtures) |f| {
        const end = std.mem.indexOfScalar(u8, f.src, '>').? + 1;
        try std.testing.expectError(f.expected, admitAt(std.testing.allocator, f.src, "/page", .{ .start = 0, .end = end }));
    }
}

test "fake, foreign, inert-template and partial source spans cannot create actions" {
    for ([_][]const u8{ "<!--<a href=/x>-->", "<script>const s='<a href=/x>'</script>", "<div title='<a href=/x>'></div>", "<svg><a href=/x></a></svg>", "<template><a href=/x></a></template>" }) |source| {
        const start = std.mem.indexOf(u8, source, "<a").?;
        const end = start + std.mem.indexOfScalar(u8, source[start..], '>').? + 1;
        try std.testing.expectError(error.NotAuthoredAnchor, admitAt(std.testing.allocator, source, "/docs/home", .{ .start = start, .end = end }));
    }
    const raw = "<a href=next>go</a>";
    try std.testing.expectError(error.NotAuthoredAnchor, admitAt(std.testing.allocator, raw, "/docs/home", .{ .start = 0, .end = 10 }));
    const admitted = try admitAt(std.testing.allocator, raw, "/docs/home", .{ .start = 0, .end = 13 });
    try std.testing.expectEqualStrings("next", admitted.href.slice());
    try std.testing.expectEqualStrings("/docs/next", admitted.path.slice());
}

test "inactive base bytes never change the document-directory calculation" {
    const raw = "<!--<base href=/other/>--><template><base href=/else/></template><a href=next>go";
    const start = std.mem.indexOf(u8, raw, "<a").?;
    const mark = start + std.mem.indexOfScalar(u8, raw[start..], '>').? + 1;
    const admitted = try admitAt(std.testing.allocator, raw, "/docs/home", .{ .start = start, .end = mark });
    try std.testing.expectEqualStrings("/docs/next", admitted.path.slice());
}
