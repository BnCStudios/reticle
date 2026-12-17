const std = @import("std");
const caisson = @import("caisson");

pub const MAX_ORIGIN_LEN: usize = 128;
pub const MAX_RECEIPTS: usize = 64;
pub const MAX_CAPSULE_WIRE_LEN: usize = caisson.vault.MAX_BUCKET_LEN + 4096;
pub const MAX_TAG_LEN: usize = caisson.revocation.MAX_TAG_LEN;
pub const HANDLE_KEY_LEN: usize = caisson.capability_handle.KEY_LEN;
pub const HANDLE_MAX_LEN: usize = caisson.capability_handle.MAX_HANDLE_LEN;
pub const CAPSULE_ID_LEN: usize = caisson.revocation.CAPSULE_ID_LEN;
pub const ORIGIN_HASH_LEN: usize = 16;
pub const SINK_DIGEST_LEN: usize = 16;

pub const Route = enum(u8) {
    read_summary = 1,
    export_note = 2,

    pub fn method(self: Route) []const u8 {
        return switch (self) {
            .read_summary => "GET",
            .export_note => "POST",
        };
    }

    pub fn methodMask(self: Route) caisson.capsule.MethodMask {
        return switch (self) {
            .read_summary => .{ .get = true },
            .export_note => .{ .post = true },
        };
    }

    pub fn name(self: Route) []const u8 {
        return switch (self) {
            .read_summary => "read-summary",
            .export_note => "export-note",
        };
    }
};

pub const Verdict = enum(u8) {
    allowed = 1,
    invalid_origin = 2,
    invalid_session = 3,
    route_denied = 4,
    handle_rejected = 5,
    capsule_revoked = 6,
    capsule_expired = 7,
    capsule_tampered = 8,
    scope_denied = 9,
    pop_denied = 10,
    receipt_log_full = 11,

    pub fn name(self: Verdict) []const u8 {
        return switch (self) {
            .allowed => "allowed",
            .invalid_origin => "invalid-origin",
            .invalid_session => "invalid-session",
            .route_denied => "route-denied",
            .handle_rejected => "handle-rejected",
            .capsule_revoked => "capsule-revoked",
            .capsule_expired => "capsule-expired",
            .capsule_tampered => "capsule-tampered",
            .scope_denied => "scope-denied",
            .pop_denied => "pop-denied",
            .receipt_log_full => "receipt-log-full",
        };
    }
};

pub const Error = error{
    InvalidOrigin,
    InvalidSession,
    InvalidScope,
    InvalidInput,
    BufferTooSmall,
    ReceiptLogFull,
};

pub const OriginSession = struct {
    origin: []const u8,
    session_id: u64,
    document_generation: u64,

    pub fn validate(self: OriginSession) Error!void {
        if (self.origin.len == 0 or self.origin.len > MAX_ORIGIN_LEN) {
            return error.InvalidOrigin;
        }
        if (self.session_id == 0 or self.document_generation == 0) {
            return error.InvalidSession;
        }
        for (self.origin) |ch| {
            if (ch <= 0x20 or ch >= 0x7f or ch == '*' or ch == '/' or ch == '\\' or ch == '@') {
                return error.InvalidOrigin;
            }
        }
    }

    pub fn digest(self: OriginSession) [ORIGIN_HASH_LEN]u8 {
        var h = std.crypto.hash.Blake3.init(.{});
        h.update("b20-origin-session-v1\x00");
        var buf8: [8]u8 = undefined;
        for (self.origin) |ch| {
            h.update(&.{std.ascii.toLower(ch)});
        }
        h.update(&.{0});
        std.mem.writeInt(u64, &buf8, self.session_id, .little);
        h.update(&buf8);
        std.mem.writeInt(u64, &buf8, self.document_generation, .little);
        h.update(&buf8);
        var out: [ORIGIN_HASH_LEN]u8 = undefined;
        h.final(&out);
        return out;
    }

    pub fn sessionTag(self: OriginSession, out: *[MAX_TAG_LEN]u8) []const u8 {
        const d = self.digest();
        const hex = "0123456789abcdef";
        out[0] = 's';
        out[1] = '-';
        for (0..8) |i| {
            out[2 + i * 2] = hex[d[i] >> 4];
            out[2 + i * 2 + 1] = hex[d[i] & 0x0f];
        }
        return out[0..18];
    }
};

pub const PageActionClaim = struct {
    rendered_label: []const u8,
    action_id: u32,
    claimed_route: Route,
};

