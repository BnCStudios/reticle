//! `Fetch`: one session decides about the requests of a page. It can do so even while a script waits for
//! one of them, when nothing else can be done with the page.

const std = @import("std");
const served_page = @import("served_page.zig");
const worker_mod = @import("worker.zig");

const Attached = served_page.Attached;
const Passed = worker_mod.Passed;
const ServedPage = served_page.ServedPage;

/// For the methods of `Fetch`.
pub fn receive(page: *ServedPage, attached: *Attached, passed: *Passed) !void {
    const is_enable = std.mem.eql(u8, passed.message.method, "Fetch.enable");
    if (!attached.hears.fetch) {
        if (is_enable) {
            if (page.isHeard("fetch")) return page.fail(passed, .server_error, "Another session decides about the requests of this page");
        } else if (!std.mem.eql(u8, passed.message.method, "Fetch.disable")) {
            return page.fail(passed, .server_error, "Fetch domain is not enabled");
        } else return page.answer(passed, struct {}{});
    }
    // Host is derived from the destination. Silently dropping an override
    // would send a different request than the one the client authorized.
    if (std.mem.eql(u8, passed.message.method, "Fetch.continueRequest") and try overridesHost(page, passed.message.params))
        return page.fail(passed, .invalid_params, "Unsafe header: Host");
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

fn overridesHost(page: *ServedPage, params: []const u8) !bool {
    const Header = struct { name: []const u8 };
    const Params = struct { headers: []const Header = &.{} };
    const parsed = std.json.parseFromSlice(Params, page.worker.gpa, params, .{ .ignore_unknown_fields = true }) catch |err| {
        if (err == error.OutOfMemory) return err;
        // The engine reports malformed parameters.
        return false;
    };
    defer parsed.deinit();
    for (parsed.value.headers) |header| if (std.ascii.eqlIgnoreCase(header.name, "host")) return true;
    return false;
}

/// Reading a body or changing patterns does
/// not give the waiting script its response.
pub fn decides(method: []const u8) bool {
    const decisions = comptime std.StaticStringMap(void).initComptime(.{
        .{"Fetch.continueRequest"}, .{"Fetch.continueResponse"}, .{"Fetch.continueWithAuth"},
        .{"Fetch.failRequest"},     .{"Fetch.fulfillRequest"},   .{"Fetch.disable"},
    });
    return decisions.has(method);
}
