const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.createModule(.{
        .root_source_file = b.path("harness.zig"),
        .target = target,
        .optimize = optimize,
    });
    module.addImport("vm", b.createModule(.{
        .root_source_file = b.path("../../zig-browser-js-core-v4/src/vm.zig"),
        .target = target,
        .optimize = optimize,
    }));
    b.installArtifact(b.addExecutable(.{ .name = "zig-test262-subset", .root_module = module }));

    const ledger_mod = b.createModule(.{
        .root_source_file = b.path("compat_ledger_check.zig"),
        .target = target,
        .optimize = optimize,
    });
    const ledger_tests = b.addTest(.{ .root_module = ledger_mod });
    const run_ledger_tests = b.addRunArtifact(ledger_tests);
    const ledger_step = b.step("test-compat-ledger", "Verify pinned WPT HTML/CSS/DOM compatibility ledger invariants");
    ledger_step.dependOn(&run_ledger_tests.step);
    ledger_step.dependOn(&b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("compat_ledger_check.zig") },
        .check = true,
    }).step);
}
