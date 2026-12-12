//! One explicit closed edge from a pinned static document. No change to
//! ordinary Path validation and no raw parent reference at a request sink.
const std = @import("std");
const Path = @import("journey_http.zig").Path;

pub const Edge = struct {
    source: []const u8,
    href: []const u8,
    target: []const u8,

    pub fn init(fields: []const []const u8) !Edge {
        if (fields.len != 3) return error.InvalidOwnedParentEdge;
        const source = try Path.absolute(fields[0]);
        const target = try Path.absolute(fields[2]);
        const href = fields[1];
        if (!std.mem.startsWith(u8, href, "../") or href.len <= 3 or href[3] == '/' or
            href.len > 512 or std.mem.endsWith(u8, source.slice(), "/")) return error.InvalidOwnedParentEdge;
        const dir_end = std.mem.lastIndexOfScalar(u8, source.slice(), '/').?;
        if (dir_end == 0) return error.InvalidOwnedParentEdge;
        const parent_end = std.mem.lastIndexOfScalar(u8, source.slice()[0..dir_end], '/').?;
        // The retained directory header ends in slash; the existing resolver
        // therefore appends a regular relative path without dot processing.
        const parent = try Path.absolute(source.slice()[0 .. parent_end + 1]);
        const canonical = try parent.resolve(href[3..]);
        if (!std.mem.eql(u8, canonical.slice(), target.slice()) or
            std.mem.eql(u8, source.slice(), target.slice())) return error.InvalidOwnedParentEdge;
        return .{ .source = fields[0], .href = href, .target = fields[2] };
    }
};

test "one parent edge derives only the independently specified canonical path" {
    const edge = try Edge.init(&.{ "/docs/nested/alternate.html", "../next.html", "/docs/next.html" });
    try std.testing.expectEqualStrings("../next.html", edge.href);
    try std.testing.expectEqualStrings("/docs/next.html", edge.target);
    const source = try Path.absolute("/docs/nested/alternate.html");
    try std.testing.expectError(error.InvalidNavigationPath, source.resolve(edge.href));
    try std.testing.expectError(error.InvalidOwnedParentEdge, Edge.init(&.{ "/docs/nested/alternate.html", "../next.html", "/next.html" }));
    try std.testing.expectError(error.InvalidOwnedParentEdge, Edge.init(&.{ "/index.html", "../next.html", "/next.html" }));
    try std.testing.expectError(error.InvalidOwnedParentEdge, Edge.init(&.{ "/docs/nested/", "../next.html", "/docs/next.html" }));
    try std.testing.expectError(error.InvalidNavigationPath, Edge.init(&.{ "/docs/nested/alternate.html", "../../next.html", "/next.html" }));
    try std.testing.expectError(error.InvalidOwnedParentEdge, Edge.init(&.{ "/docs/nested/alternate.html", "next.html", "/docs/next.html" }));
}
