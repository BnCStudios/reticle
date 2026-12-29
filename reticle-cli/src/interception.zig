//! `Fetch`: one session decides about the requests of a page. It can do so even while a script waits for
//! one of them, when nothing else can be done with the page.

const std = @import("std");
const served_page = @import("served_page.zig");
const worker_mod = @import("worker.zig");

const Attached = served_page.Attached;
const Passed = worker_mod.Passed;
const ServedPage = served_page.ServedPage;

/// For the methods of `Fetch`.
pub fn receive(page: *ServedPage, attached: *Attached, passed: *const Passed) !void {
    const is_enable = std.mem.eql(u8, passed.message.method, "Fetch.enable");
    if (!attached.hears.fetch) {
        if (is_enable) {
            if (page.isHeard("fetch")) return page.fail(passed, .server_error, "Another session decides about the requests of this page");
        } else if (!std.mem.eql(u8, passed.message.method, "Fetch.disable")) {
            return page.fail(passed, .server_error, "Fetch domain is not enabled");
        } else return page.answer(passed, struct {}{});
    }
    try page.ask(attached, passed, null);
    attached.hears.fetch = page.page.engine.state.devtools.interception.is_enabled;
}

/// For `host.PageOptions.client`: a script of the page waits, and with it a thread.
pub fn wait(ctx: *anyopaque) anyerror!bool {
    const page: *ServedPage = @ptrCast(@alignCast(ctx));
    return page.worker.wait(page, .requests);
}

/// Whether a message is about the requests of a page.
pub fn isAbout(method: []const u8) bool {
    return std.mem.startsWith(u8, method, "Fetch.") or std.mem.startsWith(u8, method, "IO.");
}
