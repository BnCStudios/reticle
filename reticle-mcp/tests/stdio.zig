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

    fn start(arena: std.mem.Allocator, flags: []const []const u8) !Client {
        const child = try std.process.spawn(io, .{
            .argv = try std.mem.concat(arena, []const u8, &.{ &.{ @import("paths").program, "--private", "--wait-ms", "200" }, flags }),
            .stdin = .pipe,
            .stdout = .pipe,
        });
        return .{ .arena = arena, .child = child, .reader = child.stdout.?.readerStreaming(io, try arena.alloc(u8, 4 << 20)) };
    }

    fn request(c: *Client, method: []const u8, params: anytype) !Data {
        var line: Io.Writer.Allocating = .init(c.arena);
        try std.json.Stringify.value(.{ .jsonrpc = "2.0", .id = method, .method = method, .params = params }, .{}, &line.writer);
        const answer = try c.send(line.written());
        try testing.expectEqualStrings(method, answer.get("id").?.string);
        return answer.get("result").?;
    }

    fn send(c: *Client, message: []const u8) !Data {
        try c.child.stdin.?.writeStreamingAll(io, message);
        try c.child.stdin.?.writeStreamingAll(io, "\n");
        return turret.data.parseJson(c.arena, (try c.reader.interface.takeDelimiter('\n')).?);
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
    var client: Client = try .start(arena, &.{});
    defer client.child.kill(io);

    const hello = try client.request("initialize", .{ .protocolVersion = "2025-06-18", .capabilities = .{} });
    try testing.expectEqualStrings("reticle", hello.get("serverInfo").?.get("name").?.string);
    const found = try client.call("discover", .{ .query = "fill form" });
    try expectStart("forms.fill({ at: string, fields: [{ node: int, text?: string|null, secret?: secret|null }]", found[0].get("text").?.string);

    const base = try std.fmt.allocPrint(arena, "const site = \"http://127.0.0.1:{d}\"\n", .{site.port});
    const slow = try std.mem.concat(arena, u8, &.{
        base,
        \\tabs.open({ url: site + "/form" })
        \\tabs.open({ url: site + "/slow" })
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

test "each limit refuses what is over it and lets the rest pass" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_]struct { [2][]const u8, []const u8, []const u8 }{
        .{
            .{ "--deny", "read.evaluate" },
            "tabs.open({}); try { read.evaluate({ script: \"1\" }) } catch e { return [e.code, e.message, read.text({}).text] }",
            "[\"ToolDenied\",\"`read.evaluate` was not called: the person who started this server does not allow it (denied)\",\"\"]",
        },
        .{
            .{ "--allow", "tabs.*" },
            "let n = tabs.open({}).tab; try { nav.reload({}) } catch e { return [n, e.code] }",
            "[1,\"ToolDenied\"]",
        },
        .{
            .{ "--page-loads", "2" },
            "for i in 0..2 { tabs.open({ url: \"about:blank\" }) }; try { nav.goto({ url: \"about:blank\" }) } catch e { return [e.code, e.message, len(tabs.list())] }",
            "[\"LoadsDenied\",\"`nav.goto` was not called: this server may load 2 pages, and has loaded 2\",2]",
        },
        .{
            .{ "--calls-per-minute", "3" },
            "for i in 0..3 { tabs.list() }; try { tabs.list() } catch e { return [e.code, e.message.contains(\"3 tools in a minute; go on in \")] }",
            "[\"RateDenied\",true]",
        },
        // What a normal task does is far below the usual limits.
        .{
            .{ "--wait-ms", "200" },
            "tabs.open({ url: \"about:blank\" }); for i in 0..500 { page.observe({}) }; for i in 0..30 { nav.goto({ url: \"about:blank\" }) }; return \"done\"",
            "\"done\"",
        },
    }) |case| {
        var client: Client = try .start(arena, &case[0]);
        defer client.child.kill(io);
        errdefer std.debug.print("{s} {s}\n", .{ case[0][0], case[0][1] });
        try testing.expectEqualStrings(case[2], try client.exec(case[1]));
    }
}

test "a message that is nested too deeply is refused before it is read" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var client: Client = try .start(arena_state.allocator(), &.{ "--json-depth", "3" });
    defer client.child.kill(io);
    try testing.expectEqualStrings("1", try client.exec("1"));
    const answer = try client.send("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\",\"params\":{\"a\":[[]]}}");
    try testing.expectEqualStrings("the message is nested deeper than 3 levels", answer.get("error").?.get("message").?.string);
    try testing.expectEqualStrings("1", try client.exec("1"));
}

test "an unknown tool and a missing argument are refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var client: Client = try .start(arena_state.allocator(), &.{});
    defer client.child.kill(io);
    for ([_][2][]const u8{
        .{ "tabs.open({}); nav.goto({})", "url" },
        .{ "tabs.open({}); nav.leave({})", "leave" },
        .{ "let a = {}; tabs.open({}); nav.goto(a)", "url" },
    }) |case| {
        const text = try client.exec(case[0]);
        errdefer std.debug.print("{s}\n", .{text});
        try testing.expect(std.mem.find(u8, text, case[1]) != null and std.mem.find(u8, text, " at 1:") != null);
    }
    const answer = try client.send("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"run\"}}");
    try testing.expectEqualStrings("unknown tool; the tools are discover, exec and resume", answer.get("error").?.get("message").?.string);
}
