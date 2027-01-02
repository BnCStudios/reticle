const std = @import("std");
const html = @import("html");
const rt = @import("dom_runtime");

const custom = rt.custom_elements;
const testing = std.testing;
const all: custom.Definition.Hears = .{ .connected = true, .disconnected = true, .adopted = true, .attribute = true };

/// Takes what waits, elements in the order of the stack, and says it in one line. An upgrade that is
/// taken succeeds at once.
fn drain(doc: *rt.Dom) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    errdefer out.deinit();
    const table = &doc.nodes.custom;
    var i = table.base;
    while (i < table.elements.items.len) : (i += 1) {
        const id = table.elements.items[i];
        while (custom.take(doc, id)) |reaction| {
            defer reaction.deinit(testing.allocator);
            if (out.written().len > 0) try out.writer.writeAll(" ");
            try out.writer.print("{s}:", .{doc.getAttribute(id, "id") orelse doc.get(id).?.tag});
            switch (reaction) {
                .upgrade => |number| {
                    try out.writer.writeAll("upgrade");
                    if (!try custom.beginUpgrade(doc, id, number)) continue;
                    custom.notePrecustomized(doc, id);
                    try custom.noteCustom(doc, id, number);
                },
                .adopted => |documents| try out.writer.print("adopted({d},{d})", .{ documents.from, documents.to }),
                .attribute => |change| try out.writer.print("{s}({s},{s},{s})", .{ change.name, change.old orelse "-", change.new orelse "-", change.namespace orelse "-" }),
                .connected, .disconnected => try out.writer.writeAll(@tagName(reaction)),
            }
        }
    }
    table.elements.shrinkRetainingCapacity(table.base);
    return out.toOwnedSlice();
}

fn expectDue(doc: *rt.Dom, expected: []const u8) !void {
    const text = try drain(doc);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings(expected, text);
}

fn define(doc: *rt.Dom, name: []const u8, local_name: []const u8) !custom.Number {
    return custom.define(doc, name, local_name, &.{ "a", "href" }, all);
}

test "names of custom elements" {
    for ([_][]const u8{
        "a-",       "a-b",      "my-element",        "x-1.2_3",                "a--",   "annotation-xml-custom", "font-face-x",
        "a-\u{b7}", "a-\u{c0}", "emotion-\u{1f60d}", "\x61\u{2c00}-\u{effff}", "a:b-c", "a-!",                   "a\u{1f171}-x",
    }) |name| testing.expect(custom.isValidName(name)) catch |err| {
        std.debug.print("not valid: {s}\n", .{name});
        return err;
    };
    for ([_][]const u8{
        "",              "a",             "-",                "-a",             "div",            "1-a",           "A-b",
        "a-B",           "myElement-x",   "\u{e9}-a",         "a -b",           "a-\t",           "a-\n",          "a-\r",
        "a-\x0c",        "a-\x00",        "a-/",              "a->",            "annotation-xml", "color-profile", "font-face",
        "font-face-src", "font-face-uri", "font-face-format", "font-face-name", "missing-glyph",
    }) |name| testing.expect(!custom.isValidName(name)) catch |err| {
        std.debug.print("valid: {s}\n", .{name});
        return err;
    };
    // Every `PCENChar` of older versions of the standard, and the names where its ranges end.
    const ranges = [_][2]u21{
        .{ '-', '.' },       .{ '0', '9' },       .{ '_', '_' },         .{ 'a', 'z' },       .{ 0xb7, 0xb7 },     .{ 0xc0, 0xd6 },     .{ 0xd8, 0xf6 },
        .{ 0xf8, 0x37d },    .{ 0x37f, 0x1fff },  .{ 0x200c, 0x200d },   .{ 0x203f, 0x2040 }, .{ 0x2070, 0x218f }, .{ 0x2c00, 0x2fef }, .{ 0x3001, 0xd7ff },
        .{ 0xf900, 0xfdcf }, .{ 0xfdf0, 0xfffd }, .{ 0x10000, 0xeffff },
    };
    for (ranges) |range| for ([_]u21{ range[0], range[0] + (range[1] - range[0]) / 2, range[1] }) |c| {
        var buf: [16]u8 = undefined;
        for ([_][]const u8{ "a{u}-", "a-{u}", "a{u}-b{u}" }, 0..) |_, i| {
            const name = switch (i) {
                0 => try std.fmt.bufPrint(&buf, "a{u}-", .{c}),
                1 => try std.fmt.bufPrint(&buf, "a-{u}", .{c}),
                else => try std.fmt.bufPrint(&buf, "a{u}-b{u}", .{ c, c }),
            };
            try testing.expect(custom.isValidName(name));
        }
    };
}

