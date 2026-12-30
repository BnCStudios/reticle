//! The built program.

const std = @import("std");
const media = @import("media");
const site_mod = @import("site");
const Client = @import("client.zig").Client;
const askAt = @import("http.zig").askAt;

const Io = std.Io;
const testing = std.testing;
const io = testing.io;
const program = @import("paths").program;

/// What the program with these arguments did.
const Run = struct {
    result: std.process.RunResult,

    fn of(args: []const []const u8) !Run {
        var argv: std.ArrayList([]const u8) = .empty;
        defer argv.deinit(testing.allocator);
        try argv.append(testing.allocator, program);
        try argv.appendSlice(testing.allocator, args);
        return .{ .result = try std.process.run(testing.allocator, io, .{ .argv = argv.items }) };
    }

    fn deinit(self: *const Run) void {
        testing.allocator.free(self.result.stdout);
        testing.allocator.free(self.result.stderr);
    }

    fn expect(self: *const Run, code: u8, stdout: []const u8, stderr: []const u8) !void {
        errdefer std.debug.print("{s}{s}\n", .{ self.result.stdout, self.result.stderr });
        try testing.expectEqual(std.process.Child.Term{ .exited = code }, self.result.term);
        try testing.expectEqualStrings(stdout, self.result.stdout);
        try testing.expectEqualStrings(stderr, self.result.stderr);
    }
};

test "the program explains itself" {
    for ([_]struct { []const []const u8, u8, []const u8 }{
        .{ &.{ program, "--help" }, 0, "Puppeteer" },
        .{ &.{ program, "serve", "--help" }, 0, "--allow-origin" },
        .{ &.{ program, "serve", "--port", "x" }, 2, "port" },
        .{ &.{ program, "serve", "--host", "site.example" }, 1, "reticle: " },
        .{ &.{ program, "--version" }, 0, "reticle/" },
        .{ &.{ program, "version" }, 0, "reticle/" },
        .{ &.{ program, "mcp", "--print-config", "emacs" }, 2, "cursor|vscode|claude-code" },
        .{ &.{ program, "mcp", "--deny-tool", "read.evalute" }, 1, "reticle: NoSuchTool" },
        .{ &.{ program, "serve", "--port", "0", "--mcp", "--deny-tool", "read.evalute" }, 1, "reticle: NoSuchTool" },
        .{ &.{ program, "html" }, 2, "--url" },
        .{ &.{ program, "html", "a.example", "b.example" }, 2, "--url" },
        .{ &.{ program, "screenshot", "about:blank", "--json" }, 2, "--out" },
        .{ &.{ program, "pdf", "about:blank", "--json" }, 2, "--out" },
        .{ &.{ program, "pdf", "about:blank", "--margin", "150" }, 2, "no room" },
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

test "the settings for an agent start this program" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const run: Run = try .of(&.{ "mcp", "--files", "--print-config", "claude-code" });
    defer run.deinit();
    try testing.expect(std.mem.find(u8, run.result.stderr, "claude mcp add --transport stdio reticle -- ") != null);
    const Settings = struct { mcpServers: struct { reticle: struct { type: []const u8, command: []const u8, args: []const []const u8 } } };
    const server = (try std.json.parseFromSliceLeaky(Settings, arena.allocator(), run.result.stdout, .{})).mcpServers.reticle;
    try testing.expect(std.fs.path.isAbsolute(server.command));
    // What it says is enough to start the server: at the end of its input it ends without a mistake.
    const argv = try std.mem.concat(arena.allocator(), []const u8, &.{ &.{server.command}, server.args });
    var child = try std.process.spawn(io, .{ .argv = argv, .stdin = .ignore, .stdout = .ignore, .stderr = .ignore });
    defer child.kill(io);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, try child.wait(io));
    try testing.expectEqualStrings("--files", server.args[1]);
}

const page_html =
    \\<!doctype html><title>A "title"</title><body style="margin: 0"><p id="p"></p><script>document.getElementById('p').textContent = 'made < here'</script>
    \\<div style="height: 1000px; width: 900px; background: #ff0000"></div></body>
;

test "a page as PDF" {
    var site: site_mod.Server = undefined;
    try site.start(testing.allocator, io, &.{.{ "/page", .{ .headers = "Content-Type: text/html\r\n", .body = "<title>Two</title><p><a href=\"other?a\">Other</a> <a href=\"page#end\">End</a><div style=\"height: 1200px\"></div><p id=\"end\">End" } }});
    defer site.stop();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/page", .{site.port});
    {
        const run: Run = try .of(&.{ "pdf", "--format", "letter", "--landscape", url });
        defer run.deinit();
        const bytes = run.result.stdout;
        try testing.expectEqualStrings("", run.result.stderr);
        try testing.expect(std.mem.startsWith(u8, bytes, "%PDF-1.7\n"));
        const link = try std.fmt.allocPrint(arena, "/URI(http://127.0.0.1:{d}/other?a)", .{site.port});
        for ([_][]const u8{ link, "/MediaBox[0 0 792 612 ]", "/Count 2>>", "/Dest[", "/Title<FEFF00540077006F>", "\n%%EOF\n" }) |part| {
            errdefer std.debug.print("no {s}\n", .{part});
            try testing.expect(std.mem.find(u8, bytes, part) != null);
        }
    }
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path, "a.pdf" });
    const run: Run = try .of(&.{ "pdf", "--json", "--scale", "0.5", "-o", file, url });
    defer run.deinit();
    try run.expect(0, try std.fmt.allocPrint(arena, "{{\"url\":\"{s}\",\"title\":\"Two\",\"status\":200,\"settled\":true,\"pages\":1,\"complete\":true}}\n", .{url}), "");
    try testing.expect(std.mem.startsWith(u8, try tmp.dir.readFileAlloc(io, "a.pdf", arena, .unlimited), "%PDF-"));
}

