const nav = @import("navigation.zig");
const doc = @import("document.zig");

comptime {
    @import("std").testing.refAllDecls(doc);
    @import("std").testing.refAllDecls(nav);
}

export fn smokeLocalNavigation() bool {
    const router = nav.Router.init(&.{
        .{ .url = "https://alpha.test/start", .status = 200, .body = "<title>Start</title><a href=\"/other\">Other</a>" },
        .{ .url = "https://alpha.test/other", .status = 200, .body = "<title>Other</title>" },
    }) catch return false;
    const markers: nav.MarkerStore = .{};
    var instance = nav.Navigator.init(router, .a, &markers);
    _ = instance.navigate("https://alpha.test/start") catch return false;
    _ = instance.follow("Other") catch return false;
    instance.back() catch return false;
    const current = instance.current() catch return false;
    return current.history_index == 0 and current.history_len == 2;
}
