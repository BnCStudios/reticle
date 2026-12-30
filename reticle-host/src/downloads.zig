//! What pages send to the disk. A download begins with the request of a page and belongs to the browser
//! context from then on: the page may go to another document or close.
//!
//! Files come only into the folder that the client of the browser names, as new ones. Until then everything
//! that a page sends is refused.

const std = @import("std");
const names = @import("download_names.zig");
const Job = @import("traffic.zig").Job;

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// So many of one context at a time.
const max_open = 64;
/// Of one file.
pub const max_bytes = 8 << 30;
/// How long one may take, and how long its server may say nothing.
pub const max_ms = 12 * std.time.ms_per_hour;

/// Between two events of one that goes on.
const pause_ms = 200;
const max_same_names = 1000;

pub const Id = [32]u8;

pub const Behavior = enum { deny, allow, allow_and_name };

pub const State = enum { in_progress, completed, canceled };

/// The texts are gone after the call.
pub const Event = union(enum) {
    begun: struct { id: *const Id, frame: []const u8, url: []const u8, name: []const u8 },
    progress: struct { id: *const Id, received: u64, total: u64, state: State, path: ?[]const u8 = null },
};

pub const Listener = struct {
    ctx: *anyopaque,
    /// From any thread.
    call: *const fn (ctx: *anyopaque, event: Event) void,
};

/// What is to be saved, for `Downloads.prepare`. The texts are copied.
pub const New = struct {
    /// Of the page, as clients know it.
    frame: []const u8,
    url: []const u8,
    name: []const u8,
    /// In bytes, or 0 when the server does not say.
    total: u64 = 0,
};

pub const Downloads = struct {
    gpa: Allocator,
    io: Io,
    listener: Listener,
    lock: Io.Mutex = .init,
    // The rest belongs to `lock`.
    behavior: Behavior = .deny,
    folder: []const u8 = "",
    list: std.ArrayList(*Download) = .empty,

    /// No page may be left. What is not complete is canceled.
    pub fn deinit(self: *Downloads) void {
        while (self.list.pop()) |download| download.destroy();
        self.list.deinit(self.gpa);
        self.gpa.free(self.folder);
        self.* = undefined;
    }

    /// For what begins from now on. The folder is made when there is none.
    pub fn set(self: *Downloads, behavior: Behavior, folder: ?[]const u8) !void {
        if (behavior != .deny) {
            const path = folder orelse return error.NoFolder;
            if (!std.fs.path.isAbsolute(path)) return error.NoFolder;
            try Io.Dir.cwd().createDirPath(self.io, path);
        }
        const own = try self.gpa.dupe(u8, folder orelse "");
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        self.gpa.free(self.folder);
        self.folder = own;
        self.behavior = behavior;
    }

    /// Returns once nothing more is written. False when there is none with this name that goes on.
    pub fn cancel(self: *Downloads, id: []const u8) bool {
        const job = job: {
            self.lock.lockUncancelable(self.io);
            defer self.lock.unlock(self.io);
            const download = for (self.list.items) |download| {
                if (std.mem.eql(u8, &download.id, id) and !download.is_over) break download;
            } else return false;
            download.is_canceled = true;
            // One that its page still has ends when the page gives it away.
            const job = download.job orelse return true;
            download.job = null;
            break :job job;
        };
        job.close();
        return true;
    }

    /// The caller calls `Download.start`, writes to its `writer` and calls `finish`.
    pub fn prepare(self: *Downloads, new: New) !*Download {
        self.drop();
        const download = try Download.create(self, new);
        errdefer download.destroy();
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        if (self.list.items.len >= max_open) return error.TooManyDownloads;
        download.path = try download.arena.allocator().dupe(u8, self.folder);
        download.behavior = self.behavior;
        try self.list.append(self.gpa, download);
        return download;
    }

    /// One that has come already.
    pub fn save(self: *Downloads, new: New, body: []const u8) !void {
        const download = try self.prepare(new);
        download.start(new);
        const result = download.writer.writeAll(body);
        download.finish(if (result) |_| null else |err| err);
        self.release(download);
    }

    /// One that does not come.
    pub fn refuse(self: *Downloads, new: New, err: anyerror) !void {
        const download = try self.prepare(new);
        download.start(new);
        download.finish(err);
        self.release(download);
    }

    /// Takes over the request that brings the file.
    pub fn adopt(self: *Downloads, download: *Download, job: *Job) void {
        job.is_adopted = true;
        const is_canceled = canceled: {
            self.lock.lockUncancelable(self.io);
            defer self.lock.unlock(self.io);
            download.is_released = true;
            if (download.is_canceled) break :canceled true;
            download.job = job;
            break :canceled false;
        };
        if (is_canceled) job.close();
    }

    /// Nothing writes to it any more.
    pub fn release(self: *Downloads, download: *Download) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        std.debug.assert(download.is_over);
        download.is_released = true;
    }

    /// Gives back what is over.
    fn drop(self: *Downloads) void {
        while (true) {
            const download = over: {
                self.lock.lockUncancelable(self.io);
                defer self.lock.unlock(self.io);
                for (self.list.items, 0..) |download, i| if (download.is_over and download.is_released) break :over self.list.swapRemove(i);
                return;
            };
            download.destroy();
        }
    }
};

