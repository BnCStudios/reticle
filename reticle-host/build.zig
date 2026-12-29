const std = @import("std");

const package = @import("browser_build");

pub fn build(b: *std.Build) void {
    _ = package.library(b, .{
        .name = "host",
        .uses = &.{ "engine", "fetch", "net", "storage" },
        .freestanding = null,
        .tests = &.{ "src/root.zig", "src/tests.zig" },
    });
}
