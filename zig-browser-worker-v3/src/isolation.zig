const std = @import("std");

pub const MAX_WORKERS: usize = 16;
pub const MAX_REVOKED_IDENTITIES: usize = 128;
pub const MAX_ORIGIN_LEN: usize = 128;
pub const MAX_NODES: usize = 128;
pub const MAX_BYTES: usize = 8192;
pub const MAX_TOTAL_IN_FLIGHT_BYTES: u32 = MAX_BYTES * 4;
pub const MAX_STEPS: u32 = 4096;
pub const MAX_WALL_MS: u32 = 2000;
pub const DIGEST_LEN: usize = 16;

pub const Error = error{
    InvalidOrigin,
    InvalidSession,
    InvalidBudget,
    WorkerTableFull,
    WorkerNotFound,
    WorkerBusy,
    WorkerCancelled,
    WorkerExhausted,
    WorkerRevoked,
    SlotInUse,
    OriginSessionMismatch,
    EpochStale,
    StaleTask,
    BudgetExceeded,
    GlobalBudgetExceeded,
    InvalidFrame,
    StaleGeneration,
    DuplicateActionHandle,
};

pub const WorkBudget = struct {
    max_bytes: u32 = MAX_BYTES,
    max_nodes: u16 = MAX_NODES,
    max_steps: u32 = MAX_STEPS,
    max_wall_ms: u32 = MAX_WALL_MS,

    pub fn validate(self: WorkBudget) Error!void {
        if (self.max_bytes == 0 or self.max_bytes > MAX_BYTES) return error.InvalidBudget;
        if (self.max_nodes == 0 or self.max_nodes > MAX_NODES) return error.InvalidBudget;
        if (self.max_steps == 0 or self.max_steps > MAX_STEPS) return error.InvalidBudget;
        if (self.max_wall_ms == 0 or self.max_wall_ms > MAX_WALL_MS) return error.InvalidBudget;
    }
};

pub const WorkUsage = struct {
    bytes: u32,
    nodes: u16,
    steps: u32,
    wall_ms: u32,
};

pub const NodeKind = enum(u8) {
    root = 1,
    container = 2,
    heading = 3,
    paragraph = 4,
    button = 5,
    text = 6,
};

pub const FrameNode = struct {
    kind: NodeKind,
    parent: ?u16,
    action_handle: u32 = 0,
    disabled: bool = false,
};

pub const CandidateFrame = struct {
    origin: []const u8,
    session_id: u64,
    capability_epoch: u64,
    generation: u64,
    task_id: u64,
    usage: WorkUsage,
    nodes: []const FrameNode,
};

pub const FaultKind = enum(u8) {
    none = 0,
    terminated_before_request = 1,
    terminated_after_reply = 2,
    deadline_timeout = 3,
    budget_overrun = 4,
};

pub const CancelReason = enum(u8) {
    user_navigation = 1,
    origin_switch = 2,
    deadline_exceeded = 3,
    budget_exhausted = 4,
    epoch_revoked = 5,
    supervisor_shutdown = 6,
};

pub const WorkerState = enum(u8) {
    empty = 0,
    ready = 1,
    running = 2,
    cancelled = 3,
    exhausted = 4,
    terminated = 5,
};

pub const CommittedFrame = struct {
    generation: u64 = 0,
    node_count: u16 = 0,
    action_count: u16 = 0,
    frame_digest: [DIGEST_LEN]u8 = @splat(0),
};

const RevokedIdentity = struct {
    active: bool = false,
    identity_digest: [DIGEST_LEN]u8 = @splat(0),
};

pub const WorkerSlot = struct {
    state: WorkerState = .empty,
    origin_buf: [MAX_ORIGIN_LEN]u8 = @splat(0),
    origin_len: u8 = 0,
    session_id: u64 = 0,
    capability_epoch: u64 = 0,
    budget: WorkBudget = .{},
    in_flight_bytes: u32 = 0,
    active_task_id: u64 = 0,
    last_cancel_reason: ?CancelReason = null,
    committed: CommittedFrame = .{},
    commits_total: u64 = 0,
    rejects_total: u64 = 0,
    terminations_total: u64 = 0,
    cancellations_total: u64 = 0,
    exhaustions_total: u64 = 0,

    pub fn originSlice(self: *const WorkerSlot) []const u8 {
        return self.origin_buf[0..@min(@as(usize, self.origin_len), MAX_ORIGIN_LEN)];
    }

    pub fn matchesIdentity(self: *const WorkerSlot, origin: []const u8, session_id: u64) bool {
        if (self.state == .empty) return false;
        return self.session_id == session_id and std.ascii.eqlIgnoreCase(self.originSlice(), origin);
    }

    pub fn assertInvariants(self: *const WorkerSlot) void {
        std.debug.assert(self.origin_len <= MAX_ORIGIN_LEN);
        if (self.state == .empty) {
            std.debug.assert(self.origin_len == 0);
            std.debug.assert(self.session_id == 0);
            std.debug.assert(self.in_flight_bytes == 0);
            std.debug.assert(self.active_task_id == 0);
            std.debug.assert(self.committed.generation == 0);
            for (self.origin_buf) |b| std.debug.assert(b == 0);
            for (self.committed.frame_digest) |b| std.debug.assert(b == 0);
            return;
        }
        std.debug.assert(self.origin_len > 0);
        std.debug.assert(self.session_id > 0);
        std.debug.assert(self.capability_epoch > 0);
        std.debug.assert(self.committed.generation == self.commits_total);
        std.debug.assert(self.committed.action_count <= self.committed.node_count);
        if (self.state == .running) {
            std.debug.assert(self.in_flight_bytes > 0 and self.in_flight_bytes <= self.budget.max_bytes);
            std.debug.assert(self.active_task_id > 0);
        } else {
            std.debug.assert(self.in_flight_bytes == 0);
            std.debug.assert(self.active_task_id == 0);
        }
    }
};