test "a definition upgrades the elements that there are, shadow trees in their place" {
    var doc = try rt.Dom.loadHtml(testing.allocator,
        \\<x-a id=1><template shadowrootmode=open><x-a id=2></x-a><div><x-a id=3></x-a></div></template><x-a id=4><x-a id=5></x-a></x-a></x-a>
        \\<template><x-a id=no></x-a></template><x-b id=6></x-b><p id=7 is=x-p></p><p id=8></p><x-p id=9></x-p>
    , .{});
    defer doc.deinit();
    _ = try define(&doc, "x-a", "x-a");
    try expectDue(&doc, "1:upgrade 1:connected 2:upgrade 2:connected 3:upgrade 3:connected 4:upgrade 4:connected 5:upgrade 5:connected");
    // That name is noted, this one is not there.
    _ = try define(&doc, "x-none", "x-none");
    try expectDue(&doc, "");
    _ = try define(&doc, "x-p", "p");
    try expectDue(&doc, "7:upgrade 7:connected");
    try testing.expectEqual(.custom, doc.get(doc.getElementById("7").?).?.rare.custom().?.state);
    for ([_][]const u8{ "6", "8", "9" }) |id| try testing.expectEqual(null, doc.get(doc.getElementById(id).?).?.rare.custom());

    // One that comes later waits for its name too.
    const late = try doc.createElement("x-late");
    try doc.appendChild(doc.body_id, late);
    try expectDue(&doc, "");
    _ = try define(&doc, "x-late", "x-late");
    try expectDue(&doc, "x-late:upgrade x-late:connected");
}

/// The ids of the elements that a definition upgrades in a tree that was moved around by chance.
fn upgradedIn(seed: u64, fillers: usize, is_first: bool) ![]u8 {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<div id=top></div>", .{});
    defer doc.deinit();
    if (!is_first) _ = try define(&doc, "x-other", "x-other");
    var prng: std.Random.DefaultPrng = .init(seed);
    const random = prng.random();
    var places: std.ArrayList(rt.NodeId) = .empty;
    defer places.deinit(testing.allocator);
    try places.append(testing.allocator, doc.getElementById("top").?);
    for (0..40 + fillers) |i| {
        const id = try doc.createElement(if (i >= 40) "i" else if (i % 2 == 0) "x-a" else "div");
        var digits: [8]u8 = undefined;
        try doc.setAttribute(id, "id", try std.fmt.bufPrint(&digits, "{d}", .{i}));
        try doc.appendChild(places.items[random.uintLessThan(usize, places.items.len)], id);
        if (i >= 40) continue;
        try places.append(testing.allocator, id);
        if (i % 7 == 1) try places.append(testing.allocator, try doc.attachShadow(id, .open));
        const moved = places.items[random.uintLessThan(usize, places.items.len)];
        if (doc.get(moved).?.parent != rt.none) doc.insertBefore(id, moved, rt.none) catch |err| if (err != error.HierarchyRequestError) return err;
        if (i % 9 != 8) continue;
        _ = try doc.removeChild(doc.get(id).?.parent, id);
        if (i != 35) try doc.appendChild(places.items[0], id);
    }
    _ = try define(&doc, "x-a", "x-a");
    return drain(&doc);
}

test "a definition finds the noted elements in the order of the tree" {
    var total: usize = 0;
    for (0..12) |seed| for ([_]usize{ 0, 1200 }) |fillers| {
        const expected = try upgradedIn(seed, fillers, true);
        defer testing.allocator.free(expected);
        const actual = try upgradedIn(seed, fillers, false);
        defer testing.allocator.free(actual);
        try testing.expectEqualStrings(expected, actual);
        total += std.mem.count(u8, expected, "upgrade");
    };
    // Most of the 20 each time.
    try testing.expect(total > 240);
}

