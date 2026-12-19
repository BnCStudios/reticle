//! WPT-style DOM Runtime conformance suite (selectors, events, mutations, forms, session).

const std = @import("std");
const rt = @import("dom_runtime_v2");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const expect = runner.expect;
const expectEq = runner.expectEq;
const expectStr = runner.expectStr;

fn testSelectorMatchingAndMutations(allocator: std.mem.Allocator) !void {
    const html =
        \\<!doctype html>
        \\<html><body>
        \\  <main id="root">
        \\    <ul class="items">
        \\      <li class="row active" data-k="1">Alpha</li>
        \\      <li class="row" data-k="2">Beta</li>
        \\    </ul>
        \\  </main>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(allocator, html, .{});
    defer doc.deinit();

    const gen0 = doc.generation;
    const rows = try doc.querySelectorAll(allocator, "#root > ul.items li.row");
    defer allocator.free(rows);
    try expectEq(usize, 2, rows.len);

    const active = (try doc.querySelector(allocator, "li.row.active[data-k=\"1\"]")) orelse return error.MissingActive;
    try expectEq(rt.NodeId, rows[0], active);

    const cl = doc.classList(rows[1]);
    try expect(try cl.add("selected"));
    try expect(cl.contains("selected"));
    try expect(doc.generation > gen0);

    const ul = (try doc.querySelector(allocator, "ul.items")).?;
    const li3 = try doc.createElement("li");
    try doc.setAttribute(li3, "class", "row");
    try doc.setTextContent(li3, "Gamma");
    try doc.appendChild(ul, li3);

    const all_rows = try doc.getElementsByClassName(allocator, "row");
    defer allocator.free(all_rows);
    try expectEq(usize, 3, all_rows.len);
}

fn testEventCaptureTargetBubbleAndStopPropagation(allocator: std.mem.Allocator) !void {
    const html = "<html><body><section id=\"sec\"><div id=\"wrap\"><button id=\"btn\">Click</button></div></section></body></html>";
    var doc = try rt.Dom.loadHtml(allocator, html, .{});
    defer doc.deinit();

    var disp = rt.EventDispatcher.init(allocator, 64);
    defer disp.deinit();

    const sec = doc.getElementById("sec").?;
    const wrap = doc.getElementById("wrap").?;
    const btn = doc.getElementById("btn").?;

    const Trace = struct {
        buf: [16]u8 = @splat(0),
        len: usize = 0,
        fn push(self: *@This(), c: u8) void {
            self.buf[self.len] = c;
            self.len += 1;
        }
    };
    var trace = Trace{};

    _ = try disp.addEventListener(sec, "click", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('1');
        }
    }.cb, &trace, .{ .capture = true });

    _ = try disp.addEventListener(wrap, "click", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('2');
        }
    }.cb, &trace, .{ .capture = true });

    _ = try disp.addEventListener(btn, "click", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('T');
            ev.preventDefault();
        }
    }.cb, &trace, .{});

    _ = try disp.addEventListener(wrap, "click", struct {
        fn cb(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('B');
            ev.stopPropagation();
        }
    }.cb, &trace, .{});

    // Must not fire because wrap stops propagation during bubble.
    _ = try disp.addEventListener(sec, "click", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('X');
        }
    }.cb, &trace, .{});

    var ev = rt.Event{ .type_name = "click", .bubbles = true, .cancelable = true };
    const not_prevented = try disp.dispatch(&doc, btn, &ev);
    try expect(!not_prevented);
    try expectStr("12TB", trace.buf[0..trace.len]);
}

fn testFormsStateAndSubmission(allocator: std.mem.Allocator) !void {
    const html =
        \\<html><body>
        \\  <form id="f" action="/settings" method="post">
        \\    <input id="user" name="username" type="text" value="alice">
        \\    <input id="opt" name="notify" type="checkbox" value="yes">
        \\    <select id="theme" name="theme">
        \\      <option value="light">Light</option>
        \\      <option value="dark">Dark</option>
        \\    </select>
        \\    <button id="save" name="action" value="save" type="submit">Save</button>
        \\  </form>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(allocator, html, .{});
    defer doc.deinit();

    const f_id = doc.getElementById("f").?;
    const user_id = doc.getElementById("user").?;
    const opt_id = doc.getElementById("opt").?;
    const theme_id = doc.getElementById("theme").?;
    const save_id = doc.getElementById("save").?;

    try rt.forms.setValue(&doc, user_id, "bob");
    try expect(rt.forms.toggleControl(&doc, opt_id));
    try expect(rt.forms.isChecked(&doc, opt_id));
    try expect(rt.forms.setSelectedIndex(&doc, theme_id, 1));
    try expectEq(?usize, 1, rt.forms.getSelectedIndex(&doc, theme_id));

    var req = try rt.forms.buildSubmission(allocator, &doc, f_id, save_id, "https://example.test/app/", null);
    defer req.deinit(allocator);

    try expectStr("https://example.test/settings", req.url);
    try expect(std.mem.indexOf(u8, req.body, "username=bob") != null);
    try expect(std.mem.indexOf(u8, req.body, "notify=yes") != null);
    try expect(std.mem.indexOf(u8, req.body, "theme=dark") != null);
}