pub const WorkerSupervisor = struct {
    slots: [MAX_WORKERS]WorkerSlot = @splat(.{}),
    active_count: u8 = 0,
    running_count: u8 = 0,
    total_in_flight_bytes: u32 = 0,
    global_epoch: u64 = 1,
    next_task_id: u64 = 1,
    reclaimed_total: u64 = 0,
    revoked_identities: [MAX_REVOKED_IDENTITIES]RevokedIdentity = @splat(.{}),
    revoked_count: u16 = 0,
    revocation_overflow: bool = false,

    pub fn assertInvariants(self: *const WorkerSupervisor) void {
        std.debug.assert(self.global_epoch > 0);
        std.debug.assert(self.next_task_id > 0);
        std.debug.assert(self.total_in_flight_bytes <= MAX_TOTAL_IN_FLIGHT_BYTES);
        std.debug.assert(self.revoked_count <= MAX_REVOKED_IDENTITIES);
        var live: u8 = 0;
        var running: u8 = 0;
        var sum_bytes: u32 = 0;
        for (&self.slots, 0..) |*slot, i| {
            slot.assertInvariants();
            if (slot.state != .empty) {
                live += 1;
                if (slot.state == .running) {
                    running += 1;
                    sum_bytes += slot.in_flight_bytes;
                }
                for (self.slots[i + 1 ..]) |*other| {
                    if (other.state != .empty) {
                        std.debug.assert(!slot.matchesIdentity(other.originSlice(), other.session_id));
                    }
                }
            }
        }
        std.debug.assert(live == self.active_count);
        std.debug.assert(running == self.running_count);
        std.debug.assert(sum_bytes == self.total_in_flight_bytes);

        var active_revoked: u16 = 0;
        for (self.revoked_identities, 0..) |entry, i| {
            if (entry.active) {
                active_revoked += 1;
                for (self.revoked_identities[i + 1 ..]) |other| {
                    if (other.active) {
                        std.debug.assert(!std.mem.eql(u8, &entry.identity_digest, &other.identity_digest));
                    }
                }
            }
        }
        std.debug.assert(active_revoked == self.revoked_count);
    }

    fn releaseInFlight(self: *WorkerSupervisor, slot: *WorkerSlot) void {
        if (slot.state == .running) {
            std.debug.assert(self.running_count > 0);
            std.debug.assert(self.total_in_flight_bytes >= slot.in_flight_bytes);
            self.total_in_flight_bytes -= slot.in_flight_bytes;
            self.running_count -= 1;
            slot.in_flight_bytes = 0;
            slot.active_task_id = 0;
        }
    }

    fn recordRevokedIdentity(self: *WorkerSupervisor, origin: []const u8, session_id: u64) void {
        var digest: [DIGEST_LEN]u8 = undefined;
        computeIdentityDigest(origin, session_id, &digest);
        for (&self.revoked_identities) |*entry| {
            if (entry.active and std.mem.eql(u8, &entry.identity_digest, &digest)) {
                return;
            }
        }
        for (&self.revoked_identities) |*entry| {
            if (!entry.active) {
                entry.* = .{
                    .active = true,
                    .identity_digest = digest,
                };
                self.revoked_count += 1;
                return;
            }
        }
        self.revocation_overflow = true;
    }

    pub fn isRevokedIdentity(self: *const WorkerSupervisor, origin: []const u8, session_id: u64) bool {
        if (self.revocation_overflow) return true;
        var digest: [DIGEST_LEN]u8 = undefined;
        computeIdentityDigest(origin, session_id, &digest);
        for (self.revoked_identities) |entry| {
            if (entry.active and std.mem.eql(u8, &entry.identity_digest, &digest)) {
                return true;
            }
        }
        return false;
    }

    pub fn spawn(
        self: *WorkerSupervisor,
        origin: []const u8,
        session_id: u64,
        budget: WorkBudget,
    ) Error!u8 {
        self.assertInvariants();
        try validateOrigin(origin);
        if (session_id == 0) return error.InvalidSession;
        try budget.validate();

        for (&self.slots, 0..) |*slot, idx| {
            if (slot.matchesIdentity(origin, session_id)) {
                return switch (slot.state) {
                    .ready => blk: {
                        if (slot.capability_epoch < self.global_epoch) {
                            return error.EpochStale;
                        }
                        if (budget.max_bytes > slot.budget.max_bytes or
                            budget.max_nodes > slot.budget.max_nodes or
                            budget.max_steps > slot.budget.max_steps or
                            budget.max_wall_ms > slot.budget.max_wall_ms)
                        {
                            return error.InvalidBudget;
                        }
                        slot.budget = budget;
                        self.assertInvariants();
                        break :blk @intCast(idx);
                    },
                    .running => error.WorkerBusy,
                    .cancelled => error.WorkerCancelled,
                    .exhausted => error.WorkerExhausted,
                    .terminated => error.WorkerRevoked,
                    .empty => unreachable,
                };
            }
        }

        if (self.isRevokedIdentity(origin, session_id)) {
            return error.WorkerRevoked;
        }

        for (&self.slots, 0..) |*slot, idx| {
            if (slot.state == .empty) {
                slot.* = .{
                    .state = .ready,
                    .origin_len = @intCast(origin.len),
                    .session_id = session_id,
                    .capability_epoch = self.global_epoch,
                    .budget = budget,
                };
                for (origin, 0..) |ch, i| {
                    slot.origin_buf[i] = std.ascii.toLower(ch);
                }
                self.active_count += 1;
                self.assertInvariants();
                return @intCast(idx);
            }
        }
        return error.WorkerTableFull;
    }

    pub fn beginWork(
        self: *WorkerSupervisor,
        slot_id: u8,
        origin: []const u8,
        session_id: u64,
        capability_epoch: u64,
        request_bytes: u32,
    ) Error!u64 {
        self.assertInvariants();
        if (slot_id >= MAX_WORKERS or self.slots[slot_id].state == .empty) {
            return error.WorkerNotFound;
        }
        const slot = &self.slots[slot_id];

        if (!slot.matchesIdentity(origin, session_id)) {
            slot.rejects_total += 1;
            self.assertInvariants();
            return error.OriginSessionMismatch;
        }

        switch (slot.state) {
            .ready => {},
            .running => {
                slot.rejects_total += 1;
                self.assertInvariants();
                return error.WorkerBusy;
            },
            .cancelled => {
                slot.rejects_total += 1;
                self.assertInvariants();
                return error.WorkerCancelled;
            },
            .exhausted => {
                slot.rejects_total += 1;
                self.assertInvariants();
                return error.WorkerExhausted;
            },
            .terminated, .empty => {
                slot.rejects_total += 1;
                self.assertInvariants();
                return error.EpochStale;
            },
        }

        if (slot.capability_epoch < self.global_epoch or capability_epoch != self.global_epoch) {
            slot.rejects_total += 1;
            self.assertInvariants();
            return error.EpochStale;
        }

        if (request_bytes == 0 or request_bytes > slot.budget.max_bytes) {
            slot.state = .exhausted;
            slot.last_cancel_reason = .budget_exhausted;
            slot.exhaustions_total += 1;
            slot.rejects_total += 1;
            self.recordRevokedIdentity(slot.originSlice(), slot.session_id);
            self.assertInvariants();
            return error.BudgetExceeded;
        }

        if (self.total_in_flight_bytes + request_bytes > MAX_TOTAL_IN_FLIGHT_BYTES) {
            slot.rejects_total += 1;
            self.assertInvariants();
            return error.GlobalBudgetExceeded;
        }

        const task_id = self.next_task_id;
        self.next_task_id += 1;
        slot.state = .running;
        slot.in_flight_bytes = request_bytes;
        slot.active_task_id = task_id;
        self.total_in_flight_bytes += request_bytes;
        self.running_count += 1;
        self.assertInvariants();
        return task_id;
    }

    pub fn cancelWork(self: *WorkerSupervisor, slot_id: u8, reason: CancelReason) Error!void {
        self.assertInvariants();
        if (slot_id >= MAX_WORKERS or self.slots[slot_id].state == .empty) {
            return error.WorkerNotFound;
        }
        const slot = &self.slots[slot_id];
        self.releaseInFlight(slot);
        slot.last_cancel_reason = reason;
        if (reason == .budget_exhausted) {
            slot.state = .exhausted;
            slot.exhaustions_total += 1;
        } else {
            slot.state = .cancelled;
        }
        slot.cancellations_total += 1;
        self.recordRevokedIdentity(slot.originSlice(), slot.session_id);
        self.assertInvariants();
    }

    pub fn bumpGlobalEpoch(self: *WorkerSupervisor) u64 {
        self.assertInvariants();
        self.global_epoch += 1;
        for (&self.slots) |*slot| {
            if (slot.state == .running) {
                self.releaseInFlight(slot);
                slot.state = .cancelled;
                slot.last_cancel_reason = .epoch_revoked;
                slot.cancellations_total += 1;
                self.recordRevokedIdentity(slot.originSlice(), slot.session_id);
            }
        }
        self.assertInvariants();
        return self.global_epoch;
    }

    pub fn terminate(self: *WorkerSupervisor, slot_id: u8) Error!void {
        self.assertInvariants();
        if (slot_id >= MAX_WORKERS or self.slots[slot_id].state == .empty) {
            return error.WorkerNotFound;
        }
        const slot = &self.slots[slot_id];
        self.releaseInFlight(slot);
        slot.state = .terminated;
        slot.terminations_total += 1;
        self.recordRevokedIdentity(slot.originSlice(), slot.session_id);
        self.assertInvariants();
    }

    pub fn revokeOrigin(self: *WorkerSupervisor, origin: []const u8) Error!u8 {
        self.assertInvariants();
        try validateOrigin(origin);
        var affected: u8 = 0;
        for (&self.slots) |*slot| {
            if (slot.state != .empty and std.ascii.eqlIgnoreCase(slot.originSlice(), origin)) {
                self.releaseInFlight(slot);
                slot.state = .cancelled;
                slot.last_cancel_reason = .origin_switch;
                slot.cancellations_total += 1;
                self.recordRevokedIdentity(slot.originSlice(), slot.session_id);
                affected += 1;
            }
        }
        self.assertInvariants();
        return affected;
    }

    pub fn revokeSession(self: *WorkerSupervisor, origin: []const u8, session_id: u64) Error!u8 {
        self.assertInvariants();
        try validateOrigin(origin);
        if (session_id == 0) return error.InvalidSession;
        var affected: u8 = 0;
        for (&self.slots) |*slot| {
            if (slot.matchesIdentity(origin, session_id)) {
                self.releaseInFlight(slot);
                slot.state = .cancelled;
                slot.last_cancel_reason = .epoch_revoked;
                slot.cancellations_total += 1;
                affected += 1;
            }
        }
        self.recordRevokedIdentity(origin, session_id);
        self.assertInvariants();
        return affected;
    }

    pub fn reclaimSlot(self: *WorkerSupervisor, slot_id: u8) Error!void {
        self.assertInvariants();
        if (slot_id >= MAX_WORKERS or self.slots[slot_id].state == .empty) {
            return error.WorkerNotFound;
        }
        const slot = &self.slots[slot_id];
        if (slot.state == .ready or slot.state == .running) {
            return error.SlotInUse;
        }
        slot.* = .{};
        std.debug.assert(self.active_count > 0);
        self.active_count -= 1;
        self.reclaimed_total += 1;
        self.assertInvariants();
    }

    pub fn reclaimAllInactive(self: *WorkerSupervisor) u8 {
        self.assertInvariants();
        var reclaimed: u8 = 0;
        for (&self.slots) |*slot| {
            if (slot.state == .terminated or slot.state == .cancelled or slot.state == .exhausted) {
                slot.* = .{};
                std.debug.assert(self.active_count > 0);
                self.active_count -= 1;
                self.reclaimed_total += 1;
                reclaimed += 1;
            }
        }
        self.assertInvariants();
        return reclaimed;
    }

    pub fn commit(
        self: *WorkerSupervisor,
        slot_id: u8,
        candidate: CandidateFrame,
        fault: FaultKind,
    ) Error!CommittedFrame {
        self.assertInvariants();
        if (slot_id >= MAX_WORKERS or self.slots[slot_id].state == .empty) {
            return error.WorkerNotFound;
        }
        const slot = &self.slots[slot_id];

        if (!slot.matchesIdentity(candidate.origin, candidate.session_id)) {
            slot.rejects_total += 1;
            self.assertInvariants();
            return error.OriginSessionMismatch;
        }

        switch (slot.state) {
            .running => {},
            .ready => {
                slot.rejects_total += 1;
                self.assertInvariants();
                return error.StaleTask;
            },
            .cancelled => {
                slot.rejects_total += 1;
                self.assertInvariants();
                return error.WorkerCancelled;
            },
            .exhausted => {
                slot.rejects_total += 1;
                self.assertInvariants();
                return error.WorkerExhausted;
            },
            .terminated, .empty => {
                slot.rejects_total += 1;
                self.assertInvariants();
                return error.EpochStale;
            },
        }

        if (candidate.task_id == 0 or candidate.task_id != slot.active_task_id) {
            slot.rejects_total += 1;
            self.assertInvariants();
            return error.StaleTask;
        }

        if (slot.capability_epoch < self.global_epoch or
            candidate.capability_epoch != self.global_epoch)
        {
            self.releaseInFlight(slot);
            slot.state = .cancelled;
            slot.last_cancel_reason = .epoch_revoked;
            slot.cancellations_total += 1;
            slot.rejects_total += 1;
            self.recordRevokedIdentity(slot.originSlice(), slot.session_id);
            self.assertInvariants();
            return error.EpochStale;
        }

        if (fault != .none) {
            self.releaseInFlight(slot);
            if (fault == .budget_overrun) {
                slot.state = .exhausted;
                slot.last_cancel_reason = .budget_exhausted;
                slot.exhaustions_total += 1;
                slot.rejects_total += 1;
                self.recordRevokedIdentity(slot.originSlice(), slot.session_id);
                self.assertInvariants();
                return error.BudgetExceeded;
            }
            slot.state = .terminated;
            slot.terminations_total += 1;
            slot.rejects_total += 1;
            self.recordRevokedIdentity(slot.originSlice(), slot.session_id);
            self.assertInvariants();
            return error.InvalidFrame;
        }

        if (candidate.usage.bytes == 0) {
            self.releaseInFlight(slot);
            slot.state = .ready;
            slot.rejects_total += 1;
            self.assertInvariants();
            return error.InvalidFrame;
        }

        const reserved_overrun = candidate.usage.bytes > slot.in_flight_bytes;
        if (reserved_overrun or
            candidate.usage.bytes > slot.budget.max_bytes or
            candidate.usage.nodes > slot.budget.max_nodes or
            candidate.usage.steps > slot.budget.max_steps or
            candidate.usage.wall_ms > slot.budget.max_wall_ms or
            candidate.nodes.len > candidate.usage.nodes)
        {
            self.releaseInFlight(slot);
            slot.state = .exhausted;
            slot.last_cancel_reason = .budget_exhausted;
            slot.exhaustions_total += 1;
            slot.rejects_total += 1;
            self.recordRevokedIdentity(slot.originSlice(), slot.session_id);
            self.assertInvariants();
            return error.BudgetExceeded;
        }

        if (candidate.generation != slot.committed.generation + 1) {
            self.releaseInFlight(slot);
            slot.state = .ready;
            slot.rejects_total += 1;
            self.assertInvariants();
            return error.StaleGeneration;
        }

        const validated = validateNodes(candidate.nodes, slot.budget.max_nodes) catch |err| {
            self.releaseInFlight(slot);
            slot.state = .ready;
            slot.rejects_total += 1;
            self.assertInvariants();
            return err;
        };

        var digest: [DIGEST_LEN]u8 = undefined;
        computeFrameDigest(candidate, &digest);

        self.releaseInFlight(slot);
        slot.state = .ready;
        slot.committed = .{
            .generation = candidate.generation,
            .node_count = validated.node_count,
            .action_count = validated.action_count,
            .frame_digest = digest,
        };
        slot.commits_total += 1;
        self.assertInvariants();
        return slot.committed;
    }

    pub fn readCommitted(
        self: *const WorkerSupervisor,
        slot_id: u8,
        origin: []const u8,
        session_id: u64,
    ) Error!CommittedFrame {
        if (slot_id >= MAX_WORKERS or self.slots[slot_id].state == .empty) {
            return error.WorkerNotFound;
        }
        const slot = &self.slots[slot_id];
        if (!slot.matchesIdentity(origin, session_id)) {
            return error.OriginSessionMismatch;
        }
        return slot.committed;
    }
};

