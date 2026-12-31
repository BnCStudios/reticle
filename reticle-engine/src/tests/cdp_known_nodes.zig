//! What a client hears of the document before and after it knows a node.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const engine_mod = @import("engine");
const Client = @import("cdp_client.zig").Client;

const testing = std.testing;
/// What the client calls a node.
const Number = u64;
const none = dom_runtime_mod.none;
const Value = std.json.Value;

const url = "https://site.example/";

/// Keeps the document as chromedp and the panel of Chrome do, from nothing but answers and events.
const Viewer = struct {
    c: *Client,
    nodes: std.AutoHashMapUnmanaged(Number, Node) = .empty,
    /// How many events of each kind came.
    counts: std.StringHashMapUnmanaged(usize) = .empty,

    const Node = struct { parent: Number, children: ?std.ArrayList(Number), count: usize };

    fn result(self: *Viewer, message: []const u8) !Value {
        const a = self.c.arena.allocator();
        const answer = try self.c.send(message);
        const root = try std.json.parseFromSliceLeaky(Value, a, try std.fmt.allocPrint(a, "{{{s}}}", .{answer}), .{});
        // The answer comes after the events, but for that of the document.
        if (std.mem.startsWith(u8, message, "DOM.getDocument")) {
            self.nodes.clearRetainingCapacity();
            try self.add(root.object.get("result").?.object.get("root").?, 0);
        }
        try self.hear();
        return root.object.get("result") orelse {
            std.debug.print("{s}: {s}\n", .{ message, answer });
            return error.Refused;
        };
    }

    fn add(self: *Viewer, given: Value, parent: Number) !void {
        const a = self.c.arena.allocator();
        const id = idOf(given, "nodeId");
        const children = given.object.get("children");
        var list: std.ArrayList(Number) = .empty;
        if (children) |all| for (all.array.items) |child| {
            try list.append(a, idOf(child, "nodeId"));
            try self.add(child, id);
        };
        try testing.expect(!self.nodes.contains(id));
        try self.nodes.put(a, id, .{ .parent = parent, .children = if (children != null) list else null, .count = @intCast(given.object.get("childNodeCount").?.integer) });
    }

    fn remove(self: *Viewer, id: Number) !void {
        const gone = (self.nodes.fetchRemove(id) orelse return error.UnknownNode).value;
        if (gone.children) |children| for (children.items) |child| try self.remove(child);
    }

    fn hear(self: *Viewer) !void {
        const a = self.c.arena.allocator();
        while (self.c.engine.nextDevToolsEvent()) |event| {
            defer self.c.engine.state.allocator.free(event.text);
            const root = (try std.json.parseFromSliceLeaky(Value, a, event.text, .{ .allocate = .alloc_always })).object;
            const method = root.get("method").?.string;
            const params = root.get("params").?;
            const count = try self.counts.getOrPutValue(a, method, 0);
            count.value_ptr.* += 1;
            if (std.mem.eql(u8, method, "DOM.setChildNodes")) {
                const parent = idOf(params, "parentId");
                const node = self.nodes.getPtr(parent) orelse return error.UnknownParent;
                const old = node.children;
                node.children = null;
                if (old) |children| for (children.items) |child| try self.remove(child);
                var list: std.ArrayList(Number) = .empty;
                for (params.object.get("nodes").?.array.items) |child| {
                    try list.append(a, idOf(child, "nodeId"));
                    try self.add(child, parent);
                }
                self.nodes.getPtr(parent).?.children = list;
            } else if (std.mem.eql(u8, method, "DOM.childNodeInserted")) {
                const parent = idOf(params, "parentNodeId");
                const before = idOf(params, "previousNodeId");
                const child = params.object.get("node").?;
                try self.add(child, parent);
                const list = &((self.nodes.getPtr(parent) orelse return error.UnknownParent).children orelse return error.UnknownChildren);
                const place = if (before == 0) 0 else (std.mem.indexOfScalar(Number, list.items, before) orelse return error.UnknownSibling) + 1;
                try list.insert(a, place, idOf(child, "nodeId"));
            } else if (std.mem.eql(u8, method, "DOM.childNodeRemoved")) {
                const list = &((self.nodes.getPtr(idOf(params, "parentNodeId")) orelse return error.UnknownParent).children orelse return error.UnknownChildren);
                const id = idOf(params, "nodeId");
                _ = list.orderedRemove(std.mem.indexOfScalar(Number, list.items, id) orelse return error.UnknownNode);
                try self.remove(id);
            } else if (std.mem.eql(u8, method, "DOM.childNodeCountUpdated")) {
                const node = self.nodes.getPtr(idOf(params, "nodeId")) orelse return error.UnknownNode;
                try testing.expectEqual(null, node.children);
                node.count = idOf(params, "childNodeCount");
            }
        }
    }

    fn told(self: *const Viewer, method: []const u8) usize {
        return self.counts.get(method) orelse 0;
    }

    /// Whether the client sees what there is, as far as it has asked.
    fn expectCurrent(self: *Viewer) !void {
        const doc = &self.c.engine.state.dom;
        const devtools = self.c.engine.state.devtools;
        var it = self.nodes.iterator();
        while (it.next()) |entry| {
            const node = doc.get(devtools.nodeAt(@intCast(entry.key_ptr.*)) orelse return error.KnowsOldNode) orelse return error.KnowsMissingNode;
            try testing.expectEqual(entry.value_ptr.parent, if (node.parent == none) 0 else devtools.numberOf(node.parent));
            var i: usize = 0;
            var child = node.first_child;
            while (doc.get(child)) |n| : ({
                child = n.next_sibling;
                i += 1;
            }) if (entry.value_ptr.children) |children| try testing.expectEqual(devtools.numberOf(child), if (i < children.items.len) children.items[i] else 0);
            try testing.expectEqual(i, if (entry.value_ptr.children) |children| children.items.len else entry.value_ptr.count);
        }
    }

    fn expectKnown(self: *const Viewer, ids: []const Value) !void {
        try testing.expect(ids.len > 0);
        for (ids) |id| try testing.expect(self.nodes.contains(@intCast(id.integer)));
    }
};

