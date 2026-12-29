//! Transactions beside each other and beside changes of the databases.

const std = @import("std");
const s = @import("storage");

const testing = std.testing;
const IdbError = s.indexeddb.IdbError;

/// Databases of one origin, each made with the stores `a` and `b`.
const Databases = struct {
    idb: s.IdbFactory,
    origin: s.Origin,

    fn init(allocator: std.mem.Allocator, limits: s.IdbLimits) !Databases {
        return .{ .idb = s.IdbFactory.init(allocator, limits), .origin = try s.Origin.fromUrl(allocator, "https://app.example.com") };
    }

    fn deinit(self: *Databases) void {
        self.origin.deinit(self.idb.allocator);
        self.idb.deinit();
    }

    fn create(self: *Databases, name: []const u8) !void {
        _ = try self.idb.open(&self.origin, name, 1, {}, makeStores);
    }

    fn makeStores(_: void, tx: *s.IdbTransaction, _: u64, _: u64) IdbError!void {
        try tx.createObjectStore("a", .{});
        try tx.createObjectStore("b", .{ .auto_increment = true });
    }

    fn begin(self: *Databases, name: []const u8, stores: []const []const u8, mode: s.TransactionMode) !s.IdbTransaction {
        return self.idb.beginTransaction(&self.origin, name, stores, mode);
    }

    fn records(self: *Databases, name: []const u8, store: []const u8) !usize {
        var tx = try self.begin(name, &.{store}, .readonly);
        defer tx.deinit();
        return tx.count(store, null);
    }

    fn put(self: *Databases, tx: *s.IdbTransaction, store: []const u8, key: f64) !void {
        var made = try tx.put(self.idb.allocator, store, "1", .{ .number = key });
        made.deinit(self.idb.allocator);
    }
};

test "a commit reaches its database after others came and went" {
    var dbs = try Databases.init(testing.allocator, .{});
    defer dbs.deinit();
    try dbs.create("first");
    try dbs.create("mine");
    try dbs.create("last");
    var tx = try dbs.begin("mine", &.{"a"}, .readwrite);
    defer tx.deinit();
    try dbs.put(&tx, "a", 1);
    try testing.expect(try dbs.idb.deleteDatabase(&dbs.origin, "first"));
    try dbs.put(&tx, "a", 2);
    for ([_][]const u8{ "1", "2", "3", "4", "5", "6", "7", "8", "9" }) |name| try dbs.create(name);
    // Another origin makes the list of origins grow too.
    for (0..20) |i| {
        var url: [40]u8 = undefined;
        var other = try s.Origin.fromUrl(testing.allocator, try std.fmt.bufPrint(&url, "https://{d}.example.com", .{i}));
        defer other.deinit(testing.allocator);
        _ = try dbs.idb.open(&other, "mine", 1, {}, Databases.makeStores);
    }
    try testing.expectEqual(2, try tx.count("a", null));
    try tx.commit();
    try testing.expectEqual(2, try dbs.records("mine", "a"));
    try testing.expectEqual(0, try dbs.records("last", "a"));
    try testing.expectEqual(0, try dbs.records("9", "a"));
}

test "a database in use is neither deleted nor upgraded" {
    var dbs = try Databases.init(testing.allocator, .{});
    defer dbs.deinit();
    try dbs.create("db");
    for ([_]s.TransactionMode{ .readonly, .readwrite }) |mode| {
        var tx = try dbs.begin("db", &.{"a"}, mode);
        defer tx.deinit();
        try testing.expectError(error.Blocked, dbs.idb.deleteDatabase(&dbs.origin, "db"));
        try testing.expectError(error.Blocked, dbs.idb.beginUpgrade(&dbs.origin, "db", 2));
        try testing.expectEqual(null, try dbs.idb.beginUpgrade(&dbs.origin, "db", 1));
        for ([_]?u64{ null, 2, 1, 0 }, [_]bool{ true, true, false, false }) |version, blocked| {
            try testing.expectEqual(blocked, try dbs.idb.isBlocked(&dbs.origin, "db", version));
        }
    }
    try testing.expect(!try dbs.idb.isBlocked(&dbs.origin, "db", null));
    try testing.expect(try dbs.idb.deleteDatabase(&dbs.origin, "db"));
    try testing.expect(!try dbs.idb.deleteDatabase(&dbs.origin, "db"));
    try testing.expectError(error.NotFoundError, dbs.begin("db", &.{"a"}, .readonly));
}

