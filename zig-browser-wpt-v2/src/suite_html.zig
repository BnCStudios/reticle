//! WPT-derived HTML5 Parsing & Tree Construction conformance suite.

const std = @import("std");
const html = @import("html_v2");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const expect = runner.expect;
const expectEq = runner.expectEq;
const expectStr = runner.expectStr;

fn countTag(doc: *const html.Document, tag: []const u8) usize {
    var n: usize = 0;
    for (doc.nodes.items) |node| {
        if (node.kind == .element and std.mem.eql(u8, node.tag, tag)) n += 1;
    }
    return n;
}

fn findFirstTag(doc: *const html.Document, tag: []const u8) ?html.tree.NodeId {
    for (doc.nodes.items, 0..) |node, i| {
        if (node.kind == .element and std.mem.eql(u8, node.tag, tag)) return @intCast(i);
    }
    return null;
}

fn childElementCount(doc: *const html.Document, parent_id: html.tree.NodeId) usize {
    var n: usize = 0;
    var cur = doc.nodes.items[parent_id].first_child;
    while (cur != html.tree.none) : (cur = doc.nodes.items[cur].next_sibling) {
        if (doc.nodes.items[cur].kind == .element) n += 1;
    }
    return n;
}

fn testImplicitHtmlHeadBody(allocator: std.mem.Allocator) !void {
    var doc = try html.parse(allocator, "<title>Hi</title><p>Hello", .{});
    defer doc.deinit();

    try expect(doc.html_id != html.tree.none);
    try expect(doc.head_id != html.tree.none);
    try expect(doc.body_id != html.tree.none);
    const title_id = findFirstTag(&doc, "title") orelse return error.MissingTitle;
    try expectEq(html.tree.NodeId, doc.head_id, doc.nodes.items[title_id].parent);
    const p_id = findFirstTag(&doc, "p") orelse return error.MissingParagraph;
    try expectEq(html.tree.NodeId, doc.body_id, doc.nodes.items[p_id].parent);
}

fn testMalformedNestingPAutoClose(allocator: std.mem.Allocator) !void {
    var doc = try html.parse(allocator, "<p>First<div>Block</div><p>Second<p>Third", .{});
    defer doc.deinit();

    try expectEq(usize, 3, countTag(&doc, "p"));
    try expectEq(usize, 1, countTag(&doc, "div"));
    const div_id = findFirstTag(&doc, "div").?;
    try expectEq(html.tree.NodeId, doc.body_id, doc.nodes.items[div_id].parent);
}

fn testListAndTableAutoClose(allocator: std.mem.Allocator) !void {
    var doc = try html.parse(allocator, "<ul><li>A<li>B<li>C</ul><table><tr><td>1<td>2<tr><td>3</table>", .{});
    defer doc.deinit();

    const ul_id = findFirstTag(&doc, "ul").?;
    try expectEq(usize, 3, childElementCount(&doc, ul_id));
    try expectEq(usize, 2, countTag(&doc, "tr"));
    try expectEq(usize, 3, countTag(&doc, "td"));
}

fn testVoidElementsNeverPush(allocator: std.mem.Allocator) !void {
    var doc = try html.parse(allocator, "<div><meta charset=utf-8><br><hr><img src=a.png><input type=text><p>After</p></div>", .{});
    defer doc.deinit();

    const div_id = findFirstTag(&doc, "div").?;
    const br_id = findFirstTag(&doc, "br").?;
    const p_id = findFirstTag(&doc, "p").?;
    try expectEq(html.tree.NodeId, html.tree.none, doc.nodes.items[br_id].first_child);
    try expectEq(html.tree.NodeId, div_id, doc.nodes.items[p_id].parent);
}

