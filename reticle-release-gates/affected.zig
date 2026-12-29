//! Which tests a change can reach. Two trees are compared, one before the change
//! and one with it, by the declarations that jig finds from the source.
//!
//! Every doubt widens the choice: a file that no test is known to use runs the
//! whole gate of its package, and a change to the build runs all gates.
const std = @import("std");
const affected_tests = @import("jig").affected_tests;
const Gate = @import("audit_registry.zig").Gate;
const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;

pub const Tree = struct {
    before: Dir,
    after: Dir,
    /// Paths that differ, from the root and with `/`.
    changed: []const []const u8,
};

pub const Choice = struct {
    gate: Gate,
    /// Tests of the package, counted in its source.
    tests: usize = 0,
    /// Of these, the ones in `files`, or all of them for a whole gate.
    chosen: usize = 0,
    /// Files with tests that the change reaches.
    files: std.ArrayList([]const u8) = .empty,
    /// All files with tests.
    file_count: usize = 0,
    /// Run the steps of the gate other than `test`.
    has_checks: bool = false,
    /// Run the whole gate, and why.
    whole: ?[]const u8 = null,

    pub fn isEmpty(choice: *const Choice) bool {
        return choice.whole == null and choice.files.items.len == 0 and !choice.has_checks;
    }

    fn widen(choice: *Choice, reason: []const u8) void {
        if (choice.whole == null) choice.whole = reason;
    }
};

/// Imports whose name is not that of a package.
const other_modules = [_][2][]const u8{
    .{ "scoreboard", "reticle-scorecard/src/root.zig" },
    .{ "launch", "reticle-paired/src/launch.zig" },
    .{ "site", "reticle-host/src/test_server.zig" },
};
/// Imports from pinned packages, which use no package of ours, and names that a
/// package gives to files of its own, any of which runs its whole gate.
const outside = [_][]const u8{
    "browser_build", "burin", "jig", "paths", "punch", "realtime", "sluice", "turret", "tls_engine", // pinned
    "clipboard_text", "desktop",      "session",   "win32", // reticle-window
    "start.html",     "results.html", "help.html", "later.html",
    "held.html",
};

/// One choice for each of `gates`, in their order.
pub fn choose(arena: Allocator, gpa: Allocator, io: std.Io, gates: []const Gate, tree: Tree) ![]Choice {
    const choices = try arena.alloc(Choice, gates.len);
    var planner: Planner = .{ .arena = arena, .gpa = gpa, .io = io, .tree = tree, .choices = choices };
    for (choices, gates) |*choice, gate| choice.* = .{ .gate = gate };
    try planner.collect();
    for (tree.changed) |path| try planner.placeChange(path);
    planner.compareAll() catch |err| switch (err) {
        error.OutOfMemory, error.Canceled => |e| return e,
        else => planner.widenAll(try std.fmt.allocPrint(arena, "the source cannot be followed: {t}", .{err})),
    };
    try planner.followUnknown();
    for (choices) |*choice| {
        if (choice.whole != null) choice.chosen = choice.tests;
        if (choice.files.items.len != 0) choice.has_checks = true;
    }
    return choices;
}

/// Every gate as a whole.
pub fn everything(arena: Allocator, io: std.Io, gates: []const Gate, after: Dir, reason: []const u8) ![]Choice {
    const choices = try arena.alloc(Choice, gates.len);
    for (choices, gates) |*choice, gate| choice.* = .{ .gate = gate, .whole = reason };
    var planner: Planner = .{ .arena = arena, .gpa = arena, .io = io, .tree = .{ .before = after, .after = after, .changed = &.{} }, .choices = choices };
    try planner.collect();
    for (choices) |*choice| choice.chosen = choice.tests;
    return choices;
}

/// Something whose sources are compared as one.
const Target = struct {
    name: []const u8,
    path: []const u8,
    choice: *Choice,
    kind: enum {
        /// A file with tests, which a filter can pick.
        tests,
        /// Any file of a package whose tests also use programs or other modules.
        part,
        /// What the package compiles without an operating system.
        freestanding,
    },
    tests: usize = 0,
    before: ?affected_tests.Digest = null,
};

