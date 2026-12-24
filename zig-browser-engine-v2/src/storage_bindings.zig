const js_v2 = @import("js_v2");
const host_mod = @import("storage_bindings/host.zig");

const JsObject = js_v2.value.JsObject;

pub const StorageBindingsHost = host_mod.StorageBindingsHost;

const families = .{
    @import("storage_bindings/cache_storage.zig"),
    @import("storage_bindings/idb_key_range.zig"),
    @import("storage_bindings/idb_index.zig"),
    @import("storage_bindings/idb_store.zig"),
    @import("storage_bindings/idb_transaction.zig"),
    @import("storage_bindings/idb_database.zig"),
    @import("storage_bindings/idb_factory.zig"),
};

pub fn installApis(host: *StorageBindingsHost, win_obj: *JsObject) !void {
    inline for (families) |family| try family.install(host, win_obj);
}
