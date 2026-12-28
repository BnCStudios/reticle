//! What cannot be put where, names and namespaces, and the landmarks of the document.

const std = @import("std");
const rt = @import("dom_runtime");

const testing = std.testing;
const none = rt.none;

fn load(html: []const u8) !rt.Dom {
    return rt.Dom.loadHtml(testing.allocator, html, .{});
}

test "a document takes one doctype and after it one element" {
    var doc = try load("<!doctype html><html><head></head><body><p id=p>x</p></body></html>");
    defer doc.deinit();
    const doctype = doc.get(doc.root).?.first_child;
    const html = doc.html_id;
    const element = try doc.createElement("i");
    const text = try doc.createTextNode("x");
    const comment = try doc.createComment("c");
    const other = try doc.createDoctype("other");
    const p = doc.getElementById("p").?;

    try testing.expectEqual(rt.Obstacle.second_element, doc.obstacle(doc.root, element, none, none).?);
    try testing.expectEqual(null, doc.obstacle(doc.root, element, none, html));
    try testing.expectEqual(rt.Obstacle.element_before_doctype, doc.obstacle(doc.root, element, doctype, html).?);
    try testing.expectEqual(rt.Obstacle.second_doctype, doc.obstacle(doc.root, other, html, none).?);
    try testing.expectEqual(rt.Obstacle.doctype_after_element, doc.obstacle(doc.root, other, none, none).?);
    try testing.expectEqual(rt.Obstacle.element_before_doctype, doc.obstacle(doc.root, element, doctype, none).?);
    try testing.expectEqual(rt.Obstacle.doctype_after_element, doc.obstacle(doc.root, other, none, doctype).?);
    try testing.expectEqual(null, doc.obstacle(doc.root, other, html, doctype));
    try testing.expectEqual(text, doc.obstacle(doc.root, text, none, none).?.wrong_kind);
    try testing.expectEqual(null, doc.obstacle(doc.root, comment, none, none));
    try testing.expectEqual(null, doc.obstacle(doc.root, html, none, none));

    try testing.expectEqual(other, doc.obstacle(p, other, none, none).?.wrong_kind);
    try testing.expectEqual(null, doc.obstacle(p, text, none, none));
    try testing.expectEqual(rt.Obstacle.contains_parent, doc.obstacle(p, html, none, none).?);
    try testing.expectEqual(rt.Obstacle.contains_parent, doc.obstacle(p, p, none, none).?);
    try testing.expectEqual(rt.Obstacle.no_parent, doc.obstacle(text, element, none, none).?);
    try testing.expectEqual(rt.Obstacle.no_parent, doc.obstacle(none, element, none, none).?);
}

test "a fragment is judged by its children" {
    var doc = try load("<html><body></body></html>");
    defer doc.deinit();
    const fragment = try doc.createDocumentFragment();
    try testing.expectEqual(null, doc.obstacle(doc.root, fragment, none, none));
    try doc.appendChild(fragment, try doc.createComment("c"));
    try testing.expectEqual(null, doc.obstacle(doc.root, fragment, none, none));
    try doc.appendChild(fragment, try doc.createElement("i"));
    try testing.expectEqual(rt.Obstacle.second_element, doc.obstacle(doc.root, fragment, none, none).?);
    try testing.expectEqual(null, doc.obstacle(doc.root, fragment, none, doc.html_id));
    try doc.appendChild(fragment, try doc.createElement("b"));
    try testing.expectEqual(rt.Obstacle.second_element, doc.obstacle(doc.root, fragment, none, doc.html_id).?);
    const text = try doc.createTextNode("x");
    try doc.insertBefore(fragment, text, doc.get(fragment).?.first_child);
    try testing.expectEqual(text, doc.obstacle(doc.root, fragment, none, doc.html_id).?.wrong_kind);
    try testing.expectEqual(null, doc.obstacle(doc.body_id, fragment, none, none));
}

test "which names elements and attributes can have" {
    for ([_][]const u8{ "a", "x-y", "a:b", "_a", ":", "a\"b", "é", "_1", "a<b" }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expect(rt.names.isValidElementName(name));
    }
    for ([_][]const u8{ "", "1", "-a", "a b", "a/b", "a>b", "a\x00", "_a\"", "<" }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expect(!rt.names.isValidElementName(name));
    }
    for ([_][]const u8{ "a", "1", "@x", "a<b", "\"" }) |name| try testing.expect(rt.names.isValidAttributeName(name));
    for ([_][]const u8{ "", "a b", "a=b", "a/b", "a>b", "a\x00", "\t" }) |name| try testing.expect(!rt.names.isValidAttributeName(name));
}

