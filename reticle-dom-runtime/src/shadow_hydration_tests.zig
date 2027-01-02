const std = @import("std");
const rt = @import("dom_runtime");

test "Declarative Shadow DOM hydration, getRootNode, scoped queries, innerHTML, and cloneNode" {
    const html =
        \\<!doctype html><html><body>
        \\  <div id="open-host">
        \\    <template shadowrootmode="open" shadowrootdelegatesfocus shadowrootclonable shadowrootserializable>
        \\      <section id="shadow-sec"><span class="badge">Open</span><slot name="lead"></slot></section>
        \\      <div id="nested-host">
        \\        <template shadowrootmode="closed">
        \\          <em id="deep-leaf">Deep</em>
        \\        </template>
        \\      </div>
        \\    </template>
        \\    <p id="light-p" slot="lead">Slotted lead</p>
        \\  </div>
        \\  <article id="closed-host">
        \\    <template shadowrootmode="closed"><b id="secret">Hidden</b></template>
        \\  </article>
        \\</body></html>
    ;

    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const open_host = doc.getElementById("open-host").?;
    const closed_host = doc.getElementById("closed-host").?;
    const light_p = doc.getElementById("light-p").?;

    // Open declarative shadow root metadata & DocumentFragment (nodeType 11) semantics.
    const open_sr = doc.shadowRoot(open_host).?;
    try std.testing.expect(doc.isShadowRoot(open_sr));
    try std.testing.expectEqual(@as(u16, 11), doc.get(open_sr).?.nodeType());
    try std.testing.expectEqual(rt.ExtendedNodeKind.shadow_root, doc.get(open_sr).?.extendedKind());
    try std.testing.expectEqual(@as(?rt.NodeId, open_host), doc.shadowHost(open_sr));
    try std.testing.expectEqual(@as(?rt.ShadowMode, .open), doc.shadowMode(open_sr));
    try std.testing.expect(doc.shadowDelegatesFocus(open_sr));
    try std.testing.expect(doc.shadowClonable(open_sr));
    try std.testing.expect(doc.shadowSerializable(open_sr));
    try std.testing.expect(doc.isConnected(open_sr));

    // A mode mismatch must leave the declarative tree intact.
    try std.testing.expectError(error.NotSupportedError, doc.attachShadow(open_host, .closed));

    // Closed declarative shadow root is hidden from public shadowRoot() but accessible internally.
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.shadowRoot(closed_host));
    const closed_sr = doc.internalShadowRoot(closed_host).?;
    try std.testing.expectEqual(@as(?rt.ShadowMode, .closed), doc.shadowMode(closed_sr));
    try std.testing.expectEqual(@as(?rt.NodeId, closed_host), doc.shadowHost(closed_sr));
    try std.testing.expect(!doc.shadowClonable(closed_sr));

    // Scoped selector & ID isolation: light DOM cannot see shadow nodes.
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.getElementById("shadow-sec"));
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.getElementById("secret"));
    try std.testing.expectEqual(@as(?rt.NodeId, null), try doc.querySelector(std.testing.allocator, ".badge"));

    const shadow_sec = doc.getElementByIdIn(open_sr, "shadow-sec").?;
    const badge = (try doc.querySelectorIn(std.testing.allocator, open_sr, "section > span.badge")).?;
    try std.testing.expect(doc.isConnected(badge));
    try std.testing.expectEqual(open_sr, doc.getRootNode(badge, .{ .composed = false }));
    try std.testing.expectEqual(doc.root, doc.getRootNode(badge, .{ .composed = true }));
    try std.testing.expectEqual(doc.root, doc.getRootNode(open_sr, .{ .composed = true }));

    // Nested closed declarative shadow root inside open shadow root.
    const nested_host = doc.getElementByIdIn(open_sr, "nested-host").?;
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.shadowRoot(nested_host));
    const nested_sr = doc.internalShadowRoot(nested_host).?;
    const deep_leaf = doc.getElementByIdIn(nested_sr, "deep-leaf").?;
    try std.testing.expectEqual(nested_sr, doc.getRootNode(deep_leaf, .{ .composed = false }));
    try std.testing.expectEqual(doc.root, doc.getRootNode(deep_leaf, .{ .composed = true }));
    try std.testing.expect(doc.isConnected(deep_leaf));

    // Slot assignment works on declaratively hydrated shadow roots.
    const lead_slot = (try doc.querySelectorIn(std.testing.allocator, open_sr, "slot[name=\"lead\"]")).?;
    try std.testing.expectEqual(@as(?rt.NodeId, lead_slot), doc.assignedSlot(light_p));
    _ = shadow_sec;

    // getInnerHTML & setInnerHTML on a ShadowRoot.
    const sr_html_before = try doc.getInnerHTML(std.testing.allocator, closed_sr);
    defer std.testing.allocator.free(sr_html_before);
    try std.testing.expectEqualStrings("<b id=\"secret\">Hidden</b>", sr_html_before);

    try doc.setInnerHTML(closed_sr, "<span class=\"updated\">Replaced</span>");
    const sr_html_after = try doc.getInnerHTML(std.testing.allocator, closed_sr);
    defer std.testing.allocator.free(sr_html_after);
    try std.testing.expectEqualStrings("<span class=\"updated\">Replaced</span>", sr_html_after);
    const updated_span = (try doc.querySelectorIn(std.testing.allocator, closed_sr, "span.updated")).?;
    try std.testing.expectEqual(closed_sr, doc.getRootNode(updated_span, .{}));

    // cloneNode rejects cloning a ShadowRoot directly, clones clonable shadow roots, skips non-clonable ones.
    try std.testing.expectError(error.NotSupportedError, doc.cloneNode(open_sr, true));

    const cloned_open_host = try doc.cloneNode(open_host, false);
    const cloned_open_sr = doc.shadowRoot(cloned_open_host).?;
    try std.testing.expect(cloned_open_sr != open_sr);
    try std.testing.expectEqual(@as(?rt.NodeId, cloned_open_host), doc.shadowHost(cloned_open_sr));
    try std.testing.expect(doc.shadowClonable(cloned_open_sr));
    try std.testing.expect(!doc.isConnected(cloned_open_sr));
    try std.testing.expectEqual(cloned_open_host, doc.getRootNode(cloned_open_sr, .{ .composed = true }));
    const cloned_badge = (try doc.querySelectorIn(std.testing.allocator, cloned_open_sr, "span.badge")).?;
    try std.testing.expect(cloned_badge != badge);

    for ([_]rt.NodeId{ open_host, cloned_open_host }) |host| {
        const root = doc.shadowRoot(host).?;
        try std.testing.expectEqual(root, try doc.attachShadow(host, .open));
        try std.testing.expectEqual(rt.none, doc.get(root).?.first_child);
        try std.testing.expect(doc.shadowClonable(root) and doc.shadowSerializable(root) and doc.shadowDelegatesFocus(root));
        try std.testing.expectError(error.NotSupportedError, doc.attachShadow(host, .open));
    }
    try std.testing.expect(!doc.isConnected(badge));
    try std.testing.expectEqual(closed_sr, try doc.attachShadow(closed_host, .closed));
    for ([_]?[]const u8{ rt.names.svg, rt.names.mathml, null }) |ns| {
        const foreign = try doc.createElementNs(ns, "div");
        try std.testing.expectError(error.NotSupportedError, doc.attachShadow(foreign, .open));
    }

    const cloned_closed_host = try doc.cloneNode(closed_host, true);
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.internalShadowRoot(cloned_closed_host));

    // insertAdjacentHTML imports declarative shadow roots cleanly.
    try doc.insertAdjacentHTML(closed_host, .afterend, "<div id=\"adj-host\"><template shadowrootmode=\"open\"><i id=\"adj-i\">Hi</i></template></div>");
    const adj_host = doc.getElementById("adj-host").?;
    const adj_sr = doc.shadowRoot(adj_host).?;
    try std.testing.expect(doc.getElementByIdIn(adj_sr, "adj-i") != null);
}

