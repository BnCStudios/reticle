//! Only the checks that need jig. The root build.zig runs the others, which
//! need no package.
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
    b.step("test", "Run every test of this package").dependOn(&b.addRunArtifact(tests).step);
    @import("browser_build").formatCheck(b, &.{ "audit_sources.zig", "placement.zon", "placement.allow.zon" });
}