pub fn validateOrigin(origin: []const u8) Error!void {
    if (origin.len == 0 or origin.len > MAX_ORIGIN_LEN) return error.InvalidOrigin;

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

    if (host.len == 0 or host[0] == '.' or host[host.len - 1] == '.') return error.InvalidOrigin;
    var prev_dot = false;
    for (host) |ch| {
        if (ch <= 0x20 or ch >= 0x7f or
            ch == '*' or ch == '/' or ch == '\\' or ch == '@' or
            ch == '?' or ch == '#' or ch == '%' or ch == ':')
        {
            return error.InvalidOrigin;
        }
        if (ch == '.') {
            if (prev_dot) return error.InvalidOrigin;
            prev_dot = true;
        } else {
            prev_dot = false;
        }
    }
}

fn computeIdentityDigest(origin: []const u8, session_id: u64, out: *[DIGEST_LEN]u8) void {
    var h = std.crypto.hash.Blake3.init(.{});
    h.update("b20-worker-identity-v1\x00");
    for (origin) |ch| {
        h.update(&.{std.ascii.toLower(ch)});
    }
    h.update(&.{0});
    var buf8: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf8, session_id, .little);
    h.update(&buf8);
    h.final(out);
}

const NodeSummary = struct {
    node_count: u16,
    action_count: u16,
};

