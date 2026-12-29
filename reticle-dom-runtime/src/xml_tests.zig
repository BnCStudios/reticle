const std = @import("std");
const rt = @import("dom_runtime");

const testing = std.testing;
const xhtml = "http://www.w3.org/1999/xhtml";

fn load(text: []const u8) !rt.Dom {
    return rt.Dom.loadXml(testing.allocator, text, .xhtml, .{ .max_nodes = 400, .max_depth = 40 });
}

fn expectXml(doc: *const rt.Dom, id: rt.NodeId, is_inside: bool, expected: []const u8) !void {
    const text = try rt.xml_markup.write(doc, testing.allocator, id, is_inside);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings(expected, text);
}

test "a document from XML is written as it was" {
    const cases = [_][]const u8{
        "<a xmlns=\"u\"><b xmlns=\"\"/></a>",
        "<!DOCTYPE a PUBLIC \"p\" \"s\"><a b=\"&lt;&quot;&#10;&amp;\">&lt;&amp;&gt;\"</a>",
        "<!DOCTYPE a SYSTEM 's\"'><a/>",
        "<?t d?><!--c--><a><![CDATA[<z>]]>&amp;<?t ?></a><!--e-->",
        "<p:a xmlns:p=\"u\" p:b=\"1\"><c/><p:C/></p:a>",
        "<a xmlns:p=\"u\" xmlns:q=\"u\"><q:b p:c=\"1\" q:d=\"2\"/></a>",
        "<p:a xmlns:p=\"u\"><p:a xmlns:p=\"v\"><q:a xmlns:q=\"u\"/></p:a><p:b/></p:a>",
        "<html xmlns=\"" ++ xhtml ++ "\"><head></head><body><br /><p></p><p><p>1</p></p><template><i>2</i></template></body></html>",
        "<a xml:lang=\"en\"/>",
    };
    for (cases) |case| {
        var doc = try load(case);
        defer doc.deinit();
        try expectXml(&doc, doc.root, false, case);
        try testing.expectEqual(.xhtml, doc.typeOf(doc.root));
    }
}

test "names that script made get the declarations that they need" {
    var doc = try load("<a/>");
    defer doc.deinit();
    const top = try doc.createElementNs("u", "q:a");
    try doc.setAttributeNs(top, "v", "r:s", "1");
    try doc.setAttributeNs(top, "w", "t", "2");
    try doc.setAttributeNs(top, null, "plain", "3");
    try doc.appendChild(top, try doc.createElementNs("u", "q:b"));
    try doc.appendChild(top, try doc.createElementNs("w", "q:c"));
    try doc.appendChild(top, try doc.createElementNs("x", "d"));
    try doc.appendChild(top, try doc.createCdataSection("z"));
    try expectXml(&doc, top, false, "<q:a xmlns:q=\"u\" xmlns:r=\"v\" r:s=\"1\" xmlns:ns1=\"w\" ns1:t=\"2\" plain=\"3\"><q:b/><ns1:c/><d xmlns=\"x\"/><![CDATA[z]]></q:a>");
    try expectXml(&doc, doc.get(top).?.last_child, true, "");

    const div = try doc.createElement("div");
    try doc.setAttribute(div, "a", "\t<&>\r");
    try doc.appendChild(div, try doc.createElement("br"));
    try expectXml(&doc, div, false, "<div xmlns=\"" ++ xhtml ++ "\" a=\"&#9;&lt;&amp;&gt;&#13;\"><br /></div>");
    try expectXml(&doc, div, true, "<br xmlns=\"" ++ xhtml ++ "\" />");
}

test "prefixes that mean something else by now are not used" {
    var doc = try load("<a/>");
    defer doc.deinit();
    const top = try doc.createElementNs("u", "p:a");
    const middle = try doc.createElementNs("v", "p:b");
    const inner = try doc.createElementNs("u", "p:c");
    try doc.appendChild(top, middle);
    try doc.appendChild(middle, inner);
    try doc.setAttributeNs(inner, "v", "p:d", "1");
    try expectXml(&doc, top, false, "<p:a xmlns:p=\"u\"><p:b xmlns:p=\"v\"><p:c xmlns:p=\"u\" xmlns:ns1=\"v\" ns1:d=\"1\"/></p:b></p:a>");
}

