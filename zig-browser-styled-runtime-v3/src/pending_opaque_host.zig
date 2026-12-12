//! Separate zero-read, all-owner initial raster. Ordinary archived material
//! is verified by the unchanged completed broker before an opaque send.
const std = @import("std");
const paint = @import("painter");
const capture = paint.OfflineImageCapture;
const roster = capture.PendingOnly;
const media = capture.Responsive;
const bridge = @import("pending_responsive_replay.zig");
const wire = @import("transport");
const Sha = std.crypto.hash.sha2.Sha256;
const schema = "zig-styled-browser/opaque-image-aperture/1";
const max_svg = 4 * 1024 * 1024;

/// Allocated only upon a valid explicit opt-in. Borrowed CLI argument
/// strings persist itself here, but the active Roster owns every path.
pub const Arguments = struct {
    entries: [roster.max_opaque]roster.Offer = undefined,
    count: usize,

    pub fn validateOne(kind: roster.Kind, path: []const u8) !void {
        if (path.len > 512 or !capture.rootResourcePath(path) or
            (kind == .literal_png and !std.mem.endsWith(u8, path, ".png")))
            return error.UnprovedOpaqueRoster;
    }

    pub fn add(self: *Arguments, kind: roster.Kind, path: []const u8) !void {
        try validateOne(kind, path);
        if (self.count == self.entries.len) return error.UnprovedOpaqueRoster;
        for (self.entries[0..self.count]) |past| {
            if (std.mem.eql(u8, path, past.path) or (kind == .literal_png and past.kind == .literal_png))
                return error.UnprovedOpaqueRoster;
        }
        self.entries[self.count] = .{ .path = path, .kind = kind };
        self.count += 1;
    }

    pub fn checkDisjoint(self: *const Arguments, ordinary: []const capture.Route, document: []const u8, sheets: []const []const u8) !void {
        if (self.count < 2 or ordinary.len == 0 or ordinary.len > capture.max_routes)
            return error.UnprovedOpaqueRoster;
        for (self.entries[0..self.count]) |entry| {
            if (std.mem.eql(u8, entry.path, document)) return error.UnprovedOpaqueRoster;
            for (ordinary) |row| if (std.mem.eql(u8, entry.path, row.path)) return error.UnprovedOpaqueRoster;
            for (sheets) |sheet| if (std.mem.eql(u8, entry.path, sheet)) return error.UnprovedOpaqueRoster;
        }
    }
};

const Bound = @FieldType(media.PendingFrame, "upper_bound");
const Row = struct { native_source: u32, kind: roster.Kind, request_sha256: [64]u8, order: u32, bound_px64: Bound };
const Sample = struct { witness: roster.Witness, literal: ?media.Issued };

fn observe(group: *const roster.Roster, members: []const roster.Ordered, leases: []const wire.PendingImageLease, io: std.Io) !Sample {
    if (members.len != leases.len) return error.UnprovedResponsiveBatchObservation;
    const ready = try wire.PendingImageLease.setReadiness(io, leases, false);
    if (ready.ready or ready.expired) return error.UnprovedResponsiveBatchObservation;
    var issued: [roster.max_opaque]roster.Issue = undefined;
    var literal_pos: ?usize = null;
    for (members, leases, issued[0..members.len], 0..) |entry, *socket, *slot, i| {
        slot.* = .{ .slot = entry.slot, .native_key = entry.summary.key, .sent_wire_digest = try socket.opaqueWrittenRequest(try group.rootPath(entry.slot), ready.start_ns) };
        if (entry.summary.kind == .literal_png) {
            if (literal_pos != null) return error.UnprovedOpaqueSource;
            literal_pos = i;
        }
    }
    const witness = try group.sealSharedSample(issued[0..members.len], ready.start_ns, ready.end_ns);
    return .{
        .witness = witness,
        .literal = if (literal_pos) |index| .{
            .request_digest = members[index].summary.key,
            .sequence = @as(u64, @intCast(index)) + 1,
            .observation_digest = witness.digest,
        } else null,
    };
}

fn finish(output: *std.Io.Writer, id: [64]u8, reason: []const u8) !void {
    try encode(output, .{ .schema = schema, .state = "generation_revoked", .invalidates_layout_generation = @as(u64, 1), .lease_sha256 = id, .cause = reason });
}

fn encode(output: *std.Io.Writer, item: anytype) !void {
    try std.json.Stringify.value(item, .{ .emit_null_optional_fields = false }, output);
    try output.writeByte('\n');
    try output.flush();
}

