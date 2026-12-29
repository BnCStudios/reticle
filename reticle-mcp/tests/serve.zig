//! A program that serves the browser over standard input and output, for the test over stdio.
//!
//!     reticle-mcp-test [--private] [--wait-ms N] [--allow TOOL] [--deny TOOL] [--page-loads N]
//!                      [--calls-per-minute N] [--json-depth N]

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
            continue;
        }
        i += 1;
        if (i == args.len) return error.UnknownOption;
        const flag = args[i - 1];
        if (std.mem.eql(u8, flag, "--allow")) {
            options.limits.allow = args[i..][0..1];
        } else if (std.mem.eql(u8, flag, "--deny")) {
            options.limits.deny = args[i..][0..1];
        } else if (std.mem.eql(u8, flag, "--wait-ms")) {
            options.wait_ms = try std.fmt.parseInt(u64, args[i], 10);
        } else if (std.mem.eql(u8, flag, "--page-loads")) {
            options.limits.page_loads = try std.fmt.parseInt(u64, args[i], 10);
        } else if (std.mem.eql(u8, flag, "--calls-per-minute")) {
            options.limits.calls_per_minute = try std.fmt.parseInt(u64, args[i], 10);
        } else if (std.mem.eql(u8, flag, "--json-depth")) {
            options.limits.json_depth = try std.fmt.parseInt(usize, args[i], 10);
        } else return error.UnknownOption;
    }
    var host: Host = try .init(init.gpa, init.io, mcp.hostOptions(.{ .private_addresses = private }));
    defer host.deinit();
    const server: *mcp.Server = try .create(&host, options);
    defer server.destroy();
    try server.serveStdio();
}