fn testMutationObserverApi(allocator: std.mem.Allocator) !void {
    const html = "<html><body><div id=\"root\"><p id=\"p\">hi</p></div></body></html>";
    var doc = try rt.Dom.loadHtml(allocator, html, .{});
    defer doc.deinit();

    const root_el = doc.getElementById("root").?;
    const p_el = doc.getElementById("p").?;

    const Stats = struct {
        deliveries: usize = 0,
        child_list: usize = 0,
        attrs: usize = 0,
    };
    var stats = Stats{};

    var obs = rt.MutationObserver.init(allocator, struct {
        fn cb(ctx: ?*anyopaque, records: []const rt.MutationRecord, _: *rt.MutationObserver) void {
            const st: *Stats = @ptrCast(@alignCast(ctx.?));
            st.deliveries += 1;
            for (records) |rec| {
                switch (rec.kind) {
                    .childList => st.child_list += 1,
                    .attributes => st.attrs += 1,
                    .characterData => {},
                }
            }
        }
    }.cb, &stats);
    defer obs.deinit();

    try obs.observe(&doc, root_el, .{ .child_list = true, .attributes = true, .subtree = true });

    const span = try doc.createElement("span");
    try doc.appendChild(root_el, span);
    try doc.setAttribute(p_el, "data-state", "ready");

    try expect(doc.hasPendingMutationRecords());
    const delivered = doc.deliverMutationRecords();
    try expectEq(usize, 1, delivered);
    try expectEq(usize, 1, stats.deliveries);
    try expectEq(usize, 1, stats.child_list);
    try expectEq(usize, 1, stats.attrs);
}

fn testFocusTabindexApi(allocator: std.mem.Allocator) !void {
    const html =
        \\<html><body>
        \\  <div id="plain">Plain</div>
        \\  <div id="neg" tabindex="-1">Prog</div>
        \\  <div id="zero" tabindex="0">Zero</div>
        \\  <button id="b2" tabindex="2">Second</button>
        \\  <input id="i1" tabindex="1" type="text"/>
        \\  <a id="link" href="/go">Link</a>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(allocator, html, .{});
    defer doc.deinit();

    const plain = doc.getElementById("plain").?;
    const neg = doc.getElementById("neg").?;
    const zero = doc.getElementById("zero").?;
    const b2 = doc.getElementById("b2").?;
    const inp1 = doc.getElementById("i1").?;
    const link = doc.getElementById("link").?;

    try expect(!doc.isFocusable(plain));
    try expect(doc.isFocusable(neg));
    try expect(!doc.isTabbable(neg));
    try expect(doc.isTabbable(zero));

    const order = try doc.focusableOrder(allocator);
    defer allocator.free(order);
    try expectEq(usize, 4, order.len);
    try expectEq(rt.NodeId, inp1, order[0]);
    try expectEq(rt.NodeId, b2, order[1]);
    try expectEq(rt.NodeId, zero, order[2]);
    try expectEq(rt.NodeId, link, order[3]);

    try expect(!doc.focus(plain));
    try expect(doc.focus(neg));
    try expectEq(?rt.NodeId, neg, doc.activeElement());
    try expectEq(?rt.NodeId, neg, try doc.querySelector(allocator, ":focus"));
}

