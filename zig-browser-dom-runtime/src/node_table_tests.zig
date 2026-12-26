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
