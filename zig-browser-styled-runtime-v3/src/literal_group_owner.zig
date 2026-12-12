//! Host-side authority for one unknown literal Figure image in the existing
//! strict initial-image group. No response bytes/status or completion grant.
const std = @import("std");
const paint = @import("painter");
const bridge = @import("pending_responsive_replay.zig");
const wire = @import("transport");
const Capture = paint.OfflineImageCapture;
const R = Capture.Responsive;
const Sha = std.crypto.hash.sha2.Sha256;
pub const Bound = @FieldType(R.PendingFrame, "upper_bound");

pub fn prepare(input: bridge.Input, captured: *const Capture.Capture, route: []const u8) !paint.PrivateLiteralAperture {
    const exact = captured.pendingLiteralPath() orelse return error.UnprovedPendingLiteralFigureSource;
    if (!std.mem.eql(u8, exact, route) or input.preferences.pending_literal_figure != null)
        return error.UnprovedPendingLiteralFigureSource;
    var origin: R.Digest = undefined;
    var document: R.Digest = undefined;
    Sha.hash(captured.origin, &origin, .{});
    Sha.hash(input.html, &document, .{});
    const offer: paint.PendingLiteralFigureHost = .{
        .origin = origin,
        .document = document,
        .css_and_document = captured.expected,
        .document_revision = 1,
        .media_attempt = 1,
        .viewport = .{ .width = input.options.width, .height = input.options.height },
        .exact_lease_path = exact,
    };
    var prefs = input.preferences;
    prefs.pending_literal_figure = &offer;
    return paint.preparePrivateLiteralAperture(input.allocator, input.html, input.options, prefs, input.loader, input.fonts orelse return error.UnprovedPendingLiteralFigureSource);
}

pub fn bounds(proof: *const paint.PendingLiteralFigureProof, first: R.Request, path: []const u8) !Bound {
    const key = &proof.key;
    if (!std.mem.eql(u8, &first.document, &key.document) or
        !std.mem.eql(u8, &first.captured_css_and_document, &key.css_and_document) or
        !std.mem.eql(u8, &first.origin_digest, &key.origin) or !std.mem.eql(u8, path, key.path()) or
        first.document_revision != key.document_revision or first.media_attempt != key.media_attempt or
        !std.meta.eql(first.viewport, key.viewport) or proof.child.id != key.source_id or
        proof.child.visible != null or proof.child.actionable)
        return error.UnprovedPendingLiteralFigureGeometry;
    const horizontal = proof.child.horizontal orelse return error.UnprovedPendingLiteralFigureGeometry;
    const vertical = proof.child.precise orelse return error.UnprovedPendingLiteralFigureGeometry;
    if (horizontal.width_px64 == 0 or vertical.height_64 == 0 or vertical.y_64 <= @as(u64, key.viewport.height) * 64)
        return error.UnprovedPendingLiteralFigureGeometry;
    const right = @as(u64, horizontal.x_px64) + horizontal.width_px64;
    const bottom = @as(u64, vertical.y_64) + vertical.height_64;
    return .{
        .left = std.math.cast(i32, horizontal.x_px64) orelse return error.UnprovedPendingLiteralFigureGeometry,
        .top = std.math.cast(i32, vertical.y_64) orelse return error.UnprovedPendingLiteralFigureGeometry,
        .right = std.math.cast(i32, right) orelse return error.UnprovedPendingLiteralFigureGeometry,
        .bottom = std.math.cast(i32, bottom) orelse return error.UnprovedPendingLiteralFigureGeometry,
    };
}

pub fn issued(proof: *const paint.PendingLiteralFigureProof, socket: *const wire.PendingImageLease, sample: wire.PendingImageLease.Readiness, sequence: u32) !R.Issued {
    if (sample.ready or sample.expired or sample.start_ns > sample.end_ns or sequence == 0)
        return error.UnprovedResponsiveBatchObservation;
    const exact = try socket.opaqueWrittenRequest(proof.key.path(), sample.start_ns);
    var frame: [36]u8 = undefined;
    std.mem.writeInt(i128, frame[0..16], sample.start_ns, .little);
    std.mem.writeInt(i128, frame[16..32], sample.end_ns, .little);
    std.mem.writeInt(u32, frame[32..36], sequence, .little);
    var hash = Sha.init(.{});
    hash.update("native-opaque-literal-figure-observation/v1\x00");
    hash.update(&proof.key.digest);
    hash.update(&exact);
    hash.update(&frame);
    return .{ .request_digest = proof.key.digest, .sequence = sequence, .observation_digest = hash.finalResult() };
}
