const std = @import("std");
const caisson = @import("caisson");

pub const MAX_ORIGIN_LEN: usize = 128;
pub const MAX_PATH_LEN: usize = 256;
pub const MAX_RUNNER_ID_LEN: usize = 64;
pub const MAX_RECEIPTS: usize = 64;
pub const MAX_POP_NONCES: usize = 64;
pub const MAX_TRACKED_SESSIONS: usize = 32;
pub const MAX_ISSUED_CAPSULES: usize = 64;
pub const MAX_POP_SKEW_SECS: u64 = 300;
pub const MAX_CAPSULE_WIRE_LEN: usize = caisson.vault.MAX_BUCKET_LEN + 4096;
pub const MAX_TAG_LEN: usize = caisson.revocation.MAX_TAG_LEN;
pub const HANDLE_KEY_LEN: usize = caisson.capability_handle.KEY_LEN;
pub const HANDLE_MAX_LEN: usize = caisson.capability_handle.MAX_HANDLE_LEN;
pub const CAPSULE_ID_LEN: usize = caisson.revocation.CAPSULE_ID_LEN;
pub const CAPSULE_MAC_LEN: usize = 16;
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
    pop_replayed = 12,
    stale_generation = 13,
    pop_table_full = 14,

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
            .pop_replayed => "pop-replayed",
            .stale_generation => "stale-generation",
            .pop_table_full => "pop-table-full",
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
    SessionTableFull,
    StaleGeneration,
};

