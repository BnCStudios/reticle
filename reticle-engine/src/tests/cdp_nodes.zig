//! What a client asks of single nodes, by handles and by numbers.

const std = @import("std");
const Client = @import("cdp_client.zig").Client;

const testing = std.testing;

const page =
    \\<!doctype html><style>body { margin: 0 } #far { margin-top: 1500px } div, p, input { box-sizing: border-box; width: 100px; height: 40px; margin-left: 10px }
    \\#box { padding: 4px 3px; border: 2px solid; margin-bottom: 5px } #list { height: 100px; overflow: auto } #list p { height: 80px; margin: 0 }</style>
    \\<div id=box></div><div id=list><p id=a>a<p id=b>b</div><span id=gone hidden>x</span><div id=far></div><div style="height: 1000px"></div>
;

/// Makes a handle of an element, and returns its name.
fn handle(c: *Client, id: []const u8) ![]const u8 {
    const a = c.arena.allocator();
    const answer = try c.send(try std.fmt.allocPrint(a, "Runtime.evaluate {{\"expression\":\"document.getElementById('{s}')\"}}", .{id}));
    const at = std.mem.indexOf(u8, answer, "obj-").?;
    return answer[at..std.mem.indexOfScalarPos(u8, answer, at, '"').?];
}

fn expectOf(c: *Client, method: []const u8, id: []const u8, answer: []const u8) !void {
    try c.expect(try std.fmt.allocPrint(c.arena.allocator(), "{s} {{\"objectId\":\"{s}\"}}", .{ method, try handle(c, id) }), answer);
}

test "a node by its handle, its number and back" {
    var c: Client = try .init(.{});
    defer c.deinit();
    const a = c.arena.allocator();
    try c.engine.navigateHtml("https://site.example/#x", page);
    const number = c.engine.state.devtools.numberOf(c.engine.dom().getElementById("list").?);
    try expectOf(&c, "DOM.describeNode", "list", try std.fmt.allocPrint(a, "\"result\":{{\"node\":{{\"nodeId\":0,\"backendNodeId\":{d},\"nodeType\":1,\"nodeName\":\"DIV\",\"localName\":\"div\",\"nodeValue\":\"\",\"childNodeCount\":2,\"attributes\":[\"id\",\"list\"]}}}}", .{number}));
    const again = try c.send(try std.fmt.allocPrint(a, "DOM.resolveNode {{\"backendNodeId\":{d},\"executionContextId\":2}}", .{number}));
    try testing.expectEqualStrings("\"result\":{\"object\":{\"type\":\"object\",\"subtype\":\"node\",\"className\":\"HTMLDivElement\",\"description\":\"div#list\",\"objectId\":\"obj-2\"}}", again);
    try c.expect("Runtime.callFunctionOn {\"functionDeclaration\":\"function(other) { return this === other }\",\"objectId\":\"obj-1\",\"arguments\":[{\"objectId\":\"obj-2\"}]}", "\"result\":{\"result\":{\"type\":\"boolean\",\"value\":true}}");

    const root = try std.fmt.allocPrint(a, "\"result\":{{\"node\":{{\"nodeId\":0,\"backendNodeId\":{d},\"nodeType\":9,\"nodeName\":\"#document\",\"localName\":\"\",\"nodeValue\":\"\",\"childNodeCount\":2,\"documentURL\":\"https://site.example/#x\",\"baseURL\":\"https://site.example/#x\",\"xmlVersion\":\"\",\"compatibilityMode\":\"NoQuirksMode\"}}}}", .{c.engine.state.devtools.numberOf(c.engine.dom().root)});
    _ = try c.send("Runtime.evaluate {\"expression\":\"document\"}");
    try c.expect("DOM.describeNode {\"objectId\":\"obj-3\"}", root);

    const refused = "\"error\":{\"code\":-32000,\"message\":\"";
    try c.expect("DOM.describeNode", refused ++ "Either nodeId, backendNodeId or objectId must be specified\"}");
    try c.expect("DOM.describeNode {\"backendNodeId\":99999}", refused ++ "Could not find node with given id\"}");
    _ = try c.send("Runtime.evaluate {\"expression\":\"({})\"}");
    try c.expect("DOM.describeNode {\"objectId\":\"obj-4\"}", refused ++ "Object id doesn't reference a Node\"}");
    try c.expect("DOM.setFileInputFiles {\"files\":[\"/a\"],\"objectId\":\"obj-1\"}", refused ++ "File inputs cannot be filled yet\"}");
}

