const std = @import("std");
const html = @import("html");

test "entities: numeric, win1252, surrogates, null, out-of-range, legacy, and named" {
    const alloc = std.testing.allocator;

    const s1 = try html.entities.decodeAlloc(
        alloc,
        "&amp; &lt; &gt; &quot; &apos; &nbsp; &mdash; &ndash; &ldquo; &rdquo; &rarr; &alpha; &Omega; &euro; &copy; &eacute; &infin;",
        false,
        1024,
    );
    defer alloc.free(s1);
    try std.testing.expectEqualStrings(
        "& < > \" ' \u{00A0} \u{2014} \u{2013} \u{201C} \u{201D} \u{2192} \u{03B1} \u{03A9} \u{20AC} \u{00A9} \u{00E9} \u{221E}",
        s1,
    );

    const s2 = try html.entities.decodeAlloc(
        alloc,
        "&#65; &#x1f600; &#128; &#146; &#151; &#0; &#xD800; &#x110000;",
        false,
        1024,
    );
    defer alloc.free(s2);
    try std.testing.expectEqualStrings(
        "A \u{1F600} \u{20AC} \u{2019} \u{2014} \u{FFFD} \u{FFFD} \u{FFFD}",
        s2,
    );

    // Legacy semicolon-less entities allowed in text, blocked before '=' or alnum in attributes.
    const s3 = try html.entities.decodeAlloc(alloc, "a&ampb &copy &lt", false, 256);
    defer alloc.free(s3);
    try std.testing.expectEqualStrings("a&b \u{00A9} <", s3);

    const s4 = try html.entities.decodeAlloc(alloc, "a=1&copy=2&regx=3&amp;", true, 256);
    defer alloc.free(s4);
    try std.testing.expectEqualStrings("a=1&copy=2&regx=3&", s4);
}

test "tokenizer: tags, attributes, lowercasing, duplicate first-wins, comments, doctype, cdata" {
    const alloc = std.testing.allocator;
    const input =
        "<!DOCTYPE HTML>" ++
        "<!-- standard comment -->" ++
        "<!-->" ++
        "<?xml version=\"1.0\"?>" ++
        "<!bogus>" ++
        "<DIV ID=\"first\" id='second' CLASS=hero Data-Flag Checked />" ++
        "<![CDATA[raw <tag> & data]]>" ++
        "</DIV>";

    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    var tok = try html.tokenizer.Tokenizer.init(arena.allocator(), input, .{});

    const t1 = try tok.next();
    try std.testing.expectEqualStrings("html", t1.doctype.name.?);

    const t2 = try tok.next();
    try std.testing.expectEqualStrings(" standard comment ", t2.comment);

    const t3 = try tok.next();
    try std.testing.expectEqualStrings("", t3.comment);

    const t4 = try tok.next();
    try std.testing.expectEqualStrings("?xml version=\"1.0\"?", t4.comment);

    const t5 = try tok.next();
    try std.testing.expectEqualStrings("bogus", t5.comment);

    const t6 = try tok.next();
    try std.testing.expectEqualStrings("div", t6.start_tag.name);
    try std.testing.expect(t6.start_tag.self_closing);
    try std.testing.expectEqual(@as(usize, 4), t6.start_tag.attrs.len);
    try std.testing.expectEqualStrings("id", t6.start_tag.attrs[0].name);
    try std.testing.expectEqualStrings("first", t6.start_tag.attrs[0].value);
    try std.testing.expectEqualStrings("class", t6.start_tag.attrs[1].name);
    try std.testing.expectEqualStrings("hero", t6.start_tag.attrs[1].value);
    try std.testing.expectEqualStrings("data-flag", t6.start_tag.attrs[2].name);
    try std.testing.expectEqualStrings("", t6.start_tag.attrs[2].value);
    try std.testing.expectEqualStrings("checked", t6.start_tag.attrs[3].name);

    tok.allow_cdata = true;
    const t7 = try tok.next();
    try std.testing.expectEqualStrings("raw <tag> & data", t7.text);

    const t8 = try tok.next();
    try std.testing.expectEqualStrings("div", t8.end_tag);

    const t9 = try tok.next();
    try std.testing.expect(t9 == .eof);
}

test "input folding precedes reference expansion, and NUL handling depends on context" {
    const a = std.testing.allocator;
    const input = "<body><A\x00 B\x00='\r\n&#13;\x00'>x\r\ny\rz&#13;\x00" ++
        "<svg><![CDATA[<x>\x00\r]]></svg><textarea>&amp;\x00</textarea>" ++
        "<![CDATA[plain]]>";
    var doc = try html.parse(a, input, .{});
    defer doc.deinit();
    const id = doc.findFirst("a\u{fffd}").?;
    try std.testing.expectEqualStrings("\n\r\u{fffd}", doc.getAttr(id, "b\u{fffd}").?);
    const text = try doc.textContent(id, a);
    defer a.free(text);
    try std.testing.expectEqualStrings("x\ny\nz\r<x>\u{fffd}\n&\u{fffd}", text);
    const comment = doc.get(doc.get(id).last_child);
    try std.testing.expectEqual(.comment, comment.kind);
    try std.testing.expectEqualStrings("[CDATA[plain]]", comment.text);
}

test "processing instructions preserve target case and reject reserved and invalid targets" {
    const a = std.testing.allocator;
    var doc = try html.parse(a, "<?Job_2   do??><body><?xMl-stylesheet a?><?2no><?unfinished", .{});
    defer doc.deinit();
    const pi = doc.get(doc.get(doc.root).first_child);
    try std.testing.expectEqual(.processing_instruction, pi.kind);
    try std.testing.expectEqualStrings("Job_2", pi.tag);
    try std.testing.expectEqualStrings("do?", pi.text);
    const serialized = try html.serializeHtml(a, &doc, doc.get(doc.root).first_child, .{});
    defer a.free(serialized);
    try std.testing.expectEqualStrings("<?Job_2 do??>", serialized);
    const first = doc.get(doc.get(doc.body_id).first_child);
    try std.testing.expectEqual(.comment, first.kind);
    try std.testing.expectEqualStrings("?xMl-stylesheet a?", first.text);
    const last = doc.get(first.next_sibling);
    try std.testing.expectEqualStrings("?2no", last.text);
    try std.testing.expectEqual(html.tree.none, last.next_sibling);
}

