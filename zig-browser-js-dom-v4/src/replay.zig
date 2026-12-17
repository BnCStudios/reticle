const std = @import("std");
const page = @import("page");
const sinebar = @import("sinebar");

const parity_html = @embedFile("parity_fixture");
const confirm_html = @embedFile("confirm_fixture");

const Observation = struct {
    step: u16,
    generation: u32,
    digest: [32]u8,
};

const Step = sinebar.trace.TraceStep(Observation);

const ActionKind = enum {
    snapshot,
    agent_approve,
    pointer_approve,
    keyboard_approve,
    agent_cancel,
    pointer_cancel,
    keyboard_cancel,
};

fn digestSnapshot(browser: *const page.Page, a: std.mem.Allocator, step_index: u16) !Step {
    var out: std.Io.Writer.Allocating = .init(a);
    defer out.deinit();
    try browser.snapshot(&out.writer);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(out.written(), &digest, .{});
    return Step.init(.{
        .step = step_index,
        .generation = browser.generation,
        .digest = digest,
    });
}

fn runScenario(a: std.mem.Allocator, html: []const u8, actions: []const ActionKind, out_steps: []Step) !void {
    if (actions.len != out_steps.len) return error.WrongTraceStepCount;
    var browser = try page.Page.init(a, html);
    defer browser.deinit();
    for (actions, 0..) |action, i| {
        switch (action) {
            .snapshot => {},
            .agent_approve => try browser.activate(browser.generation, "approve"),
            .pointer_approve => {
                const rect = browser.actionRect("approve") orelse return error.ExpectedActionRect;
                try browser.activatePointer(browser.generation, rect.x + 1, rect.y + 1);
            },
            .keyboard_approve => try browser.activateKeyboard(browser.generation, "approve"),
            .agent_cancel => try browser.activate(browser.generation, "cancel"),
            .pointer_cancel => {
                const rect = browser.actionRect("cancel") orelse return error.ExpectedActionRect;
                try browser.activatePointer(browser.generation, rect.x + 1, rect.y + 1);
            },
            .keyboard_cancel => try browser.activateKeyboard(browser.generation, "cancel"),
        }
        out_steps[i] = try digestSnapshot(&browser, a, @intCast(i));
    }
}

fn verifyTrace(a: std.mem.Allocator, encoded: []const u8, actual: []const Step) !void {
    const header = try sinebar.trace.decodeHeader(Observation, encoded);
    if (header.step_count != actual.len) return error.WrongTraceStepCount;
    const expected = try sinebar.trace.decodeTraceWithBudget(
        Observation,
        a,
        encoded,
        actual.len * @sizeOf(Step),
        null,
    );
    defer a.free(expected);
    const empty_fault = sinebar.StepFaultPlan.none.toBytes();
    for (expected, actual, 0..) |recorded, seen, i| {
        const recorded_fault = recorded.fault_plan.toBytes();
        if (!std.mem.eql(u8, &recorded_fault, &empty_fault)) return error.UnexpectedFaultPlan;
        if (recorded.action.step != i) return error.TraceStepOutOfOrder;
        if (recorded.action.generation != seen.action.generation) return error.GenerationMismatch;
        if (!std.mem.eql(u8, &recorded.action.digest, &seen.action.digest)) return error.ObservationMismatch;
    }
}

test "sinebar cold replay verifies agent, pointer, and keyboard parity identically" {
    const a = std.testing.allocator;
    const agent_plan = [_]ActionKind{ .snapshot, .agent_approve, .agent_cancel };
    const pointer_plan = [_]ActionKind{ .snapshot, .pointer_approve, .pointer_cancel };
    const keyboard_plan = [_]ActionKind{ .snapshot, .keyboard_approve, .keyboard_cancel };

    var agent_steps: [agent_plan.len]Step = undefined;
    try runScenario(a, parity_html, &agent_plan, &agent_steps);
    const encoded = try sinebar.trace.encodeTrace(Observation, a, &agent_steps);
    defer a.free(encoded);

    var pointer_steps: [pointer_plan.len]Step = undefined;
    try runScenario(a, parity_html, &pointer_plan, &pointer_steps);
    try verifyTrace(a, encoded, &pointer_steps);

    var keyboard_steps: [keyboard_plan.len]Step = undefined;
    try runScenario(a, parity_html, &keyboard_plan, &keyboard_steps);
    try verifyTrace(a, encoded, &keyboard_steps);
}

test "sinebar negative controls fail on tampered digest, truncated trace, and unexpected fault plan" {
    const a = std.testing.allocator;
    const plan = [_]ActionKind{ .snapshot, .agent_approve, .agent_cancel };
    var steps: [plan.len]Step = undefined;
    try runScenario(a, parity_html, &plan, &steps);

    var tampered = steps;
    tampered[1].action.digest[0] ^= 0xff;
    const tampered_bytes = try sinebar.trace.encodeTrace(Observation, a, &tampered);
    defer a.free(tampered_bytes);
    try std.testing.expectError(error.ObservationMismatch, verifyTrace(a, tampered_bytes, &steps));

    const prefix_bytes = try sinebar.trace.encodeTrace(Observation, a, steps[0..2]);
    defer a.free(prefix_bytes);
    try std.testing.expectError(error.WrongTraceStepCount, verifyTrace(a, prefix_bytes, &steps));

    var faulty = steps;
    faulty[0].fault_plan = .{ .mono_delta_ns = 1 };
    const faulty_bytes = try sinebar.trace.encodeTrace(Observation, a, &faulty);
    defer a.free(faulty_bytes);
    try std.testing.expectError(error.UnexpectedFaultPlan, verifyTrace(a, faulty_bytes, &steps));
}

test "sinebar replay verifies confirm fixture across agent and pointer modalities" {
    const a = std.testing.allocator;
    var agent_page = try page.Page.init(a, confirm_html);
    defer agent_page.deinit();
    var pointer_page = try page.Page.init(a, confirm_html);
    defer pointer_page.deinit();

    var recorded: [3]Step = undefined;
    recorded[0] = try digestSnapshot(&agent_page, a, 0);
    try agent_page.activate(1, "confirm");
    recorded[1] = try digestSnapshot(&agent_page, a, 1);
    try agent_page.activate(2, "finish");
    recorded[2] = try digestSnapshot(&agent_page, a, 2);

    const encoded = try sinebar.trace.encodeTrace(Observation, a, &recorded);
    defer a.free(encoded);

    var replayed: [3]Step = undefined;
    replayed[0] = try digestSnapshot(&pointer_page, a, 0);
    const confirm_rect = pointer_page.actionRect("confirm") orelse return error.ExpectedActionRect;
    try pointer_page.activatePointer(1, confirm_rect.x + 2, confirm_rect.y + 2);
    replayed[1] = try digestSnapshot(&pointer_page, a, 1);
    const finish_rect = pointer_page.actionRect("finish") orelse return error.ExpectedActionRect;
    try pointer_page.activatePointer(2, finish_rect.x + 2, finish_rect.y + 2);
    replayed[2] = try digestSnapshot(&pointer_page, a, 2);

    try verifyTrace(a, encoded, &replayed);
}