test "a database appears with the commit of its first upgrade" {
    var dbs = try Databases.init(testing.allocator, .{ .max_origins = 1, .max_databases_per_origin = 1 });
    defer dbs.deinit();
    for ([_]bool{ false, true }) |commit| {
        var tx = (try dbs.idb.beginUpgrade(&dbs.origin, "db", 3)).?;
        defer tx.deinit();
        try testing.expectEqual(0, tx.old_version);
        try tx.createObjectStore("a", .{});
        const infos = try dbs.idb.databases(testing.allocator, &dbs.origin);
        defer testing.allocator.free(infos);
        try testing.expectEqual(0, infos.len);
        try testing.expectError(error.InvalidStateError, dbs.begin("db", &.{"a"}, .readonly));
        try testing.expectError(error.Blocked, dbs.idb.beginUpgrade(&dbs.origin, "db", 3));
        try testing.expectError(error.Blocked, dbs.idb.deleteDatabase(&dbs.origin, "db"));
        if (commit) try tx.commit() else tx.abort();
        try testing.expectError(error.TransactionInactiveError, tx.createObjectStore("c", .{}));
    }
    try testing.expectEqual(0, try dbs.records("db", "a"));
    // An aborted upgrade of a database that exists leaves it as it was.
    var tx = (try dbs.idb.beginUpgrade(&dbs.origin, "db", 4)).?;
    try testing.expectEqual(3, tx.old_version);
    try tx.deleteObjectStore("a");
    tx.deinit();
    try testing.expectEqual(0, try dbs.records("db", "a"));
    try testing.expectError(error.VersionError, dbs.idb.beginUpgrade(&dbs.origin, "db", 2));
}

test "an aborted first upgrade leaves no database and no origin behind" {
    var dbs = try Databases.init(testing.allocator, .{ .max_origins = 1, .max_databases_per_origin = 1 });
    defer dbs.deinit();
    var tx = (try dbs.idb.beginUpgrade(&dbs.origin, "db", 1)).?;
    tx.deinit();
    try testing.expectError(error.NotFoundError, dbs.begin("db", &.{"a"}, .readonly));
    try testing.expect(!try dbs.idb.deleteDatabase(&dbs.origin, "db"));
    var other = try s.Origin.fromUrl(testing.allocator, "https://other.example.com");
    defer other.deinit(testing.allocator);
    _ = try dbs.idb.open(&other, "another", 1, {}, Databases.makeStores);
}

test "an upgrade can open other databases" {
    var dbs = try Databases.init(testing.allocator, .{});
    defer dbs.deinit();
    const Nested = struct {
        fn run(outer: *Databases, tx: *s.IdbTransaction, _: u64, _: u64) IdbError!void {
            try tx.createObjectStore("a", .{});
            for ([_][]const u8{ "1", "2", "3", "4", "5", "6", "7", "8", "9" }) |name| {
                _ = try outer.idb.open(&outer.origin, name, 1, {}, Databases.makeStores);
            }
            var key = try tx.put(outer.idb.allocator, "a", "1", .{ .number = 1 });
            key.deinit(outer.idb.allocator);
        }
    };
    try testing.expectEqual(1, try dbs.idb.open(&dbs.origin, "db", 1, &dbs, Nested.run));
    try testing.expectEqual(1, try dbs.records("db", "a"));
    try testing.expectEqual(0, try dbs.records("9", "a"));
}

test "overlapping writers run one after the other and keep what each wrote" {
    var dbs = try Databases.init(testing.allocator, .{});
    defer dbs.deinit();
    try dbs.create("db");
    var txs: [3]s.IdbTransaction = undefined;
    for (&txs) |*tx| tx.* = try dbs.begin("db", &.{"a"}, .readwrite);
    defer for (&txs) |*tx| tx.deinit();
    for (&txs, 0..) |*tx, i| {
        try testing.expect(tx.mayStart());
        for (txs[i + 1 ..]) |*later| {
            try testing.expect(!later.mayStart());
            try testing.expectError(error.TransactionWaiting, dbs.put(later, "a", 9));
            try testing.expectError(error.TransactionWaiting, later.count("a", null));
            try testing.expectError(error.TransactionWaiting, later.commit());
        }
        try testing.expectEqual(i, try tx.count("a", null));
        try dbs.put(tx, "a", @floatFromInt(i));
        try tx.commit();
    }
    try testing.expectEqual(3, try dbs.records("db", "a"));
}

