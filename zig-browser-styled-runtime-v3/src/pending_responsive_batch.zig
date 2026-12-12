//! A group uses existing local replay authority, not a general network
//! profile. It publishes one private aperture, then irrevocably revokes
//! it before observing, adopting or reflowing any response. Retention
//! is all-or-nothing even though each origin receipt is independent.
const std = @import("std");
const paint = @import("painter");
const bridge = @import("pending_responsive_replay.zig");
const wire = @import("transport");
const Capture = paint.OfflineImageCapture;
const R = Capture.Responsive;
const Sha = std.crypto.hash.sha2.Sha256;
const capacity = Capture.Batch.max_owners;
const schema = "zig-styled-browser/responsive-group-in-flight/1";
const max_svg = 4 * 1024 * 1024;
const literal_owner = @import("literal_group_owner.zig");
const ResourceKind = enum { literal_png };

const OwnerRow = struct {
    source_owner: u32,
    sequence: u32,
    request_sha256: [64]u8,
    owner_lease_sha256: [64]u8,
    upper_bound_px64: @FieldType(R.PendingFrame, "upper_bound"),
    reserve_is_fallback: bool,
    resource_kind: ?ResourceKind = null,
};
const ResponseRow = struct {
    source_owner: u32,
    sequence: u32,
    request_sha256: [64]u8,
    owner_lease_sha256: [64]u8,
    observed_width: ?u16 = null,
    observed_height: ?u16 = null,
    response_sha256: ?[64]u8 = null,
    state: enum { verified_header, unresolved_or_invalid },
    failure: ?[]const u8 = null,
    resource_kind: ?ResourceKind = null,
};

fn write(output: *std.Io.Writer, value: anytype) !void {
    try std.json.Stringify.value(value, .{ .emit_null_optional_fields = false }, output);
    try output.writeByte('\n');
    try output.flush();
}

fn u32Hash(hash: *Sha, n: u32) void {
    var tmp: [4]u8 = undefined;
    std.mem.writeInt(u32, &tmp, n, .little);
    hash.update(&tmp);
}

fn ownerHash(parent: R.Digest, request: R.Digest) [64]u8 {
    var hash = Sha.init(.{});
    hash.update("responsive-owner-of-bounded-group/v1\x00");
    hash.update(&parent);
    hash.update(&request);
    return std.fmt.bytesToHex(hash.finalResult(), .lower);
}

const SortKey = struct { source: u32, index: ?usize };
fn before(_: void, a: SortKey, b: SortKey) bool {
    return a.source < b.source;
}

fn block(input: bridge.Input, group_id: [64]u8, outcomes: []const ResponseRow, failure: anyerror) !void {
    try write(input.output, .{
        .schema = schema,
        .state = "blocked",
        .group_lease_sha256 = group_id,
        .invalidates_layout_generation = @as(u64, 1),
        .reason = @errorName(failure),
        .owners_in_commit_order = outcomes,
    });
}

fn validSvg(svg: []const u8) !void {
    if (svg.len == 0 or svg.len > max_svg or !std.mem.startsWith(u8, svg, "<svg"))
        return error.UnprovedPendingResponsiveGeometry;
}