/// Defines `count` names with two elements each, far apart under one parent, and returns the steps of
/// that. The elements are there from the start, or come just before their definition.
fn stepsOfPairs(count: usize, come: enum { at_once, one_by_one }) !usize {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<div id=top><i id=middle></i></div>", .{});
    defer doc.deinit();
    _ = try define(&doc, "x-other", "x-other");
    const top, const middle = .{ doc.getElementById("top").?, doc.getElementById("middle").? };
    const pairs = try testing.allocator.alloc([2]rt.NodeId, count);
    defer testing.allocator.free(pairs);
    var buf: [16]u8 = undefined;
    const table = &doc.nodes.custom;
    var steps: usize = 0;
    for ([_]bool{ false, true }) |is_time| for (pairs, 0..) |*pair, i| {
        const name = try std.fmt.bufPrint(&buf, "x-{d}", .{i});
        if (is_time == (come == .one_by_one)) {
            // The first goes to the end, the second before `middle`, the last to the start: the order in
            // which they come is the wrong one.
            for (pair) |*id| id.* = try doc.createElement(name);
            try doc.appendChild(top, pair[0]);
            try doc.insertBefore(top, pair[1], middle);
            try doc.insertBefore(top, try doc.createElement("b"), doc.get(top).?.first_child);
        }
        if (!is_time) continue;
        table.steps = 0;
        _ = try define(&doc, name, name);
        steps += table.steps;
        try testing.expectEqualSlices(rt.NodeId, &.{ pair[1], pair[0] }, table.elements.items);
        custom.dropDue(&doc);
    };
    return steps;
}

test "two elements for each of many names take no walk through their siblings" {
    for ([_]usize{ 250, 500, 1000 }) |count| {
        try testing.expect(try stepsOfPairs(count, .at_once) <= 16 * count);
        try testing.expect(try stepsOfPairs(count, .one_by_one) <= 16 * count);
    }
}

/// The elements with a name in the order of the tree, a shadow tree before what its host has itself.
fn collectNamed(doc: *const rt.Dom, id: rt.NodeId, name: []const u8, out: *std.ArrayList(rt.NodeId)) !void {
    const n = doc.get(id).?;
    if (std.mem.eql(u8, n.tag, name)) try out.append(testing.allocator, id);
    if (n.shadow_root != rt.none) try collectNamed(doc, n.shadow_root, name, out);
    var child = n.first_child;
    while (child != rt.none) : (child = doc.get(child).?.next_sibling) try collectNamed(doc, child, name, out);
}

test "the order holds while the tree changes between definitions" {
    for (0..8) |seed| {
        var doc = try rt.Dom.loadHtml(testing.allocator, "<div id=top></div>", .{});
        defer doc.deinit();
        _ = try define(&doc, "x-other", "x-other");
        var prng: std.Random.DefaultPrng = .init(seed);
        const random = prng.random();
        var all_made: std.ArrayList(rt.NodeId) = .empty;
        defer all_made.deinit(testing.allocator);
        try all_made.append(testing.allocator, doc.getElementById("top").?);
        var buf: [16]u8 = undefined;
        for (0..400) |i| {
            const id = try doc.createElement(try std.fmt.bufPrint(&buf, "x-{d}", .{i % 40}));
            try doc.appendChild(all_made.items[random.uintLessThan(usize, all_made.items.len)], id);
            try all_made.append(testing.allocator, id);
            if (i % 11 == 0) try all_made.append(testing.allocator, try doc.attachShadow(id, .open));
        }
        for (0..40) |i| {
            for (0..30) |_| {
                const parent = all_made.items[random.uintLessThan(usize, all_made.items.len)];
                const moved = all_made.items[1 + random.uintLessThan(usize, all_made.items.len - 1)];
                if (doc.get(moved).?.parent == rt.none) continue;
                const before = switch (random.uintLessThan(u8, 3)) {
                    0 => rt.none,
                    1 => doc.get(parent).?.first_child,
                    else => doc.get(parent).?.last_child,
                };
                doc.insertBefore(parent, moved, before) catch |err| if (err != error.HierarchyRequestError) return err;
            }
            const name = try std.fmt.bufPrint(&buf, "x-{d}", .{i});
            var expected: std.ArrayList(rt.NodeId) = .empty;
            defer expected.deinit(testing.allocator);
            try collectNamed(&doc, doc.root, name, &expected);
            custom.dropDue(&doc);
            _ = try custom.define(&doc, name, name, &.{}, .{});
            try testing.expectEqualSlices(rt.NodeId, expected.items, doc.nodes.custom.elements.items);
            if (i % 10 == 9) for (doc.nodes.custom.elements.items) |id| doc.keepTree(id);
            if (i % 10 == 9) _ = doc.freeUnkept();
        }
    }
}

