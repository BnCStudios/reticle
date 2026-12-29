//! Parts that need no network, and pages made of files.

const std = @import("std");
const host_mod = @import("host");

const Context = host_mod.Context;
const Host = host_mod.Host;
const Page = host_mod.Page;
const testing = std.testing;

test {
    _ = @import("tests_intercept.zig");
    _ = @import("tests_network.zig");
    _ = @import("tests_profile.zig");
    _ = @import("tests_steps.zig");
}

/// A directory of the test and a page.
const Files = struct {
    tmp: testing.TmpDir,
    host: Host,
    context: Context,
    page: *Page,

    fn init(self: *Files, options: host_mod.Options) !void {
        self.tmp = testing.tmpDir(.{});
        errdefer self.tmp.cleanup();
        try self.tmp.dir.createDirPath(testing.io, "in/deep");
        self.host = try .init(testing.allocator, testing.io, options);
        self.context = .init(testing.allocator);
        self.page = try .create(&self.host, &self.context, .{});
    }

    fn deinit(self: *Files) void {
        self.page.destroy();
        self.context.deinit();
        self.host.deinit();
        self.tmp.cleanup();
    }

    fn write(self: *Files, path: []const u8, text: []const u8) !void {
        try self.tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = text });
    }

    fn url(self: *Files, path: []const u8) ![]u8 {
        const whole = try self.tmp.dir.realPathFileAlloc(testing.io, path, testing.allocator);
        defer testing.allocator.free(whole);
        return host_mod.addressOf(testing.allocator, testing.io, whole);
    }

    fn goto(self: *Files, path: []const u8) !host_mod.Visit {
        const address = try self.url(path);
        defer testing.allocator.free(address);
        return self.page.goto(address, .{});
    }
};

fn expectJs(page: *Page, script: []const u8, expected: []const u8) !void {
    errdefer std.debug.print("script: {s}\n", .{script});
    try testing.expectEqualStrings(expected, (try page.engine.evalJs(script)).string.bytes);
}

const outcome = "var seen = []; function on(e) { seen.push(e.target.id + ' ' + e.type); }";

test "a file reads what lies below its directory and nothing else" {
    for ([_]host_mod.Options{ .{}, .{ .files = .any } }) |options| {
        var files: Files = undefined;
        try files.init(options);
        defer files.deinit();
        try files.write("out.js", "seen.push('out ran')");
        try files.write("in/deep/a b.js", "seen.push('below ran')");
        try files.write("in/page.html", "<script>" ++ outcome ++ "</script>" ++
            "<script id=below src='deep/a%20b.js' onload=on(event) onerror=on(event)></script>" ++
            "<script id=above src='../out.js' onload=on(event) onerror=on(event)></script>" ++
            "<script id=hidden src='%2e%2e/out.js' onload=on(event) onerror=on(event)></script>");
        const visit = try files.goto("in/page.html");
        try testing.expectEqual(.settled, visit.end);
        try expectJs(files.page, "seen.join()", if (options.files == .any)
            "below ran,below load,out ran,above load,out ran,hidden load"
        else
            "below ran,below load,above error,hidden error");
    }
}

test "a link in the file system does not lead out of the directory" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    var files: Files = undefined;
    try files.init(.{});
    defer files.deinit();
    try files.write("out.js", "seen.push('out ran')");
    try files.tmp.dir.symLink(testing.io, "../out.js", "in/link.js", .{});
    try files.write("in/page.html", "<script>" ++ outcome ++ "</script><script id=link src=link.js onload=on(event) onerror=on(event)></script>");
    _ = try files.goto("in/page.html");
    try expectJs(files.page, "seen.join()", "link error");
}

test "a file goes on to files below the one that was named" {
    var files: Files = undefined;
    try files.init(.{});
    defer files.deinit();
    try files.write("out.html", "<title>out</title>");
    try files.write("in/deep/next.html", "<title>next</title><script>location.href = '../page.html?back'</script>");
    try files.write("in/page.html", "<title>page</title><script>if (!location.search) location.href = 'deep/next.html'</script>");
    _ = try files.goto("in/page.html");
    try expectJs(files.page, "document.title + location.search", "page?back");
    try testing.expectEqual(null, files.page.navigation_error);

    _ = try files.page.engine.evalJs("location.href = '../out.html'");
    _ = try files.page.settle(.{});
    try testing.expectEqual(error.AccessDenied, files.page.navigation_error.?);
    try expectJs(files.page, "document.title", "page");
}

test "a page that is no file reads no file" {
    var files: Files = undefined;
    try files.init(.{ .files = .any });
    defer files.deinit();
    try files.write("in/a.js", "seen.push('ran')");
    const address = try files.url("in/a.js");
    defer testing.allocator.free(address);
    const html = try std.fmt.allocPrint(testing.allocator, "data:text/html,<script>{s}</script><script id=a src=\"{s}\" onload=on(event) onerror=on(event)></script><script>location.href=\"{s}\"</script>", .{ outcome, address, address });
    defer testing.allocator.free(html);
    _ = try files.page.goto(html, .{});
    try expectJs(files.page, "seen.join()", "a error");
    try testing.expectEqual(error.AccessDenied, files.page.navigation_error.?);

    files.host.options.files = .none;
    try testing.expectError(error.AccessDenied, files.goto("in/a.js"));
}

