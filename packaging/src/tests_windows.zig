//! install.ps1 with the PowerShell that every Windows has.

const std = @import("std");
const Place = @import("place.zig").Place;
const release = @import("release.zig");

const powershell = [_][]const u8{ "powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass" };

/// Installs a release into a folder that has an older program.
fn install(defect: release.Defect, options: []const []const u8, code: u8, says: []const u8) !void {
    var published: release.Release = undefined;
    try published.start(defect);
    defer published.stop();
    var place: Place = undefined;
    try place.init();
    defer place.deinit();
    try place.putOld("a b\\bin");
    const argv = try std.mem.concat(place.arena.allocator(), []const u8, &.{
        &powershell, &.{ "-File", "install.ps1", "-From", published.url, "-Dir", try place.join("a b\\bin") }, options,
    });
    try place.expect(argv, code, says);
    if (code == 0) try place.expectInstalled("a b\\bin") else try place.expectOld("a b\\bin");
}

test "install.ps1 replaces the program with the one of the release" {
    try install(.none, &.{}, 0, "Downloading reticle " ++ release.version ++ " for " ++ release.target);
    try install(.none, &.{ "-Version", "v" ++ release.version }, 0, "is not in PATH");
}

test "install.ps1 leaves everything as it was when something is wrong" {
    try install(.wrong_sum, &.{}, 1, "the SHA-256 of " ++ release.archive_name ++ " is wrong");
    try install(.no_program, &.{}, 1, "cannot unpack");
    try install(.empty, &.{}, 1, "or the repository is private");
    try install(.none, &.{ "-Version", "9.8" }, 1, "names no archive of 9.8 for");
    try install(.none, &.{ "-Version", "../9" }, 1, "not a version");
}

test "install.ps1 speaks plain HTTP only with this machine" {
    var place: Place = undefined;
    try place.init();
    defer place.deinit();
    for ([_][]const u8{ "http://192.0.2.1", "http://127.0.0.1.example" }) |url| {
        try place.expect(&(powershell ++ .{ "-File", "install.ps1", "-From", url, "-Dir", try place.join("bin") }), 1, "-From needs an https address");
    }
    // What stands before the @ is no host.
    for ([_][]const u8{ "http://localhost:x@192.0.2.1/", "http://127.0.0.1:1@192.0.2.1" }) |url| {
        try place.expect(&(powershell ++ .{ "-File", "install.ps1", "-From", url, "-Dir", try place.join("bin") }), 1, "-From must not have a user name");
    }
    try place.expectFiles(".", &.{});
    // Nothing listens there.
    try place.expect(&(powershell ++ .{ "-File", "install.ps1", "-From", "http://127.0.0.1:1", "-Dir", try place.join("bin") }), 1, "cannot download http://127.0.0.1:1/SHA256SUMS");
    try place.expectFiles("bin", &.{});
}

test "install.ps1 as text, the way `irm | iex` runs it, keeps the session" {
    var published: release.Release = undefined;
    try published.start(.none);
    defer published.stop();
    var place: Place = undefined;
    try place.init();
    defer place.deinit();
    const arena = place.arena.allocator();
    const dir = try place.join("bin");
    const command = try std.fmt.allocPrint(arena, "$text = [IO.File]::ReadAllText('install.ps1'); " ++
        "try {{ & ([scriptblock]::Create($text)) -From 'http://192.0.2.1' }} catch {{ 'caught' }}; " ++
        "$env:LOCALAPPDATA = '{s}'; & ([scriptblock]::Create($text)) -From '{s}' -Dir '{s}'; \"after $ErrorActionPreference\"", .{ place.path, published.url, dir });
    try place.expect(&(powershell ++ .{ "-Command", command }), 0, "afterContinue");
    try place.expectInstalled("bin");
}
