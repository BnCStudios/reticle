//! An `Io` for the transport, which dials in tasks of a group and waits for the
//! first that answers.
//!
//! `Io.Threaded` runs such a task at once, on the thread that starts it, when
//! as many tasks as the computer has cores are at work. A dial that is canceled
//! there takes the cancelation of the request with it, and the request waits
//! for ever. Here a dial gets a thread of its own or leaves the cancelation alone.

const std = @import("std");

const Io = std.Io;

const threaded: Io.VTable = Io.Threaded.global_single_threaded.io().vtable.*;
const vtable: Io.VTable = table: {
    var changed = threaded;
    changed.groupAsync = groupAsync;
    break :table changed;
};

/// Changes nothing but an `Io.Threaded`, and that only as the standard library
/// makes it. Connections that are kept hold on to the result.
pub fn over(io: Io) Io {
    return if (std.meta.eql(io.vtable.*, threaded)) .{ .userdata = io.userdata, .vtable = &vtable } else io;
}

fn groupAsync(
    userdata: ?*anyopaque,
    group: *Io.Group,
    context: []const u8,
    alignment: std.mem.Alignment,
    start: *const fn (context: *const anyopaque) void,
) void {
    threaded.groupConcurrent(userdata, group, context, alignment, start) catch {
        const before = threaded.swapCancelProtection(userdata, .blocked);
        defer _ = threaded.swapCancelProtection(userdata, before);
        start(context.ptr);
    };
}
