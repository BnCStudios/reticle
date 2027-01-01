//! What is kept from one time to the next.
const std = @import("std");
const session_mod = @import("session");
const profile_mod = session_mod.profile;
const Profile = profile_mod.Profile;

const testing = std.testing;
const io = testing.io;

const Place = struct {
    tmp: std.testing.TmpDir,
    path: []u8,

    fn make() !Place {
        var tmp = testing.tmpDir(.{});
        errdefer tmp.cleanup();
        const root = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
        defer testing.allocator.free(root);
        return .{ .tmp = tmp, .path = try std.fs.path.join(testing.allocator, &.{ root, "deep", "profile" }) };
    }

    fn remove(self: *Place) void {
        testing.allocator.free(self.path);
        self.tmp.cleanup();
    }

    fn open(self: *const Place) !Profile {
        return .open(testing.allocator, io, self.path);
    }

    fn names(self: *const Place, arena: std.mem.Allocator) ![]const u8 {
        var dir = try std.Io.Dir.cwd().openDir(io, self.path, .{ .iterate = true });
        defer dir.close(io);
        var list: std.ArrayList([]const u8) = .empty;
        var walk = dir.iterate();
        while (try walk.next(io)) |entry| try list.append(arena, try arena.dupe(u8, entry.name));
        std.mem.sort([]const u8, list.items, {}, struct {
            fn less(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.lessThan(u8, a, b);
            }
        }.less);
        return std.mem.join(arena, " ", list.items);
    }
};

const two_tabs: profile_mod.Saved = .{ .active = 1, .tabs = &.{
    .{ .url = "https://a.example/?q=\"1\"", .title = "Café „A“" },
    .{ .url = "about:newtab", .zoom = 1.25 },
} };

test "tabs come back as they were" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var place: Place = try .make();
    defer place.remove();
    {
        var profile = try place.open();
        defer profile.close();
        try testing.expectEqual(null, try profile.readTabs(arena.allocator()));
        try profile.writeTabs(.{ .tabs = &.{.{ .url = "https://old.example/" }} });
        try profile.writeTabs(two_tabs);
    }
    var profile = try place.open();
    defer profile.close();
    try testing.expectEqualDeep(two_tabs, (try profile.readTabs(arena.allocator())).?);
    // Nothing is left of the way there.
    try testing.expectEqualStrings("lock session.json", try place.names(arena.allocator()));
}

test "a crash while tabs are written leaves the old ones" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var place: Place = try .make();
    defer place.remove();
    {
        var profile = try place.open();
        defer profile.close();
        try profile.writeTabs(two_tabs);
        // As far as a writer comes that ends before its file takes the place of the old one.
        var atomic = try profile.dir.createFileAtomic(io, "session.json", .{ .replace = true });
        defer atomic.deinit(io);
        try atomic.file.writeStreamingAll(io, "{\"version\":1,\"act");
    }
    var profile = try place.open();
    defer profile.close();
    try testing.expectEqualDeep(two_tabs, (try profile.readTabs(arena.allocator())).?);
}

test "a file that makes no sense is put aside and not written over" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var place: Place = try .make();
    defer place.remove();
    var profile = try place.open();
    defer profile.close();
    for ([_][]const u8{ "session.json", "storage.bin" }) |name| try profile.dir.writeFile(io, .{ .sub_path = name, .data = "{\"tabs\":[{\"url\":" });
    try testing.expectEqual(null, try profile.readTabs(arena.allocator()));
    const network: *session_mod.Network = try .create(testing.allocator, io, .{});
    defer network.destroy();
    try profile.readStore(&network.context);
    try profile.writeTabs(two_tabs);
    try testing.expectEqualStrings("lock session.json session.json.unreadable storage.bin.unreadable", try place.names(arena.allocator()));
    try testing.expectEqualDeep(two_tabs, (try profile.readTabs(arena.allocator())).?);
}