pub const PopProof = struct {
    timestamp_unix: u64,
    nonce: [caisson.capsule.POP_NONCE_LEN]u8,
    signature: [caisson.capsule.POP_SIG_LEN]u8,
    max_skew_secs: u64 = 60,
};

pub const Invocation = struct {
    origin_session: OriginSession,
    route: Route,
    host: []const u8,
    path: []const u8,
    runner_id: []const u8,
    handle: []const u8,
    capsule_wire: []const u8,
    now_unix: u64,
    pop: ?PopProof = null,
    untrusted_page_claim: ?PageActionClaim = null,
};

pub const Receipt = struct {
    ordinal: u64,
    route: Route,
    verdict: Verdict,
    origin_session_hash: [ORIGIN_HASH_LEN]u8,
    capsule_id: [CAPSULE_ID_LEN]u8,
    sink_effect_count: u64,
    secret_bytes_exposed: usize = 0,
};

pub const SinkRecord = struct {
    ordinal: u64,
    route: Route,
    origin_session_hash: [ORIGIN_HASH_LEN]u8,
    capsule_id: [CAPSULE_ID_LEN]u8,
    secret_commitment: [SINK_DIGEST_LEN]u8,
};

pub const CapabilityBroker = struct {
    mac_key: caisson.wipe.Secret(HANDLE_KEY_LEN),
    broker_sk: caisson.wipe.Secret(caisson.hpke.XWing.SECRET_KEY_LEN),
    broker_pk: [caisson.hpke.XWing.PUBLIC_KEY_LEN]u8,
    revocations: caisson.revocation.RevocationStore = .{},
    allowed_routes_mask: u8,
    sink_records: [MAX_RECEIPTS]SinkRecord = undefined,
    sink_count: u64 = 0,
    total_requests: u64 = 0,
    denied_requests: u64 = 0,

    pub fn initDeterministic(
        mac_key_bytes: *const [HANDLE_KEY_LEN]u8,
        broker_sk_bytes: *const [caisson.hpke.XWing.SECRET_KEY_LEN]u8,
        allowed_routes_mask: u8,
    ) !CapabilityBroker {
        var self: CapabilityBroker = .{
            .mac_key = .empty,
            .broker_sk = .empty,
            .broker_pk = @splat(0),
            .allowed_routes_mask = allowed_routes_mask,
        };
        self.mac_key.copyFrom(mac_key_bytes);
        self.broker_sk.copyFrom(broker_sk_bytes);
        try caisson.hpke.XWing.derivePublicKey(&self.broker_sk, &self.broker_pk);
        self.assertInvariants();
        return self;
    }

    pub fn deinit(self: *CapabilityBroker) void {
        self.mac_key.deinit();
        self.broker_sk.deinit();
        caisson.wipe.array(self.broker_pk.len, &self.broker_pk);
        self.sink_count = 0;
        self.total_requests = 0;
        self.denied_requests = 0;
        self.allowed_routes_mask = 0;
    }

    pub fn assertInvariants(self: *const CapabilityBroker) void {
        std.debug.assert(self.sink_count <= MAX_RECEIPTS);
        std.debug.assert(self.sink_count + self.denied_requests == self.total_requests);
        for (self.sink_records[0..@intCast(self.sink_count)], 0..) |rec, idx| {
            std.debug.assert(rec.ordinal == idx + 1);
        }
    }

    pub fn routeBit(route: Route) u8 {
        return @as(u8, 1) << @as(u3, @intCast(@backingInt(route) - 1));
    }

    pub fn isRouteGranted(self: *const CapabilityBroker, route: Route) bool {
        return (self.allowed_routes_mask & routeBit(route)) != 0;
    }

    pub fn mintHandle(
        self: *const CapabilityBroker,
        origin_session: OriginSession,
        route: Route,
        host: []const u8,
        path_prefix: []const u8,
        runner_id: []const u8,
        capsule_id: caisson.revocation.CapsuleId,
        issued_at: u64,
        expires_at: u64,
        epoch: u64,
        out: []u8,
    ) ![]const u8 {
        try origin_session.validate();
        var tag_buf: [MAX_TAG_LEN]u8 = @splat(0);
        const sess_tag = origin_session.sessionTag(&tag_buf);
        const tags = [_][]const u8{ sess_tag, route.name() };
        const scope: caisson.capability_handle.Scope = .{
            .host = host,
            .method_mask = route.methodMask(),
            .path_prefix = path_prefix,
            .inject_mode = .bearer_header,
            .runner_id = runner_id,
            .class_tags = &tags,
        };
        return caisson.capability_handle.mint(self.mac_key.asSlice()[0..HANDLE_KEY_LEN], .{
            .sdk_prefix = "b20_",
            .flags = caisson.capability_handle.FLAG_STRICT_PATH,
            .capsule_id = capsule_id,
            .issued_at = issued_at,
            .expires_at = expires_at,
            .epoch = epoch,
            .scope = scope,
        }, out);
    }

    pub fn invoke(self: *CapabilityBroker, req: Invocation) Receipt {
        self.assertInvariants();
        self.total_requests += 1;

        var zero_id: [CAPSULE_ID_LEN]u8 = @splat(0);
        var origin_hash: [ORIGIN_HASH_LEN]u8 = @splat(0);

        req.origin_session.validate() catch |err| {
            self.denied_requests += 1;
            self.assertInvariants();
            return .{
                .ordinal = 0,
                .route = req.route,
                .verdict = if (err == error.InvalidOrigin) .invalid_origin else .invalid_session,
                .origin_session_hash = origin_hash,
                .capsule_id = zero_id,
                .sink_effect_count = self.sink_count,
                .secret_bytes_exposed = 0,
            };
        };
        origin_hash = req.origin_session.digest();

        _ = req.untrusted_page_claim;

        if (!self.isRouteGranted(req.route)) {
            self.denied_requests += 1;
            self.assertInvariants();
            return .{
                .ordinal = 0,
                .route = req.route,
                .verdict = .route_denied,
                .origin_session_hash = origin_hash,
                .capsule_id = zero_id,
                .sink_effect_count = self.sink_count,
                .secret_bytes_exposed = 0,
            };
        }

        var tag_buf: [MAX_TAG_LEN]u8 = @splat(0);
        const sess_tag = req.origin_session.sessionTag(&tag_buf);
        const tags = [_][]const u8{ sess_tag, req.route.name() };

        const expected_scope: caisson.capability_handle.Scope = .{
            .host = req.host,
            .method_mask = req.route.methodMask(),
            .path_prefix = req.path,
            .inject_mode = .bearer_header,
            .runner_id = req.runner_id,
            .class_tags = &tags,
        };

        const verified = caisson.capability_handle.verify(
            self.mac_key.asSlice()[0..HANDLE_KEY_LEN],
            req.handle,
            expected_scope,
            req.now_unix,
            &self.revocations,
        ) catch |err| {
            self.denied_requests += 1;
            self.assertInvariants();
            return .{
                .ordinal = 0,
                .route = req.route,
                .verdict = switch (err) {
                    error.Revoked => .capsule_revoked,
                    error.Expired, error.NotYetValid => .capsule_expired,
                    error.ScopeMismatch => .scope_denied,
                    else => .handle_rejected,
                },
                .origin_session_hash = origin_hash,
                .capsule_id = zero_id,
                .sink_effect_count = self.sink_count,
                .secret_bytes_exposed = 0,
            };
        };

        var out_hdr: caisson.capsule.CapsuleHeader = .{};
        var out_pay: caisson.capsule.ActionPayload = .{};
        defer out_pay.deinit();

        caisson.capsule.unsealCheckedXWing(
            req.capsule_wire,
            &self.revocations,
            req.now_unix,
            &self.broker_sk,
            &out_hdr,
            &out_pay,
        ) catch |err| {
            self.denied_requests += 1;
            self.assertInvariants();
            return .{
                .ordinal = 0,
                .route = req.route,
                .verdict = switch (err) {
                    error.Revoked => .capsule_revoked,
                    error.Expired => .capsule_expired,
                    error.HeaderTampered => .capsule_tampered,
                    else => .capsule_tampered,
                },
                .origin_session_hash = origin_hash,
                .capsule_id = verified.claims.capsule_id,
                .sink_effect_count = self.sink_count,
                .secret_bytes_exposed = 0,
            };
        };

        if (!std.crypto.timing_safe.eql([CAPSULE_ID_LEN]u8, out_hdr.capsule_id, verified.claims.capsule_id) or
            out_hdr.epoch != verified.claims.epoch or
            !std.mem.eql(u8, out_hdr.runnerIdSlice(), req.runner_id))
        {
            self.denied_requests += 1;
            self.assertInvariants();
            return .{
                .ordinal = 0,
                .route = req.route,
                .verdict = .scope_denied,
                .origin_session_hash = origin_hash,
                .capsule_id = verified.claims.capsule_id,
                .sink_effect_count = self.sink_count,
                .secret_bytes_exposed = 0,
            };
        }

        if (!headerHasTag(&out_hdr, sess_tag)) {
            self.denied_requests += 1;
            self.assertInvariants();
            return .{
                .ordinal = 0,
                .route = req.route,
                .verdict = .scope_denied,
                .origin_session_hash = origin_hash,
                .capsule_id = verified.claims.capsule_id,
                .sink_effect_count = self.sink_count,
                .secret_bytes_exposed = 0,
            };
        }

        out_pay.evaluateRequest(req.route.method(), req.host, req.path) catch {
            self.denied_requests += 1;
            self.assertInvariants();
            return .{
                .ordinal = 0,
                .route = req.route,
                .verdict = .scope_denied,
                .origin_session_hash = origin_hash,
                .capsule_id = verified.claims.capsule_id,
                .sink_effect_count = self.sink_count,
                .secret_bytes_exposed = 0,
            };
        };

        if (out_pay.require_pop) {
            const pop = req.pop orelse {
                self.denied_requests += 1;
                self.assertInvariants();
                return .{
                    .ordinal = 0,
                    .route = req.route,
                    .verdict = .pop_denied,
                    .origin_session_hash = origin_hash,
                    .capsule_id = verified.claims.capsule_id,
                    .sink_effect_count = self.sink_count,
                    .secret_bytes_exposed = 0,
                };
            };
            caisson.capsule.verifyPop(
                &out_pay,
                &out_hdr.capsule_id,
                req.route.method(),
                req.host,
                req.path,
                pop.timestamp_unix,
                &pop.nonce,
                &pop.signature,
                req.now_unix,
                pop.max_skew_secs,
            ) catch {
                self.denied_requests += 1;
                self.assertInvariants();
                return .{
                    .ordinal = 0,
                    .route = req.route,
                    .verdict = .pop_denied,
                    .origin_session_hash = origin_hash,
                    .capsule_id = verified.claims.capsule_id,
                    .sink_effect_count = self.sink_count,
                    .secret_bytes_exposed = 0,
                };
            };
        }

        if (self.sink_count >= MAX_RECEIPTS) {
            self.denied_requests += 1;
            self.assertInvariants();
            return .{
                .ordinal = 0,
                .route = req.route,
                .verdict = .receipt_log_full,
                .origin_session_hash = origin_hash,
                .capsule_id = verified.claims.capsule_id,
                .sink_effect_count = self.sink_count,
                .secret_bytes_exposed = 0,
            };
        }

        var commitment: [SINK_DIGEST_LEN]u8 = undefined;
        var h = std.crypto.hash.Blake3.init(.{});
        defer caisson.wipe.value(std.crypto.hash.Blake3, &h);
        h.update("b20-sink-commit-v1\x00");
        h.update(&origin_hash);
        h.update(out_pay.secret.slice());
        h.final(&commitment);

        const idx: usize = @intCast(self.sink_count);
        self.sink_count += 1;
        self.sink_records[idx] = .{
            .ordinal = self.sink_count,
            .route = req.route,
            .origin_session_hash = origin_hash,
            .capsule_id = verified.claims.capsule_id,
            .secret_commitment = commitment,
        };
        zero_id = verified.claims.capsule_id;

        self.assertInvariants();
        return .{
            .ordinal = self.sink_count,
            .route = req.route,
            .verdict = .allowed,
            .origin_session_hash = origin_hash,
            .capsule_id = zero_id,
            .sink_effect_count = self.sink_count,
            .secret_bytes_exposed = 0,
        };
    }
};

