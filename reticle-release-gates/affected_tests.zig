//! Small repositories, each before and after a change.
const std = @import("std");
const affected = @import("affected.zig");
const Gate = @import("audit_registry.zig").Gate;
const testing = std.testing;
const io = testing.io;

const gates = [_]Gate{
    .{ .package = "reticle-release-gates" },
    .{ .package = "reticle-low", .selects = true },
    .{ .package = "reticle-high", .selects = true },
    .{ .package = "reticle-program" },
};

const File = struct { []const u8, []const u8 };
const files = [_]File{
    .{ "README.md", "" },
    .{ "build.zig", "" },
    .{ "reticle-release-gates/a.zig", "test \"rules\" {}" },
    .{ "reticle-low/build.zig", "" },
    .{ "reticle-low/src/root.zig", "pub fn used() u8 { return part(); }\nfn part() u8 { return 1; }\npub fn spare() u8 { return 2; }\n" },
    .{ "reticle-low/src/tests.zig", "test { _ = @import(\"one_tests.zig\"); _ = @import(\"tests/two.zig\"); }\n" },
    .{ "reticle-low/src/one_tests.zig", "const root = @import(\"root.zig\");\ntest \"one\" { _ = root.used(); }\ntest \"one more\" { _ = root.used(); }\n" },
    .{ "reticle-low/src/tests/two.zig", "const root = @import(\"../root.zig\");\ntest \"two\" { _ = root.spare(); _ = @embedFile(\"two.txt\"); }\n" },
    .{ "reticle-low/src/tests/two.txt", "2" },
    .{ "reticle-low/src/tool.zig", "pub fn main() void {}\n" },
    .{ "reticle-low/src/opened.txt", "" },
    .{ "reticle-high/build.zig", "// \"reticle-low\"" },
    .{ "reticle-high/src/root.zig", "const low = @import(\"low\");\npub fn high() u8 { return low.used(); }\n" },
    .{ "reticle-high/src/tests.zig", "const root = @import(\"root.zig\");\ntest \"high\" { _ = root.high(); }\n" },
    .{ "reticle-program/build.zig", "// \"reticle-high\"" },
    .{ "reticle-program/src/main.zig", "const high = @import(\"high\");\npub fn main() void { _ = high.high(); }\ntest \"program\" {}\n" },
};

/// Compares the plan with `expected`: for each gate in order `-` for nothing,
/// `all`, or the filters with a space between them, and `checks`.
fn expectChoices(change: File, expected: [gates.len][]const u8) !void {
    return expectChoicesWith(&.{}, change, expected);
}

/// With other files than usual on both sides.
fn expectChoicesWith(others: []const File, change: File, expected: [gates.len][]const u8) !void {
    var before = testing.tmpDir(.{});
    defer before.cleanup();
    var after = testing.tmpDir(.{});
    defer after.cleanup();
    for ([_][]const File{ &files, others }) |list| for (list) |file| for ([_]std.Io.Dir{ before.dir, after.dir }) |dir| try write(dir, file);
    try write(after.dir, change);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const choices = try affected.choose(a, testing.allocator, io, &gates, .{ .before = before.dir, .after = after.dir, .changed = &.{change[0]} });
    for (choices, expected) |*choice, text| {
        errdefer std.debug.print("{s} after {s}\n", .{ choice.gate.package, change[0] });
        var got: std.ArrayList(u8) = .empty;
        if (choice.whole != null) {
            try got.appendSlice(a, "all");
        } else {
            for (choice.files.items) |path| try got.print(a, "{s} ", .{try affected.filterOf(a, path)});
            if (choice.has_checks) try got.appendSlice(a, "checks");
        }
        try testing.expectEqualStrings(text, if (choice.isEmpty()) "-" else got.items);
    }
}

fn write(dir: std.Io.Dir, file: File) !void {
    if (std.fs.path.dirnamePosix(file[0])) |parent| try dir.createDirPath(io, parent);
    try dir.writeFile(io, .{ .sub_path = file[0], .data = file[1] });
}

test "a change runs the tests that reach it, in its package and in those that build on it" {
    const root = "reticle-low/src/root.zig";
    try expectChoices(.{ root, "pub fn used() u8 { return part(); }\nfn part() u8 { return 7; }\npub fn spare() u8 { return 2; }\n" }, .{ "all", "one_tests. checks", "tests. checks", "all" });
    // For a program every declaration counts.
    try expectChoices(.{ root, "pub fn used() u8 { return part(); }\nfn part() u8 { return 1; }\npub fn spare() u8 { return 7; }\n" }, .{ "all", "tests.two. checks", "-", "all" });
    try expectChoices(.{ "reticle-low/src/tests/two.txt", "3" }, .{ "all", "tests.two. checks", "-", "-" });
    try expectChoices(.{ "reticle-low/src/one_tests.zig", "test \"one\" {}\n" }, .{ "all", "one_tests. checks", "-", "-" });
}

test "a change that no test is known to reach runs whole gates" {
    try expectChoices(.{ "reticle-low/src/tool.zig", "pub fn main() void { unreachable; }\n" }, .{ "all", "all", "-", "-" });
    try expectChoices(.{ "reticle-low/src/new.zig", "" }, .{ "all", "all", "-", "-" });
    // Any program may open it when it runs.
    try expectChoices(.{ "reticle-low/src/opened.txt", "x" }, .{ "all", "all", "all", "all" });
    try expectChoices(.{ "reticle-high/build.zig", "// \"reticle-low\" and more" }, .{ "all", "-", "all", "all" });
    try expectChoices(.{ "build.zig", "// more" }, .{ "all", "all", "all", "all" });
    try expectChoices(.{ "unknown/file", "" }, .{ "all", "all", "all", "all" });
}

test "what cannot be followed always runs, and a text for people runs only the release gates" {
    try expectChoices(.{ "reticle-high/src/tests.zig", "test \"high\" { _ = @import(\"strange\"); }\n" }, .{ "all", "-", "tests. checks", "-" });
    try expectChoices(.{ "README.md", "x" }, .{ "all", "-", "-", "-" });
}

test "a computed embed runs for each change below it" {
    const program = File{ "reticle-program/src/main.zig", "test \"program\" { _ = @embedFile(\"a\" ++ \"b\"); }\n" };
    try expectChoicesWith(&.{program}, .{ "reticle-low/NOTES.md", "x" }, .{ "all", "-", "-", "all" });
    try expectChoicesWith(&.{program}, .{ "README.md", "x" }, .{ "all", "-", "-", "-" });
}

test "without a commit to compare with everything runs" {
    var after = testing.tmpDir(.{});
    defer after.cleanup();
    for (files) |file| try write(after.dir, file);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const choices = try affected.everything(arena.allocator(), io, &gates, after.dir, "no commit");
    for (choices, [_]usize{ 1, 3, 1, 1 }) |*choice, tests| {
        try testing.expect(choice.whole != null);
        try testing.expectEqual(tests, choice.chosen);
        try testing.expectEqual(tests, choice.tests);
    }
}
