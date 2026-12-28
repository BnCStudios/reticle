const std = @import("std");
const rt = @import("dom_runtime");

test "MutationObserver: childList, attributes, characterData, subtree, filter, takeRecords, microtask delivery" {
    const html =
        \\<html><body>
        \\  <div id="root" data-a="1" data-b="2">
        \\    <p id="p">hello</p>
        \\  </div>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const root_el = doc.getElementById("root").?;
    const p_el = doc.getElementById("p").?;
    const text_id = doc.get(p_el).?.first_child;

    // Invalid option combinations must fail closed.
    const RecCollector = struct {
        deliveries: usize = 0,
        child_list_count: usize = 0,
        attr_count: usize = 0,
        char_data_count: usize = 0,
        last_attr_ok: bool = false,
        last_old_ok: bool = false,
        last_char_old_ok: bool = false,
        last_added: rt.NodeId = rt.none,
        last_removed: rt.NodeId = rt.none,

        fn onMutation(ctx: ?*anyopaque, records: []const rt.MutationRecord, _: *rt.MutationObserver) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            self.deliveries += 1;
            for (records) |r| {
                switch (r.kind) {
                    .childList => {
                        self.child_list_count += 1;
                        if (r.added_nodes.len > 0) self.last_added = r.added_nodes[0];
                        if (r.removed_nodes.len > 0) self.last_removed = r.removed_nodes[0];
                    },
                    .attributes => {
                        self.attr_count += 1;
                        if (r.attribute_name) |an| {
                            self.last_attr_ok = std.mem.eql(u8, an, "data-a");
                        }
                        if (r.old_value) |ov| {
                            self.last_old_ok = std.mem.eql(u8, ov, "1");
                        }
                    },
                    .characterData => {
                        self.char_data_count += 1;
                        if (r.old_value) |ov| {
                            self.last_char_old_ok = std.mem.eql(u8, ov, "hello");
                        }
                    },
                }
            }
        }
    };

    var col = RecCollector{};
    var obs = rt.MutationObserver.init(std.testing.allocator, RecCollector.onMutation, &col);
    defer obs.deinit();

    try std.testing.expectError(error.InvalidOptions, obs.observe(&doc, root_el, .{}));
    try std.testing.expectError(error.InvalidOptions, obs.observe(&doc, root_el, .{
        .attributes = false,
        .attribute_old_value = true,
    }));
    try std.testing.expectError(error.InvalidOptions, obs.observe(&doc, root_el, .{
        .character_data = false,
        .character_data_old_value = true,
    }));

    // Observe subtree with childList + filtered attributes (implicit attributes=true) + characterDataOldValue (implicit characterData=true).
    const filter = [_][]const u8{"data-a"};
    try obs.observe(&doc, root_el, .{
        .child_list = true,
        .subtree = true,
        .attribute_old_value = true,
        .attribute_filter = &filter,
        .character_data_old_value = true,
    });

    // Filtered out attribute change should not enqueue a record.
    try doc.setAttribute(root_el, "data-b", "22");
    try std.testing.expectEqual(@as(usize, 0), obs.pendingCount());

    // Matching attribute change, text mutation, and childList add/remove.
    try doc.setAttribute(root_el, "data-a", "100");
    try doc.setTextContent(text_id, "world");
    const span = try doc.createElement("span");
    try doc.appendChild(p_el, span);
    _ = try doc.removeChild(p_el, span);

    try std.testing.expectEqual(@as(usize, 4), obs.pendingCount());
    try std.testing.expect(doc.hasPendingMutationRecords());

    // Deliver via microtask checkpoint.
    const delivered = doc.deliverMutationRecords();
    try std.testing.expectEqual(@as(usize, 1), delivered);
    try std.testing.expectEqual(@as(usize, 1), col.deliveries);
    try std.testing.expectEqual(@as(usize, 2), col.child_list_count);
    try std.testing.expectEqual(@as(usize, 1), col.attr_count);
    try std.testing.expectEqual(@as(usize, 1), col.char_data_count);
    try std.testing.expect(col.last_attr_ok);
    try std.testing.expect(col.last_old_ok);
    try std.testing.expect(col.last_char_old_ok);
    try std.testing.expectEqual(span, col.last_added);
    try std.testing.expectEqual(span, col.last_removed);
    try std.testing.expectEqual(@as(usize, 0), obs.pendingCount());

    // takeRecords() drains synchronously and prevents duplicate callback delivery.
    try doc.setAttribute(root_el, "data-a", "200");
    const taken = try obs.takeRecords(std.testing.allocator);
    defer {
        for (taken) |*r| r.deinit(std.testing.allocator);
        std.testing.allocator.free(taken);
    }
    try std.testing.expectEqual(@as(usize, 1), taken.len);
    try std.testing.expectEqualStrings("100", taken[0].old_value.?);
    try std.testing.expectEqual(@as(usize, 0), doc.deliverMutationRecords());

    // disconnect() clears pending records and stops observing.
    try doc.setAttribute(root_el, "data-a", "300");
    try std.testing.expectEqual(@as(usize, 1), obs.pendingCount());
    obs.disconnect();
    try std.testing.expectEqual(@as(usize, 0), obs.pendingCount());
    try doc.setAttribute(root_el, "data-a", "400");
    try std.testing.expectEqual(@as(usize, 0), obs.pendingCount());
}