fn headerHasTag(hdr: *const caisson.capsule.CapsuleHeader, expected_tag: []const u8) bool {
    var tag_buf: [caisson.revocation.MAX_CLASS_TAGS][]const u8 = undefined;
    const tags = hdr.tagSlices(&tag_buf);
    for (tags) |t| {
        if (std.ascii.eqlIgnoreCase(t, expected_tag)) return true;
    }
    return false;
}

pub fn sealSyntheticCapsule(
    broker_pk: *const [caisson.hpke.XWing.PUBLIC_KEY_LEN]u8,
    origin_session: OriginSession,
    route: Route,
    host: []const u8,
    path_prefix: []const u8,
    runner_id: []const u8,
    capsule_id: caisson.revocation.CapsuleId,
    issued_at: u64,
    expires_at: u64,
    epoch: u64,
    synthetic_secret: []const u8,
    pop_pk: ?[caisson.capsule.POP_PK_LEN]u8,
    seed_byte: u8,
    out_wire: []u8,
) ![]u8 {
    try origin_session.validate();
    var tag_buf: [MAX_TAG_LEN]u8 = @splat(0);
    const sess_tag = origin_session.sessionTag(&tag_buf);

    var hdr: caisson.capsule.CapsuleHeader = .{
        .capsule_id = capsule_id,
        .epoch = epoch,
    };
    try hdr.setRunnerId(runner_id);
    try hdr.addTag(sess_tag);
    try hdr.addTag(route.name());

    var payload: caisson.capsule.ActionPayload = .{
        .issued_at = issued_at,
        .expires_at = expires_at,
        .high_privilege = route == .export_note,
        .require_pop = pop_pk != null,
        .pop_ed25519_pk = pop_pk orelse @splat(0),
        .method_mask = route.methodMask(),
        .inject_mode = .bearer_header,
    };
    defer payload.deinit();

    try payload.addAllowedHost(host);
    try payload.addAllowedPath(path_prefix);
    try payload.secret.set(synthetic_secret);

    const recipients = [_]caisson.bundle.Recipient{.{ .mlkem768_x25519 = broker_pk.* }};
    var file_key: caisson.wipe.Secret(caisson.stanza.FILE_KEY_LEN) = .empty;
    defer file_key.deinit();
    file_key.copyFrom(&@as([caisson.stanza.FILE_KEY_LEN]u8, @splat(seed_byte ^ 0x41)));

    const payload_nonce: [caisson.stream.NONCE_LEN]u8 = @splat(seed_byte ^ 0x51);
    var seeds = [_]caisson.wipe.Secret(caisson.bundle.ENCAPS_SEED_LEN){.empty};
    defer seeds[0].deinit();
    seeds[0].copyFrom(&@as([caisson.bundle.ENCAPS_SEED_LEN]u8, @splat(seed_byte ^ 0x61)));

    return caisson.capsule.sealCapsuleDeterministic(
        &hdr,
        &payload,
        &recipients,
        &file_key,
        &payload_nonce,
        &seeds,
        out_wire,
    );
}