test "EOF discards incomplete tags and pending comment delimiters" {
    const a = std.testing.allocator;
    for ([_][]const u8{ "<x", "<x a=ok b='>'", "</x a='>'", "<?test data" }) |source| {
        var tok = try html.tokenizer.Tokenizer.init(a, source, .{});
        try std.testing.expect(try tok.next() == .eof);
    }
    for ([_][]const u8{ "<!--body-", "<!--body--", "<!--body--!" }) |source| {
        var tok = try html.tokenizer.Tokenizer.init(a, source, .{});
        const comment = try tok.next();
        defer tok.freeToken(comment);
        try std.testing.expectEqualStrings("body", comment.comment);
    }
    var tok = try html.tokenizer.Tokenizer.init(a, "</></><!doctype html PUBLIC 'X' 'Y'><?p data?>", .{});
    const decl = try tok.next();
    defer tok.freeToken(decl);
    try std.testing.expectEqualStrings("Y", decl.doctype.system_id.?);
    const pi = try tok.next();
    defer tok.freeToken(pi);
    try std.testing.expectEqualStrings("data", pi.processing_instruction.data);
}

test "document mode controls whether a table closes a paragraph" {
    for ([_][]const u8{ "", "<!DOCTYPE HTML PUBLIC 'HTML'>", "<!DOCTYPE HTML>", "<!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.0 Transitional//EN'>" }, 0..) |decl, index| {
        const a = std.testing.allocator;
        const input = try std.mem.concat(a, u8, &.{ decl, "<p><table>" });
        defer a.free(input);
        var doc = try html.parse(a, input, .{});
        defer doc.deinit();
        const parent = doc.get(doc.findFirst("table").?).parent;
        try std.testing.expectEqual(index < 2, doc.mode == .quirks);
        try std.testing.expectEqual(if (index < 2) doc.findFirst("p").? else doc.body_id, parent);
        if (decl.len > 0) {
            const serialized = try html.serializeHtml(a, &doc, doc.get(doc.root).first_child, .{});
            defer a.free(serialized);
            try std.testing.expectEqualStrings("<!DOCTYPE html>", serialized);
        }
    }
}

test "srcdoc keeps no-quirks mode with a missing or legacy DOCTYPE" {
    for ([_][]const u8{ "<p>x<table>", "text<p>x<table>", "<!DOCTYPE html PUBLIC 'HTML'><p>x<table>" }) |input| {
        var doc = try html.parse(std.testing.allocator, input, .{ .cannot_change_mode = true });
        defer doc.deinit();
        try std.testing.expectEqual(html.Document.Mode.no_quirks, doc.mode);
        try std.testing.expectEqual(doc.body_id, doc.get(doc.findFirst("table").?).parent);
        try std.testing.expectEqual(std.mem.startsWith(u8, input, "<!"), doc.doctype != null);
    }
}

test "tokenizer & tree: script with </div> and a < b, style, noscript, xmp, and RCDATA" {
    const alloc = std.testing.allocator;
    const input =
        "<title>News &amp; Updates</title>" ++
        "<script>if (a < b) { el.innerHTML = '</div><span>x</span>'; }</script>" ++
        "<style>.a > .b { content: '</div>'; }</style>" ++
        "<noscript><div>fallback</div></noscript>" ++
        "<xmp><b>literal</b></xmp>" ++
        "<textarea>&lt;hello&gt;</textarea>";

    var res = try html.parseAndExtract(alloc, input, .{});
    defer res.deinit();

    try std.testing.expectEqualStrings("News & Updates", res.page.title.?);
    try std.testing.expectEqual(@as(usize, 1), res.page.scripts.len);
    try std.testing.expectEqualStrings(
        "if (a < b) { el.innerHTML = '</div><span>x</span>'; }",
        res.page.scripts[0].inline_code.?,
    );
    try std.testing.expectEqual(@as(usize, 1), res.page.styles.len);
    try std.testing.expectEqualStrings(".a > .b { content: '</div>'; }", res.page.styles[0].value);

    const xmp_id = res.doc.findFirst("xmp").?;
    const xmp_txt = try res.doc.textContent(xmp_id, alloc);
    defer alloc.free(xmp_txt);
    try std.testing.expectEqualStrings("<b>literal</b>", xmp_txt);

    const ta_id = res.doc.findFirst("textarea").?;
    const ta_txt = try res.doc.textContent(ta_id, alloc);
    defer alloc.free(ta_txt);
    try std.testing.expectEqualStrings("<hello>", ta_txt);
}

