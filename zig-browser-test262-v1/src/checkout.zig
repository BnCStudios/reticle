//! Accepts only a complete, unmodified checkout of the pinned Test262 commit.

const std = @import("std");

pub const pinned_commit = "169bb1606b2fa39589677883e833eb5ebf210cd9";

/// `head` is the output of `git rev-parse HEAD`, `status` that of
/// `git status --porcelain`. Git reports nothing for files that a sparse
/// checkout leaves out or that are marked as unchanged, so the files
/// themselves are compared with the commit's tree as well.
pub fn verify(head: []const u8, status: []const u8) error{ WrongCommit, ModifiedCheckout }!void {
    if (!std.mem.eql(u8, std.mem.trim(u8, head, " \r\n"), pinned_commit)) return error.WrongCommit;
    if (std.mem.trim(u8, status, " \r\n").len != 0) return error.ModifiedCheckout;
}

pub const Entry = struct {
    path: []const u8,
    blob: []const u8,

    /// `text` is the file's content, or null when it does not exist.
    pub fn verify(self: Entry, text: ?[]const u8) error{ MissingFile, ModifiedFile }!void {
        const content = text orelse return error.MissingFile;
        if (!std.mem.eql(u8, self.blob, &blobId(content))) return error.ModifiedFile;
    }
};

/// Reads the output of `git ls-tree -r -z`. Entries point into `listing`.
pub fn parseTree(arena: std.mem.Allocator, listing: []const u8) error{ OutOfMemory, MalformedTree }![]const Entry {
    var entries: std.ArrayList(Entry) = .empty;
    var lines = std.mem.splitScalar(u8, listing, 0);
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        const tab = std.mem.indexOfScalar(u8, line, '\t') orelse return error.MalformedTree;
        const head = "100644 blob ";
        // The pinned suite holds regular files only.
        if (!std.mem.startsWith(u8, line, head) or tab != head.len + 40) return error.MalformedTree;
        try entries.append(arena, .{ .path = line[tab + 1 ..], .blob = line[head.len..tab] });
    }
    return entries.items;
}

fn blobId(content: []const u8) [40]u8 {
    var hasher: std.crypto.hash.Sha1 = .init(.{});
    var buf: [32]u8 = undefined;
    hasher.update(std.fmt.bufPrint(&buf, "blob {d}\x00", .{content.len}) catch unreachable);
    hasher.update(content);
    return std.fmt.bytesToHex(hasher.finalResult(), .lower);
}