test "names and elements that are gone do not pile up" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<div id=top></div>", .{});
    defer doc.deinit();
    _ = try define(&doc, "x-other", "x-other");
    const awaited = &doc.defined.awaited;
    const top = doc.getElementById("top").?;
    var buf: [24]u8 = undefined;
    for (0..4) |_| {
        for (0..2000) |i| {
            const id = try doc.createElement(try std.fmt.bufPrint(&buf, "x-{d}", .{i}));
            if (i % 2 == 0) try custom.setIs(&doc, doc.getMut(id).?, try std.fmt.bufPrint(&buf, "x-is-{d}", .{i}));
            try doc.appendChild(top, id);
            _ = try doc.removeChild(top, id);
        }
        try testing.expectEqual(3000, awaited.count());
        try testing.expectEqual(2000, doc.freeUnkept());
        try testing.expectEqual(0, awaited.count());
        try testing.expectEqual(0, awaited.capacity());
    }

    // What is still there stays noted, alone under its name.
    const kept = try doc.createElement("x-a");
    try doc.appendChild(top, kept);
    for (0..2000) |_| {
        const id = try doc.createElement("x-a");
        try doc.appendChild(top, id);
        _ = try doc.removeChild(top, id);
    }
    try testing.expectEqual(2000, doc.freeUnkept());
    try testing.expectEqual(1, awaited.count());
    try testing.expectEqualSlices(rt.NodeId, &.{kept}, awaited.get("x-a").?.keys());
    _ = try define(&doc, "x-a", "x-a");
    try expectDue(&doc, "x-a:upgrade x-a:connected");
    try testing.expectEqual(0, awaited.count());
}

test "a frame that is closed waits for no names" {
    var page = try rt.Dom.loadHtml(testing.allocator, "", .{});
    defer page.deinit();
    var parsed = try html.parse(testing.allocator, "<x-a></x-a>", page.limits.htmlLimits());
    defer parsed.deinit();
    var frame: rt.Dom = undefined;
    try page.openFrame(&frame, .{ .html = &parsed });
    defer frame.deinit();
    _ = try define(&frame, "x-other", "x-other");
    try testing.expectEqual(1, frame.defined.awaited.count());
    // A collection of the page looks after the frames as well.
    try frame.setInnerHTML(frame.body_id, "<x-b></x-b>");
    try testing.expectEqual(1, page.freeUnkept());
    try testing.expectEqual(1, frame.defined.awaited.count());
    try testing.expect(frame.defined.awaited.contains("x-b"));
    frame.closeFrame("");
    try testing.expectEqual(0, frame.defined.awaited.count());
}

