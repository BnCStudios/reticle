//! The browser as its clients see it: contexts, targets and sessions. One thread has all of it. The
//! pages of a context are on the thread of its `Worker`, and what a client sends to a page goes there.

const std = @import("std");
const host_mod = @import("host");
const client_mod = @import("client.zig");
const filter_mod = @import("filter.zig");
const DownloadNews = @import("download_news.zig").DownloadNews;
const message_mod = @import("message.zig");
const methods = @import("browser_methods.zig");
const popups = @import("popups.zig");
const Inbox = @import("inbox.zig").Inbox;
const Worker = @import("worker.zig").Worker;

const Allocator = std.mem.Allocator;
const Client = client_mod.Client;
const Filter = filter_mod.Filter;
const Id = message_mod.Id;
const Io = std.Io;
const Message = message_mod.Message;

pub const Options = struct {
    /// Of the window of a new page.
    width: u32 = 1280,
    height: u32 = 720,
    limits: client_mod.Limits = .{},
    max_contexts: usize = 256,
    /// Over all contexts.
    max_tabs: usize = 1024,
    /// Of one client, with the one that its connection has by itself.
    max_sessions: usize = 1024,
    /// Whether pages use the fonts of the computer.
    has_fonts: bool = true,
};

pub const Context = struct {
    id: Id,
    worker: *Worker,
    /// The client that takes the context with it when it goes.
    owner: ?*Client = null,
    /// The sessions that hear of downloads.
    download_sessions: std.ArrayList(*Session) = .empty,

    fn destroy(self: *Context, gpa: Allocator) void {
        self.download_sessions.deinit(gpa);
        gpa.destroy(self);
    }
};

/// A page, and the tab around it, which some clients want to see first.
pub const Tab = struct {
    context: *Context,
    page: Id,
    tab: Id,
    window: i64,
    bounds: Bounds,
    url: []u8,
    title: []u8,
    /// Where the page goes once the sessions that hold it let it start.
    start: ?[]u8 = null,
    opener: ?Opener = null,

    fn deinit(self: *Tab, gpa: Allocator) void {
        gpa.free(self.url);
        gpa.free(self.title);
        if (self.start) |url| gpa.free(url);
        if (self.opener) |opener| gpa.free(opener.frame);
        gpa.destroy(self);
    }
};

/// The page that has opened another one.
pub const Opener = struct {
    page: Id,
    frame: []u8,
    /// Whether the new one has something of it.
    is_known: bool,
};

pub const Bounds = struct { left: i64 = 0, top: i64 = 0, width: u32, height: u32 };

pub const Target = union(enum) {
    browser,
    tab: *Tab,
    page: *Tab,

    fn kind(target: Target) filter_mod.Kind {
        return switch (target) {
            .browser => .browser,
            .tab => .tab,
            .page => .page,
        };
    }

    pub fn owner(target: Target) ?*Tab {
        return switch (target) {
            .browser => null,
            .tab, .page => |tab| tab,
        };
    }
};

pub const Session = struct {
    /// Null for the one that a connection has by itself.
    id: ?Id,
    client: *Client,
    target: Target,
    parent: ?*Session = null,
    /// What this session attaches to by itself.
    attaches: Filter = .empty,
    holds: bool = false,
    /// What it hears of.
    discovers: Filter = .empty,
    /// The page waits for it with its first address.
    is_holding: bool = false,
    /// Whether `Target.setAutoAttach` made it.
    is_automatic: bool = false,

    /// How deep a client can attach from session to session. What attaches by itself goes two deeper.
    const max_depth = 16;

    pub fn isDeep(self: *const Session) bool {
        var depth: usize = 0;
        var around = self.parent;
        while (around) |session| : (around = session.parent) depth += 1;
        return depth >= max_depth;
    }

    pub fn name(self: *const Session) ?*const Id {
        return if (self.id) |*id| id else null;
    }
};