test "virtual time passes as fast as the page allows" {
    var host: Host = try .init(testing.allocator, testing.io, .{});
    defer host.deinit();
    var context: Context = .init(testing.allocator);
    defer context.deinit();
    const page: *Page = try .create(&host, &context, .{ .time = .{ .virtual = 1_000_000_000_000 } });
    defer page.destroy();
    const began = std.Io.Clock.awake.now(testing.io);
    // The timer chain ends within the quiet time, the interval never does, and the last one is not waited for.
    const visit = try page.goto(
        \\data:text/html,<script>var log = [], from = Date.now(), n = 0;
        \\setTimeout(() => setTimeout(() => log.push(Date.now() - from), 200), 200);
        \\setInterval(() => n++, 0);
        \\setTimeout(() => log.push('late'), 100000);
        \\</script>
    , .{});
    try testing.expectEqual(.settled, visit.end);
    try expectJs(page, "log.join() + ' ' + (n > 300)", "400 true");
    try testing.expectEqual(1_000_000_000_500, page.engine.epochMs());
    // The same as a page with real time would need, at least.
    try testing.expect(began.untilNow(testing.io, .awake).toMilliseconds() < 20_000);
}

test "a page without an end is left at the deadline" {
    var host: Host = try .init(testing.allocator, testing.io, .{});
    defer host.deinit();
    var context: Context = .init(testing.allocator);
    defer context.deinit();
    const page: *Page = try .create(&host, &context, .{});
    defer page.destroy();
    const visit = try page.goto("data:text/html,<script>(function f() { requestAnimationFrame(f) })()</script>", .{ .timeout_ms = 100, .quiet_ms = 60_000 });
    try testing.expectEqual(.timeout, visit.end);
    // A script does not hold it up, whether it runs from the markup, a timer or after another one.
    const began: std.Io.Timestamp = .now(testing.io, .awake);
    const endless = try page.goto("data:text/html,<title>a</title><script>for (;;) document.implementation.createHTMLDocument()</script><script>setTimeout(() => { for (;;) /(a*)*b/.exec('a'.repeat(30)) })</script>", .{ .timeout_ms = 200 });
    try testing.expectEqual(.timeout, endless.end);
    try testing.expect(began.untilNow(testing.io, .awake).toMilliseconds() < 1_500);
    // The caller's own scripts have their time.
    try expectJs(page, "var n = 0; while (n < 100000) n++; document.title + n", "a100000");
    // One timer that is far away is no reason to wait.
    const other = try page.goto("data:text/html,<script>setTimeout(() => {}, 50000)</script>", .{ .timeout_ms = 60_000 });
    try testing.expectEqual(.settled, other.end);
}

test "an address is a file, a server or a whole address" {
    var files: Files = undefined;
    try files.init(.{});
    defer files.deinit();
    try files.write("in/a.html", "");
    const cases = [_]struct { []const u8, []const u8 }{
        .{ " HTTP://Example.org ", "http://example.org/" },
        .{ "example.org/a b", "https://example.org/a%20b" },
        .{ "localhost:8080/x#y", "http://localhost:8080/x#y" },
        .{ "127.0.0.1", "http://127.0.0.1/" },
        .{ "about:blank", "about:blank" },
    };
    for (cases) |case| {
        const found = try host_mod.addressOf(testing.allocator, testing.io, case[0]);
        defer testing.allocator.free(found);
        try testing.expectEqualStrings(case[1], found);
    }
    try testing.expectError(error.FileNotFound, host_mod.addressOf(testing.allocator, testing.io, "no-such-file"));
    const file = try files.url("in/a.html");
    defer testing.allocator.free(file);
    try testing.expect(std.mem.startsWith(u8, file, "file:///") and std.mem.endsWith(u8, file, "/in/a.html"));
}

test "a page that runs out of memory on its way can go on" {
    var files: Files = undefined;
    try files.init(.{});
    defer files.deinit();
    try files.write("in/a.js", "document.title = 'ran'");
    try files.write("in/next.html", "<script src=a.js></script>");
    try files.write("in/page.html", "<script>location.href = 'next.html'</script>");
    const address = try files.url("in/page.html");
    defer testing.allocator.free(address);
    var failing: testing.FailingAllocator = .init(testing.allocator, .{});
    var host: Host = try .init(failing.allocator(), testing.io, .{});
    defer host.deinit();
    var context: Context = .init(failing.allocator());
    defer context.deinit();
    const page: *Page = try .create(&host, &context, .{ .time = .{ .virtual = 0 } });
    defer page.destroy();

    var failures: usize = 0;
    var fail_at: usize = 0;
    while (true) : (fail_at += 1 + fail_at / 16) {
        failing.fail_index = failing.alloc_index + fail_at;
        const visit = page.goto(address, .{});
        const is_through = failing.alloc_index < failing.fail_index;
        failing.fail_index = std.math.maxInt(usize);
        if (is_through) {
            try testing.expectEqual(.settled, (try visit).end);
            try expectJs(page, "document.title", "ran");
            break;
        }
        failures += 1;
    }
    try testing.expect(failures > 40);
}
