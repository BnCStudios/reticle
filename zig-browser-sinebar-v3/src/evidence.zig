const std = @import("std");
const sinebar = @import("sinebar");
const scenario = @embedFile("scenario.txt");
const step_count = std.mem.countScalar(u8, scenario, '\n');
const max_output_bytes = 32 * 1024;
const max_trace_bytes = 16 * 1024;

// This consumer-defined schema puts exact browser observation digests into
// actual Sinebar TraceSteps. The digest is of command + response, not state
// inferred from an independent copy of the browser model.
const Observation = struct {
    step: u16,
    digest: [32]u8,
};
const Step = sinebar.trace.TraceStep(Observation);

fn observations(a: std.mem.Allocator, bytes: []const u8) ![step_count]Step {
    var result: [step_count]Step = undefined;
    if (bytes.len == 0 or bytes[bytes.len - 1] != '\n') return error.IncompleteOutputLine;
    var output_lines = std.mem.splitScalar(u8, bytes[0 .. bytes.len - 1], '\n');
    var commands = std.mem.splitScalar(u8, scenario, '\n');
    for (&result, 0..) |*entry, i| {
        const response = output_lines.next() orelse return error.IncompleteOutputSteps;
        if (!std.unicode.utf8ValidateSlice(response)) return error.InvalidOutputLine;
        const parsed = std.json.parseFromSlice(std.json.Value, a, response, .{}) catch return error.InvalidOutputLine;
        defer parsed.deinit();
        if (parsed.value != .object) return error.InvalidOutputLine;
        var sha = std.crypto.hash.sha2.Sha256.init(.{});
        sha.update(commands.next().?);
        sha.update(&.{0});
        sha.update(response);
        entry.* = Step.init(.{ .step = @intCast(i), .digest = sha.finalResult() });
    }
    if (output_lines.next() != null) return error.ExtraOutputSteps;
    return result;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const record = args.len == 2 and std.mem.eql(u8, args[1], "record");
    const replay = args.len == 3 and std.mem.eql(u8, args[1], "replay");
    if (!record and !replay) return error.ExpectedRecordOrReplayTrace;
    const a = init.gpa;
    var stdin_buffer: [4096]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(init.io, &stdin_buffer);
    const bytes = try stdin.interface.allocRemaining(a, .limited(max_output_bytes));
    defer a.free(bytes);
    const seen = try observations(a, bytes);
    var stdout_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    if (record) {
        const encoded = try sinebar.trace.encodeTrace(Observation, a, &seen);
        defer a.free(encoded);
        try stdout.interface.writeAll(encoded);
    } else {
        const encoded = try std.Io.Dir.cwd().readFileAlloc(init.io, args[2], a, .limited(max_trace_bytes));
        defer a.free(encoded);
        // A valid prefix is still insufficient evidence. Require the exact
        // scenario length before applying budgeted Sinebar record decoding.
        const header = try sinebar.trace.decodeHeader(Observation, encoded);
        if (header.step_count != step_count) return error.WrongTraceStepCount;
        const expected = try sinebar.trace.decodeTraceWithBudget(
            Observation,
            a,
            encoded,
            step_count * @sizeOf(Step),
            null,
        );
        defer a.free(expected);
        const empty_fault = sinebar.StepFaultPlan.none.toBytes();
        for (expected, &seen, 0..) |recorded, actual, i| {
            const recorded_fault = recorded.fault_plan.toBytes();
            if (!std.mem.eql(u8, &recorded_fault, &empty_fault)) return error.UnexpectedFaultPlan;
            if (recorded.action.step != i) return error.TraceStepOutOfOrder;
            if (!std.mem.eql(u8, &recorded.action.digest, &actual.action.digest)) {
                var stderr_buffer: [128]u8 = undefined;
                var stderr = std.Io.File.stderr().writer(init.io, &stderr_buffer);
                try stderr.interface.print("changed browser output at step {d}\n", .{i + 1});
                try stderr.interface.flush();
                return error.ObservationMismatch;
            }
        }
        try stdout.interface.print("{{\"status\":\"pass\",\"validated_steps\":{d},\"total_steps\":{d}}}\n", .{ seen.len, expected.len });
    }
    try stdout.interface.flush();
}

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buffer: [256]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buffer);
        stderr.interface.print("zig-browser-evidence: {s}\n", .{@errorName(err)}) catch {};
        stderr.interface.flush() catch {};
        return 1;
    };
    return 0;
}
