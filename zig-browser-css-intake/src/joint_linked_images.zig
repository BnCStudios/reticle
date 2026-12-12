//! Joint input proof. This matches two passive evidence streams but grants
//! no mask/image ink, clipping, container evaluation or selector authority.
const std = @import("std");
const images = @import("offline_image_capture.zig");
const owners = @import("grouped_mask_source.zig");
pub const Held = error{UnprovedJointLinkedImageSource};
const Sha = std.crypto.hash.sha2.Sha256;
pub const Stamp = struct { doc: [32]u8, transcript: [32]u8, sheets: usize };
pub const Source = struct {
    epoch: owners.Epoch,
    input: Stamp,
    group: owners.Owner,
    statuses: [6]images.Status,
};

pub fn missingOnly(capture: *const images.Capture) bool {
    if (capture.routes.len != 6) return false;
    for (capture.routes, 0..) |row, i| {
        if (!images.rootResourcePath(row.path) or row.svg != null or row.png != null or row.png_rgb8 or row.jpeg_header != null or row.picture != null)
            return false;
        for (capture.routes[0..i]) |prior| if (std.mem.eql(u8, prior.path, row.path)) return false;
    }
    return true;
}

pub const Stream = struct {
    raw: images.Transcript,
    sheets: usize = 0,
    doc: [32]u8,
    pub fn init(capture: *const images.Capture, html: []const u8) Stream {
        var digest: [32]u8 = undefined;
        Sha.hash(html, &digest, .{});
        return .{ .raw = images.Transcript.init(capture.origin, capture.document_path, html), .doc = digest };
    }

    /// Borrowed bytes are checked while the actual linked plan still owns
    /// its active identity. Caller must invoke after successful begin.
    pub fn consume(self: *Stream, ordinal: usize, locator: []const u8, raw: []const u8, preamble: usize, observation: anytype) Held!void {
        var path: [32]u8 = undefined;
        var body: [32]u8 = undefined;
        Sha.hash(locator, &path, .{});
        Sha.hash(raw, &body, .{});
        if (self.sheets == 4 or ordinal != self.sheets or observation.ordinal != ordinal or locator.len == 0 or
            observation.total_len != raw.len or observation.preamble != preamble or preamble > raw.len or
            !std.mem.eql(u8, &path, &observation.path_sha) or !std.mem.eql(u8, &body, &observation.body_sha))
            return error.UnprovedJointLinkedImageSource;
        self.raw.append(raw);
        self.sheets += 1;
    }

    pub fn finish(self: Stream, capture: *const images.Capture) Held!Stamp {
        const actual = self.raw.finish();
        if (self.sheets != 4 or !capture.verified or !missingOnly(capture) or !std.mem.eql(u8, &actual, &capture.expected))
            return error.UnprovedJointLinkedImageSource;
        return .{ .doc = self.doc, .transcript = actual, .sheets = self.sheets };
    }
};

pub fn bind(stamp: Stamp, group: owners.Owner, capture: *const images.Capture) Held!Source {
    if (!capture.verified or !missingOnly(capture) or group.epoch.generation == 0 or stamp.sheets != 4 or
        !std.mem.eql(u8, &stamp.doc, &group.epoch.document_sha256) or !std.mem.eql(u8, &stamp.transcript, &capture.expected))
        return error.UnprovedJointLinkedImageSource;
    var result: Source = .{ .epoch = group.epoch, .input = stamp, .group = group, .statuses = undefined };
    for (group.images, &result.statuses, 0..) |owner, *status, i| {
        if (!owner.empty_alt or !images.rootResourcePath(owner.route)) return error.UnprovedJointLinkedImageSource;
        for (group.images[0..i]) |prior| {
            if (owner.node == prior.node or std.mem.eql(u8, owner.route, prior.route)) return error.UnprovedJointLinkedImageSource;
        }
        const route = for (capture.routes) |r| {
            if (std.mem.eql(u8, r.path, owner.route)) break r;
        } else return error.UnprovedJointLinkedImageSource;
        if (route.bytes != null or route.picture_geometry != null) return error.UnprovedJointLinkedImageSource;
        status.* = route.status orelse return error.UnprovedJointLinkedImageSource;
    }
    return result;
}
