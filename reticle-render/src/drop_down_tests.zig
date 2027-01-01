const std = @import("std");
const render = @import("render");

const testing = std.testing;

/// Without a font every character is 0.6 em wide, so 10 px here.
const style = "<!doctype html><style>body { margin: 0; } select { position: absolute; left: 20px; top: 20px; margin: 0; border: 0; padding: 0; font-size: 16.6666667px; line-height: 20px; color: #000000; background: #ffffff; }</style>";

/// Lists what is drawn over the background: `x,y:text`, and `v` with a position for the arrow.
fn expectDrawn(html: []const u8, expected: []const u8) !void {
    errdefer std.debug.print("html: {s}\n", .{html});
    const source = try std.mem.concat(testing.allocator, u8, &.{ style, html });
    defer testing.allocator.free(source);
    var page = try render.buildPage(testing.allocator, source, .{ .viewport_width = 320, .viewport_height = 240 });
    defer page.deinit();

    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    for (page.render_list.commands.items) |cmd| switch (cmd.kind) {
        .draw_text => try out.writer.print("{d:.0},{d:.0}:{s};", .{ cmd.rect.x, cmd.rect.y, cmd.text }),
        .stroke_rect => try out.writer.print("v{d:.0},{d:.0};", .{ cmd.rect.x, cmd.rect.y }),
        else => {},
    };
    try testing.expectEqualStrings(expected, out.written());
}

test "a closed select shows its chosen option and an arrow, and is as wide as its widest option" {
    // The widest label, "Python", ends at 84. The arrow is in the middle of the 16 px after it.
    try expectDrawn("<select><option>3.14<option>Python</select>", "24,21:3.14;v88,28;");
    try expectDrawn("<select><option>3.14<option selected>Python</select>", "24,21:Python;v88,28;");
}

test "wrapped options supply the label and width of a closed select" {
    try expectDrawn(
        "<select><button><selectedcontent></selectedcontent></button><div><option>Python<option selected>bb</div></select>",
        "24,21:bb;v88,28;",
    );
    try expectDrawn(
        "<select><datalist><option checked>ignored</option></datalist>" ++
            "<div><optgroup disabled><span><option>aa</option></span></optgroup><option>bb</option></div>" ++
            "<selectedcontent><option checked>ignored</option></selectedcontent></select>",
        "24,21:bb;v48,28;",
    );
}

test "selectedcontent copies leave room for the rest of the page" {
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    try html.appendSlice(testing.allocator, "<select>");
    for (0..320) |_| try html.appendSlice(testing.allocator, "<selectedcontent></selectedcontent>");
    try html.appendSlice(testing.allocator, "<option>");
    for (0..320) |_| try html.appendSlice(testing.allocator, "<span></span>");
    try html.appendSlice(testing.allocator, "</option></select><p id=end>End</p>");

    var page = try render.buildPage(testing.allocator, html.items, .{});
    defer page.deinit();
    try testing.expect(page.findLayoutNodeById("end") != null);
}

test "option styles inherit disabledness through wrappers but not across a select" {
    var page = try render.buildPage(testing.allocator, style ++
        "<style>option:disabled { color: #120000 } option:enabled { color: #340000 }</style>" ++
        "<optgroup disabled><select multiple>" ++
        "<optgroup disabled><div><option id=a>A</option></div></optgroup>" ++
        "<div><option id=b>B</option></div></select></optgroup>", .{});
    defer page.deinit();

    const a = page.findLayoutNodeById("a").?;
    const b = page.findLayoutNodeById("b").?;
    try testing.expectEqual(0x12, page.tree.nodes.items[a].style.color.r);
    try testing.expectEqual(0x34, page.tree.nodes.items[b].style.color.r);
}

test "a list box hides only the unselected copies in selectedcontent" {
    var page = try render.buildPage(testing.allocator, style ++
        "<select multiple><selectedcontent></selectedcontent><option>aa<option selected>bb<option checked>cc</select>", .{});
    defer page.deinit();

    const copies = page.doc.get(page.doc.findFirst("selectedcontent").?);
    try testing.expect(page.ownBox(page.doc.findFirst("option").?) != null);
    try testing.expect(page.ownBox(copies.first_child) == null);
    try testing.expect(page.ownBox(page.doc.get(copies.first_child).next_sibling) != null);
    try testing.expect(page.ownBox(copies.last_child) != null);
}

test "the option that a select shows follows the reset rules of HTML" {
    // What a person or script chose is `checked` in a live page, and comes before the markup.
    try expectDrawn("<select><option checked>aa<option selected>bb</select>", "24,21:aa;v48,28;");
    try expectDrawn("<select><option selected>aa<option selected>bb</select>", "24,21:bb;v48,28;");
    try expectDrawn("<select><option disabled>aa<option>bb</select>", "24,21:bb;v48,28;");
    try expectDrawn("<select><optgroup label=group><option>aa</optgroup><option>bb</select>", "24,21:aa;v48,28;");
    try expectDrawn("<select><option label=ll>\n text </select>", "24,21:ll;v48,28;");
    try expectDrawn("<select><option>\n a \n b\n</select>", "24,21:a b;v58,28;");
    try expectDrawn("<select></select>", "v28,28;");
}

test "a select without the look of the platform has no arrow, and a list box shows all options" {
    try expectDrawn("<select style='appearance: none'><option>aa<option>bb</select>", "20,21:aa;");
    try expectDrawn("<select style='-webkit-appearance: none'><option>aa<option>bb</select>", "20,21:aa;");
    try expectDrawn("<select multiple style='line-height: 20px'><option>aa<option>bb</select>", "22,21:aa;22,42:bb;");
}
