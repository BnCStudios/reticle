const std = @import("std");
const rt = @import("dom_runtime");

const testing = std.testing;

fn load(html: []const u8) !rt.Dom {
    return rt.Dom.loadHtml(testing.allocator, html, .{ .max_nodes = 400, .max_depth = 40 });
}

fn expectDocument(doc: *const rt.Dom, wanted: rt.NodeId, nodes: []const rt.NodeId) !void {
    for (nodes) |id| try testing.expectEqual(wanted, doc.documentOf(id));
}

test "a node that is put into another document belongs to it with all that is in it" {
    var doc = try load("<body><div id=a><p>text</p></div></body>");
    defer doc.deinit();
    const other = try doc.createDocument(.{ .type = .xml });
    const top = try doc.createElement("top");
    const a = doc.getElementById("a").?;
    const p = doc.get(a).?.first_child;
    const text = doc.get(p).?.first_child;
    const shadow = try doc.attachShadow(p, .open);
    const inner = try doc.createElement("i");
    try doc.appendChild(shadow, inner);
    try doc.appendChild(other, top);
    try expectDocument(&doc, doc.root, &.{ a, p, text, shadow, inner, doc.root });
    try testing.expect(doc.isConnected(inner) and doc.isInDocument(inner) and !doc.isInert(inner));

    try doc.appendChild(top, a);
    try expectDocument(&doc, other, &.{ a, p, text, shadow, inner, other });
    try testing.expect(!doc.isConnected(inner) and doc.isInDocument(inner) and doc.isInert(inner));
    try testing.expect(!rt.names.foldsCase(doc.get(p).?));
    _ = try doc.removeChild(top, a);
    try expectDocument(&doc, other, &.{ a, inner });
    try testing.expect(!doc.isInDocument(inner));

    try doc.insertBefore(doc.body_id, a, doc.get(doc.body_id).?.first_child);
    try expectDocument(&doc, doc.root, &.{ a, p, text, shadow, inner });
    try testing.expect(rt.names.foldsCase(doc.get(p).?));
}

test "inner and adjacent markup follow the owner's document mode" {
    for ([_][2][]const u8{
        .{ "<!doctype html><div>", "<p>x</p><table></table>" },
        .{ "<div>", "<p>x<table></table></p>" },
    }) |case| {
        var doc = try load(case[0]);
        defer doc.deinit();
        const div = doc.get(doc.body_id).?.first_child;
        try doc.setInnerHTML(div, "<p>x<table>");
        try doc.insertAdjacentHTML(div, .beforeend, "<p>x<table>");
        const out = try doc.getInnerHTML(testing.allocator, div);
        defer testing.allocator.free(out);
        try testing.expectEqual(case[1].len * 2, out.len);
        try testing.expectEqualStrings(case[1], out[0..case[1].len]);
        try testing.expectEqualStrings(case[1], out[case[1].len..]);
    }
}

test "every way of inserting adopts" {
    var doc = try load("<body><p id=p></p></body>");
    defer doc.deinit();
    const other = try doc.createDocument(.{});
    const top = try doc.createElement("top");
    try doc.appendChild(other, top);
    var made: [4]rt.NodeId = undefined;
    for (&made) |*id| id.* = try doc.createElement("i");
    try doc.appendChild(top, made[0]);
    try doc.insertBefore(top, made[1], made[0]);
    _ = try doc.replaceChild(top, made[2], made[0]);
    for (0..2) |i| {
        const fragment = try doc.createDocumentFragment();
        const a = try doc.createElement("b");
        const b = try doc.createTextNode("b");
        try doc.appendChild(fragment, a);
        try doc.appendChild(fragment, b);
        if (i == 0) try doc.appendChild(top, fragment) else _ = try doc.replaceChild(top, fragment, made[1]);
        try expectDocument(&doc, other, &.{ a, b });
        try expectDocument(&doc, doc.root, &.{fragment});
    }
    try expectDocument(&doc, other, made[0..3]);
    try doc.setTextContent(top, "text");
    try expectDocument(&doc, other, &.{doc.get(top).?.first_child});
    try doc.setInnerHTML(top, "<u>1</u>2");
    try expectDocument(&doc, other, &.{ doc.get(top).?.first_child, doc.get(top).?.last_child });
}

