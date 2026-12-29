//! `reticle crawl` with servers of this computer.

const std = @import("std");
const host_mod = @import("host");
const site_mod = @import("site");
const command = @import("../command.zig");
const crawl_mod = @import("../crawl.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const testing = std.testing;
const io = testing.io;
const program = @import("paths").program;

const html = "Content-Type: text/html\r\n";

const Crawled = struct {
    out: Io.Writer.Allocating,
    notes: Io.Writer.Allocating,
    failure: ?anyerror = null,

    fn of(options: command.Crawling, spaces: []const host_mod.SpaceOverride) !Crawled {
        var self: Crawled = .{ .out = .init(testing.allocator), .notes = .init(testing.allocator) };
        errdefer self.deinit();
        crawl_mod.crawlTo(testing.allocator, io, &options, spaces, &self.out.writer, &self.notes.writer) catch |err| {
            if (err != error.Reported) return err;
            self.failure = err;
        };
        return self;
    }

    fn deinit(self: *Crawled) void {
        self.out.deinit();
        self.notes.deinit();
    }

    /// `path`, a colon, and the title or the error, for each line.
    fn expect(self: *Crawled, expected: []const u8) !void {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        errdefer std.debug.print("{s}{s}\n", .{ self.out.written(), self.notes.written() });
        var got: std.ArrayList(u8) = .empty;
        var lines = std.mem.tokenizeScalar(u8, self.out.written(), '\n');
        while (lines.next()) |line| {
            const Line = struct { url: []const u8, title: []const u8 = "", @"error": []const u8 = "" };
            const it = try std.json.parseFromSliceLeaky(Line, arena.allocator(), line, .{ .ignore_unknown_fields = true });
            const start = if (std.mem.indexOf(u8, it.url, "://")) |scheme| scheme + 3 else 0;
            const path = it.url[std.mem.indexOfScalarPos(u8, it.url, start, '/') orelse 0 ..];
            try got.print(arena.allocator(), "{s}{s}:{s}{s}", .{ if (got.items.len > 0) " " else "", path, it.title, it.@"error" });
        }
        try testing.expectEqualStrings(expected, got.items);
    }
};

/// The address of `path` on the server.
fn at(arena: Allocator, site: *const site_mod.Server, path: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "http://127.0.0.1:{d}{s}", .{ site.port, path });
}

fn addresses(arena: Allocator, site: *const site_mod.Server, paths: []const []const u8) ![]const []const u8 {
    const out = try arena.alloc([]const u8, paths.len);
    for (paths, out) |path, *url| url.* = try at(arena, site, path);
    return out;
}

fn asked(site: *site_mod.Server, path: []const u8) usize {
    site.lock.lockUncancelable(io);
    defer site.lock.unlock(io);
    var count: usize = 0;
    for (site.requests.items) |text| {
        const target = std.mem.cutPrefix(u8, text, "GET ") orelse continue;
        count += @intFromBool(std.mem.startsWith(u8, target, path) and target[path.len] == ' ');
    }
    return count;
}

const tree = [_]site_mod.Route{
    .{ "/robots.txt", .{ .body = "User-agent: *\nDisallow: /no\n" } },
    // The first pages are the slowest, so that the later ones wait for them.
    .{ "/", .{ .headers = html, .delay_ms = 100, .body = "<title>start</title><a href=a#x>A</a><a href='/a'>again</a><a href=/b>B</a><a href=/no/x>no</a>" ++
        "<a href='http://other.invalid/'>out</a><a href=mailto:x@y>mail</a><a href='http://['>bad</a><a>none</a><map><area href=/c></map>" ++
        "<script>const l = document.createElement('a'); l.href = '/made'; document.body.append(l)</script>" } },
    .{ "/a", .{ .headers = html, .delay_ms = 200, .body = "<title>a</title><a href=/d>D</a><a href=/>home</a>" } },
    .{ "/b", .{ .headers = html, .delay_ms = 50, .body = "<title>b</title><base href=/deep/><a href=d>D</a><a href=/moved>M</a>" } },
    .{ "/c", .{ .status = "404 Not Found", .headers = html, .body = "<title>c</title><a href=/c/more>more</a>" } },
    .{ "/made", .{ .headers = html, .body = "<title>made</title><a href=/pic>P</a>" } },
    .{ "/d", .{ .headers = html, .body = "<title>d</title>" } },
    .{ "/deep/d", .{ .headers = html, .body = "<title>deep</title>" } },
    .{ "/moved", .{ .status = "302 Found", .headers = "Location: /no/y\r\n" } },
    .{ "/no/y", .{ .headers = html, .body = "<title>secret</title>" } },
    .{ "/pic", .{ .headers = "Content-Type: application/pdf\r\n" } },
};
const whole_tree = "/:start /a:a /b:b /c:c /made:made /d:d /deep/d:deep /moved:RobotsDenied /pic:UnsupportedContentType";

