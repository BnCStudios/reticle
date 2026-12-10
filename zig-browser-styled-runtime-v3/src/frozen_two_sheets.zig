//! Two-sheet immutable replay storage. Transport verifies local path and MIME
//! independently, then supplies the exact response bytes to seal(). Never
//! let a second layout replace the already checked response.
const std = @import("std");

pub const Pin = struct { path: []const u8, sha256: [32]u8 };
pub const Stage = enum { measure, paint };
pub const FrozenPair = struct {
    pins: [2]Pin,
    bytes: [2]?[]const u8 = @splat(null),
    consumed: [2]bool = @splat(false),
    stage: Stage = .measure,
    cursor: usize = 0,

    pub fn init(pins: [2]Pin) !FrozenPair {
        if (pins[0].path.len == 0 or pins[1].path.len == 0 or std.mem.eql(u8, pins[0].path, pins[1].path))
            return error.InvalidFrozenSheetSet;
        return .{ .pins = pins };
    }

    /// Call before fetching. Ordered canonical paths are from the managed
    /// replay's reviewed manifest, not raw wire target URLs.
    pub fn expect(self: FrozenPair, path: []const u8) !?[]const u8 {
        if (self.cursor == self.pins.len or !std.mem.eql(u8, self.pins[self.cursor].path, path))
            return error.UnexpectedFrozenSheet;
        return self.bytes[self.cursor];
    }

    /// The arena/caller owns and must retain both original raw allocations.
    /// There is no numeric proof of immutability except these held slices.
    pub fn seal(self: *FrozenPair, path: []const u8, bytes: []const u8) !void {
        if (self.stage != .measure or (try self.expect(path)) != null)
            return error.InvalidFrozenSheetStage;
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
        if (!std.mem.eql(u8, &digest, &self.pins[self.cursor].sha256))
            return error.FrozenStylesheetIdentityMismatch;
        self.bytes[self.cursor] = bytes;
    }

    pub fn consume(self: *FrozenPair, path: []const u8, remaining: usize) ![]const u8 {
        const bytes = (try self.expect(path)) orelse return error.UnsealedStylesheet;
        if (bytes.len > remaining) return error.FrozenStylesheetLimit;
        self.consumed[self.cursor] = true;
        self.cursor += 1;
        return bytes;
    }

    pub fn finish(self: FrozenPair) !void {
        if (self.cursor != self.pins.len or !self.consumed[0] or !self.consumed[1])
            return error.IncompleteFrozenStylesheetPair;
    }

    pub fn beginPaint(self: *FrozenPair) !void {
        if (self.stage != .measure) return error.InvalidFrozenSheetStage;
        try self.finish();
        self.stage = .paint;
        self.cursor = 0;
        self.consumed = @splat(false);
    }
};

fn pinned(path: []const u8, body: []const u8) Pin {
    var raw: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(body, &raw, .{});
    return .{ .path = path, .sha256 = raw };
}

test "two pinned payloads fetched once then reused in exact order" {
    var pair = try FrozenPair.init(.{ pinned("/a.css", "a{}"), pinned("/b.css", "b{}") });
    try std.testing.expectEqual(@as(?[]const u8, null), try pair.expect("/a.css"));
    try pair.seal("/a.css", "a{}");
    const first = try pair.consume("/a.css", 5);
    try pair.seal("/b.css", "b{}");
    const second = try pair.consume("/b.css", 5);
    try pair.finish();
    try pair.beginPaint();
    try std.testing.expectEqual(first.ptr, (try pair.consume("/a.css", 5)).ptr);
    try std.testing.expectEqual(second.ptr, (try pair.consume("/b.css", 5)).ptr);
    try pair.finish();
}

test "wrong order, tampered body, and incomplete pass refuse independently" {
    var pair = try FrozenPair.init(.{ pinned("/a.css", "a{}"), pinned("/b.css", "b{}") });
    try std.testing.expectError(error.UnexpectedFrozenSheet, pair.expect("/b.css"));
    try std.testing.expectError(error.FrozenStylesheetIdentityMismatch, pair.seal("/a.css", "b{}"));
    try std.testing.expectError(error.UnsealedStylesheet, pair.consume("/a.css", 5));
    try pair.seal("/a.css", "a{}");
    try std.testing.expectError(error.FrozenStylesheetLimit, pair.consume("/a.css", 2));
    try std.testing.expectEqualStrings("a{}", try pair.consume("/a.css", 3));
    try std.testing.expectError(error.IncompleteFrozenStylesheetPair, pair.beginPaint());
}
