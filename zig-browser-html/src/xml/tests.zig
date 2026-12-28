const std = @import("std");
const tree = @import("tree.zig");
const xml = @import("../xml.zig");

const testing = std.testing;

/// The tree as text: `name{namespace} attribute{namespace}='value'[children]`, texts in quotation
/// marks, and the failures after it.
fn show(out: *std.Io.Writer, doc: *const xml.Document, id: xml.NodeId) !void {
    const node = &doc.nodes.items[id];
    switch (node.kind) {
        .document => try out.writeAll("#"),
        .doctype => try out.print("!{s}({s},{s})", .{ node.name, node.public_id, node.system_id }),
        .element => {
            try out.writeAll(node.name);
            try showNamespace(out, node.namespace);
            for (node.attributes) |attribute| {
                try out.print(" {s}", .{attribute.name});
                try showNamespace(out, attribute.namespace);
                try out.print("='{s}'", .{attribute.value});
            }
        },
        .text => try out.print("\"{s}\"", .{node.text}),
        .cdata => try out.print("CDATA\"{s}\"", .{node.text}),
        .comment => try out.print("--{s}--", .{node.text}),
        .processing_instruction => try out.print("?{s}({s})", .{ node.name, node.text }),
    }
    if (node.first_child == xml.none) return;
    try out.writeByte('[');
    var child = node.first_child;
    var last = xml.none;
    while (child != xml.none) : (child = doc.nodes.items[child].next_sibling) {
        if (last != xml.none) try out.writeByte(' ');
        try testing.expectEqual(id, doc.nodes.items[child].parent);
        try testing.expectEqual(last, doc.nodes.items[child].prev_sibling);
        try show(out, doc, child);
        last = child;
    }
    try testing.expectEqual(last, node.last_child);
    try out.writeByte(']');
}

fn showNamespace(out: *std.Io.Writer, namespace: ?[]const u8) !void {
    const uri = namespace orelse return;
    const known = [_]struct { []const u8, []const u8 }{ .{ tree.namespaces.html, "html" }, .{ tree.namespaces.svg, "svg" }, .{ tree.namespaces.xml, "xml" }, .{ tree.namespaces.xmlns, "xmlns" } };
    for (known) |pair| if (std.mem.eql(u8, pair[0], uri)) return out.print("{{{s}}}", .{pair[1]});
    try out.print("{{{s}}}", .{uri});
}

fn read(text: []const u8, buffer: []u8, is_page: bool) ![]const u8 {
    var doc = try xml.parse(testing.allocator, text, .{});
    defer doc.deinit();
    if (is_page) try xml.insertFailure(&doc);
    var out: std.Io.Writer = .fixed(buffer);
    try show(&out, &doc, 0);
    if (!is_page) for (doc.failures.items) |failure| {
        try out.print(" {s} {d}:{d} {s}", .{ if (failure.is_fatal) "stopped" else "wrong", failure.line, failure.column, failure.message });
    };
    return out.buffered();
}

fn expectAll(cases: []const [2][]const u8) !void {
    var failed = false;
    var buffer: [8192]u8 = undefined;
    for (cases) |case| {
        const got = try read(case[0], &buffer, false);
        if (std.mem.eql(u8, got, case[1])) continue;
        std.debug.print("{s}\n  expected {s}\n  got      {s}\n", .{ case[0], case[1], got });
        failed = true;
    }
    try testing.expect(!failed);
}

const xhtml = "<html xmlns='http://www.w3.org/1999/xhtml'>";

