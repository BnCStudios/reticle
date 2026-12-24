const std = @import("std");
const rt = @import("dom_runtime_v2");

test "mutable DOM: queries, classList, attributes, textContent, innerHTML, generation" {
    const html =
        \\<!doctype html>
        \\<html><body>
        \\  <div id="app" class="panel active">
        \\    <ul class="list"><li class="item">One</li><li class="item">Two</li></ul>
        \\  </div>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const gen0 = doc.generation;
    const app = doc.getElementById("app").?;

    // classList add / contains / toggle / remove
    const cl = doc.classList(app);
    try std.testing.expect(cl.contains("panel"));
    try std.testing.expect(try cl.add("highlight"));
    try std.testing.expect(cl.contains("highlight"));
    try std.testing.expect(!(try cl.toggle("active")));
    try std.testing.expect(!cl.contains("active"));
    try std.testing.expect(doc.generation > gen0);

    // querySelector / querySelectorAll via zig-browser-css-v2
    const items = try doc.querySelectorAll(std.testing.allocator, "#app > ul.list li.item");
    defer std.testing.allocator.free(items);
    try std.testing.expectEqual(@as(usize, 2), items.len);

    const first = (try doc.querySelector(std.testing.allocator, "li:first-child")).?;
    const txt = try doc.getTextContent(std.testing.allocator, first);
    defer std.testing.allocator.free(txt);
    try std.testing.expectEqualStrings("One", txt);

    // createElement + insertBefore + appendChild + removeChild
    const third = try doc.createElement("li");
    try doc.setAttribute(third, "class", "item");
    try doc.setTextContent(third, "Three");
    const ul = (try doc.querySelector(std.testing.allocator, "ul.list")).?;
    try doc.insertBefore(ul, third, first);

    const after_insert = try doc.getElementsByTagName(std.testing.allocator, "li");
    defer std.testing.allocator.free(after_insert);
    try std.testing.expectEqual(@as(usize, 3), after_insert.len);
    try std.testing.expectEqual(third, after_insert[0]);

    _ = try doc.removeChild(ul, items[1]);
    const by_cls = try doc.getElementsByClassName(std.testing.allocator, "item");
    defer std.testing.allocator.free(by_cls);
    try std.testing.expectEqual(@as(usize, 2), by_cls.len);

    // innerHTML set & get
    try doc.setInnerHTML(app, "<p data-k=\"v\">Hello &amp; <b>world</b></p>");
    const out_html = try doc.getInnerHTML(std.testing.allocator, app);
    defer std.testing.allocator.free(out_html);
    try std.testing.expectEqualStrings("<p data-k=\"v\">Hello &amp; <b>world</b></p>", out_html);
}

test "W3C event dispatch: capture, target, bubble, preventDefault, stopPropagation, once" {
    const html = "<html><body><div id=\"outer\"><button id=\"btn\">Go</button></div></body></html>";
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    var disp = rt.EventDispatcher.init(std.testing.allocator, 64);
    defer disp.deinit();

    const outer = doc.getElementById("outer").?;
    const btn = doc.getElementById("btn").?;

    const Log = struct {
        buf: [16]u8 = @splat(0),
        len: usize = 0,
        fn push(self: *@This(), c: u8) void {
            self.buf[self.len] = c;
            self.len += 1;
        }
    };
    var log = Log{};

    _ = try disp.addEventListener(outer, "click", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const l: *Log = @ptrCast(@alignCast(ctx.?));
            l.push('C');
        }
    }.cb, &log, .{ .capture = true });

    _ = try disp.addEventListener(btn, "click", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const l: *Log = @ptrCast(@alignCast(ctx.?));
            l.push('T');
            ev.preventDefault();
        }
    }.cb, &log, .{ .once = true });

    _ = try disp.addEventListener(outer, "click", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const l: *Log = @ptrCast(@alignCast(ctx.?));
            l.push('B');
        }
    }.cb, &log, .{ .capture = false });

    var ev1 = rt.Event{ .type_name = "click", .bubbles = true, .cancelable = true };
    const not_prevented1 = try disp.dispatch(&doc, btn, &ev1);
    try std.testing.expect(!not_prevented1);
    try std.testing.expectEqualStrings("CTB", log.buf[0..log.len]);

    // Second dispatch: `once` target listener should not fire again
    log.len = 0;
    var ev2 = rt.Event{ .type_name = "click", .bubbles = true, .cancelable = true };
    const not_prevented2 = try disp.dispatch(&doc, btn, &ev2);
    try std.testing.expect(not_prevented2);
    try std.testing.expectEqualStrings("CB", log.buf[0..log.len]);

    // stopPropagation in capture prevents target & bubble
    _ = try disp.addEventListener(outer, "click", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const l: *Log = @ptrCast(@alignCast(ctx.?));
            l.push('S');
            ev.stopPropagation();
        }
    }.cb, &log, .{ .capture = true });
    log.len = 0;
    var ev3 = rt.Event{ .type_name = "click", .bubbles = true, .cancelable = true };
    _ = try disp.dispatch(&doc, btn, &ev3);
    try std.testing.expectEqualStrings("CS", log.buf[0..log.len]);
}

test "form state, checkbox/radio toggling, and GET/POST submissions" {
    const html =
        \\<html><body>
        \\  <form id="f1" method="get" action="/search">
        \\    <input id="q" name="q" value="init"/>
        \\    <input id="cb" type="checkbox" name="opt" value="yes"/>
        \\    <input id="r1" type="radio" name="mode" value="a" checked/>
        \\    <input id="r2" type="radio" name="mode" value="b"/>
        \\    <input id="dis" name="ignored" value="x" disabled/>
        \\    <select id="sel" name="lang">
        \\      <option value="en">English</option>
        \\      <option value="zig">Zig</option>
        \\    </select>
        \\  </form>
        \\  <form id="f2" method="post" action="submit">
        \\    <textarea id="ta" name="msg">hello world</textarea>
        \\  </form>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const q = doc.getElementById("q").?;
    const cb = doc.getElementById("cb").?;
    const r1 = doc.getElementById("r1").?;
    const r2 = doc.getElementById("r2").?;
    const sel = doc.getElementById("sel").?;

    try rt.forms.setValue(&doc, q, "zig browser");
    try std.testing.expect(rt.forms.toggleControl(&doc, cb));
    try std.testing.expect(rt.forms.toggleControl(&doc, r2));
    try std.testing.expect(!rt.forms.isChecked(&doc, r1));
    try std.testing.expect(rt.forms.isChecked(&doc, r2));
    try std.testing.expect(rt.forms.setSelectedIndex(&doc, sel, 1));

    var get_req = try rt.forms.buildSubmission(
        std.testing.allocator,
        &doc,
        doc.getElementById("f1").?,
        null,
        "https://example.com/dir/page.html",
        null,
    );
    defer get_req.deinit(std.testing.allocator);
    try std.testing.expectEqual(rt.forms.FormMethod.GET, get_req.method);
    try std.testing.expectEqualStrings("https://example.com/search?q=zig+browser&opt=yes&mode=b&lang=zig", get_req.url);

    var post_req = try rt.forms.buildSubmission(
        std.testing.allocator,
        &doc,
        doc.getElementById("f2").?,
        null,
        "https://example.com/dir/page.html",
        null,
    );
    defer post_req.deinit(std.testing.allocator);
    try std.testing.expectEqual(rt.forms.FormMethod.POST, post_req.method);
    try std.testing.expectEqualStrings("https://example.com/dir/submit", post_req.url);
    try std.testing.expectEqualStrings("msg=hello+world", post_req.body);
    try std.testing.expectEqualStrings("application/x-www-form-urlencoded", post_req.content_type.?);
}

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

test "negative and bounds tests" {
    // Node limit
    try std.testing.expectError(
        error.TooManyNodes,
        rt.Dom.loadHtml(std.testing.allocator, "<div><p><span>a</span></p></div>", .{ .max_nodes = 3 }),
    );

    // Cycle prevention in appendChild
    var doc = try rt.Dom.loadHtml(std.testing.allocator, "<div id=\"a\"><span id=\"b\"></span></div>", .{});
    defer doc.deinit();
    const a = doc.getElementById("a").?;
    const b = doc.getElementById("b").?;
    try std.testing.expectError(error.HierarchyRequestError, doc.appendChild(b, a));

    // Redirect loop detection
    var mock = rt.MockFetcher.init(std.testing.allocator);
    defer mock.deinit();
    try mock.addRoute(.{ .url = "https://loop.test/a", .status = 302, .location = "/b" });
    try mock.addRoute(.{ .url = "https://loop.test/b", .status = 302, .location = "/a" });
    var sess = try rt.PageSession.init(std.testing.allocator, mock.fetcher(), .{ .max_redirects = 3 });
    defer sess.deinit();
    try std.testing.expectError(error.TooManyRedirects, sess.navigate("https://loop.test/a"));
}

test "FailingAllocator OOM sweep produces zero leaks" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var mock = rt.MockFetcher.init(allocator);
            defer mock.deinit();
            try mock.addRoute(.{
                .url = "https://oom.test/",
                .body = "<html><body><div id=\"x\" class=\"a\"><form id=\"f\" action=\"/go\"><input name=\"k\" value=\"v\"/></form></div></body></html>",
            });
            var sess = try rt.PageSession.init(allocator, mock.fetcher(), .{});
            defer sess.deinit();
            _ = try sess.navigate("https://oom.test/");
            const x = sess.doc.getElementById("x").?;
            _ = try sess.doc.classList(x).add("b");
            const matches = try sess.doc.querySelectorAll(allocator, "div.a.b");
            defer allocator.free(matches);
            var sub = try rt.forms.buildSubmission(
                allocator,
                &sess.doc,
                sess.doc.getElementById("f").?,
                null,
                "https://oom.test/",
                null,
            );
            defer sub.deinit(allocator);
        }
    }.run, .{});
}

test "MutationObserver: childList, attributes, characterData, subtree, filter, takeRecords, microtask delivery" {
    const html =
        \\<html><body>
        \\  <div id="root" data-a="1" data-b="2">
        \\    <p id="p">hello</p>
        \\  </div>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const root_el = doc.getElementById("root").?;
    const p_el = doc.getElementById("p").?;
    const text_id = doc.get(p_el).?.first_child;

    // Invalid option combinations must fail closed.
    const RecCollector = struct {
        deliveries: usize = 0,
        child_list_count: usize = 0,
        attr_count: usize = 0,
        char_data_count: usize = 0,
        last_attr_ok: bool = false,
        last_old_ok: bool = false,
        last_char_old_ok: bool = false,
        last_added: rt.NodeId = rt.none,
        last_removed: rt.NodeId = rt.none,

        fn onMutation(ctx: ?*anyopaque, records: []const rt.MutationRecord, _: *rt.MutationObserver) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            self.deliveries += 1;
            for (records) |r| {
                switch (r.kind) {
                    .childList => {
                        self.child_list_count += 1;
                        if (r.added_nodes.len > 0) self.last_added = r.added_nodes[0];
                        if (r.removed_nodes.len > 0) self.last_removed = r.removed_nodes[0];
                    },
                    .attributes => {
                        self.attr_count += 1;
                        if (r.attribute_name) |an| {
                            self.last_attr_ok = std.mem.eql(u8, an, "data-a");
                        }
                        if (r.old_value) |ov| {
                            self.last_old_ok = std.mem.eql(u8, ov, "1");
                        }
                    },
                    .characterData => {
                        self.char_data_count += 1;
                        if (r.old_value) |ov| {
                            self.last_char_old_ok = std.mem.eql(u8, ov, "hello");
                        }
                    },
                }
            }
        }
    };

    var col = RecCollector{};
    var obs = rt.MutationObserver.init(std.testing.allocator, RecCollector.onMutation, &col);
    defer obs.deinit();

    try std.testing.expectError(error.InvalidOptions, obs.observe(&doc, root_el, .{}));
    try std.testing.expectError(error.InvalidOptions, obs.observe(&doc, root_el, .{
        .attributes = false,
        .attribute_old_value = true,
    }));
    try std.testing.expectError(error.InvalidOptions, obs.observe(&doc, root_el, .{
        .character_data = false,
        .character_data_old_value = true,
    }));

    // Observe subtree with childList + filtered attributes (implicit attributes=true) + characterDataOldValue (implicit characterData=true).
    const filter = [_][]const u8{"data-a"};
    try obs.observe(&doc, root_el, .{
        .child_list = true,
        .subtree = true,
        .attribute_old_value = true,
        .attribute_filter = &filter,
        .character_data_old_value = true,
    });

    // Filtered out attribute change should not enqueue a record.
    try doc.setAttribute(root_el, "data-b", "22");
    try std.testing.expectEqual(@as(usize, 0), obs.pendingCount());

    // Matching attribute change, text mutation, and childList add/remove.
    try doc.setAttribute(root_el, "data-a", "100");
    try doc.setTextContent(text_id, "world");
    const span = try doc.createElement("span");
    try doc.appendChild(p_el, span);
    _ = try doc.removeChild(p_el, span);

    try std.testing.expectEqual(@as(usize, 4), obs.pendingCount());
    try std.testing.expect(doc.hasPendingMutationRecords());

    // Deliver via microtask checkpoint.
    const delivered = doc.deliverMutationRecords();
    try std.testing.expectEqual(@as(usize, 1), delivered);
    try std.testing.expectEqual(@as(usize, 1), col.deliveries);
    try std.testing.expectEqual(@as(usize, 2), col.child_list_count);
    try std.testing.expectEqual(@as(usize, 1), col.attr_count);
    try std.testing.expectEqual(@as(usize, 1), col.char_data_count);
    try std.testing.expect(col.last_attr_ok);
    try std.testing.expect(col.last_old_ok);
    try std.testing.expect(col.last_char_old_ok);
    try std.testing.expectEqual(span, col.last_added);
    try std.testing.expectEqual(span, col.last_removed);
    try std.testing.expectEqual(@as(usize, 0), obs.pendingCount());

    // takeRecords() drains synchronously and prevents duplicate callback delivery.
    try doc.setAttribute(root_el, "data-a", "200");
    const taken = try obs.takeRecords(std.testing.allocator);
    defer {
        for (taken) |*r| r.deinit(std.testing.allocator);
        std.testing.allocator.free(taken);
    }
    try std.testing.expectEqual(@as(usize, 1), taken.len);
    try std.testing.expectEqualStrings("100", taken[0].old_value.?);
    try std.testing.expectEqual(@as(usize, 0), doc.deliverMutationRecords());

    // disconnect() clears pending records and stops observing.
    try doc.setAttribute(root_el, "data-a", "300");
    try std.testing.expectEqual(@as(usize, 1), obs.pendingCount());
    obs.disconnect();
    try std.testing.expectEqual(@as(usize, 0), obs.pendingCount());
    try doc.setAttribute(root_el, "data-a", "400");
    try std.testing.expectEqual(@as(usize, 0), obs.pendingCount());
}

