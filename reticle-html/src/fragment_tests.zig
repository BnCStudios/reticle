const std = @import("std");
const html = @import("html");

fn expectDomEqual(a: *const html.Document, a_id: html.tree.NodeId, b: *const html.Document, b_id: html.tree.NodeId) !void {
    if (a_id == html.tree.none or b_id == html.tree.none) {
        try std.testing.expectEqual(a_id == html.tree.none, b_id == html.tree.none);
        return;
    }
    const na = a.get(a_id);
    const nb = b.get(b_id);
    try std.testing.expectEqual(na.kind, nb.kind);
    try std.testing.expectEqual(na.namespace, nb.namespace);
    try std.testing.expectEqualStrings(na.tag, nb.tag);
    try std.testing.expectEqualStrings(na.text, nb.text);
    try std.testing.expectEqual(na.self_closing, nb.self_closing);
    try std.testing.expectEqual(na.shadow_mode, nb.shadow_mode);
    try std.testing.expectEqual(na.shadow_delegates_focus, nb.shadow_delegates_focus);
    try std.testing.expectEqual(na.shadow_clonable, nb.shadow_clonable);
    try std.testing.expectEqual(na.shadow_serializable, nb.shadow_serializable);
    try std.testing.expectEqualDeep(a.namespaces.get(a_id), b.namespaces.get(b_id));
    try std.testing.expectEqual(na.attrs.len, nb.attrs.len);
    for (na.attrs, nb.attrs) |aa, ab| {
        try std.testing.expectEqualStrings(aa.name, ab.name);
        try std.testing.expectEqualStrings(aa.value, ab.value);
    }

    try expectDomEqual(a, na.template_content, b, nb.template_content);
    try expectDomEqual(a, na.shadow_root, b, nb.shadow_root);

    var ca = na.first_child;
    var cb = nb.first_child;
    while (ca != html.tree.none or cb != html.tree.none) {
        try expectDomEqual(a, ca, b, cb);
        ca = a.get(ca).next_sibling;
        cb = b.get(cb).next_sibling;
    }
}

test "parseFragment inherits the context document mode before inserting a table" {
    for ([_]html.tree.FragmentContext{
        .{ .tag = "div" },
        .{ .tag = "div", .mode = .limited_quirks },
        .{ .tag = "div", .mode = .quirks },
    }) |context| {
        var frag = try html.parseFragment(std.testing.allocator, "<p>x<table>", context, .{});
        defer frag.deinit();
        try std.testing.expectEqual(context.mode, frag.mode);
        const parent = if (context.mode == .quirks) frag.findFirst("p").? else frag.root;
        try std.testing.expectEqual(parent, frag.get(frag.findFirst("table").?).parent);
    }
}

test "parseFragment RCDATA contexts (title, textarea)" {
    const allocator = std.testing.allocator;

    for ([_][]const u8{ "title", "textarea" }) |ctx_tag| {
        var frag = try html.parseFragment(
            allocator,
            "<b>a &amp; b</b></title></textarea>",
            .{ .tag = ctx_tag },
            .{},
        );
        defer frag.deinit();

        try std.testing.expectEqual(html.tree.NodeKind.document_fragment, frag.get(frag.root).kind);
        const child = frag.get(frag.root).first_child;
        try std.testing.expect(child != html.tree.none);
        try std.testing.expectEqual(html.tree.NodeKind.text, frag.get(child).kind);
        try std.testing.expectEqualStrings("<b>a & b</b></title></textarea>", frag.get(child).text);
        try std.testing.expectEqual(html.tree.none, frag.get(child).next_sibling);
    }
}

test "parseFragment RAWTEXT and script-data contexts" {
    const allocator = std.testing.allocator;

    const raw_contexts = [_][]const u8{ "style", "xmp", "iframe", "noembed", "noframes", "script", "plaintext" };
    for (raw_contexts) |ctx_tag| {
        var frag = try html.parseFragment(
            allocator,
            "<div>&amp;</div></script></style>",
            .{ .tag = ctx_tag },
            .{},
        );
        defer frag.deinit();

        const child = frag.get(frag.root).first_child;
        try std.testing.expect(child != html.tree.none);
        try std.testing.expectEqual(html.tree.NodeKind.text, frag.get(child).kind);
        try std.testing.expectEqualStrings("<div>&amp;</div></script></style>", frag.get(child).text);
    }
}

