comptime {
    _ = @import("tests/page.zig");
    _ = @import("tests/performance.zig");
    _ = @import("tests/profile.zig");
    _ = @import("tests/security.zig");
    _ = @import("tests/cdp.zig");
    _ = @import("tests/fetch.zig");
    _ = @import("tests/window.zig");
    _ = @import("tests/box_metrics.zig");
    _ = @import("tests/numbers.zig");
    _ = @import("tests/indexed_db.zig");
    _ = @import("tests/host_tasks.zig");
    _ = @import("tests/handlers.zig");
    _ = @import("tests/loads.zig");
    _ = @import("tests/page_files.zig");
    _ = @import("tests/redirects.zig");
    _ = @import("tests/scripts.zig");
    _ = @import("tests/documents.zig");
}

test {
    _ = @import("tests_web_apis.zig");
}
