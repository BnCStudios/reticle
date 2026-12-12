const std = @import("std");
const registry = @import("zig-browser-release-gates/audit_registry.zig");

pub fn build(b: *std.Build) void {
    const vendor = b.option([]const u8, "vendor-dir", "Offline directory containing verified pinned packages") orelse "zig-pkg";
    const only = b.option([]const u8, "audit-package", "Run one package from audit-map instead of all native audits");
    const runtime_self_hosted = b.option(bool, "runtime-self-hosted", "Use the Zig self-hosted backend for the styled runtime audit") orelse false;
    const core_self_hosted = b.option(bool, "core-self-hosted", "Use the Zig self-hosted backend for native renderer-package tests") orelse false;
    const jobs = b.option(u8, "package-jobs", "Compiler jobs per independent package gate (default 2)") orelse 2;
    const config: PackageOptions = .{ .vendor = vendor, .jobs = jobs, .runtime_self_hosted = runtime_self_hosted, .core_self_hosted = core_self_hosted };
    const audit = b.step("audit", "Run the actual package audit gates offline, in order");
    var previous: ?*std.Build.Step = null;
    for (registry.native) |entry| {
        const alias = b.fmt("test-{s}", .{entry.lane.?});
        const lane = b.step(alias, b.fmt("Run {s}'s real package audit independently", .{entry.package}));
        lane.dependOn(packageGate(b, entry, config, null));
        if (only) |path| if (!std.mem.eql(u8, entry.package, path)) continue;
        previous = packageGate(b, entry, config, previous);
    }
    if (previous) |step| {
        audit.dependOn(step);
    } else {
        audit.dependOn(&b.addFail("Unknown package; see zig build audit-map").step);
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
    const print_packages = b.addRunArtifact(map);
    print_packages.setCwd(b.path("."));
    b.step("audit-map", "Print live native package targets and separate prerequisite-gated workflows").dependOn(&print_packages.step);

    const map_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("zig-browser-release-gates/audit_map.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        }),
        .use_llvm = false,
        .use_lld = false,
    });
    b.step("test-audit-map", "Test source inventory line accounting").dependOn(&b.addRunArtifact(map_tests).step);

    const print_files = b.addRunArtifact(map);
    print_files.setCwd(b.path("."));
    print_files.addArg("--files");
    b.step("audit-map-files", "Print Zig source-to-package test targets and informational line counts").dependOn(&print_files.step);
}

const PackageOptions = struct {
    vendor: []const u8,
    jobs: u8,
    runtime_self_hosted: bool,
    core_self_hosted: bool,
};

fn packageGate(b: *std.Build, entry: registry.Gate, config: PackageOptions, previous: ?*std.Build.Step) *std.Build.Step {
    if (config.jobs == 0 or config.jobs > 16) return &b.addFail("-Dpackage-jobs must be between 1 and 16").step;
    const vendor_dir = if (std.fs.path.isAbsolute(config.vendor)) b.graph.cwdRelativePath(config.vendor) else b.path(config.vendor);
    const pkg = entry.package;
    const command = b.addSystemCommand(&.{ b.graph.zig_exe, "build", entry.target, "--system" });
    command.addDirectoryArg(vendor_dir);
    command.addArgs(&.{ "-Doptimize=ReleaseSafe", b.fmt("-j{d}", .{config.jobs}), "--summary", "all" });
    if ((config.runtime_self_hosted or config.core_self_hosted) and std.mem.eql(u8, pkg, "zig-browser-styled-runtime-v3"))
        command.addArgs(&.{ "-Dself-hosted-cli=true", "-Dself-hosted-tests=true" });
    if (config.core_self_hosted and (std.mem.eql(u8, pkg, "zig-browser-css-intake") or std.mem.eql(u8, pkg, "zig-browser-js-dom-v4")))
        command.addArg("-Dself-hosted-native=true");
    if (config.core_self_hosted and std.mem.eql(u8, pkg, "zig-browser-style"))
        command.addArg("-Dself-hosted-tests=true");

    command.setCwd(b.path(pkg));
    // Separate instances: no previous edge is reachable from an isolated
    // target, but the all-package audit remains ordered for small hosts.
    const source = if (std.mem.eql(u8, pkg, "zig-browser-layout")) "." else "src";
    const format = b.addFmt(.{
        .paths = &.{ b.path(b.pathJoin(&.{ pkg, source })), b.path(b.pathJoin(&.{ pkg, "build.zig" })) },
        .check = true,
    });
    if (previous) |step| format.step.dependOn(step);
    command.step.dependOn(&format.step);
    return &command.step;
}