pub const OriginSession = struct {
    origin: []const u8,
    session_id: u64,
    document_generation: u64,

    pub fn validate(self: OriginSession) Error!void {
        try validateOrigin(self.origin);
        if (self.session_id == 0 or self.document_generation == 0) {
            return error.InvalidSession;
        }
    }

    pub fn hostSlice(self: OriginSession) []const u8 {
        return extractOriginHost(self.origin) orelse "";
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

pub const SessionGenerationFloor = struct {
    active: bool = false,
    origin_buf: [MAX_ORIGIN_LEN]u8 = @splat(0),
    origin_len: u8 = 0,
    session_id: u64 = 0,
    current_generation: u64 = 0,
    last_used_tick: u64 = 0,

    pub fn originSlice(self: *const SessionGenerationFloor) []const u8 {
        return self.origin_buf[0..@min(@as(usize, self.origin_len), MAX_ORIGIN_LEN)];
    }

    pub fn matches(self: *const SessionGenerationFloor, origin: []const u8, session_id: u64) bool {
        if (!self.active) return false;
        return self.session_id == session_id and std.ascii.eqlIgnoreCase(self.originSlice(), origin);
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

pub const PopNonceRecord = struct {
    capsule_id: [CAPSULE_ID_LEN]u8,
    nonce: [caisson.capsule.POP_NONCE_LEN]u8,
    timestamp_unix: u64,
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
    min_epoch: u64 = 1,
    allowed_routes_mask: u8,
    sink_records: [MAX_RECEIPTS]SinkRecord = undefined,
    sink_count: u64 = 0,
    pop_nonces: [MAX_POP_NONCES]PopNonceRecord = undefined,
    pop_nonce_count: u16 = 0,
    session_floors: [MAX_TRACKED_SESSIONS]SessionGenerationFloor = @splat(.{}),
    tracked_session_count: u8 = 0,
    access_clock: u64 = 0,
    issued_capsule_macs: [MAX_ISSUED_CAPSULES][CAPSULE_MAC_LEN]u8 = @splat(@splat(0)),
    issued_capsule_count: u8 = 0,
    issued_capsule_cursor: u8 = 0,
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
        caisson.wipe.value([MAX_POP_NONCES]PopNonceRecord, &self.pop_nonces);
        caisson.wipe.value([MAX_TRACKED_SESSIONS]SessionGenerationFloor, &self.session_floors);
        caisson.wipe.value([MAX_ISSUED_CAPSULES][CAPSULE_MAC_LEN]u8, &self.issued_capsule_macs);
        self.pop_nonce_count = 0;
        self.tracked_session_count = 0;
        self.access_clock = 0;
        self.issued_capsule_count = 0;
        self.issued_capsule_cursor = 0;
        self.min_epoch = 1;
        self.sink_count = 0;
        self.total_requests = 0;
        self.denied_requests = 0;
        self.allowed_routes_mask = 0;
    }

    pub fn assertInvariants(self: *const CapabilityBroker) void {
        std.debug.assert(self.min_epoch > 0);
        std.debug.assert(self.sink_count <= MAX_RECEIPTS);
        std.debug.assert(self.pop_nonce_count <= MAX_POP_NONCES);
        std.debug.assert(self.tracked_session_count <= MAX_TRACKED_SESSIONS);
        std.debug.assert(self.issued_capsule_count <= MAX_ISSUED_CAPSULES);
        std.debug.assert(self.issued_capsule_cursor < MAX_ISSUED_CAPSULES);
        std.debug.assert(self.sink_count + self.denied_requests == self.total_requests);
        self.revocations.assertInvariants();
        for (self.sink_records[0..@intCast(self.sink_count)], 0..) |rec, idx| {
            std.debug.assert(rec.ordinal == idx + 1);
        }
        const used_nonces = self.pop_nonces[0..self.pop_nonce_count];
        for (used_nonces, 0..) |rec, i| {
            for (used_nonces[i + 1 ..]) |other| {
                const same_cap = std.mem.eql(u8, &rec.capsule_id, &other.capsule_id);
                const same_nonce = std.mem.eql(u8, &rec.nonce, &other.nonce);
                std.debug.assert(!(same_cap and same_nonce));
            }
        }
        var active_sessions: u8 = 0;
        for (&self.session_floors, 0..) |*entry, i| {
            if (entry.active) {
                active_sessions += 1;
                std.debug.assert(entry.origin_len > 0 and entry.origin_len <= MAX_ORIGIN_LEN);
                std.debug.assert(entry.session_id > 0);
                std.debug.assert(entry.current_generation > 0);
                std.debug.assert(entry.last_used_tick > 0 and entry.last_used_tick <= self.access_clock);
                for (self.session_floors[i + 1 ..]) |*other| {
                    if (other.active) {
                        std.debug.assert(!entry.matches(other.originSlice(), other.session_id));
                    }
                }
            }
        }
        std.debug.assert(active_sessions == self.tracked_session_count);
    }

    pub fn routeBit(route: Route) u8 {
        return @as(u8, 1) << @as(u3, @intCast(@backingInt(route) - 1));
    }

    pub fn isRouteGranted(self: *const CapabilityBroker, route: Route) bool {
        return (self.allowed_routes_mask & routeBit(route)) != 0;
    }

    pub fn bumpMinEpoch(self: *CapabilityBroker) u64 {
        self.assertInvariants();
        self.min_epoch += 1;
        self.revocations.revokeAll(self.min_epoch);
        self.assertInvariants();
        return self.min_epoch;
    }

    fn nextAccessTick(self: *CapabilityBroker) u64 {
        self.access_clock += 1;
        return self.access_clock;
    }

    fn insertOrEvictSession(
        self: *CapabilityBroker,
        origin: []const u8,
        session_id: u64,
        generation: u64,
    ) void {
        const tick = self.nextAccessTick();
        for (&self.session_floors) |*entry| {
            if (!entry.active) {
                entry.* = .{
                    .active = true,
                    .origin_len = @intCast(origin.len),
                    .session_id = session_id,
                    .current_generation = generation,
                    .last_used_tick = tick,
                };
                for (origin, 0..) |ch, i| {
                    entry.origin_buf[i] = std.ascii.toLower(ch);
                }
                self.tracked_session_count += 1;
                return;
            }
        }

        var lru_idx: usize = 0;
        var min_tick: u64 = self.session_floors[0].last_used_tick;
        for (self.session_floors[1..], 1..) |entry, i| {
            if (entry.last_used_tick < min_tick) {
                min_tick = entry.last_used_tick;
                lru_idx = i;
            }
        }
        const victim = &self.session_floors[lru_idx];
        victim.* = .{
            .active = true,
            .origin_len = @intCast(origin.len),
            .session_id = session_id,
            .current_generation = generation,
            .last_used_tick = tick,
        };
        for (origin, 0..) |ch, i| {
            victim.origin_buf[i] = std.ascii.toLower(ch);
        }
    }

    pub fn registerSession(
        self: *CapabilityBroker,
        origin: []const u8,
        session_id: u64,
        generation: u64,
    ) Error!void {
        self.assertInvariants();
        const probe: OriginSession = .{
            .origin = origin,
            .session_id = session_id,
            .document_generation = generation,
        };
        try probe.validate();

        for (&self.session_floors) |*entry| {
            if (entry.matches(origin, session_id)) {
                if (generation != entry.current_generation) {
                    return error.StaleGeneration;
                }
                entry.last_used_tick = self.nextAccessTick();
                self.assertInvariants();
                return;
            }
        }

        self.insertOrEvictSession(origin, session_id, generation);
        self.assertInvariants();
    }

    pub fn advanceDocumentGeneration(
        self: *CapabilityBroker,
        origin: []const u8,
        session_id: u64,
        new_generation: u64,
    ) Error!void {
        self.assertInvariants();
        const probe: OriginSession = .{
            .origin = origin,
            .session_id = session_id,
            .document_generation = new_generation,
        };
        try probe.validate();

        for (&self.session_floors) |*entry| {
            if (entry.matches(origin, session_id)) {
                if (new_generation <= entry.current_generation) {
                    return error.StaleGeneration;
                }
                entry.current_generation = new_generation;
                entry.last_used_tick = self.nextAccessTick();
                self.assertInvariants();
                return;
            }
        }

        self.insertOrEvictSession(origin, session_id, new_generation);
        self.assertInvariants();
    }

    pub fn currentGenerationFor(self: *const CapabilityBroker, origin: []const u8, session_id: u64) ?u64 {
        for (&self.session_floors) |*entry| {
            if (entry.matches(origin, session_id)) {
                return entry.current_generation;
            }
        }
        return null;
    }

    fn touchSession(self: *CapabilityBroker, origin: []const u8, session_id: u64) void {
        for (&self.session_floors) |*entry| {
            if (entry.matches(origin, session_id)) {
                entry.last_used_tick = self.nextAccessTick();
                return;
            }
        }
    }

    fn computeCapsuleMac(self: *const CapabilityBroker, capsule_wire: []const u8) [CAPSULE_MAC_LEN]u8 {
        var h = std.crypto.hash.Blake3.init(.{});
        defer caisson.wipe.value(std.crypto.hash.Blake3, &h);
        h.update("b20-capsule-mac-v1\x00");
        h.update(self.mac_key.asSlice()[0..HANDLE_KEY_LEN]);
        h.update(&self.broker_pk);
        h.update(capsule_wire);
        var out: [CAPSULE_MAC_LEN]u8 = undefined;
        h.final(&out);
        return out;
    }

    fn capsuleMacTag(mac: *const [CAPSULE_MAC_LEN]u8, out: *[MAX_TAG_LEN]u8) []const u8 {
        const hex = "0123456789abcdef";
        out[0] = 'c';
        out[1] = '-';
        for (0..15) |i| {
            out[2 + i * 2] = hex[mac[i] >> 4];
            out[2 + i * 2 + 1] = hex[mac[i] & 0x0f];
        }
        return out[0..32];
    }

    fn recordIssuedCapsuleMac(self: *CapabilityBroker, mac: [CAPSULE_MAC_LEN]u8) void {
        for (self.issued_capsule_macs[0..self.issued_capsule_count]) |existing| {
            if (std.crypto.timing_safe.eql([CAPSULE_MAC_LEN]u8, existing, mac)) {
                return;
            }
        }
        self.issued_capsule_macs[self.issued_capsule_cursor] = mac;
        self.issued_capsule_cursor = @intCast((@as(usize, self.issued_capsule_cursor) + 1) % MAX_ISSUED_CAPSULES);
        if (self.issued_capsule_count < MAX_ISSUED_CAPSULES) {
            self.issued_capsule_count += 1;
        }
    }

    fn hasIssuedCapsuleMac(self: *const CapabilityBroker, mac: [CAPSULE_MAC_LEN]u8) bool {
        for (self.issued_capsule_macs[0..self.issued_capsule_count]) |existing| {
            if (std.crypto.timing_safe.eql([CAPSULE_MAC_LEN]u8, existing, mac)) {
                return true;
            }
        }
        return false;
    }

    pub fn revokeOriginSession(
        self: *CapabilityBroker,
        origin_session: OriginSession,
        expires_at: u64,
    ) !void {
        self.assertInvariants();
        try origin_session.validate();
        var tag_buf: [MAX_TAG_LEN]u8 = @splat(0);
        const sess_tag = origin_session.sessionTag(&tag_buf);
        try self.revocations.revokeTag(sess_tag, expires_at);
        self.assertInvariants();
    }

    pub fn revokeRunner(
        self: *CapabilityBroker,
        runner_id: []const u8,
        expires_at: u64,
    ) !void {
        self.assertInvariants();
        if (runner_id.len == 0 or runner_id.len > MAX_RUNNER_ID_LEN) return error.InvalidScope;
        try self.revocations.revokeRunner(runner_id, expires_at);
        self.assertInvariants();
    }

    fn evictExpiredPopNonces(self: *CapabilityBroker, now_unix: u64) void {
        var write_idx: usize = 0;
        const count = @as(usize, self.pop_nonce_count);
        for (0..count) |i| {
            const rec = self.pop_nonces[i];
            const expired = now_unix > rec.timestamp_unix and (now_unix - rec.timestamp_unix) > MAX_POP_SKEW_SECS;
            if (!expired) {
                self.pop_nonces[write_idx] = rec;
                write_idx += 1;
            }
        }
        self.pop_nonce_count = @intCast(write_idx);
    }

    fn hasSeenPopNonce(
        self: *const CapabilityBroker,
        capsule_id: [CAPSULE_ID_LEN]u8,
        nonce: [caisson.capsule.POP_NONCE_LEN]u8,
    ) bool {
        for (self.pop_nonces[0..self.pop_nonce_count]) |rec| {
            if (std.crypto.timing_safe.eql([CAPSULE_ID_LEN]u8, rec.capsule_id, capsule_id) and
                std.crypto.timing_safe.eql([caisson.capsule.POP_NONCE_LEN]u8, rec.nonce, nonce))
            {
                return true;
            }
        }
        return false;
    }

    fn recordPopNonce(
        self: *CapabilityBroker,
        capsule_id: [CAPSULE_ID_LEN]u8,
        nonce: [caisson.capsule.POP_NONCE_LEN]u8,
        timestamp_unix: u64,
    ) bool {
        if (self.pop_nonce_count >= MAX_POP_NONCES) return false;
        self.pop_nonces[self.pop_nonce_count] = .{
            .capsule_id = capsule_id,
            .nonce = nonce,
            .timestamp_unix = timestamp_unix,
        };
        self.pop_nonce_count += 1;
        return true;
    }

    pub fn mintHandle(
        self: *CapabilityBroker,
        origin_session: OriginSession,
        route: Route,
        host: []const u8,
        path_prefix: []const u8,
        runner_id: []const u8,
        capsule_id: caisson.revocation.CapsuleId,
        issued_at: u64,
        expires_at: u64,
        epoch: u64,
        capsule_wire: []const u8,
        out: []u8,
    ) ![]const u8 {
        self.assertInvariants();
        try origin_session.validate();
        if (!std.ascii.eqlIgnoreCase(host, origin_session.hostSlice())) return error.InvalidScope;
        if (!isValidStrictPath(path_prefix)) return error.InvalidScope;
        if (runner_id.len == 0 or runner_id.len > MAX_RUNNER_ID_LEN) return error.InvalidScope;
        if (epoch < self.min_epoch) return error.InvalidScope;
        if (issued_at == 0 or expires_at <= issued_at) return error.InvalidScope;
        if (capsule_wire.len == 0 or capsule_wire.len > MAX_CAPSULE_WIRE_LEN) return error.InvalidInput;

        const current_gen = self.currentGenerationFor(origin_session.origin, origin_session.session_id) orelse {
            return error.InvalidSession;
        };
        if (origin_session.document_generation != current_gen) {
            return error.StaleGeneration;
        }

        var tag_buf: [MAX_TAG_LEN]u8 = @splat(0);
        const sess_tag = origin_session.sessionTag(&tag_buf);
        const cap_mac = self.computeCapsuleMac(capsule_wire);
        var cap_tag_buf: [MAX_TAG_LEN]u8 = @splat(0);
        const cap_tag = capsuleMacTag(&cap_mac, &cap_tag_buf);
        const tags = [_][]const u8{ sess_tag, route.name(), cap_tag };

        const scope: caisson.capability_handle.Scope = .{
            .host = host,
            .method_mask = route.methodMask(),
            .path_prefix = path_prefix,
            .inject_mode = .bearer_header,
            .runner_id = runner_id,
            .class_tags = &tags,
        };
        const handle = try caisson.capability_handle.mint(self.mac_key.asSlice()[0..HANDLE_KEY_LEN], .{
            .sdk_prefix = "b20_",
            .flags = caisson.capability_handle.FLAG_STRICT_PATH,
            .capsule_id = capsule_id,
            .issued_at = issued_at,
            .expires_at = expires_at,
            .epoch = epoch,
            .scope = scope,
        }, out);
        self.recordIssuedCapsuleMac(cap_mac);
        self.touchSession(origin_session.origin, origin_session.session_id);
        self.assertInvariants();
        return handle;
    }

    fn deny(
        self: *CapabilityBroker,
        route: Route,
        verdict: Verdict,
        origin_hash: [ORIGIN_HASH_LEN]u8,
        capsule_id: [CAPSULE_ID_LEN]u8,
    ) Receipt {
        self.denied_requests += 1;
        self.assertInvariants();
        return .{
            .ordinal = 0,
            .route = route,
            .verdict = verdict,
            .origin_session_hash = origin_hash,
            .capsule_id = capsule_id,
            .sink_effect_count = self.sink_count,
            .secret_bytes_exposed = 0,
        };
    }

    pub fn invoke(self: *CapabilityBroker, req: Invocation) Receipt {
        self.assertInvariants();
        self.total_requests += 1;

        var zero_id: [CAPSULE_ID_LEN]u8 = @splat(0);
        var origin_hash: [ORIGIN_HASH_LEN]u8 = @splat(0);

        req.origin_session.validate() catch |err| {
            const v: Verdict = if (err == error.InvalidOrigin) .invalid_origin else .invalid_session;
            return self.deny(req.route, v, origin_hash, zero_id);
        };
        origin_hash = req.origin_session.digest();

        _ = req.untrusted_page_claim;

        const current_gen = self.currentGenerationFor(req.origin_session.origin, req.origin_session.session_id) orelse {
            return self.deny(req.route, .invalid_session, origin_hash, zero_id);
        };
        if (req.origin_session.document_generation != current_gen) {
            return self.deny(req.route, .stale_generation, origin_hash, zero_id);
        }

        if (req.now_unix == 0) {
            return self.deny(req.route, .capsule_expired, origin_hash, zero_id);
        }

        if (req.runner_id.len == 0 or req.runner_id.len > MAX_RUNNER_ID_LEN) {
            return self.deny(req.route, .scope_denied, origin_hash, zero_id);
        }

        if (!std.ascii.eqlIgnoreCase(req.host, req.origin_session.hostSlice())) {
            return self.deny(req.route, .scope_denied, origin_hash, zero_id);
        }

        if (!isValidStrictPath(req.path)) {
            return self.deny(req.route, .handle_rejected, origin_hash, zero_id);
        }

        if (!self.isRouteGranted(req.route)) {
            return self.deny(req.route, .route_denied, origin_hash, zero_id);
        }

        if (req.capsule_wire.len == 0 or req.capsule_wire.len > MAX_CAPSULE_WIRE_LEN) {
            return self.deny(req.route, .capsule_tampered, origin_hash, zero_id);
        }

        var tag_buf: [MAX_TAG_LEN]u8 = @splat(0);
        const sess_tag = req.origin_session.sessionTag(&tag_buf);
        const cap_mac = self.computeCapsuleMac(req.capsule_wire);
        var cap_tag_buf: [MAX_TAG_LEN]u8 = @splat(0);
        const cap_tag = capsuleMacTag(&cap_mac, &cap_tag_buf);
        const tags = [_][]const u8{ sess_tag, req.route.name(), cap_tag };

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
            const v: Verdict = switch (err) {
                error.Revoked => .capsule_revoked,
                error.Expired, error.NotYetValid => .capsule_expired,
                error.ScopeMismatch => if (!self.hasIssuedCapsuleMac(cap_mac)) .capsule_tampered else .scope_denied,
                else => .handle_rejected,
            };
            return self.deny(req.route, v, origin_hash, zero_id);
        };

        if (verified.claims.epoch < self.min_epoch) {
            return self.deny(req.route, .capsule_revoked, origin_hash, verified.claims.capsule_id);
        }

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
            const v: Verdict = switch (err) {
                error.Revoked => .capsule_revoked,
                error.Expired => .capsule_expired,
                error.HeaderTampered => .capsule_tampered,
                else => .capsule_tampered,
            };
            return self.deny(req.route, v, origin_hash, verified.claims.capsule_id);
        };

        if (out_hdr.epoch < self.min_epoch) {
            return self.deny(req.route, .capsule_revoked, origin_hash, verified.claims.capsule_id);
        }

        if (!std.crypto.timing_safe.eql([CAPSULE_ID_LEN]u8, out_hdr.capsule_id, verified.claims.capsule_id) or
            out_hdr.epoch != verified.claims.epoch or
            !std.mem.eql(u8, out_hdr.runnerIdSlice(), req.runner_id))
        {
            return self.deny(req.route, .scope_denied, origin_hash, verified.claims.capsule_id);
        }

        if (!headerHasTag(&out_hdr, sess_tag) or !headerHasTag(&out_hdr, req.route.name())) {
            return self.deny(req.route, .scope_denied, origin_hash, verified.claims.capsule_id);
        }

        if (req.now_unix < out_pay.issued_at or req.now_unix > out_pay.expires_at) {
            return self.deny(req.route, .capsule_expired, origin_hash, verified.claims.capsule_id);
        }

        out_pay.evaluateRequest(req.route.method(), req.host, req.path) catch {
            return self.deny(req.route, .scope_denied, origin_hash, verified.claims.capsule_id);
        };

        if (req.route == .export_note and (!out_pay.high_privilege or !out_pay.require_pop)) {
            return self.deny(req.route, .pop_denied, origin_hash, verified.claims.capsule_id);
        }

        if (req.route == .read_summary and out_pay.high_privilege) {
            return self.deny(req.route, .scope_denied, origin_hash, verified.claims.capsule_id);
        }

        var validated_pop: ?PopProof = null;
        if (out_pay.require_pop) {
            const pop = req.pop orelse {
                return self.deny(req.route, .pop_denied, origin_hash, verified.claims.capsule_id);
            };
            if (pop.max_skew_secs == 0 or pop.max_skew_secs > MAX_POP_SKEW_SECS) {
                return self.deny(req.route, .pop_denied, origin_hash, verified.claims.capsule_id);
            }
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
                return self.deny(req.route, .pop_denied, origin_hash, verified.claims.capsule_id);
            };
            self.evictExpiredPopNonces(req.now_unix);
            if (self.hasSeenPopNonce(out_hdr.capsule_id, pop.nonce)) {
                return self.deny(req.route, .pop_replayed, origin_hash, verified.claims.capsule_id);
            }
            if (self.pop_nonce_count >= MAX_POP_NONCES) {
                return self.deny(req.route, .pop_table_full, origin_hash, verified.claims.capsule_id);
            }
            validated_pop = pop;
        }

        if (self.sink_count >= MAX_RECEIPTS) {
            return self.deny(req.route, .receipt_log_full, origin_hash, verified.claims.capsule_id);
        }

        if (validated_pop) |pop| {
            std.debug.assert(self.recordPopNonce(out_hdr.capsule_id, pop.nonce, pop.timestamp_unix));
        }

        self.touchSession(req.origin_session.origin, req.origin_session.session_id);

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

fn extractOriginHost(origin: []const u8) ?[]const u8 {
    const rest = if (origin.len > 8 and std.ascii.eqlIgnoreCase(origin[0..8], "https://"))
        origin[8..]
    else if (origin.len > 7 and std.ascii.eqlIgnoreCase(origin[0..7], "http://"))
        origin[7..]
    else
        return null;
    if (rest.len == 0) return null;
    if (std.mem.indexOfScalar(u8, rest, ':')) |colon_idx| {
        return rest[0..colon_idx];
    }
    return rest;
}

pub fn validateOrigin(origin: []const u8) Error!void {
    if (origin.len == 0 or origin.len > MAX_ORIGIN_LEN) {
        return error.InvalidOrigin;
    }
    const rest = if (origin.len > 8 and std.ascii.eqlIgnoreCase(origin[0..8], "https://"))
        origin[8..]
    else if (origin.len > 7 and std.ascii.eqlIgnoreCase(origin[0..7], "http://"))
        origin[7..]
    else
        return error.InvalidOrigin;

    if (rest.len == 0) return error.InvalidOrigin;

    var host = rest;
    if (std.mem.indexOfScalar(u8, rest, ':')) |colon_idx| {
        host = rest[0..colon_idx];
        const port_str = rest[colon_idx + 1 ..];
        if (port_str.len == 0 or port_str.len > 5 or port_str[0] == '0') {
            return error.InvalidOrigin;
        }
        var port_val: u32 = 0;
        for (port_str) |ch| {
            if (ch < '0' or ch > '9') return error.InvalidOrigin;
            port_val = port_val * 10 + (ch - '0');
        }
        if (port_val == 0 or port_val > 65535) return error.InvalidOrigin;
    }

    if (host.len == 0 or host[0] == '.' or host[host.len - 1] == '.') {
        return error.InvalidOrigin;
    }
    if (std.mem.indexOf(u8, host, "..") != null) {
        return error.InvalidOrigin;
    }
    for (host) |ch| {
        if (ch <= 0x20 or ch >= 0x7f or
            ch == '*' or ch == '/' or ch == '\\' or ch == '@' or
            ch == '?' or ch == '#' or ch == '%' or ch == ':')
        {
            return error.InvalidOrigin;
        }
    }
}

fn isValidStrictPath(path: []const u8) bool {
    if (path.len == 0 or path.len > MAX_PATH_LEN or path[0] != '/') return false;
    for (path) |ch| {
        if (ch <= 0x20 or ch >= 0x7f or ch == '\\' or ch == '?' or ch == '#' or ch == '%') return false;
    }
    if (std.mem.indexOf(u8, path, "..") != null) return false;
    if (std.mem.indexOf(u8, path, "//") != null) return false;
    return true;
}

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
    forged_capsule_verdict: []const u8,
    revoked_verdict: []const u8,
    pop_export_verdict: []const u8,
    pop_export_receipt: u64,
    pop_replay_verdict: []const u8,
    epoch_bump_verdict: []const u8,
    stale_generation_verdict: []const u8,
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
        .origin = "https://reading-room.local",
        .session_id = 101,
        .document_generation = 1,
    };
    const origin_b: OriginSession = .{
        .origin = "https://other-origin.local",
        .session_id = 202,
        .document_generation = 1,
    };

    try broker.registerSession(origin_a.origin, origin_a.session_id, origin_a.document_generation);
    try broker.registerSession(origin_b.origin, origin_b.session_id, origin_b.document_generation);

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
        read_wire,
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

    var forged_wire_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    const forged_wire = try sealSyntheticCapsule(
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
        "attacker-forged-secret",
        null,
        0x19,
        &forged_wire_buf,
    );
    const forged_receipt = broker.invoke(.{
        .origin_session = origin_a,
        .route = .read_summary,
        .host = "reading-room.local",
        .path = "/fixtures/summary",
        .runner_id = "worker-reading-1",
        .handle = read_handle,
        .capsule_wire = forged_wire,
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

    try broker.advanceDocumentGeneration("https://reading-room.local", 101, 2);
    const stale_gen_receipt = broker.invoke(.{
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
    try export_broker.registerSession(origin_a.origin, origin_a.session_id, origin_a.document_generation);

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
        export_wire,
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

    const pop_replay_receipt = export_broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "reading-room.local",
        .path = "/fixtures/export",
        .runner_id = "worker-export-1",
        .handle = export_handle,
        .capsule_wire = export_wire,
        .now_unix = 1_700_000_101,
        .pop = .{
            .timestamp_unix = 1_700_000_100,
            .nonce = pop_nonce,
            .signature = pop_sig.toBytes(),
        },
    });

    _ = export_broker.bumpMinEpoch();
    const pop_nonce_2: [caisson.capsule.POP_NONCE_LEN]u8 = @splat(0x9a);
    caisson.capsule.computePopDigest(
        &export_id,
        "POST",
        "reading-room.local",
        "/fixtures/export",
        1_700_000_102,
        &pop_nonce_2,
        &pop_digest,
    );
    const pop_sig_2 = try pop_kp.sign(&pop_digest, null);
    const epoch_bump_receipt = export_broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "reading-room.local",
        .path = "/fixtures/export",
        .runner_id = "worker-export-1",
        .handle = export_handle,
        .capsule_wire = export_wire,
        .now_unix = 1_700_000_102,
        .pop = .{
            .timestamp_unix = 1_700_000_102,
            .nonce = pop_nonce_2,
            .signature = pop_sig_2.toBytes(),
        },
    });

    return .{
        .caisson_version = caisson.versionSlice(),
        .read_verdict = read_receipt.verdict.name(),
        .read_receipt = read_receipt.ordinal,
        .page_claim_export_verdict = claim_export_receipt.verdict.name(),
        .cross_origin_verdict = cross_origin_receipt.verdict.name(),
        .forged_capsule_verdict = forged_receipt.verdict.name(),
        .revoked_verdict = revoked_receipt.verdict.name(),
        .pop_export_verdict = pop_export_receipt.verdict.name(),
        .pop_export_receipt = pop_export_receipt.ordinal,
        .pop_replay_verdict = pop_replay_receipt.verdict.name(),
        .epoch_bump_verdict = epoch_bump_receipt.verdict.name(),
        .stale_generation_verdict = stale_gen_receipt.verdict.name(),
        .sink_effect_count = broker.sink_count,
        .denied_requests = broker.denied_requests,
        .secret_bytes_exposed = read_receipt.secret_bytes_exposed +
            pop_export_receipt.secret_bytes_exposed +
            pop_replay_receipt.secret_bytes_exposed +
            epoch_bump_receipt.secret_bytes_exposed +
            stale_gen_receipt.secret_bytes_exposed,
    };
}