test "a crawl reads the same pages in the same order, however many at a time" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var site: site_mod.Server = undefined;
    try site.start(testing.allocator, io, &tree);
    defer site.stop();
    const start = try addresses(arena, &site, &.{ "/", "/#same" });

    var first: ?[]const u8 = null;
    for ([_]u32{ 1, 2, 7 }) |jobs| {
        var crawled: Crawled = try .of(.{ .url = start, .jobs = jobs, .format = .both }, &.{});
        defer crawled.deinit();
        try crawled.expect(whole_tree);
        try testing.expectEqualStrings("", crawled.notes.written());
        if (first) |text| try testing.expectEqualStrings(text, crawled.out.written()) else first = try arena.dupe(u8, crawled.out.written());
    }
    // Once for all pages of a crawl.
    try testing.expectEqual(3, asked(&site, "/robots.txt"));
    try testing.expectEqual(3, asked(&site, "/a"));
    try testing.expectEqual(0, asked(&site, "/no/x"));
    try testing.expectEqual(0, asked(&site, "/c/more"));

    for ([_]struct { command.Crawling, []const u8, []const u8 }{
        .{ .{ .url = start, .depth = 0 }, "/:start", "" },
        .{ .{ .url = start, .depth = 1 }, "/:start /a:a /b:b /c:c /made:made", "" },
        .{ .{ .url = start, .@"max-pages" = 6 }, "/:start /a:a /b:b /c:c /made:made /d:d", "reticle: there was more to read than 6 pages, see --max-pages\n" },
        .{ .{ .url = start, .@"ignore-robots" = true, .depth = 1 }, "/:start /a:a /b:b /no/x: /c:c /made:made", "" },
        .{ .{ .url = try addresses(arena, &site, &.{ "/no/y", "/d" }) }, "/no/y:RobotsDenied /d:d", "" },
        .{ .{ .url = &.{ "about:blank", "no such file", "data:,x" } }, "about:blank:UnsupportedScheme no such file:FileNotFound data:,x:UnsupportedScheme", "reticle: there was no page\n" },
    }) |case| {
        var crawled: Crawled = try .of(case[0], &.{});
        defer crawled.deinit();
        try crawled.expect(case[1]);
        try testing.expectEqualStrings(case[2], crawled.notes.written());
        try testing.expectEqual(std.mem.endsWith(u8, case[2], "no page\n"), crawled.failure != null);
    }
}

