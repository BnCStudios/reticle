const std = @import("std");
const tree = @import("tree.zig");
const serialize = @import("serialize.zig");
const allocator = std.testing.allocator;

fn expectBody(input: []const u8, expected: []const u8) !void {
    var doc = try tree.parse(allocator, input, .{});
    defer doc.deinit();
    const actual = try serialize.serializeInnerHtml(allocator, &doc, doc.body_id, .{});
    defer allocator.free(actual);
    try std.testing.expectEqualStrings(expected, actual);
}

test "select accepts rich option and button content" {
    try expectBody(
        "<select><button><selectedcontent></selectedcontent></button><option><span>A</span></option><hr><optgroup label=g><option>B</select>",
        "<select><button><selectedcontent><span>A</span></selectedcontent></button><option><span>A</span></option><hr><optgroup label=\"g\"><option>B</option></optgroup></select>",
    );
}

test "option optgroup and hr generate implied end tags in select" {
    try expectBody(
        "<select><optgroup><option><p>A<option>B<optgroup><option>C<hr><option>D</select>",
        "<select><optgroup><option><p>A</p></option><option>B</option></optgroup><optgroup><option>C</option></optgroup><hr><option>D</option></select>",
    );
    try expectBody(
        "<optgroup><option>A<optgroup><option>B",
        "<optgroup><option>A</option><optgroup><option>B</option></optgroup></optgroup>",
    );
}

test "select start and end tags close intervening descendants" {
    try expectBody(
        "<select><div><option>A</select><p>B",
        "<select><div><option>A</option></div></select><p>B</p>",
    );
    try expectBody(
        "<select><div>A<select><p>B",
        "<select><div>A</div></select><p>B</p>",
    );
}

test "select forms a normal scope boundary" {
    try expectBody(
        "<div><select><option>A</div>B</select>C</div>",
        "<div><select><option>AB</option></select>C</div>",
    );
    try expectBody(
        "<p>A<select><p>B</select>C",
        "<p>A<select><p>B</p></select>C</p>",
    );
}

test "input closes select while textarea keygen script and template stay inside" {
    var doc = try tree.parse(allocator, "<select><option>A<textarea>B</textarea><keygen><script>C</script><template><option>D</template><input>E", .{});
    defer doc.deinit();
    const option = doc.findFirst("option").?;
    try std.testing.expectEqual(option, doc.get(doc.findFirst("textarea").?).parent);
    try std.testing.expectEqual(option, doc.get(doc.findFirst("keygen").?).parent);
    try std.testing.expectEqual(option, doc.get(doc.findFirst("script").?).parent);
    const template = doc.findFirst("template").?;
    try std.testing.expectEqual(option, doc.get(template).parent);
    try std.testing.expect(doc.get(template).template_content != tree.none);
    try std.testing.expectEqual(doc.body_id, doc.get(doc.findFirst("input").?).parent);
    try std.testing.expectEqualStrings("E", doc.get(doc.get(doc.body_id).last_child).text);
}

test "table recovery closes select descendants without select insertion modes" {
    try expectBody(
        "<table><select><option>A<tr><td>B</table>C",
        "<select><option>A</option></select><table><tbody><tr><td>B</td></tr></tbody></table>C",
    );
    try expectBody(
        "<table><tr><td><select><option>A</table><p>B",
        "<table><tbody><tr><td><select><option>A</option></select></td></tr></tbody></table><p>B</p>",
    );
}

test "select fragment accepts rich content and ignores select and input starts" {
    var doc = try tree.parseFragment(allocator, "<select><input><div>A</div><option>B<textarea>C</textarea><script>D</script>", .{ .tag = "select" }, .{});
    defer doc.deinit();
    // The synthetic context node is detached from the fragment.
    try std.testing.expect(doc.isElementInNs(doc.get(doc.root).first_child, .html, "div"));
    try std.testing.expect(doc.findFirst("input") == null);
    const actual = try serialize.serializeInnerHtml(allocator, &doc, doc.root, .{});
    defer allocator.free(actual);
    try std.testing.expectEqualStrings("<div>A</div><option>B<textarea>C</textarea><script>D</script></option>", actual);
}