pub fn run(input: bridge.Input, explicit: *const Arguments) !void {
    const ordinary = input.preferences.offline_images orelse return error.UnprovedBackgroundCaptureScope;
    if (ordinary.pending_only != null or ordinary.verified or ordinary.envelope != .ordinary or
        ordinary.stage != null or ordinary.batch != null or ordinary.pending_literal_png_index != null or
        !input.preferences.fragmentless_initial_snapshot or input.options.scroll_y != 0 or input.port < 1024 or
        ordinary.routes.len == 0 or ordinary.routes.len > capture.max_routes)
        return error.UnprovedBackgroundCaptureScope;
    const fonts = input.fonts orelse return error.UnprovedOpaqueGeometry;
    var material_paths: [capture.max_routes][]const u8 = undefined;
    for (ordinary.routes, 0..) |r, i| material_paths[i] = r.path;
    var actual_origin: media.Digest = undefined;
    var actual_document: media.Digest = undefined;
    Sha.hash(ordinary.origin, &actual_origin, .{});
    Sha.hash(input.html, &actual_document, .{});
    const group = try roster.Roster.acquire(input.allocator, .{
        .origin = actual_origin,
        .document = actual_document,
        .css_and_document = ordinary.expected,
        .revision = 1,
        .media_attempt = 1,
        .viewport = .{ .width = input.options.width, .height = input.options.height },
    }, material_paths[0..ordinary.routes.len], explicit.entries[0..explicit.count]);
    defer group.close(input.allocator);
    ordinary.pending_only = group;
    defer ordinary.pending_only = null;
    const offer: ?paint.PendingLiteralFigureHost = if (group.literalRoot()) |route| .{
        .origin = actual_origin,
        .document = actual_document,
        .css_and_document = ordinary.expected,
        .document_revision = 1,
        .media_attempt = 1,
        .viewport = group.frame.viewport,
        .exact_lease_path = route,
    } else null;
    var prefs = input.preferences;
    prefs.pending_literal_figure = if (offer) |*active| active else null;
    const frame = try paint.preparePrivateLiteralAperture(input.allocator, input.html, input.options, prefs, input.loader, fonts);
    defer frame.deinit(input.allocator);
    // Seal the full ordinary positive outcomes independently; the opaque
    // table can never settle, conceal, or replace this receipt.
    const material_digest = try ordinary.receiptDigest();
    // No opaque GET before actual complete style/layout/effects owner
    // census and disjoint positive broker verification.
    var order: [roster.max_opaque]roster.Ordered = undefined;
    const complete = try group.ordered(&order);
    var sockets: [roster.max_opaque]wire.PendingImageLease = undefined;
    var opened: usize = 0;
    defer for (sockets[0..opened]) |*stream| stream.close();
    const deadline = wire.responsiveGroupDeadline(input.io);
    var rows: [roster.max_opaque]Row = undefined;
    for (complete, 0..) |entry, i| {
        sockets[i] = try wire.beginOpaqueInitialImage(input.io, input.port, try group.rootPath(entry.slot), deadline);
        opened += 1;
        rows[i] = .{
            .native_source = entry.summary.source_id,
            .kind = entry.summary.kind,
            .request_sha256 = std.fmt.bytesToHex(entry.summary.key, .lower),
            .order = @as(u32, @intCast(i)) + 1,
            .bound_px64 = entry.summary.bound,
        };
    }
    const live = try observe(group, complete, sockets[0..opened], input.io);
    var private: std.Io.Writer.Allocating = .init(input.allocator);
    defer private.deinit();
    try frame.paintOpaquePrivate(input.allocator, live.literal, live.witness, &private);
    const svg = private.written();
    if (svg.len == 0 or svg.len > max_svg or !std.mem.startsWith(u8, svg, "<svg"))
        return error.UnprovedPendingResponsiveGeometry;
    var paint_digest: media.Digest = undefined;
    Sha.hash(svg, &paint_digest, .{});
    // This fresh current sample corresponds to all exact owners after
    // all retained private native raster and geometry work.
    const final = try observe(group, complete, sockets[0..opened], input.io);
    if (group.literalRoot() != null) _ = try frame.geometry().key.observe(final.literal);
    var digest = Sha.init(.{});
    digest.update("native-zero-read-initial-aperture/v1\x00");
    digest.update(&paint_digest);
    digest.update(&material_digest);
    digest.update(&final.witness.digest);
    const id = std.fmt.bytesToHex(digest.finalResult(), .lower);
    try encode(input.output, .{
        .schema = schema,
        .state = "in_flight_aperture",
        .layout_generation = @as(u64, 1),
        .lease_sha256 = id,
        .svg = svg,
        .native_paint_sha256 = std.fmt.bytesToHex(paint_digest, .lower),
        .document_sha256 = std.fmt.bytesToHex(actual_document, .lower),
        .capture_sha256 = std.fmt.bytesToHex(ordinary.expected, .lower),
        .material_sha256 = std.fmt.bytesToHex(material_digest, .lower),
        .viewport = group.frame.viewport,
        .owners = rows[0..opened],
        .observed_window_awake_ns = [2]i96{ final.witness.observed_start_ns, final.witness.observed_end_ns },
    });
    while (true) {
        const later = wire.PendingImageLease.setReadiness(input.io, sockets[0..opened], true) catch
            return finish(input.output, id, "observation_lost");
        if (later.ready) return finish(input.output, id, "peer_ready");
        if (later.expired) return finish(input.output, id, "exchange_deadline");
    }
    // No finish/read/response parser or commit capability in this host.
}