test "moving custom elements queues what they hear" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<div id=d></div><div id=e></div>", .{});
    defer doc.deinit();
    _ = try define(&doc, "x-a", "x-a");
    const d, const e = .{ doc.getElementById("d").?, doc.getElementById("e").? };

    // Nobody is told before it is in the document.
    const top, const inner = .{ try doc.createElement("section"), try doc.createElement("x-a") };
    try doc.setAttribute(inner, "id", "i");
    try doc.appendChild(top, inner);
    try expectDue(&doc, "");
    try doc.appendChild(d, top);
    try expectDue(&doc, "i:upgrade i:connected");

    try doc.appendChild(e, inner);
    try expectDue(&doc, "i:disconnected i:connected");
    try doc.appendChild(top, inner);
    _ = try doc.removeChild(d, top);
    try expectDue(&doc, "i:disconnected i:connected i:disconnected");
    _ = try doc.removeChild(top, inner);
    try expectDue(&doc, "");

    // In a shadow tree, which comes with its host.
    const host = try doc.createElement("div");
    try doc.appendChild(try doc.attachShadow(host, .closed), inner);
    try expectDue(&doc, "");
    _ = try doc.replaceChild(doc.body_id, host, d);
    try expectDue(&doc, "i:connected");
    try doc.setTextContent(doc.body_id, "gone");
    try expectDue(&doc, "i:disconnected");

    // Markup and copies.
    try doc.setInnerHTML(doc.body_id, "<x-a id=m><x-a id=n></x-a></x-a>");
    try expectDue(&doc, "m:upgrade m:connected n:upgrade n:connected");
    _ = try doc.cloneNode(doc.getElementById("m").?, true);
    try expectDue(&doc, "m:upgrade n:upgrade");
}

test "attributes that are observed" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<x-a id=i a=1 b=2 href=3></x-a>", .{});
    defer doc.deinit();
    const id = doc.getElementById("i").?;
    try doc.setAttribute(id, "a", "0");
    _ = try define(&doc, "x-a", "x-a");
    try expectDue(&doc, "i:upgrade i:a(-,0,-) i:href(-,3,-) i:connected");
    try doc.setAttribute(id, "a", "4");
    try doc.setAttribute(id, "a", "4");
    try doc.setAttribute(id, "b", "4");
    try doc.setAttributeNs(id, "ns", "p:a", "5");
    try testing.expect(doc.removeAttribute(id, "a"));
    try testing.expect(!doc.removeAttribute(id, "a"));
    try testing.expect(doc.removeAttribute(id, "b"));
    try doc.setAttribute(id, "a", "");
    try expectDue(&doc, "i:a(0,4,-) i:a(4,4,-) i:a(-,5,ns) i:a(4,-,-) i:a(-,,-)");
    // Changes wait each with its own texts, in the order of the changes.
    try doc.setAttribute(id, "a", "x");
    try doc.setAttribute(id, "a", "y");
    try expectDue(&doc, "i:a(,x,-) i:a(x,y,-)");
}

test "an upgrade that fails is not tried again" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<x-a id=i a=1></x-a>", .{});
    defer doc.deinit();
    const id = doc.getElementById("i").?;
    const number = try define(&doc, "x-a", "x-a");
    const reaction = custom.take(&doc, id).?;
    try testing.expectEqual(number, reaction.upgrade);
    try testing.expect(try custom.beginUpgrade(&doc, id, number));
    try testing.expect(!try custom.beginUpgrade(&doc, id, number));
    custom.notePrecustomized(&doc, id);
    // Its constructor runs: nothing is queued for what it does.
    try doc.setAttribute(id, "a", "2");
    custom.failUpgrade(&doc, id);
    try testing.expectEqual(null, custom.take(&doc, id));
    try doc.appendChild(doc.body_id, id);
    try expectDue(&doc, "");
    try testing.expectEqual(.failed, doc.get(id).?.rare.custom().?.state);
}

test "queues of nested functions are apart" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<x-a id=1></x-a><x-a id=2></x-a>", .{});
    defer doc.deinit();
    _ = try define(&doc, "x-a", "x-a");
    try expectDue(&doc, "1:upgrade 1:connected 2:upgrade 2:connected");
    const first, const second = .{ doc.getElementById("1").?, doc.getElementById("2").? };
    try doc.setAttribute(first, "a", "1");
    try doc.setAttribute(second, "a", "1");
    const table = &doc.nodes.custom;
    const outer = table.open();
    try testing.expect(!table.isDue());
    // An element that waits below hears of all that it still has to.
    try doc.setAttribute(second, "a", "2");
    try expectDue(&doc, "2:a(-,1,-) 2:a(1,2,-)");
    table.close(outer);
    try expectDue(&doc, "1:a(-,1,-)");

    try doc.setAttribute(first, "a", "2");
    custom.dropDue(&doc);
    try testing.expect(!table.isDue());
    try expectDue(&doc, "");
}

