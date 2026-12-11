const std = @import("std");
const registry = @import("zig-browser-release-gates/audit_registry.zig");

pub fn build(b: *std.Build) void {
    const vendor = b.option([]const u8, "vendor-dir", "Offline directory containing verified pinned packages") orelse "zig-pkg";
    const only = b.option([]const u8, "audit-package", "Run one package from audit-map instead of all native audits");
    const runtime_self_hosted = b.option(bool, "runtime-self-hosted", "Use the Zig self-hosted backend for the styled runtime audit") orelse false;
    const core_self_hosted = b.option(bool, "core-self-hosted", "Use the Zig self-hosted backend for native renderer-package tests") orelse false;
    const audit = b.step("audit", "Run the actual package audit gates offline");
    var previous: ?*std.Build.Step = null;
    for (registry.native) |entry| {
        if (only) |path| if (!std.mem.eql(u8, entry.package, path)) continue;
        const command = b.addSystemCommand(&.{ b.graph.zig_exe, "build", entry.target, "--system" });
        command.addDirectoryArg(if (std.fs.path.isAbsolute(vendor)) b.graph.cwdRelativePath(vendor) else b.path(vendor));
        command.addArgs(&.{ "-Doptimize=ReleaseSafe", "-j2", "--summary", "all" });
        if ((runtime_self_hosted or core_self_hosted) and std.mem.eql(u8, entry.package, "zig-browser-styled-runtime-v3")) {
            command.addArgs(&.{ "-Dself-hosted-cli=true", "-Dself-hosted-tests=true" });
        }
        if (core_self_hosted and (std.mem.eql(u8, entry.package, "zig-browser-css-intake") or std.mem.eql(u8, entry.package, "zig-browser-js-dom-v4"))) {
            command.addArg("-Dself-hosted-native=true");
        }
        if (core_self_hosted and std.mem.eql(u8, entry.package, "zig-browser-style")) {
            command.addArg("-Dself-hosted-tests=true");
        }
        command.setCwd(b.path(entry.package));
        // Avoid building expensive package suites when source format
        // already fails. The actual package audit still runs its own gates.
        const source = if (std.mem.eql(u8, entry.package, "zig-browser-layout")) "layout.zig" else "src";
        const format = b.addFmt(.{
            .paths = &.{ b.path(b.pathJoin(&.{ entry.package, source })), b.path(b.pathJoin(&.{ entry.package, "build.zig" })) },
            .check = true,
        });
        if (previous) |step| format.step.dependOn(step);
        command.step.dependOn(&format.step);
        previous = &command.step;
    }
    if (previous) |step| {
        audit.dependOn(step);
    } else {
        const invalid = b.addFail("Unknown package; see zig build audit-map");
        audit.dependOn(&invalid.step);
    }

    // Reference-browser jobs must never look green because a required
    // corpus or executable was absent. The native audit remains offline.
    const fragment_reference = b.step("audit-reference-html", "Run the pinned HTML fragment comparison");
    const wpt_git = b.option([]const u8, "wpt-git", "Absolute path to the pinned WPT Git inventory");
    const wpt_source = b.option([]const u8, "wpt-source", "Absolute path to the pinned WPT source archive");
    const chromium = b.option([]const u8, "chromium", "Absolute path to the pinned Chromium launcher");
    if (wpt_git != null and wpt_source != null and chromium != null and
        std.fs.path.isAbsolute(wpt_git.?) and std.fs.path.isAbsolute(wpt_source.?) and std.fs.path.isAbsolute(chromium.?))
    {
        const compare = b.addSystemCommand(&.{
            b.graph.zig_exe,                      "build",                                    "test-html-fragments",                  "-j2", "--summary", "all",
            b.fmt("-Dwpt-git={s}", .{wpt_git.?}), b.fmt("-Dwpt-source={s}", .{wpt_source.?}), b.fmt("-Dchromium={s}", .{chromium.?}),
        });
        compare.setCwd(b.path("zig-browser-test-profile-v8"));
        fragment_reference.dependOn(&compare.step);
    } else {
        fragment_reference.dependOn(&b.addFail("Supply absolute -Dwpt-git, -Dwpt-source and -Dchromium").step);
    }

    const map = b.addExecutable(.{
        .name = "browser-audit-map",
        .root_module = b.createModule(.{
            .root_source_file = b.path("zig-browser-release-gates/audit_map.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        }),
    });
    b.step("audit-map", "Print live native package targets and separate prerequisite-gated workflows")
        .dependOn(&b.addRunArtifact(map).step);
}
