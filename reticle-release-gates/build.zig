//! Only what needs jig. The root build.zig runs the other checks, which need no
//! package.
const std = @import("std");

pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const jig = b.dependency("jig", .{ .target = b.graph.host, .optimize = optimize, .codemode = false });
    const program = b.createModule(.{
        .root_source_file = b.path("audit_sources.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .imports = &.{.{ .name = "jig", .module = jig.module("jig") }},
    });

    // The jig library takes LLVM most of a minute, and Zig's own backend a second.
    const host = b.graph.host.result;
    const use_llvm: ?bool = if (host.os.tag == .linux and host.cpu.arch == .x86_64) false else null;

    const check = b.addRunArtifact(b.addExecutable(.{ .name = "browser-audit-sources", .root_module = program, .use_llvm = use_llvm }));
    check.addArg("..");
    // Where the pinned packages are, in case that is below the repository.
    check.addDirectoryArg(jig.path(".."));
    check.setCwd(b.path("."));
    // It reads the whole repository, which the build graph does not track.
    check.has_side_effects = true;
    b.step("audit", "Hold every source file to placement.zon and find unused imports").dependOn(&check.step);

    const tests = b.addTest(.{ .name = "audit-sources", .root_module = program, .use_llvm = use_llvm });
    const test_step = b.step("test", "Run every test of this package");
    test_step.dependOn(&b.addRunArtifact(tests).step);

    // The root build.zig has a step with the same name that runs this one.
    const base = b.option([]const u8, "base", "Commit or branch to compare with (default origin/main)") orelse "origin/main";
    const jobs = b.option(u8, "package-jobs", "Compiler jobs per package gate (default 2)") orelse 2;
    const vendor = b.option([]const u8, "vendor-dir", "Absolute path of the verified pinned packages; without it the gates may fetch them") orelse "-";
    // It follows every declaration of the engine once for each file with tests, so it is always optimized.
    const fast_jig = b.dependency("jig", .{ .target = b.graph.host, .optimize = .safe, .codemode = false });
    const affected_program = b.addExecutable(.{ .name = "browser-affected", .root_module = affectedModule(b, "affected_main.zig", .safe, fast_jig.module("jig")) });
    const affected = b.addRunArtifact(affected_program);
    affected.addArg(b.graph.zig_exe);
    affected.addArgs(&.{ "..", base, b.fmt("{d}", .{jobs}), vendor });
    affected.addPassthruArgs();
    affected.setCwd(b.path("."));
    affected.has_side_effects = true;
    affected.stdio = .inherit;
    b.step("affected", "Run the tests that the changes since -Dbase can reach (-- --plan only lists them)").dependOn(&affected.step);
    const chooser_tests = b.addTest(.{ .name = "affected", .root_module = affectedModule(b, "affected_tests.zig", optimize, jig.module("jig")), .use_llvm = use_llvm });
    test_step.dependOn(&b.addRunArtifact(chooser_tests).step);
    test_step.dependOn(&affected_program.step);

    // The product imports compare as a library, which excludes its own tests.
    const regressions = b.addTest(.{
        .name = "web-regressions",
        .use_llvm = use_llvm,
        .root_module = b.createModule(.{
            .root_source_file = b.path("../reticle-web-tests/src/compare.zig"),
            .target = b.graph.host,
            .optimize = optimize,
        }),
    });
    test_step.dependOn(&b.addRunArtifact(regressions).step);

    @import("browser_build").formatCheck(b, &.{ "audit_sources.zig", "affected.zig", "affected_main.zig", "affected_tests.zig", "placement.zon", "placement.allow.zon" });
}

fn affectedModule(b: *std.Build, file: []const u8, optimize: std.builtin.OptimizeMode, jig: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path(file),
        .target = b.graph.host,
        .optimize = optimize,
        .imports = &.{.{ .name = "jig", .module = jig }},
    });
}