test "MutationObserver: PageSession microtask integration and observer limit" {
    var mock = rt.MockFetcher.init(std.testing.allocator);
    defer mock.deinit();
    try mock.addRoute(.{
        .url = "https://mo.test/",
        .body = "<html><body><div id=\"box\"></div></body></html>",
    });

    var sess = try rt.PageSession.init(std.testing.allocator, mock.fetcher(), .{
        .dom = .{ .max_mutation_observers = 2 },
    });
    defer sess.deinit();
    _ = try sess.navigate("https://mo.test/");

    const box = sess.doc.getElementById("box").?;
    var count: usize = 0;
    const cb = struct {
        fn run(ctx: ?*anyopaque, records: []const rt.MutationRecord, _: *rt.MutationObserver) void {
            const c: *usize = @ptrCast(@alignCast(ctx.?));
            c.* += records.len;
        }
    }.run;

    var o1 = rt.MutationObserver.init(std.testing.allocator, cb, &count);
    defer o1.deinit();
    var o2 = rt.MutationObserver.init(std.testing.allocator, cb, &count);
    defer o2.deinit();
    var o3 = rt.MutationObserver.init(std.testing.allocator, cb, &count);
    defer o3.deinit();

    try o1.observe(&sess.doc, box, .{ .child_list = true });
    try o2.observe(&sess.doc, box, .{ .child_list = true });
    try std.testing.expectError(error.ObserverLimitExceeded, o3.observe(&sess.doc, box, .{ .child_list = true }));

    try sess.doc.setInnerHTML(box, "<b>hi</b><i>there</i>");
    _ = sess.drainMicrotasks();
    // Both o1 and o2 receive 1 consolidated childList record.
    try std.testing.expectEqual(@as(usize, 2), count);
}

test "Focus & tabindex: focusability rules, activeElement, tab order, and focus/blur events" {
    const html =
        \\<html><body>
        \\  <div id="plain">Plain</div>
        \\  <div id="neg" tabindex="-1">Programmatic</div>
        \\  <div id="zero" tabindex="0">TabZero</div>
        \\  <button id="b2" tabindex="2">Second</button>
        \\  <input id="i1" tabindex="1" type="text"/>
        \\  <input id="ihid" type="hidden"/>
        \\  <button id="dis" disabled>Disabled</button>
        \\  <div id="hidwrap" hidden><button id="hidbtn">HiddenChild</button></div>
        \\  <a id="nolink">NoHref</a>
        \\  <a id="link" href="/go">Link</a>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const plain = doc.getElementById("plain").?;
    const neg = doc.getElementById("neg").?;
    const zero = doc.getElementById("zero").?;
    const b2 = doc.getElementById("b2").?;
    const inp1 = doc.getElementById("i1").?;
    const ihid = doc.getElementById("ihid").?;
    const dis = doc.getElementById("dis").?;
    const hidbtn = doc.getElementById("hidbtn").?;
    const nolink = doc.getElementById("nolink").?;
    const link = doc.getElementById("link").?;

    // Focusability & tabbability checks.
    try std.testing.expect(!doc.isFocusable(plain));
    try std.testing.expect(!doc.isFocusable(ihid));
    try std.testing.expect(!doc.isFocusable(dis));
    try std.testing.expect(!doc.isFocusable(hidbtn));
    try std.testing.expect(!doc.isFocusable(nolink));
    try std.testing.expect(doc.isFocusable(neg));
    try std.testing.expect(!doc.isTabbable(neg));
    try std.testing.expect(doc.isFocusable(zero));
    try std.testing.expect(doc.isTabbable(zero));
    try std.testing.expect(doc.isFocusable(link));
    try std.testing.expect(doc.isTabbable(link));

    // Sequential tab order: i1 (1), b2 (2), zero (0), link (native 0).
    const order = try doc.focusableOrder(std.testing.allocator);
    defer std.testing.allocator.free(order);
    try std.testing.expectEqual(@as(usize, 4), order.len);
    try std.testing.expectEqual(inp1, order[0]);
    try std.testing.expectEqual(b2, order[1]);
    try std.testing.expectEqual(zero, order[2]);
    try std.testing.expectEqual(link, order[3]);

    // Programmatic focus on tabindex="-1" works and matches CSS :focus.
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.activeElement());
    try std.testing.expect(!doc.focus(plain));
    try std.testing.expect(doc.focus(neg));
    try std.testing.expectEqual(@as(?rt.NodeId, neg), doc.activeElement());
    try std.testing.expectEqual(@as(?rt.NodeId, neg), try doc.querySelector(std.testing.allocator, ":focus"));

    // Event dispatch order: blur (non-bubbling) -> focusout (bubbling) -> focus (non-bubbling) -> focusin (bubbling).
    var disp = rt.EventDispatcher.init(std.testing.allocator, 64);
    defer disp.deinit();

    const Trace = struct {
        buf: [32]u8 = @splat(0),
        len: usize = 0,
        last_rel_focus: rt.NodeId = rt.none,
        fn push(self: *@This(), c: u8) void {
            self.buf[self.len] = c;
            self.len += 1;
        }
    };
    var trace = Trace{};

    _ = try disp.addEventListener(neg, "blur", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('b');
        }
    }.cb, &trace, .{});
    _ = try disp.addEventListener(doc.body_id, "blur", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('X'); // blur must not bubble
        }
    }.cb, &trace, .{});
    _ = try disp.addEventListener(doc.body_id, "focusout", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('O');
        }
    }.cb, &trace, .{});
    _ = try disp.addEventListener(inp1, "focus", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('f');
            t.last_rel_focus = ev.related_target;
        }
    }.cb, &trace, .{});
    _ = try disp.addEventListener(doc.body_id, "focusin", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('I');
        }
    }.cb, &trace, .{});

    try std.testing.expect(try doc.focusWithEvents(inp1, &disp));
    try std.testing.expectEqual(@as(?rt.NodeId, inp1), doc.activeElement());
    try std.testing.expectEqualStrings("bOfI", trace.buf[0..trace.len]);
    try std.testing.expectEqual(neg, trace.last_rel_focus);

    // focusNext advances from i1 -> b2; disabling b2 clears activeElement.
    try std.testing.expectEqual(@as(?rt.NodeId, b2), try doc.focusNext(&disp));
    try doc.setAttribute(b2, "disabled", "");
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.activeElement());

    // blurWithEvents on focused element clears focus and dispatches blur + focusout.
    try std.testing.expect(doc.focus(neg));
    trace.len = 0;
    try std.testing.expect(try doc.blurWithEvents(&disp));
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.activeElement());
    try std.testing.expectEqualStrings("bO", trace.buf[0..trace.len]);
}

test "FailingAllocator OOM sweep for MutationObserver and focus/tabindex" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            const html = "<html><body><div id=\"w\"><input id=\"a\" tabindex=\"1\"/><button id=\"b\">Go</button><p id=\"t\">hi</p></div></body></html>";
            var doc = try rt.Dom.loadHtml(allocator, html, .{});
            defer doc.deinit();

            const w = doc.getElementById("w").?;
            const a = doc.getElementById("a").?;
            const b = doc.getElementById("b").?;
            const t = doc.getElementById("t").?;
            const tnode = doc.get(t).?.first_child;

            var seen: usize = 0;
            var obs = rt.MutationObserver.init(allocator, struct {
                fn cb(ctx: ?*anyopaque, recs: []const rt.MutationRecord, _: *rt.MutationObserver) void {
                    const s: *usize = @ptrCast(@alignCast(ctx.?));
                    s.* += recs.len;
                }
            }.cb, &seen);
            defer obs.deinit();

            const flt = [_][]const u8{ "data-k", "class" };
            try obs.observe(&doc, w, .{
                .child_list = true,
                .subtree = true,
                .attribute_old_value = true,
                .attribute_filter = &flt,
                .character_data_old_value = true,
            });

            try doc.setAttribute(a, "data-k", "v1");
            try doc.setAttribute(a, "data-k", "v2");
            try doc.setTextContent(tnode, "bye");
            const s = try doc.createElement("span");
            try doc.appendChild(w, s);
            _ = try doc.removeChild(w, s);

            const taken = try obs.takeRecords(allocator);
            defer {
                for (taken) |*r| r.deinit(allocator);
                allocator.free(taken);
            }

            try doc.setAttribute(b, "class", "active");
            _ = doc.deliverMutationRecords();

            var disp = rt.EventDispatcher.init(allocator, 32);
            defer disp.deinit();
            const order = try doc.focusableOrder(allocator);
            defer allocator.free(order);
            _ = try doc.focusWithEvents(a, &disp);
            _ = try doc.focusNext(&disp);
            _ = try doc.blurWithEvents(&disp);
        }
    }.run, .{});
}

