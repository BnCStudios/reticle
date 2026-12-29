//! A file of a server that no page asks for, such as `robots.txt`.

const std = @import("std");
const fetch = @import("fetch");
const net = @import("net");
const page_files = @import("page_files.zig");
const Gate = @import("gate.zig").Gate;
const Host = @import("host.zig").Host;

const AddressSpace = net.policy.AddressSpace;

pub const Options = struct {
    /// How near the server may be, null for an address that a person named.
    space: ?AddressSpace = null,
    max_bytes: usize = 1 << 20,
    /// For each step.
    timeout_ms: u32 = 30_000,
    max_redirects: u8 = 5,
};

pub const File = struct {
    /// That of a redirect when there were too many.
    status: u16,
    /// The caller frees it.
    body: []u8,
};

/// Follows redirects, but to no server that is nearer than those before.
pub fn get(host: *Host, gpa: std.mem.Allocator, address: []const u8, options: Options) !File {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var url = address;
    var space = options.space;
    var redirects: u8 = 0;
    while (true) {
        const start = (std.mem.indexOf(u8, url, "://") orelse return error.InvalidUrl) + 3;
        const server = url[0 .. std.mem.indexOfAnyPos(u8, url, start, "/?#") orelse url.len];
        const policy = try host.reach(space, server);
        var place: Gate.Place = .{ .server = server };
        const limit = host.options.max_requests_per_server_in_all;
        if (limit) |most| try host.gate.enter(host.io, &place, most);
        defer if (limit != null) host.gate.leave(host.io, &place);
        var response = try fetch.fetch(gpa, host.io, url, .{
            .policy = policy,
            .headers = host.profileHeaders(),
            .network = &host.network,
            .keep_redirects = true,
            .max_response_bytes = options.max_bytes,
            .timeout_ms = options.timeout_ms,
            .user_agent = host.options.user_agent,
            .accept_language = host.options.accept_language,
        });
        defer response.deinit();
        const here = host.overrideOf(server) orelse if (response.peer) |peer| AddressSpace.of(peer) else .public;
        space = if (space) |known| known.farther(here) else here;
        if (page_files.redirectOf(&response)) |location| if (redirects < options.max_redirects) {
            redirects += 1;
            url = try page_files.resolve(arena, url, location);
            continue;
        };
        return .{ .status = response.status, .body = try gpa.dupe(u8, response.body) };
    }
}