test "tree recovery: implicit html/head/body, void, p/li/dt/dd/option/tr/td/th, tbody, adoption agency" {
    const alloc = std.testing.allocator;
    const messy =
        "<title>Messy</title>" ++
        "<p>First<div>Block</div>" ++
        "<ul><li>One<li>Two</ul>" ++
        "<dl><dt>Term<dd>Def<dt>Term2<dd>Def2</dl>" ++
        "<select><option>A<option>B</select>" ++
        "<table><tr><td>1<td>2<tr><th>3<th>4</table>" ++
        "<p><b><i>one</b>two</i></p>" ++
        "<br><img src=a.png>unclosed_after_img";

    var doc = try html.parse(alloc, messy, .{});
    defer doc.deinit();

    try std.testing.expect(doc.html_id != html.tree.none);
    try std.testing.expect(doc.head_id != html.tree.none);
    try std.testing.expect(doc.body_id != html.tree.none);

    // Implicit <tbody> inserted inside <table>.
    const table_id = doc.findFirst("table").?;
    const first_table_child = doc.get(table_id).first_child;
    try std.testing.expect(doc.isElement(first_table_child, "tbody"));

    // Verify <li> items are siblings under <ul>, not nested.
    const ul_id = doc.findFirst("ul").?;
    const li1 = doc.get(ul_id).first_child;
    const li2 = doc.get(li1).next_sibling;
    try std.testing.expect(doc.isElement(li1, "li"));
    try std.testing.expect(doc.isElement(li2, "li"));

    // Verify <p> was auto-closed before <div>.
    const div_id = doc.findFirst("div").?;
    try std.testing.expect(doc.get(div_id).parent == doc.body_id);

    // Verify adoption agency reconstructed <i> after </b>.
    var i_count: usize = 0;
    for (doc.nodes.items) |n| {
        if (n.kind == .element and std.mem.eql(u8, n.tag, "i")) i_count += 1;
    }
    try std.testing.expectEqual(@as(usize, 2), i_count);

    // Verify <img> is void and does not swallow following text.
    const img_id = doc.findFirst("img").?;
    try std.testing.expectEqual(html.tree.none, doc.get(img_id).first_child);
}

