//! The pages of one browser context, on a thread of their own. So a page that computes, or waits for a
//! script, holds up only those that share its cookies.

const std = @import("std");
const host_mod = @import("host");
const engine_mod = @import("engine");
const cookies = @import("cookies.zig");
const message_mod = @import("message.zig");
const Browser = @import("browser.zig").Browser;
const Client = @import("client.zig").Client;
const Inbox = @import("inbox.zig").Inbox;
const served_page = @import("served_page.zig");
const ServedPage = served_page.ServedPage;

const Allocator = std.mem.Allocator;
const Id = message_mod.Id;
const Io = std.Io;
const Message = message_mod.Message;

/// A message with its text, which `message` points into.
pub const Passed = struct {
    session: ?Id,
    /// With a reference.
    client: *Client,
    message: Message,
    text: []u8,

    pub fn done(self: *const Passed, gpa: Allocator) void {
        self.client.done(self.text.len);
        gpa.free(self.text);
        self.client.release();
    }
};

/// What an order does to the scripts that run or wait for a file.
pub const Ending = enum {
    now,
    /// The page is left. A script that runs still gets `leave_ms`.
    leaves,
};

const leave_ms = 1000;

pub const Order = union(enum) {
    open: struct { page: Id, width: u32, height: u32 },
    close: Id,
    attach: struct { page: Id, client: *Client, session: ?Id },
    detach: struct { page: Id, client: *Client, session: ?Id },
    message: struct { page: Id, passed: Passed },
    of_context: Passed,
    resize: struct { page: Id, width: u32, height: u32 },
    go: struct { page: Id, url: []u8 },
    stop,

    /// Null for one that waits for its turn.
    fn ending(order: *const Order) ?Ending {
        return switch (order.*) {
            .stop, .close => .now,
            .go => .leaves,
            .message => |*it| if (served_page.isForFrame(&it.passed, &it.page)) null else served_page.ends_scripts.get(it.passed.message.method),
            else => null,
        };
    }

    /// What it means for the scripts of `page`.
    pub fn endingOf(order: *const Order, page: *const Id) ?Ending {
        const found = order.ending() orelse return null;
        const name = switch (order.*) {
            .close => |*name| name,
            inline .go, .message => |*it| &it.page,
            else => return found,
        };
        return if (std.mem.eql(u8, name, page)) found else null;
    }

    fn drop(order: Order, gpa: Allocator) void {
        switch (order) {
            .attach => |attached| attached.client.release(),
            .message => |message| message.passed.done(gpa),
            .of_context => |passed| passed.done(gpa),
            .go => |go| gpa.free(go.url),
            .detach, .open, .close, .resize, .stop => {},
        }
    }
};

/// Looks for the order that ends the scripts of `page` soonest.
const Search = struct {
    page: *const Id,
    found: ?Ending = null,

    /// Whether there is nothing more to look for.
    pub fn sees(self: *Search, order: *const Order) bool {
        self.found = order.endingOf(self.page) orelse return false;
        return self.found == .now;
    }
};