test "synthetic Caisson capability boundary enforces value-blindness, origin/session separation, MAC binding, PoP, replay protection, and revocation" {
    const report = try runSyntheticDemo();
    try std.testing.expectEqualStrings("0.5.0", report.caisson_version);
    try std.testing.expectEqualStrings("allowed", report.read_verdict);
    try std.testing.expectEqual(@as(u64, 1), report.read_receipt);
    try std.testing.expectEqualStrings("route-denied", report.page_claim_export_verdict);
    try std.testing.expectEqualStrings("scope-denied", report.cross_origin_verdict);
    try std.testing.expectEqualStrings("capsule-tampered", report.forged_capsule_verdict);
    try std.testing.expectEqualStrings("capsule-revoked", report.revoked_verdict);
    try std.testing.expectEqualStrings("allowed", report.pop_export_verdict);
    try std.testing.expectEqual(@as(u64, 1), report.pop_export_receipt);
    try std.testing.expectEqualStrings("pop-replayed", report.pop_replay_verdict);
    try std.testing.expectEqualStrings("capsule-revoked", report.epoch_bump_verdict);
    try std.testing.expectEqualStrings("stale-generation", report.stale_generation_verdict);
    try std.testing.expectEqual(@as(u64, 1), report.sink_effect_count);
    try std.testing.expectEqual(@as(u64, 5), report.denied_requests);
    try std.testing.expectEqual(@as(usize, 0), report.secret_bytes_exposed);

    var json_out: [1024]u8 = undefined;
    var fbs = std.Io.Writer.fixed(&json_out);
    try std.json.Stringify.value(report, .{}, &fbs);
    const written = fbs.buffered();
    try std.testing.expect(std.mem.indexOf(u8, written, "synthetic-fixture-only") == null);
    try std.testing.expect(std.mem.indexOf(u8, written, "never-exposed") == null);
}