test "DocumentFragment: creation, atomic transfer via appendChild/insertBefore/replaceChild, and observer records" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator, "<html><body><ul id=\"list\"><li id=\"first\">A</li><li id=\"last\">Z</li></ul></body></html>", .{});
    defer doc.deinit();

    const list = doc.getElementById("list").?;
    const first = doc.getElementById("first").?;
    const last = doc.getElementById("last").?;

    const frag = try doc.createDocumentFragment();
    try std.testing.expect(doc.isDocumentFragment(frag));
    try std.testing.expectEqual(@as(u16, 11), doc.get(frag).?.nodeType());
    try std.testing.expectEqual(rt.ExtendedNodeKind.document_fragment, doc.get(frag).?.extendedKind());

    const item1 = try doc.createElement("li");
    try doc.setTextContent(item1, "B");
    const item2 = try doc.createElement("li");
    try doc.setTextContent(item2, "C");
    const note = try doc.createComment("mid");
    try std.testing.expectEqual(@as(u16, 8), doc.get(note).?.nodeType());

    try doc.appendChild(frag, item1);
    try doc.appendChild(frag, note);
    try doc.appendChild(frag, item2);

    const RecStats = struct {
        added_total: usize = 0,
        removed_total: usize = 0,
        records_seen: usize = 0,
        fn onMut(ctx: ?*anyopaque, recs: []const rt.MutationRecord, _: *rt.MutationObserver) void {
            const s: *@This() = @ptrCast(@alignCast(ctx.?));
            for (recs) |r| {
                s.records_seen += 1;
                s.added_total += r.added_nodes.len;
                s.removed_total += r.removed_nodes.len;
            }
        }
    };
    var stats = RecStats{};
    var obs = rt.MutationObserver.init(std.testing.allocator, RecStats.onMut, &stats);
    defer obs.deinit();
    try obs.observe(&doc, list, .{ .child_list = true });

    const gen_before = doc.generation;
    try doc.insertBefore(list, frag, last);
    try std.testing.expectEqual(gen_before + 1, doc.generation);
    // Fragment is emptied after transfer.
    try std.testing.expectEqual(rt.none, doc.get(frag).?.first_child);
    try std.testing.expectEqual(rt.none, doc.get(frag).?.last_child);

    const html_after = try doc.getInnerHTML(std.testing.allocator, list);
    defer std.testing.allocator.free(html_after);
    try std.testing.expectEqualStrings("<li id=\"first\">A</li><li>B</li><!--mid--><li>C</li><li id=\"last\">Z</li>", html_after);

    _ = doc.deliverMutationRecords();
    try std.testing.expectEqual(@as(usize, 1), stats.records_seen);
    try std.testing.expectEqual(@as(usize, 3), stats.added_total);

    // replaceChild with DocumentFragment replaces `first` with two items atomically.
    const rep_frag = try doc.createDocumentFragment();
    const r1 = try doc.createElement("li");
    try doc.setTextContent(r1, "X");
    const r2 = try doc.createElement("li");
    try doc.setTextContent(r2, "Y");
    try doc.appendChild(rep_frag, r1);
    try doc.appendChild(rep_frag, r2);

    const replaced = try doc.replaceChild(list, rep_frag, first);
    try std.testing.expectEqual(first, replaced);
    try std.testing.expectEqual(rt.none, doc.get(first).?.parent);
    try std.testing.expectEqual(rt.none, doc.get(rep_frag).?.first_child);

    const html_rep = try doc.getInnerHTML(std.testing.allocator, list);
    defer std.testing.allocator.free(html_rep);
    try std.testing.expectEqualStrings("<li>X</li><li>Y</li><li>B</li><!--mid--><li>C</li><li id=\"last\">Z</li>", html_rep);

    // Appending an empty fragment is a clean no-op.
    const gen_empty = doc.generation;
    try doc.appendChild(list, rep_frag);
    try std.testing.expectEqual(gen_empty, doc.generation);

    // Cycle & document-child rejection.
    try std.testing.expectError(error.HierarchyRequestError, doc.appendChild(list, doc.root));
    try std.testing.expectError(error.HierarchyRequestError, doc.appendChild(frag, frag));
}

test "Selector & traversal ergonomics: matches, closest, scoped querySelectorIn/AllIn, quoted commas" {
    const html =
        \\<html><body>
        \\  <section id="s1" class="card featured" data-tags="a,b">
        \\    <ul class="items">
        \\      <li id="l1" class="row">One</li>
        \\      <li id="l2" class="row active">Two</li>
        \\      <li id="l3" class="row">Three</li>
        \\    </ul>
        \\  </section>
        \\  <section id="s2" class="card">
        \\    <ul class="items">
        \\      <li id="l4" class="row">Four</li>
        \\    </ul>
        \\  </section>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const s1 = doc.getElementById("s1").?;
    const s2 = doc.getElementById("s2").?;
    const l1 = doc.getElementById("l1").?;
    const l2 = doc.getElementById("l2").?;
    const l3 = doc.getElementById("l3").?;
    const l4 = doc.getElementById("l4").?;

    // matches() with compound, attribute with quoted comma, :not(), :nth-child()
    try std.testing.expect(try doc.matches(std.testing.allocator, s1, "section.card[data-tags=\"a,b\"]"));
    try std.testing.expect(!(try doc.matches(std.testing.allocator, s2, "section.card[data-tags=\"a,b\"]")));
    try std.testing.expect(try doc.matches(std.testing.allocator, l2, "ul.items > li.row.active:nth-child(2)"));
    try std.testing.expect(try doc.matches(std.testing.allocator, l1, "li:first-child:not(.active)"));
    try std.testing.expect(try doc.matches(std.testing.allocator, l3, "li:last-child"));

    // closest() walks self -> ancestors
    try std.testing.expectEqual(@as(?rt.NodeId, l2), try doc.closest(std.testing.allocator, l2, "li.active"));
    try std.testing.expectEqual(@as(?rt.NodeId, s1), try doc.closest(std.testing.allocator, l2, "section.featured"));
    try std.testing.expectEqual(@as(?rt.NodeId, null), try doc.closest(std.testing.allocator, l4, "section.featured"));

    // Scoped querySelectorIn / querySelectorAllIn on Element
    const s1_rows = try doc.querySelectorAllIn(std.testing.allocator, s1, "li.row");
    defer std.testing.allocator.free(s1_rows);
    try std.testing.expectEqual(@as(usize, 3), s1_rows.len);
    try std.testing.expectEqual(l1, s1_rows[0]);
    try std.testing.expectEqual(@as(?rt.NodeId, l4), try doc.querySelectorIn(std.testing.allocator, s2, "li.row"));

    // Scoped querySelectorAllIn on DocumentFragment
    const frag = try doc.createDocumentFragment();
    const fp = try doc.createElement("p");
    try doc.setAttribute(fp, "class", "note");
    const fspan = try doc.createElement("span");
    try doc.setAttribute(fspan, "class", "hi");
    try doc.appendChild(fp, fspan);
    try doc.appendChild(frag, fp);

    const frag_hits = try doc.querySelectorAllIn(std.testing.allocator, frag, "p.note > span.hi");
    defer std.testing.allocator.free(frag_hits);
    try std.testing.expectEqual(@as(usize, 1), frag_hits.len);
    try std.testing.expectEqual(fspan, frag_hits[0]);

    // Invalid selector syntax fails closed
    try std.testing.expectError(error.InvalidSelector, doc.matches(std.testing.allocator, l1, ""));
    try std.testing.expectError(error.InvalidSelector, doc.matches(std.testing.allocator, l1, "div, "));
    try std.testing.expectError(error.InvalidSelector, doc.matches(std.testing.allocator, l1, "div[data-x=\"unterminated]"));
    try std.testing.expectError(error.InvalidSelector, doc.matches(std.testing.allocator, l1, "div:not(.a"));
}

test "DOM manipulation ergonomics: cloneNode, insertAdjacentElement/HTML, and classList replace/toggleForce" {
    const html = "<html><body><div id=\"wrap\"><p id=\"mid\" class=\"a b a\">Hello</p></div></body></html>";
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const wrap = doc.getElementById("wrap").?;
    const mid = doc.getElementById("mid").?;

    // cloneNode shallow vs deep
    const shallow = try doc.cloneNode(mid, false);
    try std.testing.expectEqual(rt.none, doc.get(shallow).?.first_child);
    try std.testing.expectEqualStrings("mid", doc.getAttribute(shallow, "id").?);

    const deep = try doc.cloneNode(mid, true);
    const deep_txt = try doc.getTextContent(std.testing.allocator, deep);
    defer std.testing.allocator.free(deep_txt);
    try std.testing.expectEqualStrings("Hello", deep_txt);

    // insertAdjacentElement across all 4 positions
    const bb = try doc.createElement("span");
    try doc.setTextContent(bb, "BB");
    const ab = try doc.createElement("i");
    try doc.setTextContent(ab, "AB");
    const be = try doc.createElement("b");
    try doc.setTextContent(be, "BE");
    const ae = try doc.createElement("em");
    try doc.setTextContent(ae, "AE");

    _ = try doc.insertAdjacentElement(mid, .beforebegin, bb);
    _ = try doc.insertAdjacentElement(mid, .afterbegin, ab);
    _ = try doc.insertAdjacentElement(mid, .beforeend, be);
    _ = try doc.insertAdjacentElement(mid, .afterend, ae);

    const wrap_html = try doc.getInnerHTML(std.testing.allocator, wrap);
    defer std.testing.allocator.free(wrap_html);
    try std.testing.expectEqualStrings(
        "<span>BB</span><p id=\"mid\" class=\"a b a\"><i>AB</i>Hello<b>BE</b></p><em>AE</em>",
        wrap_html,
    );

    // insertAdjacentHTML
    try doc.insertAdjacentHTML(mid, rt.InsertPosition.parse("BeforeBegin").?, "<u>1</u>");
    try doc.insertAdjacentHTML(mid, rt.InsertPosition.parse("AFTEREND").?, "<u>2</u>");
    try std.testing.expectEqual(@as(?rt.InsertPosition, null), rt.InsertPosition.parse("invalid"));

    const wrap_html2 = try doc.getInnerHTML(std.testing.allocator, wrap);
    defer std.testing.allocator.free(wrap_html2);
    try std.testing.expectEqualStrings(
        "<span>BB</span><u>1</u><p id=\"mid\" class=\"a b a\"><i>AB</i>Hello<b>BE</b></p><u>2</u><em>AE</em>",
        wrap_html2,
    );

    // Detached element rejects beforebegin/afterend
    const detached = try doc.createElement("div");
    try std.testing.expectError(error.HierarchyRequestError, doc.insertAdjacentHTML(detached, .beforebegin, "<b>x</b>"));
    try std.testing.expectError(error.HierarchyRequestError, doc.insertAdjacentElement(detached, .afterend, shallow));

    // classList replace (deduplicating), toggleForce, and whitespace/empty validation
    const cl = doc.classList(mid);
    try std.testing.expect(try cl.replace("a", "b"));
    try std.testing.expectEqualStrings("b", doc.getAttribute(mid, "class").?);
    try std.testing.expect(!(try cl.replace("missing", "c")));

    try std.testing.expect(try cl.toggleForce("x", true));
    try std.testing.expect(try cl.toggleForce("x", true));
    try std.testing.expect(cl.contains("x"));
    try std.testing.expect(!(try cl.toggleForce("x", false)));
    try std.testing.expect(!cl.contains("x"));

    try std.testing.expectError(error.SyntaxError, cl.add(""));
    try std.testing.expectError(error.InvalidCharacterError, cl.add("bad class"));
    try std.testing.expectError(error.InvalidCharacterError, cl.replace("b", "c\td"));
}

test "Event dispatch upgrades: passive listeners, stopImmediatePropagation, CustomEvent, re-entrancy & depth guard" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator, "<html><body><div id=\"box\"><button id=\"btn\">OK</button></div></body></html>", .{});
    defer doc.deinit();

    var disp = rt.EventDispatcher.init(std.testing.allocator, 64);
    defer disp.deinit();

    const btn = doc.getElementById("btn").?;
    const box = doc.getElementById("box").?;

    // 1. Passive listener ignores preventDefault()
    var passive_called = false;
    const passive_id = try disp.addEventListener(btn, "wheel", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const flag: *bool = @ptrCast(@alignCast(ctx.?));
            flag.* = true;
            ev.preventDefault();
        }
    }.cb, &passive_called, .{ .passive = true });

    var wheel_ev = rt.Event{ .type_name = "wheel", .bubbles = true, .cancelable = true };
    const wheel_ok = try disp.dispatch(&doc, btn, &wheel_ev);
    try std.testing.expect(passive_called);
    try std.testing.expect(wheel_ok);
    try std.testing.expect(!wheel_ev.default_prevented);
    try std.testing.expect(disp.removeEventListener(passive_id));

    // 2. stopImmediatePropagation halts remaining listeners on same target & bubble
    const Order = struct {
        buf: [16]u8 = @splat(0),
        len: usize = 0,
        fn push(self: *@This(), c: u8) void {
            self.buf[self.len] = c;
            self.len += 1;
        }
    };
    var ord = Order{};
    const first_cb = struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const o: *Order = @ptrCast(@alignCast(ctx.?));
            o.push('1');
            ev.stopImmediatePropagation();
        }
    }.cb;
    _ = try disp.addEventListener(btn, "tap", first_cb, &ord, .{});
    _ = try disp.addEventListener(btn, "tap", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const o: *Order = @ptrCast(@alignCast(ctx.?));
            o.push('2');
        }
    }.cb, &ord, .{});
    _ = try disp.addEventListener(box, "tap", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const o: *Order = @ptrCast(@alignCast(ctx.?));
            o.push('B');
        }
    }.cb, &ord, .{});

    var tap_ev = rt.Event{ .type_name = "tap", .bubbles = true, .cancelable = true };
    _ = try disp.dispatch(&doc, btn, &tap_ev);
    try std.testing.expectEqualStrings("1", ord.buf[0..ord.len]);

    // removeEventListenerByCallback removes first_cb; second dispatch now runs '2' and bubbles 'B'.
    try std.testing.expect(disp.removeEventListenerByCallback(btn, "tap", first_cb, false));
    ord.len = 0;
    var tap_ev2 = rt.Event{ .type_name = "tap", .bubbles = true, .cancelable = true };
    _ = try disp.dispatch(&doc, btn, &tap_ev2);
    try std.testing.expectEqualStrings("2B", ord.buf[0..ord.len]);

    // 3. Bounded CustomEvent payload
    var big_buf: [rt.max_detail_bytes + 1]u8 = undefined;
    @memset(&big_buf, 'x');
    try std.testing.expectError(
        error.DetailTooLarge,
        rt.CustomEvent.initWithBytes(std.testing.allocator, "ping", &big_buf, true, true),
    );

    var ce = try rt.CustomEvent.initWithBytes(std.testing.allocator, "ping", "{\"ok\":true}", true, true);
    defer ce.deinit();
    var saw_payload = false;
    _ = try disp.addEventListener(box, "ping", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const ok: *bool = @ptrCast(@alignCast(ctx.?));
            switch (ev.detail) {
                .bytes => |b| ok.* = std.mem.eql(u8, b, "{\"ok\":true}"),
                else => {},
            }
        }
    }.cb, &saw_payload, .{});
    _ = try disp.dispatchCustom(&doc, btn, &ce);
    try std.testing.expect(saw_payload);

    // 4. Re-entrant dispatch depth guard
    const Reenter = struct {
        disp: *rt.EventDispatcher,
        target: rt.NodeId,
        hits: usize = 0,
        hit_limit: bool = false,
        fn cb(ctx: ?*anyopaque, _: *rt.Event, d: *rt.Dom) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            self.hits += 1;
            var nested = rt.Event{ .type_name = "loop", .bubbles = false, .cancelable = false };
            _ = self.disp.dispatch(d, self.target, &nested) catch |err| {
                if (err == error.DispatchDepthExceeded) self.hit_limit = true;
            };
        }
    };
    var re = Reenter{ .disp = &disp, .target = btn };
    _ = try disp.addEventListener(btn, "loop", Reenter.cb, &re, .{});
    var loop_ev = rt.Event{ .type_name = "loop", .bubbles = false, .cancelable = false };
    _ = try disp.dispatch(&doc, btn, &loop_ev);
    try std.testing.expect(re.hit_limit);
    try std.testing.expectEqual(@as(usize, rt.max_dispatch_depth), re.hits);
}