test "a text of XML can only be so long" {
    var doc = try load("<a/>");
    defer doc.deinit();
    const top = try doc.createElement("a");
    const uri = try testing.allocator.alloc(u8, 1 << 20);
    defer testing.allocator.free(uri);
    @memset(uri, 'u');
    for (0..20) |_| try doc.appendChild(top, try doc.createElementNs(uri, "b"));
    var passed: usize = 0;
    try testing.expectError(error.OutputTooLarge, rt.xml_markup.writeCounted(&doc, testing.allocator, top, false, &passed));
    try testing.expect(passed > 15 << 20);

    // A text that is short although long namespaces were compared for it.
    const outer = try doc.createElementNs(uri, "p:a");
    for (0..5) |_| try doc.appendChild(outer, try doc.createElementNs(uri, "p:b"));
    passed = 0;
    const text = try rt.xml_markup.writeCounted(&doc, testing.allocator, outer, false, &passed);
    defer testing.allocator.free(text);
    try testing.expect(text.len < 2 << 20 and passed > 6 << 20);
}

test "the parts of a page of XHTML are found" {
    var doc = try load("<h:html xmlns:h='" ++ xhtml ++ "'><h:head><h:template><h:p id='in'/></h:template></h:head><h:body><h:script/><script/></h:body></h:html>");
    defer doc.deinit();
    try testing.expectEqual(doc.html_id, doc.get(doc.root).?.first_child);
    try testing.expectEqual(doc.head_id, doc.get(doc.html_id).?.first_child);
    try testing.expectEqual(doc.body_id, doc.get(doc.html_id).?.last_child);
    try testing.expect(!rt.names.foldsCase(doc.get(doc.html_id).?));
    const script = doc.get(doc.get(doc.body_id).?.first_child).?;
    try testing.expect(script.script.is_parsed);
    try testing.expect(!rt.scripts.isScript(doc.get(script.next_sibling).?));
    const template = doc.get(doc.get(doc.head_id).?.first_child).?;
    try testing.expectEqual(rt.none, template.first_child);
    const inner = doc.get(template.content).?.first_child;
    try testing.expect(doc.isInert(inner) and doc.typeOf(doc.documentOf(inner)) == .xhtml);
    try testing.expectEqual(null, doc.getElementById("in"));

    var other = try load("<page/>");
    defer other.deinit();
    try testing.expectEqual(rt.none, other.html_id);
}

test "a page that is not well-formed shows why, and an empty one shows nothing" {
    var doc = try load("<html xmlns='" ++ xhtml ++ "'><body>1</html>");
    defer doc.deinit();
    const box = doc.get(doc.get(doc.html_id).?.first_child).?;
    try testing.expectEqualStrings("parsererror", box.tag);
    try testing.expect(doc.body_id != rt.none);
    var empty = try load("");
    defer empty.deinit();
    try testing.expectEqual(rt.none, empty.get(empty.root).?.first_child);
}

test "the limits of a document are for XML too" {
    const many = "<a>" ++ comptime times("<b/>", 400) ++ "</a>";
    try testing.expectError(error.NodeLimitExceeded, load(many));
    const wide = "<a" ++ comptime blk: {
        @setEvalBranchQuota(100_000);
        var text: []const u8 = "";
        for (0..65) |i| text = text ++ std.fmt.comptimePrint(" a{d}=''", .{i});
        break :blk text;
    } ++ "/>";
    try testing.expectError(error.AttrLimitExceeded, load(wide));
    try testing.expectError(error.InputTooLarge, rt.Dom.loadXml(testing.allocator, "<abc/>", .xml, .{ .max_html_bytes = 5 }));
    // What entities and default attributes stand for counts, not how they are written.
    const long = comptime times("x", 1000);
    for ([_][]const u8{
        "<!DOCTYPE a [<!ENTITY e '" ++ long ++ "'>]><a><b>&e;&e;&e;</b><b>&e;&e;&e;</b></a>",
        "<!DOCTYPE a [<!ATTLIST b c CDATA '" ++ long ++ "'>]><a>" ++ comptime times("<b/>", 6) ++ "</a>",
        "<a xmlns:p='" ++ long ++ "'>" ++ comptime times("<p:b/>", 6) ++ "</a>",
    }) |text| {
        try testing.expectError(error.TextLimitExceeded, rt.Dom.loadXml(testing.allocator, text, .xml, .{ .max_text_bytes = 5000 }));
        var fits = try rt.Dom.loadXml(testing.allocator, text, .xml, .{ .max_text_bytes = 9000 });
        fits.deinit();
    }
    // As in Chrome, a document that is too deep is one that is not well-formed.
    var deep = try load(comptime times("<a>", 60) ++ times("</a>", 60));
    defer deep.deinit();
    try testing.expectEqualStrings("parsererror", deep.get(deep.get(deep.get(deep.root).?.first_child).?.first_child).?.tag);
    var last = deep.get(deep.root).?.first_child;
    var levels: usize = 1;
    while (deep.get(last).?.last_child != rt.none) : (levels += 1) last = deep.get(last).?.last_child;
    try testing.expect(levels > 20 and levels <= deep.limits.max_depth);
}

