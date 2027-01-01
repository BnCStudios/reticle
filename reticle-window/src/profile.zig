//! What stays when the browser is closed: the tabs, and what sites keep. Each file is written anew next to
//! the old one and then takes its place, so a crash leaves one of the two and never a part.
const std = @import("std");
const builtin = @import("builtin");
const storage = @import("storage");
const host = @import("host");

const lock_file = "lock";
/// So many files of each kind are kept because they could not be read.
pub const max_unreadable = 10;

const File = struct {
    name: []const u8,
    /// One that has so many bytes is not read, so none is written.
    max: usize,
    /// Of what is in it.
    hash: u64 = 0,
    /// It has something that nobody has read, so it may not be written over.
    is_unread: bool = false,
};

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

/// What `compat.zig` knows of sites, as origins.
pub const SavedSites = struct {
    version: u32 = 1,
    on: []const []const u8 = &.{},
    off: []const []const u8 = &.{},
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
    tabs: File = .{ .name = "session.json", .max = 8 << 20 },
    /// More than `storage` writes.
    store: File = .{ .name = "storage.bin", .max = 17 << 20 },
    /// More than `compat.zig` keeps.
    sites: File = .{ .name = "compat.json", .max = 2 << 20 },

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
        return self.readJson(Saved, &self.tabs, arena);
    }

    pub fn writeTabs(self: *Profile, saved: Saved) !void {
        return self.writeJson(&self.tabs, saved);
    }

    /// As `readTabs`, for the sites that get another name of the browser.
    pub fn readSites(self: *Profile, arena: std.mem.Allocator) !?SavedSites {
        return self.readJson(SavedSites, &self.sites, arena);
    }

    pub fn writeSites(self: *Profile, saved: SavedSites) !void {
        return self.writeJson(&self.sites, saved);
    }

    fn readJson(self: *Profile, comptime T: type, file: *File, arena: std.mem.Allocator) !?T {
        const bytes = try self.read(file, arena) orelse return null;
        const saved = std.json.parseFromSliceLeaky(T, arena, bytes, .{ .ignore_unknown_fields = true, .allocate = .alloc_always }) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            try self.setAside(file);
            return null;
        };
        file.is_unread = false;
        file.hash = std.hash.Wyhash.hash(0, bytes);
        return saved;
    }

    fn writeJson(self: *Profile, file: *File, saved: anytype) !void {
        const bytes = try std.json.Stringify.valueAlloc(self.gpa, saved, .{ .whitespace = .indent_2 });
        defer self.gpa.free(bytes);
        try self.write(file, bytes);
    }

    /// Gives `context` the cookies and storage of the last time. No page may use it yet.
    pub fn readStore(self: *Profile, context: *host.Context) !void {
        const bytes = try self.read(&self.store, self.gpa) orelse return;
        defer self.gpa.free(bytes);
        var snapshot = storage.ProfileSnapshot.deserialize(self.gpa, bytes, .{}, .{}) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return self.setAside(&self.store);
        };
        std.mem.swap(storage.CookieJar, &snapshot.cookies, &context.cookies);
        std.mem.swap(storage.StorageManager, &snapshot.storage, &context.storage);
        snapshot.deinit();
        self.store.is_unread = false;
        self.store.hash = std.hash.Wyhash.hash(0, bytes);
    }

    /// Cookies without a date end with the browser, so they are left out.
    pub fn writeStore(self: *Profile, context: *const host.Context) !void {
        // It only looks at them, and is not freed.
        const snapshot: storage.ProfileSnapshot = .{ .allocator = self.gpa, .cookies = context.cookies, .storage = context.storage };
        const bytes = try snapshot.serialize(self.gpa);
        defer self.gpa.free(bytes);
        try self.write(&self.store, bytes);
    }

    /// The file is unread until the caller has made sense of it.
    fn read(self: *Profile, file: *File, gpa: std.mem.Allocator) !?[]u8 {
        file.is_unread = true;
        return self.dir.readFileAlloc(self.io, file.name, gpa, .limited(file.max)) catch |err| switch (err) {
            error.FileNotFound => {
                file.is_unread = false;
                return null;
            },
            error.StreamTooLong => {
                try self.setAside(file);
                return null;
            },
            else => err,
        };
    }

    /// Nothing that cannot be read is written over: it may be worth something to its user. That goes for
    /// those that were put aside before, too.
    fn setAside(self: *Profile, file: *File) !void {
        for (1..max_unreadable + 1) |i| {
            var buffer: [64]u8 = undefined;
            const other = (if (i == 1)
                std.fmt.bufPrint(&buffer, "{s}.unreadable", .{file.name})
            else
                std.fmt.bufPrint(&buffer, "{s}.unreadable-{d}", .{ file.name, i })) catch unreachable;
            if (self.dir.access(self.io, other, .{})) continue else |err| if (err != error.FileNotFound) return err;
            self.dir.rename(file.name, self.dir, other, self.io) catch |err| if (err != error.FileNotFound) return err;
            file.is_unread = false;
            file.hash = 0;
            return;
        }
        return error.TooManyUnreadableFiles;
    }

    /// Leaves the old file where it is when the new one could not be read again.
    fn write(self: *Profile, file: *File, bytes: []const u8) !void {
        if (bytes.len >= file.max) return error.ProfileTooLarge;
        if (file.is_unread) try self.setAside(file);
        const new_hash = std.hash.Wyhash.hash(0, bytes);
        if (new_hash == file.hash) return;
        var atomic = try self.dir.createFileAtomic(self.io, file.name, .{ .replace = true, .permissions = private(false) });
        defer atomic.deinit(self.io);
        try atomic.file.writeStreamingAll(self.io, bytes);
        // Before the new name is on the disk, all that it stands for has to be.
        try atomic.file.sync(self.io);
        try atomic.replace(self.io);
        file.hash = new_hash;
    }
};

/// For nobody but this user. Windows gives what is below its directory of each user such rights.
fn private(comptime is_directory: bool) std.Io.File.Permissions {
    if (builtin.os.tag == .windows) return if (is_directory) .default_dir else .default_file;
    return .fromMode(if (is_directory) 0o700 else 0o600);
}
