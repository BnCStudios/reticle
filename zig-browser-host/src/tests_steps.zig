//! A page in the hands of a thread that never waits for it.

const std = @import("std");
const host_mod = @import("host");
const test_server = @import("test_server.zig");

const Context = host_mod.Context;
const Host = host_mod.Host;
const Page = host_mod.Page;
const Route = test_server.Route;
const testing = std.testing;
const io = testing.io;

const html = "Content-Type: text/html\r\n";
const patience_ms = 60_000;

/// A server and a page of a program that sleeps until it is woken.
const Stepped = struct {
    server: test_server.Server,
    host: Host,
    context: Context,
    page: *Page,
    woken: std.Io.Event = .unset,

    fn init(self: *Stepped, routes: []const Route) !void {
        self.woken = .unset;
        try self.server.start(testing.allocator, io, routes);
        errdefer self.server.stop();
        self.host = try .init(testing.allocator, io, .{});
        self.context = .init(testing.allocator);
        self.page = try .create(&self.host, &self.context, .{ .wake = .{ .ctx = self, .call = wake } });
    }

    fn deinit(self: *Stepped) void {
        self.page.destroy();
        self.context.deinit();
        self.host.deinit();
        self.server.stop();
    }

    /// Of another thread.
    fn wake(ctx: *anyopaque) void {
        const self: *Stepped = @ptrCast(@alignCast(ctx));
        self.woken.set(io);
    }

    fn start(self: *Stepped, target: []const u8) !void {
        var buf: [128]u8 = undefined;
        try self.page.start(try std.fmt.bufPrint(&buf, "http://127.0.0.1:{d}{s}", .{ self.server.port, target }));
    }

    /// Until the script is true. A wake that does not come ends in an error.
    fn until(self: *Stepped, script: []const u8) !void {
        errdefer std.debug.print("until: {s}\n", .{script});
        while (true) {
            self.woken.reset();
            const pause = try self.page.step();
            if (try self.isTrue(script)) return;
            try self.wait(pause);
        }
    }

    fn wait(self: *Stepped, pause: ?u64) !void {
        const wait_ms = @min(pause orelse patience_ms, patience_ms);
        self.woken.waitTimeout(io, .{ .duration = .{ .raw = .fromMilliseconds(@intCast(wait_ms)), .clock = .awake } }) catch |err| {
            if (err != error.Timeout or wait_ms == patience_ms) return err;
        };
    }

    /// Until the navigation that is under way has failed.
    fn untilError(self: *Stepped, expected: anyerror) !void {
        while (true) {
            self.woken.reset();
            const pause = try self.page.step();
            if (self.page.navigation_error) |err| return testing.expectEqual(expected, err);
            try self.wait(pause);
        }
    }

    fn isTrue(self: *Stepped, script: []const u8) !bool {
        return (try self.page.engine.evalJs(script)).bool_val;
    }

    fn expect(self: *Stepped, script: []const u8) !void {
        errdefer std.debug.print("expected: {s}\n", .{script});
        try testing.expect(try self.isTrue(script));
    }
};

test "the page before goes on until the next one is there" {
    const routes = [_]Route{
        .{ "/a", .{ .headers = html, .body = "<title>a</title><script>var ticks = 0; setInterval(() => ticks++, 1)</script>" } },
        .{ "/from", .{ .status = "302 Found", .headers = "Location: /b\r\n", .delay_ms = 50 } },
        .{ "/b", .{ .headers = html, .body = "<title>b</title><script src=/s.js></script>" } },
        .{ "/s.js", .{ .headers = "Content-Type: text/javascript\r\n", .body = "var ran = true" } },
    };
    var own: Stepped = undefined;
    try own.init(&routes);
    defer own.deinit();
    try own.start("/a");
    try own.until("document.title == 'a'");
    try own.start("/from");
    try own.until("document.title == 'a' && ticks > 1");
    try own.until("document.title == 'b' && document.readyState == 'complete'");
    try own.expect("ran && location.pathname == '/b' && history.length == 2");
    // Nothing is left, and nothing but an answer could bring more.
    while (try own.page.step()) |pause| try testing.expect(pause <= patience_ms);
}

