//! The map is an inventory, not a size limit or a coverage score.
const std = @import("std");
const registry = @import("audit_registry.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var buffer: [4096]u8 = undefined;
    var stream = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const out = &stream.interface;
    if (args.len == 2 and std.mem.eql(u8, args[1], "--files")) {
        try printFileMap(init, out);
    } else if (args.len == 1) {
        try out.writeAll("scope\tpackage\tpackage target\tindependent root target\n");
        for (registry.native) |entry| {
            try out.print("native\t{s}\t{s}", .{ entry.package, entry.target });
            for (entry.also) |step| try out.print(" {s}", .{step});
            try out.print("\ttest-{s}\n", .{entry.lane.?});
        }
        for (registry.separate) |entry| try out.print("separate prerequisites\t{s}\t{s}\t-\n", .{ entry.package, entry.target });
        for (registry.excluded) |entry| try out.print("excluded\t{s}\t{s}\t-\n", .{ entry.package, entry.reason });
    } else return error.InvalidAuditMapOption;
    try out.flush();
}

fn printFileMap(init: std.process.Init, out: *std.Io.Writer) !void {
    const a = init.gpa;
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    try out.writeAll("package\tfile\troot target\tphysical lines\ttest-declaration lines\tother lines\n");
    for (registry.native) |entry| {
        var pkg = try cwd.openDir(io, entry.package, .{ .iterate = true, .follow_symlinks = false });
        defer pkg.close(io);
        var names: std.ArrayList([]const u8) = .empty;
        defer {
            for (names.items) |name| a.free(name);
            names.deinit(a);
        }
        var roots = pkg.iterate();
        while (try roots.next(io)) |file| {
            if (file.kind != .file or !std.mem.endsWith(u8, file.name, ".zig")) continue;
            try appendName(a, &names, file.name);
        }
        var source = pkg.openDir(io, "src", .{ .iterate = true, .follow_symlinks = false }) catch |err| switch (err) {
            error.FileNotFound => null,
            else => return err,
        };
        if (source) |*dir| {
            defer dir.close(io);
            var walker = try dir.walk(a);
            defer walker.deinit();
            while (try walker.next(io)) |file| {
                if (file.kind != .file or !std.mem.endsWith(u8, file.path, ".zig")) continue;
                const path = try std.fmt.allocPrint(a, "src/{s}", .{file.path});
                errdefer a.free(path);
                try names.append(a, path);
            }
        }
        std.mem.sort([]const u8, names.items, {}, struct {
            fn less(_: void, left: []const u8, right: []const u8) bool {
                return std.mem.lessThan(u8, left, right);
            }
        }.less);
        for (names.items) |file| {
            const raw = try pkg.readFileAlloc(io, file, a, .limited(4 * 1024 * 1024));
            defer a.free(raw);
            const content = try a.dupeSentinel(u8, raw, 0);
            defer a.free(content);
            const result = try countLines(a, content);
            try out.print("{s}\t{s}\ttest-{s}\t{d}\t{d}\t{d}\n", .{ entry.package, file, entry.lane.?, result.total, result.tests, result.total - result.tests });
        }
    }
}

fn appendName(a: std.mem.Allocator, names: *std.ArrayList([]const u8), name: []const u8) !void {
    const copy = try a.dupe(u8, name);
    errdefer a.free(copy);
    try names.append(a, copy);
}

const Lines = struct { total: usize, tests: usize };

fn countLines(a: std.mem.Allocator, source: [:0]const u8) !Lines {
    var tree = try std.zig.Ast.parse(a, source, .{ .mode = .zig });
    defer tree.deinit(a);
    if (tree.errors.len != 0) return error.InvalidZigSource;
    var result: Lines = .{
        .total = std.mem.count(u8, source, "\n") + @as(usize, @intFromBool(source.len != 0 and source[source.len - 1] != '\n')),
        .tests = 0,
    };
    // Two declarations may share a physical line. Count the union of
    // their line ranges using source order, never an inferred test quota.
    var line: usize = 0;
    var cursor: usize = 0;
    var previous_end_line: ?usize = null;
    for (tree.rootDecls()) |node| {
        if (tree.nodeTag(node) != .test_decl) continue;
        const start = tree.tokenStart(tree.firstToken(node));
        const end = tree.tokenStart(tree.lastToken(node));
        line += std.mem.count(u8, source[cursor..start], "\n");
        const first = line;
        line += std.mem.count(u8, source[start..end], "\n");
        const uncounted = if (previous_end_line) |last| @max(last + 1, first) else first;
        if (uncounted <= line) result.tests += line - uncounted + 1;
        previous_end_line = line;
        cursor = end;
    }
    return result;
}

test "test-like strings and comments are not declarations" {
    const sample =
        \\// test "comment" {}
        \\const text = "test string";
        \\test "first" {
        \\    _ = text;
        \\}
        \\test "single" {} test "shared" {}
    ;
    try std.testing.expectEqual(Lines{ .total = 6, .tests = 4 }, try countLines(std.testing.allocator, sample));
}

test "empty, trailing newline and parse errors" {
    try std.testing.expectEqual(Lines{ .total = 0, .tests = 0 }, try countLines(std.testing.allocator, ""));
    try std.testing.expectEqual(Lines{ .total = 1, .tests = 1 }, try countLines(std.testing.allocator, "test {}\n"));
    try std.testing.expectError(error.InvalidZigSource, countLines(std.testing.allocator, "test {"));
}