test "MutationObserver: PageSession microtask integration and observer limit" {
    var mock = rt.MockFetcher.init(std.testing.allocator);
    defer mock.deinit();
    try mock.addRoute(.{
        .url = "https://mo.test/",
        .body = "<html><body><div id=\"box\"></div></body></html>",
    });

    var sess = try rt.PageSession.init(std.testing.allocator, mock.fetcher(), .{
        .dom = .{ .max_mutation_observers = 2 },
    });
    defer sess.deinit();
    _ = try sess.navigate("https://mo.test/");

    const box = sess.doc.getElementById("box").?;
    var count: usize = 0;
    const cb = struct {
        fn run(ctx: ?*anyopaque, records: []const rt.MutationRecord, _: *rt.MutationObserver) void {
            const c: *usize = @ptrCast(@alignCast(ctx.?));
            c.* += records.len;
        }
    }.run;

    var o1 = rt.MutationObserver.init(std.testing.allocator, cb, &count);
    defer o1.deinit();
    var o2 = rt.MutationObserver.init(std.testing.allocator, cb, &count);
    defer o2.deinit();
    var o3 = rt.MutationObserver.init(std.testing.allocator, cb, &count);
    defer o3.deinit();

    try o1.observe(&sess.doc, box, .{ .child_list = true });
    try o2.observe(&sess.doc, box, .{ .child_list = true });
    try std.testing.expectError(error.ObserverLimitExceeded, o3.observe(&sess.doc, box, .{ .child_list = true }));

    try sess.doc.setInnerHTML(box, "<b>hi</b><i>there</i>");
    _ = sess.drainMicrotasks();
    // Both o1 and o2 receive 1 consolidated childList record.
    try std.testing.expectEqual(@as(usize, 2), count);
}

