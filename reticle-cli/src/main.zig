const std = @import("std");
const host_mod = @import("host");
const mcp = @import("mcp");
const punch = @import("punch");
const agent_setup = @import("agent_setup.zig");
const agents_mod = @import("agents.zig");
const browser_methods = @import("browser_methods.zig");
const command_mod = @import("command.zig");
const crawl_mod = @import("crawl.zig");
const markdown = @import("markdown.zig");
const reading = @import("reading.zig");
const serve_mod = @import("server.zig");

/// The handler writes where a crash was, which only a debug build has names for, and it needs memory in each thread.
pub const std_options: std.Options = .{
    .enable_segfault_handler = is_debug and std.debug.default_enable_segfault_handler,
    .signal_stack_size = if (is_debug) 256 * 1024 else null,
};

const Command = command_mod.Command;
const Heap = @import("heap.zig").Heap;
const Io = std.Io;
const is_debug = @import("builtin").mode == .debug;

var heap: Heap = .{};

fn standard(stream: enum { output, notes }) Io.File {
    return switch (stream) {
        .output => .stdout(),
        .notes => .stderr(),
    };
}

pub fn main(given: std.process.Init) !u8 {
    var init = given;
    // The one of a debug build says where the memory was made that nobody freed.
    if (!is_debug) init.gpa = heap.allocator();
    var notes_buffer: [1024]u8 = undefined;
    var notes = standard(.notes).writerStreaming(init.io, &notes_buffer);
    defer notes.interface.flush() catch {};
    var buffer: [punch.cli.MAX_USAGE_BYTES]u8 = undefined;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const command = switch (punch.cli.start(Command, "reticle", try command_mod.plain(arena, args[@min(1, args.len)..]), &buffer)) {
        .run => |command| command,
        .exit => |exit| {
            const file = standard(if (exit.code == 0) .output else .notes);
            try file.writeStreamingAll(init.io, exit.text);
            return exit.code;
        },
    };
    run(init, command, &notes.interface) catch |err| switch (err) {
        error.Reported => return 1,
        error.Usage => return 2,
        else => {
            try notes.interface.print("reticle: {t}\n", .{err});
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
        .pdf => |options| try reading.paper(init.gpa, init.io, options, notes),
        .crawl => |options| try crawl_mod.crawl(init.gpa, init.io, options, notes),
        .serve => |options| try serve(init, options, notes),
        .version => try print(init.io, browser_methods.product ++ "\n"),
        .mcp => |options| {
            if (options.@"print-config") |client| return printConfig(init, client, options, notes);
            var host_options = mcp.hostOptions(.{ .private_addresses = options.private, .files = options.files });
            host_options.profile = options.profile;
            var host: host_mod.Host = try .init(init.gpa, init.io, host_options);
            defer host.deinit();
            const server: *mcp.Server = try .create(&host, .{ .page = .{ .width = options.width, .height = options.height }, .markdown = markdown.of, .limits = command_mod.limitsOf(options) });
            defer server.destroy();
            try server.serveStdio();
        },
    }
}

fn printConfig(init: std.process.Init, client: command_mod.Client, options: command_mod.Agents, notes: *Io.Writer) !void {
    const arena = init.arena.allocator();
    var text: Io.Writer.Allocating = .init(arena);
    try agent_setup.write(arena, client, try std.process.executablePathAlloc(init.io, arena), options, &text.writer, notes);
    try print(init.io, text.written());
}

fn print(io: Io, text: []const u8) !void {
    try standard(.output).writeStreamingAll(io, text);
}

fn serve(init: std.process.Init, options: command_mod.Serving, notes: *Io.Writer) !void {
    if (options.@"remote-debugging-pipe") {
        if (options.mcp) return error.PipeCannotServeHttp;
        var host: host_mod.Host = try .init(init.gpa, init.io, .{ .profile = options.profile });
        defer host.deinit();
        const io = init.io;
        const handles = try @import("cdp_pipe.zig").descriptors(options.@"remote-debugging-io-pipes");
        const windows = @import("builtin").os.tag == .windows;
        const input = try io.vtable.inheritParentFile(io.userdata, if (windows) @ptrFromInt(handles[0]) else @intCast(handles[0]), .{ .nonblocking = false });
        defer input.close(io);
        const output = try io.vtable.inheritParentFile(io.userdata, if (windows) @ptrFromInt(handles[1]) else @intCast(handles[1]), .{ .nonblocking = false });
        defer output.close(io);
        var in_buffer: [32 * 1024]u8 = undefined;
        var out_buffer: [32 * 1024]u8 = undefined;
        var reader = input.readerStreaming(io, &in_buffer);
        var writer = output.writerStreaming(io, &out_buffer);
        return serve_mod.servePipe(&host, .{ .width = options.width, .height = options.height }, &reader.interface, &writer.interface);
    }
    if (options.@"remote-debugging-io-pipes" != null) return error.UnexpectedPipeHandles;
    var address: Io.net.IpAddress = try .parse(options.host, options.port);
    var agents_options = mcp.hostOptions(.{ .private_addresses = options.@"mcp-private", .files = options.@"mcp-files" });
    agents_options.profile = options.profile;
    var agents_host: host_mod.Host = try .init(init.gpa, init.io, agents_options);
    defer agents_host.deinit();
    const limits = command_mod.limitsOf(options);
    // Its thread could tell nobody.
    if (options.mcp) try mcp.checkLimits(limits);
    var agents: agents_mod.Agents = undefined;
    if (options.mcp) try agents.start(&agents_host, .{ .page = .{ .width = options.width, .height = options.height }, .markdown = markdown.of, .limits = limits });
    defer if (options.mcp) agents.stop();

    var host: host_mod.Host = try .init(init.gpa, init.io, .{ .profile = options.profile });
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
    const discovery = if (options.@"user-data-dir") |path| try ActivePort.publish(init.io, path, server.port(), &server.browser.id) else null;
    defer if (discovery) |file| file.remove(init.io);
    try notes.print("DevTools listening on ws://{f}/devtools/browser/{s}\n", .{ address, server.browser.id });
    if (options.mcp) try notes.print("Agents can use http://{f}/mcp\n", .{address});
    try notes.flush();
    try server.wait();
}

const ActivePort = struct {
    dir: Io.Dir,
    bytes: [96]u8,
    len: usize,

    const name = "DevToolsActivePort";

    fn publish(io: Io, path: []const u8, port: u16, id: []const u8) !ActivePort {
        const dir = try Io.Dir.cwd().createDirPathOpen(io, path, .{});
        errdefer dir.close(io);
        var self: ActivePort = .{ .dir = dir, .bytes = undefined, .len = undefined };
        const text = try std.fmt.bufPrint(&self.bytes, "{d}\n/devtools/browser/{s}\n", .{ port, id });
        self.len = text.len;
        const file = try dir.createFile(io, name, .{ .exclusive = true });
        errdefer dir.deleteFile(io, name) catch {};
        defer file.close(io);
        try file.writeStreamingAll(io, text);
        return self;
    }

    fn remove(self: *const ActivePort, io: Io) void {
        defer self.dir.close(io);
        var buffer: [96]u8 = undefined;
        const found = self.dir.readFile(io, name, &buffer) catch return;
        if (std.mem.eql(u8, found, self.bytes[0..self.len])) self.dir.deleteFile(io, name) catch {};
    }
};
