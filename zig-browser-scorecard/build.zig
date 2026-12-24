const std = @import("std");

pub fn build(b: *std.Build) void {
    const lib = @import("browser_build").library(b, .{
        .name = "scoreboard",
        // Only for the list of pages and slices that a whole report has.
        .uses = &.{"paired"},
        .tests = &.{"src/root.zig"},
    });

    const program = b.addExecutable(.{ .name = "zig-browser-scoreboard", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = lib.target,
        .optimize = lib.optimize,
        .imports = lib.imports,
    }) });
    b.installArtifact(program);
    // Its own code is not in the tests.
    lib.test_step.dependOn(&program.step);
    const run = b.addRunArtifact(program);
    run.addPassthruArgs();
    b.step("run", "Build a scorecard from the files given after --").dependOn(&run.step);
}
