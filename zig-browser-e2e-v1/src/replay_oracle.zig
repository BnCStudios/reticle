const std = @import("std");
const assert = std.debug.assert;
const sinebar = @import("sinebar");
const display_paint = @import("display_paint");

pub const max_trace_steps: usize = 16;
pub const max_sbtr_bytes: usize = 4096;
pub const decode_budget_bytes: usize = 4096;

pub const Action = enum(u8) {
    fetch_ok = 1,
    fetch_redirect = 2,
    fetch_bound_reject = 3,
    paint_frame = 4,
    verify_svg = 5,
};

pub const Step = sinebar.trace.TraceStep(Action);

pub const OracleSummary = struct {
    step_count: u32 = 0,
    redirects: u32 = 0,
    fault_steps: u32 = 0,
    mono_ns: u64 = 0,
    frame_digest: u64 = 0,
    svg_digest: u64 = 0,

    pub fn eql(a: OracleSummary, b: OracleSummary) bool {
        return a.step_count == b.step_count and
            a.redirects == b.redirects and
            a.fault_steps == b.fault_steps and
            a.mono_ns == b.mono_ns and
            a.frame_digest == b.frame_digest and
            a.svg_digest == b.svg_digest;
    }

    pub fn assertInvariants(self: *const OracleSummary) void {
        assert(self.step_count > 0 and self.step_count <= max_trace_steps);
        assert(self.frame_digest != 0);
        assert(self.svg_digest != 0);
    }
};

pub fn buildSessionTrace(
    redirects_followed: u8,
    steps_out: *[max_trace_steps]Step,
) usize {
    assert(redirects_followed <= 8);
    var n: usize = 0;
    var r: u8 = 0;
    while (r < redirects_followed) : (r += 1) {
        steps_out[n] = Step.withFault(.fetch_redirect, sinebar.StepFaultPlan.withClock(250_000, 250_000));
        n += 1;
    }
    steps_out[n] = Step.withFault(.fetch_ok, sinebar.StepFaultPlan.withClock(500_000, 500_000));
    n += 1;
    steps_out[n] = Step.withFault(.paint_frame, sinebar.StepFaultPlan.withClock(100_000, 100_000));
    n += 1;
    steps_out[n] = Step.withFault(.verify_svg, sinebar.StepFaultPlan.withClock(100_000, 100_000));
    n += 1;
    return n;
}

pub fn encodeTrace(steps: []const Step, out_buf: []u8) ![]const u8 {
    return sinebar.trace.encodeTraceInto(Action, steps, out_buf);
}

fn replayStepsOnce(
    steps: []const Step,
    status_code: u16,
    html: []const u8,
    svg_scratch: []u8,
) !OracleSummary {
    var summary: OracleSummary = .{};
    var frame: display_paint.PaintedFrame = .{};
    var has_frame = false;

    for (steps) |step| {
        summary.step_count += 1;
        summary.mono_ns += step.monoDeltaNs();
        if (step.fault_plan.stream_fault_kind != @backingInt(sinebar.StreamFaultKind.none)) {
            summary.fault_steps += 1;
        }
        switch (step.action) {
            .fetch_redirect => {
                summary.redirects += 1;
            },
            .fetch_ok => {},
            .fetch_bound_reject => {},
            .paint_frame => {
                frame = display_paint.paintDocument(status_code, html);
                summary.frame_digest = frame.frame_digest;
                has_frame = true;
            },
            .verify_svg => {
                assert(has_frame);
                const svg = try display_paint.exportSvg(&frame, svg_scratch);
                summary.svg_digest = display_paint.digestSvg(svg);
            },
        }
    }

    summary.assertInvariants();
    return summary;
}

pub fn verifyColdReplay(
    sbtr_bytes: []const u8,
    status_code: u16,
    html: []const u8,
) !OracleSummary {
    const hdr = try sinebar.trace.decodeHeader(Action, sbtr_bytes);
    assert(hdr.step_count > 0 and hdr.step_count <= max_trace_steps);

    var decode_buf_a: [decode_budget_bytes]u8 = undefined;
    var fba_a = std.heap.FixedBufferAllocator.init(&decode_buf_a);
    const steps_a = try sinebar.trace.decodeTraceWithBudget(
        Action,
        fba_a.allocator(),
        sbtr_bytes,
        decode_budget_bytes,
        null,
    );

    var decode_buf_b: [decode_budget_bytes]u8 = undefined;
    var fba_b = std.heap.FixedBufferAllocator.init(&decode_buf_b);
    const steps_b = try sinebar.trace.decodeTraceWithBudget(
        Action,
        fba_b.allocator(),
        sbtr_bytes,
        decode_budget_bytes,
        null,
    );

    var svg_scratch_a: [display_paint.max_svg_bytes]u8 = undefined;
    var svg_scratch_b: [display_paint.max_svg_bytes]u8 = undefined;

    const run_a = try replayStepsOnce(steps_a, status_code, html, &svg_scratch_a);
    const run_b = try replayStepsOnce(steps_b, status_code, html, &svg_scratch_b);
    if (!run_a.eql(run_b)) return error.DifferentialReplayMismatch;
    return run_a;
}

test "sinebar sbtr cold replay differential oracle and fault plan roundtrip" {
    const sample = "<html><head><title>Oracle</title></head><body><p>Cold Replay Check</p></body></html>";
    var steps: [max_trace_steps]Step = undefined;
    const count = buildSessionTrace(2, &steps);
    steps[0] = Step.withFault(
        .fetch_redirect,
        sinebar.StepFaultPlan.withStreamFault(.peer_eof, 0, 0).andClock(250_000, 250_000),
    );

    var sbtr_buf: [max_sbtr_bytes]u8 = undefined;
    const encoded = try encodeTrace(steps[0..count], &sbtr_buf);
    const summary = try verifyColdReplay(encoded, 200, sample);
    try std.testing.expectEqual(@as(u32, 5), summary.step_count);
    try std.testing.expectEqual(@as(u32, 2), summary.redirects);
    try std.testing.expectEqual(@as(u32, 1), summary.fault_steps);
    try std.testing.expectEqual(@as(u64, 1_200_000), summary.mono_ns);
}