test "elements, texts, comments, instructions and CDATA sections" {
    try expectAll(&.{
        .{ "<a>x<b/>y<c>z</c></a>", "#[a[\"x\" b \"y\" c[\"z\"]]]" },
        .{ "\u{feff}<?xml version=\"1.0\" encoding='utf-8' standalone='yes' ?>\n<!--c--><?t  d ?><a ><?pi a?b?><!-- - --></a >\n<!--e-->\n", "#[--c-- ?t(d ) a[?pi(a?b) -- - --] --e--]" },
        .{ "<a>x<![CDATA[<y>&amp;]]]]>z<![CDATA[]]></a>", "#[a[\"x\" CDATA\"<y>&amp;]]\" \"z\" CDATA\"\"]]" },
        .{ "<A><a/></A>", "#[A[a]]" },
        .{ "<\u{e9}\u{b7}-. \u{3b1}='\u{1f600}'/>", "#[\u{e9}\u{b7}-. \u{3b1}='\u{1f600}']" },
        .{ "<a\nb = 'x>y'\tc\n=\"it's\"/>", "#[a b='x>y' c='it's']" },
        .{ "<?xml version='1.1'?><a/>", "#[a]" },
        .{ "<a>1\r\n2\r3&#13;</a>", "#[a[\"1\n2\n3\r\"]]" },
    });
}

test "what is inside of an element knows the namespaces around it" {
    const cases = [_][2][]const u8{
        .{ "x<b/><p:c p:d='1'><e xmlns=''/></p:c>y", "#[\"x\" b{u} p:c{v} p:d{v}='1'[e xmlns{xmlns}=''] \"y\"]" },
        .{ "", "#" },
        .{ "<?t d?><![CDATA[<]]><!--c-->&amp;", "#[?t(d) CDATA\"<\" --c-- \"&\"]" },
        .{ "<b/></a><a>", "#[b{u}] stopped 1:5 chunk is not well balanced" },
        .{ "<b>", "#[b{u}] stopped 1:4 Premature end of data in tag b line 1" },
        .{ "&nbsp;", "# stopped 1:7 Entity 'nbsp' not defined" },
        .{ "a\x01", "# stopped 1:2 PCDATA invalid Char value 1" },
        .{ "a\xff", "# stopped 1:2 Encoding error" },
    };
    var buffer: [1024]u8 = undefined;
    for (cases) |case| {
        var doc = try xml.parseFragment(testing.allocator, case[0], &.{ .{ .prefix = "", .namespace = "u" }, .{ .prefix = "p", .namespace = "v" } }, .{});
        defer doc.deinit();
        var out: std.Io.Writer = .fixed(&buffer);
        try show(&out, &doc, 0);
        for (doc.failures.items) |failure| try out.print(" stopped {d}:{d} {s}", .{ failure.line, failure.column, failure.message });
        try testing.expectEqualStrings(case[1], out.buffered());
    }
}

test "namespaces of elements and attributes" {
    try expectAll(&.{
        .{ xhtml ++ "<p/><svg xmlns='http://www.w3.org/2000/svg'><g/></svg><p/></html>", "#[html{html} xmlns{xmlns}='http://www.w3.org/1999/xhtml'[p{html} svg{svg} xmlns{xmlns}='http://www.w3.org/2000/svg'[g{svg}] p{html}]]" },
        .{ "<a xmlns='u' z='1' xmlns:p='v' p:x='2'><p:b xmlns=''><c/></p:b><d/></a>", "#[a{u} xmlns{xmlns}='u' xmlns:p{xmlns}='v' z='1' p:x{v}='2'[p:b{v} xmlns{xmlns}=''[c] d{u}]]" },
        .{ "<a xmlns:p='1'><b xmlns:p='2'><p:c/></b><p:c/></a>", "#[a xmlns:p{xmlns}='1'[b xmlns:p{xmlns}='2'[p:c{2}] p:c{1}]]" },
        .{ "<a xml:lang='en' lang='de'/>", "#[a xml:lang{xml}='en' lang='de']" },
        .{ "<p:a xmlns:p='u' xmlns:q='w' p:x='1' q:x='2' x='3'/>", "#[p:a{u} xmlns:p{xmlns}='u' xmlns:q{xmlns}='w' p:x{u}='1' q:x{w}='2' x='3']" },
        .{ "<a><b xmlns:p='u'/><p:c/></a>", "#[a[b xmlns:p{xmlns}='u' p:c]] wrong 1:24 Namespace prefix p on c is not defined" },
        .{ "<a:b:c xmlns:a='u'/>", "#[a:b:c xmlns:a{xmlns}='u'] wrong 1:19 Failed to parse QName 'a:b:c'" },
        .{ "<a xmlns:p='u' xmlns:q='u'><c p:x='1' q:x='2'/></a>", "#[a xmlns:p{xmlns}='u' xmlns:q{xmlns}='u'[c p:x{u}='1']] wrong 1:46 Namespaced Attribute x in 'u' redefined" },
        .{ "<a xmlns:xml='u' xmlns:xmlns='v' xmlns:p='' xmlns:q='http://www.w3.org/2000/xmlns/' xmlns='http://www.w3.org/XML/1998/namespace'/>", "#[a] wrong 1:129 xml namespace prefix mapped to wrong URI wrong 1:129 redefinition of the xmlns prefix is forbidden wrong 1:129 xmlns:p: Empty XML namespace is not allowed wrong 1:129 reuse of the xmlns namespace name is forbidden wrong 1:129 xml namespace URI mapped to wrong prefix" },
        .{ "<a><p:b/><b q:x='1'>t</b></a>", "#[a[p:b]] wrong 1:8 Namespace prefix p on b is not defined stopped 1:20 Namespace prefix q for x on b is not defined" },
    });
}

