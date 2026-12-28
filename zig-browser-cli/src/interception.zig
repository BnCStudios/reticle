//! `Fetch`: one session decides about the requests of a page. It can do so even while a script waits for
//! one of them, when nothing else can be done with the page.

const std = @import("std");
const served_page = @import("served_page.zig");
const worker_mod = @import("worker.zig");

const Attached = served_page.Attached;
const Order = worker_mod.Order;
const Passed = worker_mod.Passed;
const ServedPage = served_page.ServedPage;
const Worker = worker_mod.Worker;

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

/// For `host.PageOptions.client`: a script of the page waits, and with it the thread.
pub fn wait(ctx: *anyopaque) anyerror!bool {
    const page: *ServedPage = @ptrCast(@alignCast(ctx));
    const worker = page.worker;
    if (worker.is_canceled) return error.Canceled;
    try page.flush(null);
    // What came for other pages meanwhile woke this thread as well.
    defer worker.inbox.wake(worker.io);
    var i = worker.next_order;
    while (true) {
        while (i < worker.orders.items.len) : (i += 1) switch (meaningOf(worker, page, worker.orders.items[i])) {
            .later => {},
            .leaves => return false,
            .word => |of| {
                const passed = worker.orders.orderedRemove(i).message.passed;
                defer passed.done(worker.gpa);
                try of.receive(&passed);
                return true;
            },
            .goes => |gone| {
                gone.hears.fetch = false;
                try page.command("Fetch.disable", "{}");
                return true;
            },
        };
        worker.takeOrders(.none) catch |err| {
            if (err == error.Canceled) worker.is_canceled = true;
            return err;
        };
    }
}

/// What an order means for a script that waits.
fn meaningOf(worker: *const Worker, page: *ServedPage, order: Order) union(enum) {
    later,
    /// Nobody will need the rest of the document.
    leaves,
    /// The session that decides goes away.
    goes: *Attached,
    /// Something about requests, for this page.
    word: *ServedPage,
} {
    switch (order) {
        .stop => return .leaves,
        .close => |name| return if (std.mem.eql(u8, &name, &page.name)) .leaves else .later,
        .go => |go| return if (std.mem.eql(u8, &go.page, &page.name)) .leaves else .later,
        .detach => |it| if (std.mem.eql(u8, &it.page, &page.name)) {
            const attached = page.find(it.client, it.session) orelse return .later;
            if (attached.hears.fetch) return .{ .goes = attached };
        },
        .message => |message| {
            const method = message.passed.message.method;
            if (std.mem.startsWith(u8, method, "Fetch.")) return if (worker.find(message.page)) |of| .{ .word = of } else .later;
            if (std.mem.eql(u8, &message.page, &page.name)) for ([_][]const u8{ "Page.navigate", "Page.reload", "Page.navigateToHistoryEntry", "Page.stopLoading", "Page.close" }) |leaving| {
                if (std.mem.eql(u8, method, leaving)) return .leaves;
            };
        },
        .open, .attach, .of_context, .resize => {},
    }
    return .later;
}