test "a crawl writes files that stay in their directory" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var site: site_mod.Server = undefined;
    try site.start(testing.allocator, io, &.{
        .{ "/", .{ .headers = html, .body = "<p>One<a href='/x/%2e%2e%2f..%5c..%5cCON'>1</a><a href='/A'>2</a><a href='/a'>3</a>" } },
        .{ "/x/..%2F..%5C..%5CCON", .{ .headers = html, .body = "<p>Two" } },
        .{ "/A", .{ .headers = html, .body = "<p>Three" } },
        .{ "/a", .{ .headers = html, .body = "<p>Four" } },
    });
    defer site.stop();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const top = try tmp.dir.realPathFileAlloc(io, ".", arena);
    var crawled: Crawled = try .of(.{ .url = try addresses(arena, &site, &.{"/"}), .out = try std.fs.path.join(arena, &.{ top, "in", "pages" }), .format = .both }, &.{});
    defer crawled.deinit();
    errdefer std.debug.print("{s}\n", .{crawled.out.written()});

    var pages = try tmp.dir.openDir(io, "in/pages", .{ .iterate = true });
    defer pages.close(io);
    var count: usize = 0;
    var it = pages.iterate();
    while (try it.next(io)) |file| count += @intFromBool(file.kind == .file);
    try testing.expectEqual(8, count);
    var others = tmp.dir.iterate();
    while (try others.next(io)) |file| try testing.expectEqualStrings("in", file.name);
    var lines = std.mem.tokenizeScalar(u8, crawled.out.written(), '\n');
    for ([_][]const u8{ "One", "Two", "Three", "Four" }) |text| {
        const line = try std.json.parseFromSliceLeaky(struct { markdown_file: []const u8, html_file: []const u8 }, arena, lines.next().?, .{ .ignore_unknown_fields = true });
        const markdown = try pages.readFileAlloc(io, line.markdown_file, arena, .limited(1000));
        try testing.expect(std.mem.startsWith(u8, markdown, text));
        try testing.expect(std.mem.indexOf(u8, try pages.readFileAlloc(io, line.html_file, arena, .limited(1000)), text) != null);
    }
}

test "a crawl asks a server for so much at a time" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var site: site_mod.Server = undefined;
    const page: site_mod.Answer = .{ .headers = html, .delay_ms = 20, .body = "<img src=/i1><img src=/i2><img src=/i3>" };
    try site.start(testing.allocator, io, &.{ .{ "/", page }, .{ "/1", page }, .{ "/2", page }, .{ "/3", page }, .{ "/4", page } });
    defer site.stop();
    var crawled: Crawled = try .of(.{ .url = try addresses(arena, &site, &.{ "/", "/1", "/2", "/3", "/4" }), .jobs = 5, .@"per-host" = 2 }, &.{});
    defer crawled.deinit();
    try crawled.expect("/: /1: /2: /3: /4:");
    try testing.expectEqual(2, site.most_active);
}

test "a page of a public server leads a crawl to no private one" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var private: site_mod.Server = undefined;
    try private.start(testing.allocator, io, &.{.{ "/", .{ .headers = html, .body = "<title>private</title>" } }});
    defer private.stop();
    const target = try at(arena, &private, "/");
    var public: site_mod.Server = undefined;
    // The same server over https is not named as a public one here, as if its name led somewhere else by now.
    var body: [200]u8 = undefined;
    var routes = [_]site_mod.Route{
        .{ "/", .{ .headers = html } },
        .{ "/redirect", .{ .status = "302 Found", .headers = try std.fmt.allocPrint(arena, "Location: {s}\r\n", .{target}) } },
        .{ "/script", .{ .headers = html, .body = try std.fmt.allocPrint(arena, "<title>stays</title><script>location.href = '{s}'</script>", .{target}) } },
        .{ "/file", .{ .status = "302 Found", .headers = "Location: file:///etc/passwd\r\n" } },
        .{ "/file2", .{ .headers = html, .body = "<title>stays</title><script>location.href = 'file:///etc/passwd'</script>" } },
    };
    try public.start(testing.allocator, io, &routes);
    defer public.stop();
    routes[0][1].body = try std.fmt.bufPrint(&body, "<title>start</title><a href={s}>x</a><a href=/redirect>x</a><a href=/script>x</a><a href='https://127.0.0.1:{d}/tls'>x</a><a href=/file>x</a><a href=/file2>x</a>", .{ target, public.port });
    const start = try at(arena, &public, "/");
    const spaces = [_]host_mod.SpaceOverride{.{ .server = start[0 .. start.len - 1], .space = .public }};
    {
        var crawled: Crawled = try .of(.{ .url = &.{start}, .@"ignore-robots" = true }, &spaces);
        defer crawled.deinit();
        try crawled.expect("/:start /redirect:PrivateIpBlocked /script:stays /tls:PrivateIpBlocked /file:UnsupportedScheme /file2:stays");
        try testing.expectEqual(0, private.count());
    }
    // A person may name the private one as well, which does not open it for the pages of the other.
    var crawled: Crawled = try .of(.{ .url = &.{ start, target }, .depth = 1 }, &spaces);
    defer crawled.deinit();
    try crawled.expect("/:start /:private /redirect:PrivateIpBlocked /script:stays /tls:RobotsUnreachable /file:UnsupportedScheme /file2:stays");
    try testing.expectEqual(1, asked(&private, "/"));
}

