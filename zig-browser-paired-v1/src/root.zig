pub const chrome = @import("chrome.zig");
pub const collect = @import("collect.zig");
pub const frame = @import("frame.zig");
pub const judge = @import("judge.zig");
pub const pages = @import("pages.zig");
pub const png = @import("png.zig");
pub const report = @import("report.zig");
pub const session = @import("session.zig");

comptime {
    // Library code is otherwise analyzed only where a program uses it.
    if (@import("builtin").os.tag == .freestanding) {
        _ = &chrome.requirePinned;
        _ = &chrome.explainLaunchFailure;
        _ = &collect.collect;
        _ = &judge.judge;
        _ = &judge.Evidence.sha256;
        _ = &pages.alter;
        _ = &png.decode;
        _ = &report.Report.write;
        _ = &report.Report.failure;
    }
}