test "extract: full real-world page resources, forms, and accessibility tree" {
    const alloc = std.testing.allocator;
    const page_html =
        \\<!doctype html>
        \\<html lang="en">
        \\<head>
        \\  <meta charset="utf-8">
        \\  <meta name="viewport" content="width=device-width, initial-scale=1">
        \\  <meta name="description" content="Sample real-web page">
        \\  <base href="https://example.com/app/">
        \\  <title>Example App</title>
        \\  <link rel="stylesheet" href="theme.css" media="screen">
        \\  <style>body { color: #111; }</style>
        \\  <script src="app.js" defer type="module"></script>
        \\  <script async>window.boot = true;</script>
        \\</head>
        \\<body>
        \\  <nav aria-label="Primary"><a href="/home">Home</a></nav>
        \\  <main>
        \\    <h1>Welcome</h1>
        \\    <img src="logo.png" alt="Logo" width="120" height="40">
        \\    <form action="/login" method="POST" enctype="application/x-www-form-urlencoded">
        \\      <input type="text" name="user" placeholder="Username" required>
        \\      <input type="checkbox" name="remember" checked>
        \\      <select name="role">
        \\        <option value="dev">Developer</option>
        \\        <option>Viewer</option>
        \\      </select>
        \\      <textarea name="bio">Hello</textarea>
        \\      <button type="submit" disabled>Sign in</button>
        \\    </form>
        \\  </main>
        \\</body>
        \\</html>
    ;

    var res = try html.parseAndExtract(alloc, page_html, .{});
    defer res.deinit();

    const p = res.page;
    try std.testing.expectEqualStrings("https://example.com/app/", p.base_href.?);
    try std.testing.expectEqualStrings("Example App", p.title.?);
    try std.testing.expectEqualStrings("utf-8", p.charset.?);
    try std.testing.expectEqualStrings("width=device-width, initial-scale=1", p.viewport.?);
    try std.testing.expectEqualStrings("Sample real-web page", p.description.?);

    try std.testing.expectEqual(@as(usize, 2), p.styles.len);
    try std.testing.expect(p.styles[0].kind == .external_stylesheet);
    try std.testing.expectEqualStrings("theme.css", p.styles[0].value);
    try std.testing.expectEqualStrings("screen", p.styles[0].media.?);
    try std.testing.expect(p.styles[1].kind == .inline_style);
    try std.testing.expectEqualStrings("body { color: #111; }", p.styles[1].value);

    try std.testing.expectEqual(@as(usize, 2), p.scripts.len);
    try std.testing.expectEqualStrings("app.js", p.scripts[0].src.?);
    try std.testing.expect(p.scripts[0].is_defer);
    try std.testing.expectEqualStrings("module", p.scripts[0].script_type.?);
    try std.testing.expect(p.scripts[1].is_async);
    try std.testing.expectEqualStrings("window.boot = true;", p.scripts[1].inline_code.?);

    try std.testing.expectEqual(@as(usize, 1), p.images.len);
    try std.testing.expectEqualStrings("logo.png", p.images[0].src);
    try std.testing.expectEqualStrings("Logo", p.images[0].alt);
    try std.testing.expectEqualStrings("120", p.images[0].width.?);
    try std.testing.expectEqualStrings("40", p.images[0].height.?);

    try std.testing.expectEqual(@as(usize, 1), p.links.len);
    try std.testing.expectEqualStrings("/home", p.links[0].href);
    try std.testing.expectEqualStrings("Home", p.links[0].text);

    try std.testing.expectEqual(@as(usize, 1), p.forms.len);
    const f = p.forms[0];
    try std.testing.expectEqualStrings("/login", f.action.?);
    try std.testing.expectEqualStrings("post", f.method);
    try std.testing.expectEqual(@as(usize, 5), f.controls.len);
    try std.testing.expect(f.controls[0].required);
    try std.testing.expect(f.controls[1].checked);
    try std.testing.expectEqual(@as(usize, 2), f.controls[2].options.len);
    try std.testing.expectEqualStrings("dev", f.controls[2].options[0]);
    try std.testing.expectEqualStrings("Viewer", f.controls[2].options[1]);
    try std.testing.expectEqualStrings("Hello", f.controls[3].value.?);
    try std.testing.expect(f.controls[4].disabled);

    // Check compact a11y tree entries.
    var saw_link = false;
    var saw_heading = false;
    var saw_disabled_btn = false;
    for (p.a11y) |n| {
        if (std.mem.eql(u8, n.role, "link") and std.mem.eql(u8, n.name, "Home")) {
            try std.testing.expectEqualStrings("/home", n.href.?);
            saw_link = true;
        }
        if (std.mem.eql(u8, n.role, "heading") and std.mem.eql(u8, n.name, "Welcome")) {
            saw_heading = true;
        }
        if (std.mem.eql(u8, n.role, "button") and std.mem.eql(u8, n.name, "Sign in")) {
            try std.testing.expect(n.disabled);
            saw_disabled_btn = true;
        }
    }
    try std.testing.expect(saw_link and saw_heading and saw_disabled_btn);
}

test "adjacent text separated by ignored end tags fits a linear allocation budget" {
    const alloc = std.testing.allocator;
    const count = 250_000; // One text token and one end tag each, up to the default token limit.
    const pairs = try alloc.alloc([5]u8, count);
    defer alloc.free(pairs);
    @memset(pairs, "x</z>".*);
    const input = std.mem.sliceAsBytes(pairs);

    // Bound the arena even on failure. Copying every prefix would need over 31 GB.
    const memory = try alloc.alloc(u8, 4 * input.len);
    defer alloc.free(memory);
    var fixed = std.heap.FixedBufferAllocator.init(memory);
    var doc = try html.parse(fixed.allocator(), input, .{});
    defer doc.deinit();

    const body = doc.get(doc.body_id);
    try std.testing.expect(body.first_child != html.tree.none);
    try std.testing.expectEqual(body.first_child, body.last_child);
    const node = doc.get(body.first_child);
    try std.testing.expectEqual(.text, node.kind);
    try std.testing.expectEqual(count, node.text.len);
    try std.testing.expect(std.mem.allEqual(u8, node.text, 'x'));
}

test "negative: limits, truncation, and deterministic fuzzing (0 panics, 0 leaks)" {
    const alloc = std.testing.allocator;

    // Input too large.
    try std.testing.expectError(
        error.InputTooLarge,
        html.parse(alloc, "<div>hello</div>", .{ .tokenizer = .{ .max_input_bytes = 4 } }),
    );

    // Max nodes exceeded.
    try std.testing.expectError(
        error.TooManyNodes,
        html.parse(alloc, "<div><p><span>x</span></p></div>", .{ .max_nodes = 3 }),
    );

    // Max depth exceeded.
    try std.testing.expectError(
        error.MaxDepthExceeded,
        html.parse(alloc, "<div><div><div><div>x</div></div></div></div>", .{ .max_depth = 4 }),
    );

    // Max attributes per tag exceeded.
    try std.testing.expectError(
        error.TooManyAttributes,
        html.parse(alloc, "<div a=1 b=2 c=3>", .{ .tokenizer = .{ .max_attrs_per_tag = 2 } }),
    );

    // Truncated inputs.
    const truncated = [_][]const u8{
        "",
        "<",
        "</",
        "<!-- unclosed",
        "<!DOCTYPE",
        "<div attr=\"unclosed",
        "<script>var x = 1;",
        "<title>unclosed",
        "&amp",
        "&#x",
        "&#",
        "<![CDATA[unclosed",
    };
    for (truncated) |inp| {
        var res = try html.parseAndExtract(alloc, inp, .{});
        res.deinit();
    }

    // Deterministic PRNG fuzzing.
    var prng = std.Random.DefaultPrng.init(0x5EED_CAFE_1234);
    const rng = prng.random();
    const alphabet = "<>/=\"'&;#!-[?abcdefghijklmnopqrstuvwxyzAB01234 \n\t]";
    var buf: [256]u8 = undefined;
    for (0..200) |_| {
        const len = rng.intRangeAtMost(usize, 0, buf.len);
        for (0..len) |i| {
            buf[i] = alphabet[rng.intRangeLessThan(usize, 0, alphabet.len)];
        }
        var res = html.parseAndExtract(alloc, buf[0..len], .{ .max_depth = 64, .max_nodes = 512 }) catch continue;
        res.deinit();
    }
}

fn oomParseAndExtract(alloc: std.mem.Allocator) !void {
    const sample =
        "<!doctype html><html><head><title>OOM &amp; Recovery</title>" ++
        "<link rel=\"stylesheet\" href=\"a.css\"></head>" ++
        "<body><p><b><i>Hi</b></i><form action=\"/x\"><input name=\"q\"></form>" ++
        "<script>var a = 1 < 2;</script></body></html>";
    var res = try html.parseAndExtract(alloc, sample, .{});
    res.deinit();
}

test "FailingAllocator OOM sweep (0 panics, 0 leaks)" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomParseAndExtract, .{});
}

fn serializeSubtree(
    doc: *const html.Document,
    id: html.tree.NodeId,
    alloc: std.mem.Allocator,
    out: *std.ArrayListUnmanaged(u8),
) !void {
    const n = doc.get(id);
    switch (n.kind) {
        .text => try out.appendSlice(alloc, n.text),
        .element => {
            try out.append(alloc, '<');
            if (n.namespace == .svg) try out.appendSlice(alloc, "svg:");
            if (n.namespace == .mathml) try out.appendSlice(alloc, "math:");
            try out.appendSlice(alloc, n.tag);
            try out.append(alloc, '>');
            var ch = n.first_child;
            while (ch != html.tree.none) {
                try serializeSubtree(doc, ch, alloc, out);
                ch = doc.get(ch).next_sibling;
            }
            try out.appendSlice(alloc, "</");
            try out.appendSlice(alloc, n.tag);
            try out.append(alloc, '>');
        },
        .document_fragment => {
            var ch = n.first_child;
            while (ch != html.tree.none) {
                try serializeSubtree(doc, ch, alloc, out);
                ch = doc.get(ch).next_sibling;
            }
        },
        else => {},
    }
}