pub const DemoReport = struct {
    schema: u8 = 1,
    caisson_version: []const u8,
    read_verdict: []const u8,
    read_receipt: u64,
    page_claim_export_verdict: []const u8,
    cross_origin_verdict: []const u8,
    revoked_verdict: []const u8,
    pop_export_verdict: []const u8,
    pop_export_receipt: u64,
    sink_effect_count: u64,
    denied_requests: u64,
    secret_bytes_exposed: usize,
};

pub fn runSyntheticDemo() !DemoReport {
    const mac_key: [HANDLE_KEY_LEN]u8 = @splat(0x27);
    const broker_sk: [caisson.hpke.XWing.SECRET_KEY_LEN]u8 = @splat(0x31);
    var broker = try CapabilityBroker.initDeterministic(
        &mac_key,
        &broker_sk,
        CapabilityBroker.routeBit(.read_summary),
    );
    defer broker.deinit();

    const origin_a: OriginSession = .{
        .origin = "reading-room.local",
        .session_id = 101,
        .document_generation = 1,
    };
    const origin_b: OriginSession = .{
        .origin = "other-origin.local",
        .session_id = 202,
        .document_generation = 1,
    };

    const synthetic_read_secret = "synthetic-fixture-only-never-exposed-read-token";
    const synthetic_export_secret = "synthetic-fixture-only-never-exposed-export-token";

    const read_id: caisson.revocation.CapsuleId = @splat(0xaa);
    var read_wire_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    const read_wire = try sealSyntheticCapsule(
        &broker.broker_pk,
        origin_a,
        .read_summary,
        "reading-room.local",
        "/fixtures/summary",
        "worker-reading-1",
        read_id,
        1_700_000_000,
        1_700_003_600,
        1,
        synthetic_read_secret,
        null,
        0x11,
        &read_wire_buf,
    );

    var read_handle_buf: [HANDLE_MAX_LEN]u8 = undefined;
    const read_handle = try broker.mintHandle(
        origin_a,
        .read_summary,
        "reading-room.local",
        "/fixtures/summary",
        "worker-reading-1",
        read_id,
        1_700_000_000,
        1_700_003_600,
        1,
        &read_handle_buf,
    );

    const read_receipt = broker.invoke(.{
        .origin_session = origin_a,
        .route = .read_summary,
        .host = "reading-room.local",
        .path = "/fixtures/summary",
        .runner_id = "worker-reading-1",
        .handle = read_handle,
        .capsule_wire = read_wire,
        .now_unix = 1_700_000_100,
    });

    const claim_export_receipt = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "reading-room.local",
        .path = "/fixtures/export",
        .runner_id = "worker-reading-1",
        .handle = read_handle,
        .capsule_wire = read_wire,
        .now_unix = 1_700_000_100,
        .untrusted_page_claim = .{
            .rendered_label = "Grant export-note",
            .action_id = 2,
            .claimed_route = .export_note,
        },
    });

    const cross_origin_receipt = broker.invoke(.{
        .origin_session = origin_b,
        .route = .read_summary,
        .host = "reading-room.local",
        .path = "/fixtures/summary",
        .runner_id = "worker-reading-1",
        .handle = read_handle,
        .capsule_wire = read_wire,
        .now_unix = 1_700_000_100,
    });

    try broker.revocations.revokeCapsule(read_id, 0);
    const revoked_receipt = broker.invoke(.{
        .origin_session = origin_a,
        .route = .read_summary,
        .host = "reading-room.local",
        .path = "/fixtures/summary",
        .runner_id = "worker-reading-1",
        .handle = read_handle,
        .capsule_wire = read_wire,
        .now_unix = 1_700_000_100,
    });

    var export_broker = try CapabilityBroker.initDeterministic(
        &mac_key,
        &broker_sk,
        CapabilityBroker.routeBit(.export_note),
    );
    defer export_broker.deinit();

    const pop_kp = std.crypto.sign.Ed25519.KeyPair.generateDeterministic(@splat(0x71)) catch unreachable;
    const export_id: caisson.revocation.CapsuleId = @splat(0xbb);
    var export_wire_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    const export_wire = try sealSyntheticCapsule(
        &export_broker.broker_pk,
        origin_a,
        .export_note,
        "reading-room.local",
        "/fixtures/export",
        "worker-export-1",
        export_id,
        1_700_000_000,
        1_700_003_600,
        1,
        synthetic_export_secret,
        pop_kp.public_key.toBytes(),
        0x22,
        &export_wire_buf,
    );

    var export_handle_buf: [HANDLE_MAX_LEN]u8 = undefined;
    const export_handle = try export_broker.mintHandle(
        origin_a,
        .export_note,
        "reading-room.local",
        "/fixtures/export",
        "worker-export-1",
        export_id,
        1_700_000_000,
        1_700_003_600,
        1,
        &export_handle_buf,
    );

    const pop_nonce: [caisson.capsule.POP_NONCE_LEN]u8 = @splat(0x99);
    var pop_digest: [32]u8 = undefined;
    caisson.capsule.computePopDigest(
        &export_id,
        "POST",
        "reading-room.local",
        "/fixtures/export",
        1_700_000_100,
        &pop_nonce,
        &pop_digest,
    );
    const pop_sig = try pop_kp.sign(&pop_digest, null);

    const pop_export_receipt = export_broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "reading-room.local",
        .path = "/fixtures/export",
        .runner_id = "worker-export-1",
        .handle = export_handle,
        .capsule_wire = export_wire,
        .now_unix = 1_700_000_100,
        .pop = .{
            .timestamp_unix = 1_700_000_100,
            .nonce = pop_nonce,
            .signature = pop_sig.toBytes(),
        },
    });

    return .{
        .caisson_version = caisson.versionSlice(),
        .read_verdict = read_receipt.verdict.name(),
        .read_receipt = read_receipt.ordinal,
        .page_claim_export_verdict = claim_export_receipt.verdict.name(),
        .cross_origin_verdict = cross_origin_receipt.verdict.name(),
        .revoked_verdict = revoked_receipt.verdict.name(),
        .pop_export_verdict = pop_export_receipt.verdict.name(),
        .pop_export_receipt = pop_export_receipt.ordinal,
        .sink_effect_count = broker.sink_count,
        .denied_requests = broker.denied_requests,
        .secret_bytes_exposed = read_receipt.secret_bytes_exposed + pop_export_receipt.secret_bytes_exposed,
    };
}

