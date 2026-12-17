const std = @import("std");

pub const MAX_WORKERS: usize = 16;
pub const MAX_ORIGIN_LEN: usize = 128;
pub const MAX_NODES: usize = 128;
pub const MAX_BYTES: usize = 8192;
pub const MAX_STEPS: u32 = 4096;
pub const MAX_WALL_MS: u32 = 2000;
pub const DIGEST_LEN: usize = 16;

pub const Error = error{
    InvalidOrigin,
    InvalidSession,
    InvalidBudget,
    WorkerTableFull,
    WorkerNotFound,
    OriginSessionMismatch,
    EpochStale,
    BudgetExceeded,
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

pub const WorkerState = enum(u8) {
    empty = 0,
    ready = 1,
    terminated = 2,
};

pub const CommittedFrame = struct {
    generation: u64 = 0,
    node_count: u16 = 0,
    action_count: u16 = 0,
    frame_digest: [DIGEST_LEN]u8 = @splat(0),
};

pub const WorkerSlot = struct {
    state: WorkerState = .empty,
    origin_buf: [MAX_ORIGIN_LEN]u8 = @splat(0),
    origin_len: u8 = 0,
    session_id: u64 = 0,
    capability_epoch: u64 = 0,
    budget: WorkBudget = .{},
    committed: CommittedFrame = .{},
    commits_total: u64 = 0,
    rejects_total: u64 = 0,
    terminations_total: u64 = 0,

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
            std.debug.assert(self.committed.generation == 0);
            return;
        }
        std.debug.assert(self.origin_len > 0);
        std.debug.assert(self.session_id > 0);
        std.debug.assert(self.capability_epoch > 0);
        std.debug.assert(self.committed.generation == self.commits_total);
        std.debug.assert(self.committed.action_count <= self.committed.node_count);
    }
};