fn serializeBody(doc: *const html.Document, alloc: std.mem.Allocator) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(alloc);
    var ch = doc.get(doc.body_id).first_child;
    while (ch != html.tree.none) {
        try serializeSubtree(doc, ch, alloc, &out);
        ch = doc.get(ch).next_sibling;
    }
    return try out.toOwnedSlice(alloc);
}

test "adoption agency: misnested formatting, block splitting, nested <a>, reconstruction, Noah's Ark" {
    const alloc = std.testing.allocator;

    // 1. Classic misnested formatting: <b><i>1</b>2</i>
    {
        var doc = try html.parse(alloc, "<b><i>1</b>2</i>", .{});
        defer doc.deinit();
        const s = try serializeBody(&doc, alloc);
        defer alloc.free(s);
        try std.testing.expectEqualStrings("<b><i>1</i></b><i>2</i>", s);
    }

    // 2. Block split across formatting tag: <b><p>1</b>2</p>
    {
        var doc = try html.parse(alloc, "<b><p>1</b>2</p>", .{});
        defer doc.deinit();
        const s = try serializeBody(&doc, alloc);
        defer alloc.free(s);
        try std.testing.expectEqualStrings("<b></b><p><b>1</b>2</p>", s);
    }

    // 3. Anchor split across div: <a>1<div>2</a>3</div>
    {
        var doc = try html.parse(alloc, "<a>1<div>2</a>3</div>", .{});
        defer doc.deinit();
        const s = try serializeBody(&doc, alloc);
        defer alloc.free(s);
        try std.testing.expectEqualStrings("<a>1</a><div><a>2</a>3</div>", s);
    }

    // 4. Nested <a> triggers AAA to close outer <a>
    {
        var doc = try html.parse(alloc, "<a>1<a>2</a>3</a>", .{});
        defer doc.deinit();
        const s = try serializeBody(&doc, alloc);
        defer alloc.free(s);
        try std.testing.expectEqualStrings("<a>1</a><a>2</a>3", s);
    }

    // 5. Active formatting reconstruction after block close: <div><b>1</div>2
    {
        var doc = try html.parse(alloc, "<div><b>1</div>2", .{});
        defer doc.deinit();
        const s = try serializeBody(&doc, alloc);
        defer alloc.free(s);
        try std.testing.expectEqualStrings("<div><b>1</b></div><b>2</b>", s);
    }

    // 6. Noah's Ark 3-duplicate limit prevents exponential formatting clone blowup.
    {
        var doc = try html.parse(
            alloc,
            "<p><b class=\"k\"><b class=\"k\"><b class=\"k\"><b class=\"k\"><b class=\"k\">1</p><p>2</p>",
            .{},
        );
        defer doc.deinit();
        var p_seen: usize = 0;
        var second_p: html.tree.NodeId = html.tree.none;
        for (doc.nodes.items, 0..) |n, idx| {
            if (n.kind == .element and std.mem.eql(u8, n.tag, "p")) {
                p_seen += 1;
                if (p_seen == 2) second_p = @intCast(idx);
            }
        }
        try std.testing.expect(second_p != html.tree.none);
        var b_depth: usize = 0;
        var cur = doc.get(second_p).first_child;
        while (cur != html.tree.none and doc.isElement(cur, "b")) {
            b_depth += 1;
            cur = doc.get(cur).first_child;
        }
        try std.testing.expectEqual(@as(usize, 3), b_depth);
    }

    // 7. Bounded AAA outer/inner loops on deeply misnested formatting tags.
    {
        var doc = try html.parse(
            alloc,
            "<b><i><u><s><em><strong><code><small><div>1</b></i></u></s></em></strong></code></small></div>",
            .{},
        );
        defer doc.deinit();
        const txt = try doc.textContent(doc.body_id, alloc);
        defer alloc.free(txt);
        try std.testing.expectEqualStrings("1", txt);
    }
}

test "tables: full insertion modes, implicit wrappers, foster parenting, hidden input, cell markers" {
    const alloc = std.testing.allocator;

    // 1. Full table structure: caption, implicit colgroup for <col>, thead/tbody, implicit tr/td closing.
    {
        const tbl =
            "<table><caption>Cap</caption><col><thead><tr><th>H1<th>H2<tbody><tr><td>A<td>B<tr><td>C</table>";
        var doc = try html.parse(alloc, tbl, .{});
        defer doc.deinit();
        const s = try serializeBody(&doc, alloc);
        defer alloc.free(s);
        try std.testing.expectEqualStrings(
            "<table><caption>Cap</caption><colgroup><col></col></colgroup><thead><tr><th>H1</th><th>H2</th></tr></thead><tbody><tr><td>A</td><td>B</td></tr><tr><td>C</td></tr></tbody></table>",
            s,
        );
    }

    // 2. Foster parenting of text and elements before <table>.
    {
        var doc = try html.parse(alloc, "<table>hello<b>world</b><tr><td>1</td></tr></table>", .{});
        defer doc.deinit();
        const s = try serializeBody(&doc, alloc);
        defer alloc.free(s);
        try std.testing.expectEqualStrings(
            "hello<b>world</b><table><tbody><tr><td>1</td></tr></tbody></table>",
            s,
        );
    }

    // 3. <input type="hidden"> stays inside <table> while <input type="text"> is foster-parented.
    {
        var doc = try html.parse(
            alloc,
            "<table><input type=\"hidden\" name=\"h\"><input type=\"text\" name=\"t\"><tr><td>ok</td></tr></table>",
            .{},
        );
        defer doc.deinit();
        const table_id = doc.findFirst("table").?;
        const before_table = doc.get(table_id).prev_sibling;
        try std.testing.expect(doc.isElement(before_table, "input"));
        try std.testing.expectEqualStrings("text", doc.getAttr(before_table, "type").?);

        const inside_table = doc.get(table_id).first_child;
        try std.testing.expect(doc.isElement(inside_table, "input"));
        try std.testing.expectEqualStrings("hidden", doc.getAttr(inside_table, "type").?);
    }

    // 4. Formatting markers on <td> prevent formatting from leaking into next cell.
    {
        var doc = try html.parse(alloc, "<table><tr><td><b>one<td>two</table>", .{});
        defer doc.deinit();
        const s = try serializeBody(&doc, alloc);
        defer alloc.free(s);
        try std.testing.expectEqualStrings(
            "<table><tbody><tr><td><b>one</b></td><td>two</td></tr></tbody></table>",
            s,
        );
    }
}

