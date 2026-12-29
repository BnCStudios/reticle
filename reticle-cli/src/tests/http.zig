//! The HTTP side of the server, and who may use it.

const std = @import("std");
const realtime = @import("realtime");
const host_mod = @import("host");
const cli = @import("../root.zig");
const markdown = @import("../markdown.zig");
const Agents = @import("../agents.zig").Agents;
const client_mod = @import("client.zig");

const Io = std.Io;
const World = client_mod.World;
const testing = std.testing;
const io = testing.io;

/// What the server says to a request, as text.
fn ask(world: *const World, request: []const u8) ![]u8 {
    return askAt(world.server.port(), request);
}

pub fn askAt(port: u16, request: []const u8) ![]u8 {
    const address: Io.net.IpAddress = .{ .ip4 = .loopback(port) };
    const stream = try address.connect(io, .{ .mode = .stream });
    defer stream.close(io);
    var writer = stream.writer(io, &.{});
    try writer.interface.writeAll(request);
    var buffer: [4096]u8 = undefined;
    var reader = stream.reader(io, &buffer);
    return reader.interface.allocRemaining(testing.allocator, .limited(1 << 20));
}

fn expectAnswer(world: *const World, request: []const u8, start: []const u8, part: []const u8) !void {
    const text = try ask(world, request);
    defer testing.allocator.free(text);
    errdefer std.debug.print("{s}\n{s}\n", .{ request, text });
    try testing.expect(std.mem.startsWith(u8, text, start));
    try testing.expect(std.mem.indexOf(u8, text, part) != null);
}

const local = "Host: localhost:9222\r\nConnection: close\r\n\r\n";
const socket = "Upgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n";

test "clients find the browser, and pages do not" {
    var world: World = undefined;
    try world.start(&.{}, .{ .allowed_origins = &.{"https://tool.example"} });
    defer world.stop();
    const id = world.server.browser.id;
    const url = try std.fmt.allocPrint(testing.allocator, "\"webSocketDebuggerUrl\": \"ws://localhost:9222/devtools/browser/{s}\"", .{id});
    defer testing.allocator.free(url);
    for ([_][]const u8{ "/json/version", "/json/version/", "/json/version?a" }) |path| {
        const request = try std.fmt.allocPrint(testing.allocator, "GET {s} HTTP/1.1\r\n" ++ local, .{path});
        defer testing.allocator.free(request);
        try expectAnswer(&world, request, "HTTP/1.1 200 OK\r\n", url);
    }
    for ([_][3][]const u8{
        .{ "GET /json/list HTTP/1.1\r\n" ++ local, "HTTP/1.1 200 ", "\"url\": \"about:blank\"" },
        .{ "GET /json/version HTTP/1.1\r\nConnection: close\r\nHost: site.example:9222\r\n\r\n", "HTTP/1.1 403 ", "Host" },
        .{ "GET /json/version HTTP/1.1\r\nConnection: close\r\n\r\n", "HTTP/1.1 400 ", "Host" },
        .{ "GET /json/version HTTP/1.1\r\nHost: localhost\r\nHost: site.example\r\n\r\n", "HTTP/1.1 400 ", "twice" },
        .{ "GET /json/version HTTP/1.1\r\nOrigin: http://localhost:9222\r\n" ++ local, "HTTP/1.1 403 ", "Pages" },
        .{ "GET /json/version HTTP/1.1\r\nOrigin: null\r\n" ++ local, "HTTP/1.1 403 ", "Pages" },
        .{ "GET /json/version HTTP/1.1\r\nSec-Fetch-Site: cross-site\r\n" ++ local, "HTTP/1.1 403 ", "Pages" },
        .{ "GET /json/version HTTP/1.1\r\nSec-Fetch-Site: none\r\n" ++ local, "HTTP/1.1 200 ", "Protocol-Version" },
        .{ "GET /json/version HTTP/1.1\r\nSec-Fetch-Site: cross-site\r\nOrigin: https://tool.example\r\n" ++ local, "HTTP/1.1 200 ", "Protocol-Version" },
        .{ "GET /json/new?about:blank HTTP/1.1\r\n" ++ local, "HTTP/1.1 405 ", "PUT" },
        .{ "POST /json/list HTTP/1.1\r\nContent-Length: 0\r\n" ++ local, "HTTP/1.1 405 ", "GET" },
        .{ "GET /json/close/ABC HTTP/1.1\r\n" ++ local, "HTTP/1.1 404 ", "Not found" },
        .{ "GET / HTTP/1.1\r\n" ++ local, "HTTP/1.1 404 ", "Not found" },
        .{ "GET /devtools/browser/ABC HTTP/1.1\r\n" ++ socket ++ local, "HTTP/1.1 404 ", "No such browser" },
        .{ "GET /devtools/page/ABC HTTP/1.1\r\n" ++ socket ++ local, "HTTP/1.1 404 ", "No such target" },
    }) |case| try expectAnswer(&world, case[0], case[1], case[2]);

    // The address of the browser is no secret, so a page that knows it has to be refused as well.
    for ([_][3][]const u8{
        .{ socket ++ "Origin: https://site.example\r\n", "HTTP/1.1 403 ", "Pages" },
        .{ "", "HTTP/1.1 400 ", "WebSocket" },
    }) |case| {
        const request = try std.fmt.allocPrint(testing.allocator, "GET /devtools/browser/{s} HTTP/1.1\r\n{s}" ++ local, .{ id, case[0] });
        defer testing.allocator.free(request);
        try expectAnswer(&world, request, case[1], case[2]);
    }
}