test "a navigation that fails or ends leaves the page where it is" {
    const routes = [_]Route{
        .{ "/a", .{ .headers = html, .body = "<title>a</title>" } },
        .{ "/nothing", .{ .status = "204 No Content" } },
        .{ "/slow", .{ .headers = html, .body = "<title>slow</title>", .delay_ms = 60_000 } },
    };
    var own: Stepped = undefined;
    try own.init(&routes);
    defer own.deinit();
    try own.start("/a");
    try own.until("document.title == 'a'");
    try own.start("/nothing");
    try own.untilError(error.NoContent);
    try own.page.start("http://127.0.0.1:1/");
    try own.untilError(error.ConnectionRefused);
    // An address that is none fails at once.
    try own.page.start("no address");
    try testing.expect(own.page.navigation_error != null);

    try own.start("/slow");
    _ = try own.page.step();
    own.page.stop();
    try testing.expectEqual(null, own.page.loading);
    try own.start("/slow");
    // The last wish counts, whether a person has it or the page.
    _ = try own.page.engine.evalJs("location.href = '/a?2'");
    try own.until("location.search == '?2'");
    try own.expect("history.length == 2");
}

test "only documents that were loaded stay in the history" {
    const routes = [_]Route{
        .{ "/a", .{ .headers = html, .body = "<title>a</title>" } },
        .{ "/parse", .{ .headers = html, .body = "<img src=/slow><script>location.href = '/load'</script>" } },
        .{ "/load", .{ .headers = html, .body = "<img src=/gone><script>onload = () => location.href = '/b'</script>" } },
        .{ "/b", .{ .headers = html, .body = "<title>b</title>" } },
        .{ "/fails", .{ .headers = html, .body = "<title>fails</title><script>location.href = '/nothing'</script>" } },
        .{ "/nothing", .{ .status = "204 No Content" } },
        .{ "/slow", .{ .delay_ms = 60_000 } },
    };
    var own: Stepped = undefined;
    try own.init(&routes);
    defer own.deinit();
    try own.start("/a");
    try own.until("document.title == 'a'");
    try own.start("/parse");
    try own.until("document.title == 'b'");
    try own.expect("history.length == 2");
    _ = try own.page.step();
    // This one was loaded when it sent the user on.
    _ = try own.page.engine.evalJs("location.href = '/a?2'");
    try own.until("location.search == '?2'");
    try own.expect("history.length == 3");
    // A wish that failed changes nothing for the next one.
    try own.start("/fails");
    try own.untilError(error.NoContent);
    _ = try own.page.step();
    _ = try own.page.engine.evalJs("location.href = '/b'");
    try own.until("document.title == 'b'");
    try own.expect("history.length == 5");

    // Again from the server, and in the same place.
    const before = own.server.count();
    _ = try own.page.engine.evalJs("document.title = 'old'");
    try own.page.startReload();
    try own.until("document.title == 'b'");
    try own.expect("history.length == 5");
    try testing.expectEqual(before + 1, own.server.count());
}