test "an html start tag in a template column group cannot change the document element" {
    var doc = try html.parse(std.testing.allocator, "<html a=b><template><col><html b=c><col></template>", .{});
    defer doc.deinit();
    try std.testing.expectEqualStrings("b", doc.getAttr(doc.html_id, "a").?);
    try std.testing.expect(!doc.hasAttr(doc.html_id, "b"));
    const content = doc.templateContent(doc.findFirst("template").?).?;
    const first = doc.get(content).first_child;
    try std.testing.expect(doc.isElementInNs(first, .html, "col"));
    try std.testing.expect(doc.isElementInNs(doc.get(first).next_sibling, .html, "col"));
}

test "image is an alias for a void img in HTML and remains image in SVG" {
    var doc = try html.parse(std.testing.allocator, "<p><image src=x>after<svg><image href='y'/></svg>", .{});
    defer doc.deinit();
    const img = doc.findFirst("img").?;
    try std.testing.expectEqualStrings("x", doc.getAttr(img, "src").?);
    try std.testing.expectEqualStrings("after", doc.get(doc.get(img).next_sibling).text);
    try std.testing.expect(doc.isElementInNs(doc.findFirst("image").?, .svg, "image"));
}

test "long attribute names remain distinct within the configured byte limit" {
    const prefix = "data-" ++ @as([1024]u8, @splat('a'));
    const input = "<p " ++ prefix ++ "x=1 " ++ prefix ++ "y=2>";
    var doc = try html.parse(std.testing.allocator, input, .{});
    defer doc.deinit();
    const p = doc.findFirst("p").?;
    try std.testing.expectEqualStrings("1", doc.getAttr(p, prefix ++ "x").?);
    try std.testing.expectEqualStrings("2", doc.getAttr(p, prefix ++ "y").?);

    var bounded = try html.parse(std.testing.allocator, input, .{ .tokenizer = .{ .max_attr_name_bytes = 8 } });
    defer bounded.deinit();
    try std.testing.expectEqualStrings("1", bounded.getAttr(bounded.findFirst("p").?, "data-aaa").?);
}

test "form options exclude selectedcontent copies and unrelated descendants" {
    var result = try html.parseAndExtract(std.testing.allocator, "<form><select multiple><button><selectedcontent></button>" ++
        "<datalist><option>X</option></datalist><div><option>A</option></div>" ++
        "<optgroup><option value=b>B</select></form>", .{});
    defer result.deinit();
    const options = result.page.forms[0].controls[0].options;
    try std.testing.expectEqual(2, options.len);
    try std.testing.expectEqualStrings("A", options[0]);
    try std.testing.expectEqualStrings("b", options[1]);
}

test "form extraction skips direct select buttons with missing or invalid types" {
    var result = try html.parseAndExtract(std.testing.allocator, "<form><select><button name=picker><selectedcontent></button>" ++
        "<option>A</option><button type=\"\" name=empty></button><button type=other name=invalid></button>" ++
        "<button type=Button name=typed>Other</button><button type=SUBMIT name=submit></button>" ++
        "<button type=ReSeT name=reset></button><div><button name=nested>Nested</button></div>" ++
        "</select><button name=send>Send</button></form>", .{});
    defer result.deinit();
    const controls = result.page.forms[0].controls;
    try std.testing.expectEqual(6, controls.len);
    try std.testing.expectEqualStrings("select", controls[0].tag);
    try std.testing.expectEqualStrings("typed", controls[1].name.?);
    try std.testing.expectEqualStrings("submit", controls[2].name.?);
    try std.testing.expectEqualStrings("reset", controls[3].name.?);
    try std.testing.expectEqualStrings("nested", controls[4].name.?);
    try std.testing.expectEqualStrings("send", controls[5].name.?);
}

test "form controls inside a select are extracted once in tree order" {
    var result = try html.parseAndExtract(std.testing.allocator, "<form><select name=q><selectedcontent></selectedcontent>" ++
        "<div><option value=a><textarea name=note>hello</textarea></option></div>" ++
        "<template><textarea>inert</textarea></template></select>" ++
        "<selectedcontent><textarea name=outside></textarea></selectedcontent><button>Send</button></form>", .{});
    defer result.deinit();
    const controls = result.page.forms[0].controls;
    try std.testing.expectEqual(4, controls.len);
    try std.testing.expectEqualStrings("select", controls[0].tag);
    try std.testing.expectEqualStrings("a", controls[0].options[0]);
    try std.testing.expectEqualStrings("note", controls[1].name.?);
    try std.testing.expectEqualStrings("hello", controls[1].value.?);
    try std.testing.expectEqualStrings("outside", controls[2].name.?);
    try std.testing.expectEqualStrings("button", controls[3].tag);
}

