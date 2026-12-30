//! A page and the sessions that clients have with it. The engine knows only one client: this gives
//! every session its answers, and the events that it has asked for.

const std = @import("std");
const host_mod = @import("host");
const history = @import("history.zig");
const interception = @import("interception.zig");
const message_mod = @import("message.zig");
const dialogs = @import("dialogs.zig");
const emulation = @import("server_emulation.zig");
const popups = @import("popups.zig");
const Client = @import("client.zig").Client;
const worker_mod = @import("worker.zig");

const Allocator = std.mem.Allocator;
const Id = message_mod.Id;
const Passed = worker_mod.Passed;
const Worker = worker_mod.Worker;

/// How often a page is looked at that waits for its network to be idle.
const idle_check_ms = 100;

/// The events that a session gets.
const Hears = struct {
    page: bool = false,
    runtime: bool = false,
    network: bool = false,
    log: bool = false,
    security: bool = false,
    dom: bool = false,
    lifecycle: bool = false,
    /// Whether it decides about the requests. Only one session can.
    fetch: bool = false,

    fn event(hears: *const Hears, text: []const u8) bool {
        const method = std.mem.cutPrefix(u8, text, "{\"method\":\"") orelse return false;
        if (std.mem.startsWith(u8, method, "Page.lifecycleEvent\"")) return hears.lifecycle;
        inline for (.{ .{ "Page.", "page" }, .{ "Runtime.", "runtime" }, .{ "Network.", "network" }, .{ "Security.", "security" }, .{ "DOM.", "dom" }, .{ "Fetch.", "fetch" } }) |domain| {
            if (std.mem.startsWith(u8, method, domain[0])) return @field(hears, domain[1]);
        }
        return true;
    }
};

const Domain = std.meta.FieldEnum(Hears);

const Switch = struct { domain: Domain, is_on: bool };

const switches: std.StaticStringMap(Switch) = .initComptime(.{
    .{ "Page.enable", Switch{ .domain = .page, .is_on = true } },
    .{ "Page.disable", Switch{ .domain = .page, .is_on = false } },
    .{ "Runtime.enable", Switch{ .domain = .runtime, .is_on = true } },
    .{ "Runtime.disable", Switch{ .domain = .runtime, .is_on = false } },
    .{ "Network.enable", Switch{ .domain = .network, .is_on = true } },
    .{ "Network.disable", Switch{ .domain = .network, .is_on = false } },
    .{ "Log.enable", Switch{ .domain = .log, .is_on = true } },
    .{ "Log.disable", Switch{ .domain = .log, .is_on = false } },
    .{ "Security.enable", Switch{ .domain = .security, .is_on = true } },
    .{ "DOM.enable", Switch{ .domain = .dom, .is_on = true } },
    .{ "DOM.disable", Switch{ .domain = .dom, .is_on = false } },
});

/// The methods for which the engine needs its host. The others are in the engine.
const own = std.StaticStringMap(*const fn (*ServedPage, *const Passed) anyerror!void).initComptime(.{
    .{ "Emulation.setGeolocationOverride", emulation.geolocation },
    .{ "Emulation.setLocaleOverride", emulation.locale },
    .{ "Emulation.setTimezoneOverride", emulation.timezone },
    .{ "Page.getNavigationHistory", history.get },
    .{ "Page.handleJavaScriptDialog", dialogs.handle },
    .{ "Page.navigateToHistoryEntry", history.goTo },
    .{ "Page.printToPDF", @import("server_pdf.zig").print },
    .{ "Page.reload", reload },
    .{ "Page.setInterceptFileChooserDialog", emulation.chooser },
    .{ "Page.stopLoading", stopLoading },
    .{ "Runtime.terminateExecution", ServedPage.done },
    // There is no cache.
    .{ "Network.setCacheDisabled", ServedPage.done },
});

/// The methods that end what the scripts of the page do, or wait for, when they come.
pub const ends_scripts: std.StaticStringMap(worker_mod.Ending) = .initComptime(.{
    .{ "Page.stopLoading", .now },
    .{ "Runtime.terminateExecution", .now },
    .{ "Page.navigate", .leaves },
    .{ "Page.navigateToHistoryEntry", .leaves },
    .{ "Page.reload", .leaves },
});

