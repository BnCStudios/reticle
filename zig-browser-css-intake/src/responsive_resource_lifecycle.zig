//! Native responsive-image resource state. Observation callbacks cannot
//! fetch, invent a status, or enlarge the captured route authority.
//! A provisional reserve and the existing completed raster are different
//! products. No action or completed-frame certificate is exposed here.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");
const jpeg = @import("jpeg_header.zig");
const sizes = @import("responsive_image_sizes.zig");
const bounds = @import("background_placement_witness.zig");

pub const Digest = [32]u8;
pub const Viewport = struct { width: u32, height: u32 };
pub const Error = error{
    UnprovedResponsiveImageResource,
    UnprovedPendingResponsiveRequest,
    UnprovedPendingResponsiveGeometry,
    UnprovedResponsiveReflow,
    StaleResponsiveResourceEvent,
};

/// Keep the admitted terminal capture path exactly as before. The header
/// input is supplied by the existing digest-and-size verified image broker.
pub fn requireCompletedJpeg(selected: sizes.Result, header: ?jpeg.Dimensions) Error!jpeg.Dimensions {
    const dimensions = header orelse return error.UnprovedResponsiveImageResource;
    if (dimensions.width != selected.width) return error.UnprovedResponsiveImageResource;
    return dimensions;
}

fn nonzero(hash: Digest) bool {
    return !std.mem.allEqual(u8, &hash, 0);
}

const Sha = std.crypto.hash.sha2.Sha256;
fn field(hasher: *Sha, bytes: []const u8) void {
    var len: [8]u8 = undefined;
    std.mem.writeInt(u64, &len, bytes.len, .little);
    hasher.update(&len);
    hasher.update(bytes);
}
fn number(hasher: *Sha, n: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, n, .little);
    field(hasher, &bytes);
}

pub const Request = struct {
    digest: Digest,
    origin_digest: Digest,
    document: Digest,
    captured_css_and_document: Digest,
    source_id: u32,
    document_revision: u64,
    media_attempt: u64,
    viewport: Viewport,
    route_bytes: [512]u8 = undefined,
    route_len: u16,
    selected_width: u32,
    source_size_64: u32,

    pub fn path(self: *const Request) []const u8 {
        return self.route_bytes[0..self.route_len];
    }

    fn calculate(self: *const Request) Digest {
        var hash = Sha.init(.{});
        hash.update("native-owned-responsive-image-get/v1\x00");
        field(&hash, &self.origin_digest);
        field(&hash, &self.document);
        field(&hash, &self.captured_css_and_document);
        number(&hash, self.source_id);
        number(&hash, self.document_revision);
        number(&hash, self.media_attempt);
        number(&hash, self.viewport.width);
        number(&hash, self.viewport.height);
        field(&hash, self.path());
        number(&hash, self.selected_width);
        number(&hash, self.source_size_64);
        return hash.finalResult();
    }

    pub fn fromSelection(
        origin_digest: Digest,
        document: Digest,
        captured_css_and_document: Digest,
        source_id: u32,
        document_revision: u64,
        media_attempt: u64,
        viewport: Viewport,
        selection: sizes.Result,
    ) Error!Request {
        if (!nonzero(origin_digest) or !nonzero(document) or !nonzero(captured_css_and_document) or
            source_id == 0 or document_revision == 0 or media_attempt == 0 or
            viewport.width == 0 or viewport.height == 0 or viewport.width > 4096 or viewport.height > 4096 or
            selection.width == 0 or selection.source_size_64 == 0 or selection.route.len > 512 or
            !cascade.StaticBackground.rootResourcePath(selection.route)) return error.UnprovedPendingResponsiveRequest;

        var keyed: Request = .{
            .digest = undefined,
            .origin_digest = origin_digest,
            .document = document,
            .captured_css_and_document = captured_css_and_document,
            .source_id = source_id,
            .document_revision = document_revision,
            .media_attempt = media_attempt,
            .viewport = viewport,
            .route_len = @intCast(selection.route.len),
            .selected_width = selection.width,
            .source_size_64 = selection.source_size_64,
        };
        @memcpy(keyed.route_bytes[0..keyed.route_len], selection.route);
        keyed.digest = keyed.calculate();
        return keyed;
    }
};