test "FailingAllocator OOM sweep for DocumentFragment, selectors, cloneNode, insertAdjacentHTML, and CustomEvent" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var doc = try rt.Dom.loadHtml(allocator, "<html><body><div id=\"root\"><p id=\"p\" class=\"a\">hi</p></div></body></html>", .{});
            defer doc.deinit();

            const root_el = doc.getElementById("root").?;
            const p_el = doc.getElementById("p").?;

            const frag = try doc.createDocumentFragment();
            const span = try doc.createElement("span");
            try doc.setAttribute(span, "class", "x");
            try doc.appendChild(frag, span);
            try doc.appendChild(root_el, frag);

            const cloned = try doc.cloneNode(p_el, true);
            _ = try doc.insertAdjacentElement(p_el, .afterend, cloned);
            try doc.insertAdjacentHTML(p_el, .beforebegin, "<b>ok</b>");

            _ = try doc.classList(p_el).replace("a", "b");
            _ = try doc.classList(p_el).toggleForce("c", true);

            _ = try doc.matches(allocator, p_el, "div#root > p.b.c");
            _ = try doc.closest(allocator, p_el, "div#root");
            const scoped = try doc.querySelectorAllIn(allocator, root_el, "p, span.x");
            defer allocator.free(scoped);

            var disp = rt.EventDispatcher.init(allocator, 16);
            defer disp.deinit();
            var ce = try rt.CustomEvent.initWithBytes(allocator, "evt", "payload", true, true);
            defer ce.deinit();
            _ = try disp.dispatchCustom(&doc, p_el, &ce);
        }
    }.run, .{});
}

test "Track AV: MutationObserver full options, microtask batching, takeRecords, disconnect, and shadow isolation" {
    var mock = rt.MockFetcher{ .allocator = std.testing.allocator };
    defer mock.deinit();
    var sess = try rt.PageSession.init(std.testing.allocator, mock.fetcher(), .{});
    defer sess.deinit();

    var doc = try rt.Dom.loadHtml(
        std.testing.allocator,
        "<html><body><div id=\"host\" data-a=\"1\" data-b=\"2\"><p id=\"p\">hello</p></div></body></html>",
        .{},
    );
    defer doc.deinit();
    sess.doc.deinit();
    sess.doc = doc;
    doc = try rt.Dom.initEmpty(std.testing.allocator, .{}); // empty placeholder for defer

    const host = sess.doc.getElementById("host").?;
    const p = sess.doc.getElementById("p").?;
    const txt = sess.doc.get(p).?.first_child;

    const Log = struct {
        batches: usize = 0,
        records: usize = 0,
        saw_attr_old: bool = false,
        saw_char_old: bool = false,
        saw_filtered_b: bool = false,
        saw_shadow_leak: bool = false,
        shadow_target: rt.NodeId = rt.none,

        fn cb(ctx: ?*anyopaque, recs: []const rt.MutationRecord, _: *rt.MutationObserver) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            self.batches += 1;
            for (recs) |r| {
                self.records += 1;
                if (r.kind == .attributes) {
                    if (r.attribute_name) |an| {
                        if (std.mem.eql(u8, an, "data-a")) {
                            if (r.old_value) |ov| {
                                if (std.mem.eql(u8, ov, "1")) self.saw_attr_old = true;
                            }
                        }
                        if (std.mem.eql(u8, an, "data-b")) self.saw_filtered_b = true;
                    }
                }
                if (r.kind == .characterData) {
                    if (r.old_value) |ov| {
                        if (std.mem.eql(u8, ov, "hello")) self.saw_char_old = true;
                    }
                }
                if (r.target == self.shadow_target) self.saw_shadow_leak = true;
            }
        }
    };

    var log = Log{};
    var obs = rt.MutationObserver.init(std.testing.allocator, Log.cb, &log);
    defer obs.deinit();

    const filter = [_][]const u8{"data-a"};
    try obs.observe(&sess.doc, host, .{
        .child_list = true,
        .attributes = true,
        .attribute_old_value = true,
        .attribute_filter = &filter,
        .character_data = true,
        .character_data_old_value = true,
        .subtree = true,
    });

    // Attach shadow root and mutate inside it: must NOT leak to light-DOM ancestor observer.
    const sr = try sess.doc.attachShadow(host, .open);
    const s_div = try sess.doc.createElement("div");
    log.shadow_target = sr;
    try sess.doc.appendChild(sr, s_div);

    // Light DOM mutations queued for microtask batch.
    try sess.doc.setAttribute(host, "data-a", "10");
    try sess.doc.setAttribute(host, "data-b", "20"); // filtered out
    try sess.doc.setTextContent(txt, "world");

    // Microtask checkpoint delivers all light-DOM mutations in a single batch.
    const ran = sess.drainMicrotasks();
    try std.testing.expect(ran > 0);
    try std.testing.expectEqual(@as(usize, 1), log.batches);
    try std.testing.expectEqual(@as(usize, 2), log.records);
    try std.testing.expect(log.saw_attr_old);
    try std.testing.expect(log.saw_char_old);
    try std.testing.expect(!log.saw_filtered_b);
    try std.testing.expect(!log.saw_shadow_leak);

    // takeRecords drains synchronously without invoking callback.
    try sess.doc.setAttribute(host, "data-a", "11");
    const taken = try obs.takeRecords(std.testing.allocator);
    defer {
        for (taken) |*r| r.deinit(std.testing.allocator);
        std.testing.allocator.free(taken);
    }
    try std.testing.expectEqual(@as(usize, 1), taken.len);
    try std.testing.expectEqualStrings("10", taken[0].old_value.?);
    try std.testing.expectEqual(@as(usize, 1), log.batches);

    // disconnect stops further notifications.
    obs.disconnect();
    try sess.doc.setAttribute(host, "data-a", "12");
    _ = sess.drainMicrotasks();
    try std.testing.expectEqual(@as(usize, 1), log.batches);
}

test "Track AV: ShadowRoot attachShadow open/closed, scoped selectors, and default/named/flattened slots" {
    const html =
        \\<html><body>
        \\  <my-card id="card">
        \\    <span id="title" slot="header">Title</span>
        \\    <p id="body1">Body 1</p>
        \\    <!--comment not slottable-->
        \\    <p id="body2">Body 2</p>
        \\  </my-card>
        \\  <div id="closed-host"><span id="c-child">Hi</span></div>
        \\  <input id="bad-host" type="text">
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const card = doc.getElementById("card").?;
    const title = doc.getElementById("title").?;
    const body1 = doc.getElementById("body1").?;
    const body2 = doc.getElementById("body2").?;
    const closed_host = doc.getElementById("closed-host").?;
    const c_child = doc.getElementById("c-child").?;
    const bad_host = doc.getElementById("bad-host").?;

    // Invalid host & duplicate shadow root rejected.
    try std.testing.expectError(error.NotSupportedError, doc.attachShadow(bad_host, .open));
    const sr = try doc.attachShadow(card, .open);
    try std.testing.expectError(error.NotSupportedError, doc.attachShadow(card, .open));
    try std.testing.expectError(error.HierarchyRequestError, doc.appendChild(card, sr));

    try std.testing.expect(doc.isShadowRoot(sr));
    try std.testing.expectEqual(@as(u16, 11), doc.get(sr).?.nodeType());
    try std.testing.expectEqual(rt.ExtendedNodeKind.shadow_root, doc.get(sr).?.extendedKind());
    try std.testing.expectEqual(@as(?rt.NodeId, sr), doc.shadowRoot(card));
    try std.testing.expectEqual(@as(?rt.NodeId, card), doc.shadowHost(sr));

    // Build shadow tree: <div class="inner"><slot name="header"></slot><slot name="header"></slot><slot><em id="fb">fallback</em></slot><slot name="empty"><b id="fb2">empty-fb</b></slot></div>
    const inner = try doc.createElement("div");
    try doc.setAttribute(inner, "class", "inner");
    try doc.setAttribute(inner, "id", "shadow-only");
    const hdr_slot = try doc.createElement("slot");
    try doc.setAttribute(hdr_slot, "name", "header");
    const dup_hdr_slot = try doc.createElement("slot");
    try doc.setAttribute(dup_hdr_slot, "name", "header");
    const def_slot = try doc.createElement("slot");
    const empty_slot = try doc.createElement("slot");
    try doc.setAttribute(empty_slot, "name", "empty");
    const fb2 = try doc.createElement("b");
    try doc.appendChild(empty_slot, fb2);

    try doc.appendChild(inner, hdr_slot);
    try doc.appendChild(inner, dup_hdr_slot);
    try doc.appendChild(inner, def_slot);
    try doc.appendChild(inner, empty_slot);
    try doc.appendChild(sr, inner);

    // Scoped selector isolation: light DOM cannot see #shadow-only; ShadowRoot sees it.
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.getElementById("shadow-only"));
    try std.testing.expectEqual(@as(?rt.NodeId, null), try doc.querySelector(std.testing.allocator, ".inner"));
    try std.testing.expectEqual(@as(?rt.NodeId, inner), try doc.querySelectorIn(std.testing.allocator, sr, "div.inner"));
    const shadow_slots = try doc.querySelectorAllIn(std.testing.allocator, sr, "slot");
    defer std.testing.allocator.free(shadow_slots);
    try std.testing.expectEqual(@as(usize, 4), shadow_slots.len);

    // Slot assignment: named, duplicate-named, default, and fallback flatten.
    try std.testing.expectEqual(@as(?rt.NodeId, hdr_slot), doc.assignedSlot(title));
    try std.testing.expectEqual(@as(?rt.NodeId, def_slot), doc.assignedSlot(body1));

    const hdr_elems = try doc.assignedElements(std.testing.allocator, hdr_slot, .{});
    defer std.testing.allocator.free(hdr_elems);
    try std.testing.expectEqualSlices(rt.NodeId, &.{title}, hdr_elems);

    const dup_elems = try doc.assignedElements(std.testing.allocator, dup_hdr_slot, .{});
    defer std.testing.allocator.free(dup_elems);
    try std.testing.expectEqual(@as(usize, 0), dup_elems.len);

    const def_elems = try doc.assignedElements(std.testing.allocator, def_slot, .{});
    defer std.testing.allocator.free(def_elems);
    try std.testing.expectEqualSlices(rt.NodeId, &.{ body1, body2 }, def_elems);

    const empty_direct = try doc.assignedNodes(std.testing.allocator, empty_slot, .{ .flatten = false });
    defer std.testing.allocator.free(empty_direct);
    try std.testing.expectEqual(@as(usize, 0), empty_direct.len);

    const empty_flat = try doc.assignedElements(std.testing.allocator, empty_slot, .{ .flatten = true });
    defer std.testing.allocator.free(empty_flat);
    try std.testing.expectEqualSlices(rt.NodeId, &.{fb2}, empty_flat);

    // Closed shadow root hides shadowRoot() and assignedSlot() from public API.
    const csr = try doc.attachShadow(closed_host, .closed);
    const c_slot = try doc.createElement("slot");
    try doc.appendChild(csr, c_slot);
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.shadowRoot(closed_host));
    try std.testing.expectEqual(@as(?rt.NodeId, csr), doc.internalShadowRoot(closed_host));
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.assignedSlot(c_child));
}