pub fn run(input: bridge.Input) !void {
    const captured = input.preferences.offline_images orelse return error.UnprovedBackgroundCaptureScope;
    const group = captured.batch orelse return error.UnprovedBackgroundCaptureScope;
    if (group.count < 2 or group.count > capacity or group.replaying or captured.stage != null or
        !input.preferences.fragmentless_initial_snapshot)
        return error.UnprovedBackgroundCaptureScope;

    var private: std.Io.Writer.Allocating = .init(input.allocator);
    defer private.deinit();
    var receipt: paint.Certification = .{};
    const literal_path = captured.pendingLiteralPath();
    const count = group.count + @as(usize, @intFromBool(literal_path != null));
    if (count > capacity or (literal_path != null) != (captured.pending_literal_png_index != null))
        return error.UnprovedBackgroundCaptureScope;
    var aperture = if (literal_path) |route| try literal_owner.prepare(input, captured, route) else null;
    defer if (aperture) |*stage| stage.deinit(input.allocator);
    if (aperture == null) {
        try paint.snapshotWithTrustedFonts(input.allocator, input.html, input.options, input.preferences, input.loader, &receipt, input.fonts, &private.writer);
        try validSvg(private.written());
    }

    const first = (group.proofs[0] orelse return error.UnprovedPendingResponsiveRequest).request;
    var order: [capacity]SortKey = undefined;
    for (group.proofs[0..group.count], 0..) |maybe, idx| {
        const proof = maybe orelse return error.UnprovedPendingResponsiveRequest;
        const req = proof.request;
        if (!std.mem.eql(u8, &first.document, &req.document) or !std.mem.eql(u8, &first.captured_css_and_document, &req.captured_css_and_document) or
            !std.mem.eql(u8, &first.origin_digest, &req.origin_digest) or req.document_revision != first.document_revision or
            req.media_attempt != first.media_attempt or !std.meta.eql(first.viewport, req.viewport) or
            captured.reservationIndex(req.path()) != group.indexes[idx])
            return error.UnprovedPendingResponsiveRequest;
        _ = try R.Transaction.proveReserve(req, proof.owner);
        order[idx] = .{ .source = req.source_id, .index = idx };
    }
    const literal = if (aperture) |*stage| stage.geometry() else null;
    const literal_box = if (literal) |proof| try literal_owner.bounds(proof, first, literal_path.?) else null;
    if (literal) |proof| order[group.count] = .{ .source = proof.key.source_id, .index = null };
    std.mem.sort(SortKey, order[0..count], {}, before);
    for (order[1..count], order[0 .. count - 1]) |current, previous| {
        if (current.source <= previous.source) return error.UnprovedPendingResponsiveRequest;
    }

    // No group GET precedes successful geometry and a complete native
    // roster. No response bytes are read before the common poll sample.
    var leases: [capacity]wire.PendingImageLease = undefined;
    var opened: usize = 0;
    defer for (leases[0..opened]) |*socket| socket.close();
    var buffers: [capacity]?[]u8 = @splat(null);
    defer for (buffers[0..count]) |maybe| if (maybe) |body| input.allocator.free(body);
    const Member = struct { request: R.Digest, bound: literal_owner.Bound, fallback: bool };
    var members: [capacity]Member = undefined;
    var rows: [capacity]OwnerRow = undefined;
    var literal_position: ?usize = null;
    for (order[0..count], 0..) |key, position| {
        const member: Member = if (key.index) |slot| responsive: {
            const proof = &group.proofs[slot].?;
            const geometry = try R.Transaction.proveReserve(proof.request, proof.owner);
            if (captured.routes[group.indexes[slot]].jpeg_header) |pin|
                buffers[position] = try input.allocator.alloc(u8, pin.size);
            break :responsive .{ .request = proof.request.digest, .bound = geometry.bound, .fallback = geometry.fallback };
        } else figure: {
            literal_position = position;
            break :figure .{ .request = literal.?.key.digest, .bound = literal_box.?, .fallback = true };
        };
        members[position] = member;
        rows[position] = .{
            .source_owner = key.source,
            .sequence = @as(u32, @intCast(position)) + 1,
            .request_sha256 = std.fmt.bytesToHex(member.request, .lower),
            .owner_lease_sha256 = undefined,
            .upper_bound_px64 = member.bound,
            .reserve_is_fallback = member.fallback,
            .resource_kind = if (key.index == null) .literal_png else null,
        };
    }

    const deadline = wire.responsiveGroupDeadline(input.io);
    for (order[0..count], 0..) |key, position| {
        leases[opened] = if (key.index) |slot| responsive: {
            const proof = &group.proofs[slot].?;
            break :responsive try wire.beginStagedJpeg(input.io, input.port, proof.request.path(), if (buffers[position]) |body| body.len else 0, deadline);
        } else try wire.beginStagedUnknownPng(input.io, input.port, literal.?.key.path(), deadline);
        opened += 1;
    }
    // First shared sample admits only private raster work. If a peer
    // gets ready during that work, the final shared sample refuses.
    var sample = try wire.PendingImageLease.setReadiness(input.io, leases[0..opened], false);
    if (sample.ready or sample.expired) return error.UnprovedResponsiveBatchObservation;
    if (literal_position) |position| {
        const proof = literal.?;
        const socket = &leases[position];
        try aperture.?.paintPrivate(input.allocator, try literal_owner.issued(proof, socket, sample, rows[position].sequence), &private);
        try validSvg(private.written());
    }

    const svg = private.written();
    var native_digest: R.Digest = undefined;
    Sha.hash(svg, &native_digest, .{});
    var hash = Sha.init(.{});
    hash.update(if (literal != null) "native-mixed-literal-owner-group/v1\x00" else "native-responsive-owner-group/v1\x00");
    hash.update(&native_digest);
    u32Hash(&hash, @intCast(count));
    u32Hash(&hash, input.port);
    for (members[0..count]) |member| {
        const bound = member.bound;
        hash.update(&member.request);
        u32Hash(&hash, @bitCast(bound.left));
        u32Hash(&hash, @bitCast(bound.top));
        u32Hash(&hash, @bitCast(bound.right));
        u32Hash(&hash, @bitCast(bound.bottom));
        hash.update(&.{@intFromBool(member.fallback)});
    }
    if (literal_position) |position| {
        // Final shared socket sample only after native paint, raster
        // hashing and ordered membership hashing have all completed.
        sample = try wire.PendingImageLease.setReadiness(input.io, leases[0..opened], false);
        const proof = literal.?;
        const fresh = try literal_owner.issued(proof, &leases[position], sample, rows[position].sequence);
        _ = try proof.key.observe(fresh);
        hash.update(&fresh.observation_digest);
    }
    var moments: [32]u8 = undefined;
    std.mem.writeInt(i128, moments[0..16], sample.start_ns, .little);
    std.mem.writeInt(i128, moments[16..32], sample.end_ns, .little);
    hash.update(&moments);
    const group_key = hash.finalResult();
    const group_id = std.fmt.bytesToHex(group_key, .lower);
    for (rows[0..count], members[0..count]) |*row, member| {
        row.owner_lease_sha256 = ownerHash(group_key, member.request);
    }
    try write(input.output, .{
        .schema = schema,
        .state = "in_flight_aperture",
        .layout_generation = @as(u64, 1),
        .group_lease_sha256 = group_id,
        .native_paint_sha256 = std.fmt.bytesToHex(native_digest, .lower),
        .document_sha256 = std.fmt.bytesToHex(first.document, .lower),
        .capture_sha256 = std.fmt.bytesToHex(first.captured_css_and_document, .lower),
        .viewport = first.viewport,
        .observed_window_awake_ns = [2]i96{ sample.start_ns, sample.end_ns },
        .owners = rows[0..count],
        .svg = svg,
    });

    // The first post-publication ready-or-deadline event retires all
    // provisional owner leases before any body or replacement can be used.
    var trigger = wire.PendingImageLease.setReadiness(input.io, leases[0..opened], true) catch |err|
        return block(input, group_id, &.{}, err);
    while (!trigger.ready and !trigger.expired) {
        trigger = wire.PendingImageLease.setReadiness(input.io, leases[0..opened], true) catch |err|
            return block(input, group_id, &.{}, err);
    }
    try write(input.output, .{
        .schema = schema,
        .state = "generation_revoked",
        .invalidates_layout_generation = @as(u64, 1),
        .group_lease_sha256 = group_id,
        .cause = if (trigger.ready) "peer_ready" else "exchange_deadline",
        .owners_revoked = rows[0..count],
    });

    var outcomes: [capacity]ResponseRow = undefined;
    var prepared: [capacity][]const u8 = @splat(&.{});
    var failure: ?anyerror = null;
    for (order[0..count], rows[0..count], 0..) |key, expected, pos| {
        var observed: ResponseRow = .{
            .source_owner = expected.source_owner,
            .sequence = expected.sequence,
            .request_sha256 = expected.request_sha256,
            .owner_lease_sha256 = expected.owner_lease_sha256,
            .state = .unresolved_or_invalid,
            .resource_kind = expected.resource_kind,
        };
        if (trigger.expired and !trigger.ready) {
            observed.failure = @errorName(error.ReadTimeout);
            failure = failure orelse error.ReadTimeout;
        } else if (key.index == null or buffers[pos] == null) {
            // The readiness set can observe an unknown peer event but
            // has no authority to read even its response head.
            observed.failure = @errorName(error.UnprovedResponsiveImageResource);
            failure = failure orelse error.UnprovedResponsiveImageResource;
        } else positive: {
            const body = wire.finishStagedJpeg(&leases[pos], buffers[pos]) catch |err| {
                failure = failure orelse err;
                observed.failure = @errorName(err);
                break :positive;
            };
            const dims = captured.inspectBatchResponse(key.index.?, body) catch |err| {
                failure = failure orelse err;
                observed.failure = @errorName(err);
                break :positive;
            };
            prepared[key.index.?] = body;
            observed.state = .verified_header;
            observed.observed_width = dims.width;
            observed.observed_height = dims.height;
            observed.response_sha256 = std.fmt.bytesToHex(captured.routes[group.indexes[key.index.?]].jpeg_header.?.sha256, .lower);
        }
        outcomes[pos] = observed;
    }
    if (failure) |err| return block(input, group_id, outcomes[0..count], err);
    if (literal != null) return block(input, group_id, outcomes[0..count], error.UnprovedResponsiveImageResource);
    captured.adoptBatchResponses(prepared[0..group.count]) catch |err| return block(input, group_id, outcomes[0..count], err);

    var second: std.Io.Writer.Allocating = .init(input.allocator);
    defer second.deinit();
    receipt = .{};
    paint.snapshotWithTrustedFonts(input.allocator, input.html, input.options, input.preferences, input.loader, &receipt, input.fonts, &second.writer) catch |err| return block(input, group_id, outcomes[0..count], err);
    const Complete = struct {
        schema: []const u8,
        svg: []const u8,
        certificate: struct { document_sha256: []const u8, source_sha256: []const u8 },
    };
    const parsed = std.json.parseFromSlice(Complete, input.allocator, second.written(), .{ .ignore_unknown_fields = true }) catch |err| return block(input, group_id, outcomes[0..count], err);
    defer parsed.deinit();
    const next = parsed.value;
    if (!std.mem.eql(u8, next.schema, "zig-styled-browser/1") or !std.mem.eql(u8, next.certificate.source_sha256, &receipt.source_sha256) or
        !std.mem.eql(u8, next.certificate.document_sha256, &std.fmt.bytesToHex(first.document, .lower)) or
        next.svg.len == 0 or next.svg.len > max_svg or !std.mem.startsWith(u8, next.svg, "<svg"))
        return block(input, group_id, outcomes[0..count], error.UnprovedResponsiveReflow);
    var final_native: R.Digest = undefined;
    Sha.hash(second.written(), &final_native, .{});
    try write(input.output, .{
        .schema = schema,
        .state = "native_initial_reflow",
        .layout_generation = @as(u64, 2),
        .group_lease_sha256 = group_id,
        .owners_in_commit_order = outcomes[0..count],
        .native_snapshot_sha256 = std.fmt.bytesToHex(final_native, .lower),
        .source_sha256 = next.certificate.source_sha256,
        .svg = next.svg,
    });
}