pub const WorkerSupervisor = struct {
    slots: [MAX_WORKERS]WorkerSlot = @splat(.{}),
    active_count: u8 = 0,
    global_epoch: u64 = 1,

    pub fn assertInvariants(self: *const WorkerSupervisor) void {
        std.debug.assert(self.global_epoch > 0);
        var live: u8 = 0;
        for (&self.slots, 0..) |*slot, i| {
            slot.assertInvariants();
            if (slot.state != .empty) {
                live += 1;
                for (self.slots[i + 1 ..]) |*other| {
                    if (other.state != .empty) {
                        std.debug.assert(!slot.matchesIdentity(other.originSlice(), other.session_id));
                    }
                }
            }
        }
        std.debug.assert(live == self.active_count);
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
                slot.state = .ready;
                slot.capability_epoch = self.global_epoch;
                slot.budget = budget;
                self.assertInvariants();
                return @intCast(idx);
            }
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

    pub fn bumpGlobalEpoch(self: *WorkerSupervisor) u64 {
        self.assertInvariants();
        self.global_epoch += 1;
        self.assertInvariants();
        return self.global_epoch;
    }

    pub fn terminate(self: *WorkerSupervisor, slot_id: u8) Error!void {
        self.assertInvariants();
        if (slot_id >= MAX_WORKERS or self.slots[slot_id].state == .empty) {
            return error.WorkerNotFound;
        }
        self.slots[slot_id].state = .terminated;
        self.slots[slot_id].terminations_total += 1;
        self.assertInvariants();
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

        if (slot.state != .ready or
            slot.capability_epoch < self.global_epoch or
            candidate.capability_epoch != self.global_epoch)
        {
            slot.rejects_total += 1;
            self.assertInvariants();
            return error.EpochStale;
        }

        if (fault != .none) {
            slot.state = .terminated;
            slot.terminations_total += 1;
            slot.rejects_total += 1;
            self.assertInvariants();
            return if (fault == .budget_overrun) error.BudgetExceeded else error.InvalidFrame;
        }

        if (candidate.usage.bytes > slot.budget.max_bytes or
            candidate.usage.nodes > slot.budget.max_nodes or
            candidate.usage.steps > slot.budget.max_steps or
            candidate.usage.wall_ms > slot.budget.max_wall_ms)
        {
            slot.state = .terminated;
            slot.terminations_total += 1;
            slot.rejects_total += 1;
            self.assertInvariants();
            return error.BudgetExceeded;
        }

        if (candidate.generation != slot.committed.generation + 1) {
            slot.rejects_total += 1;
            self.assertInvariants();
            return error.StaleGeneration;
        }

        const validated = validateNodes(candidate.nodes, slot.budget.max_nodes) catch |err| {
            slot.rejects_total += 1;
            self.assertInvariants();
            return err;
        };

        var digest: [DIGEST_LEN]u8 = undefined;
        computeFrameDigest(candidate, &digest);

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

fn validateOrigin(origin: []const u8) Error!void {
    if (origin.len == 0 or origin.len > MAX_ORIGIN_LEN) return error.InvalidOrigin;
    for (origin) |ch| {
        if (ch <= 0x20 or ch >= 0x7f or ch == '*' or ch == '/' or ch == '\\' or ch == '@') {
            return error.InvalidOrigin;
        }
    }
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
    recovered_generation: u64,
};

pub fn runSyntheticDemo() !DemoReport {
    var sup: WorkerSupervisor = .{};
    const slot_a = try sup.spawn("reading-room.local", 101, .{});
    const slot_b = try sup.spawn("garden-room.local", 202, .{});

    const valid_nodes = [_]FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .heading, .parent = 0 },
        .{ .kind = .button, .parent = 0, .action_handle = 1 },
    };

    const committed_a1 = try sup.commit(slot_a, .{
        .origin = "reading-room.local",
        .session_id = 101,
        .capability_epoch = 1,
        .generation = 1,
        .usage = .{ .bytes = 512, .nodes = 3, .steps = 64, .wall_ms = 12 },
        .nodes = &valid_nodes,
    }, .none);

    var cross_origin_blocked = false;
    if (sup.readCommitted(slot_a, "garden-room.local", 202)) |_| {} else |err| {
        cross_origin_blocked = err == error.OriginSessionMismatch;
    }

    _ = sup.commit(slot_a, .{
        .origin = "reading-room.local",
        .session_id = 101,
        .capability_epoch = 1,
        .generation = 2,
        .usage = .{ .bytes = 512, .nodes = 3, .steps = 64, .wall_ms = 12 },
        .nodes = &valid_nodes,
    }, .terminated_after_reply) catch {};
    const after_fault = try sup.readCommitted(slot_a, "reading-room.local", 101);
    const fault_preserved = after_fault.generation == committed_a1.generation and
        std.mem.eql(u8, &after_fault.frame_digest, &committed_a1.frame_digest);

    _ = try sup.spawn("reading-room.local", 101, .{ .max_bytes = 256, .max_nodes = 16, .max_steps = 128, .max_wall_ms = 500 });
    var budget_blocked = false;
    if (sup.commit(slot_a, .{
        .origin = "reading-room.local",
        .session_id = 101,
        .capability_epoch = 1,
        .generation = 2,
        .usage = .{ .bytes = 1024, .nodes = 3, .steps = 64, .wall_ms = 12 },
        .nodes = &valid_nodes,
    }, .none)) |_| {} else |err| {
        budget_blocked = err == error.BudgetExceeded;
    }

    const new_epoch = sup.bumpGlobalEpoch();
    var epoch_blocked = false;
    if (sup.commit(slot_b, .{
        .origin = "garden-room.local",
        .session_id = 202,
        .capability_epoch = 1,
        .generation = 1,
        .usage = .{ .bytes = 512, .nodes = 3, .steps = 64, .wall_ms = 12 },
        .nodes = &valid_nodes,
    }, .none)) |_| {} else |err| {
        epoch_blocked = err == error.EpochStale;
    }

    _ = try sup.spawn("reading-room.local", 101, .{});
    const recovered = try sup.commit(slot_a, .{
        .origin = "reading-room.local",
        .session_id = 101,
        .capability_epoch = new_epoch,
        .generation = 2,
        .usage = .{ .bytes = 512, .nodes = 3, .steps = 64, .wall_ms = 12 },
        .nodes = &valid_nodes,
    }, .none);

    return .{
        .slot_a_generation = committed_a1.generation,
        .slot_b_generation = (try sup.readCommitted(slot_b, "garden-room.local", 202)).generation,
        .cross_origin_blocked = cross_origin_blocked,
        .fault_preserved_generation = fault_preserved,
        .budget_overrun_blocked = budget_blocked,
        .epoch_bump_blocked_stale_worker = epoch_blocked,
        .recovered_generation = recovered.generation,
    };
}

test "synthetic worker supervisor enforces origin/session separation, budgets, epoch invalidation, and atomic rollback" {
    const report = try runSyntheticDemo();
    try std.testing.expectEqual(@as(u64, 1), report.slot_a_generation);
    try std.testing.expectEqual(@as(u64, 0), report.slot_b_generation);
    try std.testing.expect(report.cross_origin_blocked);
    try std.testing.expect(report.fault_preserved_generation);
    try std.testing.expect(report.budget_overrun_blocked);
    try std.testing.expect(report.epoch_bump_blocked_stale_worker);
    try std.testing.expectEqual(@as(u64, 2), report.recovered_generation);
}

