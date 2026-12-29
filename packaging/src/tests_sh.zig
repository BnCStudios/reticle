//! install.sh on Linux and macOS.

const std = @import("std");
const Place = @import("place.zig").Place;
const release = @import("release.zig");

const io = std.testing.io;

/// Installs a release into a folder that has an older program.
fn install(defect: release.Defect, options: []const []const u8, code: u8, says: []const u8) !void {
    var published: release.Release = undefined;
    try published.start(defect);
    defer published.stop();
    var place: Place = undefined;
    try place.init();
    defer place.deinit();
    try place.putOld("a b/bin");
    const argv = try std.mem.concat(place.arena.allocator(), []const u8, &.{
        &.{ "sh", "install.sh", "--from", published.url, "--dir", try place.join("a b/bin") }, options,
    });
    try place.expect(argv, code, says);
    if (code == 0) try place.expectInstalled("a b/bin") else try place.expectOld("a b/bin");
}

test "install.sh replaces the program with the one of the release" {
    try install(.none, &.{}, 0, "Downloading reticle " ++ release.version ++ " for " ++ release.target);
    try install(.none, &.{ "--version", "v" ++ release.version }, 0, "is not in PATH");
}

test "install.sh leaves everything as it was when something is wrong" {
    try install(.wrong_sum, &.{}, 1, "the SHA-256 of " ++ release.archive_name ++ " is wrong");
    try install(.no_program, &.{}, 1, "cannot unpack");
    try install(.empty, &.{}, 1, "or the repository is private");
    try install(.none, &.{ "--version", "9.8" }, 1, "names no archive of 9.8 for");
    try install(.none, &.{ "--version", "../9" }, 1, "not a version");
    try install(.none, &.{"--sudo"}, 1, "unknown option: --sudo");
    try install(.none, &.{"--version"}, 1, "--version needs a value");
}

test "install.sh speaks plain HTTP only with this machine" {
    var place: Place = undefined;
    try place.init();
    defer place.deinit();
    for ([_][]const u8{ "http://192.0.2.1", "http://127.0.0.1.example", "ftp://127.0.0.1/" }) |url| {
        try place.expect(&.{ "sh", "install.sh", "--from", url, "--dir", try place.join("bin") }, 1, "--from needs an https address");
    }
    // What stands before the @ is no host.
    for ([_][]const u8{ "http://localhost:x@192.0.2.1/", "http://127.0.0.1:1@192.0.2.1", "https://localhost@192.0.2.1/" }) |url| {
        try place.expect(&.{ "sh", "install.sh", "--from", url, "--dir", try place.join("bin") }, 1, "--from must not have a user name");
    }
    // Nothing listens there.
    try place.expect(&.{ "sh", "install.sh", "--from", "http://127.0.0.1:1", "--dir", try place.join("bin") }, 1, "cannot download http://127.0.0.1:1/SHA256SUMS");
    try place.expectFiles("bin", &.{});
    try place.expect(&.{ "sh", "install.sh", "--from", "http://127.0.0.1:1", "--dir", "/dev/null/bin" }, 1, "cannot make /dev/null/bin");
}

test "install.sh does nothing when it arrives in part" {
    var place: Place = undefined;
    try place.init();
    defer place.deinit();
    const arena = place.arena.allocator();
    const script = try std.Io.Dir.cwd().readFileAlloc(io, "install.sh", arena, .unlimited);
    const end = std.mem.findLast(u8, script, "\nmain ").?;
    const result = try place.run(&.{ "sh", "-c", script[0..end], "sh", "--dir", try place.join("bin") });
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try std.testing.expectEqualStrings("", result.stderr);
    try place.expectFiles(".", &.{});
}

test "install.sh with curl and shasum" {
    try installWith(&.{ "curl", "shasum" });
}

test "install.sh with wget and sha256sum" {
    try installWith(&.{ "wget", "sha256sum" });
}

/// With a PATH that has only what every system has, and `extra`. A machine without `extra` skips the test.
fn installWith(extra: []const []const u8) !void {
    var published: release.Release = undefined;
    try published.start(.none);
    defer published.stop();
    var place: Place = undefined;
    try place.init();
    defer place.deinit();
    const arena = place.arena.allocator();
    const always = [_][]const u8{ "sh", "awk", "cat", "chmod", "gzip", "mkdir", "mktemp", "mv", "rm", "sed", "tail", "tar", "uname" };
    try place.tmp.dir.createDirPath(io, "tools");
    for (try std.mem.concat(arena, []const u8, &.{ &always, extra })) |name| {
        const found = try place.run(&.{ "sh", "-c", "command -v \"$0\"", name });
        const path = std.mem.trimEnd(u8, found.stdout, "\n");
        if (path.len == 0) return error.SkipZigTest;
        try place.tmp.dir.symLink(io, path, try std.fs.path.join(arena, &.{ "tools", name }), .{});
    }
    try place.environment.put("PATH", try place.join("tools"));
    const dir = try place.join("bin");
    try place.expect(&.{ "sh", "install.sh", "--from", published.url, "--dir", dir }, 0, "Installed");
    try place.expectInstalled("bin");
    try place.expect(&.{ "sh", "install.sh", "--from", try std.mem.concat(arena, u8, &.{ published.url, "/none" }), "--dir", dir }, 1, "(404)");
    try place.expectInstalled("bin");
}