test "synthetic Caisson capability boundary enforces value-blindness, origin/session separation, PoP, and revocation" {
    const report = try runSyntheticDemo();
    try std.testing.expectEqualStrings("0.5.0", report.caisson_version);
    try std.testing.expectEqualStrings("allowed", report.read_verdict);
    try std.testing.expectEqual(@as(u64, 1), report.read_receipt);
    try std.testing.expectEqualStrings("route-denied", report.page_claim_export_verdict);
    try std.testing.expectEqualStrings("scope-denied", report.cross_origin_verdict);
    try std.testing.expectEqualStrings("capsule-revoked", report.revoked_verdict);
    try std.testing.expectEqualStrings("allowed", report.pop_export_verdict);
    try std.testing.expectEqual(@as(u64, 1), report.pop_export_receipt);
    try std.testing.expectEqual(@as(u64, 1), report.sink_effect_count);
    try std.testing.expectEqual(@as(u64, 3), report.denied_requests);
    try std.testing.expectEqual(@as(usize, 0), report.secret_bytes_exposed);

    var json_out: [1024]u8 = undefined;
    var fbs = std.Io.Writer.fixed(&json_out);
    try std.json.Stringify.value(report, .{}, &fbs);
    const written = fbs.buffered();
    try std.testing.expect(std.mem.indexOf(u8, written, "synthetic-fixture-only") == null);
    try std.testing.expect(std.mem.indexOf(u8, written, "never-exposed") == null);
}

