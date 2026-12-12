//! Read-only key for an adapter that can actually observe a literal PNG
//! request on the allowed loopback host. Unlike responsive srcset, neither
//! a candidate descriptor nor a completed decoder/header is supplied here.
const std = @import("std");
const cascade = @import("cascade");
const Responsive = @import("responsive_resource_lifecycle.zig");
const Figure = @import("pending_inline_figure.zig");

pub const Error = error{ UnprovedPendingLiteralPng, UnobservedPendingLiteralPng };

pub const Host = struct {
    origin: Responsive.Digest,
    document: Responsive.Digest,
    css_and_document: Responsive.Digest,
    document_revision: u64,
    media_attempt: u64,
    viewport: Responsive.Viewport,
    /// Independently listed capture path, not created by the source node.
    exact_lease_path: []const u8,
};

pub const Key = struct {
    digest: Responsive.Digest,
    origin: Responsive.Digest,
    document: Responsive.Digest,
    css_and_document: Responsive.Digest,
    source_id: u32,
    document_revision: u64,
    media_attempt: u64,
    viewport: Responsive.Viewport,
    path_bytes: [512]u8 = undefined,
    path_len: u16,

    pub fn bind(host: Host, native: Figure.Placed) Error!Key {
        if (!nonzero(host.origin) or !nonzero(host.document) or !nonzero(host.css_and_document) or
            native.child.id <= native.figure or host.document_revision == 0 or host.media_attempt == 0 or
            host.viewport.width == 0 or host.viewport.height == 0 or host.viewport.width > 4096 or host.viewport.height > 4096 or
            native.literal_route.len > 512 or !cascade.StaticBackground.rootResourcePath(native.literal_route) or
            !std.mem.endsWith(u8, native.literal_route, ".png") or
            !std.mem.eql(u8, host.exact_lease_path, native.literal_route))
            return error.UnprovedPendingLiteralPng;
        var result: Key = .{
            .digest = undefined,
            .origin = host.origin,
            .document = host.document,
            .css_and_document = host.css_and_document,
            .source_id = native.child.id,
            .document_revision = host.document_revision,
            .media_attempt = host.media_attempt,
            .viewport = host.viewport,
            .path_len = @intCast(native.literal_route.len),
        };
        @memcpy(result.path_bytes[0..result.path_len], native.literal_route);
        result.digest = result.compute();
        return result;
    }

    pub fn path(self: *const Key) []const u8 {
        return self.path_bytes[0..self.path_len];
    }

    /// Call only against a trusted host's actual current, still pending
    /// receipt. Earlier observations, mere capture permission and a local
    /// abort or header are not pending evidence for this generation.
    pub fn observe(self: *const Key, issued: ?Responsive.Issued) Error!Pending {
        const live = issued orelse return error.UnobservedPendingLiteralPng;
        if (self.path_len == 0 or self.path_len > 512 or !std.mem.eql(u8, &self.digest, &self.compute()) or
            !std.mem.eql(u8, &self.digest, &live.request_digest) or live.sequence == 0 or !nonzero(live.observation_digest))
            return error.UnobservedPendingLiteralPng;
        return .{ .key = self.digest, .issued_sequence = live.sequence };
    }

    fn compute(self: *const Key) Responsive.Digest {
        var sha = std.crypto.hash.sha2.Sha256.init(.{});
        // Resource kind is identity, not a claim about a server response.
        sha.update("native-owned-literal-png-get/v1\x00");
        field(&sha, &self.origin);
        field(&sha, &self.document);
        field(&sha, &self.css_and_document);
        number(&sha, self.source_id);
        number(&sha, self.document_revision);
        number(&sha, self.media_attempt);
        number(&sha, self.viewport.width);
        number(&sha, self.viewport.height);
        field(&sha, self.path());
        return sha.finalResult();
    }
};

/// This receipt conveys no EOF, HTTP status, response bytes, replacement
/// coverage or commit authority, and expires at ANY terminal observation.
pub const Pending = struct {
    key: Responsive.Digest,
    issued_sequence: u64,
};

fn nonzero(hash: Responsive.Digest) bool {
    return !std.mem.allEqual(u8, &hash, 0);
}

fn number(out: *std.crypto.hash.sha2.Sha256, value: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, value, .little);
    field(out, &bytes);
}

fn field(out: *std.crypto.hash.sha2.Sha256, value: []const u8) void {
    var len: [8]u8 = undefined;
    std.mem.writeInt(u64, &len, value.len, .little);
    out.update(&len);
    out.update(value);
}

test "literal PNG never shares the selected-JPEG ledger or borrows an issued observation" {
    const box = @import("layout");
    const h: box.HorizontalGeometry = .{ .x_px64 = 128, .width_px64 = 20 * 64, .content_px64 = 20 * 64 };
    const v: box.VerticalGeometry = .{ .y_64 = 81 * 64, .height_64 = 20 * 64 };
    const a = try Figure.Prepared.initialize(.{
        .figure = 4,
        .image = 9,
        .direct_parent = 2,
        .literal_route = "/art/known.png",
        .width = 40,
        .height = 30,
    }, .{ .above_64 = 15 * 64, .below_64 = 5 * 64 });
    const used = try a.bind(.{ .width = 120, .height = 80 }, .{
        .id = 4,
        .precise = v,
        .horizontal = h,
        .rect = h.project(v),
        .visible = null,
        .first_line = 0,
        .line_count = 0,
        .actionable = false,
    }, 2, 9, "/art/known.png");
    const host: Host = .{
        .origin = @splat(1),
        .document = @splat(2),
        .css_and_document = @splat(3),
        .document_revision = 1,
        .media_attempt = 1,
        .viewport = .{ .width = 120, .height = 80 },
        .exact_lease_path = "/art/known.png",
    };
    const key = try Key.bind(host, used);
    const another_scope = try Responsive.Request.fromSelection(
        host.origin,
        host.document,
        host.css_and_document,
        9,
        1,
        1,
        host.viewport,
        .{ .route = "/art/known.png", .width = 40, .source_size_64 = 20 * 64 },
    );
    try std.testing.expectError(error.UnobservedPendingLiteralPng, key.observe(null));
    try std.testing.expectError(error.UnobservedPendingLiteralPng, key.observe(.{
        .request_digest = another_scope.digest,
        .sequence = 1,
        .observation_digest = @splat(7),
    }));
    const pending = try key.observe(.{ .request_digest = key.digest, .sequence = 2, .observation_digest = @splat(7) });
    try std.testing.expectEqual(@as(u64, 2), pending.issued_sequence);
    var wrong = host;
    wrong.exact_lease_path = "/art/different.png";
    try std.testing.expectError(error.UnprovedPendingLiteralPng, Key.bind(wrong, used));
    wrong = host;
    wrong.media_attempt = 2;
    const different_id = try Key.bind(wrong, used);
    try std.testing.expectError(error.UnobservedPendingLiteralPng, different_id.observe(.{
        .request_digest = key.digest,
        .sequence = 2,
        .observation_digest = @splat(7),
    }));
}