test "Track AV: CustomEvent composed/composedPath retargeting and AbortController/AbortSignal cancellation" {
    var doc = try rt.Dom.loadHtml(
        std.testing.allocator,
        "<html><body><div id=\"outer\"><div id=\"open-host\"></div><div id=\"closed-host\"></div></div></body></html>",
        .{},
    );
    defer doc.deinit();

    const outer = doc.getElementById("outer").?;
    const open_host = doc.getElementById("open-host").?;
    const closed_host = doc.getElementById("closed-host").?;

    const open_sr = try doc.attachShadow(open_host, .open);
    const open_btn = try doc.createElement("button");
    try doc.appendChild(open_sr, open_btn);

    const closed_sr = try doc.attachShadow(closed_host, .closed);
    const closed_btn = try doc.createElement("button");
    try doc.appendChild(closed_sr, closed_btn);

    var disp = rt.EventDispatcher.init(std.testing.allocator, 64);
    defer disp.deinit();

    const Rec = struct {
        seen_outer: bool = false,
        seen_host: bool = false,
        seen_sr: bool = false,
        host_saw_target: rt.NodeId = rt.none,
        sr_saw_target: rt.NodeId = rt.none,
        host_path_len: usize = 0,
        host_saw_inner_in_path: bool = false,
        inner_node: rt.NodeId = rt.none,

        fn onOuter(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const s: *@This() = @ptrCast(@alignCast(ctx.?));
            s.seen_outer = true;
        }
        fn onHost(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const s: *@This() = @ptrCast(@alignCast(ctx.?));
            s.seen_host = true;
            s.host_saw_target = ev.target;
            const p = ev.composedPath();
            s.host_path_len = p.len;
            for (p) |nid| {
                if (nid == s.inner_node) s.host_saw_inner_in_path = true;
            }
        }
        fn onSr(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const s: *@This() = @ptrCast(@alignCast(ctx.?));
            s.seen_sr = true;
            s.sr_saw_target = ev.target;
        }
    };

    // 1. Non-composed CustomEvent stops at ShadowRoot boundary.
    var r1 = Rec{ .inner_node = open_btn };
    _ = try disp.addEventListener(outer, "ping", Rec.onOuter, &r1, .{});
    _ = try disp.addEventListener(open_host, "ping", Rec.onHost, &r1, .{});
    _ = try disp.addEventListener(open_sr, "ping", Rec.onSr, &r1, .{});

    var ce_noncomp = try rt.CustomEvent.init("ping", .{ .bubbles = true, .cancelable = true, .composed = false, .detail = .{ .integer = 7 } });
    defer ce_noncomp.deinit();
    _ = try disp.dispatchCustom(&doc, open_btn, &ce_noncomp);
    try std.testing.expect(r1.seen_sr);
    try std.testing.expectEqual(open_btn, r1.sr_saw_target);
    try std.testing.expect(!r1.seen_host);
    try std.testing.expect(!r1.seen_outer);

    // 2. Composed CustomEvent crosses open ShadowRoot, retargets event.target to host, exposes inner in composedPath().
    r1 = .{ .inner_node = open_btn };
    var ce_comp = try rt.CustomEvent.initWithBytesComposed(std.testing.allocator, "ping", "hi", true, true, true);
    defer ce_comp.deinit();
    _ = try disp.dispatchCustom(&doc, open_btn, &ce_comp);
    try std.testing.expect(r1.seen_sr);
    try std.testing.expect(r1.seen_host);
    try std.testing.expect(r1.seen_outer);
    try std.testing.expectEqual(open_btn, r1.sr_saw_target);
    try std.testing.expectEqual(open_host, r1.host_saw_target);
    try std.testing.expect(r1.host_saw_inner_in_path);
    // composedPath() is empty outside dispatch.
    try std.testing.expectEqual(@as(usize, 0), ce_comp.asEvent().composedPath().len);

    // 3. Composed event from closed ShadowRoot crosses to host & retargets, but hides closed nodes from composedPath().
    var r2 = Rec{ .inner_node = closed_btn };
    _ = try disp.addEventListener(closed_host, "cping", Rec.onHost, &r2, .{});
    _ = try disp.addEventListener(closed_sr, "cping", Rec.onSr, &r2, .{});
    var c_ev = rt.Event{ .type_name = "cping", .bubbles = true, .cancelable = true, .composed = true };
    _ = try disp.dispatch(&doc, closed_btn, &c_ev);
    try std.testing.expect(r2.seen_sr);
    try std.testing.expect(r2.seen_host);
    try std.testing.expectEqual(closed_host, r2.host_saw_target);
    try std.testing.expect(!r2.host_saw_inner_in_path);

    // 4. AbortController / AbortSignal listener cancellation (pre-aborted, normal abort, re-entrant abort).
    var ac = rt.AbortController.init();
    var abort_cb_fired = false;
    try std.testing.expect(ac.signal().addAbortCallback(struct {
        fn onAbort(ctx: ?*anyopaque, sig: *const rt.AbortSignal) void {
            const flag: *bool = @ptrCast(@alignCast(ctx.?));
            if (sig.aborted and sig.reason != null and std.mem.eql(u8, sig.reason.?, "stop")) {
                flag.* = true;
            }
        }
    }.onAbort, &abort_cb_fired));

    var hits: usize = 0;
    const lid = try disp.addEventListener(outer, "sigtest", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const h: *usize = @ptrCast(@alignCast(ctx.?));
            h.* += 1;
        }
    }.cb, &hits, .{ .signal = ac.signal() });
    try std.testing.expect(lid != 0);

    var sev = rt.Event{ .type_name = "sigtest", .bubbles = false };
    _ = try disp.dispatch(&doc, outer, &sev);
    try std.testing.expectEqual(@as(usize, 1), hits);

    ac.abort("stop");
    try std.testing.expect(abort_cb_fired);
    _ = try disp.dispatch(&doc, outer, &sev);
    try std.testing.expectEqual(@as(usize, 1), hits);

    // Adding with an already-aborted signal is a no-op returning 0.
    const skipped = try disp.addEventListener(outer, "sigtest", struct {
        fn cb(_: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {}
    }.cb, null, .{ .signal = ac.signal() });
    try std.testing.expectEqual(@as(u64, 0), skipped);
}

test "Track AV: DOMTokenList extensions and Dataset (DOMStringMap) camelCase/kebab-case" {
    var doc = try rt.Dom.loadHtml(
        std.testing.allocator,
        "<html><body><div id=\"el\" class=\"a b a c\" data-user-id=\"42\" data-api-v2-key=\"xyz\"></div></body></html>",
        .{},
    );
    defer doc.deinit();

    const el = doc.getElementById("el").?;

    // DOMTokenList (alias of ClassList)
    const tl: rt.DOMTokenList = doc.classList(el);
    try std.testing.expectEqual(@as(usize, 3), tl.length());
    try std.testing.expectEqualStrings("a", tl.item(0).?);
    try std.testing.expectEqualStrings("b", tl.item(1).?);
    try std.testing.expectEqualStrings("c", tl.item(2).?);
    try std.testing.expectEqual(@as(?[]const u8, null), tl.item(3));
    try std.testing.expectEqualStrings("a b a c", tl.value());

    try tl.addMany(&.{ "d", "e" });
    try std.testing.expectEqual(@as(usize, 5), tl.length());
    try std.testing.expectError(error.InvalidCharacterError, tl.addMany(&.{ "f", "bad token" }));
    // Atomic validation: "f" was NOT added.
    try std.testing.expect(!tl.contains("f"));

    try tl.removeMany(&.{ "a", "d" });
    try std.testing.expect(!tl.contains("a"));
    try std.testing.expect(!tl.contains("d"));
    try std.testing.expectEqual(@as(usize, 3), tl.length());

    try tl.setValue("solo");
    try std.testing.expectEqual(@as(usize, 1), tl.length());
    try std.testing.expectEqualStrings("solo", tl.item(0).?);

    // Dataset (DOMStringMap)
    const ds = doc.dataset(el);
    try std.testing.expect(try ds.has("userId"));
    try std.testing.expectEqualStrings("42", (try ds.get("userId")).?);
    try std.testing.expectEqualStrings("xyz", (try ds.get("apiV2Key")).?);

    try ds.set("themeMode", "dark");
    try std.testing.expectEqualStrings("dark", doc.getAttribute(el, "data-theme-mode").?);

    const keys = try ds.keys(std.testing.allocator);
    defer {
        for (keys) |k| std.testing.allocator.free(k);
        std.testing.allocator.free(keys);
    }
    try std.testing.expectEqual(@as(usize, 3), keys.len);
    try std.testing.expectEqualStrings("userId", keys[0]);
    try std.testing.expectEqualStrings("apiV2Key", keys[1]);
    try std.testing.expectEqualStrings("themeMode", keys[2]);

    const entries = try ds.entries(std.testing.allocator);
    defer {
        for (entries) |*e| e.deinit(std.testing.allocator);
        std.testing.allocator.free(entries);
    }
    try std.testing.expectEqual(@as(usize, 3), entries.len);
    try std.testing.expectEqualStrings("dark", entries[2].value);

    try std.testing.expect(try ds.delete("userId"));
    try std.testing.expect(!(try ds.has("userId")));
    try std.testing.expectError(error.SyntaxError, ds.set("bad-key", "1"));
    try std.testing.expectError(error.InvalidCharacterError, ds.set("bad key", "1"));
}

test "Track AV: Range API boundaries, toString, cloneContents, extractContents, deleteContents, insertNode" {
    var doc = try rt.Dom.loadHtml(
        std.testing.allocator,
        "<!doctype html><html><body><div id=\"box\"><p id=\"p1\">Hello world</p><p id=\"p2\">Second</p></div></body></html>",
        .{},
    );
    defer doc.deinit();

    const box = doc.getElementById("box").?;
    const p1 = doc.getElementById("p1").?;
    const p2 = doc.getElementById("p2").?;
    const t1 = doc.get(p1).?.first_child;
    const t2 = doc.get(p2).?.first_child;

    var r = doc.createRange();
    try std.testing.expect(r.collapsed());

    // Text slice range + toString + cloneContents.
    try r.setStart(t1, 6);
    try r.setEnd(t1, 11);
    try std.testing.expect(!r.collapsed());
    const s1 = try r.toString(std.testing.allocator);
    defer std.testing.allocator.free(s1);
    try std.testing.expectEqualStrings("world", s1);

    const cloned = try r.cloneContents();
    const cloned_txt = try doc.getTextContent(std.testing.allocator, cloned);
    defer std.testing.allocator.free(cloned_txt);
    try std.testing.expectEqualStrings("world", cloned_txt);

    // Cross-node range + commonAncestorContainer + compareBoundaryPoints.
    var r2 = doc.createRange();
    try r2.setStart(t1, 6);
    try r2.setEnd(t2, 3);
    try std.testing.expectEqual(box, try r2.commonAncestorContainer());
    try std.testing.expectEqual(@as(i8, 0), try r.compareBoundaryPoints(.start_to_start, &r2));
    try std.testing.expectEqual(@as(i8, -1), try r.compareBoundaryPoints(.end_to_end, &r2));

    const span_str = try r2.toString(std.testing.allocator);
    defer std.testing.allocator.free(span_str);
    try std.testing.expectEqualStrings("worldSec", span_str);

    // extractContents removes the span and collapses r2.
    const extracted = try r2.extractContents();
    try std.testing.expect(r2.collapsed());
    const ext_txt = try doc.getTextContent(std.testing.allocator, extracted);
    defer std.testing.allocator.free(ext_txt);
    try std.testing.expectEqualStrings("worldSec", ext_txt);

    const p1_after = try doc.getTextContent(std.testing.allocator, p1);
    defer std.testing.allocator.free(p1_after);
    try std.testing.expectEqualStrings("Hello ", p1_after);
    const p2_after = try doc.getTextContent(std.testing.allocator, p2);
    defer std.testing.allocator.free(p2_after);
    try std.testing.expectEqualStrings("ond", p2_after);

    // insertNode splits a text node cleanly.
    var r3 = doc.createRange();
    try r3.setStart(t1, 2);
    try r3.setEnd(t1, 2);
    const mark = try doc.createElement("b");
    try doc.setTextContent(mark, "!");
    try r3.insertNode(mark);
    const p1_html = try doc.getInnerHTML(std.testing.allocator, p1);
    defer std.testing.allocator.free(p1_html);
    try std.testing.expectEqualStrings("He<b>!</b>llo ", p1_html);

    // Hostile boundary checks.
    try std.testing.expectError(error.IndexSizeError, r3.setStart(t1, 999));
    const detached = try doc.createElement("div");
    try std.testing.expectError(error.InvalidNodeTypeError, r3.selectNode(detached));
    var r_det = doc.createRange();
    try r_det.selectNodeContents(detached);
    try std.testing.expectError(error.WrongDocumentError, r3.compareBoundaryPoints(.start_to_start, &r_det));
}