test "parseFragment table, tbody, tr, td, select, template insertion modes" {
    const allocator = std.testing.allocator;

    // <table> context: <tr> implicitly creates <tbody>
    {
        var frag = try html.parseFragment(allocator, "<tr><td>cell</td></tr>", .{ .tag = "table" }, .{});
        defer frag.deinit();
        const out = try html.serializeHtml(allocator, &frag, frag.root, .{});
        defer allocator.free(out);
        try std.testing.expectEqualStrings("<tbody><tr><td>cell</td></tr></tbody>", out);
    }

    // <tbody> context: direct <tr> without extra <tbody>
    {
        var frag = try html.parseFragment(allocator, "<tr><td>r1</td></tr><tr><td>r2</td></tr>", .{ .tag = "tbody" }, .{});
        defer frag.deinit();
        const out = try html.serializeHtml(allocator, &frag, frag.root, .{});
        defer allocator.free(out);
        try std.testing.expectEqualStrings("<tr><td>r1</td></tr><tr><td>r2</td></tr>", out);
    }

    // <tr> context: direct <td> and <th>
    {
        var frag = try html.parseFragment(allocator, "<td>a</td><th>b</th>", .{ .tag = "tr" }, .{});
        defer frag.deinit();
        const out = try html.serializeHtml(allocator, &frag, frag.root, .{});
        defer allocator.free(out);
        try std.testing.expectEqualStrings("<td>a</td><th>b</th>", out);
    }

    // <td> context: parses in_body
    {
        var frag = try html.parseFragment(allocator, "<p>one</p><span>two</span>", .{ .tag = "td" }, .{});
        defer frag.deinit();
        const out = try html.serializeHtml(allocator, &frag, frag.root, .{});
        defer allocator.free(out);
        try std.testing.expectEqualStrings("<p>one</p><span>two</span>", out);
    }

    // <select> context: <option> and <optgroup>
    {
        var frag = try html.parseFragment(allocator, "<optgroup label=\"g\"><option>1</option><option>2</option></optgroup>", .{ .tag = "select" }, .{});
        defer frag.deinit();
        const out = try html.serializeHtml(allocator, &frag, frag.root, .{});
        defer allocator.free(out);
        try std.testing.expectEqualStrings("<optgroup label=\"g\"><option>1</option><option>2</option></optgroup>", out);
    }

    // <template> context: accepts bare <td> via in_template mode switching
    {
        var frag = try html.parseFragment(allocator, "<td>bare</td>", .{ .tag = "template" }, .{});
        defer frag.deinit();
        const out = try html.serializeHtml(allocator, &frag, frag.root, .{});
        defer allocator.free(out);
        try std.testing.expectEqualStrings("<td>bare</td>", out);
    }
}

test "parseFragment SVG and MathML foreign-content contexts" {
    const allocator = std.testing.allocator;

    // SVG fragment context preserves SVG namespace and adjusts tag/attribute case.
    {
        var frag = try html.parseFragment(
            allocator,
            "<lineargradient gradientunits=\"userSpaceOnUse\"><stop offset=\"0\"/></lineargradient><rect viewbox=\"0 0 10 10\"/>",
            .{ .tag = "svg", .namespace = .svg },
            .{},
        );
        defer frag.deinit();

        const first = frag.get(frag.root).first_child;
        try std.testing.expect(first != html.tree.none);
        try std.testing.expectEqual(html.Namespace.svg, frag.get(first).namespace);
        try std.testing.expectEqualStrings("linearGradient", frag.get(first).tag);
        try std.testing.expectEqualStrings("userSpaceOnUse", frag.getAttr(first, "gradientUnits").?);

        const second = frag.get(first).next_sibling;
        try std.testing.expect(second != html.tree.none);
        try std.testing.expectEqual(html.Namespace.svg, frag.get(second).namespace);
        try std.testing.expectEqualStrings("rect", frag.get(second).tag);
        try std.testing.expectEqualStrings("0 0 10 10", frag.getAttr(second, "viewBox").?);
    }

    // MathML fragment context keeps MathML namespace and definitionURL adjustment.
    {
        var frag = try html.parseFragment(
            allocator,
            "<mi>x</mi><mo definitionurl=\"https://example.org\">+</mo><mn>1</mn>",
            .{ .tag = "math", .namespace = .mathml },
            .{},
        );
        defer frag.deinit();

        const first = frag.get(frag.root).first_child;
        try std.testing.expectEqual(html.Namespace.mathml, frag.get(first).namespace);
        try std.testing.expectEqualStrings("mi", frag.get(first).tag);

        const second = frag.get(first).next_sibling;
        try std.testing.expectEqual(html.Namespace.mathml, frag.get(second).namespace);
        try std.testing.expectEqualStrings("https://example.org", frag.getAttr(second, "definitionURL").?);
    }

    // After closing the HTML breakout element the SVG context applies again.
    {
        var frag = try html.parseFragment(
            allocator,
            "<div>html</div><rect/>",
            .{ .tag = "svg", .namespace = .svg },
            .{},
        );
        defer frag.deinit();
        const first = frag.get(frag.root).first_child;
        try std.testing.expect(first != html.tree.none);
        try std.testing.expect(frag.isElementInNs(first, .html, "div"));
        try std.testing.expect(frag.isElementInNs(frag.get(first).next_sibling, .svg, "rect"));
    }
}

