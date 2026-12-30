//! `Page.windowOpen`. Of the window itself the host tells, which has the targets.

const std = @import("std");
const popups = @import("../engine/popups.zig");
const EngineState = @import("../engine/state.zig").EngineState;

/// More words than this are of no use to anybody.
const max_features = 64;

pub fn noteOpened(st: *EngineState, wanted: *const popups.Wanted) !void {
    if (!st.devtools.page_enabled) return;
    var list: [max_features][]const u8 = undefined;
    var count: usize = 0;
    var words = std.mem.tokenizeAny(u8, wanted.features, ", \t\r\n\x0c");
    while (words.next()) |word| {
        if (count == list.len) break;
        list[count] = word;
        count += 1;
    }
    try st.devtools.events.pushValue("Page.windowOpen", .{
        .url = wanted.url,
        .windowName = if (wanted.name.len == 0) "_blank" else wanted.name,
        .windowFeatures = list[0..count],
        .userGesture = true,
    });
}
