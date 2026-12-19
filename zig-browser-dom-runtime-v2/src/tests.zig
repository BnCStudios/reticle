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
