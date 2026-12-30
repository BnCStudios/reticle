//! Runs a segment of a loop: with the kernel of the embedder if it has one, else with the compiled one.

const contract = @import("contract.zig");
const kernel = @import("kernel.zig");
const Plan = @import("plan.zig").Plan;

/// Test-only selection of what runs loops, and how often it was this.
pub const Testing = if (@import("builtin").is_test) struct {
    pub threadlocal var off = false;
    pub threadlocal var segments: usize = 0;
} else struct {};

/// The accumulator `x` after `trips` rounds of `plan`, of which the first has the counter `index`. There
/// is at least one, and `plan.admits(x)` is true.
pub fn run(code: ?contract.CodeMemory, plan: *const Plan, x: f64, index: u32, trips: u32) f64 {
    if (@import("builtin").is_test) Testing.segments += 1;
    var state = plan.load(x, index, trips);
    const leaf = (if (code) |memory| memory.leaf(memory.ctx, plan.op) else null) orelse kernel.of(plan.op);
    leaf(&state);
    return plan.result(&state);
}
