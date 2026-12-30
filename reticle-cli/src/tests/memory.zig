//! A server that stays up needs no more memory for the hundredth page than for the tenth.

const std = @import("std");
const builtin = @import("builtin");
const site_mod = @import("site");
const cli = @import("../root.zig");
const client_mod = @import("client.zig");

const Allocator = std.mem.Allocator;
const Client = client_mod.Client;
const World = client_mod.World;
const Io = std.Io;
const testing = std.testing;
const io = testing.io;

const rounds = 6;
const pages = 12;
const files = 16;
/// Of each file. The thread of its request makes it, and that of the page frees it.
const file_len = 20_000;
/// How much more all rounds after the second may take: half of what their files come to.
const allowed = (rounds - 2) * pages * files * file_len / 2;

const page_html = html: {
    var text: []const u8 = "<!doctype html><body><p>Text</p>";
    for (0..files) |i| text = text ++ std.fmt.comptimePrint("<script src=/s.js?{d}></script>", .{i});
    break :html text ++ "<script>document.title = 'files ' + window.count</script>";
};
const script = "window.count = (window.count || 0) + 1; /*" ++ @as([file_len]u8, @splat('x')) ++ "*/";
const routes = [_]site_mod.Route{
    .{ "/", .{ .headers = "Content-Type: text/html\r\n", .body = page_html } },
    .{ "/s.js", .{ .headers = "Content-Type: text/javascript\r\n", .body = script } },
};

/// Loads pages, each in a context and so with a thread of its own, and closes them.
fn browse(client: *Client, url: []const u8) !void {
    for (0..pages) |_| {
        const page = try client.openPage();
        _ = try page.call("Page.enable", "{}");
        _ = try page.go(url);
        _ = try client.event(page.session, "Page.loadEventFired");
        try page.expect("document.title", std.fmt.comptimePrint("files {d}", .{files}));
        const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"browserContextId\":\"{s}\"}}", .{page.context});
        _ = try client.call(null, "Target.disposeBrowserContext", params);
    }
}

/// Counts what somebody has.
const Counting = struct {
    bytes: std.atomic.Value(usize) = .init(0),
    most: std.atomic.Value(usize) = .init(0),

    const own = std.heap.page_allocator;

    fn allocator(self: *Counting) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = Allocator.noResize, .remap = Allocator.noRemap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ra: usize) ?[*]u8 {
        const self: *Counting = @ptrCast(@alignCast(ctx));
        const now = self.bytes.fetchAdd(len, .monotonic) + len;
        _ = self.most.fetchMax(now, .monotonic);
        return own.rawAlloc(len, alignment, ra);
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ra: usize) void {
        const self: *Counting = @ptrCast(@alignCast(ctx));
        _ = self.bytes.fetchSub(memory.len, .monotonic);
        own.rawFree(memory, alignment, ra);
    }
};

test "pages on many threads use the memory of those before them" {
    var system: Counting = .{};
    {
        var heap: cli.Heap = .{ .system = system.allocator() };
        defer heap.deinit();
        var world: World = undefined;
        try world.startWith(heap.allocator(), &routes, .{});
        defer world.stop();
        const client = try world.client();
        defer client.close();
        const url = try world.url("/");
        defer testing.allocator.free(url);
        // The first rounds find out how much a page needs at most.
        for (0..2) |_| try browse(client, url);
        const before = system.most.load(.monotonic);
        for (2..rounds) |_| try browse(client, url);
        const after = system.most.load(.monotonic);
        errdefer std.debug.print("from {d} to {d} KB\n", .{ before / 1024, after / 1024 });
        try testing.expect(after < before + allowed);
    }
    try testing.expectEqual(0, system.bytes.load(.monotonic));
}

test "serve restarts over a stale DevToolsActivePort" {
    try checkServer(null);
}

test "the program needs no more memory with every page" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    var site: site_mod.Server = undefined;
    try site.start(testing.allocator, io, &routes);
    defer site.stop();
    try checkServer(site.port);
}

fn checkServer(site_port: ?u16) !void {
    var profile = testing.tmpDir(.{});
    defer profile.cleanup();
    const path = try profile.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(path);
    if (site_port == null) try profile.dir.writeFile(io, .{ .sub_path = "DevToolsActivePort", .data = "1\n/devtools/browser/stale\n" });
    var child = try std.process.spawn(io, .{ .argv = &.{ @import("paths").program, "serve", "--port", "0", "--user-data-dir", path }, .stderr = .pipe });
    defer child.kill(io);
    var buffer: [1024]u8 = undefined;
    var reader = child.stderr.?.readerStreaming(io, &buffer);
    const line = try reader.interface.takeDelimiterExclusive('\n');
    const rest = std.mem.cutPrefix(u8, line, "DevTools listening on ws://127.0.0.1:") orelse return error.StartFailed;
    const slash = std.mem.indexOfScalar(u8, rest, '/').?;
    const expected = try std.fmt.allocPrint(testing.allocator, "{s}\n{s}\n", .{ rest[0..slash], rest[slash..] });
    defer testing.allocator.free(expected);
    var active: [128]u8 = undefined;
    try testing.expectEqualStrings(expected, try profile.dir.readFile(io, "DevToolsActivePort", &active));
    const client: *Client = try .connect(try std.fmt.parseInt(u16, rest[0..slash], 10), rest[slash..]);
    defer client.close();
    if (site_port) |port| {
        const url = try std.fmt.allocPrint(testing.allocator, "http://127.0.0.1:{d}/", .{port});
        defer testing.allocator.free(url);
        var residents: [rounds]usize = undefined;
        for (&residents) |*bytes| {
            try browse(client, url);
            bytes.* = try residentOf(child.id.?);
        }
        errdefer std.debug.print("after each round, in bytes: {any}\n", .{residents});
        try testing.expect(residents[rounds - 1] < residents[1] + allowed);
    }
    _ = try client.call(null, "Browser.close", "{}");
    const termination = try child.wait(io);
    try testing.expect(termination == .exited and termination.exited == 0);
    try testing.expectError(error.FileNotFound, profile.dir.readFile(io, "DevToolsActivePort", &active));
}

/// What a process has in memory.
fn residentOf(id: std.process.Child.Id) !usize {
    var name: [64]u8 = undefined;
    var buffer: [256]u8 = undefined;
    const text = try Io.Dir.cwd().readFile(io, try std.fmt.bufPrint(&name, "/proc/{d}/statm", .{id}), &buffer);
    var fields = std.mem.tokenizeScalar(u8, text, ' ');
    _ = fields.next();
    return try std.fmt.parseInt(usize, fields.next().?, 10) * std.heap.pageSize();
}