/// One file. Only the thread that writes it changes it; `job` and what starts with `is_` belong to
/// `Downloads.lock`.
pub const Download = struct {
    owner: *Downloads,
    id: Id,
    /// In here is what follows, but for the job.
    arena: std.heap.ArenaAllocator,
    name: []const u8,
    folder: ?Io.Dir = null,
    /// Of the folder.
    path: []const u8 = "",
    behavior: Behavior = .deny,
    file: ?Io.File = null,
    total: u64,
    received: u64 = 0,
    told_at: Io.Timestamp,
    failure: ?anyerror = null,
    writer: Io.Writer = .{ .buffer = &.{}, .vtable = &.{ .drain = drain } },
    job: ?*Job = null,
    is_canceled: bool = false,
    is_over: bool = false,
    /// Whether the page is done with it.
    is_released: bool = false,

    fn create(owner: *Downloads, new: New) !*Download {
        var arena: std.heap.ArenaAllocator = .init(owner.gpa);
        errdefer arena.deinit();
        const name = try arena.allocator().dupe(u8, new.name);
        var random: [16]u8 = undefined;
        owner.io.random(&random);
        const self = try arena.allocator().create(Download);
        self.* = .{
            .owner = owner,
            .id = std.fmt.bytesToHex(random, .lower),
            .arena = arena,
            .name = name,
            .total = new.total,
            .told_at = .zero,
        };
        return self;
    }

    /// Ends the request before. The one who calls has taken it out of the list.
    fn destroy(self: *Download) void {
        if (self.job) |job| job.close();
        std.debug.assert(self.file == null);
        if (self.folder) |folder| folder.close(self.owner.io);
        var arena = self.arena;
        arena.deinit();
    }

    /// The unfinished file has a name that no other download has.
    fn unfinished(self: *const Download, buf: *[64]u8) []const u8 {
        return std.fmt.bufPrint(buf, "{s}.crdownload", .{&self.id}) catch unreachable;
    }

    /// Tells the listener. Whoever hears of it hears of its end as well.
    pub fn start(self: *Download, new: New) void {
        const listener = &self.owner.listener;
        listener.call(listener.ctx, .{ .begun = .{ .id = &self.id, .frame = new.frame, .url = new.url, .name = self.name } });
        self.open() catch |err| {
            self.failure = err;
        };
        self.tell(.in_progress);
    }

    fn open(self: *Download) !void {
        if (self.behavior == .deny) return error.AccessDenied;
        const io = self.owner.io;
        if (self.behavior == .allow_and_name) self.name = &self.id;
        self.folder = try Io.Dir.openDirAbsolute(io, self.path, .{});
        var buf: [64]u8 = undefined;
        self.file = try self.folder.?.createFile(io, self.unfinished(&buf), .{ .exclusive = true });
    }

    fn drain(w: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!usize {
        const self: *Download = @alignCast(@fieldParentPtr("writer", w));
        for (data[0 .. data.len - 1]) |piece| try self.write(piece);
        for (0..splat) |_| try self.write(data[data.len - 1]);
        return Io.Writer.countSplat(data, splat);
    }

    fn write(self: *Download, bytes: []const u8) Io.Writer.Error!void {
        if (self.failure != null) return error.WriteFailed;
        self.file.?.writeStreamingAll(self.owner.io, bytes) catch |err| {
            self.failure = err;
            return error.WriteFailed;
        };
        self.received += bytes.len;
        if (self.told_at.untilNow(self.owner.io, .awake).toMilliseconds() >= pause_ms) self.tell(.in_progress);
    }

    fn tell(self: *Download, state: State) void {
        self.told_at = Io.Clock.awake.now(self.owner.io);
        const path = if (state == .completed) std.fs.path.join(self.arena.allocator(), &.{ self.path, self.name }) catch null else null;
        self.owner.listener.call(self.owner.listener.ctx, .{
            .progress = .{
                .id = &self.id,
                .received = self.received,
                // Less than what came is what a server says of a body before its coding is removed.
                .total = if (state == .completed) self.received else if (self.total >= self.received) self.total else 0,
                .state = state,
                .path = path,
            },
        });
    }

    /// The last call from the thread that writes. A download that failed, with `err` or before, leaves no file.
    pub fn finish(self: *Download, err: ?anyerror) void {
        const io = self.owner.io;
        if (self.failure == null) self.failure = err;
        // Something is left to do even when the thread is canceled.
        const before = io.swapCancelProtection(.blocked);
        defer _ = io.swapCancelProtection(before);
        if (self.file) |file| {
            file.close(io);
            self.file = null;
            if (self.failure == null) self.keep() catch |failed| {
                self.failure = failed;
            };
            var buf: [64]u8 = undefined;
            if (self.failure != null) self.folder.?.deleteFile(io, self.unfinished(&buf)) catch {};
        }
        self.tell(if (self.failure == null) .completed else .canceled);
        self.owner.lock.lockUncancelable(io);
        defer self.owner.lock.unlock(io);
        self.is_over = true;
    }

    /// Gives the file its name, or that name with a number when there is one like it.
    fn keep(self: *Download) !void {
        const io = self.owner.io;
        const parts = names.split(self.name);
        var number: usize = 0;
        const free = while (number < max_same_names) : (number += 1) {
            if (number > 0) self.name = try self.arena.allocator().print("{s} ({d}){s}", .{ parts[0], number, parts[1] });
            // This takes the name, as another file may get it meanwhile.
            break self.folder.?.createFile(io, self.name, .{ .exclusive = true }) catch |err| if (err == error.PathAlreadyExists) continue else return err;
        } else return error.PathAlreadyExists;
        free.close(io);
        errdefer self.folder.?.deleteFile(io, self.name) catch {};
        var buf: [64]u8 = undefined;
        try self.folder.?.rename(self.unfinished(&buf), self.folder.?, self.name, io);
    }
};