test "a downscaled filtered group leaves room for later PDF pictures" {
    const html = "<!doctype html><body style='margin:0'><div style='transform-origin:0 0;transform:scale(0.01)'>" ++
        "<div style='width:100px;height:100px;filter:grayscale(1);background:red'></div></div>" ++
        "<div style='width:50px;height:50px;filter:grayscale(1);background:blue'></div>";
    var site: site_mod.Server = undefined;
    try site.start(testing.allocator, io, &.{.{ "/", .{ .headers = "Content-Type: text/html\r\n", .body = html } }});
    defer site.stop();
    const url = try std.fmt.allocPrint(testing.allocator, "http://127.0.0.1:{d}/", .{site.port});
    defer testing.allocator.free(url);
    const run: Run = try .of(&.{ "pdf", url });
    defer run.deinit();
    try testing.expectEqualStrings("", run.result.stderr);
    try testing.expectEqual(2, std.mem.count(u8, run.result.stdout, "/ColorSpace/DeviceRGB"));
}

test "first paint of a raster image agrees in CLI, full page and CDP" {
    const html = "<body style='margin:0'><img width=16 height=16 src='data:image/png;base64," ++
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='>";
    var world: @import("client.zig").World = undefined;
    try world.start(&.{.{ "/", .{ .headers = "Content-Type: text/html\r\n", .body = html } }}, .{});
    defer world.stop();
    const url = try world.url("/");
    defer testing.allocator.free(url);
    const client = try world.client();
    defer client.close();
    const arena = client.arena.allocator();
    const page = try client.openPage();
    _ = try page.call("Emulation.setDeviceMetricsOverride", "{\"width\":64,\"height\":48,\"deviceScaleFactor\":1,\"mobile\":false}");
    _ = try page.call("Page.enable", "{}");
    _ = try page.call("Runtime.runIfWaitingForDebugger", "{}");
    _ = try page.go(url);
    _ = try client.event(page.session, "Page.loadEventFired");
    const data = (try page.call("Page.captureScreenshot", "{}")).object.get("data").?.string;
    const decoder = std.base64.standard.Decoder;
    const bytes = try arena.alloc(u8, try decoder.calcSizeForSlice(data));
    try decoder.decode(bytes, data);
    const reference = try media.png.decode(arena, bytes, .{}, .straight);
    const at = (8 * 64 + 8) * 4;
    try testing.expect(reference.pixels[at + 1] > reference.pixels[at]);
    for ([_]bool{ false, true }) |full| {
        const args = [_][]const u8{ "screenshot", url, "--width=64", "--height=48", "--full-page" };
        const run: Run = try .of(args[0..if (full) args.len else args.len - 1]);
        defer run.deinit();
        try testing.expectEqualStrings("", run.result.stderr);
        const picture = try media.png.decode(arena, run.result.stdout, .{}, .straight);
        try testing.expectEqual(reference.width, picture.width);
        try testing.expectEqual(reference.height, picture.height);
        try testing.expectEqualSlices(u8, reference.pixels, picture.pixels);
    }
}