fn testMutationObserverFilterOldValueAndTake(allocator: std.mem.Allocator) !void {
    const html = "<html><body><div id=\"w\" data-a=\"100\"><p id=\"t\">old</p></div></body></html>";
    var doc = try rt.Dom.loadHtml(allocator, html, .{});
    defer doc.deinit();

    const w = doc.getElementById("w").?;
    const t = doc.getElementById("t").?;
    const tnode = doc.get(t).?.first_child;

    var cb_calls: usize = 0;
    var obs = rt.MutationObserver.init(allocator, struct {
        fn cb(ctx: ?*anyopaque, _: []const rt.MutationRecord, _: *rt.MutationObserver) void {
            const c: *usize = @ptrCast(@alignCast(ctx.?));
            c.* += 1;
        }
    }.cb, &cb_calls);
    defer obs.deinit();

    const flt = [_][]const u8{"data-a"};
    try obs.observe(&doc, w, .{
        .subtree = true,
        .attribute_old_value = true,
        .attribute_filter = &flt,
        .character_data_old_value = true,
    });

    // Ignored attribute due to filter, followed by tracked attribute + characterData.
    try doc.setAttribute(w, "data-ignored", "x");
    try doc.setAttribute(w, "data-a", "200");
    try doc.setTextContent(tnode, "new");

    const taken = try obs.takeRecords(allocator);
    defer {
        for (taken) |*r| r.deinit(allocator);
        allocator.free(taken);
    }
    try expectEq(usize, 2, taken.len);
    try expectEq(rt.MutationType, .attributes, taken[0].kind);
    try expectStr("100", taken[0].old_value orelse return error.MissingOldAttr);
    try expectEq(rt.MutationType, .characterData, taken[1].kind);
    try expectStr("old", taken[1].old_value orelse return error.MissingOldChar);

    // takeRecords() drained the queue, so deliverMutationRecords() fires 0 callbacks.
    try expectEq(usize, 0, doc.deliverMutationRecords());
    try expectEq(usize, 0, cb_calls);

    // disconnect() clears pending records and stops observing.
    try doc.setAttribute(w, "data-a", "300");
    try expectEq(usize, 1, obs.pendingCount());
    obs.disconnect();
    try expectEq(usize, 0, obs.pendingCount());
    try doc.setAttribute(w, "data-a", "400");
    try expectEq(usize, 0, obs.pendingCount());
}

fn testMutationObserverSessionMicrotasks(allocator: std.mem.Allocator) !void {
    var mock = rt.MockFetcher.init(allocator);
    defer mock.deinit();
    try mock.addRoute(.{
        .url = "https://mo.test/",
        .body = "<html><body><div id=\"box\"></div></body></html>",
    });

    var sess = try rt.PageSession.init(allocator, mock.fetcher(), .{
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

    var o1 = rt.MutationObserver.init(allocator, cb, &count);
    defer o1.deinit();
    var o2 = rt.MutationObserver.init(allocator, cb, &count);
    defer o2.deinit();
    var o3 = rt.MutationObserver.init(allocator, cb, &count);
    defer o3.deinit();

    try o1.observe(&sess.doc, box, .{ .child_list = true });
    try o2.observe(&sess.doc, box, .{ .child_list = true });
    if (o3.observe(&sess.doc, box, .{ .child_list = true })) |_| {
        return error.ExpectedObserverLimit;
    } else |err| {
        try expectEq(anyerror, error.ObserverLimitExceeded, err);
    }

    try sess.doc.setInnerHTML(box, "<b>hi</b><i>there</i>");
    _ = sess.drainMicrotasks();
    try expectEq(usize, 2, count);
}

fn testFocusEventsAndDisabledBlur(allocator: std.mem.Allocator) !void {
    const html =
        \\<html><body>
        \\  <div id="neg" tabindex="-1">Prog</div>
        \\  <input id="i1" tabindex="1" type="text"/>
        \\  <button id="b2" tabindex="2">Second</button>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(allocator, html, .{});
    defer doc.deinit();

    const neg = doc.getElementById("neg").?;
    const inp1 = doc.getElementById("i1").?;
    const b2 = doc.getElementById("b2").?;

    var disp = rt.EventDispatcher.init(allocator, 64);
    defer disp.deinit();

    const Trace = struct {
        buf: [16]u8 = @splat(0),
        len: usize = 0,
        rel: rt.NodeId = rt.none,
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
            t.push('X');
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
            t.rel = ev.related_target;
        }
    }.cb, &trace, .{});
    _ = try disp.addEventListener(doc.body_id, "focusin", struct {
        fn cb(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            const t: *Trace = @ptrCast(@alignCast(ctx.?));
            t.push('I');
        }
    }.cb, &trace, .{});

    try expect(doc.focus(neg));
    try expect(try doc.focusWithEvents(inp1, &disp));
    try expectStr("bOfI", trace.buf[0..trace.len]);
    try expectEq(rt.NodeId, neg, trace.rel);

    try expectEq(?rt.NodeId, b2, try doc.focusNext(&disp));
    try doc.setAttribute(b2, "disabled", "");
    try expectEq(?rt.NodeId, null, doc.activeElement());
}