test "elements keep their namespace and the case of their name, and those of HTML lose that of attributes" {
    var doc = try load("<html><body><svg viewBox='0 0 1 1'><path id=p /></svg></body></html>");
    defer doc.deinit();
    const path = doc.get(doc.getElementById("p").?).?;
    try testing.expectEqualStrings(rt.names.svg, rt.names.namespaceOf(path).?);
    try testing.expectEqualStrings(rt.names.html, rt.names.namespaceOf(doc.get(doc.body_id).?).?);

    const html = try doc.createElementNs(rt.names.html, "DIV");
    const svg = try doc.createElementNs(rt.names.svg, "x:linearGradient");
    const bare = try doc.createElementNs(null, "Bare");
    try testing.expectEqualStrings("DIV", doc.get(html).?.tag);
    try testing.expectEqualStrings("linearGradient", rt.names.localName(doc.get(svg).?));
    try testing.expectEqualStrings("x", rt.names.prefix(doc.get(svg).?).?);
    try testing.expectEqual(null, rt.names.prefix(doc.get(html).?));
    try testing.expectEqual(null, rt.names.namespaceOf(doc.get(bare).?));

    try doc.setAttribute(svg, "viewBox", "0");
    try doc.setAttribute(html, "viewBox", "0");
    try testing.expectEqualStrings("viewBox", doc.get(svg).?.attrs.items[0].name);
    try testing.expectEqualStrings("viewbox", doc.get(html).?.attrs.items[0].name);

    const copy = doc.get(try doc.cloneNode(bare, false)).?;
    try testing.expectEqual(null, rt.names.namespaceOf(copy));
    try testing.expectEqualStrings("Bare", copy.tag);
}

test "the landmarks follow the tree" {
    var doc = try load("<html><head></head><body></body></html>");
    defer doc.deinit();
    const old_body = doc.body_id;
    const new_body = try doc.createElement("body");
    _ = try doc.replaceChild(doc.html_id, new_body, old_body);
    doc.refreshLandmarks();
    try testing.expectEqual(new_body, doc.body_id);
    _ = try doc.removeChild(doc.html_id, doc.head_id);
    doc.refreshLandmarks();
    try testing.expectEqual(none, doc.head_id);
    try testing.expectEqual(new_body, doc.body_id);
    _ = try doc.removeChild(doc.root, doc.html_id);
    doc.refreshLandmarks();
    try testing.expectEqual(none, doc.html_id);
    try testing.expectEqual(none, doc.body_id);

    const html = try doc.createElement("html");
    const body = try doc.createElement("body");
    try doc.appendChild(html, body);
    try doc.appendChild(doc.root, html);
    doc.refreshLandmarks();
    try testing.expectEqual(html, doc.html_id);
    try testing.expectEqual(body, doc.body_id);
    const head = try doc.createElement("head");
    try doc.insertBefore(html, head, body);
    doc.refreshLandmarks();
    try testing.expectEqual(head, doc.head_id);

    try testing.expect(!doc.landmarks_changed);
    const div = try doc.createElement("div");
    try doc.appendChild(body, div);
    _ = try doc.removeChild(body, div);
    try testing.expect(!doc.landmarks_changed);
}

test "changes of attributes alone are counted" {
    var doc = try load("<html><body><p id=p></p></body></html>");
    defer doc.deinit();
    const p = doc.getElementById("p").?;
    const generation = doc.generation;
    const attributes = doc.attribute_changes;
    try doc.setAttribute(p, "title", "a");
    try doc.setAttribute(p, "title", "b");
    try testing.expect(doc.removeAttribute(p, "title"));
    try testing.expectEqual(doc.generation - generation, doc.attribute_changes - attributes);
    try testing.expect(doc.attribute_changes != attributes);
    const counted = doc.attribute_changes;
    try doc.appendChild(p, try doc.createElement("i"));
    try testing.expectEqual(counted, doc.attribute_changes);
}

