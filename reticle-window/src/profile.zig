//! What stays when the browser is closed: the tabs, and what sites keep. Each file is written anew next to
//! the old one and then takes its place, so a crash leaves one of the two and never a part.
const std = @import("std");
const builtin = @import("builtin");
const storage = @import("storage");
const host = @import("host");

const tabs_file = "session.json";
const store_file = "storage.bin";
const lock_file = "lock";
const max_tabs_bytes = 8 << 20;
/// More than `storage` writes.
const max_store_bytes = 17 << 20;

pub const SavedTab = struct {
    url: []const u8,
    title: []const u8 = "",
    zoom: f32 = 1,
};

pub const Saved = struct {
    version: u32 = 1,
    active: usize = 0,
    tabs: []const SavedTab = &.{},
};

/// Where the profile of this user is. The caller frees it.
pub fn directory(gpa: std.mem.Allocator, os: std.Target.Os.Tag, env: *const std.process.Environ.Map) ![]u8 {
    switch (os) {
        .windows => return joined(gpa, '\\', &.{ set(env, "LOCALAPPDATA") orelse return error.NoHome, "Reticle" }),
        .macos => return joined(gpa, '/', &.{ set(env, "HOME") orelse return error.NoHome, "Library/Application Support/Reticle" }),
        else => {
            // The specification says to ignore paths that are not absolute.
            if (set(env, "XDG_CONFIG_HOME")) |base| if (base[0] == '/') return joined(gpa, '/', &.{ base, "reticle" });
            return joined(gpa, '/', &.{ set(env, "HOME") orelse return error.NoHome, ".config/reticle" });
        },
    }
}

/// Where this user keeps files from the internet, or null. The caller frees it.
pub fn downloads(gpa: std.mem.Allocator, os: std.Target.Os.Tag, env: *const std.process.Environ.Map) error{OutOfMemory}!?[]u8 {
    if (os == .windows) return try joined(gpa, '\\', &.{ set(env, "USERPROFILE") orelse return null, "Downloads" });
    if (os != .macos) if (set(env, "XDG_DOWNLOAD_DIR")) |folder| if (folder[0] == '/') return try gpa.dupe(u8, folder);
    return try joined(gpa, '/', &.{ set(env, "HOME") orelse return null, "Downloads" });
}

fn joined(gpa: std.mem.Allocator, separator: u8, parts: []const []const u8) error{OutOfMemory}![]u8 {
    return std.mem.concat(gpa, u8, &.{ std.mem.trimEnd(u8, parts[0], &.{separator}), &.{separator}, parts[1] });
}

fn set(env: *const std.process.Environ.Map, name: []const u8) ?[]const u8 {
    const value = env.get(name) orelse return null;
    return if (value.len == 0) null else value;
}

pub const Profile = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    dir: std.Io.Dir,
    /// Held as long as the browser runs.
    lock: std.Io.File,
    /// Of what is in the file.
    tabs_hash: u64 = 0,
    store_hash: u64 = 0,

    /// Fails with `ProfileInUse` while another browser has it.
    pub fn open(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Profile {
        var dir = try std.Io.Dir.cwd().createDirPathOpen(io, path, .{ .permissions = private(true) });
        errdefer dir.close(io);
        const lock = dir.createFile(io, lock_file, .{ .truncate = false, .lock = .exclusive, .lock_nonblocking = true, .permissions = private(false) }) catch |err|
            return if (err == error.WouldBlock) error.ProfileInUse else err;
        return .{ .gpa = gpa, .io = io, .dir = dir, .lock = lock };
    }

    pub fn close(self: *Profile) void {
        self.lock.close(self.io);
        self.dir.close(self.io);
        self.* = undefined;
    }

    /// The tabs of the last time, in `arena`. Null when there are none or the file makes no sense.
    pub fn readTabs(self: *Profile, arena: std.mem.Allocator) !?Saved {
        const bytes = try self.read(tabs_file, arena, max_tabs_bytes) orelse return null;
        const saved = std.json.parseFromSliceLeaky(Saved, arena, bytes, .{ .ignore_unknown_fields = true, .allocate = .alloc_always }) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            self.setAside(tabs_file);
            return null;
        };
        self.tabs_hash = std.hash.Wyhash.hash(0, bytes);
        return saved;
    }

    pub fn writeTabs(self: *Profile, saved: Saved) !void {
        const bytes = try std.json.Stringify.valueAlloc(self.gpa, saved, .{ .whitespace = .indent_2 });
        defer self.gpa.free(bytes);
        try self.write(tabs_file, bytes, &self.tabs_hash);
    }

    /// Gives `context` the cookies and storage of the last time. No page may use it yet.
    pub fn readStore(self: *Profile, context: *host.Context) !void {
        const bytes = try self.read(store_file, self.gpa, max_store_bytes) orelse return;
        defer self.gpa.free(bytes);
        var snapshot = storage.ProfileSnapshot.deserialize(self.gpa, bytes, .{}, .{}) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return self.setAside(store_file);
        };
        std.mem.swap(storage.CookieJar, &snapshot.cookies, &context.cookies);
        std.mem.swap(storage.StorageManager, &snapshot.storage, &context.storage);
        snapshot.deinit();
        self.store_hash = std.hash.Wyhash.hash(0, bytes);
    }

    /// Cookies without a date end with the browser, so they are left out.
    pub fn writeStore(self: *Profile, context: *const host.Context) !void {
        // It only looks at them, and is not freed.
        const snapshot: storage.ProfileSnapshot = .{ .allocator = self.gpa, .cookies = context.cookies, .storage = context.storage };
        const bytes = try snapshot.serialize(self.gpa);
        defer self.gpa.free(bytes);
        try self.write(store_file, bytes, &self.store_hash);
    }

    fn read(self: *Profile, name: []const u8, gpa: std.mem.Allocator, max: usize) !?[]u8 {
        return self.dir.readFileAlloc(self.io, name, gpa, .limited(max)) catch |err| switch (err) {
            error.FileNotFound => null,
            error.StreamTooLong => {
                self.setAside(name);
                return null;
            },
            else => err,
        };
    }

    /// Nothing that cannot be read is written over: it may be worth something to its user.
    fn setAside(self: *Profile, name: []const u8) void {
        var buffer: [64]u8 = undefined;
        const other = std.fmt.bufPrint(&buffer, "{s}.unreadable", .{name}) catch unreachable;
        self.dir.rename(name, self.dir, other, self.io) catch {};
    }

    fn write(self: *Profile, name: []const u8, bytes: []const u8, hash: *u64) !void {
        const new_hash = std.hash.Wyhash.hash(0, bytes);
        if (new_hash == hash.*) return;
        var atomic = try self.dir.createFileAtomic(self.io, name, .{ .replace = true, .permissions = private(false) });
        defer atomic.deinit(self.io);
        try atomic.file.writeStreamingAll(self.io, bytes);
        // Before the new name is on the disk, all that it stands for has to be.
        try atomic.file.sync(self.io);
        try atomic.replace(self.io);
        hash.* = new_hash;
    }
};

/// For nobody but this user. Windows gives what is below its directory of each user such rights.
fn private(comptime is_directory: bool) std.Io.File.Permissions {
    if (builtin.os.tag == .windows) return if (is_directory) .default_dir else .default_file;
    return .fromMode(if (is_directory) 0o700 else 0o600);
}