test "what is in a template is no child of it and belongs to a document that is never shown" {
    var doc = try load("<body><template id=t><p id=p>1</p><template><b>2</b></template><script>3</script></template></body>");
    defer doc.deinit();
    const t = doc.getElementById("t").?;
    const n = doc.get(t).?;
    try testing.expectEqual(rt.none, n.first_child);
    try testing.expectEqual(null, doc.getElementById("p"));
    const p = doc.get(n.content).?.first_child;
    const nested = doc.get(p).?.next_sibling;
    const b = doc.get(doc.get(nested).?.content).?.first_child;
    const inert = doc.documentOf(p);
    try testing.expect(inert != doc.root);
    try expectDocument(&doc, inert, &.{ n.content, p, nested, doc.get(nested).?.content, b });
    try expectDocument(&doc, doc.root, &.{t});

    // Only one that the parser did not finish with waits for it.
    const script = doc.get(nested).?.next_sibling;
    try testing.expectEqual(rt.scripts.ScriptState{}, doc.get(script).?.script);

    const made = try doc.createElement("template");
    try doc.setInnerHTML(made, "<i>4</i><template>5</template>");
    try expectDocument(&doc, inert, &.{doc.get(made).?.content});
    const html = try doc.getInnerHTML(testing.allocator, doc.body_id);
    defer testing.allocator.free(html);
    try testing.expectEqualStrings("<template id=\"t\"><p id=\"p\">1</p><template><b>2</b></template><script>3</script></template>", html);
    const inside = try doc.getInnerHTML(testing.allocator, made);
    defer testing.allocator.free(inside);
    try testing.expectEqualStrings("<i>4</i><template>5</template>", inside);

    // Into another document the content goes to that one's.
    const other = try doc.createDocument(.{});
    try doc.appendChild(other, t);
    try testing.expect(doc.documentOf(p) != inert and doc.documentOf(p) != other);
    try expectDocument(&doc, doc.documentOf(p), &.{ doc.get(t).?.content, nested, b });
    try expectDocument(&doc, other, &.{t});

    try testing.expectError(error.HierarchyRequestError, doc.appendChild(doc.get(t).?.content, t));
    try testing.expectError(error.HierarchyRequestError, doc.appendChild(doc.get(nested).?.content, t));
}

test "copies of templates have copies of their contents, and only when they are deep" {
    var doc = try load("<body><template id=t><p>1</p><template><b>2</b></template></template></body>");
    defer doc.deinit();
    const t = doc.getElementById("t").?;
    const deep = try doc.cloneNode(t, true);
    const html = try doc.getInnerHTML(testing.allocator, deep);
    defer testing.allocator.free(html);
    try testing.expectEqualStrings("<p>1</p><template><b>2</b></template>", html);
    const flat = doc.get(try doc.cloneNode(t, false)).?;
    try testing.expectEqual(rt.none, doc.get(flat.content).?.first_child);

    const other = try doc.createDocument(.{});
    const there = doc.get(try doc.cloneInto(t, true, other)).?;
    const inert = doc.documentOf(there.content);
    try testing.expect(inert != other and inert != doc.documentOf(doc.get(t).?.content));
    try expectDocument(&doc, inert, &.{doc.get(there.content).?.last_child});
}

test "a copy of a document has copies of its nodes" {
    var doc = try load("<body></body>");
    defer doc.deinit();
    const page = try doc.cloneNode(doc.root, true);
    try testing.expect(doc.isDocument(page) and page != doc.root);
    try expectDocument(&doc, page, &.{doc.get(page).?.first_child});
    const other = try doc.createDocument(.{ .type = .svg, .url = "https://a.example/", .base = "https://b.example/" });
    const copy = doc.factsOf(try doc.cloneNode(other, false)).?;
    try testing.expectEqualStrings("image/svg+xml", copy.type.mime());
    try testing.expectEqualStrings("https://a.example/", copy.url);
    try testing.expectEqualStrings("https://b.example/", copy.base);
}

test "the document of the page has a type as the others have" {
    for ([_]rt.documents.Type{ .html, .xhtml }) |kind| {
        const is_html = kind == .html;
        var doc = try load("<body></body>");
        defer doc.deinit();
        try testing.expectEqual(.html, doc.typeOf(doc.root));
        doc.page_type = kind;
        try testing.expectEqual(kind, doc.typeOf(doc.root));
        const other = try doc.createDocument(.{ .type = if (is_html) .xml else .html });
        try testing.expect(doc.typeOf(other) != kind);

        const template = try doc.createElement("template");
        try testing.expectEqual(is_html, rt.names.foldsCase(doc.get(template).?));
        try testing.expectEqual(kind, doc.typeOf(doc.documentOf(doc.get(template).?.content)));
        try testing.expectEqual(kind, doc.typeOf(try doc.cloneNode(doc.root, false)));
        try doc.adopt(template, other);
        try testing.expectEqual(!is_html, rt.names.foldsCase(doc.get(template).?));
        try doc.adopt(template, doc.root);
        try testing.expectEqual(is_html, rt.names.foldsCase(doc.get(template).?));
    }
}