test "a page as HTML, as Markdown and as a picture" {
    const html = "Content-Type: text/html\r\n";
    var site: site_mod.Server = undefined;
    try site.start(testing.allocator, io, &.{
        .{ "/page", .{ .headers = html, .body = page_html } },
        .{ "/gone", .{ .status = "410 Gone", .headers = html, .body = "<p>It was here." } },
        .{ "/busy", .{ .headers = html, .body = "<p>So far<script>fetch('/never')</script>" } },
        .{ "/never", .{ .delay_ms = 60_000 } },
        .{ "/file", .{ .headers = "Content-Type: application/pdf\r\n" } },
    });
    defer site.stop();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const start = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{site.port});
    const url = try std.mem.concat(arena, u8, &.{ start, "/page" });
    {
        const run: Run = try .of(&.{ "html", url });
        defer run.deinit();
        try run.expect(0, "<!DOCTYPE html><html><head><title>A \"title\"</title></head><body style=\"margin: 0\"><p id=\"p\">made &lt; here</p><script>document.getElementById('p').textContent = 'made < here'</script>\n" ++
            "<div style=\"height: 1000px; width: 900px; background: #ff0000\"></div></body></html>\n", "");
    }
    {
        const run: Run = try .of(&.{ "markdown", "--json", url });
        defer run.deinit();
        try run.expect(0, try std.fmt.allocPrint(arena, "{{\"url\":\"{s}\",\"title\":\"A \\\"title\\\"\",\"status\":200,\"settled\":true,\"markdown\":\"made < here\\n\"}}\n", .{url}), "");
    }
    {
        const run: Run = try .of(&.{ "markdown", try std.mem.concat(arena, u8, &.{ start, "/gone" }) });
        defer run.deinit();
        try run.expect(0, "It was here.\n", "reticle: the server answered 410\n");
    }
    {
        const run: Run = try .of(&.{ "markdown", "--timeout-ms", "300", try std.mem.concat(arena, u8, &.{ start, "/busy" }) });
        defer run.deinit();
        try run.expect(0, "So far\n", "reticle: the page was still busy after 300 ms\n");
    }
    {
        const run: Run = try .of(&.{ "html", try std.mem.concat(arena, u8, &.{ start, "/file" }) });
        defer run.deinit();
        try run.expect(1, "", try std.fmt.allocPrint(arena, "reticle: UnsupportedContentType: {s}/file\n", .{start}));
    }

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io, ".", arena);
    const picture = try std.fs.path.join(arena, &.{ dir, "page.png" });
    for ([_]struct { []const []const u8, [2]u32 }{
        .{ &.{}, .{ 640, 480 } },
        .{ &.{"--full-page"}, .{ 900, 1050 } },
    }) |case| {
        const args = try std.mem.concat(arena, []const u8, &.{ &.{ "screenshot", url, "-o", picture, "--json", "--width=640", "--height", "480" }, case[0] });
        const run: Run = try .of(args);
        defer run.deinit();
        try testing.expectEqualStrings("", run.result.stderr);
        const answer = try std.json.parseFromSliceLeaky(struct { url: []const u8, title: []const u8, status: u16, settled: bool, width: u32, height: u32 }, arena, run.result.stdout, .{});
        try testing.expectEqual(case[1][0], answer.width);
        // The first line is as high as the font of this computer has it.
        try testing.expect(answer.height == case[1][1] or (case[1][1] > 1000 and answer.height > 1000 and answer.height < 1100));
        const png = try tmp.dir.readFileAlloc(io, "page.png", arena, .limited(64 << 20));
        const decoded = try media.png.decode(arena, png, .{}, .straight);
        try testing.expectEqual(answer.width, decoded.width);
        try testing.expectEqual(answer.height, decoded.height);
        const middle = (@as(usize, decoded.height / 2) * decoded.width + 100) * 4;
        try testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, decoded.pixels[middle..][0..4]);
    }

    // A file, by its path and to a file.
    try tmp.dir.writeFile(io, .{ .sub_path = "a b.html", .data = "<h2>Of a file</h2>" });
    const target = try std.fs.path.join(arena, &.{ dir, "out.md" });
    const run: Run = try .of(&.{ "markdown", try std.fs.path.join(arena, &.{ dir, "a b.html" }), "-o", target });
    defer run.deinit();
    try run.expect(0, "", "");
    try testing.expectEqualStrings("## Of a file\n", try tmp.dir.readFileAlloc(io, "out.md", arena, .limited(100)));
}

