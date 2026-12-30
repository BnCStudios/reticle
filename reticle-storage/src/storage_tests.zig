const std = @import("std");
const s = @import("storage");

test "Origin-partitioned localStorage/sessionStorage quotas and event log" {
    const allocator = std.testing.allocator;
    var mgr = s.StorageManager.init(allocator, .{ .max_bytes_per_origin = 32, .max_events = 256 });
    defer mgr.deinit();

    var o1 = try s.Origin.fromUrl(allocator, "https://a.example.com");
    defer o1.deinit(allocator);
    var o2 = try s.Origin.fromUrl(allocator, "https://b.example.com");
    defer o2.deinit(allocator);
    var opaque_o = try s.Origin.fromUrl(allocator, "about:blank");
    defer opaque_o.deinit(allocator);

    // Opaque origin rejected with SecurityError.
    try std.testing.expectError(error.SecurityError, mgr.setItem(.local, &opaque_o, "k", "v"));

    // Set items within quota (16 bytes used).
    try mgr.setItem(.local, &o1, "user", "alice1234567");
    try std.testing.expectEqual(@as(usize, 1), try mgr.length(.local, &o1));
    try std.testing.expectEqualStrings("alice1234567", (try mgr.getItem(.local, &o1, "user")).?);
    try std.testing.expectEqualStrings("user", (try mgr.key(.local, &o1, 0)).?);

    // Origin isolation & area isolation.
    try std.testing.expect((try mgr.getItem(.local, &o2, "user")) == null);
    try std.testing.expect((try mgr.getItem(.session, &o1, "user")) == null);

    // Exceeding quota fails cleanly without mutating existing data.
    try std.testing.expectError(error.QuotaExceededError, mgr.setItem(.local, &o1, "big", "01234567890123456789"));
    try std.testing.expectEqual(@as(usize, 1), try mgr.length(.local, &o1));

    // Remove & clear generate events.
    try mgr.removeItem(.local, &o1, "user");
    try std.testing.expectEqual(@as(usize, 0), try mgr.length(.local, &o1));
    try std.testing.expectEqual(@as(usize, 0), try mgr.usedBytes(.local, &o1));
    try std.testing.expectEqual(@as(usize, 2), mgr.eventCount());

    var ev1 = mgr.popEvent().?;
    defer ev1.deinit(allocator);
    try std.testing.expectEqualStrings("alice1234567", ev1.new_value.?);
    var ev2 = mgr.popEvent().?;
    defer ev2.deinit(allocator);
    try std.testing.expect(ev2.new_value == null);
    try std.testing.expectEqualStrings("alice1234567", ev2.old_value.?);
}

test "Web Storage cross-context StorageEvent notifications and strict byte quota atomicity" {
    const allocator = std.testing.allocator;
    var mgr = s.StorageManager.init(allocator, .{
        .max_bytes_per_origin = 20,
        .max_origins = 2,
        .max_subscribers = 8,
        .max_events_per_subscriber = 4,
    });
    defer mgr.deinit();

    var o1 = try s.Origin.fromUrl(allocator, "https://app.example.com");
    defer o1.deinit(allocator);
    var o2 = try s.Origin.fromUrl(allocator, "https://other.example.com");
    defer o2.deinit(allocator);

    // Subscribe 3 contexts: ctx 10 & 20 on (local, o1), ctx 30 on (session, o1), ctx 40 on (local, o2).
    try mgr.subscribeContext(10, .local, &o1);
    try mgr.subscribeContext(20, .local, &o1);
    try mgr.subscribeContext(30, .session, &o1);
    try mgr.subscribeContext(40, .local, &o2);

    // Oversized initial write to a brand-new origin fails with QuotaExceededError without
    // creating a zombie empty bucket (so max_origins=2 still allows 2 real origins later).
    try std.testing.expectError(
        error.QuotaExceededError,
        mgr.setItemInContext(.local, &o1, "huge", "01234567890123456789", 10, "https://app.example.com/a"),
    );
    try std.testing.expectEqual(@as(usize, 0), try mgr.usedBytes(.local, &o1));
    try std.testing.expectEqual(@as(usize, 20), try mgr.remainingBytes(.local, &o1));
    try std.testing.expectEqual(@as(usize, 0), mgr.pendingEventsForContext(20));

    // Context 10 writes "k"="v1" (3 bytes). Context 20 receives event; 10, 30, 40 do NOT.
    try mgr.setItemInContext(.local, &o1, "k", "v1", 10, "https://app.example.com/tab1");
    try std.testing.expectEqual(@as(usize, 17), try mgr.remainingBytes(.local, &o1));
    try std.testing.expectEqual(@as(usize, 0), mgr.pendingEventsForContext(10));
    try std.testing.expectEqual(@as(usize, 1), mgr.pendingEventsForContext(20));
    try std.testing.expectEqual(@as(usize, 0), mgr.pendingEventsForContext(30));
    try std.testing.expectEqual(@as(usize, 0), mgr.pendingEventsForContext(40));

    // No-op write (identical value) emits zero events.
    try mgr.setItemInContext(.local, &o1, "k", "v1", 10, "https://app.example.com/tab1");
    try std.testing.expectEqual(@as(usize, 1), mgr.pendingEventsForContext(20));

    // Update from ctx 10 -> ctx 20 receives old_value="v1", new_value="v2", url preserved.
    try mgr.setItemInContext(.local, &o1, "k", "v2", 10, "https://app.example.com/tab1");
    try std.testing.expectEqual(@as(usize, 2), mgr.pendingEventsForContext(20));

    var ev1 = mgr.popEventForContext(20).?;
    defer ev1.deinit(allocator);
    try std.testing.expectEqualStrings("k", ev1.key.?);
    try std.testing.expect(ev1.old_value == null);
    try std.testing.expectEqualStrings("v1", ev1.new_value.?);
    try std.testing.expectEqualStrings("https://app.example.com/tab1", ev1.url.?);
    try std.testing.expectEqual(@as(u64, 10), ev1.source_context_id);

    var ev2 = mgr.popEventForContext(20).?;
    defer ev2.deinit(allocator);
    try std.testing.expectEqualStrings("v1", ev2.old_value.?);
    try std.testing.expectEqualStrings("v2", ev2.new_value.?);

    // Unsubscribe ctx 20 -> no further notifications delivered.
    mgr.unsubscribeContext(20);
    try mgr.clearInContext(.local, &o1, 10, "https://app.example.com/tab1");
    try std.testing.expectEqual(@as(usize, 0), mgr.pendingEventsForContext(20));
    try std.testing.expectEqual(@as(usize, 0), try mgr.usedBytes(.local, &o1));
}
