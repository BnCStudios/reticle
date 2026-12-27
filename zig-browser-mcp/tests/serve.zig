//! A program that serves the browser over standard input and output, for the test over stdio.
//!
//!     zig-browser-mcp-test [--private] [--wait-ms N]

const std = @import("std");
const mcp = @import("mcp");
const Host = @import("host").Host;

pub fn main(init: std.process.Init) !void {
    var private = false;
    var options: mcp.Options = .{ .page = .{ .width = 400, .height = 300 } };
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--private")) {
            private = true;
        } else if (std.mem.eql(u8, args[i], "--wait-ms") and i + 1 < args.len) {
            i += 1;
            options.wait_ms = try std.fmt.parseInt(u64, args[i], 10);
        } else return error.UnknownOption;
    }
    var host: Host = try .init(init.gpa, init.io, mcp.hostOptions(.{ .private_addresses = private }));
    defer host.deinit();
    const server: *mcp.Server = try .create(&host, options);
    defer server.destroy();
    try server.serveStdio();
}
