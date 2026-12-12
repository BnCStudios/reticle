//! Joint input proof. This matches two passive evidence streams but grants
//! no mask/image ink, clipping, container evaluation or selector authority.
const std = @import("std");
const images = @import("offline_image_capture.zig");
const owners = @import("grouped_mask_source.zig");
const dom = @import("dom");
const mask_scope = @import("linked_mask_type_scope.zig");
const inline_mask = @import("svg_mask_inline.zig");
pub const Held = error{UnprovedJointLinkedImageSource};
const Sha = std.crypto.hash.sha2.Sha256;
pub const Stamp = struct { doc: [32]u8, transcript: [32]u8, sheets: usize, no_mask_writer: bool };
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
    no_mask_writer: bool = true,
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
        // Only the raw, active, identity-checked author's bytes count.
        // A flattened/unsupported branch cannot erase a possible writer.
        if (self.no_mask_writer) mask_scope.proveNoWriter(raw[preamble..]) catch {
            self.no_mask_writer = false;
        };
        self.raw.append(raw);
        self.sheets += 1;
    }

    pub fn finish(self: Stream, capture: *const images.Capture) Held!Stamp {
        const actual = self.raw.finish();
        if (self.sheets != 4 or !capture.verified or !missingOnly(capture) or !std.mem.eql(u8, &actual, &capture.expected))
            return error.UnprovedJointLinkedImageSource;
        return .{ .doc = self.doc, .transcript = actual, .sheets = self.sheets, .no_mask_writer = self.no_mask_writer };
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

/// Typed source-owner mode, still distinct from used consumer mode,
/// geometry, filter surfaces and raster output. Must not be used to spin
/// a source-only pass into authority to publish a Frame.
pub const GroupedDefinition = struct {
    epoch: owners.Epoch,
    owner: inline_mask.Witness,
    source_transcript: [32]u8,
};
pub fn definition(source: Source, document: dom.Document, indexed_raw: ?[]const u8) ?GroupedDefinition {
    const raw = indexed_raw orelse return null;
    const owner = source.group;
    if (!source.input.no_mask_writer or source.input.sheets != 4 or source.epoch.generation == 0 or
        owner.epoch.generation != source.epoch.generation or
        !std.mem.eql(u8, &source.epoch.document_sha256, &source.input.doc) or
        !std.mem.eql(u8, &source.epoch.document_sha256, &owner.epoch.document_sha256) or
        raw.ptr != owner.source_style.ptr or raw.len != owner.source_style.len or
        owner.mask >= document.nodes.len or !dom.eq(document.nodes[owner.mask].value, "mask"))
        return null;
    // An out-of-defs SMIL element can target the local id via href. A
    // scripts-off CSS snapshot alone does not settle that timeline.
    for (document.nodes) |node| if (node.kind == .element and
        (dom.eq(node.value, "animate") or dom.eq(node.value, "set") or dom.eq(node.value, "animateTransform") or
            dom.eq(node.value, "animateMotion") or dom.eq(node.value, "animateColor") or dom.eq(node.value, "discard")))
        return null;
    const mode = inline_mask.parse(raw) catch return null;
    return .{
        .epoch = source.epoch,
        .owner = .{ .node = owner.mask, .raw = raw, .mode = mode },
        .source_transcript = source.input.transcript,
    };
}