test "where the viewport shows a node" {
    var c: Client = try .init(.{ .viewport_width = 400, .viewport_height = 300 });
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/", page);
    try expectOf(&c, "DOM.getContentQuads", "box", "\"result\":{\"quads\":[[10,0,110,0,110,40,10,40]]}");
    try expectOf(&c, "DOM.getBoxModel", "box", "\"result\":{\"model\":{\"content\":[15,6,105,6,105,34,15,34],\"padding\":[12,2,108,2,108,38,12,38],\"border\":[10,0,110,0,110,40,10,40],\"margin\":[0,0,110,0,110,45,0,45],\"width\":100,\"height\":40}}");
    _ = try c.engine.scroll(0, 30);
    try expectOf(&c, "DOM.getContentQuads", "box", "\"result\":{\"quads\":[[10,-30,110,-30,110,10,10,10]]}");
    try expectOf(&c, "DOM.getContentQuads", "gone", "\"error\":{\"code\":-32000,\"message\":\"Could not compute content quads.\"}");
    try expectOf(&c, "DOM.getBoxModel", "gone", "\"error\":{\"code\":-32000,\"message\":\"Could not compute box model.\"}");
}

test "scrolling to a node only if it is needed" {
    var c: Client = try .init(.{ .viewport_width = 400, .viewport_height = 300 });
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/", page);
    const at = "[scrollY, document.getElementById('list').scrollTop].join()";
    try expectOf(&c, "DOM.scrollIntoViewIfNeeded", "box", "\"result\":{}");
    try c.value(at, "0,0");
    // Partly in sight: as far as needed.
    try expectOf(&c, "DOM.scrollIntoViewIfNeeded", "b", "\"result\":{}");
    try c.value(at, "0,60");
    // Out of sight: to the middle.
    try expectOf(&c, "DOM.scrollIntoViewIfNeeded", "far", "\"result\":{}");
    try c.value("'' + document.getElementById('far').getBoundingClientRect().top", "130");
    try expectOf(&c, "DOM.scrollIntoViewIfNeeded", "gone", "\"error\":{\"code\":-32000,\"message\":\"Node does not have a layout object\"}");
    _ = try c.send("Runtime.evaluate {\"expression\":\"document.createElement('p')\"}");
    try c.expect("DOM.scrollIntoViewIfNeeded {\"objectId\":\"obj-5\"}", "\"error\":{\"code\":-32000,\"message\":\"Node is detached from document\"}");
}

test "scrolling to a part of a node" {
    var c: Client = try .init(.{ .viewport_width = 400, .viewport_height = 300 });
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/", "<!doctype html><style>body { margin: 0 }</style><div id=tall style=\"height: 2000px; border: 5px solid; padding: 7px\"></div>");
    const Part = struct {
        fn expect(client: *Client, rect: []const u8, answer: []const u8, y: []const u8) !void {
            try client.expect(try std.fmt.allocPrint(client.arena.allocator(), "DOM.scrollIntoViewIfNeeded {{\"objectId\":\"{s}\",\"rect\":{s}}}", .{ try handle(client, "tall"), rect }), answer);
            try client.value("'' + scrollY", y);
        }
    };
    try Part.expect(&c, "{\"x\":0,\"y\":100,\"width\":10,\"height\":10}", "\"result\":{}", "0");
    try Part.expect(&c, "{\"x\":0,\"y\":295,\"width\":10,\"height\":10.0}", "\"result\":{}", "5");
    try Part.expect(&c, "{\"x\":0,\"y\":1000,\"width\":0,\"height\":0}", "\"result\":{}", "850");
    const wrong = "\"error\":{\"code\":-32602,\"message\":\"rect: four numbers are required\"}";
    try Part.expect(&c, "{\"x\":0,\"y\":0,\"width\":1}", wrong, "850");
    try Part.expect(&c, "{\"x\":0,\"y\":1e300,\"width\":1,\"height\":1}", wrong, "850");
    try Part.expect(&c, "[]", wrong, "850");
}