fn idOf(value: Value, name: []const u8) Number {
    return @intCast(value.object.get(name).?.integer);
}

/// Each method refuses `number` for naming no node, and not for something else.
fn expectNoNode(c: *Client, number: Number) !void {
    const invalid = "\"error\":{\"code\":-32602,\"message\":\"Invalid nodeId\"}";
    const missing = "\"error\":{\"code\":-32000,\"message\":\"Could not find node with given id\"}";
    for ([_][2][]const u8{
        .{ "querySelector", invalid },     .{ "querySelectorAll", invalid }, .{ "getOuterHTML", invalid },
        .{ "setAttributeValue", invalid }, .{ "describeNode", missing },     .{ "resolveNode", missing },
        .{ "getBoxModel", missing },       .{ "focus", missing },
    }) |case| {
        errdefer std.debug.print("for {s}\n", .{case[0]});
        try c.expect(try std.fmt.allocPrint(c.arena.allocator(), "DOM.{s} {{\"nodeId\":{d},\"selector\":\"*\",\"name\":\"id\",\"value\":\"b\"}}", .{ case[0], number }), case[1]);
    }
}

const page = "<!doctype html><title>t</title><main id=m><p id=a>one</p></main><footer></footer>";
const adds = "Runtime.evaluate {\"expression\":\"for (let i = 0; i < 3; i++) { const s = document.createElement('section'); s.innerHTML = '<div><a class=new>x</a></div>'; m.append(s) } 0\"}";

test "a client hears of the nodes that a search finds before it gets their numbers" {
    for ([_][]const u8{ "{}", "{\"depth\":-1}", "{\"depth\":1}" }) |depth| {
        var c: Client = try .init(.{});
        defer c.deinit();
        try c.engine.navigateHtml(url, page);
        var viewer: Viewer = .{ .c = &c };
        const a = c.arena.allocator();
        _ = try viewer.result(try std.fmt.allocPrint(a, "DOM.getDocument {s}", .{depth}));
        _ = try viewer.result(adds);
        const search = try viewer.result("DOM.performSearch {\"query\":\".new\"}");
        try testing.expectEqual(3, search.object.get("resultCount").?.integer);
        const found = try viewer.result(try std.fmt.allocPrint(a, "DOM.getSearchResults {{\"searchId\":\"{s}\",\"fromIndex\":0,\"toIndex\":3}}", .{search.object.get("searchId").?.string}));
        const ids = found.object.get("nodeIds").?.array.items;
        try testing.expectEqual(3, ids.len);
        try viewer.expectKnown(ids);
        try viewer.expectCurrent();
        // A second time there is nothing to tell.
        const before = viewer.told("DOM.setChildNodes");
        _ = try viewer.result("DOM.querySelectorAll {\"selector\":\".new\"}");
        try testing.expectEqual(before, viewer.told("DOM.setChildNodes"));
    }
}