test "what the parser has not come to waits for it" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<x-a id=1></x-a><script id=s></script><x-a id=2></x-a><script id=t></script><x-a id=3></x-a>", .{});
    defer doc.deinit();
    const s, const t = .{ doc.getElementById("s").?, doc.getElementById("t").? };
    doc.defined.unreached = .{ .from = s, .to = doc.nodes.made };
    try custom.reach(&doc, s);
    _ = try define(&doc, "x-a", "x-a");
    try expectDue(&doc, "1:upgrade 1:connected");
    try custom.reach(&doc, t);
    try expectDue(&doc, "2:upgrade 2:connected");
    // One that leaves before is none of the document.
    const last = doc.getElementById("3").?;
    _ = try doc.removeChild(doc.body_id, last);
    try custom.reach(&doc, rt.none);
    try expectDue(&doc, "");
    try doc.appendChild(doc.body_id, last);
    try expectDue(&doc, "3:upgrade 3:connected");
}

test "each window has names of its own, and elements keep their definition" {
    var page = try rt.Dom.loadHtml(testing.allocator, "<x-a id=p></x-a>", .{});
    defer page.deinit();
    var parsed = try html.parse(testing.allocator, "<x-a id=f></x-a><x-b id=g></x-b>", page.limits.htmlLimits());
    defer parsed.deinit();
    var frame: rt.Dom = undefined;
    try page.openFrame(&frame, .{ .html = &parsed });
    defer frame.deinit();
    const f, const g = .{ frame.getElementById("f").?, frame.getElementById("g").? };

    _ = try define(&page, "x-a", "x-a");
    try expectDue(&page, "p:upgrade p:connected");
    try testing.expectEqual(null, page.get(f).?.rare.custom());
    _ = try define(&frame, "x-b", "x-b");
    try expectDue(&frame, "g:upgrade g:connected");

    // It leaves one document before it is adopted into the other.
    var buf: [64]u8 = undefined;
    try page.appendChild(page.body_id, g);
    try expectDue(&page, try std.fmt.bufPrint(&buf, "g:disconnected g:adopted({d},{d}) g:connected", .{ frame.root, page.root }));
    try page.appendChild(page.body_id, f);
    try expectDue(&page, "f:upgrade f:connected");

    // A document without a window defines nothing, but what is custom already hears of it.
    const other = try page.createDocument(.{});
    const plain = try page.createElement("x-a");
    try page.appendChild(other, plain);
    try expectDue(&page, "");
    _ = try page.removeChild(other, plain);
    try page.appendChild(other, g);
    try expectDue(&page, try std.fmt.bufPrint(&buf, "g:disconnected g:adopted({d},{d}) g:connected", .{ page.root, other }));

    // A closed window defines nothing either.
    frame.closeFrame("");
    _ = try page.appendChild(frame.body_id, try frame.createElement("x-b"));
    try expectDue(&page, "");
}

test "nothing is queued and no node has more while nothing is defined" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<x-a id=1 a=1></x-a>", .{});
    defer doc.deinit();
    const id = doc.getElementById("1").?;
    try doc.setAttribute(id, "a", "2");
    try doc.appendChild(doc.body_id, id);
    _ = try doc.removeChild(doc.body_id, id);
    try testing.expectEqual(null, doc.get(id).?.rare.custom());
    const table = &doc.nodes.custom;
    try testing.expect(table.isUnused() and !table.isDue() and table.steps == 0 and table.elements.capacity == 0);
}

fn defineAndMove(allocator: std.mem.Allocator) !void {
    var doc = try rt.Dom.loadHtml(allocator, "<x-a id=i a=1></x-a><p is=x-p a=2></p><div id=d></div>", .{});
    defer doc.deinit();
    _ = try custom.define(&doc, "x-a", "x-a", &.{ "a", "href" }, all);
    _ = try custom.define(&doc, "x-p", "p", &.{}, all);
    const id = doc.getElementById("i").?;
    try testing.expect(try custom.beginUpgrade(&doc, id, custom.take(&doc, id).?.upgrade));
    try custom.noteCustom(&doc, id, 0);
    try doc.setAttribute(id, "a", "3");
    try doc.appendChild(doc.getElementById("d").?, id);
    _ = try doc.cloneNode(doc.body_id, true);
    try doc.takeLateError();
    custom.dropDue(&doc);
}

