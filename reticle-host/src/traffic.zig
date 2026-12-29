//! Requests side by side. Each is one step: whoever asked decides about a redirect. Only `run` is
//! outside the thread of the page, and it touches nothing but its own job until that is over.

const std = @import("std");
const fetch = @import("fetch");
const net = @import("net");
const engine_mod = @import("engine");
const intercept = @import("intercept.zig");
const Gate = @import("gate.zig").Gate;
const Host = @import("host.zig").Host;
const Page = @import("page.zig").Page;

const Allocator = std.mem.Allocator;
const AddressSpace = net.policy.AddressSpace;

/// Who waits for the answer.
pub const Purpose = union(enum) {
    /// The next document.
    document,
    /// A file of the page.
    file: @import("page_files.zig").File,
    /// The number of the engine's fetch.
    script: u64,
};

pub const Request = struct {
    purpose: Purpose,
    /// Of the engine, for the document that asked. An answer for one that has gone is not wanted.
    document: u64 = 0,
    /// What clients of DevTools know the request by, and what they call its kind.
    network_id: u64,
    place: engine_mod.devtools.Place = .{},
    kind: []const u8,
    /// Whether a client may give a name and a password for it.
    takes_login: bool = false,
    url: []const u8,
    method: fetch.Method = .GET,
    headers: []const fetch.Header = &.{},
    body: []const u8 = "",
    /// How near the page is that asks; null for a person. The server may be no nearer.
    space: ?AddressSpace,
};

pub const Job = struct {
    arena: std.heap.ArenaAllocator,
    /// In the arena.
    request: Request,
    /// For the limit of requests to one server.
    server: []const u8,
    policy: net.policy.Policy,
    host: *Host,
    task: ?std.Io.Future(void) = null,
    is_over: bool = false,
    result: anyerror!fetch.Response = error.NotSent,
    /// What a client of DevTools has to do with it.
    held: intercept.Held = .{},

    /// The farthest of the servers that had a part in the request, once there is an answer. Null when
    /// that is still nobody known, as a client has only named another address.
    pub fn farthest(self: *const Job) ?AddressSpace {
        if (self.held.is_moved) return self.request.space;
        const peer = if (self.result) |*response| response.peer else |_| null;
        const here = self.host.overrideOf(self.server) orelse if (peer) |address| AddressSpace.of(address) else if (self.held.is_answered) intercept.namedSpace(self.server) else .public;
        return if (self.request.space) |known| known.farther(here) else here;
    }

    fn destroy(self: *Job) void {
        if (self.result) |*response| response.deinit() else |_| {}
        const gpa = self.arena.child_allocator;
        self.arena.deinit();
        gpa.destroy(self);
    }
};

/// Tells the thread of a page that an answer has come.
pub const Wake = struct {
    ctx: *anyopaque,
    /// Called from the thread of the request.
    call: *const fn (ctx: *anyopaque) void,
};