test "a transaction that waits knows its stores and what they take" {
    var dbs = try Databases.init(testing.allocator, .{});
    defer dbs.deinit();
    var tx = (try dbs.idb.beginUpgrade(&dbs.origin, "db", 1)).?;
    try tx.createObjectStore("plain", .{});
    try tx.createObjectStore("path", .{ .key_path = "k" });
    try tx.createObjectStore("auto", .{ .key_path = "k", .auto_increment = true });
    try tx.createIndex("path", "i", "v", .{});
    try testing.expect(tx.hasIndex("path", "i") and !tx.hasIndex("plain", "i"));
    try tx.commit();
    tx.deinit();

    var first = try dbs.begin("db", &.{"plain"}, .readwrite);
    defer first.deinit();
    var waiting = try dbs.begin("db", &.{ "plain", "path", "auto" }, .readwrite);
    defer waiting.deinit();
    try testing.expect(!waiting.mayStart());
    try testing.expect(waiting.hasStore("path") and !waiting.hasStore("other") and !first.hasStore("path"));
    try testing.expect(waiting.hasIndex("path", "i"));
    try waiting.checkRecord("plain", "1", .{ .number = 1 });
    try testing.expectError(error.DataError, waiting.checkRecord("plain", "1", null));
    try testing.expectError(error.DataError, waiting.checkRecord("plain", "1", .{ .number = std.math.nan(f64) }));
    try waiting.checkRecord("path", "{\"k\":\"key\"}", null);
    try testing.expectError(error.DataError, waiting.checkRecord("path", "{\"k\":{}}", null));
    try testing.expectError(error.DataError, waiting.checkRecord("path", "{\"k\":1}", .{ .number = 1 }));
    try waiting.checkRecord("auto", "{}", null);
    try testing.expectError(error.NotFoundError, waiting.checkRecord("other", "1", null));
    waiting.abort();
    try testing.expect(!waiting.hasStore("path"));
    var reader = try dbs.begin("db", &.{"plain"}, .readonly);
    defer reader.deinit();
    try testing.expectError(error.ReadOnlyError, reader.checkRecord("plain", "1", .{ .number = 1 }));
}

test "readers run together and never see what is not committed" {
    var dbs = try Databases.init(testing.allocator, .{});
    defer dbs.deinit();
    try dbs.create("db");
    var before = try dbs.begin("db", &.{ "a", "b" }, .readonly);
    defer before.deinit();
    var beside = try dbs.begin("db", &.{"a"}, .readonly);
    defer beside.deinit();
    var writer = try dbs.begin("db", &.{"a"}, .readwrite);
    defer writer.deinit();
    var after = try dbs.begin("db", &.{"a"}, .readonly);
    defer after.deinit();

    try testing.expect(before.mayStart() and beside.mayStart());
    try before.commit();
    try testing.expect(!writer.mayStart());
    try testing.expectEqual(0, try beside.count("a", null));
    try beside.commit();
    try dbs.put(&writer, "a", 1);
    try testing.expectError(error.TransactionWaiting, after.count("a", null));
    try testing.expectError(error.ReadOnlyError, after.clear("a"));
    try writer.commit();
    try testing.expectEqual(1, try after.count("a", null));
}

test "writers of different stores run together" {
    var dbs = try Databases.init(testing.allocator, .{});
    defer dbs.deinit();
    try dbs.create("db");
    try dbs.create("other");
    var a = try dbs.begin("db", &.{"a"}, .readwrite);
    defer a.deinit();
    var b = try dbs.begin("db", &.{"b"}, .readwrite);
    defer b.deinit();
    var both = try dbs.begin("db", &.{ "b", "a" }, .readwrite);
    defer both.deinit();
    var elsewhere = try dbs.begin("other", &.{"a"}, .readwrite);
    defer elsewhere.deinit();
    try dbs.put(&a, "a", 1);
    try dbs.put(&b, "b", 1);
    try dbs.put(&elsewhere, "a", 1);
    try testing.expectError(error.NotFoundError, a.count("b", null));
    try b.commit();
    try testing.expect(!both.mayStart());
    try a.commit();
    try testing.expectEqual(1, try both.count("a", null));
    try testing.expectEqual(1, try both.count("b", null));
    try elsewhere.commit();
    try testing.expectEqual(1, try dbs.records("other", "a"));
}

