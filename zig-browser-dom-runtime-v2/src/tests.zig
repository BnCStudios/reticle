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