fn validateNodes(nodes: []const FrameNode, max_nodes: u16) Error!NodeSummary {
    if (nodes.len == 0 or nodes.len > max_nodes or nodes.len > MAX_NODES) {
        return error.InvalidFrame;
    }
    var seen_handles: [MAX_NODES]u32 = @splat(0);
    var action_count: u16 = 0;

    for (nodes, 0..) |node, idx| {
        if (idx == 0) {
            if (node.kind != .root or node.parent != null) return error.InvalidFrame;
        } else {
            if (node.kind == .root) return error.InvalidFrame;
            const parent = node.parent orelse return error.InvalidFrame;
            if (parent >= idx) return error.InvalidFrame;
        }
        if (node.action_handle != 0) {
            if (node.kind != .button) return error.InvalidFrame;
            for (seen_handles[0..action_count]) |existing| {
                if (existing == node.action_handle) return error.DuplicateActionHandle;
            }
            seen_handles[action_count] = node.action_handle;
            action_count += 1;
        }
    }
    return .{
        .node_count = @intCast(nodes.len),
        .action_count = action_count,
    };
}

fn computeFrameDigest(candidate: CandidateFrame, out: *[DIGEST_LEN]u8) void {
    var h = std.crypto.hash.Blake3.init(.{});
    h.update("b20-worker-frame-v1\x00");
    for (candidate.origin) |ch| {
        h.update(&.{std.ascii.toLower(ch)});
    }
    h.update(&.{0});
    var buf8: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf8, candidate.session_id, .little);
    h.update(&buf8);
    std.mem.writeInt(u64, &buf8, candidate.generation, .little);
    h.update(&buf8);
    for (candidate.nodes) |node| {
        var nbuf: [8]u8 = undefined;
        nbuf[0] = @backingInt(node.kind);
        nbuf[1] = @intFromBool(node.disabled);
        const parent_val: u16 = node.parent orelse 0xffff;
        std.mem.writeInt(u16, nbuf[2..4], parent_val, .little);
        std.mem.writeInt(u32, nbuf[4..8], node.action_handle, .little);
        h.update(&nbuf);
    }
    h.final(out);
}

pub const DemoReport = struct {
    schema: u8 = 1,
    slot_a_generation: u64,
    slot_b_generation: u64,
    cross_origin_blocked: bool,
    fault_preserved_generation: bool,
    budget_overrun_blocked: bool,
    epoch_bump_blocked_stale_worker: bool,
    cancelled_late_commit_blocked: bool,
    resurrection_blocked: bool,
    stale_task_blocked: bool,
    reservation_overrun_blocked: bool,
    reclaimed_slots: u8,
    recovered_generation: u64,
};