const Planner = struct {
    arena: Allocator,
    gpa: Allocator,
    io: std.Io,
    tree: Tree,
    choices: []Choice,
    by_declaration: std.ArrayList(Target) = .empty,
    by_file: std.ArrayList(Target) = .empty,
    /// Changed files that some target of their own package uses.
    known: std.StringHashMapUnmanaged(void) = .empty,

    fn find(self: *Planner, path: []const u8) ?*Choice {
        const end = std.mem.indexOfScalar(u8, path, '/') orelse return null;
        for (self.choices) |*choice| if (std.mem.eql(u8, choice.gate.package, path[0..end])) return choice;
        return null;
    }

    fn widenAll(self: *Planner, reason: []const u8) void {
        for (self.choices) |*choice| choice.widen(reason);
    }

    /// Lists the targets, and counts the tests.
    fn collect(self: *Planner) !void {
        for (self.choices) |*choice| {
            var dir = self.tree.after.openDir(self.io, choice.gate.package, .{ .iterate = true, .follow_symlinks = false }) catch |err| switch (err) {
                error.FileNotFound => {
                    choice.widen("the package is missing");
                    continue;
                },
                else => |e| return e,
            };
            defer dir.close(self.io);
            var walker = try dir.walkSelectively(self.arena);
            defer walker.deinit();
            while (try walker.next(self.io)) |entry| {
                if (entry.kind == .directory) {
                    if (entry.basename[0] != '.' and !std.mem.eql(u8, entry.basename, "zig-out") and !std.mem.eql(u8, entry.basename, "zig-pkg")) try walker.enter(self.io, entry);
                    continue;
                }
                if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".zig") or std.mem.eql(u8, entry.path, "build.zig")) continue;
                const path = try std.fmt.allocPrint(self.arena, "{s}/{s}", .{ choice.gate.package, entry.path });
                std.mem.replaceScalar(u8, path, '\\', '/');
                const source = try dir.readFileAllocOptions(self.io, entry.path, self.gpa, .limited(affected_tests.MAX_SOURCE_BYTES), .of(u8), 0);
                defer self.gpa.free(source);
                const tests = countTests(source);
                choice.tests += tests;
                choice.file_count += @intFromBool(tests != 0);
                const name = try self.arena.dupe(u8, path);
                std.mem.replaceScalar(u8, name, '/', '.');
                const target: Target = .{ .name = name, .path = path, .choice = choice, .kind = .tests, .tests = tests };
                if (!choice.gate.selects) {
                    // Not by declaration: a build may give a name such as `engine` to another
                    // file than here, and then declarations that count would be missed.
                    try self.by_file.append(self.arena, target);
                    self.by_file.items[self.by_file.items.len - 1].kind = .part;
                    continue;
                }
                if (tests != 0) try self.by_declaration.append(self.arena, target);
                if (std.mem.endsWith(u8, path, "/src/freestanding.zig")) {
                    try self.by_file.append(self.arena, target);
                    self.by_file.items[self.by_file.items.len - 1].kind = .freestanding;
                }
            }
        }
        const order = struct {
            fn less(_: void, a: Target, b: Target) bool {
                return std.mem.lessThan(u8, a.path, b.path);
            }
        }.less;
        std.mem.sort(Target, self.by_declaration.items, {}, order);
        std.mem.sort(Target, self.by_file.items, {}, order);
    }

    /// Decides what follows from where a file is.
    fn placeChange(self: *Planner, path: []const u8) !void {
        // They hold every file and the package table to their rules.
        for (self.choices) |*choice| {
            if (std.mem.eql(u8, choice.gate.package, "reticle-release-gates")) choice.widen("it checks every file");
        }
        const choice = self.find(path) orelse {
            if (!isText(path)) self.widenAll(try std.fmt.allocPrint(self.arena, "{s} changed", .{path}));
            return;
        };
        if (isText(path)) return;
        choice.has_checks = true;
        const inner = path[choice.gate.package.len + 1 ..];
        if (std.mem.eql(u8, inner, "build.zig") or std.mem.eql(u8, inner, "build.zig.zon")) {
            try self.widenWithUsers(choice, try std.fmt.allocPrint(self.arena, "{s} changed", .{path}));
        } else if (!choice.gate.selects) {
            choice.widen(try std.fmt.allocPrint(self.arena, "{s} changed", .{path}));
        }
    }

    /// `choice` and all packages that build on it, however indirectly.
    fn widenWithUsers(self: *Planner, choice: *Choice, reason: []const u8) !void {
        for (self.choices, try self.usersOf(choice)) |*user, is_user| if (is_user) user.widen(reason);
    }

    /// For each choice, whether it is `choice` or builds on it.
    fn usersOf(self: *Planner, choice: *const Choice) ![]const bool {
        const seen = try self.arena.alloc(bool, self.choices.len);
        @memset(seen, false);
        var pending: std.ArrayList(*const Choice) = .empty;
        try pending.append(self.arena, choice);
        while (pending.pop()) |used| {
            for (self.choices, seen) |*user, *is_seen| {
                if (is_seen.* or (user != used and !try self.names(user, used.gate.package))) continue;
                is_seen.* = true;
                try pending.append(self.arena, user);
            }
        }
        return seen;
    }

    /// Whether a changed file is in the package of `choice` or in one that it builds on.
    fn buildsOnChange(self: *Planner, choice: *const Choice) !bool {
        for (self.tree.changed) |path| {
            const changed = self.find(path) orelse continue;
            for (self.choices, try self.usersOf(changed)) |*user, is_user| if (is_user and user == choice) return true;
        }
        return false;
    }

    /// Whether the build of `user` names `package`, for whatever reason.
    fn names(self: *Planner, user: *const Choice, package: []const u8) !bool {
        for ([_][]const u8{ "build.zig", "build.zig.zon" }) |file| {
            const path = try std.fmt.allocPrint(self.arena, "{s}/{s}", .{ user.gate.package, file });
            const text = self.tree.after.readFileAlloc(self.io, path, self.arena, .limited(1 << 20)) catch |err| switch (err) {
                error.FileNotFound => continue,
                else => |e| return e,
            };
            for ([_][]const u8{ "\"", "/" }) |end| {
                const wanted = try std.fmt.allocPrint(self.arena, "{s}{s}", .{ package, end });
                if (std.mem.indexOf(u8, text, wanted) != null) return true;
            }
        }
        return false;
    }

    fn hasChange(self: *Planner, choice: *const Choice) bool {
        for (self.tree.changed) |path| if (self.find(path) == choice) return true;
        return false;
    }

    fn compareAll(self: *Planner) !void {
        if (self.tree.changed.len == 0) return;
        for ([_]*std.ArrayList(Target){ &self.by_declaration, &self.by_file }) |targets| {
            var kept: usize = 0;
            for (targets.items) |target| {
                // It runs anyway, and no file in question is its own.
                if (target.choice.whole != null and !self.hasChange(target.choice)) continue;
                targets.items[kept] = target;
                kept += 1;
            }
            targets.shrinkRetainingCapacity(kept);
        }
        for ([_]affected_tests.Granularity{ .declaration, .file }) |granularity| {
            var rest = if (granularity == .file) self.by_file.items else self.by_declaration.items;
            while (rest.len != 0) {
                const count = @min(rest.len, affected_tests.MAX_TARGETS);
                try self.compare(rest[0..count], granularity, .before);
                try self.compare(rest[0..count], granularity, .after);
                rest = rest[count..];
            }
        }
    }

    /// Finds the digests in one tree. In the second one, they decide.
    fn compare(self: *Planner, targets: []Target, granularity: affected_tests.Granularity, side: enum { before, after }) !void {
        const root = if (side == .before) self.tree.before else self.tree.after;
        var graph: affected_tests.Graph = try .create(self.gpa, self.io, root);
        defer graph.destroy();
        graph.granularity = granularity;
        graph.is_threadsafe = true;
        for (targets) |target| graph.addTarget(target.name, target.path) catch |err| switch (err) {
            // It is new, or it is not in the tree before.
            error.EntryNotFound => {},
            else => |e| return e,
        };
        for (self.choices) |*choice| {
            const name = try self.arena.dupe(u8, choice.gate.lane());
            std.mem.replaceScalar(u8, name, '-', '_');
            try addModule(&graph, name, try std.fmt.allocPrint(self.arena, "{s}/src/root.zig", .{choice.gate.package}));
        }
        for (other_modules) |module| try addModule(&graph, module[0], module[1]);
        for (outside) |name| try graph.addLeafExternal(name);
        try graph.load();

        const plan = graph.makePlan(.{ .compiler = "", .platform = "" }, &self.no_passes(), true);
        for (targets) |*target| {
            const item = plan.find(target.name) orelse continue;
            const digest = item.digest;
            if (side == .before) {
                target.before = digest;
            } else if (item.unresolved_count != 0 and !(isComputedEmbed(item) and !try self.buildsOnChange(target.choice))) {
                try self.reach(target, try std.fmt.allocPrint(self.arena, "{s} uses {s}, which cannot be followed", .{ target.path, item.unresolved_name }));
            } else if (target.before == null or !std.mem.eql(u8, &target.before.?, &digest)) {
                try self.reach(target, try std.fmt.allocPrint(self.arena, "{s} builds on what changed", .{target.path}));
            }
        }
        // Not before all of the plan was read, whose marks it takes over.
        for (targets) |*target| {
            if (plan.find(target.name) == null) continue;
            graph.markReached(.{ .target = target.name });
            for (self.tree.changed) |path| {
                if (self.find(path) == target.choice and graph.isReached(path)) try self.known.put(self.arena, path, {});
            }
        }
    }

    /// Only that. The compiler finds such a file in the module of the code that embeds it,
    /// so in a package that the target builds on.
    fn isComputedEmbed(item: *const affected_tests.Item) bool {
        return item.unresolved_count == 1 and std.mem.eql(u8, item.unresolved_name, "@embedFile(computed)");
    }

    fn no_passes(self: *Planner) affected_tests.Cache {
        return .{ .gpa = self.gpa, .entries = &.{} };
    }

    fn reach(self: *Planner, target: *const Target, reason: []const u8) !void {
        switch (target.kind) {
            .part => target.choice.widen(reason),
            .freestanding => target.choice.has_checks = true,
            .tests => {
                try target.choice.files.append(self.arena, target.path);
                target.choice.chosen += target.tests;
            },
        }
    }

    /// Runs whole gates for files that no target uses, because a program may, or
    /// a test that opens them when it runs.
    fn followUnknown(self: *Planner) !void {
        for (self.tree.changed) |path| {
            const choice = self.find(path) orelse continue;
            if (isText(path) or self.known.contains(path)) continue;
            const reason = try std.fmt.allocPrint(self.arena, "no test is known to use {s}", .{path});
            if (std.mem.endsWith(u8, path, ".zig")) choice.widen(reason) else try self.widenWithUsers(choice, reason);
        }
    }
};