fn testTemplateElementParsing(allocator: std.mem.Allocator) !void {
    var doc = try html.parse(allocator, "<body><template id=\"tpl\"><div class=\"card\"><span>Item</span></div></template><p>Live</p></body>", .{});
    defer doc.deinit();

    const tpl_id = findFirstTag(&doc, "template") orelse return error.MissingTemplate;
    const frag_id = doc.nodes.items[tpl_id].template_content;
    try expect(frag_id != html.tree.none);
    try expectEq(html.tree.NodeKind, .document_fragment, doc.nodes.items[frag_id].kind);
    // Inert template content lives under its DocumentFragment, not as direct children of <template>.
    try expectEq(html.tree.NodeId, html.tree.none, doc.nodes.items[tpl_id].first_child);
    const div_id = findFirstTag(&doc, "div") orelse return error.MissingDiv;
    try expectEq(html.tree.NodeId, frag_id, doc.nodes.items[div_id].parent);
    const p_id = findFirstTag(&doc, "p") orelse return error.MissingP;
    try expectEq(html.tree.NodeId, doc.body_id, doc.nodes.items[p_id].parent);
}

fn testForeignContentSvgAndMath(allocator: std.mem.Allocator) !void {
    const src =
        \\<div>
        \\  <svg viewBox="0 0 20 20"><circle cx="10" cy="10" r="8"/><rect x="1" y="1" width="4" height="4"/></svg>
        \\  <math><mrow><mi>x</mi><mo>+</mo><mn>1</mn></mrow></math>
        \\</div>
    ;
    var doc = try html.parse(allocator, src, .{});
    defer doc.deinit();

    const svg_id = findFirstTag(&doc, "svg") orelse return error.MissingSvg;
    const circle_id = findFirstTag(&doc, "circle") orelse return error.MissingCircle;
    const rect_id = findFirstTag(&doc, "rect") orelse return error.MissingRect;
    try expectEq(html.Namespace, .svg, doc.nodes.items[svg_id].namespace);
    try expectEq(html.Namespace, .svg, doc.nodes.items[circle_id].namespace);
    try expectEq(html.tree.NodeId, svg_id, doc.nodes.items[circle_id].parent);
    try expectEq(html.tree.NodeId, svg_id, doc.nodes.items[rect_id].parent);

    const math_id = findFirstTag(&doc, "math") orelse return error.MissingMath;
    const mrow_id = findFirstTag(&doc, "mrow") orelse return error.MissingMrow;
    try expectEq(html.Namespace, .mathml, doc.nodes.items[math_id].namespace);
    try expectEq(html.Namespace, .mathml, doc.nodes.items[mrow_id].namespace);
    try expectEq(html.tree.NodeId, math_id, doc.nodes.items[mrow_id].parent);
}

fn testHtml5Entities(allocator: std.mem.Allocator) !void {
    const decoded = try html.entities.decodeAlloc(
        allocator,
        "&amp; &lt; &gt; &quot; &copy; &#65; &#x42; &#x20AC; &#128;",
        false,
        4096,
    );
    defer allocator.free(decoded);
    try expectStr("& < > \" \u{00A9} A B \u{20AC} \u{20AC}", decoded);
}

fn testCommentsRawtextRcdataAndDuplicateAttrs(allocator: std.mem.Allocator) !void {
    const src =
        \\<!-- normal comment --><?bogus comment?>
        \\<style>.a { content: "<b>not a tag</b>"; }</style>
        \\<script>if (a < b && c > d) { const s = "</p>"; }</script>
        \\<textarea><span>literal &amp; text</span></textarea>
        \\<div ID="first" id="second" data-x=val></div>
    ;
    var doc = try html.parse(allocator, src, .{});
    defer doc.deinit();

    const div_id = findFirstTag(&doc, "div").?;
    const id_val = doc.getAttr(div_id, "id") orelse return error.MissingIdAttr;
    try expectStr("first", id_val);

    try expectEq(usize, 0, countTag(&doc, "p"));
    try expectEq(usize, 0, countTag(&doc, "span"));
    const ta_id = findFirstTag(&doc, "textarea").?;
    const ta_text = try doc.textContent(ta_id, allocator);
    defer allocator.free(ta_text);
    try expect(std.mem.indexOf(u8, ta_text, "literal & text") != null);
}

