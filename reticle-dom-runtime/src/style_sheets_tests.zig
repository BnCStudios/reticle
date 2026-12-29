const std = @import("std");
const rt = @import("dom_runtime");

const testing = std.testing;

fn expectSheet(dom: *const rt.Dom, id: rt.NodeId, text: ?[]const u8, media: []const u8) !void {
    const got = try dom.sheetText(testing.allocator, id);
    defer if (got) |known| testing.allocator.free(known);
    if (text) |expected| try testing.expectEqualStrings(expected, got.?) else try testing.expectEqual(null, got);
    try testing.expectEqualStrings(media, dom.sheetMedia(id));
}

test "what script did to a style sheet counts until its element changes" {
    var dom = try rt.Dom.loadHtml(testing.allocator, "<style id=a media=print>a{}</style><style id=b type=text/plain>b{}</style>", .{});
    defer dom.deinit();
    const a = dom.getElementById("a").?;
    try expectSheet(&dom, a, "a{}", "print");
    try expectSheet(&dom, dom.getElementById("b").?, null, "");

    const version = dom.get(a).?.sheet_version;
    const generation = dom.generation;
    try dom.setSheetText(a, "c{}");
    try dom.setSheetMedia(a, "screen");
    try dom.setSheetDisabled(a, true);
    try testing.expectEqual(generation + 3, dom.generation);
    try dom.setSheetDisabled(a, true);
    try testing.expectEqual(generation + 3, dom.generation);
    try expectSheet(&dom, a, "c{}", "screen");
    try testing.expect(dom.isSheetDisabled(a));

    // The attribute takes the media back, even when it says the same as before.
    try dom.setAttribute(a, "title", "x");
    try expectSheet(&dom, a, "c{}", "screen");
    try dom.setAttribute(a, "media", "print");
    try expectSheet(&dom, a, "c{}", "print");
    try dom.setSheetMedia(a, "");
    try testing.expect(dom.removeAttribute(a, "media"));
    try dom.setAttribute(a, "media", "tty");
    try expectSheet(&dom, a, "c{}", "tty");
    try testing.expectEqual(version, dom.get(a).?.sheet_version);

    // A new text, also twice before anybody looks, and another place make a new sheet.
    try dom.appendChild(a, try dom.createTextNode("d{}"));
    try expectSheet(&dom, a, "a{}d{}", "tty");
    try testing.expect(!dom.isSheetDisabled(a));
    try testing.expect(version != dom.get(a).?.sheet_version);
    for (0..2) |_| {
        try dom.setSheetText(a, "c{}");
        const before = dom.get(a).?.sheet_version;
        try dom.appendChild(dom.body_id, a);
        try testing.expect(before != dom.get(a).?.sheet_version);
        try expectSheet(&dom, a, "a{}d{}", "tty");
    }
    // A copy has none of it.
    try dom.setSheetText(a, "c{}");
    try expectSheet(&dom, try dom.cloneNode(a, true), "a{}d{}", "tty");
}

test "a link has the sheet that was loaded for it" {
    var dom = try rt.Dom.loadHtml(testing.allocator, "<link id=a rel=stylesheet media=all>", .{});
    defer dom.deinit();
    const a = dom.getElementById("a").?;
    try testing.expect(!dom.hasSheet(a));
    const version = dom.get(a).?.sheet_version;
    try dom.setLinkedSheet(a, .{ .text = "a{}", .address = "http://x/a.css" });
    try testing.expect(version != dom.get(a).?.sheet_version);
    try expectSheet(&dom, a, "a{}", "all");
    try dom.setSheetText(a, "b{}");
    try expectSheet(&dom, a, "b{}", "all");
    try dom.setLinkedSheet(a, .{ .text = "c{}", .address = "", .is_readable = false });
    try expectSheet(&dom, a, "c{}", "all");
    try dom.setLinkedSheet(a, null);
    try expectSheet(&dom, a, null, "all");
    try testing.expectError(error.InvalidNode, dom.setLinkedSheet(9999, null));
}

test "running out of memory leaves the sheets as they were" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var dom = try rt.Dom.loadHtml(allocator, "<style id=a>a{}</style><link id=b>", .{});
            defer dom.deinit();
            const a = dom.getElementById("a").?;
            const b = dom.getElementById("b").?;
            try dom.setSheetText(a, "c{}");
            try dom.setSheetMedia(a, "print");
            try dom.setLinkedSheet(b, .{ .text = "d{}", .address = "x" });
            try dom.setLinkedSheet(b, .{ .text = "e{}", .address = "y" });
        }
    }.run, .{});
}
