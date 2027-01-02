const std = @import("std");
const html = @import("html");

const OpenParser = html.OpenParser;

const pages = [_][]const u8{
    "<!doctype html PUBLIC 'Doc' 'X'><?Job run?><p>x\r\ny&#13;\x00<svg><![CDATA[<raw>\r\n]]></svg>",
    "<title>a\r\n&amp;</title x='>'><style>abc</style ",
    "<!doctype html><html lang=en><head><title>a &amp; b</title><meta charset=utf-8></head><body class=x>one<p>two<p>three</body></html>",
    "<div a='1 > 2' b=\"&lt;\">x<!-- a - b -- c -->y</div><![CDATA[z]]><br/>&copy &notit; &#65;&#x42;",
    "<table>stray<tr><td>1<td>2</table><b>1<p>2</b>3</p><select><option>a<option>b</select>",
    "<style>a > b { content: '</sty' }</style><textarea>\n&lt;</text</textarea><svg><g/><title>t</title></svg>",
    "<template><i>in</i></template><div><template shadowrootmode=open><slot></slot></template>light</div><plaintext>a<b>c",
    "<title>a</title><frameset cols=1,1><frame><frameset><frame></frameset></frameset><noframes>b</noframes><p>c",
    "<select><button><selectedcontent></button><option>one &amp; more<option selected><b>two</b>",
};

fn expectSame(expected: *const html.Document, actual: *const html.Document) !void {
    try std.testing.expectEqual(expected.mode, actual.mode);
    try std.testing.expectEqualDeep(expected.doctype, actual.doctype);
    const gpa = std.testing.allocator;
    const opts: html.SerializeOptions = .{ .serializable_shadow_roots = true };
    const a = try html.serializeInnerHtml(gpa, expected, expected.root, opts);
    defer gpa.free(a);
    const b = try html.serializeInnerHtml(gpa, actual, actual.root, opts);
    defer gpa.free(b);
    try std.testing.expectEqualStrings(a, b);
}

test "markup written in pieces makes the same document as at once" {
    const gpa = std.testing.allocator;
    for (pages) |page| {
        var expected = try html.parse(gpa, page, .{});
        defer expected.deinit();
        for ([_]usize{ 1, 2, 3, 7, 1000 }) |size| {
            const parser = try OpenParser.create(gpa, .{});
            defer parser.destroy();
            var rest = page;
            while (rest.len > 0) {
                const piece = rest[0..@min(size, rest.len)];
                try parser.write(piece);
                try std.testing.expectEqual(null, try parser.next(.written));
                rest = rest[piece.len..];
            }
            try std.testing.expectEqual(null, try parser.next(.end));
            try std.testing.expect(parser.is_over);
            try expectSame(&expected, &parser.doc);
        }
    }
}

test "alternating fostered text and table whitespace move only a linear number of bytes" {
    const parser = try OpenParser.create(std.testing.allocator, .{});
    defer parser.destroy();
    try parser.write("<table>");

    // A change of address means the old prefix had to be copied. Count those bytes
    // instead of relying on a wall-clock timeout.
    var previous: [2][]const u8 = .{ "", "" };
    var copied: usize = 0;
    const count = 1024;
    for (0..count) |i| {
        try parser.write("x</z> </z>");
        try std.testing.expectEqual(null, try parser.next(.written));
        const doc = &parser.doc;
        const body = doc.get(doc.body_id);
        const table = doc.get(body.last_child);
        const ids = [_]html.tree.NodeId{ body.first_child, table.first_child };
        for (ids, &previous, "x ") |id, *old, byte| {
            const text = doc.get(id).text;
            try std.testing.expectEqual(i + 1, text.len);
            try std.testing.expectEqual(byte, text[i]);
            if (old.ptr != text.ptr) copied += old.len;
            old.* = text;
        }
    }
    try std.testing.expect(copied <= 4 * count);
}

test "double-escaped script text survives every write boundary" {
    const gpa = std.testing.allocator;
    const script = "<!--<script>literal</script>-->\r\nx";
    const page = "<script>" ++ script ++ "</script a='>'><p>done";
    var expected = try html.parse(gpa, page, .{});
    defer expected.deinit();
    for (0..page.len + 1) |split| {
        const parser = try OpenParser.create(gpa, .{});
        defer parser.destroy();
        var scripts: usize = 0;
        for ([_][]const u8{ page[0..split], page[split..] }) |piece| {
            try parser.write(piece);
            while (try parser.next(.written)) |id| {
                scripts += 1;
                const data = parser.doc.get(parser.doc.get(id).first_child).text;
                try std.testing.expectEqualStrings("<!--<script>literal</script>-->\nx", data);
            }
        }
        try std.testing.expectEqual(null, try parser.next(.end));
        try std.testing.expectEqual(1, scripts);
        try expectSame(&expected, &parser.doc);
    }
}

