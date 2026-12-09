const std = @import("std");

pub const Result = enum(u32) {
    applied = 0,
    stale = 1,
    wrong_target = 2,
    unavailable = 3,
};

pub const Phase = enum(u32) { ready = 0, confirmed = 1 };

pub const Observation = struct {
    generation: u32,
    target: u32,
    phase: Phase,
};

pub const Form = struct {
    revision: u32 = 1,
    incarnation: u32 = 1,
    state: Phase = .ready,

    pub fn observe(self: Form) Observation {
        self.assertInvariants();
        return .{
            .generation = self.revision,
            .target = if (self.state == .ready) self.incarnation else 0,
            .phase = self.state,
        };
    }

    pub fn activate(self: *Form, observed_revision: u32, requested_target: u32) Result {
        self.assertInvariants();
        if (observed_revision != self.revision) return .stale;
        if (self.state != .ready or self.revision == std.math.maxInt(u32)) return .unavailable;
        if (requested_target != self.incarnation) return .wrong_target;
        self.revision += 1;
        self.state = .confirmed;
        self.assertInvariants();
        return .applied;
    }

    pub fn replace(self: *Form) Result {
        self.assertInvariants();
        if (self.state != .ready or self.revision == std.math.maxInt(u32)) return .unavailable;
        self.revision += 1;
        self.incarnation += 1;
        self.assertInvariants();
        return .applied;
    }

    pub fn assertInvariants(self: Form) void {
        std.debug.assert(self.incarnation > 0);
        switch (self.state) {
            .ready => std.debug.assert(self.incarnation == self.revision),
            .confirmed => std.debug.assert(self.incarnation < self.revision),
        }
    }
};

var form: Form = .{};

export fn generation() u32 {
    return form.observe().generation;
}

export fn target() u32 {
    return form.observe().target;
}

export fn phase() u32 {
    return @backingInt(form.observe().phase);
}

export fn replace_target() u32 {
    return @backingInt(form.replace());
}

export fn activate(observed_revision: u32, requested_target: u32) u32 {
    return @backingInt(form.activate(observed_revision, requested_target));
}

test "replacement keeps the label but invalidates the old identity" {
    var modeled: Form = .{};
    const first = modeled.observe();
    try std.testing.expectEqual(Result.applied, modeled.replace());
    const next = modeled.observe();
    try std.testing.expect(first.target != next.target);
    try std.testing.expectEqual(Result.stale, modeled.activate(first.generation, first.target));
    try std.testing.expectEqual(Result.wrong_target, modeled.activate(next.generation, first.target));
    try std.testing.expectEqual(next, modeled.observe());
    try std.testing.expectEqual(Result.applied, modeled.activate(next.generation, next.target));
    const done = modeled.observe();
    try std.testing.expectEqual(Phase.confirmed, done.phase);
    try std.testing.expectEqual(@as(u32, 0), done.target);
    try std.testing.expectEqual(Result.stale, modeled.activate(next.generation, next.target));
    try std.testing.expectEqual(Result.unavailable, modeled.activate(done.generation, done.target));
    try std.testing.expectEqual(Result.unavailable, modeled.replace());
    try std.testing.expectEqual(done, modeled.observe());
}

test "generation exhaustion is fail closed without wraparound" {
    const last = std.math.maxInt(u32);
    var modeled: Form = .{ .incarnation = last, .revision = last };
    const before = modeled.observe();
    try std.testing.expectEqual(Result.unavailable, modeled.replace());
    try std.testing.expectEqual(Result.unavailable, modeled.activate(before.generation, before.target));
    try std.testing.expectEqual(before, modeled.observe());
}

test "seeded command stream cold replays with atomic rejection" {
    const command_count = 4096;
    var prng = std.Random.DefaultPrng.init(0x5a1e);
    for (0..command_count) |_| {
        var live: Form = .{};
        var replay: Form = .{};
        const iterations = prng.random().intRangeAtMost(u8, 1, 32);
        var old = live.observe();
        for (0..iterations) |_| {
            const before = live.observe();
            const status = switch (prng.random().uintLessThan(u8, 4)) {
                0 => blk: {
                    old = before;
                    const result = live.replace();
                    try std.testing.expectEqual(result, replay.replace());
                    break :blk result;
                },
                1, 2 => blk: {
                    const result = live.activate(old.generation, old.target);
                    try std.testing.expectEqual(result, replay.activate(old.generation, old.target));
                    break :blk result;
                },
                else => blk: {
                    const result = live.activate(before.generation, before.target);
                    try std.testing.expectEqual(result, replay.activate(before.generation, before.target));
                    break :blk result;
                },
            };
            if (status != .applied) try std.testing.expectEqual(before, live.observe());
            try std.testing.expectEqual(live.observe(), replay.observe());
        }
    }
}