test "references and entities" {
    try expectAll(&.{
        .{ "<a b='&lt;&#x41;&#66;&apos;'>&amp;&gt;&quot;&#x1F600;</a>", "#[a b='<AB''[\"&>\"\u{1f600}\"]]" },
        .{ "<!DOCTYPE a [<!ENTITY e 'x<b>y</b>&#38;amp;'><!ENTITY f '&e;-&e;'><!ENTITY e 'late'>]><a>&f;</a>", "#[!a(,) a[\"x\" b[\"y\"] \"&-x\" b[\"y\"] \"&\"]]" },
        .{ "<!DOCTYPE a [<!ENTITY e \"x&#10;y  z\"><!ENTITY q '\"'>]><a t=\" &e;&#10;\t&q;\n\"/>", "#[!a(,) a t=' x y  z\n \" ']" },
        .{ "<a>x&nbsp;y</a>", "#[a] stopped 1:11 Entity 'nbsp' not defined" },
        .{ "<!DOCTYPE a SYSTEM 'other.dtd'><a b='&n;'>x&nbsp;y</a>", "#[!a(,other.dtd) a b=''[\"xy\"]]" },
        .{ "<?xml version='1.0' standalone='yes'?><!DOCTYPE a SYSTEM 'other.dtd'><a>&nbsp;</a>", "#[!a(,other.dtd) a] stopped 1:79 Entity 'nbsp' not defined" },
        .{ "<!DOCTYPE a [<!ENTITY % p '<!ENTITY e \"v\">'>%p;<!ENTITY f 'w'>]><a>&e;&f;</a>", "#[!a(,) a[\"w\"]]" },
        .{ "<!DOCTYPE a [<!ENTITY e SYSTEM 'file:///etc/passwd'>]><a>1&e;2</a>", "#[!a(,) a[\"12\"]]" },
        .{ "<!DOCTYPE a [<!ENTITY e SYSTEM 'x'>]><a b='&e;'/>", "#[!a(,)] stopped 1:48 Attribute references external entity 'e'" },
        .{ "<!DOCTYPE a [<!NOTATION n PUBLIC 'n'><!ENTITY e SYSTEM 'x' NDATA n>]><a>&e;</a>", "#[!a(,) a] stopped 1:76 Entity reference to unparsed entity e" },
        .{ "<!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.0\n Strict//EN' 'x'>" ++ xhtml ++ "&eacute;&nbsp;&nosuch;</html>", "#[!html(-//W3C//DTD XHTML 1.0 Strict//EN,x) html{html} xmlns{xmlns}='http://www.w3.org/1999/xhtml'[\"\u{e9}\u{a0}\"]]" },
        .{ "<!DOCTYPE a [<!ENTITY e '&#60;'>]><a t='&e;'/>", "#[!a(,)] stopped 1:45 '<' in entity 'e' is not allowed in attributes values" },
        .{ "<!DOCTYPE a [<!ENTITY e '</a><a>'>]><a>1&e;2</a>", "#[!a(,) a] stopped 1:44 chunk is not well balanced" },
        .{ "<!DOCTYPE a [<!ENTITY e '<b>'>]><a>1&e;2</b></a>", "#[!a(,) a[\"1\" b]] stopped 1:40 Premature end of data in tag b line 1" },
        .{ "<!DOCTYPE a [<!ENTITY e '&f;'><!ENTITY f '&e;'>]><a>&e;</a>", "#[!a(,) a] stopped 1:56 Detected an entity reference loop" },
        .{ "<!DOCTYPE a [<!ENTITY e '&e;'>]><a b='&e;'/>", "#[!a(,)] stopped 1:43 Detected an entity reference loop" },
        .{ "<!DOCTYPE a [<!ENTITY e '<b/>&e;'>]><a>&e;</a>", "#[!a(,) a[b]] stopped 1:43 Detected an entity reference loop" },
        .{ "<!DOCTYPE a [<!ENTITY e 'x'>]><a b='&e;&e;'>&e;&e;</a>", "#[!a(,) a b='xx'[\"xx\"]]" },
    });
}