fn testAdoptionAgencyMisnestedFormatting(allocator: std.mem.Allocator) !void {
    var doc = try html.parse(allocator, "<p><b>1<i>2</b>3</i></p>", .{});
    defer doc.deinit();

    try expectEq(usize, 2, countTag(&doc, "i"));
}

fn testAttrQuotingAndBooleanAttrs(allocator: std.mem.Allocator) !void {
    const src =
        \\<input type="checkbox" name='opt-1' value=yes disabled checked data-empty="">
    ;
    var doc = try html.parse(allocator, src, .{});
    defer doc.deinit();

    const inp = findFirstTag(&doc, "input") orelse return error.MissingInput;
    try expectStr("checkbox", doc.getAttr(inp, "type") orelse return error.MissingType);
    try expectStr("opt-1", doc.getAttr(inp, "name") orelse return error.MissingName);
    try expectStr("yes", doc.getAttr(inp, "value") orelse return error.MissingValue);
    try expectStr("", doc.getAttr(inp, "disabled") orelse return error.MissingDisabled);
    try expectStr("", doc.getAttr(inp, "checked") orelse return error.MissingChecked);
    try expectStr("", doc.getAttr(inp, "data-empty") orelse return error.MissingDataEmpty);
}

fn testDoctypeAndHeadingSelfClosingVoid(allocator: std.mem.Allocator) !void {
    const src =
        \\<!DOCTYPE html>
        \\<html><body>
        \\  <h1>Title</h1><hr/><p>Line 1<br/>Line 2</p>
        \\  <dl><dt>Term<dd>Def 1<dt>Term 2<dd>Def 2</dl>
        \\</body></html>
    ;
    var doc = try html.parse(allocator, src, .{});
    defer doc.deinit();

    const h1 = findFirstTag(&doc, "h1") orelse return error.MissingH1;
    const hr = findFirstTag(&doc, "hr") orelse return error.MissingHr;
    const p = findFirstTag(&doc, "p") orelse return error.MissingP;
    try expectEq(html.tree.NodeId, doc.body_id, doc.nodes.items[h1].parent);
    try expectEq(html.tree.NodeId, doc.body_id, doc.nodes.items[hr].parent);
    try expectEq(html.tree.NodeId, doc.body_id, doc.nodes.items[p].parent);
    try expectEq(usize, 2, countTag(&doc, "dt"));
    try expectEq(usize, 2, countTag(&doc, "dd"));
}

fn testEntityEdgeCasesAndNumericBounds(allocator: std.mem.Allocator) !void {
    const decoded = try html.entities.decodeAlloc(
        allocator,
        "&unknownEntity; &#0; &#x1F680; &amp",
        false,
        4096,
    );
    defer allocator.free(decoded);

    try expect(std.mem.indexOf(u8, decoded, "&unknownEntity;") != null);
    try expect(std.mem.indexOf(u8, decoded, "\u{FFFD}") != null);
    try expect(std.mem.indexOf(u8, decoded, "\u{1F680}") != null);
}

fn testAaaNestedFormattingAndFurthestBlock(allocator: std.mem.Allocator) !void {
    // WHATWG 13.2.6.4 Adoption Agency with furthest block (no enclosing <p>): <a><div>1</a>2</div>
    var doc = try html.parse(allocator, "<a><div>1</a>2</div>", .{});
    defer doc.deinit();

    try expectEq(usize, 2, countTag(&doc, "a"));
    try expectEq(usize, 1, countTag(&doc, "div"));

    const div_id = findFirstTag(&doc, "div") orelse return error.MissingDiv;
    // <div> must be reparented out of the initial <a> directly under <body>.
    try expectEq(html.tree.NodeId, doc.body_id, doc.nodes.items[div_id].parent);

    // Find the reconstructed <a> inside <div> and verify it wraps only "1", with "2" outside it.
    var inner_a: ?html.tree.NodeId = null;
    for (doc.nodes.items, 0..) |node, i| {
        if (node.kind == .element and std.mem.eql(u8, node.tag, "a") and node.parent == div_id) {
            inner_a = @intCast(i);
            break;
        }
    }
    const reconstructed_a = inner_a orelse return error.MissingReconstructedAnchor;
    const a_text = try doc.textContent(reconstructed_a, allocator);
    defer allocator.free(a_text);
    try expectStr("1", a_text);

    const div_text = try doc.textContent(div_id, allocator);
    defer allocator.free(div_text);
    try expectStr("12", div_text);
}

