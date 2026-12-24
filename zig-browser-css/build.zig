const std = @import("std");

pub fn build(b: *std.Build) void {
    _ = @import("browser_build").library(b, .{ .name = "css", .tests = &.{ "src/tests.zig", "src/advanced_tests.zig", "src/layer_nesting_tests.zig", "src/modern_css_tests.zig" } });
}