test "a client that is late to hear of a new document takes none of its nodes for old ones" {
    var c: Client = try .init(.{});
    defer c.deinit();
    const a = c.arena.allocator();
    try c.engine.navigateHtml(url, page);
    var viewer: Viewer = .{ .c = &c };
    _ = try viewer.result("DOM.getDocument {\"depth\":-1}");
    const old = idOf(try viewer.result("DOM.querySelector {\"selector\":\"#a\"}"), "nodeId");
    try testing.expect(viewer.nodes.contains(old));

    // chromedp asks for the new document once it hears of it, and may have searched that before. It then
    // looks the numbers up among the nodes that it still has.
    try c.engine.navigateHtml(url, page);
    _ = try viewer.result("DOM.performSearch {\"query\":\"p[id]\"}");
    const object = (try viewer.result("Runtime.evaluate {\"expression\":\"document.querySelector('#a')\"}")).object.get("result").?.object.get("objectId").?.string;
    const of_object = try std.fmt.allocPrint(a, " {{\"objectId\":\"{s}\"}}", .{object});
    const new = [_]Number{
        @intCast((try viewer.result("DOM.getSearchResults {\"searchId\":\"search-1\",\"fromIndex\":0,\"toIndex\":1}")).object.get("nodeIds").?.array.items[0].integer),
        @intCast((try viewer.result("DOM.querySelectorAll {\"selector\":\"#a\"}")).object.get("nodeIds").?.array.items[0].integer),
        idOf(try viewer.result("DOM.querySelector {\"selector\":\"#a\"}"), "nodeId"),
        idOf((try viewer.result(try std.mem.concat(a, u8, &.{ "DOM.describeNode", of_object }))).object.get("node").?, "backendNodeId"),
        idOf((try viewer.result(try std.mem.concat(a, u8, &.{ "Accessibility.queryAXTree", of_object }))).object.get("nodes").?.array.items[0], "backendDOMNodeId"),
    };
    for (new) |number| {
        try testing.expectEqual(new[0], number);
        try testing.expect(!viewer.nodes.contains(number));
    }
    try expectNoNode(&c, old);

    _ = try viewer.result("DOM.getDocument {\"depth\":-1}");
    try testing.expect(viewer.nodes.contains(new[0]) and !viewer.nodes.contains(old));
    try viewer.expectCurrent();
}

test "a new document takes no number of a node that was freed before" {
    var c: Client = try .init(.{ .limits = .{ .js = .{ .heap = .{ .stress = true } } } });
    defer c.deinit();
    try c.engine.navigateHtml(url, page);
    var viewer: Viewer = .{ .c = &c };
    _ = try viewer.result("DOM.getDocument {\"depth\":-1}");
    _ = try c.engine.evalJs("{ const last = document.createElement('i'); last.id = 'last'; m.append(last) } 0");
    const freed = idOf(try viewer.result("DOM.querySelector {\"selector\":\"#last\"}"), "nodeId");
    _ = try c.engine.evalJs("document.querySelector('#last').remove()");
    _ = try c.engine.evalJs("for (let i = 0; i < 4; i++) ({ i })");
    const devtools = c.engine.state.devtools;
    const nodes = c.engine.state.dom.nodes;
    try testing.expectEqual(null, nodes.get(devtools.nodeAt(@intCast(freed)).?));
    try testing.expect(nodes.made > nodes.count);
    // Counting on from the nodes that are left would give this number again.
    try testing.expect(freed >= devtools.first_node + nodes.count);

    try c.engine.navigateHtml(url, page);
    viewer.nodes.clearRetainingCapacity();
    _ = try viewer.result("DOM.getDocument {\"depth\":-1}");
    var numbers = viewer.nodes.keyIterator();
    while (numbers.next()) |number| try testing.expect(number.* > freed);
    try expectNoNode(&c, freed);
}