test "a failed allocation leaves nothing behind" {
    try testing.checkAllAllocationFailures(testing.allocator, defineAndMove, .{});
}

test "a definition that fails for want of memory can be made again" {
    const rows: [16][]const u8 = @splat("<x-a id=1></x-a><p><x-a id=2></x-a></p><x-b id=3></x-b><x-a id=4></x-a><i></i>");
    const markup = try std.mem.concat(testing.allocator, u8, &rows);
    defer testing.allocator.free(markup);
    for ([_]bool{ true, false }) |is_first| {
        var fail_index: usize = 0;
        while (true) : (fail_index += 1) {
            var failing: testing.FailingAllocator = .init(testing.allocator, .{});
            var doc = try rt.Dom.loadHtml(failing.allocator(), markup, .{});
            defer doc.deinit();
            const table = &doc.nodes.custom;
            if (!is_first) _ = try define(&doc, "x-other", "x-other");
            const before = table.definitions.items.len;

            failing.fail_index = failing.alloc_index + fail_index;
            const first = define(&doc, "x-a", "x-a");
            failing.fail_index = std.math.maxInt(usize);
            if (first) |_| {
                // Each place where memory can run out was tried.
                try testing.expect(fail_index > 8);
                break;
            } else |err| try testing.expectEqual(error.OutOfMemory, err);

            try testing.expectEqual(null, doc.defined.numbers.get("x-a"));
            try testing.expectEqual(before, doc.defined.numbers.count());
            try testing.expectEqual(before, table.definitions.items.len);
            try testing.expect(!table.isDue());
            for (0..doc.nodes.made) |id| if (doc.get(@intCast(id)).?.rare.custom()) |own| {
                try testing.expect(!own.is_due and own.waiting().len == 0 and own.state == .plain);
            };
            if (!is_first) try testing.expectEqual(48, doc.defined.awaited.get("x-a").?.count());

            _ = try define(&doc, "x-a", "x-a");
            try testing.expectEqual(48, table.elements.items.len);
            try testing.expect(std.sort.isSorted(rt.NodeId, table.elements.items, {}, std.sort.asc(rt.NodeId)));
        }
    }
}

test "a first definition that fails notes no names" {
    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        errdefer std.debug.print("allocation {d}\n", .{fail_index});
        var failing: testing.FailingAllocator = .init(testing.allocator, .{});
        var doc = try rt.Dom.loadHtml(failing.allocator(), "<x-b id=1></x-b><x-c id=2></x-c><x-a id=3></x-a><x-b id=4></x-b><p id=5 is=x-d></p>", .{});
        defer doc.deinit();
        const registry = &doc.defined;

        failing.fail_index = failing.alloc_index + fail_index;
        const first = define(&doc, "x-a", "x-a");
        failing.fail_index = std.math.maxInt(usize);
        if (first) |_| break else |err| try testing.expectEqual(error.OutOfMemory, err);
        try testing.expect(!registry.is_noting);
        try testing.expectEqual(0, registry.awaited.count());
        try testing.expectEqual(0, registry.awaited.capacity());

        // Another name comes first now, one that the failed definition had noted.
        _ = try define(&doc, "x-b", "x-b");
        try expectDue(&doc, "1:upgrade 1:connected 4:upgrade 4:connected");
        try testing.expect(!registry.awaited.contains("x-b"));
        for ([_][]const u8{ "x-a", "x-c", "x-d" }) |name| try testing.expectEqual(1, registry.awaited.get(name).?.count());
        _ = try define(&doc, "x-a", "x-a");
        try expectDue(&doc, "3:upgrade 3:connected");
        try testing.expect(!registry.awaited.contains("x-a"));
    }
    // Each place where memory can run out was tried.
    try testing.expect(fail_index > 8);
}
