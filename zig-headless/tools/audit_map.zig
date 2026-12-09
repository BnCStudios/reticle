//! Informational inventory calculated from the current sources, not a size gate.
const std = @import("std");

const Row = struct { basename: []const u8, target: []const u8, role: []const u8 };
const rows = [_]Row{
    .{ .basename = "dom.zig", .target = "test-dom", .role = "pure HTML tree" },
    .{ .basename = "dom_test.zig", .target = "test-dom", .role = "Sinebar deterministic and allocation tests" },
    .{ .basename = "freestanding.zig", .target = "audit-boundaries", .role = "freestanding compile probe" },
    .{ .basename = "main.zig", .target = "test-cli", .role = "local file host and command entry point" },
    .{ .basename = "preview.zig", .target = "test-cli", .role = "Burin SVG adapter" },
    .{ .basename = "response.zig", .target = "test-response", .role = "Sluice saved-response adapter" },
};

pub fn main(init: std.process.Init) !void {
    const out = init.io;
    const allocator = init.arena.allocator();
    const cwd = std.Io.Dir.cwd();
    var dir = try cwd.openDir(out, "src", .{ .iterate = true });
    defer dir.close(out);
    var names: std.ArrayList([]const u8) = .empty;
    var it = dir.iterate();
    while (try it.next(out)) |entry| {
        if (entry.kind == .file and std.mem.endsWith(u8, entry.name, ".zig")) {
            try names.append(allocator, try allocator.dupe(u8, entry.name));
        }
    }
    std.mem.sort([]const u8, names.items, {}, less);
    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(out, &buf);
    const w = &stdout.interface;
    try w.writeAll("source                 lines     Zig tests  target             role\n");
    var total_lines: usize = 0;
    var total_tests: usize = 0;
    for (names.items) |name| {
        const data = try dir.readFileAlloc(out, name, allocator, .limited(1024 * 1024));
        var line_iter = std.mem.splitScalar(u8, data, '\n');
        var lines: usize = 0;
        var tests: usize = 0;
        while (line_iter.next()) |line| {
            if (line_iter.index == null and line.len == 0) break;
            lines += 1;
            if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t"), "test ")) tests += 1;
        }
        total_lines += lines;
        total_tests += tests;
        const row = describe(name);
        try w.print("{s:<21} {d:>7} {d:>12}  {s:<18} {s}\n", .{ name, lines, tests, row.target, row.role });
    }
    try w.print("Total: {d} source files, {d} lines, {d} Zig tests. CLI fixture checks are separate.\n", .{ names.items.len, total_lines, total_tests });
    try w.flush();
}

fn less(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

fn describe(name: []const u8) Row {
    for (rows) |row| {
        if (std.mem.eql(u8, row.basename, name)) return row;
    }
    return .{ .basename = name, .target = "unmapped", .role = "add a focused target when appropriate" };
}