test "the DOCTYPE and default attributes" {
    try expectAll(&.{
        .{ "<!DOCTYPE a PUBLIC \"p'q\" 's\"t' [<!ELEMENT a (#PCDATA|b)*><!-- > --><?x > ?>] ><a/>", "#[!a(p'q,s\"t) a]" },
        .{ "<!DOCTYPE a [<!ATTLIST a x CDATA ' d ' y NMTOKENS ' 1  2 ' xmlns CDATA 'q' p:z CDATA 'w' xmlns:p CDATA 'v' r ID #REQUIRED i (a|1b) #IMPLIED f CDATA #FIXED 'g' x CDATA 'late'>]><a y=' 3   4 '><b/></a>", "#[!a(,) a{q} xmlns{xmlns}='q' xmlns:p{xmlns}='v' y='3 4' x=' d ' p:z{v}='w' f='g'[b{q}]]" },
        .{ "<!DOCTYPE a><!DOCTYPE a><a/>", "#[!a(,)] stopped 1:14 StartTag: invalid element name" },
        .{ "<!DOCTYPE a [<!WRONG>]><a/>", "# stopped 1:14 internal error: xmlParseInternalSubset: error detected in Markup declaration" },
        .{ "<!DOCTYPE a [<!ENTITY e '%p;'>]><a/>", "# stopped 1:30 PEReferences forbidden in internal subset" },
        .{ "<!DOCTYPE a [", "# stopped 1:14 internal error: xmlParseInternalSubset: error detected in Markup declaration" },
    });
}