test "a file that could not be read again does not take the place of the last good one" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var place: Place = try .make();
    defer place.remove();
    var profile = try place.open();
    defer profile.close();
    try profile.writeTabs(two_tabs);
    const title = try arena.allocator().alloc(u8, profile.tabs.max);
    @memset(title, 'x');
    try testing.expectError(error.ProfileTooLarge, profile.writeTabs(.{ .tabs = &.{.{ .url = "https://a.example/", .title = title }} }));
    try testing.expectEqualDeep(two_tabs, (try profile.readTabs(arena.allocator())).?);

    // The largest one that is written is read, and one byte more is not written.
    const around = (try std.json.Stringify.valueAlloc(arena.allocator(), profile_mod.Saved{ .tabs = &.{.{ .url = "u" }} }, .{ .whitespace = .indent_2 })).len;
    const largest: profile_mod.Saved = .{ .tabs = &.{.{ .url = "u", .title = title[0 .. profile.tabs.max - 1 - around] }} };
    try profile.writeTabs(largest);
    try testing.expectEqualDeep(largest, (try profile.readTabs(arena.allocator())).?);
    try testing.expectError(error.ProfileTooLarge, profile.writeTabs(.{ .tabs = &.{.{ .url = "u", .title = title[0 .. profile.tabs.max - around] }} }));
    try testing.expectEqualStrings("lock session.json", try place.names(arena.allocator()));
}

test "a file that was not read is not written over until it is out of the way" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var place: Place = try .make();
    defer place.remove();
    var profile = try place.open();
    defer profile.close();
    const lost = "{\"tabs\":[{\"url\":";
    try profile.dir.writeFile(io, .{ .sub_path = "session.json", .data = lost });
    // No name is left for it.
    for (1..profile_mod.max_unreadable + 1) |i| {
        var buffer: [64]u8 = undefined;
        const name = if (i == 1) "session.json.unreadable" else try std.fmt.bufPrint(&buffer, "session.json.unreadable-{d}", .{i});
        try profile.dir.writeFile(io, .{ .sub_path = name, .data = "older" });
    }
    try testing.expectError(error.TooManyUnreadableFiles, profile.readTabs(arena.allocator()));
    for (0..2) |_| try testing.expectError(error.TooManyUnreadableFiles, profile.writeTabs(two_tabs));
    try testing.expectEqualStrings(lost, try profile.dir.readFileAlloc(io, "session.json", arena.allocator(), .limited(100)));
    // The other file has nothing to do with it.
    const network: *session_mod.Network = try .create(testing.allocator, io, .{});
    defer network.destroy();
    try profile.readStore(&network.context);
    try profile.writeStore(&network.context);
    try profile.dir.access(io, "storage.bin", .{});

    try profile.dir.deleteFile(io, "session.json.unreadable-3");
    try profile.writeTabs(two_tabs);
    try testing.expectEqualStrings(lost, try profile.dir.readFileAlloc(io, "session.json.unreadable-3", arena.allocator(), .limited(100)));
    try testing.expectEqualStrings("older", try profile.dir.readFileAlloc(io, "session.json.unreadable", arena.allocator(), .limited(100)));
    try testing.expectEqualDeep(two_tabs, (try profile.readTabs(arena.allocator())).?);
}

test "what cannot even be opened as a file is kept as well" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var place: Place = try .make();
    defer place.remove();
    var profile = try place.open();
    defer profile.close();
    try profile.dir.createDir(io, "session.json", .default_dir);
    try testing.expectError(error.IsDir, profile.readTabs(arena.allocator()));
    try profile.writeTabs(two_tabs);
    try testing.expectEqualStrings("lock session.json session.json.unreadable", try place.names(arena.allocator()));
    try testing.expectEqualDeep(two_tabs, (try profile.readTabs(arena.allocator())).?);
}