test "FailingAllocator OOM sweep for Shadow DOM hydration, getRootNode, innerHTML, and cloneNode" {
    const html =
        \\<html><body>
        \\  <div id="h1"><template shadowrootmode="open" shadowrootclonable><p class="s">One</p></template></div>
        \\  <div id="h2"><template shadowrootmode="closed"><b>Two</b></template></div>
        \\  <div id="h3"></div>
        \\</body></html>
    ;

    const Runner = struct {
        fn run(allocator: std.mem.Allocator, input: []const u8) !void {
            var doc = try rt.Dom.loadHtml(allocator, input, .{});
            defer doc.deinit();

            const h1 = doc.getElementById("h1").?;
            const h2 = doc.getElementById("h2").?;
            const h3 = doc.getElementById("h3").?;

            const sr1 = doc.shadowRoot(h1).?;
            const p_in_sr1 = (try doc.querySelectorIn(allocator, sr1, "p.s")).?;
            if (doc.getRootNode(p_in_sr1, .{}) != sr1) return error.UnexpectedRoot;
            if (doc.getRootNode(p_in_sr1, .{ .composed = true }) != doc.root) return error.UnexpectedRoot;

            const sr1_html = try doc.getInnerHTML(allocator, sr1);
            defer allocator.free(sr1_html);

            const sr3 = try doc.attachShadow(h3, .open);
            try doc.setInnerHTML(sr3, "<span class=\"x\">Dyn</span>");
            const hits = try doc.querySelectorAllIn(allocator, sr3, "span.x");
            defer allocator.free(hits);

            const cloned_h1 = try doc.cloneNode(h1, true);
            _ = doc.shadowRoot(cloned_h1).?;

            try doc.insertAdjacentHTML(h2, .afterend, "<section id=\"h4\"><template shadowrootmode=\"open\"><em>Four</em></template></section>");
        }
    };

    try std.testing.checkAllAllocationFailures(std.testing.allocator, Runner.run, .{html});
}