test "select keeps foreign content and drops null text" {
    var doc = try tree.parse(allocator, "<select>\x00<option><math><mi>x</mi></math><svg><title>y</title></svg></select>", .{});
    defer doc.deinit();
    const option = doc.findFirst("option").?;
    const math = doc.findFirst("math").?;
    const svg = doc.findFirst("svg").?;
    try std.testing.expectEqual(option, doc.get(math).parent);
    try std.testing.expectEqual(option, doc.get(svg).parent);
    try std.testing.expectEqual(.mathml, doc.get(math).namespace);
    try std.testing.expectEqual(.svg, doc.get(svg).namespace);
    const select = doc.findFirst("select").?;
    try std.testing.expectEqual(option, doc.get(select).first_child);
}

fn expectSelected(input: []const u8, expected: []const u8) !void {
    var doc = try tree.parse(allocator, input, .{});
    defer doc.deinit();
    const actual = try serialize.serializeInnerHtml(allocator, &doc, doc.findFirst("selectedcontent").?, .{});
    defer allocator.free(actual);
    try std.testing.expectEqualStrings(expected, actual);
}

test "selectedcontent follows default selected and disabled option rules" {
    for ([_][2][]const u8{
        .{ "<option>A<option>B", "A" },
        .{ "<option selected>A<option selected>B", "B" },
        .{ "<option disabled>A<option>B", "B" },
        .{ "<optgroup disabled><option>A</optgroup><option>B", "B" },
        .{ "<option disabled selected>A<option>B", "A" },
        .{ "<option disabled>A", "" },
    }) |case| {
        const input = try std.mem.concat(allocator, u8, &.{ "<select><button><selectedcontent></button>", case[0] });
        defer allocator.free(input);
        try expectSelected(input, case[1]);
    }
    try expectSelected("<select size=2><button><selectedcontent></button><option>A<option>B", "");
    try expectSelected("<select size=2><button><selectedcontent></button><option>A<option selected>B", "B");
    try expectSelected("<select multiple><button><selectedcontent></button><option>A<option selected>B", "<option>A</option><option selected=\"\">B</option>");
}

test "selectedcontent clones repaired formatting when the option ends at eof" {
    try expectSelected(
        "<select><button><selectedcontent></button><option>x<i>i<b>ib</i>b",
        "x<i>i<b>ib</b></i><b>b</b>",
    );
}

test "multiple selectedcontent copies foster-parented options in tree order" {
    try expectSelected(
        "<select multiple><selectedcontent></selectedcontent>" ++
            "<table><tr><td><option>A</option></td><option>B</option></table></select>",
        "<option>B</option><option>A</option>",
    );
}

fn repeatedSelect(count: usize, option: []const u8, max_nodes: usize) !tree.Document {
    var input: std.ArrayList(u8) = .empty;
    defer input.deinit(allocator);
    try input.appendSlice(allocator, "<select>");
    for (0..count) |_| try input.appendSlice(allocator, "<selectedcontent></selectedcontent>");
    for (0..count) |_| try input.appendSlice(allocator, option);
    return tree.parse(allocator, input.items, .{ .max_nodes = max_nodes });
}

test "empty selections clear old content and newly added targets just once" {
    try expectBody(
        "<select><selectedcontent>fallback</selectedcontent><option selected>A</option>" ++
            "<option selected></option><selectedcontent>more</selectedcontent><option selected></option></select>",
        "<select><selectedcontent></selectedcontent><option selected=\"\">A</option>" ++
            "<option selected=\"\"></option><selectedcontent></selectedcontent><option selected=\"\"></option></select>",
    );
    // Empty options need no clone visits, even when there are many targets.
    var doc = try repeatedSelect(256, "<option selected>", 520);
    defer doc.deinit();
    try std.testing.expectEqual(tree.none, doc.get(doc.findFirst("selectedcontent").?).first_child);
}

