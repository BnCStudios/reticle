//! Shared connections and roots, TLS, addresses and approval, against servers
//! on this machine.

const std = @import("std");
const net = @import("net");
const certificate = @import("test_certificate.zig");
const Origin = @import("test_origin.zig").Origin;
const Network = @import("network.zig").Network;
const Redirect = @import("redirect.zig").Redirect;
const RequestOptions = @import("request.zig").RequestOptions;
const fetch = @import("client.zig").fetch;

const io = std.testing.io;
const gpa = std.testing.allocator;
const Writer = std.Io.Writer;

fn echo(request: []const u8, out: *Writer) Writer.Error!void {
    try out.print("HTTP/1.1 200 OK\r\nContent-Length: {d}\r\n\r\n{s}", .{ request.len, request });
}

fn expectOk(url: []const u8, opts: RequestOptions) !void {
    return expectOkWith(io, url, opts);
}

fn expectOkWith(used: std.Io, url: []const u8, opts: RequestOptions) !void {
    var response = try fetch(gpa, used, url, opts);
    defer response.deinit();
    try std.testing.expectEqual(200, response.status);
    try std.testing.expect(response.body.len != 0);
}

test "requests that share a network share connections and those that do not do not" {
    var origin: Origin = undefined;
    try origin.start(null, echo);
    defer origin.stop();
    var buf: [128]u8 = undefined;
    const url = origin.url(&buf, "127.0.0.1", "/");
    for (0..2) |_| try expectOk(url, .{});
    try origin.expectCounts(2, 2);

    var network: Network = .init(gpa);
    defer network.deinit(io);
    for (0..5) |_| try expectOk(url, .{ .network = &network });
    try origin.expectCounts(7, 3);
    // Sent once only, so never on a connection that may be closing.
    try expectOk(url, .{ .network = &network, .method = .POST, .body = "x" });
    try origin.expectCounts(8, 4);
}

test "https with tickets works, reuses its connection and reads the given roots once" {
    const ca = try certificate.authority("Test CA", 1);
    const leaf = try certificate.issue(&ca, "localhost");
    var origin: Origin = undefined;
    try origin.start(&leaf, echo);
    defer origin.stop();
    var buf: [128]u8 = undefined;
    const url = origin.url(&buf, "localhost", "/");

    var network: Network = try .trusting(gpa, try certificate.bundleOf(gpa, &ca));
    defer network.deinit(io);
    const roots = try network.trustedRoots(io);
    for (0..3) |_| {
        var response = try fetch(gpa, io, url, .{ .network = &network });
        defer response.deinit();
        try std.testing.expect(std.mem.indexOf(u8, response.body, "Accept-Encoding: gzip, deflate, br\r\n") != null);
    }
    try origin.expectCounts(3, 1);
    try std.testing.expectEqual(roots, try network.trustedRoots(io));
}

test "a server with the wrong name or from another authority gets no request" {
    const ca = try certificate.authority("Test CA", 1);
    // It bears the same name, but its key is another.
    const other = try certificate.authority("Test CA", 2);
    const leaf = try certificate.issue(&ca, "localhost");
    const elsewhere = try certificate.issue(&ca, "elsewhere.test");
    for ([_]struct { *const certificate.Certificate, *const certificate.Certificate }{ .{ &leaf, &other }, .{ &elsewhere, &ca } }) |case| {
        var origin: Origin = undefined;
        try origin.start(case[0], echo);
        defer origin.stop();
        var buf: [128]u8 = undefined;
        var network: Network = try .trusting(gpa, try certificate.bundleOf(gpa, case[1]));
        defer network.deinit(io);
        if (fetch(gpa, io, origin.url(&buf, "localhost", "/"), .{ .network = &network, .authorization = "secret" })) |got| {
            var response = got;
            response.deinit();
            return error.TestUnexpectedResult;
        } else |err| if (err == error.Timeout) return err;
        try origin.expectCounts(0, 1);
    }
}

/// Names of the tests and where they lead. A second lookup can lead elsewhere.
const Names = struct {
    var lookups: std.atomic.Value(usize) = .init(0);

    fn lookup(_: ?*anyopaque, name: std.Io.net.HostName, results: *std.Io.Queue(std.Io.net.HostName.LookupResult), options: std.Io.net.HostName.LookupOptions) std.Io.net.HostName.LookupError!void {
        defer results.close(io);
        const earlier = lookups.fetchAdd(1, .acq_rel);
        const here: [4]u8 = .{ 127, 0, 0, 1 };
        const private: [4]u8 = .{ 10, 0, 0, 1 };
        const public: [4]u8 = .{ 93, 184, 216, 34 };
        const addresses: []const [4]u8 = if (std.mem.eql(u8, name.bytes, "mixed.test"))
            &.{ public, private }
        else if (std.mem.eql(u8, name.bytes, "rebinding.test"))
            if (earlier == 0) &.{here} else &.{ here, private }
        else
            &.{here};
        for (addresses) |bytes| results.putOneUncancelable(io, .{ .address = .{ .ip4 = .{ .bytes = bytes, .port = options.port } } }) catch unreachable;
    }
};

fn namedIo(vtable: *std.Io.VTable) std.Io {
    vtable.* = io.vtable.*;
    vtable.netLookup = Names.lookup;
    Names.lookups.store(0, .release);
    return .{ .userdata = io.userdata, .vtable = vtable };
}

