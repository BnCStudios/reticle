//! What the browser packages have in common in their build.zig: a module, its
//! imports, its tests, and the format and freestanding checks.
const std = @import("std");
const Import = std.Build.Module.Import;

pub fn build(b: *std.Build) void {
    _ = b;
}

pub const Options = struct {
    /// The module, and what other packages call it: `css` for `zig-browser-css`.
    name: []const u8,
    /// Modules of other packages that this one imports. Its build.zig.zon has a
    /// dependency of the same name for each.
    uses: []const []const u8 = &.{},
    /// Each file becomes one test program that can import the module and
    /// everything in `uses`. With several, `src/tests_input.zig` also gets a
    /// step of its own, `test-input`.
    tests: []const []const u8 = &.{"src/tests.zig"},
    /// Compiled for a target without an operating system.
    freestanding: []const u8 = "src/freestanding.zig",
};

pub const Library = struct {
    module: *std.Build.Module,
    /// The module and everything in `uses`, for a program of this package.
    imports: []const Import,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    test_step: *std.Build.Step,
};

/// Adds the module `src/root.zig` and the steps `test`, `check`, `fmt-check` and `freestanding`.
pub fn library(b: *std.Build, options: Options) Library {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const used = modules(b, options.uses, target, optimize);
    const module = b.addModule(options.name, .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = used,
    });
    const imports = std.mem.concat(b.allocator, Import, &.{ used, &.{.{ .name = options.name, .module = module }} }) catch @panic("OOM");

    const test_step = b.step("test", "Run every test of this package");
    const check_step = b.step("check", "Find compile errors in the package and its tests, without machine code");
    for (options.tests) |file| {
        const tests: std.Build.TestOptions = .{
            .name = b.fmt("{s}-{s}", .{ options.name, std.fs.path.stem(file) }),
            .root_module = b.createModule(.{
                .root_source_file = b.path(file),
                .target = target,
                .optimize = optimize,
                .imports = imports,
            }),
        };
        // Nothing uses the output of this one, so the compiler stops before it makes any.
        check_step.dependOn(&b.addTest(tests).step);
        const run = b.addRunArtifact(b.addTest(tests));
        test_step.dependOn(&run.step);
        if (concern(file)) |name| b.step(b.fmt("test-{s}", .{name}), b.fmt("Run the tests of {s} only", .{file})).dependOn(&run.step);
    }

    formatCheck(b, &.{"src"});

    const bare = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding });
    const object = b.addObject(.{
        .name = b.fmt("{s}-freestanding", .{options.name}),
        .root_module = b.createModule(.{
            .root_source_file = b.path(options.freestanding),
            .target = bare,
            .optimize = .ReleaseSafe,
            .imports = modules(b, options.uses, bare, .ReleaseSafe),
        }),
    });
    b.step("freestanding", "Compile the package for aarch64 without an operating system").dependOn(&object.step);

    return .{ .module = module, .imports = imports, .target = target, .optimize = optimize, .test_step = test_step };
}

/// The modules of other packages, each imported under its package's name.
pub fn modules(b: *std.Build, names: []const []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) []const Import {
    const imports = b.allocator.alloc(Import, names.len) catch @panic("OOM");
    for (names, imports) |name, *import| import.* = .{
        .name = name,
        .module = b.dependency(name, .{ .target = target, .optimize = optimize }).module(name),
    };
    return imports;
}

/// Adds the step `fmt-check` for the build files and `paths`.
pub fn formatCheck(b: *std.Build, paths: []const []const u8) void {
    const all = b.allocator.alloc(std.Build.LazyPath, paths.len + 2) catch @panic("OOM");
    all[0] = b.path("build.zig");
    all[1] = b.path("build.zig.zon");
    for (paths, all[2..]) |path, *lazy| lazy.* = b.path(path);
    b.step("fmt-check", "Check Zig formatting").dependOn(&b.addFmt(.{ .paths = all, .check = true }).step);
}

/// `input` for `src/tests_input.zig`, null for the file with all other tests.
fn concern(file: []const u8) ?[]const u8 {
    return std.mem.cutPrefix(u8, std.fs.path.stem(file), "tests_");
}