test "a script writes behind itself and before what follows, also within a tag" {
    const gpa = std.testing.allocator;
    const parser = try OpenParser.create(gpa, .{});
    defer parser.destroy();
    try parser.write("<body>1<script>a</script>5<script>b</script>7");
    const first = (try parser.next(.end)).?;
    try std.testing.expectEqualStrings("a", parser.doc.get(parser.doc.get(first).first_child).text);
    const outer = parser.enterScript();
    try parser.write("2<script>c</script>4<i ");
    const inner = (try parser.next(.written)).?;
    try std.testing.expect(inner != first);
    const before = parser.enterScript();
    try parser.write("3");
    try std.testing.expectEqual(null, try parser.next(.written));
    parser.leaveScript(before);
    try std.testing.expectEqual(null, try parser.next(.written));
    try parser.write("id=x>");
    try std.testing.expectEqual(null, try parser.next(.written));
    parser.leaveScript(outer);
    try std.testing.expect(try parser.next(.end) != null);
    try std.testing.expectEqual(null, try parser.next(.end));
    const out = try html.serializeInnerHtml(gpa, &parser.doc, parser.doc.body_id, .{});
    defer gpa.free(out);
    try std.testing.expectEqualStrings("1<script>a</script>2<script>c</script>34<i id=\"x\">5<script>b</script>7</i>", out);
}

test "text shows as soon as nothing can change it any more" {
    const gpa = std.testing.allocator;
    const parser = try OpenParser.create(gpa, .{});
    defer parser.destroy();
    parser.follow();
    const Step = struct { written: []const u8, shown: []const u8 };
    for ([_]Step{
        .{ .written = "<title>", .shown = "" },
        .{ .written = "a", .shown = "a" },
        .{ .written = "&am", .shown = "" },
        .{ .written = "p;<", .shown = "&" },
        .{ .written = "/titl", .shown = "" },
        .{ .written = "x", .shown = "</titlx" },
        .{ .written = "</title><body>b", .shown = "b" },
        .{ .written = "c<", .shown = "c" },
        .{ .written = " d", .shown = "< d" },
    }) |step| {
        parser.changes.list.clearRetainingCapacity();
        try parser.write(step.written);
        try std.testing.expectEqual(null, try parser.next(.written));
        var shown: std.ArrayList(u8) = .empty;
        defer shown.deinit(gpa);
        for (parser.changes.list.items) |change| if (change == .text) try shown.appendSlice(gpa, change.text.data);
        try std.testing.expectEqualStrings(step.shown, shown.items);
    }
}

test "followed selectedcontent is complete before script pauses and reports clone changes" {
    const gpa = std.testing.allocator;
    const parser = try OpenParser.create(gpa, .{});
    defer parser.destroy();
    parser.follow();
    try parser.write("<select><button><selectedcontent></button><option><b>first");
    try std.testing.expectEqual(null, try parser.next(.written));
    try parser.write(" &amp; more</b></option><script>one</script>");
    const first_script = (try parser.next(.written)).?;
    const target = parser.doc.findFirst("selectedcontent").?;
    const first = try html.serializeInnerHtml(gpa, &parser.doc, target, .{});
    defer gpa.free(first);
    try std.testing.expectEqualStrings("<b>first &amp; more</b>", first);

    const clone = parser.doc.get(target).first_child;
    const clone_text = parser.doc.get(clone).first_child;
    var placed_clone = false;
    var placed_text = false;
    for (parser.changes.list.items) |change| switch (change) {
        .placed => |placed| {
            if (placed.node == clone) placed_clone = true;
            if (placed.node == clone_text) placed_text = true;
        },
        .text => |text| {
            if (text.node == clone_text) placed_text = true;
        },
        else => {},
    };
    try std.testing.expect(placed_clone and placed_text);

    parser.changes.list.clearRetainingCapacity();
    try parser.write("<option selected>second</option><script>two</script></select>");
    const second_script = (try parser.next(.written)).?;
    try std.testing.expect(first_script != second_script);
    const second = try html.serializeInnerHtml(gpa, &parser.doc, target, .{});
    defer gpa.free(second);
    try std.testing.expectEqualStrings("second", second);
    var removed_clone = false;
    for (parser.changes.list.items) |change| {
        if (change == .removed and change.removed == clone) removed_clone = true;
    }
    try std.testing.expect(removed_clone);
    try std.testing.expectEqual(null, try parser.next(.end));
}

test "what is written is bounded in all, and nothing is read after an error" {
    const gpa = std.testing.allocator;
    const parser = try OpenParser.create(gpa, .{ .max_nodes = 8, .tokenizer = .{ .max_input_bytes = 64 } });
    defer parser.destroy();
    try std.testing.expectError(error.InputTooLarge, parser.write(&@as([65]u8, @splat('x'))));
    for (0..21) |_| try parser.write("<p>");
    try std.testing.expectError(error.InputTooLarge, parser.write("yy"));
    try std.testing.expectError(error.TooManyNodes, parser.next(.written));
    try std.testing.expect(parser.is_over);
    try parser.write("y");
    try std.testing.expectEqual(null, try parser.next(.end));
}

fn writeWithout(gpa: std.mem.Allocator) !void {
    const parser = try OpenParser.create(gpa, .{});
    defer parser.destroy();
    parser.follow();
    for (pages) |page| {
        try parser.write(page);
        while (try parser.next(.written)) |_| {}
    }
    while (try parser.next(.end)) |_| {}
}

test "running out of memory leaks nothing" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, writeWithout, .{});
}