test "duplicate action handles, invalid parent links, and stale generations fail closed without mutating committed frame" {
    var sup: WorkerSupervisor = .{};
    const slot = try sup.spawn("strict.local", 9, .{});
    const good_nodes = [_]FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .button, .parent = 0, .action_handle = 7 },
    };
    const c1 = try sup.commit(slot, .{
        .origin = "strict.local",
        .session_id = 9,
        .capability_epoch = 1,
        .generation = 1,
        .usage = .{ .bytes = 128, .nodes = 2, .steps = 10, .wall_ms = 5 },
        .nodes = &good_nodes,
    }, .none);

    const dup_handles = [_]FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .button, .parent = 0, .action_handle = 7 },
        .{ .kind = .button, .parent = 0, .action_handle = 7 },
    };
    try std.testing.expectError(error.DuplicateActionHandle, sup.commit(slot, .{
        .origin = "strict.local",
        .session_id = 9,
        .capability_epoch = 1,
        .generation = 2,
        .usage = .{ .bytes = 128, .nodes = 3, .steps = 10, .wall_ms = 5 },
        .nodes = &dup_handles,
    }, .none));

    const bad_parent = [_]FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .button, .parent = 1, .action_handle = 8 },
    };
    try std.testing.expectError(error.InvalidFrame, sup.commit(slot, .{
        .origin = "strict.local",
        .session_id = 9,
        .capability_epoch = 1,
        .generation = 2,
        .usage = .{ .bytes = 128, .nodes = 2, .steps = 10, .wall_ms = 5 },
        .nodes = &bad_parent,
    }, .none));

    try std.testing.expectError(error.StaleGeneration, sup.commit(slot, .{
        .origin = "strict.local",
        .session_id = 9,
        .capability_epoch = 1,
        .generation = 1,
        .usage = .{ .bytes = 128, .nodes = 2, .steps = 10, .wall_ms = 5 },
        .nodes = &good_nodes,
    }, .none));

    const after = try sup.readCommitted(slot, "strict.local", 9);
    try std.testing.expectEqual(c1.generation, after.generation);
    try std.testing.expectEqualSlices(u8, &c1.frame_digest, &after.frame_digest);
}

test "seeded DST adversarial driver preserves worker isolation and atomic commit invariants" {
    var prng = std.Random.DefaultPrng.init(0xb20c_0701_dead_beef);
    const rng = prng.random();

    var sup: WorkerSupervisor = .{};
    const origins = [_][]const u8{ "alpha.local", "beta.local", "gamma.local" };
    const good_nodes = [_]FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .button, .parent = 0, .action_handle = 1 },
    };

    var slots: [3]u8 = undefined;
    for (origins, 0..) |origin, i| {
        slots[i] = try sup.spawn(origin, @as(u64, i + 1), .{});
    }

    for (0..250) |_| {
        const idx = rng.uintLessThan(usize, 3);
        const slot_id = slots[idx];
        const origin = origins[idx];
        const session_id: u64 = idx + 1;
        const before = try sup.readCommitted(slot_id, origin, session_id);
        const op = rng.uintLessThan(u8, 6);

        switch (op) {
            0 => {
                _ = try sup.spawn(origin, session_id, .{});
                const c = try sup.commit(slot_id, .{
                    .origin = origin,
                    .session_id = session_id,
                    .capability_epoch = sup.global_epoch,
                    .generation = before.generation + 1,
                    .usage = .{ .bytes = 256, .nodes = 2, .steps = 32, .wall_ms = 8 },
                    .nodes = &good_nodes,
                }, .none);
                try std.testing.expectEqual(before.generation + 1, c.generation);
            },
            1 => {
                const other = origins[(idx + 1) % 3];
                try std.testing.expectError(error.OriginSessionMismatch, sup.commit(slot_id, .{
                    .origin = other,
                    .session_id = session_id,
                    .capability_epoch = sup.global_epoch,
                    .generation = before.generation + 1,
                    .usage = .{ .bytes = 256, .nodes = 2, .steps = 32, .wall_ms = 8 },
                    .nodes = &good_nodes,
                }, .none));
                const after = try sup.readCommitted(slot_id, origin, session_id);
                try std.testing.expectEqual(before.generation, after.generation);
            },
            2 => {
                _ = sup.commit(slot_id, .{
                    .origin = origin,
                    .session_id = session_id,
                    .capability_epoch = sup.global_epoch,
                    .generation = before.generation + 1,
                    .usage = .{ .bytes = 256, .nodes = 2, .steps = 32, .wall_ms = 8 },
                    .nodes = &good_nodes,
                }, .terminated_after_reply) catch {};
                const after = try sup.readCommitted(slot_id, origin, session_id);
                try std.testing.expectEqual(before.generation, after.generation);
            },
            3 => {
                _ = sup.commit(slot_id, .{
                    .origin = origin,
                    .session_id = session_id,
                    .capability_epoch = sup.global_epoch,
                    .generation = before.generation + 1,
                    .usage = .{ .bytes = MAX_BYTES + 1, .nodes = 2, .steps = 32, .wall_ms = 8 },
                    .nodes = &good_nodes,
                }, .none) catch {};
                const after = try sup.readCommitted(slot_id, origin, session_id);
                try std.testing.expectEqual(before.generation, after.generation);
            },
            4 => {
                _ = sup.bumpGlobalEpoch();
                try std.testing.expectError(error.EpochStale, sup.commit(slot_id, .{
                    .origin = origin,
                    .session_id = session_id,
                    .capability_epoch = sup.global_epoch - 1,
                    .generation = before.generation + 1,
                    .usage = .{ .bytes = 256, .nodes = 2, .steps = 32, .wall_ms = 8 },
                    .nodes = &good_nodes,
                }, .none));
            },
            else => {
                try sup.terminate(slot_id);
                const after = try sup.readCommitted(slot_id, origin, session_id);
                try std.testing.expectEqual(before.generation, after.generation);
            },
        }
        sup.assertInvariants();
    }
}