test "an agent over standard input and output" {
    var child = try std.process.spawn(io, .{ .argv = &.{ program, "mcp", "--files" }, .stdin = .pipe, .stdout = .pipe });
    defer child.kill(io);
    try child.stdin.?.writeStreamingAll(io, agent_messages[0] ++ "\n" ++ agent_messages[1] ++ "\n" ++ agent_messages[2] ++ "\n");
    child.stdin.?.close(io);
    child.stdin = null;
    var buffer: [4096]u8 = undefined;
    var reader = child.stdout.?.readerStreaming(io, &buffer);
    const all = try reader.interface.allocRemaining(testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(all);
    errdefer std.debug.print("{s}\n", .{all});
    // The second message needs no answer.
    try testing.expectEqual(2, std.mem.count(u8, all, "\n"));
    try testing.expect(std.mem.indexOf(u8, all, "\"protocolVersion\":\"2025-06-18\"") != null);
    try testing.expect(std.mem.indexOf(u8, all, agent_result) != null);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, try child.wait(io));
}

const open_message = "{{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{{\"name\":\"exec\",\"arguments\":{{\"script\":\"return tabs.open({{ url: '{s}' }})\"}}}}}}";

test "an agent goes only where a person allowed it" {
    for ([_]struct { []const []const u8, []const u8, []const u8 }{
        .{ &.{ program, "mcp" }, "http://127.0.0.1:1/", "PrivateIpBlocked" },
        .{ &.{ program, "mcp", "--private" }, "http://127.0.0.1:1/", "ConnectionRefused" },
        .{ &.{ program, "mcp" }, "file:///c:/nothing-here", "AccessDenied" },
        .{ &.{ program, "mcp", "--files" }, "file:///c:/nothing-here", "FileNotFound" },
        .{ &.{ program, "mcp", "--deny-tool", "tabs.*" }, "about:blank", "ToolDenied" },
        .{ &.{ program, "mcp", "--allow-tool", "nav.*", "--allow-tool", "tabs.close" }, "about:blank", "ToolDenied" },
        .{ &.{ program, "mcp", "--max-page-loads", "0" }, "about:blank", "LoadsDenied" },
        .{ &.{ program, "mcp", "--calls-per-minute", "0" }, "about:blank", "RateDenied" },
        .{ &.{ program, "mcp", "--max-json-depth", "2" }, "about:blank", "nested deeper than 2 levels" },
        .{ &.{ program, "mcp", "--allow-tool", "tabs.open", "--max-page-loads", "1", "--max-json-depth", "3" }, "about:blank", "settled" },
    }) |case| {
        const script = try std.fmt.allocPrint(testing.allocator, "return tabs.open({{ url: '{s}' }})", .{case[1]});
        defer testing.allocator.free(script);
        try expectAgent(case[0], script, case[2]);
    }
}