test "markup that is not well-formed stops the parser" {
    try expectAll(&.{
        .{ "<a>\n<b>one</b>two &amp; three<c></d></a>", "#[a[\"\n\" b[\"one\"] \"two & three\" c]] stopped 2:33 Opening and ending tag mismatch: c line 2 and d" },
        .{ "<a>\n <b>text", "#[a[\"\n \" b[\"text\"]]] stopped 2:9 Premature end of data in tag b line 2" },
        .{ "<p>one<b>two</p>", "#[p[\"one\" b]] stopped 1:17 Opening and ending tag mismatch: b line 1 and p" },
        .{ "", "# stopped 1:1 Document is empty" },
        .{ " \n", "# stopped 2:1 Start tag expected, '<' not found" },
        .{ "abc", "# stopped 1:1 Start tag expected, '<' not found" },
        .{ " <?xml version='1.0'?><a/>", "# stopped 1:7 XML declaration allowed only at the start of the document" },
        .{ "<?xml version='2.0'?><a/>", "# stopped 1:20 Unsupported version '2.0'" },
        .{ "<?xml encoding='utf-8'?><a/>", "# stopped 1:6 Malformed declaration expecting version" },
        .{ "<a/><b/>", "#[a] stopped 1:5 Extra content at the end of the document" },
        .{ "<a/>text", "#[a] stopped 1:5 Extra content at the end of the document" },
        .{ "<a><b/><c x='1' x='2'/><d/></a>", "#[a[b]] stopped 1:22 Attribute x redefined" },
        .{ "<a t='<'/>", "# stopped 1:7 Unescaped '<' not allowed in attributes values" },
        .{ "<a t=1/>", "# stopped 1:6 AttValue: \" or ' expected" },
        .{ "<a t/>", "# stopped 1:5 Specification mandates value for attribute t" },
        .{ "<a t='1'u='2'/>", "# stopped 1:9 attributes construct error" },
        .{ "<a>x]]>y</a>", "#[a] stopped 1:5 Sequence ']]>' not allowed in content" },
        .{ "<a><!-- a -- b --></a>", "#[a] stopped 1:11 Double hyphen within comment" },
        .{ "<a>q<!-- a ", "#[a] stopped 1:12 Comment not terminated" },
        .{ "<a><![CDATA[x</a>", "#[a] stopped 1:18 CData section not finished" },
        .{ "<a><?p x</a>", "#[a] stopped 1:13 ParsePI: PI p never end ..." },
        .{ "<a>x & y</a>", "#[a] stopped 1:7 xmlParseEntityRef: no name" },
        .{ "<a>x&amp y</a>", "#[a] stopped 1:9 EntityRef: expecting ';'" },
        .{ "<a>&#1;</a>", "#[a] stopped 1:8 xmlParseCharRef: invalid xmlChar value 1" },
        .{ "<a>&#x99999999999;</a>", "#[a] stopped 1:19 xmlParseCharRef: invalid xmlChar value 1114112" },
        .{ "<a>&#xD800;</a>", "#[a] stopped 1:12 xmlParseCharRef: invalid xmlChar value 55296" },
        .{ "<a>x\x01y</a>", "#[a] stopped 1:5 PCDATA invalid Char value 1" },
        .{ "<a>x\xc3y</a>", "#[a] stopped 1:5 Encoding error" },
        .{ "<a/>\x00", "#[a] stopped 1:5 PCDATA invalid Char value 0" },
        .{ "<a><b", "#[a] stopped 1:6 Couldn't find end of Start Tag b" },
        .{ "<a><1/></a>", "#[a] stopped 1:5 StartTag: invalid element name" },
        .{ "<a></a", "#[a] stopped 1:7 expected '>'" },
    });
}

test "a page shows its first failure" {
    var buffer: [4096]u8 = undefined;
    const box = "parsererror{html} style='display: block; white-space: pre; border: 2px solid #c77; padding: 0 1em 0 1em; margin: 1em; background-color: #fdd; color: black'[h3{html}[\"This page contains the following errors:\"] " ++
        "div{html} style='font-family:monospace;font-size:12px'[\"error on line 1 at column ";
    const rest = "\n\"] h3{html}[\"Below is a rendering of the page up to the first error.\"]]";
    try testing.expectEqualStrings("#[a[" ++ box ++ "12: Opening and ending tag mismatch: b line 1 and c" ++ rest ++ " \"x\" b]]", try read("<a>x<b></c></a>", &buffer, true));
    try testing.expectEqualStrings("#[html{html}[body{html}[" ++ box ++ "1: Start tag expected, '<' not found" ++ rest ++ "]]]", try read("x", &buffer, true));
    try testing.expectEqualStrings("#[html{html}[head{html}[style{html}[\"html, body { height: 100% } parsererror + svg { width: 100%; height: 100% }\"]] body{html}[" ++ box ++
        "45: Premature end of data in tag svg line 1" ++ rest ++ " svg{svg} xmlns{xmlns}='http://www.w3.org/2000/svg'[g{svg}]]]]", try read("<svg xmlns='http://www.w3.org/2000/svg'><g/>", &buffer, true));
}

