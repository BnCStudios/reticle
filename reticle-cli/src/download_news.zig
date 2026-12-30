//! What clients hear of the files that pages send to the disk. The threads that write them tell the
//! thread of the browser, which knows the sessions.

const std = @import("std");
const host_mod = @import("host");
const message_mod = @import("message.zig");
const Session = @import("browser.zig").Session;
const Worker = @import("worker.zig").Worker;

pub const DownloadNews = struct {
    worker: *Worker,
    /// It has the texts and this itself.
    arena: std.heap.ArenaAllocator,
    event: host_mod.DownloadEvent,

    fn create(worker: *Worker, event: host_mod.DownloadEvent) !*DownloadNews {
        var state: std.heap.ArenaAllocator = .init(worker.gpa);
        errdefer state.deinit();
        const arena = state.allocator();
        const self = try arena.create(DownloadNews);
        const own: host_mod.DownloadEvent = switch (event) {
            .begun => |it| .{ .begun = .{
                .id = try copyOf(arena, it.id),
                .frame = try arena.dupe(u8, it.frame),
                .url = try message_mod.printable(arena, it.url),
                .name = try arena.dupe(u8, it.name),
            } },
            .progress => |it| progress: {
                var progress = it;
                progress.id = try copyOf(arena, it.id);
                if (it.path) |path| progress.path = try arena.dupe(u8, path);
                break :progress .{ .progress = progress };
            },
        };
        self.* = .{ .worker = worker, .arena = state, .event = own };
        return self;
    }

    fn copyOf(arena: std.mem.Allocator, id: *const host_mod.DownloadId) !*const host_mod.DownloadId {
        const own = try arena.create(host_mod.DownloadId);
        own.* = id.*;
        return own;
    }

    pub fn destroy(self: *DownloadNews) void {
        var arena = self.arena;
        arena.deinit();
    }

    pub fn tell(self: *const DownloadNews, session: *Session) void {
        const gpa = self.worker.gpa;
        session.client.sendMade(switch (self.event) {
            .begun => |it| message_mod.event(gpa, session.name(), "Browser.downloadWillBegin", .{
                .frameId = it.frame,
                .guid = @as([]const u8, it.id),
                .url = it.url,
                .suggestedFilename = it.name,
            }),
            .progress => |it| message_mod.event(gpa, session.name(), "Browser.downloadProgress", .{
                .guid = @as([]const u8, it.id),
                .totalBytes = it.total,
                .receivedBytes = it.received,
                .state = switch (it.state) {
                    .in_progress => @as([]const u8, "inProgress"),
                    .completed => "completed",
                    .canceled => "canceled",
                },
                .filePath = it.path,
            }),
        });
    }
};

/// For `host.Downloads`. Without memory for the news nobody hears of it.
pub fn pass(ctx: *anyopaque, event: host_mod.DownloadEvent) void {
    const worker: *Worker = @ptrCast(@alignCast(ctx));
    const news = DownloadNews.create(worker, event) catch return;
    worker.browser.inbox.put(worker.gpa, worker.io, .{ .download = news }) catch news.destroy();
}