test "pages over HTTP, each with a WebSocket of its own" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    const text = try ask(&world, "PUT /json/new?data:text/html,%3Ctitle%3ENew%3C/title%3E HTTP/1.1\r\n" ++ local);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "\"url\": \"data:text/html,<title>New</title>\"") != null or std.mem.indexOf(u8, text, "\"url\": \"about:blank\"") != null);
    const start = std.mem.indexOf(u8, text, "/devtools/page/").?;
    const path = text[start..][0 .. "/devtools/page/".len + 32];
    const id = path["/devtools/page/".len..];

    const client = try client_mod.Client.connect(world.server.port(), path);
    defer client.close();
    _ = try client.call(null, "Page.enable", "{}");
    _ = try client.call(null, "Runtime.enable", "{}");
    while (!std.mem.eql(u8, (try client.call(null, "Runtime.evaluate", "{\"expression\":\"document.title\"}")).object.get("result").?.object.get("value").?.string, "New")) try Io.sleep(io, .fromMilliseconds(5), .awake);
    try testing.expectEqualStrings("page", (try client.call(null, "Target.getTargetInfo", "{}")).object.get("targetInfo").?.object.get("type").?.string);

    const close = try std.fmt.allocPrint(testing.allocator, "GET /json/close/{s} HTTP/1.1\r\n" ++ local, .{id});
    defer testing.allocator.free(close);
    try expectAnswer(&world, close, "HTTP/1.1 200 ", "closing");
    try expectAnswer(&world, close, "HTTP/1.1 404 ", "No such target");
}

test "a connection that nobody uses makes place for the next one" {
    var world: World = undefined;
    try world.start(&.{}, .{ .max_connections = 2 });
    defer world.stop();
    const client = try world.client();
    defer client.close();
    _ = try client.call(null, "Browser.getVersion", "{}");
    const address: Io.net.IpAddress = .{ .ip4 = .loopback(world.server.port()) };
    const idle = try address.connect(io, .{ .mode = .stream });
    defer idle.close(io);
    try expectAnswer(&world, "GET /json/version HTTP/1.1\r\n" ++ local, "HTTP/1.1 200 ", "Browser");
    _ = try client.call(null, "Browser.getVersion", "{}");
}

test "a port has one server at a time" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    const taken: cli.Options = .{ .address = .{ .ip4 = .loopback(world.server.port()) }, .browser = .{ .has_fonts = false } };
    {
        defer world.stop();
        var second: cli.Server = undefined;
        if (second.start(&world.host, taken)) {
            second.stop();
            return error.PortShared;
        } else |err| try testing.expectEqual(error.AddressInUse, err);
        // The server ends this connection, so the system remembers it.
        try expectAnswer(&world, "GET /json/version HTTP/1.1\r\n" ++ local, "HTTP/1.1 200 ", "Browser");
    }
    var host: host_mod.Host = try .init(testing.allocator, io, .{});
    defer host.deinit();
    var next: cli.Server = undefined;
    try next.start(&host, taken);
    next.stop();
}

