const display_paint = @import("display_paint");
const replay_oracle = @import("replay_oracle");

pub export fn e2e_freestanding_verify(seed: u64) u64 {
    const sample = "<html><head><title>Freestanding</title></head><body><p>Burin Sinebar Proof</p></body></html>";
    var steps: [replay_oracle.max_trace_steps]replay_oracle.Step = undefined;
    const count = replay_oracle.buildSessionTrace(1, &steps);

    var sbtr_buf: [replay_oracle.max_sbtr_bytes]u8 = undefined;
    const encoded = replay_oracle.encodeTrace(steps[0..count], &sbtr_buf) catch return 0;
    const summary = replay_oracle.verifyColdReplay(encoded, 200, sample) catch return 0;
    return summary.frame_digest ^ summary.svg_digest ^ seed;
}