fn toRebinding(request: []const u8, out: *Writer) Writer.Error!void {
    const host = request[std.mem.indexOf(u8, request, "Host: ").? + "Host: ".len ..];
    const port = host[std.mem.indexOfScalar(u8, host, ':').? + 1 .. std.mem.indexOf(u8, host, "\r\n").?];
    if (std.mem.startsWith(u8, request, "GET /redirect ")) {
        try out.print("HTTP/1.1 302 Found\r\nConnection: close\r\nLocation: http://rebinding.test:{s}/end\r\nContent-Length: 0\r\n\r\n", .{port});
    } else {
        try out.writeAll("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 2\r\n\r\nok");
    }
}

test "a name with a private address is refused, also when only a later lookup says so" {
    var vtable: std.Io.VTable = undefined;
    const named = namedIo(&vtable);
    try std.testing.expectError(error.PrivateIpBlocked, fetch(gpa, named, "http://mixed.test/", .{ .policy = .public_web }));

    var origin: Origin = undefined;
    try origin.start(null, toRebinding);
    defer origin.stop();
    var buf: [128]u8 = undefined;
    var network: Network = .init(gpa);
    defer network.deinit(io);
    // The name is asked for again by the next request, and by the hop after a redirect.
    for ([_][]const u8{ "/end", "/redirect" }) |second| {
        Names.lookups.store(0, .release);
        try expectOkWith(named, origin.url(&buf, "rebinding.test", "/end"), .{ .network = &network });
        const before = origin.answered.load(.acquire);
        const host = if (second.len == 4) "rebinding.test" else "plain.test";
        try std.testing.expectError(error.NonLoopbackBlocked, fetch(gpa, named, origin.url(&buf, host, second), .{ .network = &network }));
        try std.testing.expectEqual(before + @intFromBool(second.len != 4), origin.answered.load(.acquire));
    }
}

fn threeSteps(request: []const u8, out: *Writer) Writer.Error!void {
    const next = if (std.mem.startsWith(u8, request, "POST /a ")) "/b" else if (std.mem.startsWith(u8, request, "GET /b ")) "/c" else return echo(request, out);
    try out.print("HTTP/1.1 302 Found\r\nLocation: {s}\r\nContent-Length: 0\r\n\r\n", .{next});
}

const Judge = struct {
    refuse_at: usize,
    seen: usize = 0,

    fn approve(ctx: ?*anyopaque, redirect: *const Redirect) anyerror!void {
        const self: *Judge = @ptrCast(@alignCast(ctx.?));
        self.seen += 1;
        try std.testing.expectEqualStrings(if (redirect.followed == 0) "/a" else "/b", redirect.from.path());
        try std.testing.expectEqualStrings(if (redirect.followed == 0) "/b" else "/c", redirect.to.path());
        try std.testing.expectEqual(302, redirect.status);
        try std.testing.expectEqual(.GET, redirect.method);
        try std.testing.expect(!redirect.cross_origin);
        if (redirect.followed == self.refuse_at) return error.RefusedByCaller;
    }
};

test "each redirect needs the caller's approval, and a refused one is not sent" {
    for ([_]usize{ 0, 1, 9 }) |refuse_at| {
        var origin: Origin = undefined;
        try origin.start(null, threeSteps);
        defer origin.stop();
        var buf: [128]u8 = undefined;
        var judge: Judge = .{ .refuse_at = refuse_at };
        const opts: RequestOptions = .{ .method = .POST, .body = "x", .approve_redirect = .{ .ctx = &judge, .approve = Judge.approve } };
        const url = origin.url(&buf, "127.0.0.1", "/a");
        if (refuse_at == 9) {
            var response = try fetch(gpa, io, url, opts);
            defer response.deinit();
            try std.testing.expect(std.mem.startsWith(u8, response.body, "GET /c "));
            try std.testing.expectEqual(2, response.redirects_followed);
        } else try std.testing.expectError(error.RefusedByCaller, fetch(gpa, io, url, opts));
        try std.testing.expectEqual(@as(usize, if (refuse_at == 0) 1 else 2), judge.seen);
        try std.testing.expectEqual(@as(usize, @min(refuse_at, 2)) + 1, origin.answered.load(.acquire));
    }
}

test "a page of the local network reaches that but not this machine, and a person reaches both" {
    var origin: Origin = undefined;
    try origin.start(null, echo);
    defer origin.stop();
    var buf: [128]u8 = undefined;
    const url = origin.url(&buf, "127.0.0.1", "/");
    var network: Network = .init(gpa);
    defer network.deinit(io);
    try expectOk(url, .{ .policy = .any, .network = &network });
    // Not over the connection that is open either.
    try std.testing.expectError(error.PrivateIpBlocked, fetch(gpa, io, url, .{ .policy = .not_loopback, .network = &network }));
    try origin.expectCounts(1, 1);
    // Nobody need be there. It only must not be refused here.
    for ([_]net.policy.Policy{ .not_loopback, .any }) |policy| {
        if (fetch(gpa, io, "http://10.255.255.1/", .{ .policy = policy, .timeout_ms = 50 })) |answer| {
            var response = answer;
            response.deinit();
        } else |err| try std.testing.expect(err != error.PrivateIpBlocked);
    }
}