test "missing PoP, tampered capsule, forged capsule, and path traversal fail closed with zero sink side effects" {
    const mac_key: [HANDLE_KEY_LEN]u8 = @splat(0x13);
    const broker_sk: [caisson.hpke.XWing.SECRET_KEY_LEN]u8 = @splat(0x29);
    var broker = try CapabilityBroker.initDeterministic(
        &mac_key,
        &broker_sk,
        CapabilityBroker.routeBit(.export_note) | CapabilityBroker.routeBit(.read_summary),
    );
    defer broker.deinit();

    const origin_a: OriginSession = .{
        .origin = "https://vault.local:8443",
        .session_id = 7,
        .document_generation = 3,
    };
    try broker.registerSession(origin_a.origin, origin_a.session_id, origin_a.document_generation);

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
        wire,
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

    var forged_wire_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    const forged_wire = try sealSyntheticCapsule(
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
        "forged-attacker-secret",
        pop_kp.public_key.toBytes(),
        0x39,
        &forged_wire_buf,
    );
    const forged_res = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "vault.local",
        .path = "/api/notes",
        .runner_id = "worker-vault",
        .handle = handle,
        .capsule_wire = forged_wire,
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.capsule_tampered, forged_res.verdict);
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

    const query_confusion = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "vault.local",
        .path = "/api/notes?admin=1",
        .runner_id = "worker-vault",
        .handle = handle,
        .capsule_wire = wire,
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.handle_rejected, query_confusion.verdict);
    try std.testing.expectEqual(@as(u64, 0), broker.sink_count);

    const encoded_traversal = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "vault.local",
        .path = "/api/%2e%2e/admin",
        .runner_id = "worker-vault",
        .handle = handle,
        .capsule_wire = wire,
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.handle_rejected, encoded_traversal.verdict);
    try std.testing.expectEqual(@as(u64, 0), broker.sink_count);

    const double_slash = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "vault.local",
        .path = "//api/notes",
        .runner_id = "worker-vault",
        .handle = handle,
        .capsule_wire = wire,
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.handle_rejected, double_slash.verdict);
    try std.testing.expectEqual(@as(u64, 0), broker.sink_count);
}