test "Declarative Shadow DOM attachment, flags, host validation, and depth budget" {
    const allocator = std.testing.allocator;

    const input =
        \\<!DOCTYPE html>
        \\<my-card>
        \\  <template shadowrootmode="open" shadowrootdelegatesfocus shadowrootclonable shadowrootserializable>
        \\    <style>:host { display: block; }</style>
        \\    <slot></slot>
        \\    <section>
        \\      <template shadowrootmode="CLOSED">
        \\        <span>inner-closed</span>
        \\      </template>
        \\    </section>
        \\  </template>
        \\  <p>light-child</p>
        \\</my-card>
        \\<a id="invalid-host"><template shadowrootmode="open"><span>inert</span></template></a>
        \\<div id="bad-mode"><template shadowrootmode="bogus"><span>inert2</span></template></div>
    ;

    var doc = try html.parse(allocator, input, .{});
    defer doc.deinit();

    // <my-card> has open shadow root with all three boolean flags, and <template> is detached from light DOM.
    const card_id = doc.findFirst("my-card").?;
    const sr_id = doc.shadowRoot(card_id).?;
    const sr = doc.get(sr_id);
    try std.testing.expectEqual(html.tree.NodeKind.shadow_root, sr.kind);
    try std.testing.expectEqual(html.ShadowRootMode.open, sr.shadow_mode.?);
    try std.testing.expect(sr.shadow_delegates_focus);
    try std.testing.expect(sr.shadow_clonable);
    try std.testing.expect(sr.shadow_serializable);
    try std.testing.expectEqual(card_id, sr.shadow_host);

    // Light DOM of <my-card> contains <p>light-child</p> and NO <template>.
    var light_has_p = false;
    var light_has_template = false;
    var ch = doc.get(card_id).first_child;
    while (ch != html.tree.none) : (ch = doc.get(ch).next_sibling) {
        if (doc.isElement(ch, "p")) light_has_p = true;
        if (doc.isElement(ch, "template")) light_has_template = true;
    }
    try std.testing.expect(light_has_p);
    try std.testing.expect(!light_has_template);

    // Nested closed shadow root on <section> inside outer shadow root.
    const section_id = doc.findFirst("section").?;
    const inner_sr_id = doc.shadowRoot(section_id).?;
    const inner_sr = doc.get(inner_sr_id);
    try std.testing.expectEqual(html.ShadowRootMode.closed, inner_sr.shadow_mode.?);
    try std.testing.expect(!inner_sr.shadow_serializable);

    // Invalid host (<a>) and invalid shadowrootmode keep inert <template> in light DOM.
    const a_id = doc.findFirst("a").?;
    try std.testing.expect(doc.shadowRoot(a_id) == null);
    try std.testing.expect(doc.isElement(doc.get(a_id).first_child, "template"));

    const div_id = doc.findFirst("div").?;
    try std.testing.expect(doc.shadowRoot(div_id) == null);
    try std.testing.expect(doc.isElement(doc.get(div_id).first_child, "template"));

    // Strict max_shadow_depth budget enforcement.
    const deep_dsd =
        \\<div><template shadowrootmode="open">
        \\  <div><template shadowrootmode="open">
        \\    <div><template shadowrootmode="open"><span>too-deep</span></template></div>
        \\  </template></div>
        \\</template></div>
    ;
    try std.testing.expectError(
        error.MaxShadowDepthExceeded,
        html.parse(allocator, deep_dsd, .{ .max_shadow_depth = 2 }),
    );
}