/// Whether only a frame of the page leaves: the name of one is that of the page with a number.
pub fn isForFrame(passed: *const Passed, page: *const Id) bool {
    if (!std.mem.eql(u8, passed.message.method, "Page.navigate")) return false;
    const start = std.mem.indexOf(u8, passed.message.params, page) orelse return false;
    const params = passed.message.params;
    const end = start + page.len;
    return start > 0 and params[start - 1] == '"' and end < params.len and params[end] == '-';
}

pub const Attached = struct {
    client: *Client,
    session: ?Id,
    /// What the engine knows it by.
    number: u64,
    hears: Hears = .{},
    intercept_chooser: bool = false,
    position: ?emulation.Position = null,
    original_zone: ?@import("engine").engine.TimeZone = null,
    /// Whether it goes as soon as the script that waits has ended.
    is_going: bool = false,
    /// What it has the engine run in new documents.
    scripts: std.ArrayList(u64) = .empty,

    fn is(self: *const Attached, client: *const Client, session: ?Id) bool {
        return self.client == client and std.meta.eql(self.session, session);
    }

    fn name(self: *const Attached) ?*const Id {
        return if (self.session) |*id| id else null;
    }
};

/// An answer that the engine still owes.
const Owed = struct {
    number: i64,
    route: message_mod.ReplyRoute,
    bytes: usize,

    fn done(self: Owed) void {
        self.route.client.done(self.bytes);
        self.route.client.release();
    }
};