test "hardened PoP skew cap, non-PoP high-privilege rejection, wrong-key broker, and scoped revocations fail closed" {
    const mac_key: [HANDLE_KEY_LEN]u8 = @splat(0x19);
    const broker_sk: [caisson.hpke.XWing.SECRET_KEY_LEN]u8 = @splat(0x2a);
    const other_sk: [caisson.hpke.XWing.SECRET_KEY_LEN]u8 = @splat(0x2b);
    var broker = try CapabilityBroker.initDeterministic(
        &mac_key,
        &broker_sk,
        CapabilityBroker.routeBit(.read_summary) | CapabilityBroker.routeBit(.export_note),
    );
    defer broker.deinit();

    var other_broker = try CapabilityBroker.initDeterministic(
        &mac_key,
        &other_sk,
        CapabilityBroker.routeBit(.read_summary) | CapabilityBroker.routeBit(.export_note),
    );
    defer other_broker.deinit();

    const origin_a: OriginSession = .{ .origin = "https://alpha.local", .session_id = 10, .document_generation = 1 };
    const origin_b: OriginSession = .{ .origin = "https://beta.local", .session_id = 20, .document_generation = 1 };
    try broker.registerSession(origin_a.origin, origin_a.session_id, origin_a.document_generation);
    try broker.registerSession(origin_b.origin, origin_b.session_id, origin_b.document_generation);
    try other_broker.registerSession(origin_a.origin, origin_a.session_id, origin_a.document_generation);

    const pop_kp = std.crypto.sign.Ed25519.KeyPair.generateDeterministic(@splat(0x51)) catch unreachable;

    const no_pop_id: caisson.revocation.CapsuleId = @splat(0xd1);
    var no_pop_wire_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    const no_pop_wire = try sealSyntheticCapsule(
        &broker.broker_pk,
        origin_a,
        .export_note,
        "alpha.local",
        "/export",
        "worker-a",
        no_pop_id,
        1000,
        2000,
        1,
        "synthetic-export-no-pop",
        null,
        0x41,
        &no_pop_wire_buf,
    );
    var no_pop_handle_buf: [HANDLE_MAX_LEN]u8 = undefined;
    const no_pop_handle = try broker.mintHandle(
        origin_a,
        .export_note,
        "alpha.local",
        "/export",
        "worker-a",
        no_pop_id,
        1000,
        2000,
        1,
        no_pop_wire,
        &no_pop_handle_buf,
    );
    const denied_no_pop = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "alpha.local",
        .path = "/export",
        .runner_id = "worker-a",
        .handle = no_pop_handle,
        .capsule_wire = no_pop_wire,
        .now_unix = 1200,
    });
    try std.testing.expectEqual(Verdict.pop_denied, denied_no_pop.verdict);
    try std.testing.expectEqual(@as(u64, 0), broker.sink_count);

    const export_id: caisson.revocation.CapsuleId = @splat(0xd2);
    var export_wire_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    const export_wire = try sealSyntheticCapsule(
        &broker.broker_pk,
        origin_a,
        .export_note,
        "alpha.local",
        "/export",
        "worker-a",
        export_id,
        1000,
        2000,
        1,
        "synthetic-export-pop",
        pop_kp.public_key.toBytes(),
        0x42,
        &export_wire_buf,
    );
    var export_handle_buf: [HANDLE_MAX_LEN]u8 = undefined;
    const export_handle = try broker.mintHandle(
        origin_a,
        .export_note,
        "alpha.local",
        "/export",
        "worker-a",
        export_id,
        1000,
        2000,
        1,
        export_wire,
        &export_handle_buf,
    );

    const nonce1: [caisson.capsule.POP_NONCE_LEN]u8 = @splat(0xa1);
    var digest: [32]u8 = undefined;
    caisson.capsule.computePopDigest(&export_id, "POST", "alpha.local", "/export", 1200, &nonce1, &digest);
    const sig1 = try pop_kp.sign(&digest, null);

    const huge_skew = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "alpha.local",
        .path = "/export",
        .runner_id = "worker-a",
        .handle = export_handle,
        .capsule_wire = export_wire,
        .now_unix = 1200,
        .pop = .{
            .timestamp_unix = 1200,
            .nonce = nonce1,
            .signature = sig1.toBytes(),
            .max_skew_secs = MAX_POP_SKEW_SECS + 1,
        },
    });
    try std.testing.expectEqual(Verdict.pop_denied, huge_skew.verdict);
    try std.testing.expectEqual(@as(u64, 0), broker.sink_count);

    const ok1 = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "alpha.local",
        .path = "/export",
        .runner_id = "worker-a",
        .handle = export_handle,
        .capsule_wire = export_wire,
        .now_unix = 1200,
        .pop = .{
            .timestamp_unix = 1200,
            .nonce = nonce1,
            .signature = sig1.toBytes(),
        },
    });
    try std.testing.expectEqual(Verdict.allowed, ok1.verdict);
    try std.testing.expectEqual(@as(u64, 1), broker.sink_count);

    const replay1 = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "alpha.local",
        .path = "/export",
        .runner_id = "worker-a",
        .handle = export_handle,
        .capsule_wire = export_wire,
        .now_unix = 1201,
        .pop = .{
            .timestamp_unix = 1200,
            .nonce = nonce1,
            .signature = sig1.toBytes(),
        },
    });
    try std.testing.expectEqual(Verdict.pop_replayed, replay1.verdict);
    try std.testing.expectEqual(@as(u64, 1), broker.sink_count);

    const nonce2: [caisson.capsule.POP_NONCE_LEN]u8 = @splat(0xa2);
    caisson.capsule.computePopDigest(&export_id, "POST", "alpha.local", "/export", 1202, &nonce2, &digest);
    const sig2 = try pop_kp.sign(&digest, null);
    const ok2 = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "alpha.local",
        .path = "/export",
        .runner_id = "worker-a",
        .handle = export_handle,
        .capsule_wire = export_wire,
        .now_unix = 1202,
        .pop = .{
            .timestamp_unix = 1202,
            .nonce = nonce2,
            .signature = sig2.toBytes(),
        },
    });
    try std.testing.expectEqual(Verdict.allowed, ok2.verdict);
    try std.testing.expectEqual(@as(u64, 2), broker.sink_count);

    const wrong_broker_res = other_broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "alpha.local",
        .path = "/export",
        .runner_id = "worker-a",
        .handle = export_handle,
        .capsule_wire = export_wire,
        .now_unix = 1202,
        .pop = .{
            .timestamp_unix = 1202,
            .nonce = nonce2,
            .signature = sig2.toBytes(),
        },
    });
    try std.testing.expectEqual(Verdict.capsule_tampered, wrong_broker_res.verdict);
    try std.testing.expectEqual(@as(u64, 0), other_broker.sink_count);

    const read_a_id: caisson.revocation.CapsuleId = @splat(0xd3);
    const read_b_id: caisson.revocation.CapsuleId = @splat(0xd4);
    var wire_a_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    var wire_b_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    const wire_a = try sealSyntheticCapsule(&broker.broker_pk, origin_a, .read_summary, "alpha.local", "/sum", "worker-a", read_a_id, 1000, 2000, 1, "synthetic-a", null, 0x43, &wire_a_buf);
    const wire_b = try sealSyntheticCapsule(&broker.broker_pk, origin_b, .read_summary, "beta.local", "/sum", "worker-b", read_b_id, 1000, 2000, 1, "synthetic-b", null, 0x44, &wire_b_buf);
    var handle_a_buf: [HANDLE_MAX_LEN]u8 = undefined;
    var handle_b_buf: [HANDLE_MAX_LEN]u8 = undefined;
    const handle_a = try broker.mintHandle(origin_a, .read_summary, "alpha.local", "/sum", "worker-a", read_a_id, 1000, 2000, 1, wire_a, &handle_a_buf);
    const handle_b = try broker.mintHandle(origin_b, .read_summary, "beta.local", "/sum", "worker-b", read_b_id, 1000, 2000, 1, wire_b, &handle_b_buf);

    try broker.revokeOriginSession(origin_a, 0);
    const revoked_a = broker.invoke(.{
        .origin_session = origin_a,
        .route = .read_summary,
        .host = "alpha.local",
        .path = "/sum",
        .runner_id = "worker-a",
        .handle = handle_a,
        .capsule_wire = wire_a,
        .now_unix = 1205,
    });
    try std.testing.expectEqual(Verdict.capsule_revoked, revoked_a.verdict);

    const unaffected_b = broker.invoke(.{
        .origin_session = origin_b,
        .route = .read_summary,
        .host = "beta.local",
        .path = "/sum",
        .runner_id = "worker-b",
        .handle = handle_b,
        .capsule_wire = wire_b,
        .now_unix = 1205,
    });
    try std.testing.expectEqual(Verdict.allowed, unaffected_b.verdict);

    try broker.revokeRunner("worker-b", 0);
    const revoked_runner_b = broker.invoke(.{
        .origin_session = origin_b,
        .route = .read_summary,
        .host = "beta.local",
        .path = "/sum",
        .runner_id = "worker-b",
        .handle = handle_b,
        .capsule_wire = wire_b,
        .now_unix = 1206,
    });
    try std.testing.expectEqual(Verdict.capsule_revoked, revoked_runner_b.verdict);

    const zero_clock = broker.invoke(.{
        .origin_session = origin_b,
        .route = .read_summary,
        .host = "beta.local",
        .path = "/sum",
        .runner_id = "worker-b",
        .handle = handle_b,
        .capsule_wire = wire_b,
        .now_unix = 0,
    });
    try std.testing.expectEqual(Verdict.capsule_expired, zero_clock.verdict);
}

