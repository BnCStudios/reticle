test {
    _ = @import("root.zig");
    _ = @import("headers.zig");
    _ = @import("request_url.zig");
    _ = @import("client_tests.zig");
    _ = @import("dialing_tests.zig");
    _ = @import("hostile_peer_tests.zig");
    _ = @import("network_tests.zig");
    _ = @import("answer_tests.zig");
    _ = @import("brotli_tests.zig");
    _ = @import("subresource_tests.zig");
}
