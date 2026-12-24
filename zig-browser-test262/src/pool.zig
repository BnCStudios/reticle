//! Worker threads that never outlive the call that started them.

const std = @import("std");

/// Fills `threads` through `context.spawn(index)` and waits for all of them.
/// If one does not start, `context.stop()` ends the others first, because they
/// use state that the caller releases once this returns.
pub fn run(threads: []std.Thread, context: anytype) !void {
    var started: usize = 0;
    defer for (threads[0..started]) |thread| thread.join();
    errdefer context.stop();
    for (threads, 0..) |*thread, i| {
        thread.* = try context.spawn(i);
        started += 1;
    }
}