pub const ServedPage = struct {
    worker: *Worker,
    /// The engine points to it.
    name: Id,
    page: *host_mod.Page,
    attached: std.ArrayList(Attached) = .empty,
    owed: std.ArrayList(Owed) = .empty,
    /// The engine gets numbers of ours, because two sessions may use the same ones.
    next_number: i64 = 1,
    /// How many messages the engine is just answering. A script of one can wait while there is another.
    asking: usize = 0,
    next_attached: u64 = 1,
    /// What the browser knows of the page.
    url: []u8 = &.{},
    title: []u8 = &.{},
    /// When the scripts of a page that a client wants to leave have to end.
    leave_by: std.Io.Timeout = .none,
    /// What a script of the page waits for. Nothing but that may be done with the page meanwhile.
    wait: ?*worker_mod.Wait = null,
    dialog: ?*dialogs.Showing = null,
    /// The orders that have come since, from `next_kept` on.
    kept: std.ArrayList(worker_mod.Order) = .empty,
    next_kept: usize = 0,
    /// What other pages call it.
    number: u64,
    /// Null for a page that no other one has opened.
    origin: ?popups.Origin,
    /// Whether it waits for `popups.begin`.
    is_held: bool,
    /// Where another page has sent it.
    start: ?popups.Start = null,
    /// A script has closed it, and it is about to go.
    is_closing: bool = false,

    pub fn create(worker: *Worker, name: Id, width: u32, height: u32, origin: ?popups.Origin) !*ServedPage {
        const gpa = worker.gpa;
        const self = try gpa.create(ServedPage);
        errdefer gpa.destroy(self);
        const host = worker.browser.host;
        self.* = .{ .worker = worker, .name = name, .number = worker.next_number, .origin = origin, .is_held = origin != null, .page = try .create(host, &worker.context, .{
            .width = width,
            .height = height,
            .fonts = if (worker.fonts) |fonts| &fonts.library else null,
            .wake = .{ .ctx = worker, .call = Worker.wake },
            .stop = .{ .ctx = self, .is_due = mustStop },
            .client = .{ .ctx = self, .call = interception.wait },
            .dialogs = .{ .ctx = self, .wait = dialogs.wait },
            .downloads = &worker.downloads,
            .popups = popups.hostFor(self),
            .opener = if (origin) |known| (if (known.has_opener) known.by else null) else null,
            .sandbox = if (origin) |known| known.sandbox else .{},
        }) };
        worker.next_number += 1;
        const state = self.page.engine.state;
        state.devtools.frame_id = &self.name;
        state.devtools.is_unstarted = self.is_held;
        state.devtools.max_message_bytes = worker.browser.options.limits.max_message_bytes +| 1024;
        state.devtools.events.max_events = max_events;
        return self;
    }

    fn mustStop(ctx: *anyopaque) bool {
        const self: *ServedPage = @ptrCast(@alignCast(ctx));
        return self.worker.mustStop(self);
    }

    /// They all leave after each message and each step.
    const max_events = 16_384;

    /// There are no kept orders any more.
    pub fn destroy(self: *ServedPage) void {
        const gpa = self.worker.gpa;
        std.debug.assert(self.wait == null and self.kept.items.len == 0);
        self.kept.deinit(gpa);
        if (self.start) |*start| start.deinit();
        self.page.destroy();
        for (self.attached.items) |*attached| {
            attached.scripts.deinit(gpa);
            attached.client.release();
        }
        self.attached.deinit(gpa);
        for (self.owed.items) |owed| owed.done();
        self.owed.deinit(gpa);
        gpa.free(self.url);
        gpa.free(self.title);
        gpa.destroy(self);
    }

    pub fn find(self: *ServedPage, client: *const Client, session: ?Id) ?*Attached {
        for (self.attached.items) |*attached| if (attached.is(client, session)) return attached;
        return null;
    }

    /// Takes over the reference.
    pub fn attach(self: *ServedPage, client: *Client, session: ?Id) !void {
        self.attached.append(self.worker.gpa, .{ .client = client, .session = session, .number = self.next_attached }) catch |err| {
            client.release();
            return err;
        };
        self.next_attached += 1;
    }

    /// The page is again as if the session had never been there.
    pub fn detach(self: *ServedPage, client: *Client, session: ?Id) !void {
        const gpa = self.worker.gpa;
        const i = for (self.attached.items, 0..) |*attached, i| {
            if (attached.is(client, session)) break i;
        } else return;
        var gone = self.attached.orderedRemove(i);
        emulation.restoreZone(self, &gone);
        defer gone.client.release();
        defer gone.scripts.deinit(gpa);
        var left: usize = 0;
        for (self.owed.items) |owed| {
            if (owed.route.client == client and std.meta.eql(owed.route.session, session)) {
                owed.done();
                continue;
            }
            self.owed.items[left] = owed;
            left += 1;
        }
        self.owed.items.len = left;
        self.forgetNodes(&gone);
        if (gone.hears.fetch) try self.command("Fetch.disable", "{}");
        for (gone.scripts.items) |number| {
            var params: [48]u8 = undefined;
            try self.command("Page.removeScriptToEvaluateOnNewDocument", std.fmt.bufPrint(&params, "{{\"identifier\":\"{d}\"}}", .{number}) catch unreachable);
        }
        if (gone.hears.log or gone.hears.network) self.watchNetwork();
        inline for (.{ .{ "page", "Page.disable" }, .{ "runtime", "Runtime.disable" } }) |domain| {
            if (@field(gone.hears, domain[0]) and !self.isHeard(domain[0])) try self.command(domain[1], "{}");
        }
        if (gone.hears.lifecycle and !self.isHeard("lifecycle")) try self.command("Page.setLifecycleEventsEnabled", "{\"enabled\":false}");
        if (self.attached.items.len == 0) {
            try self.command("Emulation.clearDeviceMetricsOverride", "{}");
            try self.command("Network.setExtraHTTPHeaders", "{\"headers\":{}}");
            try self.command("Network.setUserAgentOverride", "{\"userAgent\":\"\"}");
        }
    }

    fn forgetNodes(self: *ServedPage, attached: *const Attached) void {
        const devtools = self.page.engine.state.devtools;
        devtools.known_nodes.drop(devtools.allocator, attached.number);
    }

    pub fn isHeard(self: *const ServedPage, comptime domain: []const u8) bool {
        for (self.attached.items) |*attached| if (@field(attached.hears, domain)) return true;
        return false;
    }

    /// Whether a session that stays hears of dialogs.
    pub fn hasListener(self: *const ServedPage) bool {
        for (self.attached.items) |*attached| if (attached.hears.page and !attached.is_going) return true;
        return false;
    }

    /// The next one of the kept orders.
    pub fn takeKept(self: *ServedPage) ?worker_mod.Order {
        if (self.next_kept == self.kept.items.len) {
            self.kept.clearRetainingCapacity();
            self.next_kept = 0;
            return null;
        }
        defer self.next_kept += 1;
        return self.kept.items[self.next_kept];
    }

    /// Something that no client asked for.
    pub fn command(self: *ServedPage, method: []const u8, params: []const u8) !void {
        const gpa = self.worker.gpa;
        const message: message_mod.Message = .{ .id = 0, .method = method, .params = params };
        const text = try message.renumbered(gpa, 0);
        defer gpa.free(text);
        gpa.free(try self.page.engine.devtoolsDispatch(gpa, text));
    }

    // Messages.

    /// An error means that the page cannot go on.
    pub fn receive(self: *ServedPage, passed: *Passed) !void {
        const attached = self.find(passed.client, passed.session) orelse return;
        // What the page did before the message.
        try self.flush(null);
        // The legacy Network method has no browserContextId. Use only
        // this page's worker, even if the client supplies extra parameters.
        if (std.mem.eql(u8, passed.message.method, "Network.getAllCookies")) {
            var request = passed.*;
            request.message.method = "Storage.getCookies";
            return @import("cookies.zig").answer(self.worker, &request);
        }
        if (own.get(passed.message.method)) |method| {
            method(self, passed) catch |err| switch (err) {
                error.OutOfMemory, error.Canceled => return err,
                error.InvalidParams, error.InvalidPaper => self.fail(passed, .invalid_params, "Invalid parameters"),
                else => self.fail(passed, .server_error, @errorName(err)),
            };
            return self.flush(null);
        }
        if (std.mem.startsWith(u8, passed.message.method, "Fetch.")) return interception.receive(self, attached, passed);
        if (std.mem.eql(u8, passed.message.method, "Page.setLifecycleEventsEnabled")) return self.setLifecycle(attached, passed);
        if (switches.get(passed.message.method)) |change| return self.turn(attached, change, passed);
        if (std.mem.eql(u8, passed.message.method, "Page.navigate") and !isForFrame(passed, &self.name)) {
            // The client's wish goes before that of the page.
            self.page.engine.dropUnloadedNavigation();
            try self.ask(attached, passed, null);
            if (self.page.engine.takeUnloadedNavigation()) |taken| {
                var next = taken;
                defer next.deinit(self.worker.gpa);
                try self.page.startFor(&next);
            }
            return self.flush(null);
        }
        // As in Chrome, this turns the domain on.
        if (std.mem.eql(u8, passed.message.method, "DOM.getDocument")) attached.hears.dom = true;
        const before = self.page.beforeInput();
        try self.ask(attached, passed, null);
        if (std.mem.startsWith(u8, passed.message.method, "Input.")) self.page.afterInput(before);
    }

    /// Has the engine answer. With `only`, the events that come of it are for that session alone.
    pub fn ask(self: *ServedPage, attached: *Attached, passed: *Passed, only: ?*const Attached) !void {
        const gpa = self.worker.gpa;
        self.asking += 1;
        defer self.asking -= 1;
        try self.owed.ensureUnusedCapacity(gpa, self.asking);
        const number = self.next_number;
        self.next_number += 1;
        const text = try passed.message.renumbered(gpa, number);
        const devtools = self.page.engine.state.devtools;
        const client_before = devtools.client;
        devtools.client = attached.number;
        const given = given: {
            defer gpa.free(text);
            // The script of another message can be waiting for this one.
            const before = self.page.script_end;
            defer {
                self.page.script_end = before;
                devtools.client = client_before;
            }
            if (try timeoutOf(gpa, &passed.message)) |ms| self.page.limitScripts(ms);
            break :given self.page.engine.devtoolsDispatch(gpa, text) catch |err| {
                if (err == error.OutOfMemory) return err;
                return self.fail(passed, .server_error, @errorName(err));
            };
        };
        errdefer gpa.free(given);
        const route = passed.route();
        if (given.len == 0) {
            self.owed.appendAssumeCapacity(.{ .number = number, .route = route, .bytes = passed.text.len });
            passed.is_deferred = true;
        }
        if (std.mem.eql(u8, passed.message.method, "Page.addScriptToEvaluateOnNewDocument")) try noteScript(gpa, attached, given);
        // Chrome tells first what happened.
        try self.flush(only);
        if (given.len > 0) route.relay(given);
    }

    /// How long a client gives its script.
    fn timeoutOf(gpa: Allocator, message: *const message_mod.Message) !?u64 {
        if (!std.mem.eql(u8, message.method, "Runtime.evaluate") or std.mem.indexOf(u8, message.params, "\"timeout\"") == null) return null;
        const parsed = std.json.parseFromSlice(struct { timeout: ?f64 = null }, gpa, message.params, .{ .ignore_unknown_fields = true }) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else null;
        defer parsed.deinit();
        return std.math.lossyCast(u64, parsed.value.timeout orelse return null);
    }

    fn noteScript(gpa: Allocator, attached: *Attached, given: []const u8) !void {
        const before = "\"identifier\":\"";
        const start = (std.mem.indexOf(u8, given, before) orelse return) + before.len;
        const end = std.mem.indexOfScalarPos(u8, given, start, '"') orelse return;
        try attached.scripts.append(gpa, std.fmt.parseInt(u64, given[start..end], 10) catch return);
    }

    // Log subscribers need response statuses, but do not get the Network events.
    fn watchNetwork(self: *ServedPage) void {
        self.page.engine.state.devtools.network_enabled = self.isHeard("network") or self.isHeard("log");
    }

    /// Events for a domain are on in the engine as long as one session wants them.
    fn turn(self: *ServedPage, attached: *Attached, change: Switch, passed: *Passed) !void {
        switch (change.domain) {
            inline else => |domain| {
                const name = @tagName(domain);
                @field(attached.hears, name) = false;
                const others = self.isHeard(name);
                @field(attached.hears, name) = change.is_on;
                if (domain == .network or domain == .log) {
                    self.watchNetwork();
                    return self.done(passed);
                }
                if (domain == .dom and !change.is_on) self.forgetNodes(attached);
                if (domain == .dom or (others and !change.is_on)) return self.done(passed);
                // So that the engine tells once more what there is.
                if (others and domain == .runtime) try self.command("Runtime.disable", "{}");
            },
        }
        return self.ask(attached, passed, attached);
    }

    fn setLifecycle(self: *ServedPage, attached: *Attached, passed: *Passed) !void {
        const Params = struct { enabled: bool };
        const parsed = std.json.parseFromSlice(Params, self.worker.gpa, passed.message.params, .{ .ignore_unknown_fields = true }) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return self.fail(passed, .invalid_params, "enabled: a boolean is required");
        };
        defer parsed.deinit();
        attached.hears.lifecycle = parsed.value.enabled;
        if (!parsed.value.enabled and self.isHeard("lifecycle")) return self.done(passed);
        return self.ask(attached, passed, attached);
    }

    pub fn answer(self: *ServedPage, passed: *const Passed, result: anytype) void {
        _ = self;
        passed.route().result(result);
    }

    fn done(self: *ServedPage, passed: *const Passed) anyerror!void {
        self.answer(passed, struct {}{});
    }

    pub fn fail(self: *ServedPage, passed: *const Passed, code: message_mod.Code, why: []const u8) void {
        _ = self;
        passed.route().fail(code, why);
    }

    /// Sends what the engine has for the clients.
    pub fn flush(self: *ServedPage, only: ?*const Attached) !void {
        const gpa = self.worker.gpa;
        const state = self.page.engine.state;
        if (state.input_states.file_chooser) |node| {
            state.input_states.file_chooser = null;
            for (self.attached.items) |*attached| {
                if (!attached.intercept_chooser) continue;
                attached.client.sendMade(message_mod.event(gpa, attached.name(), "Page.fileChooserOpened", .{
                    .frameId = @as([]const u8, &self.name),
                    .backendNodeId = node,
                    .mode = if (state.dom.hasAttribute(node, "multiple")) @as([]const u8, "selectMultiple") else "selectSingle",
                }));
            }
        }
        while (self.page.engine.nextDevToolsEvent()) |next| {
            const text = next.text;
            if (message_mod.numberOf(text)) |number| {
                const i = for (self.owed.items, 0..) |owed, i| {
                    if (owed.number == number) break i;
                } else {
                    gpa.free(text);
                    continue;
                };
                const owed = self.owed.orderedRemove(i);
                defer owed.done();
                owed.route.relay(text);
                continue;
            }
            defer gpa.free(text);
            if (std.mem.startsWith(u8, text, "{\"method\":\"Network.responseReceived\"") and self.isHeard("log"))
                try self.logResponse(text);
            const console = if (std.mem.startsWith(u8, text, "{\"method\":\"Runtime.consoleAPICalled\""))
                try self.withSource(text)
            else
                null;
            defer if (console) |event| gpa.free(event);
            for (self.attached.items) |*attached| {
                if (if (next.client) |number| number != attached.number else only != null and only != attached) continue;
                if (attached.hears.event(text)) attached.client.sendMade(message_mod.relayEvent(gpa, attached.name(), console orelse text));
            }
        }
    }

    /// The engine gives the context but no stack. Use its document as the
    /// source when no more specific location is known.
    fn withSource(self: *ServedPage, text: []const u8) !?[]u8 {
        const gpa = self.worker.gpa;
        const Params = struct { executionContextId: u64, stackTrace: ?std.json.Value = null };
        const parsed = std.json.parseFromSlice(struct { params: Params }, gpa, text, .{ .ignore_unknown_fields = true }) catch |err|
            return if (err == error.OutOfMemory) err else null;
        defer parsed.deinit();
        if (parsed.value.params.stackTrace != null) return null;
        var worlds = self.page.engine.state.bridge.shared.everyWorld();
        while (worlds.next()) |bridge| {
            if (bridge.context.number != parsed.value.params.executionContextId) continue;
            const frame = .{ .functionName = "", .scriptId = "0", .url = bridge.current_url.*, .lineNumber = 0, .columnNumber = 0 };
            const stack = .{ .callFrames = &.{frame} };
            const body = std.mem.cutSuffix(u8, text, "}}") orelse return null;
            return try std.fmt.allocPrint(gpa, "{s},\"stackTrace\":{f}}}}}", .{ body, std.json.fmt(stack, .{}) });
        }
        return null;
    }

    fn logResponse(self: *ServedPage, text: []const u8) !void {
        const gpa = self.worker.gpa;
        const Response = struct { url: []const u8, status: u16 };
        const Event = struct { params: struct { response: Response } };
        const parsed = std.json.parseFromSlice(Event, gpa, text, .{ .ignore_unknown_fields = true }) catch |err|
            return if (err == error.OutOfMemory) err else {};
        defer parsed.deinit();
        const response = parsed.value.params.response;
        if (response.status < 400) return;
        var buf: [96]u8 = undefined;
        const why = std.fmt.bufPrint(&buf, "Failed to load resource: HTTP {d}", .{response.status}) catch unreachable;
        const entry = .{ .source = "network", .level = "error", .text = why, .url = response.url, .timestamp = self.page.engine.epochMs() };
        for (self.attached.items) |*attached| {
            if (attached.hears.log) attached.client.sendMade(message_mod.event(gpa, attached.name(), "Log.entryAdded", .{ .entry = entry }));
        }
    }

    // Time.

    /// Does what is due. After how many milliseconds there is more, or null when the worker is woken for it.
    pub fn step(self: *ServedPage) !?u64 {
        if (self.start != null and !self.is_held) try popups.begin(self);
        const due = try self.page.step();
        try self.flush(null);
        try self.noteMove();
        const reached = &self.page.engine.state.devtools.lifecycle.reached;
        const is_waiting = self.isHeard("lifecycle") and reached.get(.load) != null and reached.get(.networkIdle) == null;
        return if (is_waiting) @min(due orelse idle_check_ms, idle_check_ms) else due;
    }

    /// Tells the browser when the page has another address or title.
    fn noteMove(self: *ServedPage) !void {
        const gpa = self.worker.gpa;
        const engine = &self.page.engine;
        const title = try engine.titleAlloc(gpa);
        if (std.mem.eql(u8, self.title, title) and std.mem.eql(u8, self.url, engine.currentUrl())) return gpa.free(title);
        gpa.free(self.title);
        self.title = title;
        const url = try gpa.dupe(u8, engine.currentUrl());
        gpa.free(self.url);
        self.url = url;
        const told_url = try message_mod.printable(gpa, url);
        errdefer gpa.free(told_url);
        const told_title = try message_mod.printable(gpa, title);
        errdefer gpa.free(told_title);
        self.worker.browser.inbox.put(gpa, self.worker.io, .{ .moved = .{ .page = self.name, .url = told_url, .title = told_title } }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // The browser is about to go.
            error.Closed => return error.Canceled,
        };
    }
};

fn reload(self: *ServedPage, passed: *const Passed) anyerror!void {
    try self.page.startReload();
    self.answer(passed, struct {}{});
}

fn stopLoading(self: *ServedPage, passed: *const Passed) anyerror!void {
    self.page.stop();
    try self.page.engine.failNavigation("net::ERR_ABORTED");
    self.answer(passed, struct {}{});
}

test Hears {
    const hears: Hears = .{ .page = true };
    try std.testing.expect(hears.event("{\"method\":\"Page.loadEventFired\",\"params\":{}}"));
    try std.testing.expect(!hears.event("{\"method\":\"Page.lifecycleEvent\",\"params\":{}}"));
    try std.testing.expect(!hears.event("{\"method\":\"Runtime.consoleAPICalled\",\"params\":{}}"));
    try std.testing.expect(hears.event("{\"method\":\"Tracing.tracingComplete\",\"params\":{}}"));
}