/// The program with these arguments answers a script of an agent with something that has `part`.
fn expectAgent(argv: []const []const u8, script: []const u8, part: []const u8) !void {
    const message = try std.fmt.allocPrint(testing.allocator, "{{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{{\"name\":\"exec\",\"arguments\":{{\"script\":\"{s}\"}}}}}}\n", .{script});
    defer testing.allocator.free(message);
    var child = try std.process.spawn(io, .{ .argv = argv, .stdin = .pipe, .stdout = .pipe });
    defer child.kill(io);
    try child.stdin.?.writeStreamingAll(io, message);
    child.stdin.?.close(io);
    child.stdin = null;
    var buffer: [4096]u8 = undefined;
    var reader = child.stdout.?.readerStreaming(io, &buffer);
    const all = try reader.interface.allocRemaining(testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(all);
    errdefer std.debug.print("{s}\n", .{all});
    try testing.expect(std.mem.indexOf(u8, all, part) != null);
}

test "each command that opens pages takes a profile" {
    var site: site_mod.Server = undefined;
    try site.start(testing.allocator, io, &.{.{ "/", .{ .headers = "Content-Type: text/html\r\n", .body = "<p>Page" } }});
    defer site.stop();
    for ([_][]const u8{ "html", "markdown", "screenshot", "pdf", "crawl" }) |name| for ([_]?[]const u8{ null, "compat", "privacy" }) |profile| {
        errdefer std.debug.print("{s} {?s}\n", .{ name, profile });
        var buf: [2][64]u8 = undefined;
        const url = try std.fmt.bufPrint(&buf[0], "http://127.0.0.1:{d}/?{s}-{?s}", .{ site.port, name, profile });
        const run: Run = try .of(if (profile) |chosen| &.{ name, url, "--profile", chosen } else &.{ name, url });
        defer run.deinit();
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, run.result.term);
        const asked = site.request(try std.fmt.bufPrint(&buf[1], "GET /?{s}-{?s} ", .{ name, profile })) orelse return error.NotAsked;
        const is_private = std.mem.eql(u8, profile orelse "", "privacy");
        try testing.expectEqualDeep(@as(?[]const u8, if (is_private) "1" else null), site_mod.headerOf(asked, "sec-gpc"));
    };
    var robots: [2]usize = @splat(0);
    for (site.requests.items) |asked| if (std.mem.startsWith(u8, asked, "GET /robots.txt ")) {
        robots[@intFromBool(site_mod.headerOf(asked, "sec-gpc") != null)] += 1;
    };
    try testing.expectEqual([2]usize{ 2, 1 }, robots);
    const script = "tabs.open({ url: 'data:text/html,<p id=p></p><script>p.textContent = `asks ${navigator.globalPrivacyControl}`</script>' })\\nreturn read.markdown({}).text";
    try expectAgent(&.{ program, "mcp" }, script, "asks undefined");
    try expectAgent(&.{ program, "mcp", "--profile", "privacy" }, script, "asks true");

    // Agents over HTTP have a host of their own.
    const message = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"exec\",\"arguments\":{\"script\":\"" ++ script ++ "\"}}}";
    const request = std.fmt.comptimePrint("POST /mcp HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: {d}\r\n\r\n{s}", .{ message.len, message });
    var child = try std.process.spawn(io, .{ .argv = &.{ program, "serve", "--port", "0", "--mcp", "--profile", "privacy" }, .stderr = .pipe });
    defer child.kill(io);
    var buffer: [1024]u8 = undefined;
    var reader = child.stderr.?.readerStreaming(io, &buffer);
    const port, _ = try placeOf(try reader.interface.takeDelimiterExclusive('\n'));
    const answer = try askAt(port, request);
    defer testing.allocator.free(answer);
    errdefer std.debug.print("{s}\n", .{answer});
    try testing.expect(std.mem.find(u8, answer, "asks true") != null);
}

