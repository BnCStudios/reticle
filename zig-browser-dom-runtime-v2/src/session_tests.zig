const std = @import("std");
const rt = @import("dom_runtime_v2");

test "end-to-end PageSession: navigate, redirect, cookies, subresources, form submit, history, timers" {
    var mock = rt.MockFetcher.init(std.testing.allocator);
    defer mock.deinit();

    try mock.addRoute(.{
        .url = "https://site.test/start",
        .status = 302,
        .location = "/app/home.html",
        .set_cookie = "sid=tok42; Path=/; SameSite=Lax",
    });
    try mock.addRoute(.{
        .url = "https://site.test/app/home.html",
        .body =
        \\<html><head>
        \\  <base href="https://site.test/assets/"/>
        \\  <link rel="stylesheet" href="app.css"/>
        \\  <script src="main.js"></script>
        \\</head><body>
        \\  <img src="logo.png"/>
        \\  <form id="login" method="post" action="/auth">
        \\    <input id="u" name="user" value="alice"/>
        \\  </form>
        \\</body></html>
        ,
    });
    try mock.addRoute(.{ .url = "https://site.test/assets/app.css", .body = "body{color:red}" });
    try mock.addRoute(.{ .url = "https://site.test/assets/main.js", .body = "console.log(1)" });
    try mock.addRoute(.{ .url = "https://site.test/assets/logo.png", .body = "PNGDATA" });
    try mock.addRoute(.{
        .method = .POST,
        .url = "https://site.test/auth",
        .body = "<html><body><h1 id=\"ok\">Welcome alice</h1></body></html>",
    });

    var sess = try rt.PageSession.init(std.testing.allocator, mock.fetcher(), .{});
    defer sess.deinit();

    // Navigate with 302 redirect + cookie jar
    const st = try sess.navigate("https://site.test/start");
    try std.testing.expectEqual(@as(u16, 200), st);
    try std.testing.expectEqualStrings("https://site.test/app/home.html", sess.current_url.?);
    try std.testing.expectEqualStrings("sid=tok42", mock.log.items[1].cookie_header.?);

    // Discover & fetch subresources resolved against <base href>
    const fetched = try sess.fetchSubresources();
    try std.testing.expectEqual(@as(usize, 3), fetched);
    try std.testing.expectEqualStrings("https://site.test/assets/app.css", sess.subresources.items[0].resolved_url);
    try std.testing.expectEqualStrings("body{color:red}", sess.subresources.items[0].body.?);

    // Virtual-clock timer & microtask ordering: microtask runs before timer, timer microtask runs before next timer
    const Order = struct {
        buf: [16]u8 = @splat(0),
        len: usize = 0,
        fn push(self: *@This(), c: u8) void {
            self.buf[self.len] = c;
            self.len += 1;
        }
    };
    var order = Order{};

    try sess.queueMicrotask(struct {
        fn run(ctx: ?*anyopaque, _: *rt.PageSession) void {
            const o: *Order = @ptrCast(@alignCast(ctx.?));
            o.push('M');
        }
    }.run, &order);
    const cancelled_id = try sess.setTimeout(5, struct {
        fn run(ctx: ?*anyopaque, _: *rt.PageSession) void {
            const o: *Order = @ptrCast(@alignCast(ctx.?));
            o.push('X');
        }
    }.run, &order);
    try std.testing.expect(sess.clearTimeout(cancelled_id));

    _ = try sess.setTimeout(10, struct {
        fn run(ctx: ?*anyopaque, s: *rt.PageSession) void {
            const o: *Order = @ptrCast(@alignCast(ctx.?));
            o.push('1');
            s.queueMicrotask(struct {
                fn m(c2: ?*anyopaque, _: *rt.PageSession) void {
                    const o2: *Order = @ptrCast(@alignCast(c2.?));
                    o2.push('m');
                }
            }.m, ctx) catch {};
        }
    }.run, &order);
    _ = try sess.setTimeout(20, struct {
        fn run(ctx: ?*anyopaque, _: *rt.PageSession) void {
            const o: *Order = @ptrCast(@alignCast(ctx.?));
            o.push('2');
        }
    }.run, &order);

    _ = sess.tick(25);
    try std.testing.expectEqualStrings("M1m2", order.buf[0..order.len]);

    // Submit form -> POST /auth -> history back & forward + pushState/replaceState
    const post_st = (try sess.submitForm(sess.doc.getElementById("login").?, null)).?;
    try std.testing.expectEqual(@as(u16, 200), post_st);
    try std.testing.expect(sess.doc.getElementById("ok") != null);
    try std.testing.expect(sess.canGoBack());

    try std.testing.expect(try sess.back());
    try std.testing.expectEqualStrings("https://site.test/app/home.html", sess.current_url.?);
    try std.testing.expect(sess.canGoForward());

    try sess.pushState("s1", "/app/tab2");
    try std.testing.expectEqualStrings("https://site.test/app/tab2", sess.current_url.?);
    try std.testing.expect(!sess.canGoForward());
    try sess.replaceState("s2", "/app/tab3");
    try std.testing.expectEqualStrings("https://site.test/app/tab3", sess.current_url.?);
}