pub const Event = union(enum) {
    /// Each of these has one reference to the client, which the event takes over.
    connected: struct { client: *Client, page: ?Id },
    message: struct { client: *Client, text: []u8 },
    gone: *Client,
    /// The browser takes over the texts.
    moved: struct { page: Id, url: []u8, title: []u8 },
    crashed: Id,
    /// The page has agreed to be closed.
    left: Id,
    download: *DownloadNews,
    opened: *popups.News,
    /// The worker's thread has nothing more to do.
    ended: *Worker,
    request: *Request,
    stop,
};

/// Something that a caller on another thread waits for.
pub const Request = struct {
    what: union(enum) { list, open: []const u8, close: Id, find: Id },
    /// For the result.
    arena: Allocator,
    result: anyerror![]const Shown = error.Stopped,
    done: Io.Event = .unset,
};

pub const Shown = struct { id: Id, title: []const u8, url: []const u8 };

pub const Browser = struct {
    gpa: Allocator,
    io: Io,
    host: *host_mod.Host,
    options: Options,
    id: Id,
    inbox: Inbox(Event) = .{},
    task: Io.Future(void) = undefined,
    /// Set when a client closed the browser.
    over: Io.Event = .unset,
    is_stopping: bool = false,
    /// How many threads of all contexts wait for clients.
    waiting: std.atomic.Value(usize) = .init(0),
    workers: std.ArrayList(*Worker) = .empty,
    /// The first one is always there.
    contexts: std.ArrayList(*Context) = .empty,
    tabs: std.ArrayList(*Tab) = .empty,
    sessions: std.ArrayList(*Session) = .empty,
    next_window: i64 = 1,

    /// `host` has to stay until `destroy`.
    pub fn create(host: *host_mod.Host, options: Options) !*Browser {
        const gpa = host.gpa;
        const self = try gpa.create(Browser);
        self.* = .{ .gpa = gpa, .io = host.io, .host = host, .options = options, .id = message_mod.newId(host.io) };
        errdefer self.free();
        const first = try self.openContext(null);
        _ = try self.openTab(first, "about:blank", .{ .width = options.width, .height = options.height });
        self.task = try self.io.concurrent(run, .{self});
        return self;
    }

    /// Ends every page. The clients have to be gone, or they get nothing more.
    pub fn destroy(self: *Browser) void {
        // Without memory for the message.
        self.inbox.put(self.gpa, self.io, .stop) catch self.inbox.shut(self.io);
        self.task.await(self.io);
        self.free();
    }

    fn free(self: *Browser) void {
        const gpa = self.gpa;
        var left: std.ArrayList(Event) = .empty;
        self.inbox.close(self.io, &left);
        for (left.items) |event| self.forget(event);
        left.deinit(gpa);
        while (self.sessions.items.len > 0) self.dropSession(self.sessions.items[self.sessions.items.len - 1]);
        for (self.tabs.items) |tab| tab.deinit(gpa);
        for (self.contexts.items) |context| context.destroy(gpa);
        for (self.workers.items) |worker| worker.destroy();
        // What the workers still had to say.
        self.sessions.deinit(gpa);
        self.tabs.deinit(gpa);
        self.contexts.deinit(gpa);
        self.workers.deinit(gpa);
        self.inbox.deinit(gpa);
        gpa.destroy(self);
    }

    /// For events that nobody deals with any more.
    fn forget(self: *Browser, event: Event) void {
        switch (event) {
            .connected => |new| {
                new.client.close();
                new.client.release();
            },
            .message => |message| {
                message.client.done(message.text.len);
                self.gpa.free(message.text);
                message.client.release();
            },
            .gone => |client| client.release(),
            .moved => |moved| {
                self.gpa.free(moved.url);
                self.gpa.free(moved.title);
            },
            .request => |request| request.done.set(self.io),
            inline .download, .opened => |news| news.destroy(),
            .crashed, .left, .ended, .stop => {},
        }
    }

    /// From any thread. Null when the browser has stopped or there is no memory for the question.
    pub fn ask(self: *Browser, request: *Request) anyerror![]const Shown {
        try self.inbox.put(self.gpa, self.io, .{ .request = request });
        request.done.waitUncancelable(self.io);
        return request.result;
    }

    fn run(self: *Browser) void {
        var events: std.ArrayList(Event) = .empty;
        defer events.deinit(self.gpa);
        while (!self.is_stopping) {
            self.inbox.take(self.io, &events, .none) catch return;
            for (events.items) |event| {
                if (self.is_stopping) self.forget(event) else self.handle(event);
            }
            events.clearRetainingCapacity();
        }
    }

    fn handle(self: *Browser, event: Event) void {
        switch (event) {
            .connected => |new| self.connect(new.client, new.page) catch {
                new.client.close();
                new.client.release();
            },
            .message => |message| {
                defer message.client.release();
                self.receive(message.client, message.text);
            },
            .gone => |client| {
                defer client.release();
                self.disconnect(client);
            },
            .moved => |moved| self.noteMove(moved.page, moved.url, moved.title),
            .crashed => |page| if (self.findTab(page)) |tab| self.noteCrash(tab, "oom"),
            .left => |page| if (self.findTab(page)) |tab| self.closeTab(tab),
            .download => |news| {
                defer news.destroy();
                for (self.contexts.items) |context| if (context.worker == news.worker) {
                    for (context.download_sessions.items) |session| news.tell(session);
                };
            },
            .opened => |news| {
                defer news.destroy();
                self.adoptTab(news) catch if (self.findTab(news.page)) |tab| self.closeTab(tab) else news.worker.closePage(news.page);
            },
            .ended => |worker| self.retire(worker),
            .request => |request| {
                request.result = self.reply(request);
                request.done.set(self.io);
            },
            .stop => self.is_stopping = true,
        }
    }

    /// Normally the context is already gone. A worker can also run out of
    /// memory while its context and all its targets are still visible.
    fn retire(self: *Browser, worker: *Worker) void {
        const index = std.mem.indexOfScalar(*Worker, self.workers.items, worker).?;
        for (self.contexts.items, 0..) |context, i| {
            if (context.worker != worker) continue;
            var n = self.tabs.items.len;
            while (n > 0) {
                n -= 1;
                const tab = self.tabs.items[n];
                if (tab.context == context) self.noteCrash(tab, "oom");
            }
            if (i == 0) {
                // Never promote somebody's private context to the default.
                const replacement = Worker.create(self) catch {
                    // No default context remains. Stop accepting work before
                    // another event can interpret a private one as the default.
                    self.is_stopping = true;
                    var left: std.ArrayList(Event) = .empty;
                    self.inbox.close(self.io, &left);
                    for (left.items) |event| self.forget(event);
                    left.deinit(self.gpa);
                    for (self.sessions.items) |session| session.client.close();
                    self.over.set(self.io);
                    _ = self.contexts.orderedRemove(i);
                    context.destroy(self.gpa);
                    break;
                };
                context.worker = replacement;
                self.workers.items[index] = replacement;
                return worker.destroy();
            }
            _ = self.contexts.orderedRemove(i);
            context.destroy(self.gpa);
            break;
        }
        _ = self.workers.swapRemove(index);
        worker.destroy();
    }

    // Clients and sessions.

    /// Takes over the reference unless it fails.
    fn connect(self: *Browser, client: *Client, page: ?Id) !void {
        const target: Target = if (page) |id| .{ .page = self.findTab(id) orelse return error.NoTarget } else .browser;
        _ = try self.addSession(.{ .id = null, .client = client, .target = target });
    }

    /// The session takes over a reference to the client, if this does not fail.
    fn addSession(self: *Browser, new: Session) !*Session {
        try self.sessions.ensureUnusedCapacity(self.gpa, 1);
        const session = try self.gpa.create(Session);
        errdefer self.gpa.destroy(session);
        session.* = new;
        if (new.target == .page) try new.target.page.context.worker.attach(new.target.page.page, new.client, new.id);
        self.sessions.appendAssumeCapacity(session);
        return session;
    }

    /// Without its children, and without telling anybody.
    fn dropSession(self: *Browser, session: *Session) void {
        _ = self.sessions.orderedRemove(std.mem.indexOfScalar(*Session, self.sessions.items, session).?);
        for (self.contexts.items) |context| hearDownloads(context, session, false, self.gpa) catch unreachable;
        session.client.release();
        self.gpa.destroy(session);
    }

    /// Only what begins to be heard needs memory.
    pub fn hearDownloads(context: *Context, session: *Session, hears: bool, gpa: Allocator) !void {
        const sessions = &context.download_sessions;
        const i = std.mem.indexOfScalar(*Session, sessions.items, session);
        if (hears) {
            if (i == null) try sessions.append(gpa, session);
        } else if (i) |at| _ = sessions.swapRemove(at);
    }

    fn disconnect(self: *Browser, client: *Client) void {
        var i = self.sessions.items.len;
        while (i > 0) {
            i -= 1;
            const session = self.sessions.items[i];
            if (session.client != client) continue;
            self.letStart(session);
            if (session.target == .page) session.target.page.context.worker.detach(session.target.page.page, client, session.id);
            self.dropSession(session);
        }
        i = self.contexts.items.len;
        while (i > 1) {
            i -= 1;
            if (self.contexts.items[i].owner == client) self.closeContext(self.contexts.items[i]);
        }
    }

    pub fn findSession(self: *const Browser, client: *const Client, name: []const u8) ?*Session {
        for (self.sessions.items) |session| {
            if (session.client == client and session.id != null and std.mem.eql(u8, &session.id.?, name)) return session;
        }
        return null;
    }

    fn rootOf(self: *const Browser, client: *const Client) ?*Session {
        for (self.sessions.items) |session| if (session.client == client and session.id == null) return session;
        return null;
    }

    /// `parent` attaches to the target, once.
    pub fn attach(self: *Browser, parent: *Session, target: Target, how: enum { asked, by_itself }) !*Session {
        var count: usize = 0;
        for (self.sessions.items) |session| count += @intFromBool(session.client == parent.client);
        if (count >= self.options.max_sessions) return error.SessionsUsedUp;
        const client = parent.client.retain();
        const session = self.addSession(.{
            .id = message_mod.newId(self.io),
            .client = client,
            .target = target,
            .parent = parent,
            .is_holding = parent.holds and target != .browser,
            .is_automatic = how == .by_itself,
        }) catch |err| {
            client.release();
            return err;
        };
        self.tell(parent, "Target.attachedToTarget", .{
            .sessionId = @as([]const u8, &session.id.?),
            .targetInfo = self.infoOf(target),
            .waitingForDebugger = session.is_holding,
        });
        return session;
    }

    /// For `Target.setAutoAttach`, once for each target.
    fn attachByItself(self: *Browser, parent: *Session, target: Target) !void {
        for (self.sessions.items) |session| if (session.is_automatic and session.parent == parent and std.meta.eql(session.target, target)) return;
        _ = try self.attach(parent, target, .by_itself);
    }

    /// When the client has no room for it, the others are still told.
    fn attachIfRoom(self: *Browser, parent: *Session, target: Target) !void {
        self.attachByItself(parent, target) catch |err| if (err != error.SessionsUsedUp) return err;
    }

    /// With all that it is attached to.
    pub fn detach(self: *Browser, session: *Session) void {
        while (true) {
            var last = session;
            while (self.childOf(last)) |child| last = child;
            self.end(last);
            if (last == session) return;
        }
    }

    pub fn childOf(self: *const Browser, session: *const Session) ?*Session {
        for (self.sessions.items) |child| if (child.parent == session) return child;
        return null;
    }

    /// One without children.
    fn end(self: *Browser, session: *Session) void {
        self.letStart(session);
        if (session.target == .page) session.target.page.context.worker.detach(session.target.page.page, session.client, session.id);
        if (session.parent) |parent| self.tell(parent, "Target.detachedFromTarget", .{
            .sessionId = @as([]const u8, &session.id.?),
            .targetId = @as([]const u8, self.idOf(session.target)),
        });
        self.dropSession(session);
    }

    pub fn tell(self: *Browser, session: *Session, method: []const u8, params: anytype) void {
        session.client.sendMade(message_mod.event(self.gpa, session.name(), method, params));
    }

    // Messages.

    /// Takes over the text.
    fn receive(self: *Browser, client: *Client, text: []u8) void {
        const len = text.len;
        const is_passed_on = self.route(client, text) catch |err| passed: {
            const code: message_mod.Code, const why: []const u8 = switch (err) {
                error.NotJson => .{ .parse_error, "Message must be a valid JSON" },
                error.NoId => .{ .invalid_request, "Message must have integer 'id' property" },
                error.NoMethod => .{ .invalid_request, "Message must have string 'method' property" },
                error.InvalidSession => .{ .invalid_request, "Message may have string 'sessionId' property" },
                error.InvalidParams => .{ .invalid_request, "Message may have object 'params' property" },
                error.Closed, error.OutOfMemory => .{ .server_error, "Out of memory" },
            };
            client.sendMade(message_mod.failure(self.gpa, null, null, code, why));
            break :passed false;
        };
        if (is_passed_on) return;
        self.gpa.free(text);
        client.done(len);
    }

    /// Whether a worker has taken over the text.
    fn route(self: *Browser, client: *Client, text: []u8) !bool {
        const message: Message = try .parse(self.gpa, text);
        const session = (if (message.session) |name| self.findSession(client, name) else self.rootOf(client)) orelse {
            client.sendMade(message_mod.failure(self.gpa, null, message.id, .session_not_found, "Session with given id not found."));
            return false;
        };
        if (session.target == .page and !methods.isOfBrowser(message.method)) {
            const tab = session.target.page;
            // The worker can be done with the text before `pass` returns.
            const lets_start = std.mem.eql(u8, message.method, "Runtime.runIfWaitingForDebugger");
            try tab.context.worker.pass(tab.page, session.id, client, message, text);
            if (lets_start) self.letStart(session);
            return true;
        }
        return methods.call(self, session, message, text);
    }

    // Contexts and targets.

    pub fn openContext(self: *Browser, owner: ?*Client) !*Context {
        if (self.contexts.items.len >= self.options.max_contexts) return error.TooManyContexts;
        try self.contexts.ensureUnusedCapacity(self.gpa, 1);
        try self.workers.ensureUnusedCapacity(self.gpa, 1);
        const context = try self.gpa.create(Context);
        errdefer self.gpa.destroy(context);
        context.* = .{ .id = message_mod.newId(self.io), .worker = try .create(self), .owner = owner };
        self.workers.appendAssumeCapacity(context.worker);
        self.contexts.appendAssumeCapacity(context);
        return context;
    }

    pub fn closeContext(self: *Browser, context: *Context) void {
        var i = self.tabs.items.len;
        while (i > 0) {
            i -= 1;
            if (self.tabs.items[i].context == context) self.closeTab(self.tabs.items[i]);
        }
        _ = self.contexts.orderedRemove(std.mem.indexOfScalar(*Context, self.contexts.items, context).?);
        context.worker.stop();
        context.destroy(self.gpa);
    }

    pub fn findContext(self: *const Browser, name: []const u8) ?*Context {
        for (self.contexts.items) |context| if (std.mem.eql(u8, &context.id, name)) return context;
        return null;
    }

    pub fn openTab(self: *Browser, context: *Context, url: []const u8, bounds: Bounds) !*Tab {
        const start = if (std.mem.eql(u8, url, "about:blank")) null else url;
        const tab = try self.newTab(context, message_mod.newId(self.io), start, bounds);
        {
            errdefer tab.deinit(self.gpa);
            try context.worker.openPage(tab.page, bounds.width, bounds.height);
        }
        return self.addTab(tab);
    }

    /// For a page that another one has opened, and that waits.
    fn adoptTab(self: *Browser, news: *const popups.News) !void {
        const context = for (self.contexts.items) |context| {
            if (context.worker == news.worker) break context;
        } else return error.NoContext;
        const tab = try self.newTab(context, news.page, news.url, .{ .width = news.width, .height = news.height });
        tab.opener = .{
            .page = news.opener,
            .frame = self.gpa.dupe(u8, news.frame) catch |err| {
                tab.deinit(self.gpa);
                return err;
            },
            .is_known = news.has_opener,
        };
        _ = try self.addTab(tab);
    }

    fn newTab(self: *Browser, context: *Context, page: Id, start: ?[]const u8, bounds: Bounds) !*Tab {
        const gpa = self.gpa;
        if (self.tabs.items.len >= self.options.max_tabs) return error.TooManyTargets;
        try self.tabs.ensureUnusedCapacity(gpa, 1);
        {
            const tab = try gpa.create(Tab);
            errdefer gpa.destroy(tab);
            const blank = try gpa.dupe(u8, "about:blank");
            errdefer gpa.free(blank);
            const title = try gpa.dupe(u8, "");
            errdefer gpa.free(title);
            const own_start = if (start) |url| try gpa.dupe(u8, url) else null;
            tab.* = .{ .context = context, .page = page, .tab = message_mod.newId(self.io), .window = self.next_window, .bounds = bounds, .url = blank, .title = title, .start = own_start };
            self.next_window += 1;
            return tab;
        }
    }

    /// Tells everybody of the tab. There is room for it.
    fn addTab(self: *Browser, tab: *Tab) !*Tab {
        self.tabs.appendAssumeCapacity(tab);
        for ([_]Target{ .{ .tab = tab }, .{ .page = tab } }) |target| {
            self.tellDiscoverers(target, "Target.targetCreated");
            // Attaching adds to the list.
            const count = self.sessions.items.len;
            for (0..count) |i| {
                const session = self.sessions.items[i];
                if (session.target == .browser and session.attaches.contains(target.kind())) try self.attachIfRoom(session, target);
            }
        }
        self.startIfFree(tab);
        return tab;
    }

    /// Attaches to what there is already.
    pub fn attachAll(self: *Browser, session: *Session) !void {
        for (0..self.tabs.items.len) |i| {
            const tab = self.tabs.items[i];
            switch (session.target) {
                .browser => for ([_]Target{ .{ .tab = tab }, .{ .page = tab } }) |target| {
                    if (session.attaches.contains(target.kind())) try self.attachByItself(session, target);
                },
                .tab => |own| if (own == tab and session.attaches.contains(.page)) {
                    try self.attachByItself(session, .{ .page = tab });
                },
                .page => {},
            }
        }
    }

    pub fn closeTab(self: *Browser, tab: *Tab) void {
        for ([_]Target{ .{ .page = tab }, .{ .tab = tab } }) |target| {
            while (for (self.sessions.items) |session| {
                if (std.meta.eql(session.target, target)) break session;
            } else null) |session| self.detach(session);
            self.tellDiscoverers(target, "Target.targetDestroyed");
        }
        _ = self.tabs.orderedRemove(std.mem.indexOfScalar(*Tab, self.tabs.items, tab).?);
        tab.context.worker.closePage(tab.page);
        tab.deinit(self.gpa);
    }

    /// The tab or the page with that name.
    pub fn findTarget(self: *const Browser, name: []const u8) ?Target {
        for (self.tabs.items) |tab| {
            if (std.mem.eql(u8, &tab.page, name)) return .{ .page = tab };
            if (std.mem.eql(u8, &tab.tab, name)) return .{ .tab = tab };
        }
        return if (std.mem.eql(u8, &self.id, name)) .browser else null;
    }

    fn findTab(self: *const Browser, page: Id) ?*Tab {
        for (self.tabs.items) |tab| if (std.mem.eql(u8, &tab.page, &page)) return tab;
        return null;
    }

    fn idOf(self: *const Browser, target: Target) *const Id {
        return switch (target) {
            .browser => &self.id,
            .tab => |tab| &tab.tab,
            .page => |tab| &tab.page,
        };
    }

    pub const Info = struct {
        targetId: []const u8,
        type: filter_mod.Kind,
        title: []const u8 = "",
        url: []const u8 = "",
        attached: bool,
        openerId: ?[]const u8 = null,
        openerFrameId: ?[]const u8 = null,
        canAccessOpener: bool = false,
        browserContextId: ?[]const u8 = null,
    };

    /// It points to the names and texts of the target.
    pub fn infoOf(self: *const Browser, target: Target) Info {
        var info: Info = .{ .targetId = self.idOf(target), .type = target.kind(), .attached = target == .browser };
        for (self.sessions.items) |session| info.attached = info.attached or std.meta.eql(session.target, target);
        if (target.owner()) |tab| {
            info.title = tab.title;
            info.url = tab.url;
            info.browserContextId = &tab.context.id;
            if (target == .page) if (tab.opener) |*opener| {
                info.openerId = &opener.page;
                info.openerFrameId = opener.frame;
                info.canAccessOpener = opener.is_known;
            };
        }
        return info;
    }

    fn tellDiscoverers(self: *Browser, target: Target, comptime method: []const u8) void {
        for (self.sessions.items) |session| if (session.discovers.contains(target.kind())) {
            if (comptime std.mem.eql(u8, method, "Target.targetDestroyed"))
                self.tell(session, method, .{ .targetId = @as([]const u8, self.idOf(target)) })
            else
                self.tell(session, method, .{ .targetInfo = self.infoOf(target) });
        };
    }

    // What pages do.

    fn letStart(self: *Browser, session: *Session) void {
        if (!session.is_holding) return;
        session.is_holding = false;
        self.startIfFree(session.target.owner().?);
    }

    fn startIfFree(self: *Browser, tab: *Tab) void {
        const url = tab.start orelse return;
        for (self.sessions.items) |session| if (session.is_holding and session.target.owner() == tab) return;
        tab.start = null;
        if (tab.opener != null) {
            self.gpa.free(url);
            tab.context.worker.beginPage(tab.page);
        } else tab.context.worker.goTo(tab.page, url);
    }

    pub fn letTabStart(self: *Browser, session: *Session) void {
        self.letStart(session);
    }

    /// Takes over the texts.
    fn noteMove(self: *Browser, page: Id, url: []u8, title: []u8) void {
        const tab = self.findTab(page) orelse {
            self.gpa.free(url);
            self.gpa.free(title);
            return;
        };
        // The first news of an empty page are none.
        const is_same = std.mem.eql(u8, tab.url, url) and std.mem.eql(u8, tab.title, title);
        self.gpa.free(tab.url);
        self.gpa.free(tab.title);
        tab.url = url;
        tab.title = title;
        if (is_same) return;
        self.tellDiscoverers(.{ .page = tab }, "Target.targetInfoChanged");
        self.tellDiscoverers(.{ .tab = tab }, "Target.targetInfoChanged");
    }

    pub fn noteCrash(self: *Browser, tab: *Tab, status: []const u8) void {
        for (self.sessions.items) |session| {
            if (session.target == .page and session.target.page == tab) self.tell(session, "Inspector.targetCrashed", struct {}{});
            if (session.discovers.contains(.page)) self.tell(session, "Target.targetCrashed", .{ .targetId = @as([]const u8, &tab.page), .status = status, .errorCode = 0 });
        }
        self.closeTab(tab);
    }

    fn reply(self: *Browser, request: *Request) anyerror![]const Shown {
        const arena = request.arena;
        var shown: std.ArrayList(Shown) = .empty;
        switch (request.what) {
            .list => for (self.tabs.items) |tab| try shown.append(arena, try showing(arena, tab)),
            .open => |url| {
                const size = &self.options;
                try shown.append(arena, try showing(arena, try self.openTab(self.contexts.items[0], url, .{ .width = size.width, .height = size.height })));
            },
            .find, .close => |page| {
                const tab = self.findTab(page) orelse return error.NoTarget;
                try shown.append(arena, try showing(arena, tab));
                if (request.what == .close) self.closeTab(tab);
            },
        }
        return shown.items;
    }

    fn showing(arena: Allocator, tab: *const Tab) !Shown {
        return .{ .id = tab.page, .title = try arena.dupe(u8, tab.title), .url = try arena.dupe(u8, tab.start orelse tab.url) };
    }
};
