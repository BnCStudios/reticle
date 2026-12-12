//! Closed conditional HTTP contract for the explicit local GET profile.
//! It receives a real response head, not instructions from page content.
//! This never interprets partial author bytes as a validator or a 304 body.
const std = @import("std");

pub const Tag = struct {
    bytes: [96]u8 = @splat(0),
    len: u8,

    pub fn strong(raw: []const u8) ?Tag {
        if (raw.len < 2 or raw.len > 96 or raw[0] != '"' or raw[raw.len - 1] != '"') return null;
        for (raw[1 .. raw.len - 1]) |c| {
            if (c < 0x21 or c > 0x7e or c == '"' or c == '\\' or c == ',') return null;
        }
        var out: Tag = .{ .len = @intCast(raw.len) };
        @memcpy(out.bytes[0..raw.len], raw);
        return out;
    }

    pub fn value(self: *const Tag) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Prior = struct { validator: Tag, bytes: usize };
pub const Result = union(enum) { fetched: ?Tag, not_modified: bool };

fn named(header: anytype, name: []const u8) bool {
    return std.ascii.eqlIgnoreCase(header.name, name);
}
fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, " \t");
}

/// Only explicit, familiar local caching directives are eligible. Other
/// values still load on a valid 200 but do not grant cache retention.
fn reusable(raw: []const u8) ?bool {
    var allowed = false;
    var by_comma = std.mem.splitScalar(u8, raw, ',');
    while (by_comma.next()) |part| {
        const item = trim(part);
        if (std.ascii.eqlIgnoreCase(item, "no-store")) return false;
        if (std.ascii.eqlIgnoreCase(item, "no-cache")) {
            allowed = true;
            continue;
        }
        if (std.ascii.eqlIgnoreCase(item, "private") or std.ascii.eqlIgnoreCase(item, "must-revalidate"))
            continue;
        if (std.ascii.startsWithIgnoreCase(item, "max-age=")) {
            const raw_seconds = item["max-age=".len..];
            if (raw_seconds.len == 0) return null;
            for (raw_seconds) |c| if (!std.ascii.isDigit(c)) return null;
            _ = std.fmt.parseInt(u32, raw_seconds, 10) catch return null;
            allowed = true;
            continue;
        }
        return null;
    }
    return allowed;
}

pub fn classify(status: u16, headers: anytype, initial_body_len: usize, framed_length: ?u64, expected_media: []const u8, prior: ?Prior) !Result {
    if (status != 200 and status != 304) return error.UnexpectedStatus;
    var media: usize = 0;
    var validators: usize = 0;
    var current: ?Tag = null;
    var policy_seen = false;
    var policy: ?bool = null;
    var unowned = false;
    var incompatible = false;
    for (headers) |h| {
        if (named(h, "Content-Type")) {
            media += 1;
            const value = trim(h.value);
            const bare = std.ascii.eqlIgnoreCase(value, expected_media);
            if (!bare and !(std.ascii.startsWithIgnoreCase(value, expected_media) and
                (std.ascii.eqlIgnoreCase(value[expected_media.len..], "; charset=utf-8") or
                    std.ascii.eqlIgnoreCase(value[expected_media.len..], ";charset=utf-8"))))
                return error.UnprovedRevalidationMedia;
        } else if (named(h, "ETag")) {
            validators += 1;
            current = Tag.strong(trim(h.value));
        } else if (named(h, "Cache-Control")) {
            if (policy_seen) unowned = true;
            policy_seen = true;
            policy = reusable(h.value);
        } else if (named(h, "Vary") or named(h, "Set-Cookie") or named(h, "Content-Location")) {
            unowned = true;
        } else if (named(h, "Content-Encoding") or named(h, "Refresh") or named(h, "Content-Range")) {
            incompatible = true;
        } else if (status == 304 and named(h, "Transfer-Encoding")) {
            incompatible = true;
        }
    }
    if (incompatible or media > 1) return error.UnprovedRevalidationMedia;
    if (status == 200) {
        if (media != 1) return error.UnprovedRevalidationMedia;
        if (validators != 1 or unowned or !(policy orelse false)) return .{ .fetched = null };
        return .{ .fetched = current };
    }
    const old = prior orelse return error.UnexpectedNotModified;
    if (validators != 1 or current == null or !std.mem.eql(u8, current.?.value(), old.validator.value()) or
        unowned or media != 0 or initial_body_len != 0 or (framed_length != null and framed_length.? != old.bytes) or
        (policy_seen and policy == null))
        return error.UnprovedNotModified;
    // A matching response can mark old bytes non-storable. They are valid
    // for this in-flight render only and cannot validate the next request.
    return .{ .not_modified = policy orelse true };
}

test "304 binds real strong tag and transport, no-store retires ownership" {
    const H = struct { name: []const u8, value: []const u8 };
    const req: Prior = .{ .validator = Tag.strong("\"edge\"").?, .bytes = 9 };
    const headers = &[_]H{.{ .name = "ETag", .value = "\"edge\"" }};
    try std.testing.expect((try classify(304, headers, 0, 9, "text/css", req)).not_modified);
    try std.testing.expectError(error.UnexpectedNotModified, classify(304, headers, 0, null, "text/css", null));
    try std.testing.expectError(error.UnprovedNotModified, classify(304, headers, 1, null, "text/css", req));
    try std.testing.expectError(error.UnprovedNotModified, classify(304, headers, 0, 8, "text/css", req));
    try std.testing.expectError(error.UnprovedNotModified, classify(304, &[_]H{.{ .name = "ETag", .value = "W/\"edge\"" }}, 0, null, "text/css", req));
    try std.testing.expect(!(try classify(304, &[_]H{ headers[0], .{ .name = "Cache-Control", .value = "no-store" } }, 0, null, "text/css", req)).not_modified);
    const mime = H{ .name = "Content-Type", .value = "text/css; charset=utf-8" };
    const cache = H{ .name = "Cache-Control", .value = "private, no-cache" };
    try std.testing.expect((try classify(200, &[_]H{ mime, cache, headers[0] }, 0, null, "text/css", null)).fetched != null);
    try std.testing.expect((try classify(200, &[_]H{ mime, cache, headers[0], .{ .name = "Vary", .value = "Accept" } }, 0, null, "text/css", null)).fetched == null);
    try std.testing.expect((try classify(200, &[_]H{ mime, headers[0] }, 0, null, "text/css", null)).fetched == null);
}
