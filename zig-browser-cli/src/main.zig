const std = @import("std");
const host_mod = @import("host");
const mcp = @import("mcp");
const punch = @import("punch");
const agents_mod = @import("agents.zig");
const command_mod = @import("command.zig");
const markdown = @import("markdown.zig");
const reading = @import("reading.zig");
const serve_mod = @import("server.zig");

const Command = command_mod.Command;
const Io = std.Io;

pub fn main(init: std.process.Init) !u8 {
    var notes_buffer: [1024]u8 = undefined;
    var notes = Io.File.stderr().writerStreaming(init.io, &notes_buffer);
    defer notes.interface.flush() catch {};
    var buffer: [punch.cli.MAX_USAGE_BYTES]u8 = undefined;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const command = switch (punch.cli.start(Command, "zig-browser", try command_mod.plain(arena, args[@min(1, args.len)..]), &buffer)) {
        .run => |command| command,
        .exit => |exit| {
            const file: Io.File = if (exit.code == 0) .stdout() else .stderr();
            try file.writeStreamingAll(init.io, exit.text);
            return exit.code;
        },
    };
    run(init, command, &notes.interface) catch |err| switch (err) {
        error.Reported => return 1,
        error.Usage => return 2,
        else => {
            try notes.interface.print("zig-browser: {t}\n", .{err});
            return 1;
        },
    };
    return 0;
}

fn run(init: std.process.Init, command: Command, notes: *Io.Writer) !void {
    switch (command) {
        .html => |options| try reading.read(init.gpa, init.io, .html, options, notes),
        .markdown => |options| try reading.read(init.gpa, init.io, .markdown, options, notes),
        .screenshot => |options| try reading.picture(init.gpa, init.io, options, notes),
        .serve => |options| try serve(init, options, notes),
        .mcp => |options| {
            var host: host_mod.Host = try .init(init.gpa, init.io, mcp.hostOptions(.{ .private_addresses = options.private, .files = options.files }));
            defer host.deinit();
            const server: *mcp.Server = try .create(&host, .{ .page = .{ .width = options.width, .height = options.height }, .markdown = markdown.of });
            defer server.destroy();
            try server.serveStdio();
        },
    }
}

fn serve(init: std.process.Init, options: command_mod.Serving, notes: *Io.Writer) !void {
    var address: Io.net.IpAddress = try .parse(options.host, options.port);
    var agents_host: host_mod.Host = try .init(init.gpa, init.io, mcp.hostOptions(.{ .private_addresses = options.@"mcp-private", .files = options.@"mcp-files" }));
    defer agents_host.deinit();
    var agents: agents_mod.Agents = undefined;
    if (options.mcp) try agents.start(&agents_host, .{ .page = .{ .width = options.width, .height = options.height }, .markdown = markdown.of });
    defer if (options.mcp) agents.stop();

    var host: host_mod.Host = try .init(init.gpa, init.io, .{});
    defer host.deinit();
    var server: serve_mod.Server = undefined;
    try server.start(&host, .{
        .address = address,
        .allowed_origins = options.@"allow-origin",
        .browser = .{ .width = options.width, .height = options.height },
        .agents = if (options.mcp) &agents else null,
    });
    defer server.stop();
    // Chrome's words, which programs look for that start a browser.
    address.setPort(server.port());
    try notes.print("DevTools listening on ws://{f}/devtools/browser/{s}\n", .{ address, server.browser.id });
    if (options.mcp) try notes.print("Agents can use http://{f}/mcp\n", .{address});
    try notes.flush();
    try server.wait();
}