fn failureOf(text: []const u8, limits: xml.Limits, buffer: []u8) ![]const u8 {
    var doc = try xml.parse(testing.allocator, text, limits);
    defer doc.deinit();
    if (doc.failures.items.len == 0) return "";
    return try std.fmt.bufPrint(buffer, "{s}", .{doc.failures.items[0].message});
}

fn times(comptime text: []const u8, comptime count: usize) []const u8 {
    comptime var out: []const u8 = "";
    inline for (0..count) |_| out = out ++ text;
    return out;
}

/// `count` declarations that each use the one before `uses` times, and a document that uses the last.
fn bomb(arena: std.mem.Allocator, count: usize, uses: usize, in_attribute: bool) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, "<!DOCTYPE a [<!ENTITY e0 'ha'>");
    for (1..count) |i| {
        try out.print(arena, "<!ENTITY e{d} '", .{i});
        for (0..uses) |_| try out.print(arena, "&e{d};", .{i - 1});
        try out.appendSlice(arena, "'>");
    }
    try out.print(arena, "]>{s}&e{d};{s}", .{ if (in_attribute) "<a b='" else "<a>", count - 1, if (in_attribute) "'/>" else "</a>" });
    return out.items;
}

test "entities, default attributes and namespaces cannot make a small document large" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var buffer: [256]u8 = undefined;
    const exceeded = "Maximum entity amplification factor exceeded";

    for ([_]bool{ false, true }) |in_attribute| {
        try testing.expectEqualStrings("", try failureOf(try bomb(arena, 4, 10, in_attribute), .{}, &buffer));
        try testing.expectEqualStrings(exceeded, try failureOf(try bomb(arena, 12, 10, in_attribute), .{}, &buffer));
        try testing.expectEqualStrings("Detected an entity reference loop", try failureOf(try bomb(arena, 50, 1, in_attribute), .{}, &buffer));
    }

    const long = try arena.alloc(u8, 100_000);
    @memset(long, 'x');
    const uses = comptime times("<b/>", 200);
    const forms = [_][]const u8{
        "<!DOCTYPE a [<!ENTITY e '{s}'>]><a>&e;&e;&e;&e;&e;&e;&e;&e;&e;&e;&e;</a>",
        "<!DOCTYPE a [<!ATTLIST b c CDATA '{s}'>]><a>" ++ uses ++ "</a>",
        "<a xmlns='{s}'>" ++ uses ++ "</a>",
        "<a xmlns:p='{s}'>" ++ comptime times("<b p:c='1'/>", 20) ++ "</a>",
    };
    inline for (forms) |form| try testing.expectEqualStrings(exceeded, try failureOf(try std.fmt.allocPrint(arena, form, .{long}), .{}, &buffer));
    // One use is no growth to speak of.
    try testing.expectEqualStrings("", try failureOf(try std.fmt.allocPrint(arena, "<!DOCTYPE a [<!ENTITY e '{s}'>]><a>&e;</a>", .{long}), .{}, &buffer));
}

test "what entities add is counted, also when no document comes out" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var buffer: [256]u8 = undefined;
    var expanded: usize = 0;
    try testing.expectEqualStrings("", try failureOf("<a b='&amp;'>&#65;<b/></a>", .{ .expanded = &expanded }, &buffer));
    try testing.expectEqual(0, expanded);
    for ([_]bool{ false, true }) |in_attribute| {
        expanded = 0;
        _ = try failureOf(try bomb(arena, 12, 10, in_attribute), .{ .expanded = &expanded }, &buffer);
        try testing.expect(expanded > 1_000_000 and expanded < 1_100_000);
    }
    expanded = 0;
    const nodes = "<!DOCTYPE a [<!ENTITY e '<b/><b/><b/><b/>'>]><a>&e;&e;</a>";
    try testing.expectError(error.TooManyNodes, xml.parse(testing.allocator, nodes, .{ .max_nodes = 5, .expanded = &expanded }));
    try testing.expect(expanded >= 16);
}

