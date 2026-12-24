const std = @import("std");

pub fn build(b: *std.Build) void {
    _ = @import("browser_build").library(b, .{
        .name = "dom_runtime",
        .uses = &.{ "html", "css", "net" },
        .tests = &.{ "src/tests.zig", "src/shadow_hydration_tests.zig" },
    });
}