pub const agent_messages = [3][]const u8{
    "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\",\"capabilities\":{},\"clientInfo\":{\"name\":\"test\",\"version\":\"1\"}}}",
    "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}",
    "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"exec\",\"arguments\":{\"script\":\"tabs.open({ url: 'data:text/html,<h1>Agent</h1>' })\\nreturn read.markdown({}).text\"}}}",
};
pub const agent_result = "# Agent";

/// What the first line of a server says.
fn placeOf(line: []const u8) !struct { u16, []const u8 } {
    const rest = std.mem.cutPrefix(u8, line, "DevTools listening on ws://127.0.0.1:").?;
    const slash = std.mem.indexOfScalar(u8, rest, '/').?;
    return .{ try std.fmt.parseInt(u16, rest[0..slash], 10), rest[slash..] };
}

test "agents over HTTP have the same limits" {
    const message = std.fmt.comptimePrint(open_message, .{"about:blank"});
    const request = std.fmt.comptimePrint("POST /mcp HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: {d}\r\n\r\n{s}", .{ message.len, message });
    // What the first call says, and what the second one says.
    for ([_]struct { []const []const u8, []const u8, []const u8 }{
        .{ &.{ "--allow-tool", "nav.*", "--deny-tool", "nav.back" }, "ToolDenied", "ToolDenied" },
        .{ &.{ "--deny-tool", "tabs.*" }, "ToolDenied", "ToolDenied" },
        .{ &.{ "--max-page-loads", "1" }, "settled", "LoadsDenied" },
        .{ &.{ "--calls-per-minute", "1" }, "settled", "RateDenied" },
        .{ &.{ "--max-json-depth", "2" }, "nested deeper than 2 levels", "nested deeper than 2 levels" },
        .{ &.{ "--allow-tool", "tabs.open", "--max-page-loads", "200000", "--calls-per-minute", "6000", "--max-json-depth", "3" }, "settled", "settled" },
    }) |case| {
        const argv = try std.mem.concat(testing.allocator, []const u8, &.{ &.{ program, "serve", "--port", "0", "--mcp" }, case[0] });
        defer testing.allocator.free(argv);
        var child = try std.process.spawn(io, .{ .argv = argv, .stderr = .pipe });
        defer child.kill(io);
        var buffer: [1024]u8 = undefined;
        var reader = child.stderr.?.readerStreaming(io, &buffer);
        const port, _ = try placeOf(try reader.interface.takeDelimiterExclusive('\n'));
        for ([_][]const u8{ case[1], case[2] }) |expected| {
            const answer = try askAt(port, request);
            defer testing.allocator.free(answer);
            errdefer std.debug.print("{s} {s}\n{s}\n", .{ case[0][0], case[0][1], answer });
            try testing.expect(std.mem.indexOf(u8, answer, expected) != null);
        }
    }
}

test "a client starts the program, uses it and ends it" {
    var child = try std.process.spawn(io, .{ .argv = &.{ program, "serve", "--port", "0", "--width", "500", "--profile", "privacy" }, .stderr = .pipe });
    defer child.kill(io);
    var buffer: [1024]u8 = undefined;
    var reader = child.stderr.?.readerStreaming(io, &buffer);
    const line = try reader.interface.takeDelimiterExclusive('\n');
    const port, const path = try placeOf(line);
    const client: *Client = try .connect(port, path);
    defer client.close();
    const page = try client.openPage();
    _ = try page.go("data:text/html,<title>Real</title>");
    try page.expect("document.title + innerWidth + navigator.globalPrivacyControl", "Real500true");
    _ = try client.call(null, "Browser.close", "{}");
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, try child.wait(io));
}
