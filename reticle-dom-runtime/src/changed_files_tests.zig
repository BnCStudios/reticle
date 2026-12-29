const std = @import("std");
const rt = @import("dom_runtime");

/// Checks which elements may need another file, by their `id`, with a plus for those that only moved,
/// and forgets them.
fn expectChanged(dom: *rt.Dom, expected: []const u8) !void {
    var seen: std.ArrayList(u8) = .empty;
    defer seen.deinit(std.testing.allocator);
    while (dom.takeChangedFile()) |changed| {
        if (changed.is_inserted and !changed.is_changed) try seen.append(std.testing.allocator, '+');
        try seen.appendSlice(std.testing.allocator, dom.getAttribute(changed.id, "id") orelse "?");
    }
    try std.testing.expectEqualStrings(expected, seen.items);
}

fn make(dom: *rt.Dom, tag: []const u8, id: []const u8) !rt.NodeId {
    const made = try dom.createElement(tag);
    try dom.setAttribute(made, "id", id);
    return made;
}

test "elements are noted once when what they show can change" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body><img id=p src=x></body>", .{});
    defer dom.deinit();
    const image = try make(&dom, "img", "i");
    const link = try make(&dom, "link", "l");
    const style = try make(&dom, "style", "s");
    const frame = try make(&dom, "iframe", "f");
    // What the parser makes is for whoever loads the document.
    try expectChanged(&dom, "");
    try dom.setAttribute(image, "src", "x");
    try dom.setAttribute(link, "href", "x");
    try dom.setAttribute(image, "src", "x");
    try expectChanged(&dom, "il");
    try dom.setAttribute(image, "alt", "x");
    try dom.setAttribute(link, "title", "x");
    try expectChanged(&dom, "");
    _ = dom.removeAttribute(image, "src");
    try expectChanged(&dom, "i");

    for ([_]rt.NodeId{ image, link, style, frame }) |id| try dom.appendChild(dom.body_id, id);
    try expectChanged(&dom, "+i+ls");
    // An iframe is between the scripts.
    try std.testing.expectEqual(frame, dom.takeChangedScript());
    try std.testing.expectEqual(null, dom.takeChangedScript());
    try dom.appendChild(dom.body_id, image);
    try dom.setAttribute(image, "src", "y");
    try dom.appendChild(dom.body_id, image);
    try expectChanged(&dom, "i");
    try dom.setTextContent(style, "a{}");
    try dom.setAttribute(style, "type", "x");
    try dom.setAttribute(frame, "srcdoc", "x");
    try expectChanged(&dom, "sf");
    const svg = try dom.createElementNs("http://www.w3.org/2000/svg", "style");
    try dom.appendChild(dom.body_id, svg);
    try expectChanged(&dom, "");
}

test "images of markup and copies are noted, but not those that were taken back" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body><div id=d></div></body>", .{ .max_nodes = 12 });
    defer dom.deinit();
    const holder = dom.getElementById("d").?;
    try dom.setInnerHTML(holder, "<p><img id=a src=x></p>");
    try expectChanged(&dom, "a");
    _ = try dom.cloneNode(holder, true);
    try expectChanged(&dom, "a");
    try std.testing.expectError(error.NodeLimitExceeded, dom.cloneNode(holder, true));
    try expectChanged(&dom, "");
    try dom.setAttribute(dom.getElementById("a").?, "src", "y");
    try expectChanged(&dom, "a");
}