test "HTML5 serializer: void elements, rawtext, escaping, template, shadow roots, and round-trip" {
    const allocator = std.testing.allocator;

    // Text & attribute escaping including NBSP (0xC2 0xA0), void elements, rawtext parents.
    const raw_html =
        "<!DOCTYPE html><html><head><title>a &amp; b &lt;c&gt;</title>" ++
        "<style>.x > .y & { content: \"<tag>\"; }</style></head>" ++
        "<body><p data-q=\"a &quot;b&quot; &amp; \xC2\xA0 <ok>\">1 &lt; 2 &amp; \xC2\xA0 \"hi\"</p>" ++
        "<img src=\"a.png\" alt=\"x\"><br><hr><script>if (a < b && c > d) {}</script>" ++
        "<template><span>inside</span></template></body></html>";

    var doc1 = try html.parse(allocator, raw_html, .{});
    defer doc1.deinit();

    const ser1 = try html.serializeHtml(allocator, &doc1, doc1.root, .{});
    defer allocator.free(ser1);

    // Verify key WHATWG 13.3 serialization invariants.
    try std.testing.expect(std.mem.indexOf(u8, ser1, "<style>.x > .y & { content: \"<tag>\"; }</style>") != null);
    try std.testing.expect(std.mem.indexOf(u8, ser1, "<script>if (a < b && c > d) {}</script>") != null);
    try std.testing.expect(std.mem.indexOf(u8, ser1, "data-q=\"a &quot;b&quot; &amp; &nbsp; <ok>\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, ser1, ">1 &lt; 2 &amp; &nbsp; \"hi\"</p>") != null);
    try std.testing.expect(std.mem.indexOf(u8, ser1, "<img src=\"a.png\" alt=\"x\"><br><hr>") != null);
    try std.testing.expect(std.mem.indexOf(u8, ser1, "</img>") == null);
    try std.testing.expect(std.mem.indexOf(u8, ser1, "<template><span>inside</span></template>") != null);

    // Round-trip stability: parse(ser1) -> ser2 == ser1.
    var doc2 = try html.parse(allocator, ser1, .{});
    defer doc2.deinit();
    const ser2 = try html.serializeHtml(allocator, &doc2, doc2.root, .{});
    defer allocator.free(ser2);
    try std.testing.expectEqualStrings(ser1, ser2);

    // serializeInnerHtml on <template> serializes template_content.
    const tmpl_id = doc1.findFirst("template").?;
    const tmpl_inner = try html.serializeInnerHtml(allocator, &doc1, tmpl_id, .{});
    defer allocator.free(tmpl_inner);
    try std.testing.expectEqualStrings("<span>inside</span>", tmpl_inner);

    // Serializable Declarative Shadow DOM serialization.
    var dsd_doc = try html.parse(
        allocator,
        "<div id=\"host\"><template shadowrootmode=\"open\" shadowrootclonable shadowrootserializable shadowrootdelegatesfocus><em>shadow</em></template><p>light</p></div>",
        .{},
    );
    defer dsd_doc.deinit();
    const host_id = dsd_doc.findFirst("div").?;

    const without_sr = try html.serializeInnerHtml(allocator, &dsd_doc, host_id, .{ .serializable_shadow_roots = false });
    defer allocator.free(without_sr);
    try std.testing.expectEqualStrings("<p>light</p>", without_sr);

    const with_sr = try html.serializeInnerHtml(allocator, &dsd_doc, host_id, .{ .serializable_shadow_roots = true });
    defer allocator.free(with_sr);
    try std.testing.expectEqualStrings(
        "<template shadowrootmode=\"open\" shadowrootdelegatesfocus=\"\" shadowrootserializable=\"\" shadowrootclonable=\"\"><em>shadow</em></template><p>light</p>",
        with_sr,
    );

    // Output byte limit enforcement.
    try std.testing.expectError(
        error.OutputTooLarge,
        html.serializeHtml(allocator, &doc1, doc1.root, .{ .max_output_bytes = 16 }),
    );
}

