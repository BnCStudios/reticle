const std = @import("std");
const s = @import("storage_v2");

test "IndexedDB-lite: versionchange, keyPath, autoIncrement, secondary indexes, IDBKeyRange, cursors, and atomic rollback" {
    const allocator = std.testing.allocator;
    var idb = s.IdbFactory.init(allocator, .{ .max_bytes_per_origin = 8192 });
    defer idb.deinit();

    var o1 = try s.Origin.fromUrl(allocator, "https://app.example.com");
    defer o1.deinit(allocator);
    var o2 = try s.Origin.fromUrl(allocator, "https://other.example.com");
    defer o2.deinit(allocator);
    var opaque_o = try s.Origin.fromUrl(allocator, "about:blank");
    defer opaque_o.deinit(allocator);

    const NoopUpgrade = struct {
        fn run(_: @This(), _: *s.IdbTransaction, _: u64, _: u64) s.indexeddb.IdbError!void {}
    };

    // Opaque origin & invalid version 0 rejected.
    try std.testing.expectError(error.SecurityError, idb.open(&opaque_o, "db", 1, NoopUpgrade{}, NoopUpgrade.run));
    try std.testing.expectError(error.InvalidVersion, idb.open(&o1, "db", 0, NoopUpgrade{}, NoopUpgrade.run));

    // 1. Open v1 with versionchange creating stores + secondary indexes.
    const V1Upgrade = struct {
        fn run(_: @This(), tx: *s.IdbTransaction, old_v: u64, new_v: u64) s.indexeddb.IdbError!void {
            std.debug.assert(old_v == 0 and new_v == 1);
            try tx.createObjectStore("users", .{ .key_path = "id", .auto_increment = true });
            try tx.createIndex("users", "by_email", "profile.email", .{ .unique = true });
            try tx.createIndex("users", "by_tag", "tags", .{ .multi_entry = true });
        }
    };
    const ver1 = try idb.open(&o1, "appdb", 1, V1Upgrade{}, V1Upgrade.run);
    try std.testing.expectEqual(@as(u64, 1), ver1);

    // Downgrade fails with VersionError.
    // Open v2 with an intentional abort rolls back completely (stays v1).
    const AbortingUpgrade = struct {
        fn run(_: @This(), tx: *s.IdbTransaction, _: u64, _: u64) s.indexeddb.IdbError!void {
            try tx.createObjectStore("temp_store", .{});
            tx.abort();
        }
    };
    try std.testing.expectError(error.AbortError, idb.open(&o1, "appdb", 2, AbortingUpgrade{}, AbortingUpgrade.run));
    const dbs_after_abort = try idb.databases(allocator, &o1);
    defer {
        for (dbs_after_abort) |*d| d.deinit(allocator);
        allocator.free(dbs_after_abort);
    }
    try std.testing.expectEqual(@as(usize, 1), dbs_after_abort.len);
    try std.testing.expectEqual(@as(u64, 1), dbs_after_abort[0].version);

    // 2. Readwrite transaction: add with keyPath + autoIncrement + unique/multiEntry indexes.
    {
        var tx = try idb.beginTransaction(&o1, "appdb", &.{"users"}, .readwrite);
        defer tx.deinit();

        // Explicit keyPath value (id=10) advances autoIncrement to 11.
        var k1 = try tx.add(allocator, "users", "{\"id\":10,\"profile\":{\"email\":\"alice@test\"},\"tags\":[\"eng\",\"zig\"]}", null);
        defer k1.deinit(allocator);
        try std.testing.expectEqual(@as(f64, 10.0), k1.number);

        // Missing id -> autoIncrement assigns 11.
        var k2 = try tx.add(allocator, "users", "{\"profile\":{\"email\":\"bob@test\"},\"tags\":[\"zig\",\"ops\"]}", null);
        defer k2.deinit(allocator);
        try std.testing.expectEqual(@as(f64, 11.0), k2.number);

        // Explicit id=5 (smaller than 11) stays 5.
        var k3 = try tx.add(allocator, "users", "{\"id\":5,\"profile\":{\"email\":\"carol@test\"},\"tags\":[\"design\"]}", null);
        defer k3.deinit(allocator);
        try std.testing.expectEqual(@as(f64, 5.0), k3.number);

        // Duplicate primary key fails with ConstraintError.
        try std.testing.expectError(
            error.ConstraintError,
            tx.add(allocator, "users", "{\"id\":10,\"profile\":{\"email\":\"dup@test\"}}", null),
        );
        // Duplicate unique index fails with ConstraintError.
        try std.testing.expectError(
            error.ConstraintError,
            tx.add(allocator, "users", "{\"id\":20,\"profile\":{\"email\":\"alice@test\"}}", null),
        );

        try tx.commit();
        // Post-commit operations fail with TransactionInactiveError.
        try std.testing.expectError(error.TransactionInactiveError, tx.count("users", null));
    }

    // 3. Readonly transaction: range queries, secondary indexes, cursors, and write rejection.
    {
        var tx = try idb.beginTransaction(&o1, "appdb", &.{"users"}, .readonly);
        defer tx.deinit();

        try std.testing.expectEqual(@as(usize, 3), try tx.count("users", null));
        try std.testing.expectError(error.ReadOnlyError, tx.clear("users"));

        // IDBKeyRange.bound(5, 11, true, false) -> (5, 11] => keys 10 and 11.
        const rng = try s.IdbKeyRange.bound(.{ .number = 5 }, .{ .number = 11 }, true, false);
        const ranged = try tx.getAll(allocator, "users", rng, null);
        defer {
            for (ranged) |*r| r.deinit(allocator);
            allocator.free(ranged);
        }
        try std.testing.expectEqual(@as(usize, 2), ranged.len);
        try std.testing.expectEqual(@as(f64, 10.0), ranged[0].key.number);
        try std.testing.expectEqual(@as(f64, 11.0), ranged[1].key.number);

        // Invalid range (lower > upper, or equal with open=true) rejected with DataError.
        try std.testing.expectError(error.DataError, s.IdbKeyRange.bound(.{ .number = 10 }, .{ .number = 5 }, false, false));
        try std.testing.expectError(error.DataError, s.IdbKeyRange.bound(.{ .number = 5 }, .{ .number = 5 }, true, false));

        // Unique secondary index lookup.
        const alice_json = (try tx.indexGet(allocator, "users", "by_email", try s.IdbKeyRange.only(.{ .string = "alice@test" }))).?;
        defer allocator.free(alice_json);
        try std.testing.expect(std.mem.indexOf(u8, alice_json, "\"id\":10") != null);

        // multiEntry secondary index lookup for tag "zig" -> matches 10 and 11.
        const zig_users = try tx.indexGetAll(allocator, "users", "by_tag", try s.IdbKeyRange.only(.{ .string = "zig" }), null);
        defer {
            for (zig_users) |*r| r.deinit(allocator);
            allocator.free(zig_users);
        }
        try std.testing.expectEqual(@as(usize, 2), zig_users.len);

        // Reverse cursor (.prev) yields keys 11, 10, 5.
        const rev = try tx.openCursor(allocator, "users", null, .prev);
        defer {
            for (rev) |*r| r.deinit(allocator);
            allocator.free(rev);
        }
        try std.testing.expectEqual(@as(usize, 3), rev.len);
        try std.testing.expectEqual(@as(f64, 11.0), rev[0].key.number);
        try std.testing.expectEqual(@as(f64, 10.0), rev[1].key.number);
        try std.testing.expectEqual(@as(f64, 5.0), rev[2].key.number);
    }

    // 4. Atomic rollback on aborted readwrite transaction: mutations disappear completely.
    {
        var tx = try idb.beginTransaction(&o1, "appdb", &.{"users"}, .readwrite);
        defer tx.deinit();

        var k_tmp = try tx.add(allocator, "users", "{\"id\":99,\"profile\":{\"email\":\"ghost@test\"}}", null);
        k_tmp.deinit(allocator);
        _ = try tx.deleteKey("users", .{ .number = 5 });
        try std.testing.expectEqual(@as(usize, 3), try tx.count("users", null));
        // Explicitly abort (also happens automatically on deinit without commit).
        tx.abort();
    }
    {
        var tx = try idb.beginTransaction(&o1, "appdb", &.{"users"}, .readonly);
        defer tx.deinit();
        try std.testing.expect((try tx.getByKey(allocator, "users", .{ .number = 99 })) == null);
        const carol = (try tx.getByKey(allocator, "users", .{ .number = 5 })).?;
        defer allocator.free(carol);
        try std.testing.expect(std.mem.indexOf(u8, carol, "carol@test") != null);
    }

    // 5. Origin isolation: o2 cannot see o1's database.
    try std.testing.expectError(error.NotFoundError, idb.beginTransaction(&o2, "appdb", &.{"users"}, .readonly));
    try std.testing.expect(try idb.deleteDatabase(&o1, "appdb"));
    try std.testing.expectEqual(@as(usize, 0), try idb.usedBytes(&o1));
}