test "MutationObserver full options, microtask batching, takeRecords, disconnect, and shadow isolation" {
    var mock = rt.MockFetcher{ .allocator = std.testing.allocator };
    defer mock.deinit();
    var sess = try rt.PageSession.init(std.testing.allocator, mock.fetcher(), .{});
    defer sess.deinit();

    var doc = try rt.Dom.loadHtml(
        std.testing.allocator,
        "<html><body><div id=\"host\" data-a=\"1\" data-b=\"2\"><p id=\"p\">hello</p></div></body></html>",
        .{},
    );
    defer doc.deinit();
    sess.doc.deinit();
    sess.doc = doc;
    doc = try rt.Dom.initEmpty(std.testing.allocator, .{}); // empty placeholder for defer

    const host = sess.doc.getElementById("host").?;
    const p = sess.doc.getElementById("p").?;
    const txt = sess.doc.get(p).?.first_child;

    const Log = struct {
        batches: usize = 0,
        records: usize = 0,
        saw_attr_old: bool = false,
        saw_char_old: bool = false,
        saw_filtered_b: bool = false,
        saw_shadow_leak: bool = false,
        shadow_target: rt.NodeId = rt.none,

        fn cb(ctx: ?*anyopaque, recs: []const rt.MutationRecord, _: *rt.MutationObserver) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            self.batches += 1;
            for (recs) |r| {
                self.records += 1;
                if (r.kind == .attributes) {
                    if (r.attribute_name) |an| {
                        if (std.mem.eql(u8, an, "data-a")) {
                            if (r.old_value) |ov| {
                                if (std.mem.eql(u8, ov, "1")) self.saw_attr_old = true;
                            }
                        }
                        if (std.mem.eql(u8, an, "data-b")) self.saw_filtered_b = true;
                    }
                }
                if (r.kind == .characterData) {
                    if (r.old_value) |ov| {
                        if (std.mem.eql(u8, ov, "hello")) self.saw_char_old = true;
                    }
                }
                if (r.target == self.shadow_target) self.saw_shadow_leak = true;
            }
        }
    };

    var log = Log{};
    var obs = rt.MutationObserver.init(std.testing.allocator, Log.cb, &log);
    defer obs.deinit();

    const filter = [_][]const u8{"data-a"};
    try obs.observe(&sess.doc, host, .{
        .child_list = true,
        .attributes = true,
        .attribute_old_value = true,
        .attribute_filter = &filter,
        .character_data = true,
        .character_data_old_value = true,
        .subtree = true,
    });

    // Attach shadow root and mutate inside it: must NOT leak to light-DOM ancestor observer.
    const sr = try sess.doc.attachShadow(host, .open);
    const s_div = try sess.doc.createElement("div");
    log.shadow_target = sr;
    try sess.doc.appendChild(sr, s_div);

    // Light DOM mutations queued for microtask batch.
    try sess.doc.setAttribute(host, "data-a", "10");
    try sess.doc.setAttribute(host, "data-b", "20"); // filtered out
    try sess.doc.setTextContent(txt, "world");

    // Microtask checkpoint delivers all light-DOM mutations in a single batch.
    const ran = sess.drainMicrotasks();
    try std.testing.expect(ran > 0);
    try std.testing.expectEqual(@as(usize, 1), log.batches);
    try std.testing.expectEqual(@as(usize, 2), log.records);
    try std.testing.expect(log.saw_attr_old);
    try std.testing.expect(log.saw_char_old);
    try std.testing.expect(!log.saw_filtered_b);
    try std.testing.expect(!log.saw_shadow_leak);

    // takeRecords drains synchronously without invoking callback.
    try sess.doc.setAttribute(host, "data-a", "11");
    const taken = try obs.takeRecords(std.testing.allocator);
    defer {
        for (taken) |*r| r.deinit(std.testing.allocator);
        std.testing.allocator.free(taken);
    }
    try std.testing.expectEqual(@as(usize, 1), taken.len);
    try std.testing.expectEqualStrings("10", taken[0].old_value.?);
    try std.testing.expectEqual(@as(usize, 1), log.batches);

    // disconnect stops further notifications.
    obs.disconnect();
    try sess.doc.setAttribute(host, "data-a", "12");
    _ = sess.drainMicrotasks();
    try std.testing.expectEqual(@as(usize, 1), log.batches);
}

const testing = std.testing;

fn quiet(_: ?*anyopaque, _: []const rt.MutationRecord, _: *rt.MutationObserver) void {}

/// The records as a line of text, which is easier to compare.
fn linesOf(obs: *rt.MutationObserver, doc: *const rt.Dom, buf: []u8) ![]const u8 {
    const records = try obs.takeRecords(testing.allocator);
    defer testing.allocator.free(records);
    var w: std.Io.Writer = .fixed(buf);
    for (records) |*r| {
        defer r.deinit(testing.allocator);
        try w.print("{s} {s}", .{ @tagName(r.kind), if (doc.get(r.target)) |n| n.tag else "?" });
        if (r.added_nodes.len + r.removed_nodes.len > 0) try w.print(" +{d}-{d}", .{ r.added_nodes.len, r.removed_nodes.len });
        if (r.attribute_name) |name| try w.print(" {s}", .{name});
        if (r.attribute_namespace) |uri| try w.print(" in {s}", .{uri});
        if (r.old_value) |old| try w.print(" was {s}", .{old});
        try w.writeAll(";");
    }
    return w.buffered();
}

test "what is taken out of an observed subtree stays observed until the next delivery" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<body><main><p><b></b></p></main></body>", .{});
    defer doc.deinit();
    var obs = rt.MutationObserver.init(testing.allocator, quiet, null);
    defer obs.deinit();
    const main = doc.get(doc.body_id).?.first_child;
    const p = doc.get(main).?.first_child;
    const b = doc.get(p).?.first_child;
    try obs.observe(&doc, doc.body_id, .{ .attributes = true, .subtree = true });
    var buf: [512]u8 = undefined;

    _ = try doc.removeChild(main, p);
    _ = try doc.removeChild(p, b);
    try doc.setAttribute(p, "a", "");
    try doc.setAttribute(b, "a", "");
    try testing.expectEqualStrings("attributes p a;attributes b a;", try linesOf(&obs, &doc, &buf));

    // Observing again starts anew for this node.
    try obs.observe(&doc, doc.body_id, .{ .attributes = true, .subtree = true });
    try doc.setAttribute(p, "a", "");
    try testing.expectEqualStrings("", try linesOf(&obs, &doc, &buf));

    try doc.appendChild(main, p);
    _ = try doc.removeChild(main, p);
    try doc.setAttribute(p, "a", "");
    try testing.expectEqual(1, doc.deliverMutationRecords());
    try doc.setAttribute(p, "a", "");
    try testing.expectEqualStrings("", try linesOf(&obs, &doc, &buf));

    // Moving a node back and forth makes nothing grow.
    for (0..100) |_| {
        try doc.appendChild(main, p);
        _ = try doc.removeChild(main, p);
    }
    try testing.expectEqual(1, obs.transients.items.len);
}