test "sites in compat mode come back, and so do those that a person took out" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var place: Place = try .make();
    defer place.remove();
    {
        var compat: session_mod.compat.Compat = .{ .gpa = testing.allocator };
        defer compat.deinit();
        try compat.set("https://on.example/a", true);
        try compat.set("https://off.example/b", false);
        try testing.expect(compat.has_news);
        var profile = try place.open();
        defer profile.close();
        try compat.save(&profile);
        try testing.expect(!compat.has_news);
    }
    try testing.expectEqualStrings("compat.json lock", try place.names(arena.allocator()));
    var compat: session_mod.compat.Compat = .{ .gpa = testing.allocator };
    defer compat.deinit();
    var profile = try place.open();
    defer profile.close();
    try compat.restore(&profile);
    try testing.expect(!compat.has_news);
    try testing.expectEqual(.on, compat.look("https://on.example/"));
    try testing.expectEqual(.off, compat.look("https://off.example/"));
    try testing.expect(!compat.sites.get("https://off.example").?);

    try profile.dir.writeFile(io, .{ .sub_path = "compat.json", .data = "{\"on\":[" });
    try compat.restore(&profile);
    try testing.expectEqual(2, compat.sites.count());
    try testing.expectEqualStrings("compat.json.unreadable lock", try place.names(arena.allocator()));
}

test "cookies with a date and storage come back" {
    var place: Place = try .make();
    defer place.remove();
    {
        const network: *session_mod.Network = try .create(testing.allocator, io, .{});
        defer network.destroy();
        const cookies = &network.context.cookies;
        _ = try cookies.setCookieFrom("https://a.example/", "kept=1; Max-Age=86400", 1_700_000_000, .{ .is_http_api = true, .is_same_site = true });
        _ = try cookies.setCookieFrom("https://a.example/", "gone=1", 1_700_000_000, .{ .is_http_api = true, .is_same_site = true });
        var profile = try place.open();
        defer profile.close();
        try profile.writeStore(&network.context);
        try testing.expectEqual(2, cookies.cookies.items.len);
    }
    const network: *session_mod.Network = try .create(testing.allocator, io, .{});
    defer network.destroy();
    var profile = try place.open();
    defer profile.close();
    try profile.readStore(&network.context);
    const cookies = network.context.cookies.cookies.items;
    try testing.expectEqual(1, cookies.len);
    try testing.expectEqualStrings("kept", cookies[0].name);
}

test "one browser at a time has a profile" {
    var place: Place = try .make();
    defer place.remove();
    var first = try place.open();
    try testing.expectError(error.ProfileInUse, place.open());
    first.close();
    var second = try place.open();
    second.close();
}

test "each system has its own place for the profile" {
    var env: std.process.Environ.Map = .init(testing.allocator);
    defer env.deinit();
    try testing.expectError(error.NoHome, profile_mod.directory(testing.allocator, .linux, &env));
    try testing.expectError(error.NoHome, profile_mod.directory(testing.allocator, .windows, &env));
    try env.put("HOME", "/home/me/");
    try env.put("LOCALAPPDATA", "C:\\Users\\me\\AppData\\Local");
    const Case = struct { std.Target.Os.Tag, []const u8 };
    for ([_]Case{
        .{ .linux, "/home/me/.config/reticle" },
        .{ .macos, "/home/me/Library/Application Support/Reticle" },
        .{ .windows, "C:\\Users\\me\\AppData\\Local\\Reticle" },
    }) |case| try expectDirectory(case[1], case[0], &env);
    try env.put("XDG_CONFIG_HOME", "relative");
    try expectDirectory("/home/me/.config/reticle", .linux, &env);
    try env.put("XDG_CONFIG_HOME", "/cfg");
    try expectDirectory("/cfg/reticle", .linux, &env);
    try expectDirectory("/home/me/Library/Application Support/Reticle", .macos, &env);
}

fn expectDirectory(wanted: []const u8, os: std.Target.Os.Tag, env: *const std.process.Environ.Map) !void {
    const got = try profile_mod.directory(testing.allocator, os, env);
    defer testing.allocator.free(got);
    try testing.expectEqualStrings(wanted, got);
}
