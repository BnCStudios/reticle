const std = @import("std");
const registry = @import("reticle-release-gates/audit_registry.zig");

pub fn build(b: *std.Build) void {
    const vendor = b.option([]const u8, "vendor-dir", "Offline directory containing verified pinned packages, for the packages that need them") orelse "zig-pkg";
    const only = b.option([]const u8, "audit-package", "Run one package from audit-map instead of all native audits");
    const jobs = b.option(u8, "package-jobs", "Compiler jobs per independent package gate (default 2)") orelse 2;
    const config: PackageOptions = .{
        .vendor = vendor,
        .jobs = jobs,
    };
    const audit = b.step("audit", "Run the actual package audit gates offline, in order");

    const coverage = b.addExecutable(.{
        .name = "browser-audit-coverage",
        .root_module = b.createModule(.{
            .root_source_file = b.path("reticle-release-gates/audit_coverage.zig"),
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
    var previous = &check_coverage.step;
    var selected = false;
    for (registry.native) |entry| {
        const lane = b.step(b.fmt("test-{s}", .{entry.lane()}), b.fmt("Run the gate of {s} independently", .{entry.package}));
        lane.dependOn(packageGate(b, entry, config, null));
        each.dependOn(lane);
        if (only) |path| if (!std.mem.eql(u8, entry.package, path)) continue;
        previous = packageGate(b, entry, config, previous);
        selected = true;
    }
    if (selected) {
        audit.dependOn(previous);
    } else {
        audit.dependOn(&b.addFail("Unknown package; see zig build audit-map").step);
    }

    // A step of reticle-release-gates, because it needs jig and this build needs no package.
    const affected = b.addSystemCommand(&.{ b.graph.zig_exe, "build", "affected", b.fmt("-Dpackage-jobs={d}", .{jobs}) });
    if (b.option([]const u8, "base", "Commit or branch that `affected` compares with (default origin/main)")) |base| affected.addArg(b.fmt("-Dbase={s}", .{base}));
    if (b.user_input_options.contains("vendor-dir")) {
        affected.addArg("--system");
        affected.addDirectoryArg(optionPath(b, vendor));
        affected.addPrefixedDirectoryArg("-Dvendor-dir=", optionPath(b, vendor));
    }
    affected.addArg("--");
    affected.addPassthruArgs();
    affected.setCwd(b.path("reticle-release-gates"));
    affected.has_side_effects = true;
    affected.stdio = .inherit;
    affected.step.dependOn(&check_coverage.step);
    b.step("affected", "Run the tests that the changes since -Dbase can reach (-- --plan only lists them)").dependOn(&affected.step);

    const map = b.addExecutable(.{
        .name = "browser-audit-map",
        .root_module = b.createModule(.{
            .root_source_file = b.path("reticle-release-gates/audit_map.zig"),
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
                .root_source_file = b.path(b.pathJoin(&.{ "reticle-release-gates", file })),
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
};

/// A relative path given on the command line starts at the repository root.
fn optionPath(b: *std.Build, path: []const u8) std.Build.LazyPath {
    return if (std.fs.path.isAbsolute(path)) b.graph.cwdRelativePath(path) else b.path(path);
}

fn packageGate(b: *std.Build, entry: registry.Gate, config: PackageOptions, previous: ?*std.Build.Step) *std.Build.Step {
    if (config.jobs == 0 or config.jobs > 16) return &b.addFail("-Dpackage-jobs must be between 1 and 16").step;
    // `--system` forbids fetching. A package without dependencies gets an empty
    // directory, so it needs no vendor directory and cannot gain one unnoticed.
    const vendor_dir = if (!entry.vendored) b.addWriteFiles().getDirectory() else optionPath(b, config.vendor);
    const command = b.addSystemCommand(&.{ b.graph.zig_exe, "build", "test" });
    command.addArgs(entry.also);
    command.addArg("--system");
    command.addDirectoryArg(vendor_dir);
    command.addArgs(&.{ "-Doptimize=ReleaseSafe", b.fmt("-j{d}", .{config.jobs}), "--summary", "all" });
    // Zig 0.17.1 aborts under `--system` when its global cache holds a lazy
    // package that the vendor directory lacks, so these gates use their own.
    if (entry.vendored) command.setEnvironmentVariable("ZIG_GLOBAL_CACHE_DIR", "../.zig-cache/vendored-gates");
    command.setCwd(b.path(entry.package));
    // A lane's own instance waits for nothing else, while the whole audit stays
    // in order for small hosts.
    if (previous) |step| command.step.dependOn(step);
    return &command.step;
}