fn testTableFosterParenting(allocator: std.mem.Allocator) !void {
    // Stray <div> inside <table><tr> must be foster-parented before <table>.
    var doc = try html.parse(allocator, "<body><table><div>fostered</div><tr><td>cell</td></tr></table></body>", .{});
    defer doc.deinit();

    const table_id = findFirstTag(&doc, "table") orelse return error.MissingTable;
    const div_id = findFirstTag(&doc, "div") orelse return error.MissingDiv;
    try expectEq(html.tree.NodeId, doc.body_id, doc.nodes.items[div_id].parent);
    try expectEq(html.tree.NodeId, table_id, doc.nodes.items[div_id].next_sibling);
}

fn testTableImplicitTbodyAndSections(allocator: std.mem.Allocator) !void {
    var doc = try html.parse(
        allocator,
        "<table><thead><tr><th>H</th></tr><tbody><tr><td>B1</td></tr><tfoot><tr><td>F1</td></tr></table>",
        .{},
    );
    defer doc.deinit();

    const table_id = findFirstTag(&doc, "table") orelse return error.MissingTable;
    const thead_id = findFirstTag(&doc, "thead") orelse return error.MissingThead;
    const tbody_id = findFirstTag(&doc, "tbody") orelse return error.MissingTbody;
    const tfoot_id = findFirstTag(&doc, "tfoot") orelse return error.MissingTfoot;
    try expectEq(html.tree.NodeId, table_id, doc.nodes.items[thead_id].parent);
    try expectEq(html.tree.NodeId, table_id, doc.nodes.items[tbody_id].parent);
    try expectEq(html.tree.NodeId, table_id, doc.nodes.items[tfoot_id].parent);

    // Implicit <tbody> synthesis when <tr> appears directly inside <table>.
    var doc2 = try html.parse(allocator, "<table><tr><td>X</td></tr></table>", .{});
    defer doc2.deinit();
    try expectEq(usize, 1, countTag(&doc2, "tbody"));
}

fn testTemplateInertExtractionIsolation(allocator: std.mem.Allocator) !void {
    var parsed = try html.parseAndExtract(
        allocator,
        "<!doctype html><html><body><a href=\"/live\">Live</a><template><a href=\"/inert\">Inert</a><script>bad()</script></template></body></html>",
        .{},
    );
    defer parsed.deinit();

    // Only the live link outside <template> is extracted; inert template content stays isolated.
    try expectEq(usize, 1, parsed.page.links.len);
    try expectStr("/live", parsed.page.links[0].href);
    try expectEq(usize, 0, parsed.page.scripts.len);
}

fn testForeignSvgCaseAdjustmentAndHtmlBreakout(allocator: std.mem.Allocator) !void {
    var doc = try html.parse(
        allocator,
        "<div><svg viewbox=\"0 0 10 10\"><lineargradient id=\"g\"></lineargradient><p>breakout</p></svg></div>",
        .{},
    );
    defer doc.deinit();

    const svg_id = findFirstTag(&doc, "svg") orelse return error.MissingSvg;
    const grad_id = findFirstTag(&doc, "linearGradient") orelse return error.MissingLinearGradient;
    try expectEq(html.Namespace, .svg, doc.nodes.items[grad_id].namespace);
    try expectStr("0 0 10 10", doc.getAttr(svg_id, "viewBox") orelse return error.MissingViewBox);

    // HTML breakout tag <p> closes <svg> and lands in the HTML namespace under <div>.
    const div_id = findFirstTag(&doc, "div") orelse return error.MissingDiv;
    const p_id = findFirstTag(&doc, "p") orelse return error.MissingP;
    try expectEq(html.Namespace, .html, doc.nodes.items[p_id].namespace);
    try expectEq(html.tree.NodeId, div_id, doc.nodes.items[p_id].parent);
}

