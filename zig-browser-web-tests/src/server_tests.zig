//! The server on real sockets of this machine.

const std = @import("std");
const Fixture = @import("fixture.zig").Fixture;
const Server = @import("server.zig").Server;

const testing = std.testing;

fn ask(arena: std.mem.Allocator, port: u16, request: []const u8) ![]const u8 {
    const address: std.Io.net.IpAddress = .{ .ip4 = .loopback(port) };
    const stream = try address.connect(testing.io, .{ .mode = .stream });
    defer stream.close(testing.io);
    var out_buf: [4096]u8 = undefined;
    var writer = stream.writer(testing.io, &out_buf);
    try writer.interface.writeAll(request);
    try writer.interface.flush();
    var in_buf: [4096]u8 = undefined;
    var reader = stream.reader(testing.io, &in_buf);
    return reader.interface.allocRemaining(arena, .limited(1 << 20));
}

test "both ports answer, and the page learns the port that the browser named" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture: Fixture = .{ .entries = &.{
        .{ "a.sub.txt", "{{location[port]}}" },
        .{ "raw.asis", "HTTP/1.1 299 Odd\r\n\r\nbody" },
    } };
    var server: Server = undefined;
    try server.start(testing.allocator, testing.io, fixture.files());
    defer server.stop();
    try testing.expectEqualStrings(
        "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Type: text/plain\r\nContent-Length: 4\r\n\r\n8001",
        try ask(arena, server.port(1), "GET /a.sub.txt HTTP/1.1\r\nHost: web-platform.test:8001\r\n\r\n"),
    );
    const head = try ask(arena, server.port(0), "HEAD /a.sub.txt HTTP/1.1\r\nHost: web-platform.test:8000\r\n\r\n");
    try testing.expect(std.mem.endsWith(u8, head, "Content-Length: 4\r\n\r\n"));
    try testing.expectEqualStrings("HTTP/1.1 299 Odd\r\n\r\nbody", try ask(arena, server.port(0), "GET /raw.asis HTTP/1.1\r\nHost: x\r\n\r\n"));
    const posted = try ask(arena, server.port(0), "POST /a.sub.txt HTTP/1.1\r\nHost: x\r\nContent-Length: 3\r\n\r\nabc");
    try testing.expect(std.mem.startsWith(u8, posted, "HTTP/1.1 405 "));
    try testing.expectEqualStrings("", try ask(arena, server.port(0), "nonsense\r\n\r\n"));
}