test "StreamParser deterministic chunk-boundary equivalence (1-byte to prime strides)" {
    const allocator = std.testing.allocator;

    const corpus =
        \\  <!DOCTYPE html>
        \\<!-- standard comment --><!--> <!---> <!-- bang --!>
        \\<html lang="en">
        \\<head>
        \\  <title>Entities &amp; &CounterClockwiseContourIntegral; &#x1F600; &#65;</title>
        \\  <style>body > p::before { content: "</sty" "le>"; }</style>
        \\</head>
        \\<body>
        \\  <div data-a="x > y / z" data-b='single > quote' data-c=unquoted>
        \\    Lone < and empty </> and <b><i>misnested</b> formatting</i>!
        \\  </div>
        \\  <table><tr><td>A</td></tr>fostered text</table>
        \\  <iframe src="x"><b>raw iframe &amp;</b></iframe>
        \\  <noembed><i>raw noembed &lt;</i></noembed>
        \\  <noframes><u>raw noframes</u></noframes>
        \\  <xmp><not-a-tag>&amp;</xmp>
        \\  <textarea><b>rcdata &amp; text</b></textarea>
        \\  <script>var s = "<div id='1'>";</script>
        \\  <template><tr><td>in-template</td></tr></template>
        \\  <my-widget><template shadowrootmode="open" shadowrootserializable><span>dsd</span></template><p>slotted</p></my-widget>
        \\  <svg viewbox="0 0 10 10"><lineargradient><stop offset="1"/></lineargradient></svg>
        \\  <select><button><selectedcontent></button><option>one<option selected><svg><use xlink:href="#symbol"/></svg>two</select>
        \\  <math><mi>x</mi><mo>+</mo><mn>2</mn></math>
        \\</body>
        \\</html>
    ;

    var expected = try html.parse(allocator, corpus, .{});
    defer expected.deinit();
    const expected_ser = try html.serializeHtml(allocator, &expected, expected.root, .{ .serializable_shadow_roots = true });
    defer allocator.free(expected_ser);

    const strides = [_]usize{ 1, 2, 3, 5, 7, 13, 31, 64 };
    for (strides) |stride| {
        var sp = try html.StreamParser.init(allocator, .{});
        errdefer sp.deinit();

        var offset: usize = 0;
        while (offset < corpus.len) {
            const end = @min(offset + stride, corpus.len);
            try sp.feed(corpus[offset..end]);
            offset = end;
        }
        var actual = try sp.finish();
        defer actual.deinit();

        try expectDomEqual(&expected, expected.root, &actual, actual.root);
        const actual_ser = try html.serializeHtml(allocator, &actual, actual.root, .{ .serializable_shadow_roots = true });
        defer allocator.free(actual_ser);
        try std.testing.expectEqualStrings(expected_ser, actual_ser);
    }

    // StreamParser enforces max_input_bytes across chunks.
    {
        var sp = try html.StreamParser.init(allocator, .{ .tokenizer = .{ .max_input_bytes = 10 } });
        defer sp.deinit();
        try sp.feed("123456");
        try std.testing.expectError(error.InputTooLarge, sp.feed("78901"));
    }
}

test "Hostile HTML budgets: deep nesting, deep AAA, entity bomb, node cap" {
    const allocator = std.testing.allocator;

    // 1. Deep nesting hits MaxDepthExceeded cleanly.
    {
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(allocator);
        for (0..40) |_| try buf.appendSlice(allocator, "<div>");
        try std.testing.expectError(
            error.MaxDepthExceeded,
            html.parse(allocator, buf.items, .{ .max_depth = 16 }),
        );
    }

    // 2. Deep AAA formatting storm completes deterministically with bounded active formatting.
    {
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(allocator);
        for (0..30) |_| try buf.appendSlice(allocator, "<b><i><u>");
        for (0..30) |_| try buf.appendSlice(allocator, "<p>x</b></i></u>");
        var doc = try html.parse(allocator, buf.items, .{ .max_depth = 128, .max_active_formatting = 16 });
        defer doc.deinit();
        try std.testing.expect(doc.nodes.items.len < 2000);
    }

    // 3. Entity bomb bounded by max_input_bytes.
    {
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(allocator);
        for (0..64) |_| try buf.appendSlice(allocator, "&CounterClockwiseContourIntegral;");
        try std.testing.expectError(
            error.InputTooLarge,
            html.parse(allocator, buf.items, .{ .tokenizer = .{ .max_input_bytes = 512 } }),
        );
    }

    // 4. Node cap hits TooManyNodes cleanly.
    {
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(allocator);
        for (0..100) |_| try buf.appendSlice(allocator, "<span>x</span>");
        try std.testing.expectError(
            error.TooManyNodes,
            html.parse(allocator, buf.items, .{ .max_nodes = 32 }),
        );
    }
}

