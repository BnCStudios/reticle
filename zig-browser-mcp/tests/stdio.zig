//! A program that speaks MCP over pipes to the built server, as a client does.

const std = @import("std");
const turret = @import("turret");
const media = @import("media");
const Site = @import("site.zig").Site;
const routes = @import("pages.zig").routes;

const Data = turret.data.Data;
const Io = std.Io;
const testing = std.testing;
const io = testing.io;

const Client = struct {
    arena: std.mem.Allocator,
    child: std.process.Child,
    reader: Io.File.Reader,

    fn start(arena: std.mem.Allocator) !Client {
        const child = try std.process.spawn(io, .{
            .argv = &.{ @import("paths").program, "--private", "--wait-ms", "200" },
            .stdin = .pipe,
            .stdout = .pipe,
        });
        return .{ .arena = arena, .child = child, .reader = child.stdout.?.readerStreaming(io, try arena.alloc(u8, 4 << 20)) };
    }

    fn request(c: *Client, method: []const u8, params: anytype) !Data {
        var line: Io.Writer.Allocating = .init(c.arena);
        try std.json.Stringify.value(.{ .jsonrpc = "2.0", .id = method, .method = method, .params = params }, .{}, &line.writer);
        try line.writer.writeByte('\n');
        try c.child.stdin.?.writeStreamingAll(io, line.written());
        const answer = try turret.data.parseJson(c.arena, (try c.reader.interface.takeDelimiter('\n')).?);
        try testing.expectEqualStrings(method, answer.get("id").?.string);
        return answer.get("result").?;
    }

    fn call(c: *Client, tool: []const u8, args: anytype) ![]const Data {
        return (try c.request("tools/call", .{ .name = tool, .arguments = args })).get("content").?.list;
    }

    fn exec(c: *Client, script: []const u8) ![]const u8 {
        return (try c.call("exec", .{ .script = script }))[0].get("text").?.string;
    }
};

fn expectStart(start: []const u8, text: []const u8) !void {
    try testing.expectEqualStrings(start, text[0..@min(start.len, text.len)]);
}

test "an agent orders something over two tabs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var site: Site = undefined;
    try site.start(testing.allocator, io, &routes);
    defer site.stop();
    var client: Client = try .start(arena);
    defer client.child.kill(io);

    const hello = try client.request("initialize", .{ .protocolVersion = "2025-06-18", .capabilities = .{} });
    try testing.expectEqualStrings("zig-browser", hello.get("serverInfo").?.get("name").?.string);
    const found = try client.call("discover", .{ .query = "fill form" });
    try expectStart("forms.fill({ at: string, fields: [{ node: int, text?: string|null, secret?: secret|null }]", found[0].get("text").?.string);

    const base = try std.fmt.allocPrint(arena, "const site = \"http://127.0.0.1:{d}\"\n", .{site.port});
    const slow = try std.mem.concat(arena, u8, &.{
        base,
        \\tabs.open({ url: site + "/form" })
        \\tabs.open({ url: site + "/slow", timeout_ms: 1 })
        \\nav.wait({ text: "ready" })
        \\let word = read.text({}).text
        \\tabs.switch({ tab: 1 })
        \\let seen = page.observe({ name: "User" })
        \\forms.fill({ at: seen.at, fields: [{ node: seen.controls[0].node, text: word }] })
        \\return { old: seen.at, node: seen.controls[0].node }
    });
    var text = try client.exec(slow);
    var resumed: usize = 0;
    while (std.mem.indexOf(u8, text, "\"suspended\"") != null) : (resumed += 1) {
        if (resumed == 100) return error.NeverReady;
        const event = try turret.data.parseJson(arena, text);
        text = (try client.call("resume", .{ .snapshot = event.get("snapshot").?.string, .wait_key = event.get("wait_key").?.string }))[0].get("text").?.string;
    }
    try testing.expectEqual(true, resumed > 0);
    const old = try turret.data.parseJson(arena, text);

    // The field was filled since, so this observation is too old.
    const again = try std.fmt.allocPrint(arena, "page.act({{ at: \"{s}\", node: {d} }})", .{ old.get("old").?.string, old.get("node").?.int });
    try expectStart("Stale at 1:6: `page.act`: the page changed since it was observed", try client.exec(again));

    const order =
        \\let seen = page.observe({ name: "User" })
        \\let end = forms.submit({ at: seen.at, node: seen.controls[0].node })
        \\[end.title, read.text({}).text, len(tabs.list())]
    ;
    try testing.expectEqualStrings("[\"Done\",\"Thank you\\nAgain\",2]", try client.exec(order));
    try site.expectAsked("POST /done user=ready&note=&size=s&short=&go=1");

    const content = try client.call("exec", .{ .script = try std.mem.concat(arena, u8, &.{ base, "nav.goto({ url: site + \"/red\" }); page.screenshot().image" }) });
    try testing.expectEqualStrings("image", content[1].get("type").?.string);
    const encoded = content[1].get("data").?.string;
    const decoder = std.base64.standard.Decoder;
    const png = try arena.alloc(u8, try decoder.calcSizeForSlice(encoded));
    try decoder.decode(png, encoded);
    const image = try media.decodePng(arena, png, .{}, .straight);
    try testing.expectEqual(400, image.width);
    try testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, image.pixels[0..4]);
}