fn testFormsRadioDisabledAndGetSubmission(allocator: std.mem.Allocator) !void {
    const html =
        \\<html><body>
        \\  <form id="f" action="/search" method="get">
        \\    <input id="q" name="q" type="text" value="zig"/>
        \\    <input id="r1" name="mode" type="radio" value="fast" checked/>
        \\    <input id="r2" name="mode" type="radio" value="strict"/>
        \\    <input id="dis" name="secret" type="text" value="hidden" disabled/>
        \\    <button id="go" type="submit">Go</button>
        \\  </form>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(allocator, html, .{});
    defer doc.deinit();

    const f_id = doc.getElementById("f").?;
    const r1 = doc.getElementById("r1").?;
    const r2 = doc.getElementById("r2").?;
    const dis = doc.getElementById("dis").?;
    const go = doc.getElementById("go").?;

    try expect(rt.forms.isChecked(&doc, r1));
    try expect(!rt.forms.isChecked(&doc, r2));
    try expect(rt.forms.isDisabled(&doc, dis));

    // Selecting r2 unchecks sibling radio r1 in the same group.
    try expect(rt.forms.toggleControl(&doc, r2));
    try expect(!rt.forms.isChecked(&doc, r1));
    try expect(rt.forms.isChecked(&doc, r2));

    var req = try rt.forms.buildSubmission(allocator, &doc, f_id, go, "https://example.test/", null);
    defer req.deinit(allocator);

    try expect(std.mem.indexOf(u8, req.url, "q=zig") != null);
    try expect(std.mem.indexOf(u8, req.url, "mode=strict") != null);
    try expect(std.mem.indexOf(u8, req.url, "secret=") == null);
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .dom_runtime,
        .id = "dom/selectors-and-mutations",
        .name = "querySelector/All, classList, createElement, appendChild, generation tracking",
        .run_fn = testSelectorMatchingAndMutations,
    },
    .{
        .subsystem = .dom_runtime,
        .id = "dom/events-capture-bubble-stop",
        .name = "W3C Event capture, target, bubble, preventDefault, and stopPropagation",
        .run_fn = testEventCaptureTargetBubbleAndStopPropagation,
    },
    .{
        .subsystem = .dom_runtime,
        .id = "dom/forms-state-and-submission",
        .name = "Form controls state mutation (input/checkbox/select) and POST submission",
        .run_fn = testFormsStateAndSubmission,
    },
    .{
        .subsystem = .dom_runtime,
        .id = "dom/mutation-observer",
        .name = "W3C MutationObserver subtree/attribute delivery",
        .run_fn = testMutationObserverApi,
    },
    .{
        .subsystem = .dom_runtime,
        .id = "dom/focus-tabindex",
        .name = "Document activeElement focus and tabindex traversal",
        .run_fn = testFocusTabindexApi,
    },
    .{
        .subsystem = .dom_runtime,
        .id = "dom/mutation-observer-filter-oldvalue-take",
        .name = "MutationObserver attributeFilter, oldValue, takeRecords(), and disconnect()",
        .run_fn = testMutationObserverFilterOldValueAndTake,
    },
    .{
        .subsystem = .dom_runtime,
        .id = "dom/mutation-observer-session-microtasks",
        .name = "PageSession drainMicrotasks() delivery and max_mutation_observers bound",
        .run_fn = testMutationObserverSessionMicrotasks,
    },
    .{
        .subsystem = .dom_runtime,
        .id = "dom/focus-events-and-disabled-blur",
        .name = "FocusEvent blur/focusout/focus/focusin ordering, relatedTarget, and disabled clear",
        .run_fn = testFocusEventsAndDisabledBlur,
    },
    .{
        .subsystem = .dom_runtime,
        .id = "dom/forms-radio-disabled-and-get",
        .name = "Radio group exclusivity, disabled exclusion, and GET query-string submission",
        .run_fn = testFormsRadioDisabledAndGetSubmission,
    },
};