pub fn runSyntheticDemo() !DemoReport {
    var sup: WorkerSupervisor = .{};
    const slot_a = try sup.spawn("https://reading-room.local", 101, .{});
    const slot_b = try sup.spawn("https://garden-room.local", 202, .{});

    const valid_nodes = [_]FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .heading, .parent = 0 },
        .{ .kind = .button, .parent = 0, .action_handle = 1 },
    };

    const task_a1 = try sup.beginWork(slot_a, "https://reading-room.local", 101, 1, 512);
    const committed_a1 = try sup.commit(slot_a, .{
        .origin = "https://reading-room.local",
        .session_id = 101,
        .capability_epoch = 1,
        .generation = 1,
        .task_id = task_a1,
        .usage = .{ .bytes = 512, .nodes = 3, .steps = 64, .wall_ms = 12 },
        .nodes = &valid_nodes,
    }, .none);

    var cross_origin_blocked = false;
    if (sup.readCommitted(slot_a, "https://garden-room.local", 202)) |_| {} else |err| {
        cross_origin_blocked = err == error.OriginSessionMismatch;
    }

    const task_a2 = try sup.beginWork(slot_a, "https://reading-room.local", 101, 1, 512);
    _ = sup.commit(slot_a, .{
        .origin = "https://reading-room.local",
        .session_id = 101,
        .capability_epoch = 1,
        .generation = 2,
        .task_id = task_a2,
        .usage = .{ .bytes = 512, .nodes = 3, .steps = 64, .wall_ms = 12 },
        .nodes = &valid_nodes,
    }, .terminated_after_reply) catch {};
    const after_fault = try sup.readCommitted(slot_a, "https://reading-room.local", 101);
    const fault_preserved = after_fault.generation == committed_a1.generation and
        std.mem.eql(u8, &after_fault.frame_digest, &committed_a1.frame_digest);

    var resurrection_blocked = false;
    if (sup.spawn("https://reading-room.local", 101, .{})) |_| {} else |err| {
        resurrection_blocked = err == error.WorkerRevoked;
    }

    const budget_slot = try sup.spawn("https://reading-room.local", 102, .{
        .max_bytes = 256,
        .max_nodes = 16,
        .max_steps = 128,
        .max_wall_ms = 500,
    });
    var budget_blocked = false;
    if (sup.beginWork(budget_slot, "https://reading-room.local", 102, 1, 1024)) |_| {} else |err| {
        budget_blocked = err == error.BudgetExceeded;
    }

    const new_epoch = sup.bumpGlobalEpoch();
    var epoch_blocked = false;
    if (sup.beginWork(slot_b, "https://garden-room.local", 202, 1, 512)) |_| {} else |err| {
        epoch_blocked = err == error.EpochStale;
    }

    const cancel_slot = try sup.spawn("https://reading-room.local", 103, .{});
    const stale_task = try sup.beginWork(cancel_slot, "https://reading-room.local", 103, new_epoch, 512);
    try sup.cancelWork(cancel_slot, .user_navigation);
    var cancelled_blocked = false;
    if (sup.commit(cancel_slot, .{
        .origin = "https://reading-room.local",
        .session_id = 103,
        .capability_epoch = new_epoch,
        .generation = 1,
        .task_id = stale_task,
        .usage = .{ .bytes = 512, .nodes = 3, .steps = 64, .wall_ms = 12 },
        .nodes = &valid_nodes,
    }, .none)) |_| {} else |err| {
        cancelled_blocked = err == error.WorkerCancelled;
    }

    const temp_slot = try sup.spawn("https://ephemeral.local", 303, .{});
    const temp_task = try sup.beginWork(temp_slot, "https://ephemeral.local", 303, new_epoch, 64);
    var reservation_overrun_blocked = false;
    if (sup.commit(temp_slot, .{
        .origin = "https://ephemeral.local",
        .session_id = 303,
        .capability_epoch = new_epoch,
        .generation = 1,
        .task_id = temp_task,
        .usage = .{ .bytes = 512, .nodes = 3, .steps = 64, .wall_ms = 12 },
        .nodes = &valid_nodes,
    }, .none)) |_| {} else |err| {
        reservation_overrun_blocked = err == error.BudgetExceeded;
    }
    const reclaimed = sup.reclaimAllInactive();

    const recovered_slot = try sup.spawn("https://reading-room.local", 104, .{});
    const fresh_task = try sup.beginWork(recovered_slot, "https://reading-room.local", 104, new_epoch, 512);
    var stale_task_blocked = false;
    if (sup.commit(recovered_slot, .{
        .origin = "https://reading-room.local",
        .session_id = 104,
        .capability_epoch = new_epoch,
        .generation = 1,
        .task_id = stale_task,
        .usage = .{ .bytes = 512, .nodes = 3, .steps = 64, .wall_ms = 12 },
        .nodes = &valid_nodes,
    }, .none)) |_| {} else |err| {
        stale_task_blocked = err == error.StaleTask;
    }

    const recovered = try sup.commit(recovered_slot, .{
        .origin = "https://reading-room.local",
        .session_id = 104,
        .capability_epoch = new_epoch,
        .generation = 1,
        .task_id = fresh_task,
        .usage = .{ .bytes = 512, .nodes = 3, .steps = 64, .wall_ms = 12 },
        .nodes = &valid_nodes,
    }, .none);

    return .{
        .slot_a_generation = committed_a1.generation,
        .slot_b_generation = (try sup.readCommitted(slot_b, "https://garden-room.local", 202)).generation,
        .cross_origin_blocked = cross_origin_blocked,
        .fault_preserved_generation = fault_preserved,
        .budget_overrun_blocked = budget_blocked,
        .epoch_bump_blocked_stale_worker = epoch_blocked,
        .cancelled_late_commit_blocked = cancelled_blocked,
        .resurrection_blocked = resurrection_blocked,
        .stale_task_blocked = stale_task_blocked,
        .reservation_overrun_blocked = reservation_overrun_blocked,
        .reclaimed_slots = reclaimed,
        .recovered_generation = recovered.generation,
    };
}

test "synthetic worker supervisor enforces origin/session separation, budgets, epoch invalidation, cancellation, and cleanup" {
    const report = try runSyntheticDemo();
    try std.testing.expectEqual(@as(u64, 1), report.slot_a_generation);
    try std.testing.expectEqual(@as(u64, 0), report.slot_b_generation);
    try std.testing.expect(report.cross_origin_blocked);
    try std.testing.expect(report.fault_preserved_generation);
    try std.testing.expect(report.budget_overrun_blocked);
    try std.testing.expect(report.epoch_bump_blocked_stale_worker);
    try std.testing.expect(report.cancelled_late_commit_blocked);
    try std.testing.expect(report.resurrection_blocked);
    try std.testing.expect(report.stale_task_blocked);
    try std.testing.expect(report.reservation_overrun_blocked);
    try std.testing.expectEqual(@as(u8, 4), report.reclaimed_slots);
    try std.testing.expectEqual(@as(u64, 1), report.recovered_generation);
}

test "duplicate action handles, invalid parent links, under-reported node usage, and stale generations fail closed" {
    var sup: WorkerSupervisor = .{};
    const slot = try sup.spawn("https://strict.local", 9, .{});
    const good_nodes = [_]FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .button, .parent = 0, .action_handle = 7 },
    };
    const t1 = try sup.beginWork(slot, "https://strict.local", 9, 1, 128);
    const c1 = try sup.commit(slot, .{
        .origin = "https://strict.local",
        .session_id = 9,
        .capability_epoch = 1,
        .generation = 1,
        .task_id = t1,
        .usage = .{ .bytes = 128, .nodes = 2, .steps = 10, .wall_ms = 5 },
        .nodes = &good_nodes,
    }, .none);

    const dup_handles = [_]FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .button, .parent = 0, .action_handle = 7 },
        .{ .kind = .button, .parent = 0, .action_handle = 7 },
    };
    const t2 = try sup.beginWork(slot, "https://strict.local", 9, 1, 128);
    try std.testing.expectError(error.DuplicateActionHandle, sup.commit(slot, .{
        .origin = "https://strict.local",
        .session_id = 9,
        .capability_epoch = 1,
        .generation = 2,
        .task_id = t2,
        .usage = .{ .bytes = 128, .nodes = 3, .steps = 10, .wall_ms = 5 },
        .nodes = &dup_handles,
    }, .none));

    const bad_parent = [_]FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .button, .parent = 1, .action_handle = 8 },
    };
    const t3 = try sup.beginWork(slot, "https://strict.local", 9, 1, 128);
    try std.testing.expectError(error.InvalidFrame, sup.commit(slot, .{
        .origin = "https://strict.local",
        .session_id = 9,
        .capability_epoch = 1,
        .generation = 2,
        .task_id = t3,
        .usage = .{ .bytes = 128, .nodes = 2, .steps = 10, .wall_ms = 5 },
        .nodes = &bad_parent,
    }, .none));

    const t4 = try sup.beginWork(slot, "https://strict.local", 9, 1, 128);
    try std.testing.expectError(error.StaleGeneration, sup.commit(slot, .{
        .origin = "https://strict.local",
        .session_id = 9,
        .capability_epoch = 1,
        .generation = 1,
        .task_id = t4,
        .usage = .{ .bytes = 128, .nodes = 2, .steps = 10, .wall_ms = 5 },
        .nodes = &good_nodes,
    }, .none));

    const t5 = try sup.beginWork(slot, "https://strict.local", 9, 1, 128);
    try std.testing.expectError(error.BudgetExceeded, sup.commit(slot, .{
        .origin = "https://strict.local",
        .session_id = 9,
        .capability_epoch = 1,
        .generation = 2,
        .task_id = t5,
        .usage = .{ .bytes = 128, .nodes = 1, .steps = 10, .wall_ms = 5 },
        .nodes = &good_nodes,
    }, .none));

    const after = try sup.readCommitted(slot, "https://strict.local", 9);
    try std.testing.expectEqual(c1.generation, after.generation);
    try std.testing.expectEqualSlices(u8, &c1.frame_digest, &after.frame_digest);
}