test "excluded option children still count against the copy budget" {
    try std.testing.expectError(error.TooManyNodes, repeatedSelect(8, "<option selected><script></script></option>", 40));
}

test "selectedcontent charges each copy of text, tags and attribute names and values" {
    const input = "<select><selectedcontent></selectedcontent><selectedcontent></selectedcontent>" ++
        "<option><b key=val>xy</b></option></select>";
    const bytes = 2 * "bkeyvalxy".len;
    var doc = try tree.parse(allocator, input, .{ .max_clone_bytes = bytes });
    defer doc.deinit();
    try std.testing.expectError(error.OutputTooLarge, tree.parse(allocator, input, .{ .max_clone_bytes = bytes - 1 }));
}

test "selectedcontent counts attribute slots across selects and replaced copies" {
    const input = "<select><selectedcontent></selectedcontent><option><b a b></b></option>" ++
        "<option selected><i c></i></option></select>" ++
        "<select multiple><selectedcontent></selectedcontent><option d></option></select>";
    var doc = try tree.parse(allocator, input, .{ .max_clone_attrs = 4 });
    defer doc.deinit();
    try std.testing.expectError(error.TooManyAttributes, tree.parse(allocator, input, .{ .max_clone_attrs = 3 }));
}

test "a soft byte limit discards a partial copy and stops even smaller later copies" {
    const target = "<selectedcontent></selectedcontent>";
    const input = "<select>" ++ target ++ target ++ "<option><b>XX</b></option></select>" ++
        "<select><option>Y</option><selectedcontent>old</selectedcontent></select>";
    var doc = try tree.parse(allocator, input, .{ .max_clone_bytes = 5, .soft_stop_clones = true });
    defer doc.deinit();
    const body = try serialize.serializeInnerHtml(allocator, &doc, doc.body_id, .{});
    defer allocator.free(body);
    try std.testing.expectEqualStrings("<select><selectedcontent><b>XX</b></selectedcontent>" ++ target ++
        "<option><b>XX</b></option></select><select><option>Y</option>" ++ target ++ "</select>", body);
}

test "a soft attribute limit leaves only complete lists in a multiple select" {
    const input = "<select multiple><selectedcontent></selectedcontent><selectedcontent></selectedcontent>" ++
        "<option a>A</option><option b>B</option></select>";
    for ([_]usize{ 1, 3 }) |limit| {
        var doc = try tree.parse(allocator, input, .{ .max_clone_attrs = limit, .soft_stop_clones = true });
        defer doc.deinit();
        const first = doc.get(doc.findFirst("selectedcontent").?);
        try std.testing.expectEqual(limit == 3, first.first_child != tree.none);
        try std.testing.expectEqual(tree.none, doc.get(first.next_sibling).first_child);
    }
}

test "soft stopping applies to copied nodes but preserves document and depth limits" {
    const input = "<select><button><selectedcontent></button><option><b>X</b></option></select>";
    var doc = try tree.parse(allocator, input, .{ .max_nodes = 11, .soft_stop_clones = true });
    defer doc.deinit();
    try std.testing.expectEqual(tree.none, doc.get(doc.findFirst("selectedcontent").?).first_child);
    try std.testing.expectError(error.TooManyNodes, tree.parse(allocator, input, .{ .max_nodes = 9, .soft_stop_clones = true }));
    try std.testing.expectError(error.MaxDepthExceeded, tree.parse(allocator, input, .{ .max_depth = 5, .soft_stop_clones = true }));
}

test "selectedcontent respects option association and disabled target boundaries" {
    try expectSelected(
        "<select><button><selectedcontent></button><datalist><option selected>ignored</option></datalist><option>chosen",
        "chosen",
    );
    try expectSelected(
        "<select><button><selectedcontent></button><option><selectedcontent>nested</selectedcontent>A</option>",
        "<selectedcontent>nested</selectedcontent>A",
    );
}