pub const Issued = struct { request_digest: Digest, sequence: u64, observation_digest: Digest };
pub const Header = struct { request_digest: Digest, sequence: u64, response_digest: Digest, dimensions: jpeg.Dimensions };

/// Only a trusted host may install this observation boundary. It reads
/// already-issued/verified receipts for an exact key; no request method,
/// URL callback, cache write, or inferred 404 exists in this interface.
pub const Observer = struct {
    ctx: *const anyopaque,
    issuedPending: *const fn (*const anyopaque, Digest) ?Issued,
    observedHeader: *const fn (*const anyopaque, Digest, u64) ?Header,
};

pub const AuthorReserve = union(enum) {
    /// Native layout/cascade has independently proved both used axes.
    independent: struct { width_64: u32, height_64: u32 },
    /// Availability-dependent presentational hint, not a terminal ratio.
    fallback_ratio: struct { width_attr: u16, height_attr: u16 },
};

pub const ReserveOwner = struct {
    request_digest: Digest,
    box: layout.Box,
    reserve: AuthorReserve,
    scroll_y: u32,
    /// Native owner proof, including borders, ordinary replaced content,
    /// all containing effects and screen mapping. A reference rectangle
    /// or the filename's dimensions is not an input to this proof.
    source_owned_untransformed_unfragmented_replaced_content: bool,
};

pub const PendingFrame = struct {
    request_digest: Digest,
    issued_sequence: u64,
    author_reserve_is_fallback: bool,
    /// Transient local paint footprint. No document extents, actions,
    /// completion certificate or browser compatibility score.
    upper_bound: bounds.Rect64,
};

pub const ReflowTicket = struct {
    request_digest: Digest,
    response_sequence: u64,
    response_digest: Digest,
    next_layout_generation: u64,
};

pub const ReflowProof = struct {
    ticket: ReflowTicket,
    document: Digest,
    captured_css_and_document: Digest,
    source_id: u32,
    /// Only the successful independent final native layout/paint may
    /// provide this receipt. A header observation alone never can.
    native_receipt_digest: Digest,
};

pub const ReflowAttestor = struct {
    ctx: *const anyopaque,
    certifyComplete: *const fn (*const anyopaque, ReflowTicket) ?ReflowProof,
};
pub const ReflowResult = union(enum) { unsupported, native: ReflowAttestor };