test "commits skipping beginWork, stale task_id replay, and malformed origins fail closed without disturbing active work" {
    var sup: WorkerSupervisor = .{};

    const bad_origins = [_][]const u8{
        "",
        "bare-host.local",
        "ftp://scheme.local",
        "https://",
        "https://.leading.local",
        "https://trailing.local.",
        "https://double..dot.local",
        "https://port.local:",
        "https://port.local:0",
        "https://port.local:080",
        "https://port.local:65536",
        "https://port.local:abc",
        "https://path.local/sub",
        "https://query.local?x=1",
        "https://frag.local#sec",
        "https://pct%2e.local",
        "https://user@host.local",
    };
    for (bad_origins) |bad| {
        try std.testing.expectError(error.InvalidOrigin, sup.spawn(bad, 1, .{}));
    }

    const slot = try sup.spawn("https://strict-task.local:8443", 11, .{});
    const nodes = [_]FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .button, .parent = 0, .action_handle = 4 },
    };

    try std.testing.expectError(error.StaleTask, sup.commit(slot, .{
        .origin = "https://strict-task.local:8443",
        .session_id = 11,
        .capability_epoch = 1,
        .generation = 1,
        .task_id = 0,
        .usage = .{ .bytes = 128, .nodes = 2, .steps = 10, .wall_ms = 5 },
        .nodes = &nodes,
    }, .none));

    try std.testing.expectError(error.StaleTask, sup.commit(slot, .{
        .origin = "https://strict-task.local:8443",
        .session_id = 11,
        .capability_epoch = 1,
        .generation = 1,
        .task_id = 999,
        .usage = .{ .bytes = 128, .nodes = 2, .steps = 10, .wall_ms = 5 },
        .nodes = &nodes,
    }, .none));

    const task1 = try sup.beginWork(slot, "https://strict-task.local:8443", 11, 1, 256);
    try sup.cancelWork(slot, .user_navigation);
    try std.testing.expectError(error.WorkerCancelled, sup.spawn("https://strict-task.local:8443", 11, .{}));
    try sup.reclaimSlot(slot);
    try std.testing.expectError(error.WorkerRevoked, sup.spawn("https://strict-task.local:8443", 11, .{}));

    const slot2 = try sup.spawn("https://strict-task.local:8443", 12, .{});
    const task2 = try sup.beginWork(slot2, "https://strict-task.local:8443", 12, 1, 256);
    try std.testing.expect(task2 > task1);

    try std.testing.expectError(error.StaleTask, sup.commit(slot2, .{
        .origin = "https://strict-task.local:8443",
        .session_id = 12,
        .capability_epoch = 1,
        .generation = 1,
        .task_id = task1,
        .usage = .{ .bytes = 128, .nodes = 2, .steps = 10, .wall_ms = 5 },
        .nodes = &nodes,
    }, .none));
    try std.testing.expectEqual(WorkerState.running, sup.slots[slot2].state);
    try std.testing.expectEqual(task2, sup.slots[slot2].active_task_id);
    try std.testing.expectEqual(@as(u32, 256), sup.total_in_flight_bytes);

    const committed = try sup.commit(slot2, .{
        .origin = "https://strict-task.local:8443",
        .session_id = 12,
        .capability_epoch = 1,
        .generation = 1,
        .task_id = task2,
        .usage = .{ .bytes = 256, .nodes = 2, .steps = 10, .wall_ms = 5 },
        .nodes = &nodes,
    }, .none);
    try std.testing.expectEqual(@as(u64, 1), committed.generation);
    try std.testing.expectEqual(@as(u32, 0), sup.total_in_flight_bytes);

    const task3 = try sup.beginWork(slot2, "https://strict-task.local:8443", 12, 1, 128);
    try std.testing.expectError(error.BudgetExceeded, sup.commit(slot2, .{
        .origin = "https://strict-task.local:8443",
        .session_id = 12,
        .capability_epoch = 1,
        .generation = 2,
        .task_id = task3,
        .usage = .{ .bytes = 512, .nodes = 2, .steps = 10, .wall_ms = 5 },
        .nodes = &nodes,
    }, .none));
    try std.testing.expectEqual(WorkerState.exhausted, sup.slots[slot2].state);
    try std.testing.expectEqual(@as(u32, 0), sup.total_in_flight_bytes);
    try std.testing.expectError(error.WorkerExhausted, sup.spawn("https://strict-task.local:8443", 12, .{}));

    const slot3 = try sup.spawn("https://strict-task.local:8443", 13, .{});
    const task4 = try sup.beginWork(slot3, "https://strict-task.local:8443", 13, 1, 128);
    try std.testing.expectError(error.InvalidFrame, sup.commit(slot3, .{
        .origin = "https://strict-task.local:8443",
        .session_id = 13,
        .capability_epoch = 1,
        .generation = 1,
        .task_id = task4,
        .usage = .{ .bytes = 0, .nodes = 2, .steps = 10, .wall_ms = 5 },
        .nodes = &nodes,
    }, .none));
    try std.testing.expectEqual(@as(u32, 0), sup.total_in_flight_bytes);
    const after = try sup.readCommitted(slot2, "https://strict-task.local:8443", 12);
    try std.testing.expectEqual(committed.generation, after.generation);
    sup.assertInvariants();
}

test "spawn cannot undo cancellation, exhaustion, termination, or cross-scheme/port origin isolation" {
    var sup: WorkerSupervisor = .{};

    const s_https = try sup.spawn("https://example.local", 1, .{});
    const s_http = try sup.spawn("http://example.local", 1, .{});
    const s_port = try sup.spawn("https://example.local:8443", 1, .{});
    try std.testing.expect(s_https != s_http);
    try std.testing.expect(s_https != s_port);
    try std.testing.expect(s_http != s_port);

    try sup.cancelWork(s_https, .user_navigation);
    try std.testing.expectError(error.WorkerCancelled, sup.spawn("https://example.local", 1, .{}));
    try sup.reclaimSlot(s_https);
    try std.testing.expectError(error.WorkerRevoked, sup.spawn("https://example.local", 1, .{}));

    try sup.terminate(s_http);
    try std.testing.expectError(error.WorkerRevoked, sup.spawn("http://example.local", 1, .{}));
    try sup.reclaimSlot(s_http);
    try std.testing.expectError(error.WorkerRevoked, sup.spawn("http://example.local", 1, .{}));

    try std.testing.expectEqual(WorkerState.ready, sup.slots[s_port].state);
    sup.assertInvariants();
}

