comptime {
    _ = @import("origin_tests.zig");
    _ = @import("policy_tests.zig");
    _ = @import("cookie_tests.zig");
    _ = @import("storage_tests.zig");
    _ = @import("snapshot_tests.zig");
    _ = @import("cache_tests.zig");
    _ = @import("indexeddb_tests.zig");
    _ = @import("idb_transaction_tests.zig");
    _ = @import("allocation_failure_tests.zig");
}
