//! The Model Context Protocol for agents that come over HTTP. Its server belongs to one thread, which
//! answers one message after the other.

const std = @import("std");
const host_mod = @import("host");
const mcp = @import("mcp");
const Inbox = @import("inbox.zig").Inbox;

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// Two hold it, the thread and whoever asked, and either may be gone first.
const Job = struct {
    gpa: Allocator,
    references: std.atomic.Value(u8) = .init(2),
    body: []u8,
    reply: anyerror!?[]u8 = error.Closed,
    is_done: Io.Event = .unset,

    fn release(self: *Job) void {
        if (self.references.fetchSub(1, .acq_rel) != 1) return;
        if (self.reply) |reply| if (reply) |text| self.gpa.free(text) else {} else |_| {}
        self.gpa.free(self.body);
        self.gpa.destroy(self);
    }
};

/// It must not move while it runs.
pub const Agents = struct {
    gpa: Allocator,
    io: Io,
    host: *host_mod.Host,
    options: mcp.Options,
    inbox: Inbox(*Job) = .{},
    task: Io.Future(void) = undefined,

    /// `host` has to stay until `stop`, and nobody else uses it.
    pub fn start(self: *Agents, host: *host_mod.Host, options: mcp.Options) !void {
        self.* = .{ .gpa = host.gpa, .io = host.io, .host = host, .options = options };
        self.task = try self.io.concurrent(run, .{self});
    }

    /// Nobody may be in `answer` after this has begun, other than to be canceled.
    pub fn stop(self: *Agents) void {
        self.inbox.shut(self.io);
        self.task.cancel(self.io);
        self.inbox.deinit(self.gpa);
    }

    /// The answer to a message, or null when it needs none. The caller frees it with the allocator of the
    /// host. Takes over `body`, which that allocator made.
    pub fn answer(self: *Agents, body: []u8) !?[]u8 {
        const job = self.gpa.create(Job) catch |err| {
            self.gpa.free(body);
            return err;
        };
        job.* = .{ .gpa = self.gpa, .body = body };
        defer job.release();
        self.inbox.put(self.gpa, self.io, job) catch |err| {
            job.release();
            return err;
        };
        try job.is_done.wait(self.io);
        defer job.reply = null;
        return job.reply;
    }

    fn run(self: *Agents) void {
        self.serve() catch {};
        var left: std.ArrayList(*Job) = .empty;
        defer left.deinit(self.gpa);
        self.inbox.close(self.io, &left);
        for (left.items) |job| self.finish(job, error.Closed);
    }

    fn serve(self: *Agents) !void {
        const server: *mcp.Server = try .create(self.host, self.options);
        defer server.destroy();
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        var jobs: std.ArrayList(*Job) = .empty;
        defer jobs.deinit(self.gpa);
        while (true) {
            try self.inbox.take(self.io, &jobs, .none);
            for (jobs.items) |job| {
                _ = arena.reset(.{ .retain_with_limit = 1 << 20 });
                self.finish(job, reply: {
                    const text = server.answer(arena.allocator(), job.body) catch |err| break :reply err;
                    break :reply if (text) |given| self.gpa.dupe(u8, given) catch |err| err else null;
                });
            }
            jobs.clearRetainingCapacity();
        }
    }

    fn finish(self: *Agents, job: *Job, reply: anyerror!?[]u8) void {
        job.reply = reply;
        job.is_done.set(self.io);
        job.release();
    }
};
