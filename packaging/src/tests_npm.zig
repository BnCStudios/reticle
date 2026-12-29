//! The package for npm, with the Node of this machine. Without one, these tests are skipped.

const std = @import("std");
const Place = @import("place.zig").Place;
const release = @import("release.zig");

const io = std.testing.io;
const testing = std.testing;

const Package = struct {
    published: release.Release,
    place: Place,

    /// As a release has it: with its version and SHA256SUMS.
    fn init(self: *Package, defect: release.Defect) !void {
        try self.published.start(defect);
        errdefer self.published.stop();
        try self.place.init();
        errdefer self.place.deinit();
        const arena = self.place.arena.allocator();
        const node = self.place.run(&.{ "node", "--version" }) catch |err| return if (err == error.FileNotFound) error.SkipZigTest else err;
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, node.term);

        const dir = self.place.tmp.dir;
        const cwd = std.Io.Dir.cwd();
        try dir.createDirPath(io, "package");
        try dir.writeFile(io, .{ .sub_path = "package/reticle.js", .data = try cwd.readFileAlloc(io, "npm/reticle.js", arena, .unlimited) });
        const manifest = try cwd.readFileAlloc(io, "npm/package.json", arena, .unlimited);
        try dir.writeFile(io, .{ .sub_path = "package/package.json", .data = try std.mem.replaceOwned(u8, arena, manifest, "0.0.0", release.version) });
        try dir.writeFile(io, .{ .sub_path = "package/SHA256SUMS", .data = self.published.sums });
        const environment = &self.place.environment;
        try environment.put("RETICLE_DOWNLOAD_URL", self.published.url);
        try environment.put("HOME", self.place.path);
        try environment.put("LOCALAPPDATA", self.place.path);
        _ = environment.swapRemove("XDG_CACHE_HOME");
    }

    fn deinit(self: *Package) void {
        self.place.deinit();
        self.published.stop();
    }

    fn fails(self: *Package, says: []const u8) !void {
        try self.place.expect(&.{ "node", try self.place.join("package/reticle.js"), "version" }, 1, says);
        try self.place.expectFiles(".", &.{"package"});
    }
};

test "the npm package runs the program and downloads it once" {
    var package: Package = undefined;
    try package.init(.none);
    defer package.deinit();
    const script = try package.place.join("package/reticle.js");
    for ([_][]const u8{ "reticle: downloading " ++ release.archive_name ++ "\n", "" }) |notes| {
        var child = try std.process.spawn(io, .{
            .argv = &.{ "node", script, "mcp", "a \"b\" $c" },
            .environ_map = &package.place.environment,
            .stdin = .pipe,
            .stdout = .pipe,
            .stderr = .pipe,
        });
        defer child.kill(io);
        try child.stdin.?.writeStreamingAll(io, "{\"id\":1}");
        child.stdin.?.close(io);
        child.stdin = null;
        const arena = package.place.arena.allocator();
        var out = child.stdout.?.readerStreaming(io, &.{});
        var err = child.stderr.?.readerStreaming(io, &.{});
        try testing.expectEqualStrings("[mcp][a \"b\" $c]{\"id\":1}", try out.interface.allocRemaining(arena, .unlimited));
        try testing.expectEqualStrings(notes, try err.interface.allocRemaining(arena, .unlimited));
        try testing.expectEqual(std.process.Child.Term{ .exited = 7 }, try child.wait(io));
        try testing.expectEqual(1, package.published.server.count());
    }
}

test "the npm package runs nothing that is not the release" {
    for ([_]struct { release.Defect, []const u8 }{
        .{ .wrong_sum, "is wrong; nothing was run" },
        .{ .no_program, "the archive holds no program" },
        .{ .empty, "or the repository is private" },
    }) |case| {
        var package: Package = undefined;
        try package.init(case[0]);
        defer package.deinit();
        try package.fails(case[1]);
    }
    var package: Package = undefined;
    try package.init(.none);
    defer package.deinit();
    try package.place.tmp.dir.writeFile(io, .{ .sub_path = "package/SHA256SUMS", .data = "" });
    try package.fails("SHA256SUMS does not name");
    try package.place.tmp.dir.deleteFile(io, "package/SHA256SUMS");
    try package.fails("does not come from a release");
    try testing.expectEqual(0, package.published.server.count());
}

test "the npm package speaks plain HTTP only with this machine" {
    var package: Package = undefined;
    try package.init(.none);
    defer package.deinit();
    for ([_]struct { []const u8, []const u8 }{
        .{ "http://192.0.2.1", "needs an https address" },
        .{ "http://127.0.0.1.example", "needs an https address" },
        .{ "http://localhost:x@192.0.2.1/", "must not have a user name" },
        .{ "https://localhost@192.0.2.1/", "must not have a user name" },
    }) |case| {
        try package.place.environment.put("RETICLE_DOWNLOAD_URL", case[0]);
        try package.fails(case[1]);
    }
}