test "Track AV: TreeWalker and NodeIterator with WhatToShow and accept/skip/reject filters" {
    const html =
        \\<html><body><div id="root"><section id="s1"><span id="a">A</span><!--note--></section><div id="skip-me"><span id="inside-skip">S</span></div><div id="reject-me"><span id="inside-reject">R</span></div><p id="end">Z</p></div></body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const root = doc.getElementById("root").?;
    const s1 = doc.getElementById("s1").?;
    const a = doc.getElementById("a").?;
    const inside_skip = doc.getElementById("inside-skip").?;
    const inside_reject = doc.getElementById("inside-reject").?;
    const end_p = doc.getElementById("end").?;

    const customFilter = struct {
        fn f(_: ?*anyopaque, d: *const rt.Dom, nid: rt.NodeId) rt.FilterResult {
            if (d.getAttribute(nid, "id")) |id| {
                if (std.mem.eql(u8, id, "skip-me")) return .skip;
                if (std.mem.eql(u8, id, "reject-me")) return .reject;
            }
            return .accept;
        }
    }.f;

    // TreeWalker: .reject skips subtree (#inside-reject NOT visited); .skip descends (#inside-skip visited).
    var tw = doc.createTreeWalker(root, rt.WhatToShow.SHOW_ELEMENT, customFilter, null);
    try std.testing.expectEqual(@as(?rt.NodeId, s1), tw.firstChild());
    try std.testing.expectEqual(@as(?rt.NodeId, a), tw.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, inside_skip), tw.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, end_p), tw.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, null), tw.nextNode());
    // Backward navigation.
    try std.testing.expectEqual(@as(?rt.NodeId, inside_skip), tw.previousNode());
    try std.testing.expectEqual(@as(?rt.NodeId, a), tw.previousNode());
    try std.testing.expectEqual(@as(?rt.NodeId, s1), tw.parentNode());

    // NodeIterator: .reject does NOT skip subtree (visits #inside-reject as well).
    var ni = doc.createNodeIterator(root, rt.WhatToShow.SHOW_ELEMENT, customFilter, null);
    try std.testing.expectEqual(@as(?rt.NodeId, root), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, s1), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, a), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, inside_skip), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, inside_reject), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, end_p), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, null), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, end_p), ni.previousNode());
    try std.testing.expectEqual(@as(?rt.NodeId, inside_reject), ni.previousNode());

    // Comment-only iterator.
    var ci = doc.createNodeIterator(root, rt.WhatToShow.SHOW_COMMENT, null, null);
    const c_node = ci.nextNode().?;
    try std.testing.expectEqualStrings("note", doc.get(c_node).?.text);
    try std.testing.expectEqual(@as(?rt.NodeId, null), ci.nextNode());
}

test "Track AV: FailingAllocator OOM sweep across ShadowRoot, slots, composed events, Dataset, Range, TreeWalker, MutationObserver" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var doc = try rt.Dom.loadHtml(
                allocator,
                "<html><body><div id=\"host\" class=\"a b\" data-item-id=\"1\"><span id=\"s\" slot=\"h\">Hi</span><p id=\"p\">Hello world</p></div></body></html>",
                .{},
            );
            defer doc.deinit();

            const host = doc.getElementById("host").?;
            const p = doc.getElementById("p").?;

            // ShadowRoot + slot assignment
            const sr = try doc.attachShadow(host, .open);
            const slot_el = try doc.createElement("slot");
            try doc.setAttribute(slot_el, "name", "h");
            try doc.appendChild(sr, slot_el);
            const assigned = try doc.assignedElements(allocator, slot_el, .{ .flatten = true });
            defer allocator.free(assigned);

            // Composed CustomEvent + AbortSignal
            var disp = rt.EventDispatcher.init(allocator, 16);
            defer disp.deinit();
            var ac = rt.AbortController.init();
            _ = try disp.addEventListener(host, "ev", struct {
                fn cb(_: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {}
            }.cb, null, .{ .signal = ac.signal() });
            var ce = try rt.CustomEvent.initWithBytesComposed(allocator, "ev", "ok", true, true, true);
            defer ce.deinit();
            _ = try disp.dispatchCustom(&doc, slot_el, &ce);
            ac.abort("done");

            // DOMTokenList + Dataset
            try doc.classList(host).addMany(&.{ "c", "d" });
            try doc.dataset(host).set("nextKey", "val");
            const ks = try doc.dataset(host).keys(allocator);
            defer {
                for (ks) |k| allocator.free(k);
                allocator.free(ks);
            }
            const es = try doc.dataset(host).entries(allocator);
            defer {
                for (es) |*e| e.deinit(allocator);
                allocator.free(es);
            }

            // Range + TreeWalker + NodeIterator
            var r = doc.createRange();
            try r.selectNodeContents(p);
            const rs = try r.toString(allocator);
            defer allocator.free(rs);
            _ = try r.cloneContents();

            var tw = doc.createTreeWalker(host, rt.WhatToShow.SHOW_ELEMENT, null, null);
            _ = tw.nextNode();
            var ni = doc.createNodeIterator(host, rt.WhatToShow.SHOW_TEXT, null, null);
            _ = ni.nextNode();

            // MutationObserver
            var obs = rt.MutationObserver.init(allocator, struct {
                fn cb(_: ?*anyopaque, _: []const rt.MutationRecord, _: *rt.MutationObserver) void {}
            }.cb, null);
            defer obs.deinit();
            try obs.observe(&doc, host, .{ .attributes = true, .attribute_old_value = true });
            try doc.setAttribute(host, "data-item-id", "2");
            _ = doc.deliverMutationRecords();
        }
    }.run, .{});
}

test "input payload, trust, and origin reach listeners; script events default to untrusted" {
    const allocator = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(allocator, "<body><input id=\"a\"><input id=\"b\"></body>", .{});
    defer doc.deinit();
    var dispatcher = rt.EventDispatcher.init(allocator, 16);
    defer dispatcher.deinit();
    const a = doc.getElementById("a").?;

    const Seen = struct {
        x: f64 = 0,
        buttons: u16 = 0,
        shift: bool = false,
        trusted: ?bool = null,
        origin: rt.EventOrigin = .none,

        fn on(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            self.trusted = ev.is_trusted;
            self.origin = ev.origin;
            switch (ev.payload) {
                .pointer => |p| {
                    self.x = p.client_x;
                    self.buttons = p.buttons;
                    self.shift = p.modifiers.shift;
                },
                else => {},
            }
        }
    };
    var seen = Seen{};
    for ([_][]const u8{ "mousedown", "custom", "focus" }) |name| {
        _ = try dispatcher.addEventListener(a, name, Seen.on, &seen, .{});
    }

    var press = rt.Event{
        .type_name = "mousedown",
        .payload = .{ .pointer = .{ .client_x = 12.5, .buttons = 1, .modifiers = .{ .shift = true } } },
        .is_trusted = true,
        .origin = .agent,
    };
    _ = try dispatcher.dispatch(&doc, a, &press);
    try std.testing.expectEqual(@as(f64, 12.5), seen.x);
    try std.testing.expectEqual(@as(u16, 1), seen.buttons);
    try std.testing.expect(seen.shift);
    try std.testing.expect(seen.trusted.?);
    try std.testing.expectEqual(rt.EventOrigin.agent, seen.origin);

    var custom = rt.Event{ .type_name = "custom" };
    _ = try dispatcher.dispatch(&doc, a, &custom);
    try std.testing.expect(!seen.trusted.?);
    try std.testing.expectEqual(rt.EventOrigin.none, seen.origin);

    try std.testing.expect(try doc.focusWithEvents(a, &dispatcher));
    try std.testing.expect(seen.trusted.?);

    // The bit order is the CDP `modifiers` field: Alt=1, Ctrl=2, Meta=4, Shift=8.
    try std.testing.expectEqual(rt.Modifiers{ .ctrl = true, .shift = true }, @as(rt.Modifiers, @bitCast(@as(u8, 10))));
}

test "focus stops when a blur listener replaces the document" {
    const allocator = std.testing.allocator;
    const Page = struct {
        dispatcher: *rt.EventDispatcher,
        late_events: usize = 0,

        fn replace(ctx: ?*anyopaque, _: *rt.Event, doc: *rt.Dom) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            const next = rt.Dom.loadHtml(std.testing.allocator, "<body><input></body>", .{}) catch unreachable;
            doc.deinit();
            doc.* = next;
            self.dispatcher.clear();
            for (0..doc.nodes.items.len) |id| {
                for ([_][]const u8{ "focus", "focusin", "focusout" }) |name| {
                    _ = self.dispatcher.addEventListener(@intCast(id), name, count, self, .{}) catch unreachable;
                }
            }
        }

        fn count(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            self.late_events += 1;
        }
    };
    for ([_]bool{ true, false }) |move| {
        var doc = try rt.Dom.loadHtml(allocator, "<body><input id=\"a\"><input id=\"b\"></body>", .{});
        defer doc.deinit();
        var dispatcher = rt.EventDispatcher.init(allocator, 64);
        defer dispatcher.deinit();
        var page = Page{ .dispatcher = &dispatcher };
        const a = doc.getElementById("a").?;
        const b = doc.getElementById("b").?;
        try std.testing.expect(doc.focus(a));
        _ = try dispatcher.addEventListener(a, "blur", Page.replace, &page, .{});
        _ = if (move) try doc.focusWithEvents(b, &dispatcher) else try doc.blurWithEvents(&dispatcher);
        try std.testing.expectEqual(@as(usize, 0), page.late_events);
        try std.testing.expectEqual(@as(?rt.NodeId, null), doc.activeElement());
    }
}

test "an edited field fires change before blur only when its value differs, and reset restores defaults" {
    const allocator = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(allocator,
        \\<body><form id="f"><input id="t" value="one"><input id="c" type="checkbox" checked>
        \\<input id="r1" type="radio" name="g" checked><input id="r2" type="radio" name="g"></form>
        \\<input id="r3" type="radio" name="g" checked></body>
    , .{});
    defer doc.deinit();
    var dispatcher = rt.EventDispatcher.init(allocator, 16);
    defer dispatcher.deinit();
    const Log = struct {
        buf: [64]u8 = undefined,
        len: usize = 0,
        fn on(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            const part = std.fmt.bufPrint(self.buf[self.len..], "{s} ", .{ev.type_name}) catch return;
            self.len += part.len;
        }
    };
    var log = Log{};
    const t = doc.getElementById("t").?;
    for ([_][]const u8{ "change", "blur" }) |name| _ = try dispatcher.addEventListener(t, name, Log.on, &log, .{});

    try std.testing.expect(doc.focus(t));
    try rt.forms.editValue(&doc, t, "two");
    try rt.forms.editValue(&doc, t, "three");
    _ = try doc.blurWithEvents(&dispatcher);
    try std.testing.expectEqualStrings("change blur ", log.buf[0..log.len]);

    log.len = 0;
    try std.testing.expect(doc.focus(t));
    try rt.forms.editValue(&doc, t, "four");
    try rt.forms.editValue(&doc, t, "three");
    _ = try doc.blurWithEvents(&dispatcher);
    try std.testing.expectEqualStrings("blur ", log.buf[0..log.len]);

    const c = doc.getElementById("c").?;
    const r1 = doc.getElementById("r1").?;
    const r2 = doc.getElementById("r2").?;
    const r3 = doc.getElementById("r3").?;
    const taken_back = rt.forms.Toggle.apply(&doc, r2);
    try std.testing.expect(rt.forms.isChecked(&doc, r2) and !rt.forms.isChecked(&doc, r1));
    taken_back.revert(&doc);
    try std.testing.expect(!rt.forms.isChecked(&doc, r2) and rt.forms.isChecked(&doc, r1));

    _ = rt.forms.Toggle.apply(&doc, r2);
    _ = rt.forms.Toggle.apply(&doc, c);
    _ = rt.forms.toggleControl(&doc, r3);
    try std.testing.expect(rt.forms.isChecked(&doc, r2));
    try rt.forms.editValue(&doc, t, "five");
    rt.forms.resetForm(&doc, doc.getElementById("f").?);
    const value = try rt.forms.getValue(&doc, allocator, t);
    defer allocator.free(value);
    try std.testing.expectEqualStrings("one", value);
    try std.testing.expect(rt.forms.isChecked(&doc, c) and rt.forms.isChecked(&doc, r1));
    try std.testing.expect(!rt.forms.isChecked(&doc, r2) and rt.forms.isChecked(&doc, r3));
}

