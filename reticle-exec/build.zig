const std = @import("std");

pub fn build(b: *std.Build) void {
    _ = @import("browser_build").library(b, .{
        .name = "exec",
        .tests = &.{ "src/root.zig", "src/tests_policy.zig" },
        .freestanding = null,
    });
}