pub const Traffic = struct {
    host: *Host,
    page: *Page,
    /// For a thread that does not wait in `next`.
    wake: ?Wake = null,
    /// Those that wait for their turn and those that run, in the order of the requests.
    jobs: std.ArrayList(*Job) = .empty,
    lock: std.Io.Mutex = .init,
    /// Signalled when a job is over. `Job.is_over` belongs to `lock`.
    change: std.Io.Condition = .init,
    /// What clients have changed about requests that go on to another address.
    moved: intercept.Moved = .empty,

    pub fn deinit(self: *Traffic) void {
        self.cancel(struct {
            fn picks(_: @This(), _: *const Job) bool {
                return true;
            }
        }{});
        self.jobs.deinit(self.host.gpa);
        intercept.dropMoved(self);
        self.moved.deinit(self.host.gpa);
        self.* = undefined;
    }

    pub fn isIdle(self: *const Traffic) bool {
        return self.jobs.items.len == 0;
    }

    /// Copies what `request` points to.
    pub fn send(self: *Traffic, request: Request) !*Job {
        const host = self.host;
        try self.jobs.ensureUnusedCapacity(host.gpa, 1);
        const job = try host.gpa.create(Job);
        errdefer host.gpa.destroy(job);
        job.* = .{ .arena = .init(host.gpa), .request = request, .server = "", .policy = .public_web, .host = host };
        errdefer job.arena.deinit();
        const arena = job.arena.allocator();
        const own = &job.request;
        own.url = try arena.dupe(u8, request.url);
        own.body = try arena.dupe(u8, request.body);
        const headers = try std.mem.concat(arena, fetch.Header, &.{ request.headers, host.profileHeaders() });
        for (headers) |*header| header.* = .{ .name = try arena.dupe(u8, header.name), .value = try arena.dupe(u8, header.value) };
        own.headers = headers;
        own.kind = try arena.dupe(u8, request.kind);
        try intercept.prepare(self, job);
        if (own.purpose == .file) {
            const file = &own.purpose.file;
            file.asked = try arena.dupe(u8, file.asked);
            file.from.url = try arena.dupe(u8, file.from.url);
            if (file.content_type) |text| file.content_type = try arena.dupe(u8, text);
        }
        const start = (std.mem.indexOf(u8, own.url, "://") orelse return error.InvalidUrl) + 3;
        job.server = own.url[0 .. std.mem.indexOfAnyPos(u8, own.url, start, "/?#") orelse own.url.len];
        job.policy = try host.reach(own.space, job.server);
        self.jobs.appendAssumeCapacity(job);
        self.startMore(null);
        return job;
    }

    /// Starts what the limits allow. `first` does not wait for a turn, because the page waits for it.
    /// One that a client holds counts like one that runs.
    pub fn startMore(self: *Traffic, first: ?*Job) void {
        const options = &self.host.options;
        var running: usize = 0;
        for (self.jobs.items) |job| running += @intFromBool(isOpen(job));
        for (self.jobs.items) |job| {
            if (isOpen(job) or self.isOver(job)) continue;
            if (job != first) {
                if (running >= options.max_requests) continue;
                var at_server: usize = 0;
                for (self.jobs.items) |other| at_server += @intFromBool(isOpen(other) and std.mem.eql(u8, other.server, job.server));
                if (at_server >= options.max_requests_per_server) continue;
            }
            running += 1;
            const is_held = intercept.holdsRequest(self.page, job) catch |err| {
                job.result = err;
                self.end(job);
                continue;
            };
            if (is_held) continue;
            job.task = self.host.io.concurrent(run, .{ self, job }) catch |err| {
                job.result = err;
                self.end(job);
                continue;
            };
        }
    }

    fn isOpen(job: *const Job) bool {
        return job.task != null or job.held.at != null;
    }

    fn run(self: *Traffic, job: *Job) void {
        job.result = ask(job);
        self.end(job);
    }

    fn ask(job: *const Job) !fetch.Response {
        const host = job.host;
        const options = &host.options;
        var place: Gate.Place = .{ .server = job.server };
        const limit = options.max_requests_per_server_in_all;
        if (limit) |most| try host.gate.enter(host.io, &place, most);
        defer if (limit != null) host.gate.leave(host.io, &place);
        return fetch.fetch(job.host.gpa, job.host.io, job.request.url, .{
            .policy = job.policy,
            .network = &job.host.network,
            .method = job.request.method,
            .headers = job.request.headers,
            .body = job.request.body,
            .keep_redirects = true,
            .max_response_bytes = options.max_response_bytes,
            .timeout_ms = options.request_timeout_ms,
            .user_agent = options.user_agent,
            .accept_language = options.accept_language,
        });
    }

    /// Also for a job that never ran, once it has its result.
    pub fn end(self: *Traffic, job: *Job) void {
        const io = self.host.io;
        {
            self.lock.lockUncancelable(io);
            defer self.lock.unlock(io);
            job.is_over = true;
            self.change.signal(io);
        }
        if (self.wake) |wake| wake.call(wake.ctx);
    }

    fn isOver(self: *Traffic, job: *const Job) bool {
        self.lock.lockUncancelable(self.host.io);
        defer self.lock.unlock(self.host.io);
        return job.is_over;
    }

    /// Has a job that is over run once more.
    pub fn again(self: *Traffic, job: *Job) void {
        const io = self.host.io;
        if (job.task) |*task| task.await(io);
        job.task = null;
        if (job.result) |*response| response.deinit() else |_| {}
        job.result = error.NotSent;
        self.lock.lockUncancelable(io);
        defer self.lock.unlock(io);
        job.is_over = false;
    }

    /// The first job that is over, or null when none is by `deadline`; without one, null is only for an
    /// empty list. The caller gives it to `release`. With `wanted`, only that one counts,
    /// and `error.Held` says that a client has to decide about it first.
    pub fn next(self: *Traffic, wanted: ?*Job, deadline: std.Io.Timeout) !?*Job {
        const io = self.host.io;
        self.startMore(wanted);
        const found = while (true) {
            if (wanted) |job| if (job.held.at != null) return error.Held;
            const i = try self.firstOver(wanted, deadline) orelse return null;
            if (!try intercept.holdsAnswer(self.page, self.jobs.items[i])) break i;
        };
        const job = self.jobs.orderedRemove(found);
        if (job.task) |*task| task.await(io);
        self.startMore(null);
        return job;
    }

    fn firstOver(self: *Traffic, wanted: ?*const Job, deadline: std.Io.Timeout) !?usize {
        const io = self.host.io;
        try self.lock.lock(io);
        defer self.lock.unlock(io);
        while (true) {
            for (self.jobs.items, 0..) |job, i| {
                if (job.is_over and job.held.at == null and (wanted == null or wanted == job)) return i;
            }
            if (self.jobs.items.len == 0) return null;
            self.change.waitTimeout(io, &self.lock, deadline) catch |err| switch (err) {
                error.Timeout => return null,
                else => return err,
            };
        }
    }

    pub fn release(_: *Traffic, job: *Job) void {
        job.destroy();
    }

    /// Ends the jobs that `filter` picks, whether or not they are over.
    pub fn cancel(self: *Traffic, filter: anytype) void {
        var kept: usize = 0;
        for (self.jobs.items) |job| {
            if (filter.picks(job)) {
                if (job.task) |*task| task.cancel(self.host.io);
                job.destroy();
            } else {
                self.jobs.items[kept] = job;
                kept += 1;
            }
        }
        self.jobs.items.len = kept;
    }
};