fn testExpandedWhatwgNamedEntities(allocator: std.mem.Allocator) !void {
    const decoded = try html.entities.decodeAlloc(
        allocator,
        "&mdash;&hellip;&rarr;&larr;&times;&divide;&plusmn;&infin;",
        false,
        4096,
    );
    defer allocator.free(decoded);
    try expectStr("\u{2014}\u{2026}\u{2192}\u{2190}\u{00D7}\u{00F7}\u{00B1}\u{221E}", decoded);
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .html5,
        .id = "html5/implicit-structure",
        .upstream_path = "wpt/html/syntax/parsing/implicit-html-head-body.html",
        .source_suite = .wpt,
        .name = "Implicit html/head/body synthesis",
        .run_fn = testImplicitHtmlHeadBody,
    },
    .{
        .subsystem = .html5,
        .id = "html5/malformed-p-autoclose",
        .upstream_path = "wpt/html/syntax/parsing/p-autoclose-by-block.html",
        .source_suite = .wpt,
        .name = "Block element implicitly closes open <p>",
        .run_fn = testMalformedNestingPAutoClose,
    },
    .{
        .subsystem = .html5,
        .id = "html5/list-table-autoclose",
        .upstream_path = "wpt/html/syntax/parsing/list-and-table-implicit-end-tags.html",
        .source_suite = .wpt,
        .name = "Implicit <li>, <tr>, <td> auto-closing",
        .run_fn = testListAndTableAutoClose,
    },
    .{
        .subsystem = .html5,
        .id = "html5/void-elements",
        .upstream_path = "wpt/html/syntax/parsing/void-elements.html",
        .source_suite = .wpt,
        .name = "Void elements (<meta>, <br>, <hr>, <img>, <input>) never push onto open stack",
        .run_fn = testVoidElementsNeverPush,
    },
    .{
        .subsystem = .html5,
        .id = "html5/template-element",
        .upstream_path = "wpt/html/semantics/scripting-1/the-template-element/template-element/template-content.html",
        .source_suite = .wpt,
        .name = "<template> owns inert DocumentFragment without leaking siblings",
        .run_fn = testTemplateElementParsing,
    },
    .{
        .subsystem = .html5,
        .id = "html5/foreign-content-svg-mathml",
        .upstream_path = "wpt/html/syntax/parsing/foreign-content-svg-mathml.html",
        .source_suite = .wpt,
        .name = "Inline <svg> and <math> foreign content namespace and tree structure",
        .run_fn = testForeignContentSvgAndMath,
    },
    .{
        .subsystem = .html5,
        .id = "html5/entities-decode",
        .upstream_path = "wpt/html/syntax/parsing/named-character-references.html",
        .source_suite = .wpt,
        .name = "Named, decimal, hex, and Windows-1252 remapped HTML5 entities",
        .run_fn = testHtml5Entities,
    },
    .{
        .subsystem = .html5,
        .id = "html5/comments-rawtext-rcdata-attrs",
        .upstream_path = "wpt/html/syntax/parsing/rawtext-rcdata-duplicate-attrs.html",
        .source_suite = .wpt,
        .name = "Comments, RAWTEXT, RCDATA, and first-wins duplicate attributes",
        .run_fn = testCommentsRawtextRcdataAndDuplicateAttrs,
    },
    .{
        .subsystem = .html5,
        .id = "html5/adoption-agency-reopen",
        .upstream_path = "wpt/html/syntax/parsing/adoption-agency-misnested-formatting.html",
        .source_suite = .wpt,
        .name = "Adoption agency clones misnested formatting elements (<b>1<i>2</b>3</i>)",
        .run_fn = testAdoptionAgencyMisnestedFormatting,
    },
    .{
        .subsystem = .html5,
        .id = "html5/attr-quoting-and-boolean-attrs",
        .upstream_path = "wpt/html/syntax/parsing/attribute-quoting-and-boolean.html",
        .source_suite = .wpt,
        .name = "Double, single, unquoted, empty, and boolean HTML5 attributes",
        .run_fn = testAttrQuotingAndBooleanAttrs,
    },
    .{
        .subsystem = .html5,
        .id = "html5/doctype-self-closing-void-dl",
        .upstream_path = "wpt/html/syntax/parsing/doctype-and-dl-autoclose.html",
        .source_suite = .wpt,
        .name = "DOCTYPE, self-closing void tags (<hr/>, <br/>), and <dt>/<dd> auto-closing",
        .run_fn = testDoctypeAndHeadingSelfClosingVoid,
    },
    .{
        .subsystem = .html5,
        .id = "html5/entity-edge-cases-numeric-bounds",
        .upstream_path = "wpt/html/syntax/parsing/numeric-character-references.html",
        .source_suite = .wpt,
        .name = "Unknown entity preservation, &#0; U+FFFD replacement, and astral Unicode code points",
        .run_fn = testEntityEdgeCasesAndNumericBounds,
    },
    .{
        .subsystem = .html5,
        .id = "html5/aaa-nested-furthest-block",
        .upstream_path = "wpt/html/syntax/parsing/adoption-agency-furthest-block.html",
        .source_suite = .wpt,
        .name = "WHATWG Adoption Agency furthest-block reparenting (<a><div>1</a>2</div>)",
        .run_fn = testAaaNestedFormattingAndFurthestBlock,
    },
    .{
        .subsystem = .html5,
        .id = "html5/table-foster-parenting",
        .upstream_path = "wpt/html/syntax/parsing/table-foster-parenting.html",
        .source_suite = .wpt,
        .name = "WHATWG table foster parenting lifts stray elements before <table>",
        .run_fn = testTableFosterParenting,
    },
    .{
        .subsystem = .html5,
        .id = "html5/table-implicit-tbody-and-sections",
        .upstream_path = "wpt/html/syntax/parsing/table-implicit-tbody.html",
        .source_suite = .wpt,
        .name = "Table section auto-closing (thead/tbody/tfoot) and implicit <tbody> synthesis",
        .run_fn = testTableImplicitTbodyAndSections,
    },
    .{
        .subsystem = .html5,
        .id = "html5/template-inert-extraction-isolation",
        .upstream_path = "wpt/html/semantics/scripting-1/the-template-element/template-element/template-inert-subresources.html",
        .source_suite = .wpt,
        .name = "Inert <template> links and scripts do not leak into document extraction",
        .run_fn = testTemplateInertExtractionIsolation,
    },
    .{
        .subsystem = .html5,
        .id = "html5/foreign-svg-case-and-breakout",
        .upstream_path = "wpt/html/syntax/parsing/foreign-content-svg-case-breakout.html",
        .source_suite = .wpt,
        .name = "SVG camelCase tag/attribute adjustment (linearGradient/viewBox) and HTML breakout tag",
        .run_fn = testForeignSvgCaseAdjustmentAndHtmlBreakout,
    },
    .{
        .subsystem = .html5,
        .id = "html5/entities-expanded-whatwg-named",
        .upstream_path = "wpt/html/syntax/parsing/named-character-references-expanded.html",
        .source_suite = .wpt,
        .name = "Expanded WHATWG named entities (&mdash;, &hellip;, &rarr;, &larr;, &infin;)",
        .run_fn = testExpandedWhatwgNamedEntities,
    },
};