/// A broker with one session, one capsule valid from 1000 to 2000, and a handle for it.
const Fixture = struct {
    const session: OriginSession = .{ .origin = "https://alpha.local", .session_id = 10, .document_generation = 1 };
    const capsule_id: caisson.revocation.CapsuleId = @splat(0xe1);
    const refused_before_unseal: caisson.revocation.CapsuleId = @splat(0);
    const path = "/item";

    broker: CapabilityBroker,
    route: Route,
    wire_buf: [MAX_CAPSULE_WIRE_LEN]u8,
    wire_len: usize,
    handle_buf: [HANDLE_MAX_LEN]u8,
    handle_len: usize,

    fn init(self: *Fixture, route: Route, handle_expires_at: u64, pop_pk: ?[caisson.capsule.POP_PK_LEN]u8) !void {
        self.route = route;
        self.broker = try CapabilityBroker.initDeterministic(&@splat(0x15), &@splat(0x2c), CapabilityBroker.routeBit(route));
        errdefer self.broker.deinit();
        try self.broker.registerSession(session.origin, session.session_id, session.document_generation);
        const wire = try sealSyntheticCapsule(&self.broker.broker_pk, session, route, "alpha.local", path, "worker-a", capsule_id, 1000, 2000, 1, "synthetic-fixture", pop_pk, 0x45, &self.wire_buf);
        self.wire_len = wire.len;
        const handle = try self.broker.mintHandle(session, route, "alpha.local", path, "worker-a", capsule_id, 1000, handle_expires_at, 1, wire, &self.handle_buf);
        self.handle_len = handle.len;
    }

    fn request(self: *const Fixture, handle: []const u8, now_unix: u64, pop: ?PopProof) Invocation {
        return .{
            .origin_session = session,
            .route = self.route,
            .host = "alpha.local",
            .path = path,
            .runner_id = "worker-a",
            .handle = handle,
            .capsule_wire = self.wire_buf[0..self.wire_len],
            .now_unix = now_unix,
            .pop = pop,
        };
    }

    fn issuedHandle(self: *const Fixture) []const u8 {
        return self.handle_buf[0..self.handle_len];
    }

    fn expectAllowed(self: *Fixture, req: Invocation) !void {
        const sinks = self.broker.sink_count;
        const receipt = self.broker.invoke(req);
        try std.testing.expectEqual(Verdict.allowed, receipt.verdict);
        try std.testing.expectEqual(sinks + 1, receipt.ordinal);
        try std.testing.expectEqual(sinks + 1, self.broker.sink_count);
    }

    /// The request must be refused with `verdict` and change nothing but the request counters.
    /// `id` tells where: a receipt names the capsule only once its handle has been accepted.
    fn expectRefused(self: *Fixture, verdict: Verdict, id: caisson.revocation.CapsuleId, req: Invocation) !void {
        const broker = &self.broker;
        const sinks = broker.sink_count;
        const nonces = broker.pop_nonce_count;
        const clock = broker.access_clock;
        const revocations = broker.revocations.stateHash64();
        const denied = broker.denied_requests;
        const receipt = broker.invoke(req);
        try std.testing.expectEqual(verdict, receipt.verdict);
        try std.testing.expectEqual(id, receipt.capsule_id);
        try std.testing.expectEqual(@as(u64, 0), receipt.ordinal);
        try std.testing.expectEqual(sinks, receipt.sink_effect_count);
        try std.testing.expectEqual(sinks, broker.sink_count);
        try std.testing.expectEqual(nonces, broker.pop_nonce_count);
        try std.testing.expectEqual(clock, broker.access_clock);
        try std.testing.expectEqual(revocations, broker.revocations.stateHash64());
        try std.testing.expectEqual(denied + 1, broker.denied_requests);
    }
};

test "a handle is refused from its own expiry second while its capsule is still valid" {
    var fixture: Fixture = undefined;
    try fixture.init(.read_summary, 1500, null);
    defer fixture.broker.deinit();
    const handle = fixture.issuedHandle();
    try fixture.expectAllowed(fixture.request(handle, 1499, null));
    for ([_]u64{ 1500, 1999 }) |now| {
        try fixture.expectRefused(.capsule_expired, Fixture.refused_before_unseal, fixture.request(handle, now, null));
    }
}

test "a revoked capsule is refused at its handle, before it is unsealed" {
    var fixture: Fixture = undefined;
    try fixture.init(.read_summary, 2000, null);
    defer fixture.broker.deinit();
    const req = fixture.request(fixture.issuedHandle(), 1200, null);
    try fixture.expectAllowed(req);
    try fixture.broker.revocations.revokeCapsule(Fixture.capsule_id, 0);
    try fixture.expectRefused(.capsule_revoked, Fixture.refused_before_unseal, req);
}

test "a handle revoked by its capsule MAC tag, which the capsule header does not carry, is refused" {
    var fixture: Fixture = undefined;
    try fixture.init(.read_summary, 2000, null);
    defer fixture.broker.deinit();
    const req = fixture.request(fixture.issuedHandle(), 1200, null);
    try fixture.expectAllowed(req);
    const mac = fixture.broker.computeCapsuleMac(req.capsule_wire);
    var tag_buf: [MAX_TAG_LEN]u8 = undefined;
    try fixture.broker.revocations.revokeTag(CapabilityBroker.capsuleMacTag(&mac, &tag_buf), 0);
    try fixture.expectRefused(.capsule_revoked, Fixture.refused_before_unseal, req);
}

test "a handle with a changed MAC, or with a later expiry under its old MAC, is refused" {
    const cap = caisson.capability_handle;
    const base64 = std.base64.url_safe_no_pad;
    var fixture: Fixture = undefined;
    try fixture.init(.read_summary, 1500, null);
    defer fixture.broker.deinit();
    const handle = fixture.issuedHandle();
    try fixture.expectAllowed(fixture.request(handle, 1200, null));

    // Changed as bytes, so that the handle stays well-formed and only its MAC is wrong.
    const encoded = handle[handle.len - cap.ENCODED_FRAME_LEN ..];
    var issued: [cap.FRAME_LEN]u8 = undefined;
    try base64.Decoder.decode(&issued, encoded);
    var forged_buf: [HANDLE_MAX_LEN]u8 = undefined;
    const forged = forged_buf[0..handle.len];
    @memcpy(forged, handle);
    const forged_encoded = forged[handle.len - cap.ENCODED_FRAME_LEN ..];

    for (cap.PAYLOAD_LEN..cap.FRAME_LEN) |i| {
        var frame = issued;
        frame[i] ^= 0x01;
        _ = base64.Encoder.encode(forged_encoded, &frame);
        try fixture.expectRefused(.handle_rejected, Fixture.refused_before_unseal, fixture.request(forged, 1200, null));
    }

    var frame = issued;
    const expires_at = frame[28..36];
    try std.testing.expectEqual(@as(u64, 1500), std.mem.readInt(u64, expires_at, .little));
    std.mem.writeInt(u64, expires_at, 1900, .little);
    _ = base64.Encoder.encode(forged_encoded, &frame);
    try fixture.expectRefused(.handle_rejected, Fixture.refused_before_unseal, fixture.request(forged, 1600, null));
}