test "nothing outside of the document is read or guessed" {
    try expectAll(&.{
        .{ "<!DOCTYPE a [<!ENTITY e SYSTEM 'x'><!ENTITY f '&e;&e;'>]><a>1&f;2</a>", "#[!a(,) a[\"12\"]]" },
        .{ "<!DOCTYPE a [<!ENTITY % p SYSTEM 'x'>%p;<!ENTITY e PUBLIC 'q' 'x'>]><a>1&e;&g;2</a>", "#[!a(,) a[\"12\"]]" },
        .{ "<a xmlns:i='http://www.w3.org/2001/XInclude'><i:include href='x'/></a>", "#[a xmlns:i{xmlns}='http://www.w3.org/2001/XInclude'[i:include{http://www.w3.org/2001/XInclude} href='x']]" },
    });
}

test "a message is cut where it gets too long" {
    const name = comptime times("\u{e9}", 700);
    var doc = try xml.parse(testing.allocator, "<p:" ++ name ++ "><b x='' x=''/></p:" ++ name ++ ">", .{});
    defer doc.deinit();
    const message = doc.failures.items[0].message;
    try testing.expect(message.len > 990 and message.len <= 1000 and std.unicode.utf8ValidateSlice(message));
    try testing.expectEqualStrings("Attribute x redefined", doc.failures.items[1].message);
}

test "limits" {
    var buffer: [256]u8 = undefined;
    try testing.expectEqualStrings("", try failureOf(comptime times("<a>", 9) ++ "<a/>" ++ times("</a>", 9), .{ .max_depth = 10 }, &buffer));
    try testing.expectEqualStrings("Excessive depth in document: 10", try failureOf(comptime times("<a>", 11) ++ times("</a>", 11), .{ .max_depth = 10 }, &buffer));
    try testing.expectError(error.TooManyNodes, xml.parse(testing.allocator, "<a><b/><b/></a>", .{ .max_nodes = 3 }));
    try testing.expectError(error.TooManyAttributes, xml.parse(testing.allocator, "<a b='' c=''/>", .{ .max_attributes = 1 }));
    try testing.expectError(error.TooManyAttributes, xml.parse(testing.allocator, "<!DOCTYPE a [<!ATTLIST a c CDATA ''>]><a b=''/>", .{ .max_attributes = 1 }));
    try testing.expectError(error.InputTooLarge, xml.parse(testing.allocator, "<a/>", .{ .max_input_bytes = 3 }));
}

const everything = "\u{feff}<?xml version='1.0' encoding='utf-8'?>\r\n<!--c--><!DOCTYPE a PUBLIC '-//W3C//DTD XHTML 1.1//EN' 's' [<!ENTITY e 'x<b>&#38;amp;</b>'><!ENTITY f '&e;&e;'>" ++
    "<!ATTLIST a x CDATA 'd' y (m|n) #IMPLIED><!NOTATION n SYSTEM 'q'><!ELEMENT a ANY>%p;]><?pi d?><a xmlns='u' xmlns:p='v' p:b='&#x41;&f2;&lt;'>t&f;<![CDATA[<]]>\u{e9}&eacute;<p:c/></a>";

fn parseAndShow(allocator: std.mem.Allocator, text: []const u8) !void {
    var doc = try xml.parse(allocator, text, .{});
    defer doc.deinit();
    if (doc.failures.items.len > 0) try xml.insertFailure(&doc);
    var sink: std.Io.Writer.Discarding = .init(&.{});
    try show(&sink.writer, &doc, 0);
}

test "a document that is cut or changed anywhere gives a whole tree" {
    var text: [everything.len]u8 = everything.*;
    for (0..text.len) |i| {
        try parseAndShow(testing.allocator, text[0..i]);
        const kept = text[i];
        for ("<>&;'\"/ !?[]%-x\x00\xff") |c| {
            text[i] = c;
            try parseAndShow(testing.allocator, &text);
        }
        text[i] = kept;
    }
}

test "running out of memory anywhere leaves nothing behind" {
    try testing.checkAllAllocationFailures(testing.allocator, parseAndShow, .{everything});
    try testing.checkAllAllocationFailures(testing.allocator, parseAndShow, .{"<a>x<b></c></a>"});
}
