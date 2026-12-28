const std = @import("std");
const punch = @import("punch");
const host_mod = @import("host");
const serve_mod = @import("server.zig");

const Io = std.Io;

/// `zig-browser --help` shows the comments.
const Command = union(enum) {
    /// Let Puppeteer, Playwright and other clients of the DevTools protocol use the browser
    serve: struct {
        /// The address to listen on. Whoever can reach it can read every file and server that this computer can
        host: []const u8 = "127.0.0.1",
        /// 0 for any free one. The address is in the first line on standard error
        port: u16 = 9222,
        /// Let pages of this origin use the server, * for all pages
        @"allow-origin": []const []const u8 = &.{},
        /// The size of a new page
        width: u32 = 1280,
        height: u32 = 720,

        pub const descriptions = punch.docs(@embedFile("main.zig"), "Command.serve");
    },

    pub const descriptions = punch.docs(@embedFile("main.zig"), "Command");
};

pub fn main(init: std.process.Init) !u8 {
    var buffer: [punch.cli.MAX_USAGE_BYTES]u8 = undefined;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const command = switch (punch.cli.start(Command, "zig-browser", args[@min(1, args.len)..], &buffer)) {
        .run => |command| command,
        .exit => |exit| {
            const file: Io.File = if (exit.code == 0) .stdout() else .stderr();
            try file.writeStreamingAll(init.io, exit.text);
            return exit.code;
        },
    };
    run(init, command) catch |err| {
        try say(init.io, "zig-browser: {s}\n", .{@errorName(err)});
        return 1;
    };
    return 0;
}

fn run(init: std.process.Init, command: Command) !void {
    switch (command) {
        .serve => |options| {
            var address: Io.net.IpAddress = try .parse(options.host, options.port);
            address.setPort(options.port);
            var host: host_mod.Host = try .init(init.gpa, init.io, .{});
            defer host.deinit();
            var server: serve_mod.Server = undefined;
            try server.start(&host, .{
                .address = address,
                .allowed_origins = options.@"allow-origin",
                .browser = .{ .width = options.width, .height = options.height },
            });
            defer server.stop();
            // Chrome's words, which programs look for that start a browser.
            address.setPort(server.port());
            try say(init.io, "DevTools listening on ws://{f}/devtools/browser/{s}\n", .{ address, server.browser.id });
            try server.wait();
        },
    }
}

fn say(io: Io, comptime format: []const u8, values: anytype) !void {
    var buffer: [512]u8 = undefined;
    var writer = Io.File.stderr().writerStreaming(io, &buffer);
    try writer.interface.print(format, values);
    try writer.interface.flush();
}
