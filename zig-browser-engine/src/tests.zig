comptime {
    _ = @import("tests/page.zig");
    _ = @import("tests/profile.zig");
    _ = @import("tests/security.zig");
    _ = @import("tests/cdp.zig");
    _ = @import("tests/fetch.zig");
    _ = @import("tests/window.zig");
}

test {
    _ = @import("tests_web_apis.zig");
}