test "cross-origin and cross-session isolation matrix enforces strict slot separation and origin-scoped revocation" {
    var sup: WorkerSupervisor = .{};
    const a_s1 = try sup.spawn("https://Alpha.Local", 1, .{});
    const a_s2 = try sup.spawn("https://alpha.local", 2, .{});
    const b_s1 = try sup.spawn("https://beta.local", 1, .{});
    try std.testing.expect(a_s1 != a_s2);
    try std.testing.expect(a_s1 != b_s1);
    try std.testing.expect(a_s2 != b_s1);

    const same_slot = try sup.spawn("https://ALPHA.LOCAL", 1, .{});
    try std.testing.expectEqual(a_s1, same_slot);

    const nodes = [_]FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .button, .parent = 0, .action_handle = 1 },
    };

    const ta1 = try sup.beginWork(a_s1, "https://alpha.local", 1, 1, 200);
    const ca1 = try sup.commit(a_s1, .{
        .origin = "https://alpha.local",
        .session_id = 1,
        .capability_epoch = 1,
        .generation = 1,
        .task_id = ta1,
        .usage = .{ .bytes = 200, .nodes = 2, .steps = 20, .wall_ms = 5 },
        .nodes = &nodes,
    }, .none);
    const ta2 = try sup.beginWork(a_s2, "https://alpha.local", 2, 1, 200);
    const ca2 = try sup.commit(a_s2, .{
        .origin = "https://alpha.local",
        .session_id = 2,
        .capability_epoch = 1,
        .generation = 1,
        .task_id = ta2,
        .usage = .{ .bytes = 200, .nodes = 2, .steps = 20, .wall_ms = 5 },
        .nodes = &nodes,
    }, .none);
    const tb1 = try sup.beginWork(b_s1, "https://beta.local", 1, 1, 200);
    const cb1 = try sup.commit(b_s1, .{
        .origin = "https://beta.local",
        .session_id = 1,
        .capability_epoch = 1,
        .generation = 1,
        .task_id = tb1,
        .usage = .{ .bytes = 200, .nodes = 2, .steps = 20, .wall_ms = 5 },
        .nodes = &nodes,
    }, .none);

    try std.testing.expect(!std.mem.eql(u8, &ca1.frame_digest, &ca2.frame_digest));
    try std.testing.expect(!std.mem.eql(u8, &ca1.frame_digest, &cb1.frame_digest));

    try std.testing.expectError(error.OriginSessionMismatch, sup.beginWork(a_s1, "https://beta.local", 1, 1, 128));
    try std.testing.expectError(error.OriginSessionMismatch, sup.beginWork(a_s1, "https://alpha.local", 2, 1, 128));
    try std.testing.expectError(error.OriginSessionMismatch, sup.readCommitted(a_s1, "https://alpha.local", 2));
    try std.testing.expectError(error.OriginSessionMismatch, sup.readCommitted(b_s1, "https://alpha.local", 1));

    const a_task = try sup.beginWork(a_s1, "https://alpha.local", 1, 1, 1024);
    _ = try sup.beginWork(a_s2, "https://alpha.local", 2, 1, 1024);
    const b_task = try sup.beginWork(b_s1, "https://beta.local", 1, 1, 1024);
    try std.testing.expectEqual(@as(u32, 3072), sup.total_in_flight_bytes);

    const revoked_alpha = try sup.revokeOrigin("https://ALPHA.LOCAL");
    try std.testing.expectEqual(@as(u8, 2), revoked_alpha);
    try std.testing.expectEqual(@as(u32, 1024), sup.total_in_flight_bytes);
    try std.testing.expectEqual(@as(u8, 1), sup.running_count);

    try std.testing.expectError(error.WorkerCancelled, sup.commit(a_s1, .{
        .origin = "https://alpha.local",
        .session_id = 1,
        .capability_epoch = 1,
        .generation = 2,
        .task_id = a_task,
        .usage = .{ .bytes = 200, .nodes = 2, .steps = 20, .wall_ms = 5 },
        .nodes = &nodes,
    }, .none));

    const cb2 = try sup.commit(b_s1, .{
        .origin = "https://beta.local",
        .session_id = 1,
        .capability_epoch = 1,
        .generation = 2,
        .task_id = b_task,
        .usage = .{ .bytes = 200, .nodes = 2, .steps = 20, .wall_ms = 5 },
        .nodes = &nodes,
    }, .none);
    try std.testing.expectEqual(@as(u64, 2), cb2.generation);
    try std.testing.expectEqual(@as(u32, 0), sup.total_in_flight_bytes);

    const gamma_s1 = try sup.spawn("https://gamma.local", 1, .{});
    const revoked_b1 = try sup.revokeSession("https://beta.local", 1);
    try std.testing.expectEqual(@as(u8, 1), revoked_b1);
    try std.testing.expectEqual(WorkerState.cancelled, sup.slots[b_s1].state);
    try std.testing.expectEqual(WorkerState.ready, sup.slots[gamma_s1].state);
    sup.assertInvariants();
}

test "bounded worker cancellation, global resource contention without cross-tenant DoS, and slot reclamation leave zero leaked state" {
    var sup: WorkerSupervisor = .{};
    var slots: [MAX_WORKERS]u8 = undefined;
    for (0..MAX_WORKERS) |i| {
        var name_buf: [48]u8 = undefined;
        const origin = std.fmt.bufPrint(&name_buf, "https://origin-{d}.local", .{i}) catch unreachable;
        slots[i] = try sup.spawn(origin, @as(u64, i + 1), .{});
    }
    try std.testing.expectEqual(@as(u8, MAX_WORKERS), sup.active_count);
    try std.testing.expectError(error.WorkerTableFull, sup.spawn("https://overflow.local", 999, .{}));

    for (0..4) |i| {
        var name_buf: [48]u8 = undefined;
        const origin = std.fmt.bufPrint(&name_buf, "https://origin-{d}.local", .{i}) catch unreachable;
        _ = try sup.beginWork(slots[i], origin, @as(u64, i + 1), 1, MAX_BYTES);
    }
    try std.testing.expectEqual(MAX_TOTAL_IN_FLIGHT_BYTES, sup.total_in_flight_bytes);
    try std.testing.expectEqual(@as(u8, 4), sup.running_count);

    try std.testing.expectError(error.GlobalBudgetExceeded, sup.beginWork(slots[4], "https://origin-4.local", 5, 1, 1));
    try std.testing.expectEqual(WorkerState.ready, sup.slots[slots[4]].state);
    try std.testing.expectError(error.SlotInUse, sup.reclaimSlot(slots[0]));

    for (0..4) |i| {
        try sup.cancelWork(slots[i], .deadline_exceeded);
    }
    try std.testing.expectEqual(@as(u32, 0), sup.total_in_flight_bytes);
    try std.testing.expectEqual(@as(u8, 0), sup.running_count);

    const t4 = try sup.beginWork(slots[4], "https://origin-4.local", 5, 1, 64);
    try std.testing.expect(t4 > 0);
    try sup.cancelWork(slots[4], .user_navigation);

    const reclaimed = sup.reclaimAllInactive();
    try std.testing.expectEqual(@as(u8, 5), reclaimed);
    try std.testing.expectEqual(@as(u8, MAX_WORKERS - 5), sup.active_count);

    for (0..5) |i| {
        try std.testing.expectEqual(WorkerState.empty, sup.slots[slots[i]].state);
        try std.testing.expectError(error.WorkerNotFound, sup.readCommitted(slots[i], "https://origin-0.local", 1));
    }

    const fresh_slot = try sup.spawn("https://recovered.local", 1000, .{});
    try std.testing.expect(fresh_slot < MAX_WORKERS);
    _ = try sup.beginWork(fresh_slot, "https://recovered.local", 1000, 1, 1024);
    try std.testing.expectEqual(@as(u32, 1024), sup.total_in_flight_bytes);
    try sup.terminate(fresh_slot);
    try std.testing.expectEqual(@as(u32, 0), sup.total_in_flight_bytes);
    try sup.reclaimSlot(fresh_slot);
    sup.assertInvariants();
}

