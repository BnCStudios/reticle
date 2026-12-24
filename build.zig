const std = @import("std");
const registry = @import("zig-browser-release-gates/audit_registry.zig");

pub fn build(b: *std.Build) void {
    const vendor = b.option([]const u8, "vendor-dir", "Offline directory containing verified pinned packages, for the packages that need them") orelse "zig-pkg";
    const only = b.option([]const u8, "audit-package", "Run one package from audit-map instead of all native audits");
    const jobs = b.option(u8, "package-jobs", "Compiler jobs per independent package gate (default 2)") orelse 2;
    const config: PackageOptions = .{
        .vendor = vendor,
        .jobs = jobs,
        .max_rss = b.option([]const u8, "package-maxrss", "Memory that the declared compiles of one package gate may use together (default 6G)") orelse "6G",
    };
    const audit = b.step("audit", "Run the actual package audit gates offline, in order");

    const coverage = b.addExecutable(.{
        .name = "browser-audit-coverage",
        .root_module = b.createModule(.{
            .root_source_file = b.path("zig-browser-release-gates/audit_coverage.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        }),
    });
    const check_coverage = b.addRunArtifact(coverage);
    check_coverage.setCwd(b.path("."));
    // Vendored dependencies are not packages of this repository.
    check_coverage.addArg(vendor);
    // It reads the package directories, which the build graph does not track.
    check_coverage.has_side_effects = true;
    b.step("audit-coverage", "Fail if a package is missing from the audit registry or registered wrongly").dependOn(&check_coverage.step);

    const each = b.step("audit-each", "Run every package audit independently, so one failure hides no other (-j1 runs them one at a time)");
    each.dependOn(&check_coverage.step);
    var previous: []const *std.Build.Step = &.{&check_coverage.step};
    var selected = false;
    for (registry.native) |entry| {
        const alias = b.fmt("test-{s}", .{entry.lane.?});
        const lane = b.step(alias, b.fmt("Run {s}'s real package audit independently", .{entry.package}));
        for (packageGate(b, entry, config, &.{})) |step| lane.dependOn(step);
        each.dependOn(lane);
        if (only) |path| if (!std.mem.eql(u8, entry.package, path)) continue;
        previous = packageGate(b, entry, config, previous);
        selected = true;
    }
    if (selected) {
        for (previous) |step| audit.dependOn(step);
    } else {
        audit.dependOn(&b.addFail("Unknown package; see zig build audit-map").step);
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
    b.step("audit-map", "Print every package gate and its root target").dependOn(&print_packages.step);

    const test_optimize = b.option(std.builtin.OptimizeMode, "optimize", "Optimization mode for test-audit-map (default ReleaseSafe)") orelse .safe;
    const test_map = b.step("test-audit-map", "Test source line accounting and the audit registry check");
    for ([_][]const u8{ "audit_map.zig", "audit_coverage.zig" }) |file| {
        const tests = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(b.pathJoin(&.{ "zig-browser-release-gates", file })),
                .target = b.graph.host,
                .optimize = test_optimize,
            }),
        });
        test_map.dependOn(&b.addRunArtifact(tests).step);
    }

    const print_files = b.addRunArtifact(map);
    print_files.setCwd(b.path("."));
    print_files.addArg("--files");
    b.step("audit-map-files", "Print Zig source-to-package test targets and informational line counts").dependOn(&print_files.step);
}

const PackageOptions = struct {
    vendor: []const u8,
    jobs: u8,
    max_rss: []const u8,
};

/// A relative path given on the command line starts at the repository root.
fn optionPath(b: *std.Build, path: []const u8) std.Build.LazyPath {
    return if (std.fs.path.isAbsolute(path)) b.graph.cwdRelativePath(path) else b.path(path);
}

/// The gate passes only if every returned step does. Neither step waits for the
/// other, so an unformatted file does not hide the test results.
fn packageGate(b: *std.Build, entry: registry.Gate, config: PackageOptions, previous: []const *std.Build.Step) []const *std.Build.Step {
    if (config.jobs == 0 or config.jobs > 16) return failedGate(b, "-Dpackage-jobs must be between 1 and 16");
    // `--system` forbids fetching. A package without dependencies gets an empty
    // directory, so it needs no vendor directory and cannot gain one unnoticed.
    const vendor_dir = if (!entry.vendored) b.addWriteFiles().getDirectory() else optionPath(b, config.vendor);
    const pkg = entry.package;
    const command = b.addSystemCommand(&.{ b.graph.zig_exe, "build", entry.target });
    command.addArgs(entry.also);
    command.addArg("--system");
    command.addDirectoryArg(vendor_dir);
    command.addArgs(&.{ "-Doptimize=ReleaseSafe", b.fmt("-j{d}", .{config.jobs}), "--maxrss", config.max_rss, "--summary", "all" });
    // Zig 0.17.1 aborts under `--system` when its global cache holds a lazy
    // package that the vendor directory lacks, so these gates use their own.
    if (entry.vendored) command.setEnvironmentVariable("ZIG_GLOBAL_CACHE_DIR", "../.zig-cache/vendored-gates");
    command.setCwd(b.path(pkg));
    // Separate instances: no previous edge is reachable from an isolated
    // target, but the all-package audit remains ordered for small hosts.
    const format = b.addFmt(.{
        .paths = &.{ b.path(b.pathJoin(&.{ pkg, entry.sources })), b.path(b.pathJoin(&.{ pkg, "build.zig" })) },
        .check = true,
    });
    for (previous) |step| {
        format.step.dependOn(step);
        command.step.dependOn(step);
    }
    return b.allocator.dupe(*std.Build.Step, &.{ &format.step, &command.step }) catch @panic("OOM");
}

fn failedGate(b: *std.Build, message: []const u8) []const *std.Build.Step {
    return b.allocator.dupe(*std.Build.Step, &.{&b.addFail(message).step}) catch @panic("OOM");
}