test "a prefix does not hide what an element is" {
    var doc = try load("<body></body>");
    defer doc.deinit();
    const id = try doc.createElementNs(rt.names.html, "h:script");
    const n = doc.get(id).?;
    try testing.expect(rt.scripts.isScript(n));
    try testing.expectEqualStrings("script", n.tag);
    try testing.expect(rt.names.isQualifiedName(n, "h:script"));
    for ([_][]const u8{ "script", "h:", "h:Script", "x:script", "hh:script", "h-script" }) |other| try testing.expect(!rt.names.isQualifiedName(n, other));
    const parent = try doc.createElement("div");
    try doc.appendChild(parent, id);
    const text = try doc.getInnerHTML(testing.allocator, parent);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings("<h:script></h:script>", text);
    try testing.expectError(error.InvalidNode, doc.createElementNs(null, "h:"));
}

test "a node keeps its document, and nothing else does" {
    var doc = try load("<body></body>");
    defer doc.deinit();
    const before = doc.nodes.count;
    const other = try doc.createDocument(.{});
    const top = try doc.createElement("top");
    try doc.appendChild(other, top);
    const node = try doc.createElement("p");
    try doc.adopt(node, other);
    for (0..3) |_| {
        doc.keepTree(node);
        try testing.expectEqual(0, doc.freeUnkept());
    }
    doc.keepTree(other);
    try testing.expectEqual(1, doc.freeUnkept());
    try testing.expectEqual(2, doc.freeUnkept());
    try testing.expectEqual(before, doc.nodes.count);

    // The content keeps the template, and that a document of its own.
    const template = try doc.createElement("template");
    try doc.adopt(template, try doc.createDocument(.{}));
    const content = doc.get(template).?.content;
    const inert = doc.documentOf(content);
    const third = doc.documentOf(template);
    try doc.appendChild(inert, try doc.createElement("top"));
    _ = doc.freeUnkept();
    try testing.expectEqual(null, doc.get(template));

    const again = try doc.createElement("template");
    const own = try doc.createDocument(.{});
    try doc.adopt(again, own);
    const there = doc.get(again).?.content;
    const kept_inert = doc.documentOf(there);
    try doc.appendChild(kept_inert, try doc.createElement("top"));
    for (0..3) |_| {
        doc.keepTree(there);
        _ = doc.freeUnkept();
        for ([_]rt.NodeId{ again, own, there, kept_inert }) |id| try testing.expect(doc.get(id) != null);
        try testing.expect(doc.get(kept_inert).?.first_child != rt.none);
    }
    try testing.expectEqual(null, doc.get(inert));
    try testing.expectEqual(null, doc.get(third));
    doc.keepTree(own);
    _ = doc.freeUnkept();
    try testing.expect(doc.get(kept_inert) != null and doc.get(again) == null);
}

test "a long chain of documents does not need a deep stack" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<body></body>", .{ .max_nodes = 200_000 });
    defer doc.deinit();
    const first = try doc.createElement("template");
    var last = first;
    for (0..20_000) |_| {
        const next = try doc.createElement("template");
        const document = try doc.createDocument(.{});
        try doc.appendChild(document, next);
        try doc.adopt(doc.get(last).?.content, document);
        last = next;
    }
    doc.keepTree(first);
    _ = doc.freeUnkept();
    try testing.expect(doc.get(last) != null);
    _ = doc.freeUnkept();
    try testing.expectEqual(null, doc.get(last));
}

test "the depth of templates in each other is bounded" {
    var doc = try load("<body></body>");
    defer doc.deinit();
    var inner = try doc.createElement("template");
    const failed = for (0..60) |_| {
        const outer = try doc.createElement("template");
        doc.appendChild(doc.get(outer).?.content, inner) catch |err| break err;
        inner = outer;
    } else error.NoLimit;
    try testing.expectEqual(error.NestingLimitExceeded, failed);
}

test "names keep their case and prefix where that matters" {
    var doc = try load("<body><svg><a:b id=s /></svg></body>");
    defer doc.deinit();
    try testing.expectEqualStrings("a:b", rt.names.localName(doc.get(doc.getElementById("s").?).?));
    const html = try doc.createElementNs(rt.names.html, "x:Div");
    try testing.expectEqualStrings("Div", rt.names.localName(doc.get(html).?));
    try testing.expectEqualStrings("x", rt.names.prefix(doc.get(html).?).?);
    try testing.expectEqualStrings("x", rt.names.prefix(doc.get(try doc.cloneNode(html, false)).?).?);

    const other = try doc.createDocument(.{ .type = .xhtml });
    try doc.adopt(html, other);
    try doc.setAttribute(html, "ID", "1");
    try testing.expectEqualStrings("ID", doc.get(html).?.attrs.items[0].name);
    try testing.expectEqual(null, doc.getAttribute(html, "id"));
}

