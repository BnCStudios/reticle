const std = @import("std");
const rt = @import("dom_runtime");

const Dom = rt.Dom;
const NodeId = rt.NodeId;
const testing = std.testing;

const kb: [1000]u8 = @splat('x');

const Way = enum { attribute, attribute_name, text, added_text, comment, copy, value, nonce, applied_style, edited_sheet, linked_sheet, sheet_media, inner_html, old_value };

fn keep(doc: *Dom, way: Way, given: NodeId, i: usize) !void {
    var name: [1010]u8 = undefined;
    const id = if (way == .value) try doc.createElement("textarea") else if (way == .attribute or way == .old_value) given else try doc.createElement("b");
    switch (way) {
        .attribute => try doc.setAttribute(id, try std.fmt.bufPrint(&name, "a{d}", .{i}), &kb),
        .attribute_name => try doc.setAttribute(id, &kb, ""),
        .text => _ = try doc.createTextNode(&kb),
        .added_text => try doc.appendText(try doc.createTextNode("x"), &kb),
        .comment => _ = try doc.createComment(&kb),
        .copy => {
            try doc.setAttribute(given, "title", &kb);
            _ = try doc.cloneNode(given, false);
        },
        .value => try rt.forms.setValue(doc, id, &kb),
        .nonce => try doc.setNonce(id, &kb),
        .applied_style => try doc.setStyleText(id, &kb),
        .edited_sheet => try doc.setSheetText(id, &kb),
        .linked_sheet => try doc.setLinkedSheet(id, .{ .text = &kb, .address = "" }),
        .sheet_media => try doc.setSheetMedia(id, &kb),
        .inner_html => try doc.setInnerHTML(id, "<i title=" ++ kb ++ "></i>"),
        .old_value => try doc.setAttribute(id, "title", &kb),
    }
}

fn ignore(_: ?*anyopaque, _: []const rt.MutationRecord, _: *rt.MutationObserver) void {}

test "the first HTML load checks all node text before making the live copies" {
    const input = "<select><selectedcontent></selectedcontent><option><svg xlink:href='v'>xy</svg></option></select>";
    const copy = "svgxlink:hrefvxy".len + rt.names.svg.len + rt.names.xlink.len;
    const bytes = "htmlheadbodyselectselectedcontentoption".len + 2 * copy;
    var doc = try Dom.loadHtml(testing.allocator, input, .{ .max_text_bytes = bytes });
    defer doc.deinit();
    try testing.expectError(error.TextLimitExceeded, Dom.loadHtml(testing.allocator, input, .{ .max_text_bytes = bytes - 1 }));
}

test "HTML loads enforce the configured selectedcontent copy budgets" {
    const input = "<select><selectedcontent></selectedcontent><option><b a=v>X</b></option></select>";
    const bytes = "bavX".len;
    var doc = try Dom.loadHtml(testing.allocator, input, .{ .max_clone_bytes = bytes, .max_clone_attrs = 1 });
    defer doc.deinit();
    try testing.expectError(error.OutputTooLarge, Dom.loadHtml(testing.allocator, input, .{ .max_clone_bytes = bytes - 1 }));
    try testing.expectError(error.TooManyAttributes, Dom.loadHtml(testing.allocator, input, .{ .max_clone_attrs = 0 }));
}

test "whatever keeps text counts for the limit" {
    for (std.enums.values(Way)) |way| {
        errdefer std.debug.print("{s}\n", .{@tagName(way)});
        var doc = try Dom.loadHtml(testing.allocator, "<p id=p>x</p>", .{ .max_text_bytes = 20_000 });
        defer doc.deinit();
        var observer = rt.MutationObserver.init(testing.allocator, ignore, null);
        defer observer.deinit();
        const p = doc.getElementById("p").?;
        if (way == .old_value) try observer.observe(&doc, p, .{ .attribute_old_value = true });
        var i: usize = 0;
        while (i < 40) : (i += 1) keep(&doc, way, p, i) catch |err| {
            try testing.expectEqual(error.TextLimitExceeded, err);
            break;
        };
        // Near the limit the document is counted again only after an eighth of it.
        try testing.expect(i >= 17 and i <= 23);
    }
}

test "what is gone makes room again" {
    var doc = try Dom.loadHtml(testing.allocator, "<p id=p>x</p>", .{ .max_text_bytes = 20_000 });
    defer doc.deinit();
    const p = doc.getElementById("p").?;
    for (0..200) |_| {
        try doc.setAttribute(p, "title", &kb);
        try doc.setTextContent(p, &kb);
        _ = doc.freeUnkept();
    }
    try testing.expectError(error.TextLimitExceeded, doc.setAttribute(p, "title", &(kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb ++ kb)));
    try testing.expectEqualStrings(&kb, doc.getAttribute(p, "title").?);
}