test "a PoP with a bad signature is refused and does not use up its nonce" {
    const Ed25519 = std.crypto.sign.Ed25519;
    const key = try Ed25519.KeyPair.generateDeterministic(@splat(0x52));
    const other_key = try Ed25519.KeyPair.generateDeterministic(@splat(0x53));
    var fixture: Fixture = undefined;
    try fixture.init(.export_note, 2000, key.public_key.toBytes());
    defer fixture.broker.deinit();
    const handle = fixture.issuedHandle();

    const nonce: [caisson.capsule.POP_NONCE_LEN]u8 = @splat(0xa7);
    var digest: [32]u8 = undefined;
    caisson.capsule.computePopDigest(&Fixture.capsule_id, "POST", "alpha.local", Fixture.path, 1200, &nonce, &digest);
    const good = (try key.sign(&digest, null)).toBytes();
    var other_digest: [32]u8 = undefined;
    caisson.capsule.computePopDigest(&Fixture.capsule_id, "POST", "alpha.local", "/other", 1200, &nonce, &other_digest);

    var bad = [_][caisson.capsule.POP_SIG_LEN]u8{
        good,
        good,
        (try other_key.sign(&digest, null)).toBytes(),
        (try key.sign(&other_digest, null)).toBytes(),
    };
    bad[0][0] ^= 0x01;
    bad[1][32] ^= 0x01;
    for (bad) |signature| {
        try fixture.expectRefused(.pop_denied, Fixture.capsule_id, fixture.request(handle, 1200, .{ .timestamp_unix = 1200, .nonce = nonce, .signature = signature }));
    }
    try fixture.expectAllowed(fixture.request(handle, 1200, .{ .timestamp_unix = 1200, .nonce = nonce, .signature = good }));
}

