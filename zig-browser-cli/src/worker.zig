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
const ServedPage = @import("served_page.zig").ServedPage;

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

pub const Worker = struct {
    gpa: Allocator,
    io: Io,
    browser: *Browser,
    inbox: Inbox(Order) = .{},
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

    /// Waits for what the thread is doing, which can only be a script that runs.
    pub fn destroy(self: *Worker) void {
        const gpa = self.gpa;
        self.end();
        var left: std.ArrayList(Order) = .empty;
        self.inbox.close(self.io, &left);
        for (left.items) |order| order.drop(gpa);
        left.deinit(gpa);
        self.inbox.deinit(gpa);
        gpa.destroy(self);
    }

    fn end(self: *Worker) void {
        self.inbox.shut(self.io);
        self.task.cancel(self.io);
    }

    // From the thread of the browser.

    pub fn openPage(self: *Worker, page: Id, width: u32, height: u32) !void {
        try self.inbox.put(self.gpa, self.io, .{ .open = .{ .page = page, .width = width, .height = height } });
    }

    pub fn attach(self: *Worker, page: Id, client: *Client, session: ?Id) !void {
        errdefer client.release();
        try self.inbox.put(self.gpa, self.io, .{ .attach = .{ .page = page, .client = client.retain(), .session = session } });
    }

    pub fn pass(self: *Worker, page: Id, session: ?Id, client: *Client, message: Message, text: []u8) !void {
        const passed: Passed = .{ .session = session, .client = client.retain(), .message = message, .text = text };
        errdefer client.release();
        try self.inbox.put(self.gpa, self.io, .{ .message = .{ .page = page, .passed = passed } });
    }

    pub fn passToContext(self: *Worker, session: ?Id, client: *Client, message: Message, text: []u8) !void {
        const passed: Passed = .{ .session = session, .client = client.retain(), .message = message, .text = text };
        errdefer client.release();
        try self.inbox.put(self.gpa, self.io, .{ .of_context = passed });
    }

    pub fn resize(self: *Worker, page: Id, width: u32, height: u32) !void {
        try self.inbox.put(self.gpa, self.io, .{ .resize = .{ .page = page, .width = width, .height = height } });
    }

    /// Takes over the address.
    pub fn goTo(self: *Worker, page: Id, url: []u8) void {
        self.inbox.put(self.gpa, self.io, .{ .go = .{ .page = page, .url = url } }) catch self.gpa.free(url);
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
        self.inbox.put(self.gpa, self.io, order) catch self.end();
    }

    // The thread.

    fn run(self: *Worker) void {
        self.serve() catch {};
        for (self.orders.items[self.next_order..]) |order| order.drop(self.gpa);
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
            for (fresh.items) |order| order.drop(self.gpa);
            return err;
        };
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
