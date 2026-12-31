//! A program of its own, because a process cannot take this policy back.
const std = @import("std");
const builtin = @import("builtin");
const exec = @import("exec");

test "the system refuses new code after the opt-out and keeps what runs" {
    if (!exec.supported) return error.SkipZigTest;
    var before = try exec.Cache.init(.{ .allow_jit = true });
    defer before.deinit();
    if (!exec.prohibitDynamicCode()) {
        // macOS has no such policy, and Linux has it since 6.3.
        try std.testing.expect(builtin.os.tag != .windows);
        return error.SkipZigTest;
    }
    // More refusals than pages in the budget, so a reservation that one of them kept would show.
    for (0..exec.default_limit / std.heap.pageSize() + 1) |_|
        try std.testing.expectError(error.ProtectFailed, exec.Cache.init(.{ .allow_jit = true }));
    var state: exec.KernelState = .{ .trips = 3, .value = 2, .factor = 3 };
    before.leaf(.mul_f64)(&state);
    try std.testing.expectEqual(54, state.value);
}