pub const Transaction = struct {
    request: Request,
    layout_generation: u64,
    state: union(enum) {
        pending: Issued,
        requires_reflow: ReflowTicket,
        blocked,
        committed: ReflowProof,
    },

    pub fn adopt(request: Request, host: Observer, layout_generation: u64) Error!Transaction {
        if (request.route_len == 0 or request.route_len > request.route_bytes.len or
            !std.mem.eql(u8, &request.digest, &request.calculate()) or layout_generation == 0)
            return error.UnprovedPendingResponsiveRequest;
        const wire = host.issuedPending(host.ctx, request.digest) orelse return error.UnprovedPendingResponsiveRequest;
        if (!std.mem.eql(u8, &wire.request_digest, &request.digest) or wire.sequence == 0 or !nonzero(wire.observation_digest))
            return error.UnprovedPendingResponsiveRequest;
        return .{ .request = request, .layout_generation = layout_generation, .state = .{ .pending = wire } };
    }

    pub fn project(self: *const Transaction, host: Observer, owner: ReserveOwner) Error!PendingFrame {
        const issued = switch (self.state) {
            .pending => |v| v,
            else => return error.StaleResponsiveResourceEvent,
        };
        // The host must still have this exact request in flight. A
        // once-valid observation cannot outlive a received response.
        const still_pending = host.issuedPending(host.ctx, self.request.digest) orelse return error.StaleResponsiveResourceEvent;
        if (!std.meta.eql(still_pending, issued)) return error.StaleResponsiveResourceEvent;
        const verified = try proveReserve(self.request, owner);
        return .{ .request_digest = self.request.digest, .issued_sequence = issued.sequence, .author_reserve_is_fallback = verified.fallback, .upper_bound = verified.bound };
    }

    pub fn proveReserve(request: Request, owner: ReserveOwner) Error!struct { fallback: bool, bound: bounds.Rect64 } {
        if (!std.mem.eql(u8, &owner.request_digest, &request.digest) or
            !owner.source_owned_untransformed_unfragmented_replaced_content or owner.scroll_y != 0 or
            owner.box.id != request.source_id or owner.box.actionable or owner.box.line_count != 0 or
            owner.box.continuations != null or owner.box.visible != null) return error.UnprovedPendingResponsiveGeometry;

        // The renderer has both integral and precise coordinate lanes. The
        // validity of a temporary fallback does not exclude either footprint.
        const p = owner.box.rect;
        const h = owner.box.horizontal;
        const v = owner.box.precise;
        const x: i64 = if (h) |precise| precise.x_px64 else @as(i64, p.x) * 64;
        const y: i64 = if (v) |precise| precise.y_64 else @as(i64, p.y) * 64;
        const w: u64 = if (h) |precise| precise.width_px64 else @as(u64, p.width) * 64;
        const height: u64 = if (v) |precise| precise.height_64 else @as(u64, p.height) * 64;
        if (w == 0 or height == 0 or p.width == 0 or p.height == 0) return error.UnprovedPendingResponsiveGeometry;
        const fallback = switch (owner.reserve) {
            .independent => |fixed| independent: {
                if (fixed.width_64 != w or fixed.height_64 != height) return error.UnprovedPendingResponsiveGeometry;
                break :independent false;
            },
            .fallback_ratio => |hint| allowed: {
                if (hint.width_attr == 0 or hint.height_attr == 0) return error.UnprovedPendingResponsiveGeometry;
                const n = w * hint.height_attr;
                const lo = n / hint.width_attr;
                const hi = (n + hint.width_attr - 1) / hint.width_attr;
                if (height < lo or height > hi) return error.UnprovedPendingResponsiveGeometry;
                break :allowed true;
            },
        };
        const integral_x = @as(i64, p.x) * 64;
        const integral_y = @as(i64, p.y) * 64;
        const native_right = x + @as(i64, @intCast(w));
        const native_bottom = y + @as(i64, @intCast(height));
        const upper: bounds.Rect64 = .{
            .left = std.math.cast(i32, @min(x, integral_x)) orelse return error.UnprovedPendingResponsiveGeometry,
            .top = std.math.cast(i32, @min(y, integral_y)) orelse return error.UnprovedPendingResponsiveGeometry,
            .right = std.math.cast(i32, @max(native_right, integral_x + @as(i64, p.width) * 64)) orelse return error.UnprovedPendingResponsiveGeometry,
            .bottom = std.math.cast(i32, @max(native_bottom, integral_y + @as(i64, p.height) * 64)) orelse return error.UnprovedPendingResponsiveGeometry,
        };
        const aperture: bounds.Rect64 = .{ .left = 0, .top = 0, .right = @intCast(request.viewport.width * 64), .bottom = @intCast(request.viewport.height * 64) };
        if (!bounds.outsideGuardedAperture(aperture, upper)) return error.UnprovedPendingResponsiveGeometry;
        return .{ .fallback = fallback, .bound = upper };
    }

    pub fn observeLate(self: *Transaction, host: Observer, next_layout_generation: u64) Error!ReflowTicket {
        const issued = switch (self.state) {
            .pending => |v| v,
            else => return error.StaleResponsiveResourceEvent,
        };
        const found = host.observedHeader(host.ctx, self.request.digest, issued.sequence) orelse return error.UnprovedPendingResponsiveRequest;
        if (!std.mem.eql(u8, &found.request_digest, &self.request.digest) or found.sequence <= issued.sequence or
            next_layout_generation <= self.layout_generation or !nonzero(found.response_digest))
            return error.StaleResponsiveResourceEvent;
        // A real late event invalidates the old pending geometry even
        // when the product cannot reflow the corresponding response.
        if (found.dimensions.width != self.request.selected_width or found.dimensions.height == 0) {
            self.state = .blocked;
            return error.UnprovedResponsiveReflow;
        }
        const ticket: ReflowTicket = .{ .request_digest = self.request.digest, .response_sequence = found.sequence, .response_digest = found.response_digest, .next_layout_generation = next_layout_generation };
        self.state = .{ .requires_reflow = ticket };
        return ticket;
    }

    pub fn finishReflow(self: *Transaction, ticket: ReflowTicket, result: ReflowResult) Error!void {
        const expected = switch (self.state) {
            .requires_reflow => |v| v,
            else => return error.StaleResponsiveResourceEvent,
        };
        if (!std.meta.eql(expected, ticket)) return error.StaleResponsiveResourceEvent;
        switch (result) {
            .unsupported => {
                self.state = .blocked;
                return error.UnprovedResponsiveReflow;
            },
            .native => |renderer| {
                const proof = renderer.certifyComplete(renderer.ctx, expected) orelse {
                    self.state = .blocked;
                    return error.UnprovedResponsiveReflow;
                };
                if (!std.meta.eql(proof.ticket, expected) or proof.source_id != self.request.source_id or
                    !std.mem.eql(u8, &proof.document, &self.request.document) or
                    !std.mem.eql(u8, &proof.captured_css_and_document, &self.request.captured_css_and_document) or
                    !nonzero(proof.native_receipt_digest))
                {
                    self.state = .blocked;
                    return error.UnprovedResponsiveReflow;
                }
                self.layout_generation = ticket.next_layout_generation;
                self.state = .{ .committed = proof };
            },
        }
    }
};