test "capturing listeners on the target run before the others" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator, "<html><body><button id=\"btn\">Go</button></body></html>", .{});
    defer doc.deinit();
    var disp = rt.EventDispatcher.init(std.testing.allocator, 8);
    defer disp.deinit();
    const btn = doc.getElementById("btn").?;
    const Log = struct {
        buf: [8]u8 = @splat(0),
        len: usize = 0,
        fn on(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const l: *@This() = @ptrCast(@alignCast(ctx.?));
            l.buf[l.len] = if (ev.phase == .at_target) 'b' else '?';
            l.len += 1;
        }
        fn onCapture(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const l: *@This() = @ptrCast(@alignCast(ctx.?));
            l.buf[l.len] = if (ev.phase == .at_target) 'c' else '?';
            l.len += 1;
        }
        fn stop(_: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            ev.stopPropagation();
        }
    };
    var log = Log{};
    _ = try disp.addEventListener(btn, "click", Log.on, &log, .{});
    _ = try disp.addEventListener(btn, "click", Log.onCapture, &log, .{ .capture = true });
    var ev = rt.Event{ .type_name = "click" };
    _ = try disp.dispatch(&doc, btn, &ev);
    try std.testing.expectEqualStrings("cb", log.buf[0..log.len]);

    // Stopping propagation while capturing leaves out the target's other listeners.
    _ = try disp.addEventListener(btn, "click", Log.stop, null, .{ .capture = true });
    log.len = 0;
    var stopped = rt.Event{ .type_name = "click" };
    _ = try disp.dispatch(&doc, btn, &stopped);
    try std.testing.expectEqualStrings("c", log.buf[0..log.len]);
}

test "a checkbox or radio button's value is its attribute or on" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator,
        \\<html><body><form id="f" action="/s"><input id="c" type="checkbox" name="c" checked><input id="r" type="RADIO" name="r">
        \\<input id="r2" type="radio" name="r" checked><input id="t" name="t"></form></body></html>
    , .{});
    defer doc.deinit();
    const Case = struct { id: []const u8, value: []const u8 };
    for ([_]Case{ .{ .id = "c", .value = "on" }, .{ .id = "r", .value = "on" }, .{ .id = "t", .value = "" } }) |case| {
        const value = try rt.forms.getValue(&doc, std.testing.allocator, doc.getElementById(case.id).?);
        defer std.testing.allocator.free(value);
        try std.testing.expectEqualStrings(case.value, value);
    }
    try rt.forms.setValue(&doc, doc.getElementById("c").?, "yes");
    try std.testing.expectEqualStrings("yes", doc.getAttribute(doc.getElementById("c").?, "value").?);
    rt.forms.assignChecked(&doc, doc.getElementById("r").?, true);
    try std.testing.expect(!rt.forms.isChecked(&doc, doc.getElementById("r2").?));

    var request = try rt.forms.buildSubmission(std.testing.allocator, &doc, doc.getElementById("f").?, null, "https://example.com/", null);
    defer request.deinit(std.testing.allocator);
    try std.testing.expectEqualStrings("https://example.com/s?c=yes&r=on&t=", request.url);
}

test "removing the focused element or its ancestor fires no focus events" {
    for ([_][]const u8{ "name", "box" }) |removed| {
        var doc = try rt.Dom.loadHtml(std.testing.allocator, "<html><body><div id=\"box\"><input id=\"name\"></div></body></html>", .{});
        defer doc.deinit();
        var disp = rt.EventDispatcher.init(std.testing.allocator, 8);
        defer disp.deinit();
        const name = doc.getElementById("name").?;
        try std.testing.expect(try doc.focusWithEvents(name, &disp));
        var fired: usize = 0;
        const Counter = struct {
            fn on(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
                @as(*usize, @ptrCast(@alignCast(ctx.?))).* += 1;
            }
        };
        for ([_][]const u8{ "blur", "focusout", "change" }) |kind| _ = try disp.addEventListener(name, kind, Counter.on, &fired, .{});
        const gone = doc.getElementById(removed).?;
        _ = try doc.removeChild(doc.get(gone).?.parent, gone);
        try std.testing.expectEqual(@as(?rt.NodeId, null), doc.activeElement());
        try std.testing.expectEqual(@as(usize, 0), fired);
    }
}

test "tabbableAround splits the tab stops at a node in document order" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator,
        \\<html><body><button id="a" tabindex="2">a</button><div id="at"><button id="b">b</button></div><button id="c" tabindex="1">c</button></body></html>
    , .{});
    defer doc.deinit();
    const around = try doc.tabbableAround(std.testing.allocator, doc.getElementById("at").?);
    defer std.testing.allocator.free(around.ids);
    try std.testing.expectEqualSlices(rt.NodeId, &.{ doc.getElementById("a").?, doc.getElementById("b").?, doc.getElementById("c").? }, around.ids);
    try std.testing.expectEqual(@as(usize, 1), around.before);
}

test "a value knows how often it changed and whether the user changed it last" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator,
        \\<html><body><form id="f"><input id="i" value="one"><textarea id="a">one</textarea></form></body></html>
    , .{});
    defer doc.deinit();
    const form = doc.getElementById("f").?;
    for ([_][]const u8{ "i", "a" }) |id| {
        errdefer std.debug.print("field: {s}\n", .{id});
        const field = doc.getElementById(id).?;
        const state = &doc.getMut(field).?.form_state;
        const Step = struct { act: enum { script, user, reset }, value: []const u8 = "", changes: u64, edited: bool };
        for ([_]Step{
            .{ .act = .reset, .changes = 0, .edited = false },
            .{ .act = .script, .value = "one", .changes = 0, .edited = false },
            .{ .act = .reset, .changes = 0, .edited = false },
            .{ .act = .script, .value = "two", .changes = 1, .edited = false },
            .{ .act = .script, .value = "one", .changes = 2, .edited = false },
            .{ .act = .user, .value = "on", .changes = 3, .edited = true },
            .{ .act = .script, .value = "on", .changes = 3, .edited = false },
            .{ .act = .user, .value = "o", .changes = 4, .edited = true },
            .{ .act = .reset, .changes = 5, .edited = false },
        }, 0..) |step, i| {
            errdefer std.debug.print("step {d}\n", .{i});
            switch (step.act) {
                .script => try rt.forms.setValue(&doc, field, step.value),
                .user => try rt.forms.editValue(&doc, field, step.value),
                .reset => rt.forms.resetForm(&doc, form),
            }
            try std.testing.expectEqual(step.changes, state.value_revision);
            try std.testing.expectEqual(step.edited, state.user_edited);
        }
    }
}

/// Checks which styles changed, by their `id`, and forgets them.
fn expectChangedStyles(dom: *rt.Dom, expected: []const u8) !void {
    var seen: std.ArrayList(u8) = .empty;
    defer seen.deinit(std.testing.allocator);
    while (dom.firstChangedStyle()) |id| : (dom.dropChangedStyle()) {
        try seen.appendSlice(std.testing.allocator, dom.getAttribute(id, "id") orelse "?");
    }
    try std.testing.expectEqualStrings(expected, seen.items);
}

test "every way to insert a style or to change its content is noted once" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<head><style id=\"p\">x</style></head><body><i></i></body>", .{});
    defer dom.deinit();
    const body = dom.body_id;
    const p = dom.getElementById("p").?;
    try expectChangedStyles(&dom, "");

    const a = try dom.createElement("style");
    try dom.setAttribute(a, "id", "a");
    const b = try dom.createElement("style");
    try dom.setAttribute(b, "id", "b");
    try expectChangedStyles(&dom, "");
    try dom.appendChild(body, a);
    try dom.appendChild(body, try dom.createElement("div"));
    try expectChangedStyles(&dom, "a");
    try dom.appendChild(body, a);
    try expectChangedStyles(&dom, "a");
    try dom.insertBefore(body, b, a);
    try expectChangedStyles(&dom, "b");
    _ = try dom.replaceChild(body, a, b);
    try expectChangedStyles(&dom, "a");

    // In a subtree, a fragment and a shadow tree.
    const box = try dom.createElement("div");
    try dom.appendChild(box, a);
    try dom.appendChild(box, b);
    try expectChangedStyles(&dom, "ab");
    try dom.appendChild(body, box);
    try expectChangedStyles(&dom, "ab");
    const fragment = try dom.createDocumentFragment();
    try dom.appendChild(fragment, b);
    try dom.appendChild(fragment, a);
    try expectChangedStyles(&dom, "ba");
    try dom.insertBefore(body, fragment, box);
    try expectChangedStyles(&dom, "ba");
    try dom.appendChild(fragment, a);
    try expectChangedStyles(&dom, "a");
    _ = try dom.replaceChild(body, fragment, box);
    try expectChangedStyles(&dom, "a");
    const host = try dom.createElement("div");
    try dom.appendChild(try dom.attachShadow(host, .open), b);
    try expectChangedStyles(&dom, "b");
    try dom.appendChild(body, host);
    try expectChangedStyles(&dom, "b");

    // Its content.
    try dom.setTextContent(p, "x");
    try expectChangedStyles(&dom, "");
    {
        // The same text is a change only for an observer.
        var observer = rt.MutationObserver.init(std.testing.allocator, struct {
            fn run(_: ?*anyopaque, _: []const rt.MutationRecord, _: *rt.MutationObserver) void {}
        }.run, null);
        defer observer.deinit();
        try observer.observe(&dom, p, .{ .child_list = true });
        try dom.setTextContent(p, "x");
        try expectChangedStyles(&dom, "p");
        try std.testing.expectEqual(@as(usize, 1), observer.pendingCount());
    }
    try dom.setTextContent(p, "y");
    try expectChangedStyles(&dom, "p");
    try dom.setTextContent(dom.get(p).?.first_child, "z");
    try expectChangedStyles(&dom, "p");
    try dom.appendChild(p, try dom.createTextNode("w"));
    try expectChangedStyles(&dom, "p");
    _ = try dom.removeChild(p, dom.get(p).?.first_child);
    try expectChangedStyles(&dom, "p");
    try dom.setTextContent(p, "");
    try expectChangedStyles(&dom, "p");
    try dom.setTextContent(p, "v");
    try expectChangedStyles(&dom, "p");
    try dom.setInnerHTML(p, "u");
    try expectChangedStyles(&dom, "p");
    for (0..2) |_| {
        try dom.setAttribute(p, "type", "text/css");
        try expectChangedStyles(&dom, "p");
    }
    _ = dom.removeAttribute(p, "type");
    try expectChangedStyles(&dom, "p");
    try dom.setAttribute(p, "nonce", "n");
    try expectChangedStyles(&dom, "");

    // Markup, and moving or removing other nodes.
    try dom.setInnerHTML(body, "<b></b><style id=\"c\"></style><div><style id=\"d\">x</style></div><style id=\"f\">x</style>");
    try expectChangedStyles(&dom, "cdf");
    try dom.insertAdjacentHTML(body, .beforeend, "<p><style id=\"e\">x</style></p>");
    try expectChangedStyles(&dom, "e");
    try dom.appendChild(body, dom.get(body).?.last_child);
    try expectChangedStyles(&dom, "e");
    _ = try dom.removeChild(body, dom.get(body).?.last_child);
    try expectChangedStyles(&dom, "");
}

test "text directly in an element leaves out that of its child elements" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body><p id=\"p\">a<b>b</b>c<!--d--></p></body>", .{});
    defer dom.deinit();
    const text = try dom.getChildText(std.testing.allocator, dom.getElementById("p").?);
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("ac", text);
}

/// The links between all nodes and the generation, to compare a document before and after.
fn treeState(dom: *const rt.Dom) !u64 {
    var hash = std.hash.Wyhash.init(dom.generation);
    for (dom.nodes.items) |*n| {
        const links = [_]rt.NodeId{ n.parent, n.first_child, n.last_child, n.prev_sibling, n.next_sibling, n.shadow_host, n.shadow_root };
        hash.update(std.mem.asBytes(&links));
    }
    return hash.final();
}