test "template: inert DocumentFragment ownership, table parts, nesting, and extractor isolation" {
    const alloc = std.testing.allocator;

    // 1. Table rows directly inside <template> without implicit <tbody>/<table>.
    {
        var doc = try html.parse(alloc, "<template><tr><td>A</td><td>B</td></tr></template>", .{});
        defer doc.deinit();
        const tmpl_id = doc.findFirst("template").?;
        try std.testing.expectEqual(html.tree.none, doc.get(tmpl_id).first_child);
        const frag_id = doc.templateContent(tmpl_id).?;
        try std.testing.expectEqual(html.tree.NodeKind.document_fragment, doc.get(frag_id).kind);

        var out: std.ArrayListUnmanaged(u8) = .empty;
        defer out.deinit(alloc);
        try serializeSubtree(&doc, frag_id, alloc, &out);
        try std.testing.expectEqualStrings("<tr><td>A</td><td>B</td></tr>", out.items);
    }

    // 2. Direct <td> and <col> inside <template>.
    {
        var doc = try html.parse(alloc, "<template><td>cell</td></template><template><col></template>", .{});
        defer doc.deinit();
        var count: usize = 0;
        for (doc.nodes.items, 0..) |n, idx| {
            if (n.kind == .element and std.mem.eql(u8, n.tag, "template")) {
                const frag = doc.templateContent(@intCast(idx)).?;
                var out: std.ArrayListUnmanaged(u8) = .empty;
                defer out.deinit(alloc);
                try serializeSubtree(&doc, frag, alloc, &out);
                if (count == 0) {
                    try std.testing.expectEqualStrings("<td>cell</td>", out.items);
                } else {
                    try std.testing.expectEqualStrings("<col></col>", out.items);
                }
                count += 1;
            }
        }
        try std.testing.expectEqual(@as(usize, 2), count);
    }

    // 3. Nested <template> and extractor isolation.
    {
        const input =
            "<title>Real Title</title>" ++
            "<template><title>Fake</title><script>evil()</script><a href=\"/hidden\">H</a>" ++
            "<div><template><span>inner</span></template>after</div></template>" ++
            "<a href=\"/real\">R</a>";
        var res = try html.parseAndExtract(alloc, input, .{});
        defer res.deinit();

        try std.testing.expectEqualStrings("Real Title", res.page.title.?);
        try std.testing.expectEqual(@as(usize, 0), res.page.scripts.len);
        try std.testing.expectEqual(@as(usize, 1), res.page.links.len);
        try std.testing.expectEqualStrings("/real", res.page.links[0].href);

        const outer_tmpl = res.doc.findFirst("template").?;
        const outer_frag = res.doc.templateContent(outer_tmpl).?;
        var inner_tmpl: html.tree.NodeId = html.tree.none;
        for (res.doc.nodes.items, 0..) |n, idx| {
            const nid: html.tree.NodeId = @intCast(idx);
            if (nid != outer_tmpl and n.kind == .element and std.mem.eql(u8, n.tag, "template")) {
                inner_tmpl = nid;
            }
        }
        try std.testing.expect(inner_tmpl != html.tree.none);
        try std.testing.expect(outer_frag != html.tree.none);
        const inner_frag = res.doc.templateContent(inner_tmpl).?;
        const inner_txt = try res.doc.textContent(inner_frag, alloc);
        defer alloc.free(inner_txt);
        try std.testing.expectEqualStrings("inner", inner_txt);
    }
}

test "foreign content: SVG & MathML namespaces, case adjustments, integration points, and HTML breakout" {
    const alloc = std.testing.allocator;

    // 1. SVG tag & attribute case adjustment, foreignObject HTML integration point, and <svg><title> isolation.
    {
        const input =
            "<title>Page Title</title>" ++
            "<svg viewbox=\"0 0 100 100\" preserveaspectratio=\"xMidYMid\">" ++
            "<title>SVG Icon</title>" ++
            "<lineargradient><stop/></lineargradient>" ++
            "<fegaussianblur stddeviation=\"2\"/>" ++
            "<foreignobject><div><p>Inside</p></div></foreignobject>" ++
            "</svg>";
        var res = try html.parseAndExtract(alloc, input, .{});
        defer res.deinit();

        try std.testing.expectEqualStrings("Page Title", res.page.title.?);

        const svg_id = res.doc.findFirst("svg").?;
        try std.testing.expectEqual(html.Namespace.svg, res.doc.get(svg_id).namespace);
        try std.testing.expectEqualStrings("0 0 100 100", res.doc.getAttr(svg_id, "viewBox").?);
        try std.testing.expectEqualStrings("xMidYMid", res.doc.getAttr(svg_id, "preserveAspectRatio").?);

        const lg_id = res.doc.findFirst("linearGradient").?;
        try std.testing.expectEqual(html.Namespace.svg, res.doc.get(lg_id).namespace);

        const blur_id = res.doc.findFirst("feGaussianBlur").?;
        try std.testing.expectEqualStrings("2", res.doc.getAttr(blur_id, "stdDeviation").?);

        const fo_id = res.doc.findFirst("foreignObject").?;
        try std.testing.expectEqual(html.Namespace.svg, res.doc.get(fo_id).namespace);
        const div_id = res.doc.findFirst("div").?;
        try std.testing.expectEqual(html.Namespace.html, res.doc.get(div_id).namespace);
        try std.testing.expectEqual(fo_id, res.doc.get(div_id).parent);
    }

    // 2. MathML namespace, definitionURL adjustment, text integration point (<mtext>), and annotation-xml.
    {
        const input =
            "<math><mi>x</mi><mo>=</mo><mn>1</mn>" ++
            "<mtext><b>bold</b></mtext>" ++
            "<annotation-xml encoding=\"text/html\"><p>html-in-math</p></annotation-xml>" ++
            "<csymbol definitionurl=\"http://example.org\">f</csymbol></math>";
        var doc = try html.parse(alloc, input, .{});
        defer doc.deinit();

        const math_id = doc.findFirst("math").?;
        try std.testing.expectEqual(html.Namespace.mathml, doc.get(math_id).namespace);

        const b_id = doc.findFirst("b").?;
        try std.testing.expectEqual(html.Namespace.html, doc.get(b_id).namespace);

        const p_id = doc.findFirst("p").?;
        try std.testing.expectEqual(html.Namespace.html, doc.get(p_id).namespace);

        const csym_id = doc.findFirst("csymbol").?;
        try std.testing.expectEqual(html.Namespace.mathml, doc.get(csym_id).namespace);
        try std.testing.expectEqualStrings("http://example.org", doc.getAttr(csym_id, "definitionURL").?);
    }

    // 3. HTML breakout from SVG (<p> and <font color="red"> break out; plain <font> stays in SVG).
    {
        var doc = try html.parse(alloc, "<svg><g><font>svgfont</font><p>escaped</p></g></svg>", .{});
        defer doc.deinit();
        const svg_id = doc.findFirst("svg").?;
        const font_id = doc.findFirst("font").?;
        const p_id = doc.findFirst("p").?;
        try std.testing.expectEqual(html.Namespace.svg, doc.get(font_id).namespace);
        try std.testing.expectEqual(html.Namespace.html, doc.get(p_id).namespace);
        try std.testing.expectEqual(doc.body_id, doc.get(p_id).parent);
        try std.testing.expectEqual(p_id, doc.get(svg_id).next_sibling);
    }
    {
        var doc = try html.parse(alloc, "<svg><font color=\"red\">out</font></svg>", .{});
        defer doc.deinit();
        const font_id = doc.findFirst("font").?;
        try std.testing.expectEqual(html.Namespace.html, doc.get(font_id).namespace);
        try std.testing.expectEqual(doc.body_id, doc.get(font_id).parent);
    }
}

