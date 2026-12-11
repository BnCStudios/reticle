//! A build-graph check, not a report of executed tests or spec coverage.
const std = @import("std");
const Build = std.Build;
const Step = Build.Step;

const suites = [_]struct { target: []const u8, files: []const []const u8 }{
    .{ .target = "test-cssom", .files = &.{"src/cssom_values.zig"} },
    .{ .target = "test-cssom-state", .files = &.{ "src/cssom_tokens.zig", "src/cssom_declarations.zig" } },
    .{ .target = "test-cssom-typed-numeric", .files = &.{ "src/cssom_typed_numeric.zig", "src/cssom_typed_numeric_parser.zig" } },
    .{ .target = "test-cssom-computed", .files = &.{"src/cssom_computed.zig"} },
    .{ .target = "test-cssom-color", .files = &.{"src/color_cssom.zig"} },
    .{ .target = "test-line-height", .files = &.{"src/line_height.zig"} },
    .{ .target = "test-font-metrics", .files = &.{ "src/sfnt_metrics.zig", "src/sfnt_outline.zig", "src/inline_strut.zig", "src/latin_runs.zig" } },
    .{ .target = "test-font-shorthand", .files = &.{"src/font_shorthand.zig"} },
};
const aggregate_targets = [_][]const u8{ "test-cascade", "test", "audit" };

const Set = std.StringHashMapUnmanaged(void);

fn reachable(b: *Build, root: *Step) Set {
    var paths: Set = .empty;
    var visited: std.AutoHashMapUnmanaged(*Step, void) = .empty;
    var queue: std.ArrayList(*Step) = .empty;
    queue.append(b.allocator, root) catch @panic("out of memory");
    while (queue.pop()) |step| {
        const visit = visited.getOrPut(b.allocator, step) catch @panic("out of memory");
        if (visit.found_existing) continue;
        queue.appendSlice(b.allocator, step.dependencies.items) catch @panic("out of memory");
        const run = step.cast(Step.Run) orelse continue;
        const producer = run.producer orelse continue;
        if (producer.kind != .@"test" or std.mem.indexOfScalar(*Step, step.dependencies.items, &producer.step) == null) continue;
        const lazy = producer.root_module.root_source_file orelse continue;
        switch (lazy) {
            .src_path => |src| if (src.owner == b) {
                paths.put(b.allocator, src.sub_path, {}) catch @panic("out of memory");
            },
            else => {},
        }
    }
    return paths;
}

fn targetPaths(b: *Build, guard: *Step, target: []const u8) ?Set {
    const top = b.top_level_steps.get(target) orelse {
        guard.dependOn(&b.addFail(b.fmt("missing native verification target: {s}", .{target})).step);
        return null;
    };
    return reachable(b, &top.step);
}

fn requirePath(b: *Build, guard: *Step, target: []const u8, paths: Set, path: []const u8) void {
    if (!paths.contains(path)) {
        guard.dependOn(&b.addFail(b.fmt("{s} cannot reach runnable test root {s}", .{ target, path })).step);
    }
}

pub fn add(b: *Build) *Step {
    const guard = b.step("audit-native-test-graph", "Check published style test targets actually execute their expected roots");
    for (suites) |suite| {
        const paths = targetPaths(b, guard, suite.target) orelse continue;
        for (suite.files) |p| requirePath(b, guard, suite.target, paths, p);
    }
    for (aggregate_targets) |target| {
        const paths = targetPaths(b, guard, target) orelse continue;
        requirePath(b, guard, target, paths, "src/cascade.zig");
        for (suites) |suite| {
            for (suite.files) |p| requirePath(b, guard, target, paths, p);
        }
    }
    return guard;
}