test "documents that fail to be made leave nothing behind" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var doc = try rt.Dom.loadHtml(allocator, "<body><template id=t><p>1</p><template>2</template></template></body>", .{});
            defer doc.deinit();
            const other = try doc.createDocument(.{ .type = .xml, .url = "https://a.example/", .base = "https://b.example/" });
            const t = doc.getElementById("t").?;
            errdefer for ([_]rt.NodeId{ doc.root, other }) |id| {
                // It is made again after a copy failed.
                const facts = doc.get(id).?.facts orelse continue;
                if (facts.contents != rt.none and doc.get(facts.contents) == null) @panic("the document of the contents is gone");
            };
            try doc.appendChild(other, try doc.cloneInto(t, true, other));
            _ = try doc.cloneNode(other, true);
            try doc.adopt(t, other);
        }
    }.run, .{});
}

test "inserting a shadow root moves its children" {
    var doc = try load("<div id=a></div><p id=p></p>");
    defer doc.deinit();
    const host = doc.getElementById("a").?;
    const p = doc.getElementById("p").?;
    const shadow = try doc.attachShadow(host, .open);
    const ways = [_]*const fn (*rt.Dom, rt.NodeId, rt.NodeId, rt.NodeId) anyerror!void{
        struct {
            fn append(d: *rt.Dom, parent: rt.NodeId, new: rt.NodeId, _: rt.NodeId) !void {
                try d.appendChild(parent, new);
            }
        }.append,
        struct {
            fn before(d: *rt.Dom, parent: rt.NodeId, new: rt.NodeId, old: rt.NodeId) !void {
                try d.insertBefore(parent, new, old);
            }
        }.before,
        struct {
            fn replace(d: *rt.Dom, parent: rt.NodeId, new: rt.NodeId, old: rt.NodeId) !void {
                _ = try d.replaceChild(parent, new, old);
            }
        }.replace,
    };
    for (ways) |way| {
        const child = try doc.createElement("b");
        const old = try doc.createElement("u");
        try doc.appendChild(p, old);
        try doc.appendChild(shadow, child);
        try testing.expectEqual(null, doc.obstacle(p, shadow, rt.none, rt.none));
        try way(&doc, p, shadow, old);
        try testing.expectEqual(p, doc.get(child).?.parent);
        try testing.expectEqual(rt.none, doc.get(shadow).?.first_child);
        try testing.expectEqual(host, doc.get(shadow).?.shadow_host);
    }
    try testing.expectError(error.HierarchyRequestError, doc.appendChild(shadow, host));
}

test "CDATA sections and processing instructions keep their kind" {
    var doc = try load("<p id=p></p>");
    defer doc.deinit();
    const p = doc.getElementById("p").?;
    const section = try doc.createCdataSection("a<b");
    const instruction = try doc.createProcessingInstruction("t", "u<v");
    try doc.appendChild(p, section);
    try doc.appendChild(p, instruction);
    try testing.expectEqual(4, doc.get(section).?.nodeType());
    try testing.expectEqual(7, doc.get(instruction).?.nodeType());
    const html = try doc.getInnerHTML(testing.allocator, p);
    defer testing.allocator.free(html);
    try testing.expectEqualStrings("a&lt;b<?t u<v?>", html);
    // The text of an element leaves instructions out, as it does comments.
    const text = try doc.getTextContent(testing.allocator, p);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings("a<b", text);

    const copy = doc.get(try doc.cloneNode(p, true)).?;
    try testing.expect(doc.get(copy.first_child).?.is_cdata);
    try testing.expectEqualStrings("t", doc.get(copy.last_child).?.tag);
    try testing.expectEqualStrings("u<v", doc.get(copy.last_child).?.text);

    const range = try doc.createRange();
    defer range.release();
    for ([_]rt.NodeId{ section, instruction }, [_]u8{ 4, 7 }) |id, node_type| {
        try range.setStart(id, 1);
        try range.setEnd(id, 3);
        const part = doc.get(doc.get(try range.cloneContents(&doc)).?.first_child).?;
        try testing.expectEqual(node_type, part.nodeType());
        try testing.expectEqualStrings(doc.get(id).?.text[1..], part.text);
    }
    var iterator = doc.createNodeIterator(p, rt.WhatToShow.SHOW_CDATA_SECTION, null, null);
    try testing.expectEqual(section, try iterator.nextNode());
    try testing.expectEqual(null, try iterator.nextNode());

    // A document takes an instruction, but no text of any kind.
    try testing.expectEqual(null, doc.obstacle(doc.root, instruction, rt.none, rt.none));
    try testing.expect(doc.obstacle(doc.root, section, rt.none, rt.none) != null);
    try testing.expectError(error.InvalidNode, doc.createProcessingInstruction("", ""));
}