fn addModule(graph: *affected_tests.Graph, name: []const u8, path: []const u8) !void {
    graph.addModule(name, path) catch |err| switch (err) {
        // An import of it is unresolved then, or it is new.
        error.EntryNotFound => {},
        else => |e| return e,
    };
}

/// Files that only people, the forge and the release gates read. One that a test
/// embeds still counts for that test.
fn isText(path: []const u8) bool {
    for ([_][]const u8{ ".github/", ".githooks/" }) |dir| if (std.mem.startsWith(u8, path, dir)) return true;
    const name = std.fs.path.basenamePosix(path);
    return std.mem.endsWith(u8, name, ".md") or std.mem.startsWith(u8, name, "LICENSE") or
        std.mem.eql(u8, path, "non_zig_allow.zon") or std.mem.eql(u8, name, ".gitignore");
}

/// Named tests. The others only import files.
fn countTests(source: [:0]const u8) usize {
    var tokens: std.zig.Tokenizer = .init(source);
    var count: usize = 0;
    var after_test = false;
    while (true) {
        const token = tokens.next();
        if (after_test and (token.tag == .string_literal or token.tag == .identifier)) count += 1;
        after_test = token.tag == .keyword_test;
        if (token.tag == .eof) return count;
    }
}

/// What the names of the tests in `path` begin with, for `-Dtest-filter`.
pub fn filterOf(arena: Allocator, path: []const u8) ![]const u8 {
    const start = std.mem.indexOf(u8, path, "/src/").? + "/src/".len;
    const name = try std.fmt.allocPrint(arena, "{s}.", .{path[start .. path.len - ".zig".len]});
    std.mem.replaceScalar(u8, name, '/', '.');
    return name;
}
