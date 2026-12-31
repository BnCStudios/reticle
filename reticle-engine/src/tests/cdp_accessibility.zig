//! How clients find elements by their names and roles.

const std = @import("std");
const Client = @import("cdp_client.zig").Client;

const testing = std.testing;

const page =
    \\<!doctype html><title>Names</title><style>.gone { display: none } .unseen { visibility: hidden }</style>
    \\<label id=l1 for=email>E-mail <b>address</b></label><input id=email placeholder=you>
    \\<label id=l2>City <input id=city title=town></label>
    \\<span id=by>First</span><i id=by2>half</i><input id=named aria-labelledby="by missing by2" aria-label=other>
    \\<button id=go>  Go
    \\ <b>now</b><span hidden>never</span><img alt=quickly></button>
    \\<div class=gone><button id=go2>Go now quickly</button></div><button id=go3 class=unseen>Go now quickly</button>
    \\<div aria-hidden=true><button id=go4>Go now quickly</button></div>
    \\<div role="button link" id=go5>Go <div>now</div><p>quickly</p></div>
    \\<input id=send type=submit><input id=find type=search placeholder=Find><input id=many type=number title=Many>
    \\<h2 id=h><a id=a href=/>News</a></h2><p id=p>News</p><div id=host></div>
    \\<script>document.getElementById('host').attachShadow({ mode: 'open' }).innerHTML = '<button id=in>Inside</button>'</script>
;

/// Asks inside `within`, a script, and returns the ids of the elements, with a text as `"text"`.
fn found(c: *Client, within: []const u8, params: []const u8) ![]const u8 {
    const a = c.arena.allocator();
    const made = try c.send(try std.fmt.allocPrint(a, "Runtime.evaluate {{\"expression\":{f}}}", .{std.json.fmt(within, .{})}));
    const at = std.mem.indexOf(u8, made, "obj-").?;
    const answer = try c.send(try std.fmt.allocPrint(a, "Accessibility.queryAXTree {{\"objectId\":\"{s}\"{s}}}", .{ made[at..std.mem.indexOfScalarPos(u8, made, at, '"').?], params }));
    const parsed = try std.json.parseFromSliceLeaky(std.json.Value, a, try std.fmt.allocPrint(a, "{{{s}}}", .{answer}), .{});
    var out: std.ArrayList(u8) = .empty;
    for (parsed.object.get("result").?.object.get("nodes").?.array.items) |node| {
        if (out.items.len > 0) try out.append(a, ' ');
        const dom = c.engine.dom();
        const id = c.engine.state.devtools.nodeAt(node.object.get("backendDOMNodeId").?.integer).?;
        try testing.expect(!node.object.get("ignored").?.bool);
        const role = node.object.get("role").?.object.get("value").?.string;
        if (dom.get(id).?.kind == .element) try out.print(a, "{s}:{s}", .{ dom.getAttribute(id, "id") orelse "?", role }) else try out.appendSlice(a, role);
    }
    return out.items;
}

fn expectFound(c: *Client, params: []const u8, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, try found(c, "document", params));
}

test "elements by the names that labels, attributes and their own text give them" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/", page);
    try expectFound(&c, ",\"accessibleName\":\"E-mail address\"", "email:textbox");
    try expectFound(&c, ",\"accessibleName\":\"City\"", "StaticText city:textbox");
    try expectFound(&c, ",\"accessibleName\":\"First half\"", "named:textbox");
    try expectFound(&c, ",\"accessibleName\":\"Submit\"", "send:button");
    try expectFound(&c, ",\"accessibleName\":\"Find\",\"role\":\"searchbox\"", "find:searchbox");
    try expectFound(&c, ",\"accessibleName\":\"Many\",\"role\":\"spinbutton\"", "many:spinbutton");
    try expectFound(&c, ",\"accessibleName\":\"News\"", "h:heading a:link StaticText StaticText");
    try expectFound(&c, ",\"accessibleName\":\"Inside\",\"role\":\"button\"", "in:button");
    try expectFound(&c, ",\"accessibleName\":\"Names\"", "RootWebArea");
    try expectFound(&c, ",\"accessibleName\":\"nobody\"", "");
}

test "what is not shown has no place among them" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/", page);
    try expectFound(&c, ",\"accessibleName\":\"Go now quickly\"", "go:button go5:button");
    try expectFound(&c, ",\"role\":\"button\"", "go:button go5:button send:button in:button");
    try testing.expectEqualStrings("a:link", try found(&c, "document.getElementById('h')", ",\"role\":\"link\""));
    try testing.expectEqualStrings("h:heading a:link StaticText", try found(&c, "document.getElementById('h')", ""));
    try testing.expectEqualStrings("", try found(&c, "document.getElementById('h').cloneNode(true)", ""));
    try c.expect("Accessibility.queryAXTree {\"role\":\"link\"}", "\"error\":{\"code\":-32000,\"message\":\"Either nodeId, backendNodeId or objectId must be specified\"}");
}

test "names that name each other come to an end" {
    var c: Client = try .init(.{});
    defer c.deinit();
    const a = c.arena.allocator();
    var html: std.ArrayList(u8) = .empty;
    try html.appendSlice(a, "<!doctype html><button id=x aria-labelledby='");
    for (0..3000) |_| try html.appendSlice(a, "y ");
    try html.appendSlice(a, "'></button><div id=y>");
    for (0..3000) |_| try html.appendSlice(a, "<b></b>");
    try html.appendSlice(a, "</div>");
    try c.engine.navigateHtml("https://site.example/", html.items);
    _ = try c.send("Runtime.evaluate {\"expression\":\"document\"}");
    try c.expect("Accessibility.queryAXTree {\"objectId\":\"obj-1\",\"role\":\"button\"}", "\"error\":{\"code\":-32000,\"message\":\"The names of these elements are too much to read\"}");
}