test "a transaction that ends in any way lets the next one start" {
    var dbs = try Databases.init(testing.allocator, .{});
    defer dbs.deinit();
    try dbs.create("db");
    var aborted = try dbs.begin("db", &.{"a"}, .readwrite);
    defer aborted.deinit();
    var unused = try dbs.begin("db", &.{"a"}, .readwrite);
    defer unused.deinit();
    var dropped = try dbs.begin("db", &.{"a"}, .readwrite);
    var waiting = try dbs.begin("db", &.{"a"}, .readwrite);
    defer waiting.deinit();
    var last = try dbs.begin("db", &.{"a"}, .readwrite);
    defer last.deinit();
    try dbs.put(&aborted, "a", 1);
    aborted.abort();
    try testing.expect(unused.mayStart());
    try unused.commit();
    try dbs.put(&dropped, "a", 2);
    waiting.abort();
    try testing.expect(!waiting.mayStart());
    dropped.deinit();
    try testing.expectEqual(0, try last.count("a", null));
}

test "what transactions beside each other add must fit together" {
    var dbs = try Databases.init(testing.allocator, .{ .max_bytes_per_origin = 20 });
    defer dbs.deinit();
    try dbs.create("db");
    var a = try dbs.begin("db", &.{"a"}, .readwrite);
    defer a.deinit();
    var b = try dbs.begin("db", &.{"b"}, .readwrite);
    defer b.deinit();
    // A record is 9 bytes.
    try dbs.put(&a, "a", 1);
    try dbs.put(&a, "a", 2);
    try testing.expectError(error.QuotaExceededError, dbs.put(&a, "a", 3));
    try dbs.put(&a, "a", 2);
    try dbs.put(&b, "b", 1);
    try a.commit();
    try testing.expectError(error.QuotaExceededError, b.commit());
    try testing.expectError(error.TransactionInactiveError, b.count("b", null));
    try testing.expectEqual(2, try dbs.records("db", "a"));
    try testing.expectEqual(0, try dbs.records("db", "b"));
    try testing.expectEqual(18, try dbs.idb.usedBytes(&dbs.origin));
}

test "a key generator stops where numbers stop being exact" {
    var dbs = try Databases.init(testing.allocator, .{});
    defer dbs.deinit();
    try dbs.create("db");
    var tx = try dbs.begin("db", &.{"b"}, .readwrite);
    defer tx.deinit();
    try dbs.put(&tx, "b", -5);
    try dbs.put(&tx, "b", 9007199254740991);
    const last = try tx.put(testing.allocator, "b", "1", null);
    try testing.expectEqual(9007199254740992, last.number);
    try testing.expectError(error.ConstraintError, tx.put(testing.allocator, "b", "1", null));
    try tx.clear("b");
    try testing.expectError(error.ConstraintError, tx.put(testing.allocator, "b", "1", null));
    try tx.commit();

    for ([_]f64{ 1e300, std.math.inf(f64) }) |key| {
        try testing.expect(try dbs.idb.deleteDatabase(&dbs.origin, "db"));
        try dbs.create("db");
        var next = try dbs.begin("db", &.{"b"}, .readwrite);
        defer next.deinit();
        try dbs.put(&next, "b", key);
        try testing.expectError(error.ConstraintError, next.put(testing.allocator, "b", "1", null));
    }
}

test "running out of memory between transactions loses nothing" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var dbs = try Databases.init(allocator, .{});
            defer dbs.deinit();
            try dbs.create("db");
            try dbs.create("other");
            var first = try dbs.begin("db", &.{ "a", "b" }, .readwrite);
            defer first.deinit();
            var second = try dbs.begin("db", &.{"b"}, .readwrite);
            defer second.deinit();
            try dbs.put(&first, "a", 1);
            try dbs.put(&first, "b", 1);
            try testing.expect(try dbs.idb.deleteDatabase(&dbs.origin, "other"));
            try first.commit();
            try dbs.put(&second, "b", 2);
            try second.commit();
            try testing.expectEqual(2, try dbs.records("db", "b"));
        }
    }.run, .{});
}