test "entities: expanded WHATWG named, multi-codepoint, adjacent surrogates, and overflow" {
    const alloc = std.testing.allocator;

    const multi = try html.entities.decodeAlloc(
        alloc,
        "&fjlig; &NotEqualTilde; &ThickSpace; &nvlt; &nvgt; &bne;",
        false,
        1024,
    );
    defer alloc.free(multi);
    try std.testing.expectEqualStrings(
        "fj \u{2242}\u{0338} \u{205F}\u{200A} <\u{20D2} >\u{20D2} =\u{20E5}",
        multi,
    );

    const expanded = try html.entities.decodeAlloc(
        alloc,
        "&Implies; &iff; &mapsto; &checkmark; &frac13; &Copf; &hbar;",
        false,
        1024,
    );
    defer alloc.free(expanded);
    try std.testing.expectEqualStrings(
        "\u{21D2} \u{21D4} \u{21A6} \u{2713} \u{2153} \u{2102} \u{210F}",
        expanded,
    );

    const surrogates = try html.entities.decodeAlloc(
        alloc,
        "&#xD83D;&#xDE00; &#55296;&#57343; &#999999999999999999999; &#xFFFFFFFFFFFFFFFF;",
        false,
        1024,
    );
    defer alloc.free(surrogates);
    try std.testing.expectEqualStrings(
        "\u{FFFD}\u{FFFD} \u{FFFD}\u{FFFD} \u{FFFD} \u{FFFD}",
        surrogates,
    );
}

fn oomFullHtml5Features(alloc: std.mem.Allocator) !void {
    const sample =
        "<!doctype html><html><head><title>Full &fjlig; &Implies;</title></head><body>" ++
        "<b><i>1</b>2</i><b><p>a</b>b</p>" ++
        "<table>foster<b>x</b><caption>C</caption><col><tr><td>1<td>2</table>" ++
        "<template><tr><td>t</td></tr><template><span>n</span></template></template>" ++
        "<svg viewbox=\"0 0 10 10\"><lineargradient/><foreignobject><div>h</div></foreignobject><p>br</p></svg>" ++
        "<math><mtext><b>m</b></mtext><csymbol definitionurl=\"u\">f</csymbol></math>" ++
        "</body></html>";
    var res = try html.parseAndExtract(alloc, sample, .{});
    res.deinit();
}

test "FailingAllocator OOM sweep: AAA, tables, foster parenting, templates, foreign content" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomFullHtml5Features, .{});
}

test "a line feed right after pre, listing and textarea starts is dropped" {
    for ([_][3][]const u8{
        .{ "<pre>\n\na</pre>", "pre", "\na" },
        .{ "<listing>\na</listing>", "listing", "a" },
        .{ "<textarea>\r\n\na</textarea>", "textarea", "\na" },
        .{ "<textarea>&#10;a</textarea>", "textarea", "a" },
        .{ "<textarea> \na</textarea>", "textarea", " \na" },
        .{ "<pre><b>\na</b></pre>", "b", "\na" },
        .{ "<div>\na</div>", "div", "\na" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var doc = try html.parse(std.testing.allocator, case[0], .{});
        defer doc.deinit();
        const id = for (doc.nodes.items, 0..) |n, i| {
            if (std.mem.eql(u8, n.tag, case[1])) break i;
        } else return error.TestUnexpectedResult;
        try std.testing.expectEqualStrings(case[2], doc.nodes.items[doc.nodes.items[id].first_child].text);
    }
}

test "a page with a frameset has no body" {
    const a = std.testing.allocator;
    for ([_][2][]const u8{
        .{ "<frameset><frame></frameset>", "<html><head></head><frameset><frame></frameset></html>" },
        .{ "<head></head><frameset><frameset></frameset></frameset><body><p>x", "<html><head></head><frameset><frameset></frameset></frameset></html>" },
        .{ "<frameset>", "<html><head></head><frameset></frameset></html>" },
    }) |case| {
        var doc = try html.parse(a, case[0], .{});
        defer doc.deinit();
        const out = try html.serializeInnerHtml(a, &doc, doc.root, .{});
        defer a.free(out);
        try std.testing.expectEqualStrings(case[1], out);
        try std.testing.expect(doc.isElement(doc.body_id, "frameset"));
    }
}
