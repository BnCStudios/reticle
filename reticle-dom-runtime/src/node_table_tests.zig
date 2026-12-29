const std = @import("std");
const rt = @import("dom_runtime");

test "numbers are never used again, and what is gone takes no memory" {
    const a = std.testing.allocator;
    var table: rt.NodeTable = .{};
    defer table.deinit(a);
    const kept = try table.add(a, .{ .kind = .element });
    const address = table.at(kept);
    for (1..10_000) |i| {
        try std.testing.expectEqual(i, try table.add(a, .{ .kind = .text }));
        if (i > 5) table.remove(a, @intCast(i - 5));
    }
    try std.testing.expectEqual(6, table.count);
    try std.testing.expect(table.in_use.items.len <= 3);
    // Going through the nodes passes what is left of the others.
    try std.testing.expectEqual(6 + 10_000 / 16 - table.in_use.items.len, table.walkLength());
    try std.testing.expectEqual(address, table.at(kept));
    try std.testing.expectEqual(null, table.get(500));
    try std.testing.expectEqual(null, table.get(10_000));
    try std.testing.expectEqual(null, table.get(rt.none));
    const times = try table.perNode(u8, a, 0);
    defer times.deinit(a);
    try std.testing.expect(times.values.len <= 3 * 16);
    try std.testing.expectEqual(null, times.get(500));
    try std.testing.expectEqual(null, times.get(rt.none));
    var left = table.iterator();
    var last: ?rt.NodeId = null;
    while (left.next()) |entry| {
        if (last) |before| try std.testing.expect(entry.id > before);
        last = entry.id;
        times.ptr(entry.id).* += 1;
    }
    try std.testing.expectEqual(6, std.mem.countScalar(u8, times.values, 1));
    for (0..40) |_| try std.testing.expect((times.get(try table.add(a, .{ .kind = .text })) orelse 0) == 0);
}

test "the nodes of a page of the table fit into a page of memory" {
    // Each node more in there means less memory for the next ones, and a walk that waits less for it.
    // A debug build has a lock in each list.
    const lock = @sizeOf(std.ArrayList(u8)) - 3 * @sizeOf(usize);
    try std.testing.expect(16 * (@sizeOf(rt.Node) - lock) <= 4096);
}

test "a walk finds the nodes that the table finds" {
    const a = std.testing.allocator;
    var table: rt.NodeTable = .{};
    defer table.deinit(a);
    for (0..200) |_| _ = try table.add(a, .{ .kind = .text });
    for (0..200) |i| if (i % 3 == 0 or (i > 60 and i < 100)) table.remove(a, @intCast(i));
    var walk = table.walk();
    for (0..250) |i| {
        const id: rt.NodeId = @intCast(i * 37 % 250);
        try std.testing.expect(table.get(id) == walk.get(id));
    }
    try std.testing.expect(walk.get(rt.none) == null);
}

test "a rare text takes the place of the one before" {
    const a = std.testing.allocator;
    var node: rt.Node = .{ .kind = .element };
    defer node.deinit(a);
    try std.testing.expectEqual(null, node.rare.get(.style));
    try node.rare.set(a, .style, "color: red");
    try node.rare.set(a, .nonce, "abc");
    try node.rare.set(a, .style, "");
    try std.testing.expectEqualStrings("", node.rare.get(.style).?);
    try std.testing.expectEqualStrings("abc", node.rare.get(.nonce).?);
    const taken = node.rare.take(.nonce).?;
    defer a.free(taken);
    try std.testing.expectEqualStrings("abc", taken);
    try std.testing.expectEqual(null, node.rare.get(.nonce));
}

test "the last number leaves the table as it was" {
    const a = std.testing.allocator;
    var table: rt.NodeTable = .{};
    defer table.deinit(a);
    _ = try table.add(a, .{ .kind = .text });
    table.made = rt.window;
    try std.testing.expectError(error.NodeLimitExceeded, table.add(a, .{ .kind = .text }));
    table.made = 1;
    try std.testing.expectEqual(1, try table.add(a, .{ .kind = .text }));
}