pub const Worker = struct {
    gpa: Allocator,
    io: Io,
    browser: *Browser,
    inbox: Inbox(Order) = .{},
    /// How many orders with an `ending` still wait.
    urgent: std.atomic.Value(usize) = .init(0),
    /// No order says so, because `end` has to work without memory.
    is_ending: std.atomic.Value(bool) = .init(false),
    task: Io.Future(void) = undefined,
    // From here on only the thread of the worker.
    context: host_mod.Context,
    fonts: ?*engine_mod.InstalledFonts = null,
    pages: std.ArrayList(*ServedPage) = .empty,
    /// Those from `next_order` on are not obeyed yet.
    orders: std.ArrayList(Order) = .empty,
    next_order: usize = 0,
    /// The thread has to end, and what it waited for in the middle of a page could not tell `serve`.
    is_canceled: bool = false,

    pub fn create(browser: *Browser) !*Worker {
        const gpa = browser.gpa;
        const self = try gpa.create(Worker);
        self.* = .{ .gpa = gpa, .io = browser.io, .browser = browser, .context = .init(gpa) };
        errdefer {
            self.context.deinit();
            gpa.destroy(self);
        }
        self.task = try self.io.concurrent(run, .{self});
        return self;
    }

    /// Waits for the thread, which a running script does not hold up.
    pub fn destroy(self: *Worker) void {
        const gpa = self.gpa;
        self.end();
        var left: std.ArrayList(Order) = .empty;
        self.inbox.close(self.io, &left);
        for (left.items) |order| {
            self.countDown(&order);
            order.drop(gpa);
        }
        left.deinit(gpa);
        std.debug.assert(self.urgent.load(.monotonic) == 0);
        self.inbox.deinit(gpa);
        gpa.destroy(self);
    }

    /// Ends the script that runs as well.
    fn end(self: *Worker) void {
        self.is_ending.store(true, .monotonic);
        self.inbox.shut(self.io);
        self.task.cancel(self.io);
    }

    // From the thread of the browser.

    fn put(self: *Worker, order: Order) !void {
        const is_urgent = order.ending() != null;
        if (is_urgent) _ = self.urgent.fetchAdd(1, .monotonic);
        errdefer if (is_urgent) {
            _ = self.urgent.fetchSub(1, .monotonic);
        };
        try self.inbox.put(self.gpa, self.io, order);
    }

    pub fn openPage(self: *Worker, page: Id, width: u32, height: u32) !void {
        try self.put(.{ .open = .{ .page = page, .width = width, .height = height } });
    }

    pub fn attach(self: *Worker, page: Id, client: *Client, session: ?Id) !void {
        errdefer client.release();
        try self.put(.{ .attach = .{ .page = page, .client = client.retain(), .session = session } });
    }

    pub fn pass(self: *Worker, page: Id, session: ?Id, client: *Client, message: Message, text: []u8) !void {
        const passed: Passed = .{ .session = session, .client = client.retain(), .message = message, .text = text };
        errdefer client.release();
        try self.put(.{ .message = .{ .page = page, .passed = passed } });
    }

    pub fn passToContext(self: *Worker, session: ?Id, client: *Client, message: Message, text: []u8) !void {
        const passed: Passed = .{ .session = session, .client = client.retain(), .message = message, .text = text };
        errdefer client.release();
        try self.put(.{ .of_context = passed });
    }

    pub fn resize(self: *Worker, page: Id, width: u32, height: u32) !void {
        try self.put(.{ .resize = .{ .page = page, .width = width, .height = height } });
    }

    /// Takes over the address.
    pub fn goTo(self: *Worker, page: Id, url: []u8) void {
        self.put(.{ .go = .{ .page = page, .url = url } }) catch self.gpa.free(url);
    }

    pub fn detach(self: *Worker, page: Id, client: *Client, session: ?Id) void {
        self.orderOrCancel(.{ .detach = .{ .page = page, .client = client, .session = session } });
    }

    pub fn closePage(self: *Worker, page: Id) void {
        self.orderOrCancel(.{ .close = page });
    }

    /// The thread ends, and says so with `.ended`.
    pub fn stop(self: *Worker) void {
        self.orderOrCancel(.stop);
    }

    /// Without memory for the order the context cannot go on as the browser believes it does.
    fn orderOrCancel(self: *Worker, order: Order) void {
        self.put(order) catch self.end();
    }

    // The thread.

    fn run(self: *Worker) void {
        self.serve() catch {};
        for (self.orders.items[self.next_order..]) |order| self.drop(order);
        self.orders.deinit(self.gpa);
        for (self.pages.items) |page| page.destroy();
        self.pages.deinit(self.gpa);
        self.context.deinit();
        if (self.fonts) |fonts| fonts.destroy();
        self.browser.inbox.put(self.gpa, self.io, .{ .ended = self }) catch {};
    }

    fn serve(self: *Worker) Io.Cancelable!void {
        var pause: Io.Timeout = .none;
        while (true) {
            self.takeOrders(pause) catch return error.Canceled;
            while (self.next_order < self.orders.items.len) {
                const order = self.orders.items[self.next_order];
                self.next_order += 1;
                self.noteBegun(&order);
                self.obey(order) catch |err| return if (err == error.Canceled) error.Canceled;
                if (self.is_canceled) return error.Canceled;
            }
            self.orders.clearRetainingCapacity();
            self.next_order = 0;

            var due: ?u64 = null;
            var i: usize = 0;
            while (i < self.pages.items.len) {
                const page = self.pages.items[i];
                const next = page.step() catch |err| {
                    if (err == error.Canceled) return error.Canceled;
                    self.crash(page);
                    continue;
                };
                if (self.is_canceled) return error.Canceled;
                if (next) |ms| due = @min(due orelse ms, ms);
                i += 1;
            }
            pause = if (due) |ms| .{ .duration = .{ .raw = .fromMilliseconds(@min(ms, std.time.ms_per_hour)), .clock = .awake } } else .none;
        }
    }

    /// Waits for orders, a `wake` or the end of `pause`, and adds what came to `orders`.
    pub fn takeOrders(self: *Worker, pause: Io.Timeout) !void {
        var fresh: std.ArrayList(Order) = .empty;
        defer fresh.deinit(self.gpa);
        try self.inbox.take(self.io, &fresh, pause);
        self.orders.appendSlice(self.gpa, fresh.items) catch |err| {
            for (fresh.items) |order| self.drop(order);
            return err;
        };
    }

    fn countDown(self: *Worker, order: *const Order) void {
        if (order.ending() != null) _ = self.urgent.fetchSub(1, .monotonic);
    }

    /// To be called once for every order out of the inbox, before it is obeyed or dropped.
    fn noteBegun(self: *Worker, order: *const Order) void {
        self.countDown(order);
        for (self.pages.items) |page| if (order.endingOf(&page.name) != null) {
            page.leave_by = .none;
        };
    }

    /// For an order that is not obeyed.
    fn drop(self: *Worker, order: Order) void {
        self.noteBegun(&order);
        order.drop(self.gpa);
    }

    /// For the scripts of a page, from its own thread. The clients have to get at a page that never ends.
    pub fn mustStop(self: *Worker, page: *ServedPage) bool {
        if (self.is_canceled or self.is_ending.load(.monotonic)) return true;
        if (self.urgent.load(.monotonic) == 0) return false;
        var search: Search = .{ .page = &page.name };
        const is_over = for (self.orders.items[self.next_order..]) |*order| {
            if (search.sees(order)) break true;
        } else self.inbox.holds(self.io, &search);
        if (is_over or search.found == null) return is_over;
        if (page.leave_by == .none) page.leave_by = (Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(leave_ms), .clock = .awake } }).toDeadline(self.io);
        return page.leave_by.toDurationFromNow(self.io).?.raw.toMilliseconds() <= 0;
    }

    fn obey(self: *Worker, order: Order) error{ Stopped, Canceled }!void {
        const page = switch (order) {
            .stop => return error.Stopped,
            .of_context => |passed| {
                defer passed.done(self.gpa);
                return cookies.answer(self, &passed);
            },
            .open => |new| return self.open(new.page, new.width, new.height) catch self.browser.inbox.put(self.gpa, self.io, .{ .crashed = new.page }) catch {},
            .close => |name| if (self.find(name)) |page| return self.remove(page) else return,
            inline .attach, .detach, .message, .resize, .go => |it| self.find(it.page) orelse {
                if (order == .message) {
                    const passed = &order.message.passed;
                    passed.client.sendMade(message_mod.failure(self.gpa, if (passed.session) |*name| name else null, passed.message.id, .server_error, "Target crashed"));
                }
                return order.drop(self.gpa);
            },
        };
        (switch (order) {
            .attach => |attached| page.attach(attached.client, attached.session),
            .detach => |detached| page.detach(detached.client, detached.session),
            .message => |message| message: {
                defer message.passed.done(self.gpa);
                break :message page.receive(&message.passed);
            },
            .resize => |size| page.page.engine.setViewport(size.width, size.height),
            .go => |go| go: {
                defer self.gpa.free(go.url);
                break :go page.page.start(go.url);
            },
            .stop, .of_context, .open, .close => unreachable,
        }) catch |err| {
            if (err == error.Canceled) return error.Canceled;
            self.crash(page);
        };
    }

    fn open(self: *Worker, name: Id, width: u32, height: u32) !void {
        if (self.fonts == null and self.browser.options.has_fonts) self.fonts = try .create(self.gpa, self.io);
        try self.pages.ensureUnusedCapacity(self.gpa, 1);
        self.pages.appendAssumeCapacity(try .create(self, name, width, height));
    }

    pub fn find(self: *const Worker, name: Id) ?*ServedPage {
        for (self.pages.items) |page| if (std.mem.eql(u8, &page.name, &name)) return page;
        return null;
    }

    fn remove(self: *Worker, page: *ServedPage) void {
        _ = self.pages.orderedRemove(std.mem.indexOfScalar(*ServedPage, self.pages.items, page).?);
        page.destroy();
    }

    /// There is no memory for what the page does.
    fn crash(self: *Worker, page: *ServedPage) void {
        const name = page.name;
        self.remove(page);
        self.browser.inbox.put(self.gpa, self.io, .{ .crashed = name }) catch {};
    }

    /// An answer has come, for `ServedPage`. From any thread.
    pub fn wake(ctx: *anyopaque) void {
        const self: *Worker = @ptrCast(@alignCast(ctx));
        self.inbox.wake(self.io);
    }

    pub fn nowSeconds(self: *const Worker) i64 {
        return Io.Clock.real.now(self.io).toSeconds();
    }
};