test "a filter compares names exactly and leaves out attributes in a namespace" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<body></body>", .{});
    defer doc.deinit();
    var obs = rt.MutationObserver.init(testing.allocator, quiet, null);
    defer obs.deinit();
    const use = try doc.createElementNs("http://www.w3.org/2000/svg", "use");
    var buf: [512]u8 = undefined;
    try obs.observe(&doc, use, .{ .attribute_filter = &.{ "viewBox", "href" }, .attribute_old_value = true });
    try doc.setAttribute(use, "viewbox", "1");
    try doc.setAttribute(use, "viewBox", "1");
    try doc.setAttribute(use, "viewBox", "2");
    try doc.setAttributeNs(use, "http://www.w3.org/1999/xlink", "xlink:href", "#a");
    try testing.expectEqualStrings("attributes use viewBox;attributes use viewBox was 1;", try linesOf(&obs, &doc, &buf));
    try obs.observe(&doc, use, .{ .attributes = true });
    try doc.setAttributeNs(use, "http://www.w3.org/1999/xlink", "xlink:href", "#b");
    try testing.expectEqualStrings("attributes use href in http://www.w3.org/1999/xlink;", try linesOf(&obs, &doc, &buf));
}

test "observing a node does not keep it, and too many records are an error" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<body></body>", .{ .max_mutation_records_per_observer = 3 });
    defer doc.deinit();
    var obs = rt.MutationObserver.init(testing.allocator, quiet, null);
    defer obs.deinit();
    for (0..100) |_| try obs.observe(&doc, try doc.createElement("i"), .{ .attributes = true });
    try obs.observe(&doc, doc.body_id, .{ .attributes = true });
    try testing.expectEqual(100, doc.freeUnkept());
    try testing.expectEqual(1, obs.registrations.count());

    for (0..3) |_| try doc.setAttribute(doc.body_id, "a", "");
    try testing.expectError(error.MutationLimitExceeded, doc.setAttribute(doc.body_id, "a", ""));
    try testing.expect(doc.removeAttribute(doc.body_id, "a"));
    try testing.expectError(error.MutationLimitExceeded, doc.takeLateError());
    try doc.takeLateError();
    try testing.expectEqual(3, obs.pendingCount());
}

test "a watcher hears of each parent whose children change" {
    const Heard = struct {
        parents: [8]rt.NodeId = undefined,
        len: usize = 0,

        fn note(ctx: *anyopaque, parent: rt.NodeId) void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            if (std.mem.indexOfScalar(rt.NodeId, self.parents[0..self.len], parent) != null) return;
            self.parents[self.len] = parent;
            self.len += 1;
        }
    };
    var doc = try rt.Dom.loadHtml(std.testing.allocator, "<p id=a><b id=x></b></p><p id=b>t</p><p id=c></p>", .{});
    defer doc.deinit();
    const a = doc.getElementById("a").?;
    const b = doc.getElementById("b").?;
    const c = doc.getElementById("c").?;
    const x = doc.getElementById("x").?;
    var heard: Heard = .{};
    doc.nodes.watcher = .{ .ctx = &heard, .childrenChanged = Heard.note };
    try doc.setAttribute(a, "class", "k");
    try std.testing.expectEqual(0, heard.len);
    try doc.appendChild(c, x);
    try std.testing.expectEqualSlices(rt.NodeId, &.{ a, c }, heard.parents[0..heard.len]);
    heard.len = 0;
    try doc.setTextContent(b, "");
    try std.testing.expectEqualSlices(rt.NodeId, &.{b}, heard.parents[0..heard.len]);
    try doc.setTextContent(a, "new");
    try std.testing.expectEqualSlices(rt.NodeId, &.{ b, a }, heard.parents[0..heard.len]);
    heard.len = 0;
    try doc.setInnerHTML(a, "<i></i>");
    try std.testing.expectEqualSlices(rt.NodeId, &.{a}, heard.parents[0..heard.len]);
}
