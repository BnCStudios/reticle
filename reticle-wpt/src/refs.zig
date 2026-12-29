//! Pinned upstream revisions, `related_upstream` references, and Git blob hashing.

const std = @import("std");

/// Upstream repository a hand-written case may point readers to.
pub const UpstreamRepo = enum(u8) {
    wpt,
    test262,

    pub const all = [_]UpstreamRepo{ .wpt, .test262 };

    pub fn label(self: UpstreamRepo) []const u8 {
        return switch (self) {
            .wpt => "WPT",
            .test262 => "Test262",
        };
    }

    pub fn key(self: UpstreamRepo) []const u8 {
        return @tagName(self);
    }

    pub fn fromKey(k: []const u8) ?UpstreamRepo {
        return std.meta.stringToEnum(UpstreamRepo, k);
    }

    /// Upstream commit at which every `RelatedUpstream` blob ID was recorded.
    pub fn pin(self: UpstreamRepo) []const u8 {
        return switch (self) {
            .wpt => "87fa1c988337be8a0629c8f78d7a89c8d29d8c32",
            .test262 => "169bb1606b2fa39589677883e833eb5ebf210cd9",
        };
    }
};

/// Pointer for readers: an upstream file on a topic near an authored case. It does not claim
/// that the case was derived from the file or covers what the file tests, and this harness
/// never executes the file. `verify-refs` checks only that the file exists with this blob ID.
pub const RelatedUpstream = struct {
    repo: UpstreamRepo,
    /// Path relative to the root of `repo`.
    path: []const u8,
    /// Git blob ID of `path` at `repo.pin()`, as 40 lowercase hex digits.
    blob: []const u8,

    pub fn isWellFormed(self: RelatedUpstream) bool {
        if (self.path.len == 0) return false;
        var parts = std.mem.splitScalar(u8, self.path, '/');
        while (parts.next()) |part| {
            if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
        }
        if (std.mem.findAny(u8, self.path, "\\:") != null) return false;
        if (self.blob.len != 40) return false;
        for (self.blob) |c| switch (c) {
            '0'...'9', 'a'...'f' => {},
            else => return false,
        };
        return true;
    }

    pub fn eql(a: ?RelatedUpstream, b: ?RelatedUpstream) bool {
        const x = a orelse return b == null;
        const y = b orelse return false;
        return x.repo == y.repo and std.mem.eql(u8, x.path, y.path) and std.mem.eql(u8, x.blob, y.blob);
    }
};

/// Git blob ID (SHA-1 object format) of a file with the given contents.
pub fn gitBlobId(contents: []const u8) [40]u8 {
    var header_buf: [32]u8 = undefined;
    const header = std.fmt.bufPrint(&header_buf, "blob {d}\x00", .{contents.len}) catch unreachable;
    var sha = std.crypto.hash.Sha1.init(.{});
    sha.update(header);
    sha.update(contents);
    return std.fmt.bytesToHex(sha.finalResult(), .lower);
}