test "seeded DST adversarial driver preserves worker isolation, cancellation, revocation, and exhaustion cleanup invariants" {
    var prng = std.Random.DefaultPrng.init(0xb20c_0701_dead_beef);
    const rng = prng.random();

    var sup: WorkerSupervisor = .{};
    const origins = [_][]const u8{
        "https://alpha.local",
        "https://beta.local",
        "https://gamma.local",
        "https://delta.local",
    };
    var next_session = [_]u64{ 1, 1, 1, 1 };
    const good_nodes = [_]FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .button, .parent = 0, .action_handle = 1 },
    };

    for (0..600) |_| {
        const idx = rng.uintLessThan(usize, origins.len);
        const origin = origins[idx];
        const session_id = next_session[idx];
        const op = rng.uintLessThan(u8, 11);

        switch (op) {
            0 => {
                const slot_id = sup.spawn(origin, session_id, .{}) catch {
                    next_session[idx] += 1;
                    continue;
                };
                const before = try sup.readCommitted(slot_id, origin, session_id);
                const tid = sup.beginWork(slot_id, origin, session_id, sup.global_epoch, 256) catch continue;
                const c = try sup.commit(slot_id, .{
                    .origin = origin,
                    .session_id = session_id,
                    .capability_epoch = sup.global_epoch,
                    .generation = before.generation + 1,
                    .task_id = tid,
                    .usage = .{ .bytes = 256, .nodes = 2, .steps = 32, .wall_ms = 8 },
                    .nodes = &good_nodes,
                }, .none);
                try std.testing.expectEqual(before.generation + 1, c.generation);
            },
            1 => {
                const slot_id = sup.spawn(origin, session_id, .{}) catch continue;
                const before = try sup.readCommitted(slot_id, origin, session_id);
                const other = origins[(idx + 1) % origins.len];
                try std.testing.expectError(error.OriginSessionMismatch, sup.commit(slot_id, .{
                    .origin = other,
                    .session_id = session_id,
                    .capability_epoch = sup.global_epoch,
                    .generation = before.generation + 1,
                    .task_id = 1,
                    .usage = .{ .bytes = 256, .nodes = 2, .steps = 32, .wall_ms = 8 },
                    .nodes = &good_nodes,
                }, .none));
                const after = try sup.readCommitted(slot_id, origin, session_id);
                try std.testing.expectEqual(before.generation, after.generation);
            },
            2 => {
                const slot_id = sup.spawn(origin, session_id, .{}) catch continue;
                const before = try sup.readCommitted(slot_id, origin, session_id);
                const tid = sup.beginWork(slot_id, origin, session_id, sup.global_epoch, 512) catch continue;
                try sup.cancelWork(slot_id, .deadline_exceeded);
                try std.testing.expectError(error.WorkerCancelled, sup.commit(slot_id, .{
                    .origin = origin,
                    .session_id = session_id,
                    .capability_epoch = sup.global_epoch,
                    .generation = before.generation + 1,
                    .task_id = tid,
                    .usage = .{ .bytes = 256, .nodes = 2, .steps = 32, .wall_ms = 8 },
                    .nodes = &good_nodes,
                }, .none));
                try std.testing.expectError(error.WorkerCancelled, sup.spawn(origin, session_id, .{}));
                const after = try sup.readCommitted(slot_id, origin, session_id);
                try std.testing.expectEqual(before.generation, after.generation);
                next_session[idx] += 1;
            },
            3 => {
                const slot_id = sup.spawn(origin, session_id, .{}) catch continue;
                const before = try sup.readCommitted(slot_id, origin, session_id);
                try std.testing.expectError(error.StaleTask, sup.commit(slot_id, .{
                    .origin = origin,
                    .session_id = session_id,
                    .capability_epoch = sup.global_epoch,
                    .generation = before.generation + 1,
                    .task_id = 0,
                    .usage = .{ .bytes = 256, .nodes = 2, .steps = 32, .wall_ms = 8 },
                    .nodes = &good_nodes,
                }, .none));
                const after = try sup.readCommitted(slot_id, origin, session_id);
                try std.testing.expectEqual(before.generation, after.generation);
            },
            4 => {
                _ = sup.bumpGlobalEpoch();
            },
            5 => {
                _ = try sup.revokeOrigin(origin);
                next_session[idx] += 1;
            },
            6 => {
                _ = try sup.revokeSession(origin, session_id);
                next_session[idx] += 1;
            },
            7 => {
                _ = sup.reclaimAllInactive();
            },
            8 => {
                const slot_id = sup.spawn(origin, session_id, .{}) catch continue;
                const before = try sup.readCommitted(slot_id, origin, session_id);
                const tid = sup.beginWork(slot_id, origin, session_id, sup.global_epoch, 128) catch continue;
                try std.testing.expectError(error.BudgetExceeded, sup.commit(slot_id, .{
                    .origin = origin,
                    .session_id = session_id,
                    .capability_epoch = sup.global_epoch,
                    .generation = before.generation + 1,
                    .task_id = tid,
                    .usage = .{ .bytes = 512, .nodes = 2, .steps = 32, .wall_ms = 8 },
                    .nodes = &good_nodes,
                }, .none));
                const after = try sup.readCommitted(slot_id, origin, session_id);
                try std.testing.expectEqual(before.generation, after.generation);
                next_session[idx] += 1;
            },
            9 => {
                const slot_id = sup.spawn(origin, session_id, .{}) catch continue;
                const before = try sup.readCommitted(slot_id, origin, session_id);
                const tid = sup.beginWork(slot_id, origin, session_id, sup.global_epoch, 256) catch continue;
                try std.testing.expectError(error.StaleTask, sup.commit(slot_id, .{
                    .origin = origin,
                    .session_id = session_id,
                    .capability_epoch = sup.global_epoch,
                    .generation = before.generation + 1,
                    .task_id = tid - 1,
                    .usage = .{ .bytes = 128, .nodes = 2, .steps = 32, .wall_ms = 8 },
                    .nodes = &good_nodes,
                }, .none));
                const c = try sup.commit(slot_id, .{
                    .origin = origin,
                    .session_id = session_id,
                    .capability_epoch = sup.global_epoch,
                    .generation = before.generation + 1,
                    .task_id = tid,
                    .usage = .{ .bytes = 128, .nodes = 2, .steps = 32, .wall_ms = 8 },
                    .nodes = &good_nodes,
                }, .none);
                try std.testing.expectEqual(before.generation + 1, c.generation);
            },
            else => {
                const slot_id = sup.spawn(origin, session_id, .{}) catch continue;
                const before = try sup.readCommitted(slot_id, origin, session_id);
                try sup.terminate(slot_id);
                const after = try sup.readCommitted(slot_id, origin, session_id);
                try std.testing.expectEqual(before.generation, after.generation);
                next_session[idx] += 1;
            },
        }
        sup.assertInvariants();
    }
}