fn times(comptime text: []const u8, comptime count: usize) []const u8 {
    comptime var out: []const u8 = "";
    inline for (0..count) |_| out = out ++ text;
    return out;
}

test "a part of a document is read where it goes" {
    var doc = try load("<p:a xmlns:p='u' xmlns='v'><b xmlns:q='w'/></p:a>");
    defer doc.deinit();
    const b = doc.get(doc.get(doc.root).?.first_child).?.first_child;
    const made = (try doc.parseXmlFragment(b, "1<c/><p:d/><q:e><![CDATA[2]]></q:e>")).?;
    try expectXml(&doc, made, true, "1<c xmlns=\"v\"/><p:d xmlns:p=\"u\"/><q:e xmlns:q=\"w\"><![CDATA[2]]></q:e>");
    const count = doc.nodes.count;
    for ([_][]const u8{ "<c>", "</b><b>", "<x:c/>", "&nbsp;", "<!DOCTYPE a>" }) |wrong| try testing.expectEqual(null, try doc.parseXmlFragment(b, wrong));
    try testing.expectEqual(count, doc.nodes.count);
    try testing.expectError(error.NodeLimitExceeded, doc.parseXmlFragment(b, comptime times("<b/>", 399)));
    try testing.expectEqual(count, doc.nodes.count);
}

test "without memory nothing of a document of XML is left" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            const text = "<!DOCTYPE html SYSTEM 's'><html xmlns='" ++ xhtml ++ "' xmlns:p='u' p:a='1'><template><p:b/></template><?t d?>1<![CDATA[2]]><!--3--></html>";
            var doc = try rt.Dom.loadXml(allocator, text, .xhtml, .{});
            defer doc.deinit();
            const other = try doc.createDocument(.{ .type = .xml });
            try rt.xml_documents.parseInto(&doc, other, "<a><b>");
            _ = try doc.parseXmlFragment(doc.html_id, "<c style='d'/>");
            for ([_]rt.NodeId{ doc.root, other }) |id| allocator.free(try rt.xml_markup.write(&doc, allocator, id, false));
        }
    }.run, .{});
}

test "a new document of XML and its copies keep what the server said" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<p>", .{});
    defer doc.deinit();
    const made = (try rt.xml_documents.parseNew(&doc, .{ .type = .xml, .mime = "application/a+xml", .url = "https://site.example/a#b" }, "<a>1</a>")).?;
    for ([_]rt.NodeId{ made, try doc.cloneNode(made, true) }) |id| {
        try testing.expectEqualStrings("application/a+xml", rt.documents.mimeOf(&doc, id));
        try testing.expectEqualStrings("https://site.example/a#b", doc.factsOf(id).?.url);
        try expectXml(&doc, id, false, "<a>1</a>");
    }
    try testing.expectEqualStrings("text/html", rt.documents.mimeOf(&doc, doc.root));
}

test "text that is not well-formed makes no new document" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<p>", .{});
    defer doc.deinit();
    for ([_][]const u8{ "", " ", "<a>", "a", "<a/><b/>", "<a>&u;</a>", " <?xml version='1.0'?><a/>" }) |text| {
        const before = doc.nodes.made;
        try testing.expectEqual(null, try rt.xml_documents.parseNew(&doc, .{ .type = .xml }, text));
        try testing.expectEqual(before, doc.nodes.made);
    }
}

test "the names and addresses of documents are within the limit of texts" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<p>", .{ .max_text_bytes = 5000 });
    defer doc.deinit();
    const long: [1000]u8 = @splat('x');
    for (0..5) |_| {
        _ = doc.createDocument(.{ .type = .xml, .mime = &long, .url = &long }) catch |err| {
            try testing.expectEqual(error.TextLimitExceeded, err);
            break;
        };
    } else return error.TestUnexpectedResult;
}