test "each method that gives a number says first where the node is" {
    const Case = struct { message: []const u8, member: []const u8 };
    for ([_]Case{
        .{ .message = "DOM.querySelector {\"selector\":\".new\"}", .member = "nodeId" },
        .{ .message = "DOM.querySelectorAll {\"selector\":\".new\"}", .member = "nodeIds" },
        .{ .message = "DOM.requestNode {\"objectId\":\"@\"}", .member = "nodeId" },
        .{ .message = "DOM.pushNodesByBackendIdsToFrontend {\"backendNodeIds\":[#,99999]}", .member = "nodeIds" },
        .{ .message = "DOM.getFrameOwner {\"frameId\":\"F1-1\"}", .member = "nodeId" },
    }) |case| {
        errdefer std.debug.print("for {s}\n", .{case.message});
        var c: Client = try .init(.{});
        defer c.deinit();
        try c.engine.navigateHtml(url, page);
        var viewer: Viewer = .{ .c = &c };
        const a = c.arena.allocator();
        _ = try viewer.result("DOM.getDocument");
        _ = try viewer.result(adds);
        _ = try viewer.result("Runtime.evaluate {\"expression\":\"document.querySelector('.new').append(document.createElement('iframe'))\"}");
        const object = (try viewer.result("Runtime.evaluate {\"expression\":\"document.querySelector('.new')\"}")).object.get("result").?.object.get("objectId").?.string;
        const node = idOf((try viewer.result(try std.fmt.allocPrint(a, "DOM.describeNode {{\"objectId\":\"{s}\"}}", .{object}))).object.get("node").?, "backendNodeId");
        try testing.expect(!viewer.nodes.contains(node));
        var message = try std.mem.replaceOwned(u8, a, case.message, "@", object);
        message = try std.mem.replaceOwned(u8, a, message, "#", try std.fmt.allocPrint(a, "{d}", .{node}));
        const given = (try viewer.result(message)).object.get(case.member).?;
        if (given == .array) try viewer.expectKnown(given.array.items[0..1]) else try viewer.expectKnown(&.{given});
        if (std.mem.indexOf(u8, case.message, "99999") != null) try testing.expectEqual(0, given.array.items[1].integer);
        try viewer.expectCurrent();
    }
}

test "a client can ask for the children of a node" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml(url, page);
    var viewer: Viewer = .{ .c = &c };
    const a = c.arena.allocator();
    const root = c.engine.state.devtools.numberOf(c.engine.state.dom.root);
    const ask = try std.fmt.allocPrint(a, "DOM.requestChildNodes {{\"nodeId\":{d}", .{root});
    try Client.expectPart(try c.send(try std.mem.concat(a, u8, &.{ ask, "}" })), "Could not find node with given id");
    try Client.expectPart(try c.send("DOM.pushNodesByBackendIdsToFrontend {\"backendNodeIds\":[2]}"), "Document needs to be requested first");
    _ = try viewer.result("DOM.getDocument {\"depth\":1}");
    try Client.expectPart(try c.send(try std.mem.concat(a, u8, &.{ ask, ",\"depth\":0}" })), "Please provide a positive integer");
    _ = try viewer.result(try std.mem.concat(a, u8, &.{ ask, "}" }));
    try testing.expectEqual(0, viewer.told("DOM.setChildNodes"));
    _ = try viewer.result(try std.mem.concat(a, u8, &.{ ask, ",\"depth\":2}" }));
    const some = viewer.nodes.count();
    _ = try viewer.result(try std.mem.concat(a, u8, &.{ ask, ",\"depth\":-1}" }));
    try testing.expect(viewer.nodes.count() > some);
    try testing.expectEqual(c.engine.state.dom.nodes.count, viewer.nodes.count());
    try viewer.expectCurrent();
}

test "a client follows what scripts do with the nodes that it knows" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml(url, page);
    var viewer: Viewer = .{ .c = &c };
    const a = c.arena.allocator();
    _ = try c.engine.evalJs(
        \\let seed = 7; const next = n => (seed = seed * 48271 % 2147483647) % n;
        \\const all = [m]; for (let i = 0; i < 40; i++) { const e = document.createElement('i'); all[next(all.length)].append(e); all.push(e) }
        \\const spare = document.createElement('b');
        \\const act = () => { for (let i = 0; i < 6; i++) { const x = all[1 + next(all.length - 1)], y = all[next(all.length)];
        \\  try { switch (next(8)) { case 0: x.remove(); break; case 1: case 2: y.append(x); break; case 3: y.prepend(x); break;
        \\    case 4: y.insertBefore(x, y.childNodes[next(3)] ?? null); break; case 5: y.append(...[...y.childNodes].reverse()); break;
        \\    case 6: spare.append(x); y.replaceWith(y, spare.firstChild); break; case 7: x.insertAdjacentHTML('beforeend', '<u>1<s></s></u>') } } catch {} } }
    );
    for (0..150) |round| {
        errdefer std.debug.print("round {d}\n", .{round});
        if (round % 50 == 0) _ = try viewer.result(if (round == 50) "DOM.getDocument {\"depth\":-1}" else "DOM.getDocument");
        _ = try c.engine.evalJs("act()");
        if (round % 3 == 0) {
            _ = try viewer.result("Runtime.evaluate {\"expression\":\"0\"}");
        } else {
            const ids = (try viewer.result(try std.fmt.allocPrint(a, "DOM.querySelectorAll {{\"selector\":\"main :nth-child({d})\"}}", .{round % 4 + 1}))).object.get("nodeIds").?.array.items;
            if (ids.len > 0) try viewer.expectKnown(ids);
        }
        try viewer.expectCurrent();
    }
    for ([_][]const u8{ "DOM.setChildNodes", "DOM.childNodeInserted", "DOM.childNodeRemoved", "DOM.childNodeCountUpdated" }) |method| try testing.expect(viewer.told(method) > 5);
    _ = try c.engine.evalJs("m.textContent = 'x'; m.innerHTML = '<p>1<p>2'; document.querySelector('title').remove()");
    try viewer.hear();
    try viewer.expectCurrent();
}