test "nodes that go into a document together are judged together" {
    var doc = try load("<!doctype html><html><body></body></html>");
    defer doc.deinit();
    const doctype = doc.get(doc.root).?.first_child;
    const html = doc.html_id;
    const i = try doc.createElement("i");
    const b = try doc.createElement("b");
    const comment = try doc.createComment("c");
    const text = try doc.createTextNode("x");
    const other = try doc.createDoctype("other");
    const fragment = try doc.createDocumentFragment();

    try testing.expectEqual(null, doc.obstacleOf(doc.root, &.{ doctype, comment, html }, none, none));
    try testing.expectEqual(null, doc.obstacleOf(doc.root, &.{ comment, i }, none, html));
    try testing.expectEqual(rt.Obstacle.second_element, doc.obstacleOf(doc.root, &.{ i, b }, none, html).?);
    try testing.expectEqual(rt.Obstacle.doctype_after_element, doc.obstacleOf(doc.root, &.{ html, doctype }, none, none).?);
    try testing.expectEqual(rt.Obstacle.second_doctype, doc.obstacleOf(doc.root, &.{ doctype, other }, html, none).?);
    try testing.expectEqual(text, doc.obstacleOf(doc.root, &.{ comment, text }, none, none).?.wrong_kind);
    try doc.appendChild(fragment, i);
    try testing.expectEqual(null, doc.obstacleOf(doc.root, &.{ comment, fragment }, none, html));
    try testing.expectEqual(rt.Obstacle.second_element, doc.obstacleOf(doc.root, &.{ fragment, b }, none, html).?);
    try testing.expectEqual(rt.Obstacle.contains_parent, doc.obstacleOf(doc.body_id, &.{ comment, html }, none, none).?);
}

test "attributes are told apart by namespace and local name" {
    var doc = try load("<html><body><p id=p class=c title=t></p></body></html>");
    defer doc.deinit();
    const id = doc.getElementById("p").?;
    const uri = "urn:x";
    try doc.setAttributeNs(id, uri, "a:title", "1");
    try doc.setAttributeNs(id, uri, "b:title", "2");
    const p = doc.get(id).?;
    try testing.expectEqual(4, p.attrs.items.len);
    try testing.expectEqualStrings("t", doc.getAttribute(id, "title").?);
    const own = p.attrs.items[rt.attributes.findNs(p, uri, "title").?];
    try testing.expectEqualStrings("a:title", own.name);
    try testing.expectEqualStrings("a", own.prefix().?);
    try testing.expectEqualStrings("title", own.localName());
    try testing.expectEqualStrings("2", own.value);
    try testing.expectEqual(null, rt.attributes.findNs(p, null, "a:title"));
    try testing.expectEqual(null, rt.attributes.findNs(p, "urn:y", "title"));
    try testing.expectEqual(null, rt.attributes.find(p, "A:title"));

    const copy = doc.get(try doc.cloneNode(id, false)).?;
    try testing.expectEqualStrings(uri, copy.attrs.items[rt.attributes.findNs(copy, uri, "title").?].uri().?);
    try testing.expect(doc.removeAttributeAt(id, rt.attributes.findNs(p, uri, "title").?));
    try testing.expectEqualStrings("t", doc.getAttribute(id, "title").?);
}

test "the case of names matters outside of HTML" {
    var doc = try load("<html><body></body></html>");
    defer doc.deinit();
    const svg = try doc.createElementNs(rt.names.svg, "svg");
    try doc.setAttribute(svg, "viewBox", "a");
    try doc.setAttribute(svg, "viewbox", "b");
    try testing.expectEqualStrings("a", doc.getAttribute(svg, "viewBox").?);
    try testing.expect(doc.removeAttribute(svg, "viewbox"));
    try testing.expect(!doc.removeAttribute(svg, "viewbox"));
    try testing.expectEqualStrings("a", doc.getAttribute(svg, "viewBox").?);
}

test "an empty namespace is none" {
    var doc = try load("<html><body></body></html>");
    defer doc.deinit();
    try testing.expectEqual(null, rt.names.namespaceOf(doc.get(try doc.createElementNs("", "p")).?));
}

test "creating named nodes without memory leaks nothing" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var doc = try rt.Dom.loadHtml(allocator, "<html><body><svg></svg></body></html>", .{});
            defer doc.deinit();
            _ = try doc.createDoctype("html");
            const svg = try doc.createElementNs(rt.names.svg, "g");
            try doc.setAttributeNs(svg, rt.names.xlink, "xlink:href", "#a");
            _ = try doc.cloneNode(svg, true);
            _ = try doc.createElementNs(null, "g");
        }
    }.run, .{});
}
