const std = @import("std");

pub const Input = enum { keyboard, pointer, agent };
pub const Activation = struct { revision: u32, target: u32, input: Input };
pub const Phase = enum { listener, dispatch_return, microtask, promise_reaction, next_task, task_microtask };
pub const Effect = enum { begin, none, prepare, stage, finalize, commit };
pub const Step = struct { phase: Phase, effect: Effect };
pub const Status = enum { complete, work_limit };
pub const Reply = struct { revision: u32, target: u32, input: Input, status: Status, steps: []const Step };

pub const audit_steps = [_]Step{
    .{ .phase = .listener, .effect = .begin },
    .{ .phase = .dispatch_return, .effect = .none },
    .{ .phase = .microtask, .effect = .prepare },
    .{ .phase = .promise_reaction, .effect = .stage },
    .{ .phase = .next_task, .effect = .finalize },
    .{ .phase = .task_microtask, .effect = .commit },
};
pub const max_reply = 1024;

pub const Frame = struct {
    revision: u32 = 1,
    target: u32 = 7,
    selected: ?Input = null,

    pub fn validate(self: Frame, request: Activation) !void {
        if (request.revision != self.revision) return error.StaleRevision;
        if (request.target != self.target) return error.InvalidTarget;
        if (self.revision == std.math.maxInt(u32)) return error.RevisionExhausted;
        if (self.selected != null) return error.AlreadySelected;
    }

    pub fn label(self: Frame) []const u8 {
        return if (self.selected) |value| switch (value) {
            .keyboard => "Selected by keyboard",
            .pointer => "Selected by pointer",
            .agent => "Selected by agent",
        } else "Ready";
    }

    pub fn commit(self: *Frame, expected: Activation, reply: Reply, budget: u8) !void {
        try self.validate(expected);
        if (reply.revision != expected.revision or reply.target != expected.target or reply.input != expected.input)
            return error.MismatchedReply;
        if (budget > audit_steps.len or reply.steps.len > budget) return error.BadEventOrder;
        if (reply.status == .work_limit) {
            if (reply.steps.len != budget or budget >= audit_steps.len) return error.BadEventOrder;
            for (reply.steps, audit_steps[0..budget]) |actual, oracle| {
                if (!std.meta.eql(actual, oracle)) return error.BadEventOrder;
            }
            return error.WorkLimit;
        }
        if (reply.steps.len != audit_steps.len) return error.BadEventOrder;
        // Fold only the finite recognized operations. A premature or extra
        // operation cannot be visible to either view.
        var selected: ?Input = null;
        for (reply.steps, audit_steps) |actual, oracle| {
            if (!std.meta.eql(actual, oracle)) return error.BadEventOrder;
            if (actual.effect == .commit) selected = reply.input;
        }
        self.* = .{ .revision = self.revision + 1, .target = self.target, .selected = selected.? };
    }

    pub fn svg(self: Frame, buf: []u8) ![]const u8 {
        // label() returns only one of four hardcoded safe literals.
        return std.fmt.bufPrint(buf, "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"256\" height=\"72\" data-revision=\"{d}\"><g id=\"n{d}\"><rect x=\"8\" y=\"8\" width=\"240\" height=\"56\" fill=\"#122333\"/><text x=\"20\" y=\"45\" fill=\"#ffffff\">{s}</text></g></svg>", .{ self.revision, self.target, self.label() });
    }
};

pub fn parseReply(allocator: std.mem.Allocator, bytes: []const u8) !std.json.Parsed(Reply) {
    if (bytes.len > max_reply) return error.ReplyLimit;
    return std.json.parseFromSlice(Reply, allocator, bytes, .{ .max_value_len = 64 });
}

test "typed activation commits once and stale tokens cannot replay" {
    var f: Frame = .{};
    const req: Activation = .{ .revision = 1, .target = 7, .input = .agent };
    const reply: Reply = .{ .revision = 1, .target = 7, .input = .agent, .status = .complete, .steps = &audit_steps };
    try f.commit(req, reply, audit_steps.len);
    try std.testing.expectEqual(@as(u32, 2), f.revision);
    try std.testing.expectEqualStrings("Selected by agent", f.label());
    try std.testing.expectError(error.StaleRevision, f.commit(req, reply, audit_steps.len));
    try std.testing.expectError(error.AlreadySelected, f.validate(.{ .revision = 2, .target = 7, .input = .agent }));
    try std.testing.expectEqual(@as(u32, 2), f.revision);
}

test "incomplete, misordered or mismatched replies leave committed frame unchanged" {
    var f: Frame = .{};
    const req: Activation = .{ .revision = 1, .target = 7, .input = .pointer };
    var reply: Reply = .{ .revision = 1, .target = 7, .input = .keyboard, .status = .complete, .steps = &audit_steps };
    try std.testing.expectError(error.MismatchedReply, f.commit(req, reply, audit_steps.len));
    reply.input = .pointer;
    reply.steps = audit_steps[0..5];
    try std.testing.expectError(error.BadEventOrder, f.commit(req, reply, audit_steps.len));
    var shuffled = audit_steps;
    std.mem.swap(Step, &shuffled[2], &shuffled[3]);
    reply.steps = &shuffled;
    try std.testing.expectError(error.BadEventOrder, f.commit(req, reply, audit_steps.len));
    try std.testing.expectEqualDeep(Frame{}, f);
}

test "typed bounded JSON rejects invalid fields, unknown effects and duplicate properties" {
    const a = std.testing.allocator;
    try std.testing.expectError(error.ReplyLimit, parseReply(a, &@as([max_reply + 1]u8, @splat('x'))));
    try std.testing.expectError(error.UnknownField, parseReply(a, "{\"extra\":1,\"revision\":1,\"target\":7,\"input\":\"agent\",\"status\":\"complete\",\"steps\":[]}"));
    try std.testing.expectError(error.InvalidEnumTag, parseReply(a, "{\"revision\":1,\"target\":7,\"input\":\"agent\",\"status\":\"complete\",\"steps\":[{\"phase\":\"listener\",\"effect\":\"other\"}]}"));
    try std.testing.expectError(error.DuplicateField, parseReply(a, "{\"revision\":1,\"revision\":2,\"target\":7,\"input\":\"agent\",\"status\":\"complete\",\"steps\":[]}"));
}

test "typed work limit without commit permits a fresh attempt" {
    var f: Frame = .{};
    const req: Activation = .{ .revision = 1, .target = 7, .input = .agent };
    var limited: Reply = .{ .revision = 1, .target = 7, .input = .agent, .status = .work_limit, .steps = audit_steps[0..5] };
    try std.testing.expectError(error.WorkLimit, f.commit(req, limited, 5));
    try std.testing.expectEqualDeep(Frame{}, f);
    try std.testing.expectError(error.BadEventOrder, f.commit(req, limited, 4));
    limited.status = .complete;
    limited.steps = &audit_steps;
    try f.commit(req, limited, audit_steps.len);
    try std.testing.expectEqual(@as(u32, 2), f.revision);
}
