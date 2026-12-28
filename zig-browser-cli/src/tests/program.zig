//! The built program.

const std = @import("std");
const Client = @import("client.zig").Client;

const Io = std.Io;
const testing = std.testing;
const io = testing.io;
const program = @import("paths").program;

test "the program explains itself" {
    for ([_]struct { []const []const u8, u8, []const u8 }{
        .{ &.{ program, "--help" }, 0, "Puppeteer" },
        .{ &.{ program, "serve", "--help" }, 0, "--allow-origin" },
        .{ &.{ program, "serve", "--port", "x" }, 2, "port" },
        .{ &.{ program, "serve", "--host", "site.example" }, 1, "zig-browser: " },
    }) |case| {
        const result = try std.process.run(testing.allocator, io, .{ .argv = case[0] });
        defer testing.allocator.free(result.stdout);
        defer testing.allocator.free(result.stderr);
        errdefer std.debug.print("{s}{s}\n", .{ result.stdout, result.stderr });
        try testing.expectEqual(std.process.Child.Term{ .exited = case[1] }, result.term);
        const text, const other = if (case[1] == 0) .{ result.stdout, result.stderr } else .{ result.stderr, result.stdout };
        try testing.expect(std.mem.indexOf(u8, text, case[2]) != null);
        try testing.expectEqualStrings("", other);
    }
}

test "a client starts the program, uses it and ends it" {
    var child = try std.process.spawn(io, .{ .argv = &.{ program, "serve", "--port", "0", "--width", "500" }, .stderr = .pipe });
    defer child.kill(io);
    var buffer: [1024]u8 = undefined;
    var reader = child.stderr.?.readerStreaming(io, &buffer);
    const line = try reader.interface.takeDelimiterExclusive('\n');
    const rest = std.mem.cutPrefix(u8, line, "DevTools listening on ws://127.0.0.1:").?;
    const slash = std.mem.indexOfScalar(u8, rest, '/').?;
    const client: *Client = try .connect(try std.fmt.parseInt(u16, rest[0..slash], 10), rest[slash..]);
    defer client.close();
    const page = try client.openPage();
    _ = try page.go("data:text/html,<title>Real</title>");
    try page.expect("document.title + innerWidth", "Real500");
    _ = try client.call(null, "Browser.close", "{}");
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, try child.wait(io));
}