test "a crawl reads nothing of a server that fails to say what may be read" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var site: site_mod.Server = undefined;
    var routes = [_]site_mod.Route{
        .{ "/robots.txt", .{ .status = "503 Service Unavailable" } },
        .{ "/", .{ .headers = html, .body = "<title>t</title>" } },
        .{ "/r", .{ .body = "User-agent: reticle\nDisallow: /" } },
    };
    try site.start(testing.allocator, io, &routes);
    defer site.stop();
    const start = try addresses(arena, &site, &.{"/"});
    for ([_]struct { site_mod.Answer, bool, []const u8 }{
        .{ .{ .status = "503 Service Unavailable" }, false, "/:RobotsUnreachable" },
        .{ .{ .status = "503 Service Unavailable" }, true, "/:t" },
        .{ .{ .status = "403 Forbidden" }, false, "/:t" },
        .{ .{ .status = "302 Found", .headers = "Location: /r\r\n" }, false, "/:RobotsDenied" },
        .{ .{ .status = "302 Found", .headers = "Location: /robots.txt\r\n" }, false, "/:t" },
    }) |case| {
        routes[0][1] = case[0];
        const before = asked(&site, "/");
        var crawled: Crawled = try .of(.{ .url = start, .@"ignore-robots" = case[1] }, &.{});
        defer crawled.deinit();
        try crawled.expect(case[2]);
        try testing.expectEqual(before + @intFromBool(std.mem.endsWith(u8, case[2], ":t")), asked(&site, "/"));
    }
}

test "the program reads what to crawl from its input" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var site: site_mod.Server = undefined;
    try site.start(testing.allocator, io, &tree);
    defer site.stop();
    const input = try std.fmt.allocPrint(arena, "{s}\r\n\n  {s}\nfile:///etc/passwd\nhttp://a/{s}\n{s}", .{ try at(arena, &site, "/d"), try at(arena, &site, "/deep/d"), &@as([20_000]u8, @splat('x')), try at(arena, &site, "/made") });
    var child = try std.process.spawn(io, .{ .argv = &.{ program, "crawl", "-", "-j", "3", "--depth=0" }, .stdin = .pipe, .stdout = .pipe });
    defer child.kill(io);
    try child.stdin.?.writeStreamingAll(io, input);
    child.stdin.?.close(io);
    child.stdin = null;
    var buffer: [4096]u8 = undefined;
    var reader = child.stdout.?.readerStreaming(io, &buffer);
    var crawled: Crawled = .{ .out = .init(testing.allocator), .notes = .init(testing.allocator) };
    defer crawled.deinit();
    _ = try reader.interface.streamRemaining(&crawled.out.writer);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, try child.wait(io));
    try crawled.expect("/d:d /deep/d:deep /etc/passwd:UnsupportedScheme /" ++ @as([191]u8, @splat('x')) ++ ":InvalidUrl /made:made");

    for ([_][]const []const u8{ &.{ program, "crawl" }, &.{ program, "crawl", "a.example", "-j0" }, &.{ program, "crawl", "a.example", "--max-pages=0" } }) |argv| {
        const result = try std.process.run(testing.allocator, io, .{ .argv = argv });
        defer testing.allocator.free(result.stdout);
        defer testing.allocator.free(result.stderr);
        try testing.expectEqual(std.process.Child.Term{ .exited = 2 }, result.term);
    }
}
