const std = @import("std");
const Origin = @import("dom_runtime").EventOrigin;

/// The clipboard of the program around the engine. Each call says who asks, so that it can keep an
/// agent away from what a person copied.
pub const Clipboard = struct {
    ctx: *anyopaque,
    /// Returns text that the caller frees, or null when there is none.
    read: *const fn (ctx: *anyopaque, allocator: std.mem.Allocator, origin: Origin) anyerror!?[]u8,
    /// Fails with `ClipboardUnavailable` when it did not take the text, which a cut then leaves
    /// in its field.
    write: *const fn (ctx: *anyopaque, text: []const u8, origin: Origin) anyerror!void,
};

pub const OwnClipboard = @import("devtools").OwnClipboard;
