//! The tests that lie beside what they test. They cannot be in `tests.zig`, which imports the engine as a module.

test {
    _ = @import("bridge/legacy_keys.zig");
    _ = @import("bridge/message_bytes.zig");
    _ = @import("bridge/popups.zig");
    _ = @import("bridge/sandbox.zig");
    _ = @import("engine/data_url.zig");
    _ = @import("engine/popups.zig");
    _ = @import("engine/sheet_imports.zig");
    _ = @import("engine/sheet_urls.zig");
}