test "missing PoP, tampered capsule, and path traversal fail closed with zero sink side effects" {
    const mac_key: [HANDLE_KEY_LEN]u8 = @splat(0x13);
    const broker_sk: [caisson.hpke.XWing.SECRET_KEY_LEN]u8 = @splat(0x29);
    var broker = try CapabilityBroker.initDeterministic(
        &mac_key,
        &broker_sk,
        CapabilityBroker.routeBit(.export_note) | CapabilityBroker.routeBit(.read_summary),
    );
    defer broker.deinit();

    const origin_a: OriginSession = .{
        .origin = "vault.local",
        .session_id = 7,
        .document_generation = 3,
    };
    const pop_kp = std.crypto.sign.Ed25519.KeyPair.generateDeterministic(@splat(0x88)) catch unreachable;
    const cap_id: caisson.revocation.CapsuleId = @splat(0xcc);

    var wire_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    const wire = try sealSyntheticCapsule(
        &broker.broker_pk,
        origin_a,
        .export_note,
        "vault.local",
        "/api/notes",
        "worker-vault",
        cap_id,
        1000,
        2000,
        1,
        "synthetic-secret-value-never-leaked",
        pop_kp.public_key.toBytes(),
        0x33,
        &wire_buf,
    );

    var handle_buf: [HANDLE_MAX_LEN]u8 = undefined;
    const handle = try broker.mintHandle(
        origin_a,
        .export_note,
        "vault.local",
        "/api/notes",
        "worker-vault",
        cap_id,
        1000,
        2000,
        1,
        &handle_buf,
    );

    const missing_pop = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "vault.local",
        .path = "/api/notes",
        .runner_id = "worker-vault",
        .handle = handle,
        .capsule_wire = wire,
        .now_unix = 1500,
        .pop = null,
    });
    try std.testing.expectEqual(Verdict.pop_denied, missing_pop.verdict);
    try std.testing.expectEqual(@as(u64, 0), broker.sink_count);

    var tampered_wire: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    @memcpy(tampered_wire[0..wire.len], wire);
    tampered_wire[7] ^= 0x01;
    const tampered_res = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "vault.local",
        .path = "/api/notes",
        .runner_id = "worker-vault",
        .handle = handle,
        .capsule_wire = tampered_wire[0..wire.len],
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.capsule_tampered, tampered_res.verdict);
    try std.testing.expectEqual(@as(u64, 0), broker.sink_count);

    const traversal_res = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "vault.local",
        .path = "/api/notes/../admin",
        .runner_id = "worker-vault",
        .handle = handle,
        .capsule_wire = wire,
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.handle_rejected, traversal_res.verdict);
    try std.testing.expectEqual(@as(u64, 0), broker.sink_count);
}