const Probe = struct {
    pending_event: ?Issued,
    late_event: ?Header = null,
    proof: ?ReflowProof = null,

    fn issue(ctx: *const anyopaque, _: Digest) ?Issued {
        const self: *const Probe = @ptrCast(@alignCast(ctx));
        return self.pending_event;
    }

    fn header(ctx: *const anyopaque, _: Digest, _: u64) ?Header {
        const self: *const Probe = @ptrCast(@alignCast(ctx));
        return self.late_event;
    }

    fn prove(ctx: *const anyopaque, _: ReflowTicket) ?ReflowProof {
        const self: *const Probe = @ptrCast(@alignCast(ctx));
        return self.proof;
    }

    fn observer(self: *const Probe) Observer {
        return .{ .ctx = self, .issuedPending = issue, .observedHeader = header };
    }
};

fn fixtureKey(view_height: u32, route: []const u8) !Request {
    return Request.fromSelection(@splat(1), @splat(2), @splat(3), 71, 4, 1, .{ .width = 1280, .height = view_height }, .{
        .route = route,
        .width = 800,
        .source_size_64 = 624 * 64,
    });
}

fn fixtureOwner(key: Request) ReserveOwner {
    return .{
        .request_digest = key.digest,
        .box = .{
            .id = 71,
            .rect = .{ .x = 774, .y = 1695, .width = 506, .height = 253 },
            .visible = null,
            .first_line = 0,
            .line_count = 0,
            .actionable = false,
        },
        .reserve = .{ .fallback_ratio = .{ .width_attr = 1400, .height_attr = 700 } },
        .scroll_y = 0,
        .source_owned_untransformed_unfragmented_replaced_content = true,
    };
}

