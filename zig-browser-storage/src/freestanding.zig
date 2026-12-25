//! Root of the `freestanding` step. Zig analyses only what is referenced, so
//! compiling `root.zig` alone would check nothing: this references every public
//! declaration, including those of nested types.

const std = @import("std");
const storage = @import("root.zig");

fn reference(comptime Container: type) void {
    @setEvalBranchQuota(10_000);
    inline for (comptime std.meta.declarations(Container)) |name| {
        const value = &@field(Container, name);
        if (@TypeOf(value.*) == type) switch (@typeInfo(value.*)) {
            // One instance exists per type, so cycles between types end here.
            .@"struct", .@"union", .@"enum", .@"opaque" => reference(value.*),
            else => {},
        };
    }
}

/// Generic functions are analysed only when instantiated.
fn instantiate(handle: storage.CacheHandle, factory: *storage.IdbFactory, origin: *const storage.Origin, request: storage.CacheRequest) !void {
    const Hooks = struct {
        fn fetch(_: void, _: storage.CacheRequest) storage.cache.CacheError!storage.CacheResponse {
            return error.OutOfMemory;
        }
        fn upgrade(_: void, _: *storage.IdbTransaction, _: u64, _: u64) storage.indexeddb.IdbError!void {}
    };
    try handle.add(request, {}, Hooks.fetch);
    _ = try factory.open(origin, "db", 1, {}, Hooks.upgrade);
}

export fn zig_browser_storage_freestanding() void {
    reference(storage);
    reference(@import("snapshot.zig"));
    reference(@import("idb_types.zig"));
    reference(@import("idb_key.zig"));
    reference(@import("idb_schedule.zig"));
    _ = &instantiate;
}