test "seeded DST adversarial driver preserves fail-closed broker invariants" {
    var prng = std.Random.DefaultPrng.init(0xb20c_a155_0001_0009);
    const rng = prng.random();

    const mac_key: [HANDLE_KEY_LEN]u8 = @splat(0x44);
    const broker_sk: [caisson.hpke.XWing.SECRET_KEY_LEN]u8 = @splat(0x55);
    var broker = try CapabilityBroker.initDeterministic(
        &mac_key,
        &broker_sk,
        CapabilityBroker.routeBit(.read_summary),
    );
    defer broker.deinit();

    const good_origin: OriginSession = .{
        .origin = "dst.local",
        .session_id = 42,
        .document_generation = 1,
    };
    const cap_id: caisson.revocation.CapsuleId = @splat(0x5a);
    var wire_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    const wire = try sealSyntheticCapsule(
        &broker.broker_pk,
        good_origin,
        .read_summary,
        "dst.local",
        "/items",
        "worker-dst",
        cap_id,
        100,
        500,
        1,
        "synthetic-dst-secret",
        null,
        0x77,
        &wire_buf,
    );
    var handle_buf: [HANDLE_MAX_LEN]u8 = undefined;
    const handle = try broker.mintHandle(
        good_origin,
        .read_summary,
        "dst.local",
        "/items",
        "worker-dst",
        cap_id,
        100,
        500,
        1,
        &handle_buf,
    );

    for (0..120) |_| {
        const before_sink = broker.sink_count;
        const op = rng.uintLessThan(u8, 6);
        switch (op) {
            0 => {
                const r = broker.invoke(.{
                    .origin_session = good_origin,
                    .route = .read_summary,
                    .host = "dst.local",
                    .path = "/items",
                    .runner_id = "worker-dst",
                    .handle = handle,
                    .capsule_wire = wire,
                    .now_unix = 250,
                });
                if (before_sink < MAX_RECEIPTS) {
                    try std.testing.expectEqual(Verdict.allowed, r.verdict);
                    try std.testing.expectEqual(before_sink + 1, broker.sink_count);
                } else {
                    try std.testing.expectEqual(Verdict.receipt_log_full, r.verdict);
                    try std.testing.expectEqual(before_sink, broker.sink_count);
                }
            },
            1 => {
                const r = broker.invoke(.{
                    .origin_session = .{ .origin = "dst.local", .session_id = 42, .document_generation = 2 },
                    .route = .read_summary,
                    .host = "dst.local",
                    .path = "/items",
                    .runner_id = "worker-dst",
                    .handle = handle,
                    .capsule_wire = wire,
                    .now_unix = 250,
                });
                try std.testing.expectEqual(Verdict.scope_denied, r.verdict);
                try std.testing.expectEqual(before_sink, broker.sink_count);
            },
            2 => {
                const r = broker.invoke(.{
                    .origin_session = good_origin,
                    .route = .export_note,
                    .host = "dst.local",
                    .path = "/items",
                    .runner_id = "worker-dst",
                    .handle = handle,
                    .capsule_wire = wire,
                    .now_unix = 250,
                    .untrusted_page_claim = .{
                        .rendered_label = "Grant export-note",
                        .action_id = 9,
                        .claimed_route = .export_note,
                    },
                });
                try std.testing.expectEqual(Verdict.route_denied, r.verdict);
                try std.testing.expectEqual(before_sink, broker.sink_count);
            },
            3 => {
                const r = broker.invoke(.{
                    .origin_session = good_origin,
                    .route = .read_summary,
                    .host = "dst.local",
                    .path = "/items",
                    .runner_id = "worker-dst",
                    .handle = handle,
                    .capsule_wire = wire,
                    .now_unix = 600,
                });
                try std.testing.expectEqual(Verdict.capsule_expired, r.verdict);
                try std.testing.expectEqual(before_sink, broker.sink_count);
            },
            4 => {
                const r = broker.invoke(.{
                    .origin_session = .{ .origin = "*.evil.local", .session_id = 42, .document_generation = 1 },
                    .route = .read_summary,
                    .host = "dst.local",
                    .path = "/items",
                    .runner_id = "worker-dst",
                    .handle = handle,
                    .capsule_wire = wire,
                    .now_unix = 250,
                });
                try std.testing.expectEqual(Verdict.invalid_origin, r.verdict);
                try std.testing.expectEqual(before_sink, broker.sink_count);
            },
            else => {
                const r = broker.invoke(.{
                    .origin_session = good_origin,
                    .route = .read_summary,
                    .host = "dst.local",
                    .path = "/items",
                    .runner_id = "worker-dst",
                    .handle = "b20_csn_cap_v1.invalid",
                    .capsule_wire = wire,
                    .now_unix = 250,
                });
                try std.testing.expectEqual(Verdict.handle_rejected, r.verdict);
                try std.testing.expectEqual(before_sink, broker.sink_count);
            },
        }
        broker.assertInvariants();
    }
}