test "selectedcontent excludes embedded content and script subtrees" {
    try expectSelected(
        "<select><button><selectedcontent></button><option><script>bad</script><iframe>bad</iframe><object><b>bad</b></object><embed><span>ok</span><svg><script>bad</script><g></g></svg>",
        "<span>ok</span><svg><g></g></svg>",
    );
}

test "selectedcontent clones namespaces and template content independently" {
    var doc = try tree.parse(allocator, "<select><button><selectedcontent></button><option><svg><use xlink:href='#x'/></svg><math><mi>x</mi></math><template><b>T</b></template>", .{});
    defer doc.deinit();
    const target = doc.findFirst("selectedcontent").?;
    const svg = doc.get(target).first_child;
    const use = doc.get(svg).first_child;
    try std.testing.expectEqual(.svg, doc.get(svg).namespace);
    try std.testing.expectEqual(.svg, doc.get(use).namespace);
    try std.testing.expectEqualStrings("#x", doc.getAttr(use, "xlink:href").?);
    const source_use = doc.findFirst("use").?;
    try std.testing.expect(source_use != use);
    try std.testing.expect(doc.get(source_use).attrs.ptr == doc.get(use).attrs.ptr);
    try std.testing.expectEqualStrings("http://www.w3.org/1999/xlink", doc.namespaces.get(use).?.attributes[0]);
    const math = doc.get(svg).next_sibling;
    try std.testing.expectEqual(.mathml, doc.get(math).namespace);
    const template = doc.get(math).next_sibling;
    const source_template = doc.findFirst("template").?;
    try std.testing.expect(doc.get(template).template_content != tree.none);
    try std.testing.expect(doc.get(template).template_content != doc.get(source_template).template_content);
    const actual = try serialize.serializeInnerHtml(allocator, &doc, target, .{});
    defer allocator.free(actual);
    try std.testing.expectEqualStrings("<svg><use xlink:href=\"#x\"></use></svg><math><mi>x</mi></math><template><b>T</b></template>", actual);
}

test "selectedcontent cloning respects node and depth limits" {
    var original = try tree.parse(allocator, "<select><button><span></span></button><option><b>X</b></option></select>", .{});
    defer original.deinit();
    try std.testing.expectError(error.TooManyNodes, tree.parse(
        allocator,
        "<select><button><selectedcontent></button><option><b>X</b></option></select>",
        .{ .max_nodes = original.nodes.items.len },
    ));
    try std.testing.expectError(error.MaxDepthExceeded, tree.parse(
        allocator,
        "<select><button><selectedcontent></button><option><b>X</b></option></select>",
        .{ .max_depth = 5 },
    ));
}

test "selectedcontent copies only clonable shadow roots and gives them new hosts" {
    var doc = try tree.parse(allocator, "<select><button><selectedcontent></button><option>" ++
        "<div><template shadowrootmode=closed shadowrootclonable shadowrootserializable><b>T</b></template></div>" ++
        "<span><template shadowrootmode=open></template></span></select>", .{});
    defer doc.deinit();
    const target = doc.findFirst("selectedcontent").?;
    const host = doc.get(target).first_child;
    const shadow = doc.shadowRoot(host).?;
    try std.testing.expect(shadow != doc.shadowRoot(doc.findFirst("div").?).?);
    try std.testing.expectEqual(host, doc.get(shadow).shadow_host);
    try std.testing.expectEqual(.closed, doc.get(shadow).shadow_mode.?);
    try std.testing.expect(doc.get(shadow).shadow_serializable);
    try std.testing.expect(doc.isElementInNs(doc.get(shadow).first_child, .html, "b"));
    try std.testing.expect(doc.shadowRoot(doc.get(host).next_sibling) == null);
}