test "a host and its ancestors cannot go into its shadow tree" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body><div id=\"w\"><div id=\"d\"><b id=\"b\"></b></div></div></body>", .{});
    defer dom.deinit();
    const w = dom.getElementById("w").?;
    const d = dom.getElementById("d").?;
    const outer = try dom.attachShadow(d, .open);
    const in_outer = try dom.createElement("div");
    try dom.appendChild(outer, in_outer);
    const inner = try dom.attachShadow(in_outer, .closed);
    const in_inner = try dom.createElement("p");
    try dom.appendChild(inner, in_inner);

    // Into the shadow root itself, through a second one, and below an element of it.
    for ([_][2]rt.NodeId{ .{ outer, in_outer }, .{ inner, in_inner }, .{ in_outer, rt.none }, .{ in_inner, rt.none } }) |place| {
        const parent, const child = place;
        for ([_]rt.NodeId{ d, w }) |node| {
            const before = try treeState(&dom);
            try std.testing.expectError(error.HierarchyRequestError, dom.appendChild(parent, node));
            if (child != rt.none) {
                try std.testing.expectError(error.HierarchyRequestError, dom.insertBefore(parent, node, child));
                try std.testing.expectError(error.HierarchyRequestError, dom.replaceChild(parent, node, child));
            }
            if (dom.get(parent).?.kind == .element) {
                try std.testing.expectError(error.HierarchyRequestError, dom.insertAdjacentElement(parent, .afterbegin, node));
            }
            try std.testing.expectEqual(before, try treeState(&dom));
        }
    }

    // In a fragment, which then keeps its nodes.
    _ = try dom.removeChild(w, d);
    const fragment = try dom.createDocumentFragment();
    try dom.appendChild(fragment, try dom.createElement("i"));
    try dom.appendChild(fragment, d);
    const before = try treeState(&dom);
    for ([_][2]rt.NodeId{ .{ outer, in_outer }, .{ inner, in_inner } }) |place| {
        const parent, const child = place;
        try std.testing.expectError(error.HierarchyRequestError, dom.appendChild(parent, fragment));
        try std.testing.expectError(error.HierarchyRequestError, dom.insertBefore(parent, fragment, child));
        try std.testing.expectError(error.HierarchyRequestError, dom.replaceChild(parent, fragment, child));
    }
    try std.testing.expectEqual(before, try treeState(&dom));

    // What is not above the host may go in.
    try dom.appendChild(inner, dom.get(d).?.first_child);
    try dom.appendChild(outer, w);
    try std.testing.expectEqual(fragment, dom.getRootNode(w, .{ .composed = true }));
}

fn countEvent(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
    const count: *usize = @ptrCast(@alignCast(ctx.?));
    count.* += 1;
}

test "shadow trees count toward the nesting limit, and every walk reaches the deepest node" {
    const allocator = std.testing.allocator;
    var dom = try rt.Dom.loadHtml(allocator, "<body></body>", .{});
    defer dom.deinit();
    const max = dom.limits.max_depth;

    // The body is 2 below the document. Each step adds a host and its shadow root.
    var parent = dom.body_id;
    var depth: usize = 2;
    while (depth + 2 <= max) : (depth += 2) {
        const host = try dom.createElement("div");
        try dom.appendChild(parent, host);
        parent = try dom.attachShadow(host, .open);
        dom.getMut(parent).?.shadow_clonable = true;
    }
    try std.testing.expectEqual(max, depth);
    const style = try dom.createElement("style");
    const before = try treeState(&dom);
    try std.testing.expectError(error.NestingLimitExceeded, dom.appendChild(parent, style));
    try std.testing.expectEqual(before, try treeState(&dom));

    // A style takes the place of the deepest shadow root, and a host there cannot have one.
    const last_host = dom.get(parent).?.shadow_host;
    const above = dom.get(last_host).?.parent;
    _ = try dom.removeChild(above, last_host);
    const host = try dom.createElement("div");
    try dom.appendChild(above, host);
    const bottom = try dom.createElement("div");
    try dom.appendChild(host, bottom);
    try std.testing.expectError(error.NestingLimitExceeded, dom.attachShadow(bottom, .open));
    _ = try dom.removeChild(host, bottom);
    try dom.appendChild(host, style);
    try dom.setAttribute(style, "id", "s");
    try std.testing.expect(dom.isConnected(style));

    // The whole chain moves: its styles are noted, an event gets to the document, it can be copied.
    try expectChangedStyles(&dom, "s");
    const first_host = dom.get(dom.body_id).?.first_child;
    try dom.appendChild(dom.body_id, first_host);
    try expectChangedStyles(&dom, "s");
    var events = rt.EventDispatcher.init(allocator, 8);
    defer events.deinit();
    var count: usize = 0;
    _ = try events.addEventListener(dom.root, "ping", countEvent, &count, .{});
    var event = rt.Event{ .type_name = "ping", .bubbles = true, .composed = true };
    _ = try events.dispatch(&dom, style, &event);
    try std.testing.expectEqual(@as(usize, 1), count);
    _ = try dom.cloneNode(first_host, true);
}

test "shadow trees nested from the inside out are refused at the limit" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body></body>", .{});
    defer dom.deinit();
    var inner = try dom.createElement("div");
    for (0..20_000) |_| {
        const host = try dom.createElement("div");
        const root = try dom.attachShadow(host, .open);
        const before = try treeState(&dom);
        dom.appendChild(root, inner) catch |err| {
            try std.testing.expectEqual(error.NestingLimitExceeded, err);
            try std.testing.expectEqual(before, try treeState(&dom));
            break;
        };
        inner = host;
    } else return error.TestUnexpectedResult;
}

test "markup that is too deep for its place changes nothing" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body><p id=\"p\">old</p></body>", .{ .max_depth = 20 });
    defer dom.deinit();
    const p = dom.getElementById("p").?;
    const nodes = dom.nodes.items.len;
    const before = try treeState(&dom);
    const deep = "<i><i><i><i><i><i><i><i><i><i><i><i><i><i><i><i><i>x";
    try std.testing.expectError(error.NestingLimitExceeded, dom.setInnerHTML(p, deep));
    try std.testing.expectError(error.NestingLimitExceeded, dom.insertAdjacentHTML(p, .beforeend, "<b></b>" ++ deep));
    try std.testing.expectEqual(nodes, dom.nodes.items.len);
    try std.testing.expectEqual(before, try treeState(&dom));
    try dom.setInnerHTML(p, "<b>a</b>c");
    const html = try dom.getInnerHTML(std.testing.allocator, p);
    defer std.testing.allocator.free(html);
    try std.testing.expectEqualStrings("<b>a</b>c", html);
}

test "an event path that is too long is an error and not a shorter path" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body></body>", .{});
    defer dom.deinit();
    var events = rt.EventDispatcher.init(std.testing.allocator, 8);
    defer events.deinit();
    var count: usize = 0;
    _ = try events.addEventListener(dom.root, "ping", countEvent, &count, .{});

    // Every host has a deep slot, through which an event of its child passes.
    var parent = dom.body_id;
    for (1..7) |hosts| {
        const host = try dom.createElement("div");
        try dom.appendChild(parent, host);
        var at = try dom.attachShadow(host, .open);
        for (0..199) |_| {
            const next = try dom.createElement("b");
            try dom.appendChild(at, next);
            at = next;
        }
        try dom.appendChild(at, try dom.createElement("slot"));
        parent = try dom.createElement("div");
        try dom.appendChild(host, parent);
        var event = rt.Event{ .type_name = "ping", .bubbles = true };
        // For each host: its child, the slot, 199 elements, the shadow root. The next host is one more.
        const path = 4 + hosts * 203 - 1;
        count = 0;
        if (path > rt.max_event_path) {
            try std.testing.expectError(error.EventPathLimitExceeded, events.dispatch(&dom, parent, &event));
        } else {
            _ = try events.dispatch(&dom, parent, &event);
        }
        try std.testing.expectEqual(@as(usize, @intFromBool(path <= rt.max_event_path)), count);
    }
}

test "nested slots are flattened to the last one" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body><div id=\"h\"></div></body>", .{});
    defer dom.deinit();
    const first = try dom.createElement("slot");
    try dom.appendChild(try dom.attachShadow(dom.getElementById("h").?, .open), first);
    var slot = first;
    for (0..100) |_| {
        const next = try dom.createElement("slot");
        try dom.appendChild(slot, next);
        slot = next;
    }
    const text = try dom.createTextNode("x");
    try dom.appendChild(slot, text);
    const nodes = try dom.assignedNodes(std.testing.allocator, first, .{ .flatten = true });
    defer std.testing.allocator.free(nodes);
    try std.testing.expectEqualSlices(rt.NodeId, &.{text}, nodes);
}

test "an equal text keeps the text node while nobody observes" {
    // Each of these is what Chrome 158 does, for a style too.
    for ([_][]const u8{ "div", "style" }) |tag| for ([_]bool{ false, true }) |observed| {
        errdefer std.debug.print("{s}, observed: {}\n", .{ tag, observed });
        var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body></body>", .{});
        defer dom.deinit();
        const d = try dom.createElement(tag);
        try dom.appendChild(dom.body_id, d);
        try dom.setTextContent(d, "same");
        var observer = rt.MutationObserver.init(std.testing.allocator, struct {
            fn run(_: ?*anyopaque, _: []const rt.MutationRecord, _: *rt.MutationObserver) void {}
        }.run, null);
        defer observer.deinit();
        // An observer of another element is enough.
        if (observed) try observer.observe(&dom, dom.head_id, .{ .child_list = true });

        const t = dom.get(d).?.first_child;
        try dom.setTextContent(d, "same");
        try std.testing.expectEqual(!observed, t == dom.get(d).?.first_child);
        try dom.setTextContent(t, "x");
        const text = try dom.getTextContent(std.testing.allocator, d);
        defer std.testing.allocator.free(text);
        try std.testing.expectEqualStrings(if (observed) "same" else "x", text);

        try dom.setTextContent(d, "");
        try dom.setTextContent(d, "");
        try std.testing.expectEqual(rt.none, dom.get(d).?.first_child);
        // Not the only text node, or an empty one.
        try dom.appendChild(d, try dom.createTextNode(""));
        try dom.setTextContent(d, "");
        try std.testing.expectEqual(rt.none, dom.get(d).?.first_child);
        const a = try dom.createTextNode("a");
        try dom.appendChild(d, a);
        try dom.appendChild(d, try dom.createTextNode("b"));
        try dom.setTextContent(d, "a");
        try std.testing.expect(dom.get(d).?.first_child != a);
        try std.testing.expectEqual(dom.get(d).?.first_child, dom.get(d).?.last_child);
    };
}

test "an element that is not visible does not get the focus, also when a listener hides it" {
    const allocator = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(allocator, "<body><input id=\"a\"><input id=\"b\"></body>", .{});
    defer doc.deinit();
    var dispatcher = rt.EventDispatcher.init(allocator, 16);
    defer dispatcher.deinit();
    const Page = struct {
        visible: bool = true,
        asked: usize = 0,
        got: usize = 0,

        fn ask(ctx: *const anyopaque, _: rt.NodeId) anyerror!bool {
            const self: *@This() = @ptrCast(@alignCast(@constCast(ctx)));
            self.asked += 1;
            return self.visible;
        }
        fn hide(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            @as(*@This(), @ptrCast(@alignCast(ctx.?))).visible = false;
        }
        fn count(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            @as(*@This(), @ptrCast(@alignCast(ctx.?))).got += 1;
        }
    };
    var page = Page{};
    const visibility = rt.Dom.Visibility{ .ctx = &page, .ask = Page.ask };
    const a = doc.getElementById("a").?;
    const b = doc.getElementById("b").?;
    for ([_][]const u8{ "focus", "focusin" }) |name| _ = try dispatcher.addEventListener(b, name, Page.count, &page, .{});

    try std.testing.expect(try doc.focusVisibleWithEvents(a, &dispatcher, visibility));
    try std.testing.expectEqual(@as(usize, 1), page.asked);
    page.visible = false;
    try std.testing.expect(!try doc.focusVisibleWithEvents(b, &dispatcher, visibility));
    try std.testing.expectEqual(@as(?rt.NodeId, a), doc.activeElement());

    page.visible = true;
    _ = try dispatcher.addEventListener(a, "focusout", Page.hide, &page, .{});
    _ = try doc.focusVisibleWithEvents(b, &dispatcher, visibility);
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.activeElement());
    try std.testing.expectEqual(@as(usize, 0), page.got);
}
