//! Typed projection of a sealed script owner onto a strict source-backed DOM.
//! No script parsing, URL fetching, or document rewriting. Only the supported
//! direct body anchor and its sole text leaf can receive an overlay.
const std = @import("std");
const dom = @import("dom");
const link = @import("link_target.zig");

pub const Revision = struct {
    document_sha256: [32]u8,
    tag_start: usize,
    tag_end: usize,
    id: []const u8,
    label: []const u8,
    href: []const u8,
};

pub const Target = struct {
    anchor: u16,
    text: u16,
};

pub fn verify(source: []const u8, doc: dom.Document, revision: Revision) !Target {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    if (!std.mem.eql(u8, &digest, &revision.document_sha256)) return error.OwnedLinkDocumentMismatch;
    if (revision.tag_start >= revision.tag_end or revision.tag_end > source.len or
        revision.id.len == 0 or revision.id.len > 64 or
        revision.label.len == 0 or revision.label.len > 192)
        return error.UnsupportedOwnedLinkProjection;
    // This scope's text consumer is the existing raw-text normalizer. Reject
    // significant transformation inputs rather than decoding DOM text twice.
    for (revision.label) |c| if (c < ' ' or c > '~' or c == '&' or c == '<' or c == '>')
        return error.UnsupportedOwnedLinkProjection;
    try link.validateHref(revision.href);
    const tag = source[revision.tag_start..revision.tag_end];
    try link.validateOpening(tag);
    var anchor: ?u16 = null;
    for (doc.nodes, 0..) |node, i| {
        if (node.kind != .element or !dom.eq(node.value, "a") or node.value.ptr != source[revision.tag_start + 1 ..].ptr) continue;
        const body = doc.nodes[node.parent orelse return error.UnsupportedOwnedLinkProjection];
        if (!dom.eq(body.value, "body") or !dom.eq(doc.nodes[body.parent orelse return error.UnsupportedOwnedLinkProjection].value, "html"))
            return error.UnsupportedOwnedLinkProjection;
        anchor = @intCast(i);
        break;
    }
    const owner = anchor orelse return error.UnsupportedOwnedLinkProjection;
    if (@as(usize, owner) + 1 >= doc.nodes.len) return error.UnsupportedOwnedLinkProjection;
    const index = owner + 1;
    const child = doc.nodes[index];
    if (child.kind != .text or child.parent != owner or child.value.ptr != source[revision.tag_end..].ptr or
        !std.ascii.startsWithIgnoreCase(source[revision.tag_end + child.value.len ..], "</a>"))
        return error.UnsupportedOwnedLinkProjection;
    if (@as(usize, index) + 1 < doc.nodes.len and doc.nodes[index + 1].parent == owner)
        return error.UnsupportedOwnedLinkProjection;
    return .{ .anchor = owner, .text = index };
}

test "owned link overlay proves exact source, authored direct leaf and retained node identity" {
    const source = "<!doctype html><html><head></head><body><a id='hello' href='next.html'>Next</a><script>1;</script></body></html>";
    const doc = try dom.parse(std.testing.allocator, source, .{});
    defer doc.deinit(std.testing.allocator);
    const start = std.mem.indexOf(u8, source, "<a ") orelse unreachable;
    const end = (std.mem.indexOfScalarPos(u8, source, start, '>') orelse unreachable) + 1;
    var revision: Revision = .{
        .document_sha256 = undefined,
        .tag_start = start,
        .tag_end = end,
        .id = "hello",
        .label = "Ready",
        .href = "nested/alternate.html",
    };
    std.crypto.hash.sha2.Sha256.hash(source, &revision.document_sha256, .{});
    const target = try verify(source, doc, revision);
    try std.testing.expectEqualStrings("a", doc.nodes[target.anchor].value);
    try std.testing.expectEqualStrings("Next", doc.nodes[target.text].value);
    revision.tag_end += 1;
    try std.testing.expectError(error.InvalidAnchorOpening, verify(source, doc, revision));
    revision.tag_end = end;
    revision.label = "&amp;";
    try std.testing.expectError(error.UnsupportedOwnedLinkProjection, verify(source, doc, revision));
    revision.label = "Ready";
    revision.document_sha256[0] ^= 1;
    try std.testing.expectError(error.OwnedLinkDocumentMismatch, verify(source, doc, revision));
}
