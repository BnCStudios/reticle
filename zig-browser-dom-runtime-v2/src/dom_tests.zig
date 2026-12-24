const std = @import("std");
const rt = @import("dom_runtime_v2");
const shadow_tests = @import("shadow_tests.zig");

const treeState = shadow_tests.treeState;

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

test "text directly in an element leaves out that of its child elements" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body><p id=\"p\">a<b>b</b>c<!--d--></p></body>", .{});
    defer dom.deinit();
    const text = try dom.getChildText(std.testing.allocator, dom.getElementById("p").?);
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("ac", text);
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
