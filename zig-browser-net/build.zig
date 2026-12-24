const std = @import("std");

pub fn build(b: *std.Build) void {
    const lib = @import("browser_build").library(b, .{
        .name = "net",
        .tests = &.{
            "src/policy.zig",
            "src/decode.zig",
            "src/cookies.zig",
            "src/url.zig",
            "src/cache.zig",
            "src/client.zig",
            "src/forms.zig",
            "src/http_wire.zig",
            "src/cors.zig",
            "src/streaming.zig",
            "src/hostile_peer_tests.zig",
            "src/root.zig",
        },
    });

    const program = b.addExecutable(.{ .name = "zig-browser-net", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = lib.target,
        .optimize = lib.optimize,
        .imports = lib.imports,
    }) });
    b.installArtifact(program);
    const run = b.addRunArtifact(program);
    run.addPassthruArgs();
    b.step("run", "Fetch the address given after --").dependOn(&run.step);
}