test "untracked sessions, future generations, stale generations, cross-scheme/port origins, and LRU eviction fail closed" {
    const mac_key: [HANDLE_KEY_LEN]u8 = @splat(0x61);
    const broker_sk: [caisson.hpke.XWing.SECRET_KEY_LEN]u8 = @splat(0x62);
    var broker = try CapabilityBroker.initDeterministic(
        &mac_key,
        &broker_sk,
        CapabilityBroker.routeBit(.read_summary),
    );
    defer broker.deinit();

    const gen1_s1: OriginSession = .{ .origin = "https://docs.local", .session_id = 10, .document_generation = 1 };
    const gen2_s1: OriginSession = .{ .origin = "https://docs.local", .session_id = 10, .document_generation = 2 };
    const gen3_s1: OriginSession = .{ .origin = "https://docs.local", .session_id = 10, .document_generation = 3 };
    const http_s1: OriginSession = .{ .origin = "http://docs.local", .session_id = 10, .document_generation = 1 };
    const port_s1: OriginSession = .{ .origin = "https://docs.local:8443", .session_id = 10, .document_generation = 1 };
    const gen1_s2: OriginSession = .{ .origin = "https://docs.local", .session_id = 20, .document_generation = 1 };
    const other_origin: OriginSession = .{ .origin = "https://evil.local", .session_id = 10, .document_generation = 1 };

    const id_g1: caisson.revocation.CapsuleId = @splat(0xe1);
    const id_g2: caisson.revocation.CapsuleId = @splat(0xe2);
    const id_s2: caisson.revocation.CapsuleId = @splat(0xe3);

    var wire_g1_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    var wire_g2_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    var wire_s2_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    const wire_g1 = try sealSyntheticCapsule(&broker.broker_pk, gen1_s1, .read_summary, "docs.local", "/doc", "worker-1", id_g1, 1000, 3000, 1, "synthetic-g1", null, 0x71, &wire_g1_buf);
    const wire_g2 = try sealSyntheticCapsule(&broker.broker_pk, gen2_s1, .read_summary, "docs.local", "/doc", "worker-1", id_g2, 1000, 3000, 1, "synthetic-g2", null, 0x72, &wire_g2_buf);
    const wire_s2 = try sealSyntheticCapsule(&broker.broker_pk, gen1_s2, .read_summary, "docs.local", "/doc", "worker-2", id_s2, 1000, 3000, 1, "synthetic-s2", null, 0x73, &wire_s2_buf);

    var h_g1_buf: [HANDLE_MAX_LEN]u8 = undefined;
    var h_g2_buf: [HANDLE_MAX_LEN]u8 = undefined;
    var h_s2_buf: [HANDLE_MAX_LEN]u8 = undefined;

    try std.testing.expectError(error.InvalidSession, broker.mintHandle(gen1_s1, .read_summary, "docs.local", "/doc", "worker-1", id_g1, 1000, 3000, 1, wire_g1, &h_g1_buf));

    const untracked_invoke = broker.invoke(.{
        .origin_session = gen1_s1,
        .route = .read_summary,
        .host = "docs.local",
        .path = "/doc",
        .runner_id = "worker-1",
        .handle = "b20_csn_cap_v1.untracked",
        .capsule_wire = wire_g1,
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.invalid_session, untracked_invoke.verdict);

    try broker.registerSession(gen1_s1.origin, gen1_s1.session_id, gen1_s1.document_generation);
    try broker.registerSession(gen1_s2.origin, gen1_s2.session_id, gen1_s2.document_generation);
    try broker.registerSession(http_s1.origin, http_s1.session_id, http_s1.document_generation);
    try broker.registerSession(port_s1.origin, port_s1.session_id, port_s1.document_generation);
    try broker.registerSession(other_origin.origin, other_origin.session_id, other_origin.document_generation);

    try std.testing.expectError(error.StaleGeneration, broker.mintHandle(gen2_s1, .read_summary, "docs.local", "/doc", "worker-1", id_g2, 1000, 3000, 1, wire_g2, &h_g2_buf));

    const h_g1 = try broker.mintHandle(gen1_s1, .read_summary, "docs.local", "/doc", "worker-1", id_g1, 1000, 3000, 1, wire_g1, &h_g1_buf);
    const h_s2 = try broker.mintHandle(gen1_s2, .read_summary, "docs.local", "/doc", "worker-2", id_s2, 1000, 3000, 1, wire_s2, &h_s2_buf);

    const future_invoke = broker.invoke(.{
        .origin_session = gen3_s1,
        .route = .read_summary,
        .host = "docs.local",
        .path = "/doc",
        .runner_id = "worker-1",
        .handle = h_g1,
        .capsule_wire = wire_g1,
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.stale_generation, future_invoke.verdict);

    const cross_scheme = broker.invoke(.{
        .origin_session = http_s1,
        .route = .read_summary,
        .host = "docs.local",
        .path = "/doc",
        .runner_id = "worker-1",
        .handle = h_g1,
        .capsule_wire = wire_g1,
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.scope_denied, cross_scheme.verdict);

    const cross_port = broker.invoke(.{
        .origin_session = port_s1,
        .route = .read_summary,
        .host = "docs.local",
        .path = "/doc",
        .runner_id = "worker-1",
        .handle = h_g1,
        .capsule_wire = wire_g1,
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.scope_denied, cross_port.verdict);

    const ok_g1 = broker.invoke(.{
        .origin_session = gen1_s1,
        .route = .read_summary,
        .host = "docs.local",
        .path = "/doc",
        .runner_id = "worker-1",
        .handle = h_g1,
        .capsule_wire = wire_g1,
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.allowed, ok_g1.verdict);
    try std.testing.expectEqual(@as(u64, 1), broker.sink_count);

    const cross_runner = broker.invoke(.{
        .origin_session = gen1_s1,
        .route = .read_summary,
        .host = "docs.local",
        .path = "/doc",
        .runner_id = "worker-2",
        .handle = h_g1,
        .capsule_wire = wire_g1,
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.scope_denied, cross_runner.verdict);

    const cross_origin_host = broker.invoke(.{
        .origin_session = other_origin,
        .route = .read_summary,
        .host = "evil.local",
        .path = "/doc",
        .runner_id = "worker-1",
        .handle = h_g1,
        .capsule_wire = wire_g1,
        .now_unix = 1500,
    });
    try std.testing.expectEqual(Verdict.scope_denied, cross_origin_host.verdict);

    try broker.advanceDocumentGeneration("https://DOCS.LOCAL", 10, 2);
    try std.testing.expectError(error.StaleGeneration, broker.advanceDocumentGeneration("https://docs.local", 10, 2));
    try std.testing.expectError(error.StaleGeneration, broker.advanceDocumentGeneration("https://docs.local", 10, 1));
    try std.testing.expectError(error.StaleGeneration, broker.mintHandle(gen1_s1, .read_summary, "docs.local", "/doc", "worker-1", id_g1, 1000, 3000, 1, wire_g1, &h_g1_buf));
    const h_g2 = try broker.mintHandle(gen2_s1, .read_summary, "docs.local", "/doc", "worker-1", id_g2, 1000, 3000, 1, wire_g2, &h_g2_buf);

    const stale_replay = broker.invoke(.{
        .origin_session = gen1_s1,
        .route = .read_summary,
        .host = "docs.local",
        .path = "/doc",
        .runner_id = "worker-1",
        .handle = h_g1,
        .capsule_wire = wire_g1,
        .now_unix = 1501,
    });
    try std.testing.expectEqual(Verdict.stale_generation, stale_replay.verdict);
    try std.testing.expectEqual(@as(u64, 1), broker.sink_count);

    const ok_g2 = broker.invoke(.{
        .origin_session = gen2_s1,
        .route = .read_summary,
        .host = "docs.local",
        .path = "/doc",
        .runner_id = "worker-1",
        .handle = h_g2,
        .capsule_wire = wire_g2,
        .now_unix = 1502,
    });
    try std.testing.expectEqual(Verdict.allowed, ok_g2.verdict);

    const unaffected_s2 = broker.invoke(.{
        .origin_session = gen1_s2,
        .route = .read_summary,
        .host = "docs.local",
        .path = "/doc",
        .runner_id = "worker-2",
        .handle = h_s2,
        .capsule_wire = wire_s2,
        .now_unix = 1502,
    });
    try std.testing.expectEqual(Verdict.allowed, unaffected_s2.verdict);

    _ = broker.bumpMinEpoch();
    try std.testing.expectError(error.InvalidScope, broker.mintHandle(gen2_s1, .read_summary, "docs.local", "/doc", "worker-1", id_g2, 1000, 3000, 1, wire_g2, &h_g2_buf));
    const stale_epoch = broker.invoke(.{
        .origin_session = gen2_s1,
        .route = .read_summary,
        .host = "docs.local",
        .path = "/doc",
        .runner_id = "worker-1",
        .handle = h_g2,
        .capsule_wire = wire_g2,
        .now_unix = 1503,
    });
    try std.testing.expectEqual(Verdict.capsule_revoked, stale_epoch.verdict);
    try std.testing.expectEqual(@as(u64, 3), broker.sink_count);

    for (0..MAX_TRACKED_SESSIONS + 8) |i| {
        try broker.registerSession("https://lru.local", @as(u64, i + 100), 1);
    }
    try std.testing.expectEqual(@as(u8, MAX_TRACKED_SESSIONS), broker.tracked_session_count);
    try std.testing.expect(broker.currentGenerationFor("https://lru.local", 100) == null);
    try std.testing.expectEqual(@as(?u64, 1), broker.currentGenerationFor("https://lru.local", MAX_TRACKED_SESSIONS + 107));
    broker.assertInvariants();
}

test "PoP nonce table evicts expired entries and reports pop-table-full instead of pop-replayed when saturated" {
    const mac_key: [HANDLE_KEY_LEN]u8 = @splat(0x71);
    const broker_sk: [caisson.hpke.XWing.SECRET_KEY_LEN]u8 = @splat(0x72);
    var broker = try CapabilityBroker.initDeterministic(
        &mac_key,
        &broker_sk,
        CapabilityBroker.routeBit(.export_note),
    );
    defer broker.deinit();

    const origin_a: OriginSession = .{ .origin = "https://pop.local", .session_id = 5, .document_generation = 1 };
    try broker.registerSession(origin_a.origin, origin_a.session_id, origin_a.document_generation);

    const pop_kp = std.crypto.sign.Ed25519.KeyPair.generateDeterministic(@splat(0x66)) catch unreachable;
    const export_id: caisson.revocation.CapsuleId = @splat(0xf1);
    var wire_buf: [MAX_CAPSULE_WIRE_LEN]u8 = undefined;
    const wire = try sealSyntheticCapsule(
        &broker.broker_pk,
        origin_a,
        .export_note,
        "pop.local",
        "/export",
        "worker-pop",
        export_id,
        1000,
        5000,
        1,
        "synthetic-pop-saturation",
        pop_kp.public_key.toBytes(),
        0x55,
        &wire_buf,
    );
    var handle_buf: [HANDLE_MAX_LEN]u8 = undefined;
    const handle = try broker.mintHandle(
        origin_a,
        .export_note,
        "pop.local",
        "/export",
        "worker-pop",
        export_id,
        1000,
        5000,
        1,
        wire,
        &handle_buf,
    );

    for (0..MAX_POP_NONCES) |i| {
        var nonce: [caisson.capsule.POP_NONCE_LEN]u8 = @splat(0);
        std.mem.writeInt(u64, nonce[0..8], @as(u64, i + 1), .little);
        try std.testing.expect(broker.recordPopNonce(export_id, nonce, 1500));
    }

    const fresh_nonce: [caisson.capsule.POP_NONCE_LEN]u8 = @splat(0xee);
    var digest: [32]u8 = undefined;
    caisson.capsule.computePopDigest(&export_id, "POST", "pop.local", "/export", 1505, &fresh_nonce, &digest);
    const sig = try pop_kp.sign(&digest, null);

    const full_res = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "pop.local",
        .path = "/export",
        .runner_id = "worker-pop",
        .handle = handle,
        .capsule_wire = wire,
        .now_unix = 1505,
        .pop = .{
            .timestamp_unix = 1505,
            .nonce = fresh_nonce,
            .signature = sig.toBytes(),
        },
    });
    try std.testing.expectEqual(Verdict.pop_table_full, full_res.verdict);
    try std.testing.expectEqual(@as(u64, 0), broker.sink_count);

    const later_now: u64 = 1500 + MAX_POP_SKEW_SECS + 10;
    caisson.capsule.computePopDigest(&export_id, "POST", "pop.local", "/export", later_now, &fresh_nonce, &digest);
    const sig_later = try pop_kp.sign(&digest, null);
    const evicted_ok = broker.invoke(.{
        .origin_session = origin_a,
        .route = .export_note,
        .host = "pop.local",
        .path = "/export",
        .runner_id = "worker-pop",
        .handle = handle,
        .capsule_wire = wire,
        .now_unix = later_now,
        .pop = .{
            .timestamp_unix = later_now,
            .nonce = fresh_nonce,
            .signature = sig_later.toBytes(),
        },
    });
    try std.testing.expectEqual(Verdict.allowed, evicted_ok.verdict);
    try std.testing.expectEqual(@as(u16, 1), broker.pop_nonce_count);
    broker.assertInvariants();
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
        .origin = "https://dst.local",
        .session_id = 42,
        .document_generation = 1,
    };
    try broker.registerSession(good_origin.origin, good_origin.session_id, good_origin.document_generation);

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
        wire,
        &handle_buf,
    );

    for (0..300) |_| {
        const before_sink = broker.sink_count;
        const op = rng.uintLessThan(u8, 10);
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
                    .origin_session = .{ .origin = "https://dst.local", .session_id = 42, .document_generation = 2 },
                    .route = .read_summary,
                    .host = "dst.local",
                    .path = "/items",
                    .runner_id = "worker-dst",
                    .handle = handle,
                    .capsule_wire = wire,
                    .now_unix = 250,
                });
                try std.testing.expectEqual(Verdict.stale_generation, r.verdict);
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
                    .origin_session = .{ .origin = "https://*.evil.local", .session_id = 42, .document_generation = 1 },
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
            5 => {
                const r = broker.invoke(.{
                    .origin_session = good_origin,
                    .route = .read_summary,
                    .host = "evil.local",
                    .path = "/items",
                    .runner_id = "worker-dst",
                    .handle = handle,
                    .capsule_wire = wire,
                    .now_unix = 250,
                });
                try std.testing.expectEqual(Verdict.scope_denied, r.verdict);
                try std.testing.expectEqual(before_sink, broker.sink_count);
            },
            6 => {
                const r = broker.invoke(.{
                    .origin_session = good_origin,
                    .route = .read_summary,
                    .host = "dst.local",
                    .path = "/items/../secret",
                    .runner_id = "worker-dst",
                    .handle = handle,
                    .capsule_wire = wire,
                    .now_unix = 250,
                });
                try std.testing.expectEqual(Verdict.handle_rejected, r.verdict);
                try std.testing.expectEqual(before_sink, broker.sink_count);
            },
            7 => {
                const r = broker.invoke(.{
                    .origin_session = good_origin,
                    .route = .read_summary,
                    .host = "dst.local",
                    .path = "/items/%2e%2e/secret",
                    .runner_id = "worker-dst",
                    .handle = handle,
                    .capsule_wire = wire,
                    .now_unix = 250,
                });
                try std.testing.expectEqual(Verdict.handle_rejected, r.verdict);
                try std.testing.expectEqual(before_sink, broker.sink_count);
            },
            8 => {
                const r = broker.invoke(.{
                    .origin_session = good_origin,
                    .route = .read_summary,
                    .host = "dst.local",
                    .path = "/items",
                    .runner_id = "worker-other",
                    .handle = handle,
                    .capsule_wire = wire,
                    .now_unix = 250,
                });
                try std.testing.expectEqual(Verdict.scope_denied, r.verdict);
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
