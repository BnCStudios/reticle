//! The pages of one browser context, on a thread of their own. So a page that computes, or waits for a
//! script, holds up only those that share its cookies.

const std = @import("std");
const host_mod = @import("host");
const engine_mod = @import("engine");
const cookies = @import("cookies.zig");
const message_mod = @import("message.zig");
const Browser = @import("browser.zig").Browser;
const interception = @import("interception.zig");
const Client = @import("client.zig").Client;
const Inbox = @import("inbox.zig").Inbox;
const download_news = @import("download_news.zig");
const served_page = @import("served_page.zig");
const ServedPage = served_page.ServedPage;
const popups = @import("popups.zig");
const Turns = @import("turns.zig").Turns;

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
    /// The engine owes a reply and has taken the reference and admission.
    is_deferred: bool = false,

    pub fn route(self: *const Passed) message_mod.ReplyRoute {
        return .{ .client = self.client, .session = self.session, .id = self.message.id };
    }

    pub fn done(self: *const Passed, gpa: Allocator) void {
        const len = self.text.len;
        gpa.free(self.text);
        if (self.is_deferred) return;
        self.client.done(len);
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

/// So many threads of a context, and of all contexts together, can wait for clients while others go on.
/// When one more does, the other pages of its context stand still until a client has answered one of them.
pub const max_waiting = 32;
const max_waiting_in_all = 256;

/// A script that waits for the word of a client.
pub const Wait = struct {
    on: For,
    place: Turns.Place = .{},
    is_called: bool = false,
    /// Nobody answers any more.
    is_left: bool = false,
    /// Why the page cannot go on.
    failure: ?anyerror = null,

    pub const For = enum { requests, dialog };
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
    /// A page that another one opened goes to its first address.
    begin: Id,
    /// The page closes if it wants to.
    leave: Id,
    stop,

    /// The page that it is for.
    fn pageOf(order: *const Order) ?Id {
        return switch (order.*) {
            .open, .of_context, .stop => null,
            .begin, .close, .leave => |name| name,
            inline .attach, .detach, .message, .resize, .go => |*it| it.page,
        };
    }

    /// Null for one that waits for its turn.
    fn ending(order: *const Order) ?Ending {
        return switch (order.*) {
            .stop, .close => .now,
            .go, .leave => .leaves,
            .message => |*it| if (served_page.isForFrame(&it.passed, &it.page)) null else served_page.ends_scripts.get(it.passed.message.method),
            else => null,
        };
    }

    /// What it means for the scripts of `page`.
    pub fn endingOf(order: *const Order, page: *const Id) ?Ending {
        const found = order.ending() orelse return null;
        const name = switch (order.*) {
            .close, .leave => |*name| name,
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
            .detach, .open, .begin, .close, .leave, .resize, .stop => {},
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
    turns: Turns = .{},
    downloads: host_mod.Downloads,
    // From here on only for the thread that has the turn.
    context: host_mod.Context,
    fonts: ?*engine_mod.InstalledFonts = null,
    pages: std.ArrayList(*ServedPage) = .empty,
    /// Those from `next_order` on are not obeyed yet.
    orders: std.ArrayList(Order) = .empty,
    next_order: usize = 0,
    /// The thread has to end, and what it waited for in the middle of a page could not tell `serve`.
    is_canceled: bool = false,
    /// How many scripts wait for clients.
    waiting: usize = 0,
    /// How often one has gone on, or a page had something for another one.
    switches: usize = 0,
    next_number: u64 = 1,
    /// The one that an order was for.
    next_up: ?*Wait = null,
    /// Whether the thread of a script that waits has nobody to leave the other pages to.
    is_alone: bool = false,

    pub fn create(browser: *Browser) !*Worker {
        const gpa = browser.gpa;
        const self = try gpa.create(Worker);
        self.* = .{ .gpa = gpa, .io = browser.io, .browser = browser, .context = .init(gpa), .downloads = .{ .gpa = gpa, .io = browser.io, .listener = .{ .ctx = self, .call = download_news.pass } } };
        errdefer {
            self.context.deinit();
            gpa.destroy(self);
        }
        try self.turns.threads.concurrent(self.io, run, .{self});
        return self;
    }

    /// Waits for the threads, which a running script does not hold up.
    pub fn destroy(self: *Worker) void {
        const gpa = self.gpa;
        self.end();
        self.downloads.deinit();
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
        self.turns.threads.cancel(self.io);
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

    pub fn beginPage(self: *Worker, page: Id) void {
        self.orderOrCancel(.{ .begin = page });
    }

    pub fn detach(self: *Worker, page: Id, client: *Client, session: ?Id) void {
        self.orderOrCancel(.{ .detach = .{ .page = page, .client = client, .session = session } });
    }

    pub fn closePage(self: *Worker, page: Id) void {
        self.orderOrCancel(.{ .close = page });
    }

    /// Closes the page unless its user wants to stay.
    pub fn leavePage(self: *Worker, page: Id) !void {
        try self.put(.{ .leave = page });
    }

    /// The thread ends, and says so with `.ended`.
    pub fn stop(self: *Worker) void {
        self.orderOrCancel(.stop);
    }

    /// Without memory for the order the context cannot go on as the browser believes it does.
    fn orderOrCancel(self: *Worker, order: Order) void {
        self.put(order) catch self.end();
    }

    // The threads.

    /// A page has something for another one, which may have had its turn before.
    pub fn stir(self: *Worker) void {
        self.switches +%= 1;
    }

    fn run(self: *Worker) void {
        self.turns.begin(self.io);
        defer self.turns.end(self.io);
        if (self.serve()) |_| return else |_| {}
        self.is_canceled = true;
        // The scripts that wait end one after the other. The thread of the last one gives everything back.
        for (self.pages.items) |page| if (page.wait) |waiting| return Turns.call(self.io, &waiting.place);
        for (self.pages.items) |page| while (page.takeKept()) |order| self.drop(order);
        for (self.orders.items[self.next_order..]) |order| self.drop(order);
        self.orders.deinit(self.gpa);
        for (self.pages.items) |page| page.destroy();
        self.pages.deinit(self.gpa);
        self.context.deinit();
        if (self.fonts) |fonts| fonts.destroy();
        self.inbox.shut(self.io);
        self.browser.inbox.put(self.gpa, self.io, .{ .ended = self }) catch {};
    }

    /// Returns when another thread has been called to go on.
    fn serve(self: *Worker) error{ Stopped, Canceled }!void {
        const at_once: Io.Timeout = .{ .duration = .{ .raw = .zero, .clock = .awake } };
        // When the pages want something is not known yet.
        var pause = at_once;
        while (true) {
            if (self.is_canceled) return error.Canceled;
            self.takeOrders(pause) catch return error.Canceled;
            while (self.nextOrder()) |order| {
                try self.obey(order);
                if (self.is_canceled) return error.Canceled;
                if (self.next_up) |next| {
                    self.next_up = null;
                    return Turns.call(self.io, &next.place);
                }
            }

            const before = self.switches;
            var due: ?u64 = null;
            var i: usize = 0;
            while (i < self.pages.items.len) {
                const page = self.pages.items[i];
                if (page.wait != null) {
                    i += 1;
                    continue;
                }
                try self.obeyKept(page.name);
                if (!self.isAt(page, i)) continue;
                const next = page.step() catch |err| {
                    if (err == error.Canceled) return error.Canceled;
                    self.crash(page);
                    continue;
                };
                if (self.is_canceled) return error.Canceled;
                if (next) |ms| due = @min(due orelse ms, ms);
                if (self.isAt(page, i)) i += 1;
            }
            pause = if (self.switches != before or self.isStorageChanged())
                at_once
            else if (due) |ms|
                .{ .duration = .{ .raw = .fromMilliseconds(@min(ms, std.time.ms_per_hour)), .clock = .awake } }
            else
                .none;
        }
    }

    /// Whether a page that can go on has yet to hear of what another one has stored.
    fn isStorageChanged(self: *const Worker) bool {
        for (self.context.storage.subscribers.items) |*subscriber| {
            if (subscriber.queue.items.len > 0) break;
        } else return false;
        for (self.pages.items) |page| if (page.wait == null and page.page.hasStorageEvents()) return true;
        return false;
    }

    fn isAt(self: *const Worker, page: *const ServedPage, i: usize) bool {
        return i < self.pages.items.len and self.pages.items[i] == page;
    }

    fn nextOrder(self: *Worker) ?Order {
        if (self.next_order == self.orders.items.len) {
            self.orders.clearRetainingCapacity();
            self.next_order = 0;
            return null;
        }
        defer self.next_order += 1;
        return self.orders.items[self.next_order];
    }

    /// For a script of `page` that waits for a client: passes on what the page has for its clients, and lets
    /// the other pages go on until there is an answer. False when none is to be waited for any more.
    pub fn wait(self: *Worker, page: *ServedPage, on: Wait.For) !bool {
        if (self.is_canceled) return error.Canceled;
        try page.flush(null);
        if (on == .dialog and !page.hasListener()) return false;
        for (page.kept.items[page.next_kept..]) |*order| if (order.endingOf(&page.name) != null) return false;
        var own: Wait = .{ .on = on };
        page.wait = &own;
        defer page.wait = null;
        self.waiting += 1;
        defer self.waiting -= 1;
        if (self.handOver()) {
            defer _ = self.browser.waiting.fetchSub(1, .monotonic);
            self.turns.wait(self.io, &own.place);
        } else self.attend(&own);
        self.switches +%= 1;
        if (own.failure) |err| return err;
        if (self.is_canceled) return error.Canceled;
        return !own.is_left;
    }

    /// Whether there is another thread for the other pages.
    fn handOver(self: *Worker) bool {
        if (self.waiting > max_waiting) return false;
        const all = &self.browser.waiting;
        if (all.fetchAdd(1, .monotonic) < max_waiting_in_all) {
            if (self.turns.threads.concurrent(self.io, run, .{self})) |_| return true else |_| {}
        }
        _ = all.fetchSub(1, .monotonic);
        return false;
    }

    /// Without a thread for them the other pages stand still, until one that waits has its answer.
    fn attend(self: *Worker, own: *Wait) void {
        self.is_alone = true;
        defer self.is_alone = false;
        while (!self.is_canceled) {
            while (self.nextOrder()) |order| {
                self.obey(order) catch {
                    self.is_canceled = true;
                };
                if (self.is_canceled) return;
                const next = self.next_up orelse continue;
                self.next_up = null;
                if (next == own) return;
                // Its thread goes on with everything.
                self.is_alone = false;
                Turns.call(self.io, &next.place);
                return self.turns.wait(self.io, &own.place);
            }
            self.takeOrders(.none) catch {
                self.is_canceled = true;
            };
        }
    }

    /// The thread that waits like this has the turn next.
    pub fn callUp(self: *Worker, waiting: *Wait) void {
        if (waiting.is_called) return;
        waiting.is_called = true;
        std.debug.assert(self.next_up == null);
        self.next_up = waiting;
    }

    fn leave(self: *Worker, waiting: *Wait) void {
        waiting.is_left = true;
        self.callUp(waiting);
    }

    /// An order for a page that nothing else can be done with now. What its script waits for is dealt with,
    /// and the rest has to wait as well.
    fn keep(self: *Worker, page: *ServedPage, order: Order) void {
        switch (order) {
            .message => |*it| {
                const is_about_requests = interception.isAbout(it.passed.message.method);
                if (is_about_requests or std.mem.eql(u8, it.passed.message.method, "Page.handleJavaScriptDialog")) {
                    // Delivery consumes the text backing the method name.
                    const decides = interception.decides(it.passed.message.method);
                    self.deliver(page, it.passed) catch |err| return self.fail(page, err);
                    if (page.wait) |waiting| {
                        if (waiting.on == .requests and decides) self.callUp(waiting);
                    }
                    return;
                }
            },
            .detach => |it| if (page.wait) |waiting| if (page.find(it.client, it.session)) |attached| switch (waiting.on) {
                .requests => if (attached.hears.fetch) {
                    attached.hears.fetch = false;
                    if (page.command("Fetch.disable", "{}")) |_| self.callUp(waiting) else |err| self.fail(page, err);
                },
                .dialog => {
                    attached.is_going = true;
                    if (!page.hasListener()) self.leave(waiting);
                },
            },
            else => {},
        }
        if (page.wait) |waiting| if (order.endingOf(&page.name) != null) self.leave(waiting);
        page.kept.append(self.gpa, order) catch {
            self.drop(order);
            self.is_canceled = true;
        };
    }

    /// The page cannot go on. A script that waits hears of it first.
    fn fail(self: *Worker, page: *ServedPage, err: anyerror) void {
        if (page.wait) |waiting| {
            waiting.failure = err;
            self.callUp(waiting);
        } else if (err == error.Canceled) {
            self.is_canceled = true;
        } else self.crash(page);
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
        const is_over = for (page.kept.items[page.next_kept..]) |*order| {
            if (search.sees(order)) break true;
        } else for (self.orders.items[self.next_order..]) |*order| {
            if (search.sees(order)) break true;
        } else self.inbox.holds(self.io, &search);
        if (is_over or search.found == null) return is_over;
        if (page.leave_by == .none) page.leave_by = (Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(leave_ms), .clock = .awake } }).toDeadline(self.io);
        return page.leave_by.toDurationFromNow(self.io).?.raw.toMilliseconds() <= 0;
    }

    fn obey(self: *Worker, order: Order) error{ Stopped, Canceled }!void {
        if (order.pageOf()) |name| if (self.find(name)) |page| {
            if (page.wait != null or self.is_alone) return self.keep(page, order);
            try self.obeyKept(name);
        };
        return self.do(order);
    }

    fn obeyKept(self: *Worker, name: Id) error{ Stopped, Canceled }!void {
        while (self.find(name)) |page| {
            try self.do(page.takeKept() orelse return);
            if (self.is_canceled) return error.Canceled;
        }
    }

    fn do(self: *Worker, order: Order) error{ Stopped, Canceled }!void {
        self.noteBegun(&order);
        const page = switch (order) {
            .stop => return error.Stopped,
            .of_context => |passed| {
                defer passed.done(self.gpa);
                return cookies.answer(self, &passed);
            },
            .open => |new| return self.open(new.page, new.width, new.height) catch self.browser.inbox.put(self.gpa, self.io, .{ .crashed = new.page }) catch {},
            .close => |name| if (self.find(name)) |page| return self.remove(page) else return,
            inline .attach, .detach, .message, .resize, .go, .begin, .leave => |it| self.find(if (@TypeOf(it) == Id) it else it.page) orelse {
                if (order == .message) {
                    const passed = &order.message.passed;
                    passed.route().fail(.server_error, "Target crashed");
                }
                return order.drop(self.gpa);
            },
        };
        (switch (order) {
            .attach => |attached| page.attach(attached.client, attached.session),
            .detach => |detached| page.detach(detached.client, detached.session),
            .message => |message| self.deliver(page, message.passed),
            .resize => |size| page.page.engine.setViewport(size.width, size.height),
            .go => |go| go: {
                defer self.gpa.free(go.url);
                break :go page.page.start(go.url);
            },
            .begin => popups.begin(page),
            .leave => left: {
                if (!(page.page.engine.mayLeave() catch |err| break :left err)) {
                    page.is_closing = false;
                    break :left;
                }
                break :left self.browser.inbox.put(self.gpa, self.io, .{ .left = page.name });
            },
            .stop, .of_context, .open, .close => unreachable,
        }) catch |err| {
            if (err == error.Canceled) return error.Canceled;
            self.crash(page);
        };
    }

    fn deliver(self: *Worker, page: *ServedPage, request: Passed) !void {
        var passed = request;
        defer passed.done(self.gpa);
        try page.receive(&passed);
    }

    fn open(self: *Worker, name: Id, width: u32, height: u32) !void {
        if (self.fonts == null and self.browser.options.has_fonts) self.fonts = try .create(self.gpa, self.io);
        try self.pages.ensureUnusedCapacity(self.gpa, 1);
        self.pages.appendAssumeCapacity(try .create(self, name, width, height, null));
    }

    pub fn find(self: *const Worker, name: Id) ?*ServedPage {
        for (self.pages.items) |page| if (std.mem.eql(u8, &page.name, &name)) return page;
        return null;
    }

    fn remove(self: *Worker, page: *ServedPage) void {
        _ = self.pages.orderedRemove(std.mem.indexOfScalar(*ServedPage, self.pages.items, page).?);
        // Whoever sent them hears that there is no page.
        while (page.takeKept()) |order| self.do(order) catch {};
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