test "out-of-aperture pending lease preserves physical provenance through both viewport heights" {
    for ([_]u32{ 800, 1000 }) |height| {
        const key = try fixtureKey(height, "/art/example.jpg");
        const observer_host: Probe = .{ .pending_event = .{ .request_digest = key.digest, .sequence = 6, .observation_digest = @splat(4) } };
        const transaction = try Transaction.adopt(key, observer_host.observer(), 3);
        const pending = try transaction.project(observer_host.observer(), fixtureOwner(key));
        try std.testing.expect(pending.author_reserve_is_fallback);
        try std.testing.expectEqual(@as(i32, 1695 * 64), pending.upper_bound.top);
        try std.testing.expectEqual(@as(i32, 1948 * 64), pending.upper_bound.bottom);
        var unsafe = fixtureOwner(key);
        unsafe.box.rect.y = height;
        try std.testing.expectError(error.UnprovedPendingResponsiveGeometry, transaction.project(observer_host.observer(), unsafe));
        unsafe = fixtureOwner(key);
        unsafe.scroll_y = 140;
        try std.testing.expectError(error.UnprovedPendingResponsiveGeometry, transaction.project(observer_host.observer(), unsafe));
        unsafe = fixtureOwner(key);
        unsafe.box.id = 72;
        try std.testing.expectError(error.UnprovedPendingResponsiveGeometry, transaction.project(observer_host.observer(), unsafe));
        const wrong = try fixtureKey(height, "/art/other.jpg");
        try std.testing.expectError(error.UnprovedPendingResponsiveRequest, Transaction.adopt(wrong, observer_host.observer(), 3));
        const missing: Probe = .{ .pending_event = null };
        try std.testing.expectError(error.UnprovedPendingResponsiveRequest, Transaction.adopt(key, missing.observer(), 3));
    }
}

test "late verified new natural data invalidates first, and unsupported rendering cannot complete" {
    const key = try fixtureKey(800, "/art/example.jpg");
    var host: Probe = .{ .pending_event = .{ .request_digest = key.digest, .sequence = 6, .observation_digest = @splat(4) } };
    var tx = try Transaction.adopt(key, host.observer(), 3);
    const reserve = fixtureOwner(key);
    _ = try tx.project(host.observer(), reserve);
    host.late_event = .{ .request_digest = key.digest, .sequence = 6, .response_digest = @splat(5), .dimensions = .{ .width = 800, .height = 800 } };
    try std.testing.expectError(error.StaleResponsiveResourceEvent, tx.observeLate(host.observer(), 4));
    _ = try tx.project(host.observer(), reserve);
    host.pending_event = null;
    host.late_event.?.sequence = 7;
    try std.testing.expectError(error.StaleResponsiveResourceEvent, tx.project(host.observer(), reserve));
    const ticket = try tx.observeLate(host.observer(), 4);
    try std.testing.expectError(error.StaleResponsiveResourceEvent, tx.project(host.observer(), reserve));
    try std.testing.expectError(error.UnprovedResponsiveReflow, tx.finishReflow(ticket, .unsupported));
    try std.testing.expect(tx.state == .blocked);
    try std.testing.expectEqual(@as(u64, 3), tx.layout_generation);
}

test "a fully attested native commit, not a successful header alone, advances the revision" {
    const key = try fixtureKey(1000, "/art/example.jpg");
    var host: Probe = .{ .pending_event = .{ .request_digest = key.digest, .sequence = 6, .observation_digest = @splat(4) } };
    var tx = try Transaction.adopt(key, host.observer(), 8);
    host.pending_event = null;
    host.late_event = .{ .request_digest = key.digest, .sequence = 7, .response_digest = @splat(5), .dimensions = .{ .width = 800, .height = 800 } };
    const ticket = try tx.observeLate(host.observer(), 9);
    try std.testing.expectEqual(@as(u64, 8), tx.layout_generation);
    host.proof = .{ .ticket = ticket, .document = key.document, .captured_css_and_document = key.captured_css_and_document, .source_id = key.source_id, .native_receipt_digest = @splat(13) };
    try tx.finishReflow(ticket, .{ .native = .{ .ctx = &host, .certifyComplete = Probe.prove } });
    try std.testing.expect(tx.state == .committed and tx.layout_generation == 9);
    try std.testing.expectError(error.StaleResponsiveResourceEvent, tx.finishReflow(ticket, .unsupported));
}
