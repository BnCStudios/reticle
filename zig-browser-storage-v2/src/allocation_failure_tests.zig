const std = @import("std");
const s = @import("storage_v2");

test "FailingAllocator OOM sweep produces zero leaks" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var prof = s.ProfileSnapshot.init(allocator, .{}, .{ .max_bytes_per_origin = 1024 });
            defer prof.deinit();

            var o1 = try s.Origin.fromUrl(allocator, "https://app.example.com");
            defer o1.deinit(allocator);

            var csp = try s.CspPolicy.parse(allocator, "default-src 'self'; script-src 'nonce-abc'");
            defer csp.deinit();
            _ = try csp.enforce(.script_src, &o1, "https://evil.test/x.js", null);

            _ = try prof.cookies.setCookie("https://app.example.com/", "a=1; Secure; Path=/; Max-Age=100", 1_760_000_000, true);
            const hdr = try prof.cookies.cookieHeaderAlloc(allocator, "https://app.example.com/", 1_760_000_010, .{});
            allocator.free(hdr);

            try prof.storage.setItem(.local, &o1, "k", "v");
            try prof.setPermission("https://app.example.com", "camera", .denied);

            const blob = try prof.serialize(allocator);
            defer allocator.free(blob);
            var restored = try s.ProfileSnapshot.deserialize(allocator, blob, .{}, .{ .max_bytes_per_origin = 1024 });
            restored.deinit();
        }
    }.run, .{});
}

test "FailingAllocator OOM sweep: cross-context Web Storage, RFC 6265bis CookieJar, CacheStorage, and transactional IndexedDB" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var o1 = try s.Origin.fromUrl(allocator, "https://oom.example.com");
            defer o1.deinit(allocator);

            // 1. Cross-context Web Storage
            var sm = s.StorageManager.init(allocator, .{ .max_bytes_per_origin = 256 });
            defer sm.deinit();
            try sm.subscribeContext(1, .local, &o1);
            try sm.subscribeContext(2, .local, &o1);
            try sm.setItemInContext(.local, &o1, "k1", "val1", 1, "https://oom.example.com/");
            try sm.setItemInContext(.local, &o1, "k1", "val2", 1, "https://oom.example.com/");
            while (sm.popEventForContext(2)) |ev_val| {
                var ev = ev_val;
                ev.deinit(allocator);
            }

            // 2. Hardened CookieJar
            var jar = s.CookieJar.init(allocator, .{ .max_cookies_per_host = 2 });
            defer jar.deinit();
            _ = try jar.setCookie("https://oom.example.com/", "__Host-a=1; Secure; Path=/; Max-Age=120", 1_760_000_000, true);
            _ = try jar.setCookie("https://oom.example.com/", "b=2; Path=/", 1_760_000_000, true);
            const ser = try jar.serializeDeterministicAlloc(allocator, 1_760_000_010);
            allocator.free(ser);

            // 3. CacheStorage
            var cs = s.CacheStorage.init(allocator, .{ .max_bytes_per_origin = 1024 });
            defer cs.deinit();
            const ch = try cs.open(&o1, "v1");
            try ch.put(
                .{ .url = "https://oom.example.com/a", .headers = &.{.{ .name = "Accept-Encoding", .value = "gzip" }} },
                .{ .body = "hello", .headers = &.{.{ .name = "Vary", .value = "Accept-Encoding" }} },
            );
            if (try ch.match(allocator, .{ .url = "https://oom.example.com/a", .headers = &.{.{ .name = "Accept-Encoding", .value = "gzip" }} }, .{})) |m_val| {
                var m = m_val;
                m.deinit(allocator);
            }
            _ = try ch.delete(.{ .url = "https://oom.example.com/a", .headers = &.{.{ .name = "Accept-Encoding", .value = "gzip" }} }, .{});

            // 4. Transactional IndexedDB-lite (upgrade + commit + rollback)
            var idb = s.IdbFactory.init(allocator, .{ .max_bytes_per_origin = 4096 });
            defer idb.deinit();
            const Up = struct {
                fn f(_: @This(), tx: *s.IdbTransaction, _: u64, _: u64) s.indexeddb.IdbError!void {
                    try tx.createObjectStore("items", .{ .key_path = "id", .auto_increment = true });
                    try tx.createIndex("items", "by_name", "name", .{ .unique = true });
                }
            };
            _ = try idb.open(&o1, "db", 1, Up{}, Up.f);
            {
                var tx = try idb.beginTransaction(&o1, "db", &.{"items"}, .readwrite);
                defer tx.deinit();
                var k = try tx.add(allocator, "items", "{\"id\":1,\"name\":\"one\"}", null);
                k.deinit(allocator);
                try tx.commit();
            }
            {
                var tx = try idb.beginTransaction(&o1, "db", &.{"items"}, .readwrite);
                defer tx.deinit();
                var k = try tx.add(allocator, "items", "{\"id\":2,\"name\":\"two\"}", null);
                k.deinit(allocator);
                tx.abort();
            }
        }
    }.run, .{});
}
