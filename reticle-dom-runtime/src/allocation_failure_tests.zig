const std = @import("std");
const rt = @import("dom_runtime");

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

test "FailingAllocator OOM sweep across ShadowRoot, slots, composed events, Dataset, Range, TreeWalker, MutationObserver" {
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
            const by_hand = try doc.attachShadowWith(p, .{ .slot_assignment = .manual });
            const given = try doc.createElement("slot");
            try doc.appendChild(by_hand, given);
            try rt.shadow.assign(&doc, slot_el, &.{doc.get(p).?.first_child});
            try rt.shadow.assign(&doc, given, &.{doc.get(p).?.first_child});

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
            const r = try doc.createRange();
            defer r.release();
            try r.selectNodeContents(p);
            const rs = try r.toString(allocator);
            defer allocator.free(rs);
            _ = try r.cloneContents(&doc);
            try rt.selection.selectAllChildren(&doc, p);
            try r.surroundContents(&doc, try doc.createElement("i"));

            var tw = doc.createTreeWalker(host, rt.WhatToShow.SHOW_ELEMENT, null, null);
            _ = try tw.nextNode();
            var ni = doc.createNodeIterator(host, rt.WhatToShow.SHOW_TEXT, null, null);
            _ = try ni.nextNode();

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