test "a person may go where a page may not" {
    var routes = [_]Route{
        .{ "/a", .{ .headers = html, .body = "<title>a</title>" } },
        .{ "/b", .{ .headers = html, .body = "<title>b</title>" } },
    };
    var own: Stepped = undefined;
    try own.init(&routes);
    defer own.deinit();
    var other: test_server.Server = undefined;
    try other.start(testing.allocator, io, &routes);
    defer other.stop();
    var buf: [64]u8 = undefined;
    own.host.options.space_overrides = &.{.{ .server = try std.fmt.bufPrint(&buf, "http://127.0.0.1:{d}", .{own.server.port}), .space = .public }};
    try own.start("/a");
    try own.until("document.title == 'a'");
    var script_buf: [128]u8 = undefined;
    _ = try own.page.engine.evalJs(try std.fmt.bufPrint(&script_buf, "location.href = 'http://127.0.0.1:{d}/b'", .{other.port}));
    try own.untilError(error.PrivateIpBlocked);
    try testing.expectEqual(0, other.count());
    var url_buf: [64]u8 = undefined;
    try own.page.start(try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/b", .{other.port}));
    try own.until("document.title == 'b'");
}

/// Sends the user on when it is seen again.
const again = "<title>again</title><script>if (localStorage.getItem('seen')) location.href = '/b'; localStorage.setItem('seen', '1')</script>";

test "a document out of the history that sends the user on is not in the way either" {
    const routes = [_]Route{
        .{ "/a", .{ .headers = html, .body = "<title>a</title>" } },
        .{ "/b", .{ .headers = html, .body = "<title>b</title>" } },
        .{ "/again", .{ .headers = html, .body = again } },
    };
    // Whether a program goes back or a script of the page.
    for ([_]bool{ false, true }) |by_script| {
        errdefer std.debug.print("by a script: {}\n", .{by_script});
        var own: Stepped = undefined;
        try own.init(&routes);
        defer own.deinit();
        for ([_][2][]const u8{ .{ "/a", "document.title == 'a'" }, .{ "/again", "document.title == 'again'" }, .{ "/b", "document.title == 'b' && history.length == 3" } }) |visit| {
            try own.start(visit[0]);
            try own.until(visit[1]);
        }
        const left = own.page.beforeInput();
        if (by_script) {
            _ = try own.page.engine.evalJs("history.back()");
        } else try testing.expect(try own.page.go(-1));
        own.page.afterInput(left);
        // An input that changes nothing, such as the release of the key.
        own.page.afterInput(own.page.beforeInput());
        try own.until("document.title == 'b' && history.length == 2");
        try testing.expect(try own.page.go(-1));
        try own.expect("document.title == 'a'");
        try testing.expect(!try own.page.go(-1) and !try own.page.go(0) and !try own.page.go(2));
        // A document that was only gone back to is left like every other one.
        const there = own.page.beforeInput();
        _ = try own.page.engine.evalJs("location.href = '/a?2'");
        own.page.afterInput(there);
        try own.until("location.search == '?2' && history.length == 2");
    }
}

test "a document that the user leaves stays in the history, loaded or not" {
    const routes = [_]Route{
        .{ "/a", .{ .headers = html, .body = "<title>a</title><img src=/slow>" } },
        .{ "/b", .{ .headers = html, .body = "<title>b</title>" } },
        .{ "/slow", .{ .delay_ms = 60_000 } },
    };
    var own: Stepped = undefined;
    try own.init(&routes);
    defer own.deinit();
    try own.start("/a");
    try own.until("document.title == 'a'");
    const before = own.page.beforeInput();
    _ = try own.page.engine.evalJs("location.href = '/b'");
    own.page.afterInput(before);
    try own.until("document.title == 'b' && history.length == 2");
    try testing.expect(try own.page.go(-1));
    try own.expect("document.title == 'a'");

    // Nothing is before this one, so the way to the next one goes on.
    try own.start("/slow");
    try testing.expect(!try own.page.go(-1));
    try testing.expect(own.page.loading != null);
    try testing.expect(try own.page.go(1));
    try testing.expectEqual(null, own.page.loading);
}

test "documents that send the user around in a circle come to an end" {
    const routes = [_]Route{
        .{ "/a", .{ .headers = html, .body = "<title>a</title>" } },
        .{ "/x", .{ .headers = html, .body = "<script>location.href = '/y'</script>" } },
        .{ "/y", .{ .headers = html, .body = "<script>location.href = '/x'</script>" } },
    };
    var own: Stepped = undefined;
    try own.init(&routes);
    defer own.deinit();
    for (0..2) |_| {
        const asked = own.server.count();
        try own.start("/x");
        try own.untilError(error.TooManyRedirects);
        try testing.expectEqual(asked + 1 + 20, own.server.count());
    }
    try own.start("/a");
    try own.until("document.title == 'a'");
}

test "a document that the engine refuses leaves the page where it is" {
    const routes = [_]Route{.{ "/a", .{ .headers = html, .body = "<title>a</title>" } }};
    var own: Stepped = undefined;
    try own.init(&routes);
    defer own.deinit();
    try own.start("/a");
    try own.until("document.title == 'a'");
    own.page.engine.setSsrfMode(.public_web);
    try own.start("/a?2");
    try own.untilError(error.SsrfBlocked);
    try own.expect("location.search == '' && history.length == 1");
}