test "FailingAllocator OOM sweep: parseFragment" {
    const Case = struct {
        fn run(allocator: std.mem.Allocator) !void {
            var frag1 = try html.parseFragment(
                allocator,
                "<tr><td>a &amp; b</td></tr>",
                .{ .tag = "table" },
                .{},
            );
            defer frag1.deinit();

            var frag2 = try html.parseFragment(
                allocator,
                "<lineargradient viewbox=\"0 0 1 1\"><stop/></lineargradient>",
                .{ .tag = "svg", .namespace = .svg },
                .{},
            );
            defer frag2.deinit();

            var frag3 = try html.parseFragment(
                allocator,
                "<b>a &amp; b</b>",
                .{ .tag = "title" },
                .{},
            );
            defer frag3.deinit();
        }
    };
    try std.testing.checkAllAllocationFailures(std.testing.allocator, Case.run, .{});
}

test "FailingAllocator OOM sweep: StreamParser + Declarative Shadow DOM + serializeHtml" {
    const Case = struct {
        fn run(allocator: std.mem.Allocator) !void {
            const sample =
                "<!DOCTYPE html><my-el><template shadowrootmode=\"open\" shadowrootserializable>" ++
                "<span>&amp;</span></template><p id=\"x\">hi <br>there</p></my-el>";

            var sp = try html.StreamParser.init(allocator, .{});
            errdefer sp.deinit();

            var off: usize = 0;
            while (off < sample.len) {
                const end = @min(off + 7, sample.len);
                try sp.feed(sample[off..end]);
                off = end;
            }
            var doc = try sp.finish();
            defer doc.deinit();

            const out = try html.serializeHtml(allocator, &doc, doc.root, .{ .serializable_shadow_roots = true });
            defer allocator.free(out);
            try std.testing.expect(out.len > 0);
        }
    };
    try std.testing.checkAllAllocationFailures(std.testing.allocator, Case.run, .{});
}

test "what is in noscript is text only where scripts can run" {
    for ([_][]const u8{ "<noscript><p>1</p></noscript>", "<body><noscript><p>1</p></noscript>" }) |input| {
        var on = try html.parse(std.testing.allocator, input, .{});
        defer on.deinit();
        try std.testing.expectEqualStrings("<p>1</p>", on.get(on.get(on.findFirst("noscript").?).first_child).text);
        try std.testing.expectEqual(null, on.findFirst("p"));
        var off = try html.parse(std.testing.allocator, input, .{ .scripting = false });
        defer off.deinit();
        try std.testing.expect(off.findFirst("p") != null);
    }
    var fragment = try html.parseFragment(std.testing.allocator, "<p>&amp;</p>", .{ .tag = "noscript" }, .{ .scripting = false });
    defer fragment.deinit();
    const p = fragment.findFirst("p").?;
    const out = try html.serializeHtml(std.testing.allocator, &fragment, p, .{ .scripting = false });
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualStrings("<p>&amp;</p>", out);
}

test "templates make shadow roots only where they may" {
    const input = "<div><template shadowrootmode=open><b>1</b></template></div>";
    for ([_]bool{ true, false }) |may| {
        var doc = try html.parseFragment(std.testing.allocator, input, .{ .tag = "body" }, .{ .shadow_roots = may });
        defer doc.deinit();
        const div = doc.findFirst("div").?;
        try std.testing.expectEqual(may, doc.shadowRoot(div) != null);
        try std.testing.expectEqual(may, doc.get(div).first_child == html.tree.none);
    }
}

test "a comment after the body of a fragment comes after the body" {
    for ([_][]const u8{ "<body></body><!--c-->", "</html><!--c-->", "<html lang=en></html><!--c-->" }) |input| {
        try expectCommentAfterBody(input);
    }
}

fn expectCommentAfterBody(input: []const u8) !void {
    var doc = try html.parseFragment(std.testing.allocator, input, .{ .tag = "html" }, .{});
    defer doc.deinit();
    var expected = [_][]const u8{ "head", "body", "" };
    var id = doc.get(doc.root).first_child;
    for (&expected) |tag| {
        try std.testing.expectEqualStrings(tag, doc.get(id).tag);
        if (tag.len == 0) try std.testing.expectEqualStrings("c", doc.get(id).text);
        id = doc.get(id).next_sibling;
    }
    try std.testing.expectEqual(html.tree.none, id);
}