test "a lot of new nodes is one message, and nothing when no client looks" {
    var c: Client = try .init(.{ .limits = .{ .max_devtools_events = 16 } });
    defer c.deinit();
    try c.engine.navigateHtml(url, page);
    const many = "for (let i = 0; i < 2000; i++) m.append(document.createElement('p'))";
    _ = try c.engine.evalJs(many);
    const known = &c.engine.state.devtools.known_nodes;
    try testing.expectEqual(0, known.trees.items.len);
    try testing.expectEqual(null, c.engine.state.dom.nodes.watcher);
    var viewer: Viewer = .{ .c = &c };
    _ = try viewer.result("DOM.getDocument {\"depth\":4}");
    const before = known.trees.items[0].nodes.count();
    _ = try c.engine.evalJs(many);
    // It takes no memory before the client listens.
    try testing.expectEqual(before, known.trees.items[0].nodes.count());
    try testing.expectEqual(0, c.engine.state.devtools.events.len());
    try viewer.hear();
    try testing.expectEqual(1, viewer.told("DOM.setChildNodes"));
    try testing.expect(viewer.told("DOM.childNodeInserted") <= 256);
    try viewer.expectCurrent();
}

test "what one client knows another does not" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml(url, page);
    const devtools = c.engine.state.devtools;
    const messages = [_][]const u8{ "DOM.getDocument {\"depth\":-1}", "DOM.getDocument" };
    for (messages, 1..) |message, client| {
        devtools.client = client;
        _ = try c.send(message);
    }
    for ([_]u64{ 1, 2, 3 }, [_]usize{ 0, 2, 0 }) |client, count| {
        devtools.client = client;
        _ = try c.send("DOM.querySelector {\"selector\":\"#a\"}");
        var told: usize = 0;
        while (c.engine.nextDevToolsEvent()) |event| {
            defer c.engine.state.allocator.free(event.text);
            if (std.mem.indexOf(u8, event.text, "setChildNodes") == null) continue;
            try testing.expectEqual(client, event.client.?);
            told += 1;
        }
        try testing.expectEqual(count, told);
    }
    // A new document is new to everybody.
    try c.engine.navigateHtml(url, page);
    try testing.expectEqual(0, devtools.known_nodes.trees.items.len);
}

test "a client that ran out of memory hears the rest later" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml(url, page);
    var viewer: Viewer = .{ .c = &c };
    _ = try viewer.result("DOM.getDocument {\"depth\":4}");
    const devtools = c.engine.state.devtools;
    const own = devtools.allocator;
    var failed: usize = 0;
    for (0..60) |i| {
        _ = try c.engine.evalJs("(m.children[2] === a ? m.lastElementChild : m.children[2])?.remove(); m.append(document.createElement('p')); a.append(m.lastChild); m.append(document.createElement('p')); m.prepend(document.createElement('q'))");
        var failing: std.testing.FailingAllocator = .init(own, .{ .fail_index = i % 20 });
        devtools.allocator = failing.allocator();
        devtools.events.allocator = failing.allocator();
        if (engine_mod.devtools.known_nodes.introduce(c.engine.state, @intCast(c.engine.state.dom.nodes.made - 1))) |_| {} else |_| failed += 1;
        devtools.allocator = own;
        devtools.events.allocator = own;
        try viewer.hear();
        try viewer.expectCurrent();
    }
    try testing.expect(failed > 10);
}
