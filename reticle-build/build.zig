//! What the browser packages have in common in their build.zig: a module, its
//! imports, its tests, and the format and freestanding checks.
const std = @import("std");
const Import = std.Build.Module.Import;

pub fn build(b: *std.Build) void {
    _ = b;
}

pub const Options = struct {
    /// The module, and what other packages call it: `css` for `reticle-css`.
    name: []const u8,
    /// Modules of other packages that this one imports. Its build.zig.zon has a
    /// dependency of the same name for each.
    uses: []const []const u8 = &.{},
    /// Each file becomes one test program that can import the module and
    /// everything in `uses`. Each compiles the whole package again, so a large
    /// package has one that imports the files with its tests.
    tests: []const []const u8 = &.{"src/tests.zig"},
    /// Compiled for a target without an operating system. Null for a package that needs one.
    freestanding: ?[]const u8 = "src/freestanding.zig",
};

pub const Library = struct {
    module: *std.Build.Module,
    /// The module and everything in `uses`, for a program of this package.
    imports: []const Import,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    test_step: *std.Build.Step,
};

/// Adds the module `src/root.zig` and the steps `test`, `check`, `fmt-check` and, if the package can, `freestanding`.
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

    // `-Dtest-filter=tests_dom` runs what is in `src/tests_dom.zig`.
    const filters = b.option([]const []const u8, "test-filter", "Run only tests whose full name contains this") orelse &.{};
    const test_step = b.step("test", "Run every test of this package");
    const check_step = b.step("check", "Find compile errors in the package and its tests, without machine code");
    for (options.tests) |file| {
        const tests: std.Build.TestOptions = .{
            .name = b.fmt("{s}-{s}", .{ options.name, std.fs.path.stem(file) }),
            // Root test declarations have no imported-file prefix. A filter
            // selecting this root must execute the complete test program.
            .filters = for (filters) |filter| {
                if (std.mem.eql(u8, filter, b.fmt("{s}.", .{std.fs.path.stem(file)}))) break &.{};
            } else filters,
            .root_module = b.createModule(.{
                .root_source_file = b.path(file),
                .target = target,
                .optimize = optimize,
                .imports = imports,
            }),
        };
        // Nothing uses the output of this one, so the compiler stops before it makes any.
        check_step.dependOn(&b.addTest(tests).step);
        test_step.dependOn(&b.addRunArtifact(b.addTest(tests)).step);
    }

    formatCheck(b, &.{"src"});

    if (options.freestanding) |file| {
        const bare = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding });
        const object = b.addObject(.{
            .name = b.fmt("{s}-freestanding", .{options.name}),
            .root_module = b.createModule(.{
                .root_source_file = b.path(file),
                .target = bare,
                .optimize = .ReleaseSafe,
                .imports = modules(b, options.uses, bare, .ReleaseSafe),
            }),
        });
        b.step("freestanding", "Compile the package for aarch64 without an operating system").dependOn(&object.step);
    }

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