test "agents over HTTP, and nobody else" {
    var host: host_mod.Host = try .init(testing.allocator, io, .{});
    defer host.deinit();
    var agents: Agents = undefined;
    try agents.start(&host, .{ .markdown = markdown.of });
    defer agents.stop();
    var world: World = undefined;
    try world.start(&.{}, .{ .agents = &agents });
    defer world.stop();
    const messages = @import("program.zig").agent_messages;
    for ([_]struct { []const u8, []const u8, []const u8, []const u8 }{
        .{ "Content-Type: application/json\r\n", messages[0], "HTTP/1.1 200 ", "\"protocolVersion\":\"2025-06-18\"" },
        .{ "Content-Type: application/json; charset=utf-8\r\n", messages[1], "HTTP/1.1 202 ", "\r\n\r\n" },
        .{ "Content-Type: application/json\r\nExpect: 100-continue\r\n", messages[2], "HTTP/1.1 100 ", @import("program.zig").agent_result },
        .{ "Content-Type: application/json\r\n", "{", "HTTP/1.1 200 ", "\"error\"" },
        // A page can send this one without asking first.
        .{ "Content-Type: text/plain\r\n", messages[0], "HTTP/1.1 415 ", "application/json" },
        .{ "Content-Type: application/json\r\nOrigin: https://site.example\r\n", messages[0], "HTTP/1.1 403 ", "Pages" },
    }) |case| {
        const request = try std.fmt.allocPrint(testing.allocator, "POST /mcp HTTP/1.1\r\nContent-Length: {d}\r\n{s}{s}{s}", .{ case[1].len, case[0], local, case[1] });
        defer testing.allocator.free(request);
        try expectAnswer(&world, request, case[2], case[3]);
    }
    try expectAnswer(&world, "GET /mcp HTTP/1.1\r\n" ++ local, "HTTP/1.1 405 ", "POST");
    const long = try testing.allocator.alloc(u8, (2 << 20) + 1);
    defer testing.allocator.free(long);
    @memset(long, ' ');
    const request = try std.fmt.allocPrint(testing.allocator, "POST /mcp HTTP/1.1\r\nContent-Type: application/json\r\nContent-Length: {d}\r\n{s}{s}", .{ long.len, local, long });
    defer testing.allocator.free(request);
    try expectAnswer(&world, request, "HTTP/1.1 413 ", "too long");
}

test "without agents there is no address for them" {
    var world: World = undefined;
    try world.start(&.{}, .{});
    defer world.stop();
    try expectAnswer(&world, "GET /mcp HTTP/1.1\r\n" ++ local, "HTTP/1.1 404 ", "Not found");
}

test "a client that says goodbye and does not read loses its place" {
    var world: World = undefined;
    try world.start(&.{}, .{ .max_connections = 1, .close_ms = 50 });
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    // More than a connection holds, so that the server waits for the client.
    _ = try client.send(page.session, "Runtime.evaluate", "{\"expression\":\"'x'.repeat(15e6)\"}");
    _ = try client.reader.interface.peek(2);
    var buf: [16]u8 = undefined;
    try client.writer.interface.writeAll(try realtime.encodeClientFrame(.close, true, "", .{ 1, 2, 3, 4 }, &buf));
    try client.writer.interface.flush();
    const began = Io.Clock.awake.now(io);
    while (began.untilNow(io, .awake).toMilliseconds() < 20_000) {
        world.server.lock.lockUncancelable(io);
        const count = world.server.connections.items.len;
        world.server.lock.unlock(io);
        if (count == 0) break;
        try Io.sleep(io, .fromMilliseconds(5), .awake);
    } else return error.StillThere;
    try expectAnswer(&world, "GET /json/version HTTP/1.1\r\n" ++ local, "HTTP/1.1 200 ", "Browser");
}
