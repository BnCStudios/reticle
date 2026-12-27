//! Answers the engine's `Fetcher`. The engine has decided everything but which servers the page may reach.

const std = @import("std");
const fetch = @import("fetch");
const net = @import("net");
const engine_mod = @import("engine");
const origins = @import("origins.zig");
const traffic_mod = @import("traffic.zig");
const Page = @import("page.zig").Page;

const AddressSpace = net.policy.AddressSpace;

/// How far the servers were that a fetch has asked. Each step of one has its number, and the engine
/// gives later fetches higher ones.
pub const Steps = struct {
    list: std.ArrayList(Step) = .empty,
    highest: ?u64 = null,

    const Step = struct { id: u64, space: AddressSpace };
    /// More than can wait for their next step.
    const max_kept = 512;

    pub fn deinit(self: *Steps, gpa: std.mem.Allocator) void {
        self.list.deinit(gpa);
        self.* = undefined;
    }

    /// What the next step of `id` may reach. One whose steps before are not known counts as public.
    fn next(self: *Steps, id: u64, of_page: AddressSpace) AddressSpace {
        const is_first = self.highest == null or id > self.highest.?;
        if (is_first) {
            self.highest = id;
            return of_page;
        }
        for (self.list.items, 0..) |step, i| if (step.id == id) return self.list.orderedRemove(i).space;
        return .public;
    }

    fn keep(self: *Steps, gpa: std.mem.Allocator, id: u64, space: AddressSpace) !void {
        // Those of fetches that had no further step stay behind.
        if (self.list.items.len >= max_kept) _ = self.list.orderedRemove(0);
        try self.list.append(gpa, .{ .id = id, .space = space });
    }
};

pub fn start(ctx: ?*anyopaque, request: engine_mod.FetchRequest) anyerror!void {
    const page: *Page = @ptrCast(@alignCast(ctx.?));
    const gpa = page.host.gpa;
    const from = page.engine.state.current_url;
    const space = page.steps.next(request.id, page.origins.spaceOf(from));
    if (page.isLate()) return error.Timeout;
    if (!origins.isNetwork(request.url)) return error.UnsupportedScheme;
    const method = std.meta.stringToEnum(fetch.Method, request.method) orelse return error.UnsupportedMethod;
    var headers: std.ArrayList(fetch.Header) = .empty;
    defer headers.deinit(gpa);
    for (request.headers) |h| try headers.append(gpa, .{ .name = h.name, .value = h.value });
    var buf: [net.url.max_url_bytes]u8 = undefined;
    if (page.origins.referrerOf(from).referer(from, request.url, &buf)) |referer| try headers.append(gpa, .{ .name = "referer", .value = referer });
    _ = try page.traffic.send(.{
        .purpose = .{ .script = request.id },
        .document = page.engine.state.current_doc_id,
        .url = request.url,
        .method = method,
        .headers = headers.items,
        .body = request.body,
        .space = space,
    });
}

pub fn cancel(ctx: ?*anyopaque, id: u64) void {
    const page: *Page = @ptrCast(@alignCast(ctx.?));
    page.traffic.cancel(Only{ .id = id });
}

const Only = struct {
    id: u64,

    pub fn picks(self: Only, job: *const traffic_mod.Job) bool {
        return job.request.purpose == .script and job.request.purpose.script == self.id;
    }
};

pub fn deliver(page: *Page, job: *traffic_mod.Job) !void {
    defer page.traffic.release(job);
    const id = job.request.purpose.script;
    const response = if (job.result) |*response| response else |err| return if (err == error.OutOfMemory) err else page.engine.finishFetch(id, null);
    try page.steps.keep(page.host.gpa, id, job.farthest());
    const headers = try job.arena.allocator().alloc(engine_mod.FetchHeader, response.headers.items.len);
    for (response.headers.items, headers) |given, *to| to.* = .{ .name = given.name, .value = given.value };
    try page.engine.finishFetch(id, .{
        .status = response.status,
        .status_text = response.headers.reason,
        .headers = headers,
        .body = response.body,
    });
}
