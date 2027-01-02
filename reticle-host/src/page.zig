//! One page: an engine, what it loads, and its time.

const std = @import("std");
const fetch = @import("fetch");
const engine_mod = @import("engine");
const net = @import("net");
const storage = @import("storage");
const documents = @import("documents.zig");
const downloads_mod = @import("downloads.zig");
const fetches = @import("fetches.zig");
const headers_mod = @import("headers.zig");
const intercept = @import("intercept.zig");
const host_mod = @import("host.zig");
const local_files = @import("local_files.zig");
const net_errors = @import("net_errors.zig");
const page_files = @import("page_files.zig");
const traffic_mod = @import("traffic.zig");
const Origins = @import("origins.zig").Origins;

const AddressSpace = net.policy.AddressSpace;
const Context = host_mod.Context;
const Host = host_mod.Host;
const Io = std.Io;

/// Documents that pages send the user on to, one after the other.
const max_followed = 20;
/// How much of what is due runs before the deadline is looked at.
const max_fires_per_tick = 16;

pub const PageOptions = struct {
    width: u32 = 1280,
    height: u32 = 720,
    /// It must outlive the page.
    fonts: ?*engine_mod.FontLibrary = null,
    time_zone: engine_mod.engine.TimeZone = .{},
    limits: engine_mod.EngineLimits = .{ .max_timer_fires_per_tick = max_fires_per_tick },
    time: union(enum) {
        /// The time of the computer.
        real,
        /// Time that only passes while no request is open, and then as fast as the page allows. It starts
        /// at so many milliseconds since 1970.
        virtual: i64,
    } = .real,
    /// Whether scripts get random numbers of the computer. Without them `crypto` has none, and
    /// `Math.random` gives the same ones in every run.
    is_random: bool = true,
    /// For a thread that has more to do than this page and calls `step`.
    wake: ?traffic_mod.Wake = null,
    /// Whether a script of the page has to end now. Asked again and again while one runs.
    stop: ?engine_mod.Stop = null,
    /// Where links with `download` and answers that are no documents go. It must outlive the page.
    downloads: ?*downloads_mod.Downloads = null,
    /// How the page gets the word of a client of DevTools while a script waits for a file that the
    /// client holds. Without it such a file fails.
    client: ?ClientWait = null,
    /// Without it dialogs are dismissed at once, and nothing keeps the user from leaving a page.
    dialogs: ?engine_mod.dialogs.Asker = null,
    /// Without it a page opens no windows.
    popups: ?engine_mod.popups.Popups = null,
    /// `EngineOptions.opener` and `EngineOptions.sandbox`
    opener: ?u64 = null,
    sandbox: @FieldType(engine_mod.popups.Opening, "sandbox") = .{},
};

pub const ClientWait = struct {
    ctx: *anyopaque,
    /// Passes on what the page has for its clients, and waits until one of them has said something
    /// about its requests with `Fetch`. It may do nothing else with the page. False when no word is to
    /// be waited for any more.
    call: *const fn (ctx: *anyopaque) anyerror!bool,
};

const look_ms = 50;
/// Files whose requests may be without an answer. More wait in the engine, which has its own limit.
const max_saving = 16;

pub const SettleOptions = struct {
    /// Real time. It ends a script that runs, as `limits` do; the page and its other scripts stay.
    timeout_ms: u64 = 30_000,
    /// A page that still has timers is settled after so long without a request, or before that when none
    /// of them is due by then.
    quiet_ms: u64 = 500,
};

pub const GotoOptions = SettleOptions;

pub const Settled = enum {
    /// Nothing is left to do.
    settled,
    /// The page was still loading or busy when the time was over.
    timeout,
};

pub const Visit = struct {
    /// Of the document that is there now.
    status: u16,
    end: Settled,
};

pub const Page = struct {
    host: *Host,
    context: *Context,
    engine: engine_mod.BrowserEngine,
    traffic: traffic_mod.Traffic,
    origins: Origins = .{},
    steps: fetches.Steps = .{},
    /// The directory of the file that was named, for the pages of files that came from there.
    files_root: ?[]u8 = null,
    /// 200 for a document that no server sent.
    status: u16 = 200,
    /// Why the last navigation that the page asked for itself did not happen, since `goto` or `settle`.
    navigation_error: ?anyerror = null,
    deadline: Io.Timeout = .none,
    /// Whether a `goto`, `reload` or `settle` waits for the page.
    is_awaited: bool = false,
    /// `PageOptions.stop`
    asked_stop: ?engine_mod.Stop,
    /// When a script of the caller has to end.
    script_end: Io.Timeout = .none,
    client: ?ClientWait,
    /// The document that `step` waits for.
    loading: ?documents.Loading = null,
    /// Whether that one takes the place of the present one in the history.
    is_replacing: bool = false,
    /// Where what is no document goes; `PageOptions.downloads`.
    downloads: ?*downloads_mod.Downloads,
    /// The files whose requests have no answer yet.
    saving: std.ArrayList(documents.Loading) = .empty,
    /// Whether the present document came over `step` and is not loaded yet, or asked for the next one
    /// before it was.
    is_passing: bool = false,
    /// How many documents in a row passed on the user, for `step`.
    followed: usize = 0,
    /// The last document that `seeDocument` saw.
    seen_document: u64 = 0,
    /// What virtual time has passed.
    virtual_ms: ?u64,
    /// What the last answer of `page_files.load` points to.
    reply: union(enum) {
        none,
        job: *traffic_mod.Job,
        file: struct { body: []u8, header: engine_mod.FetchHeader },
    } = .none,

    /// An empty page. It stays where it is, because the engine knows its address.
    pub fn create(host: *Host, context: *Context, options: PageOptions) !*Page {
        const self = try host.gpa.create(Page);
        errdefer host.gpa.destroy(self);
        self.* = .{
            .host = host,
            .context = context,
            .engine = undefined,
            .traffic = .{ .host = host, .page = self, .wake = options.wake },
            .client = options.client,
            .virtual_ms = if (options.time == .virtual) 0 else null,
            .asked_stop = options.stop,
            .downloads = options.downloads,
        };
        const is_private = host.options.profile == .privacy;
        context.cookies.blocks_third_parties = is_private;
        const id = context.next_page;
        context.next_page += 1;
        self.engine = try .init(host.gpa, .{
            .viewport_width = options.width,
            .viewport_height = options.height,
            .fonts = options.fonts,
            .time_zone = options.time_zone,
            .limits = options.limits,
            .user_agent = host.options.user_agent,
            .accept_language = host.options.accept_language,
            .user_agents = if (host.options.agents) |agents| .{ .ctx = agents.ctx, .of = agents.of } else null,
            .is_automated = host.options.is_automated,
            .stop = .{ .ctx = self, .is_due = mustStop },
            .clock = if (options.time == .real) engine_mod.realClock(&host.io) else null,
            .initial_epoch_ms = if (options.time == .virtual) options.time.virtual else 0,
            .entropy = if (options.is_random) engine_mod.realEntropy(&host.io) else null,
            .loader = .{ .ctx = self, .load = page_files.load },
            .fetcher = .{ .ctx = self, .start = fetches.start, .cancel = fetches.cancel },
            .interceptor = .{ .ctx = self, .decide = intercept.decide, .release = intercept.release, .body = intercept.body },
            .dialogs = options.dialogs,
            .popups = options.popups,
            .opener = options.opener,
            .sandbox = options.sandbox,
            .saves_downloads = options.downloads != null,
            .shared_storage = &context.storage,
            .shared_cookies = &context.cookies,
            .is_private = is_private,
            .allow_jit = Host.jitAllowed(host.options),
            .context_id = id,
        });
        return self;
    }

    pub fn destroy(self: *Page) void {
        const gpa = self.host.gpa;
        self.stop();
        for (self.saving.items) |*loading| loading.deinit();
        self.saving.deinit(gpa);
        self.traffic.deinit();
        self.dropReply();
        self.engine.deinit();
        self.origins.deinit(gpa);
        self.steps.deinit(gpa);
        if (self.files_root) |root| gpa.free(root);
        gpa.destroy(self);
    }

    /// Goes to an address that a person or a program names, and lets the page load until it is settled.
    /// When this fails for another reason than memory, the page before it is still there.
    pub fn goto(self: *Page, url: []const u8, options: GotoOptions) !Visit {
        return self.gotoWithin(null, url, options);
    }

    /// The same for an address that a program found in what a server in `space` said: no server that has a
    /// part in it may be nearer. `spaceOf` tells the space of a page.
    pub fn gotoWithin(self: *Page, space: ?AddressSpace, url: []const u8, options: GotoOptions) !Visit {
        self.begin(options.timeout_ms);
        defer self.is_awaited = false;
        const before = self.engine.documentId();
        self.stop();
        try self.open(.{ .url = url, .space = space });
        return .{ .end = try self.run(before, options.quiet_ms), .status = self.status };
    }

    /// How near the servers are that the present document came from.
    pub fn spaceOf(self: *const Page) AddressSpace {
        return self.origins.spaceOf(self.engine.currentUrl());
    }

    /// Gets the document again, in place of the one that is there.
    pub fn reload(self: *Page, options: GotoOptions) !Visit {
        self.begin(options.timeout_ms);
        defer self.is_awaited = false;
        const url = try self.host.gpa.dupe(u8, self.engine.currentUrl());
        defer self.host.gpa.free(url);
        const before = self.engine.documentId();
        self.stop();
        try self.open(.{ .url = url });
        try self.engine.dropPreviousHistoryEntry();
        return .{ .end = try self.run(before, options.quiet_ms), .status = self.status };
    }

    /// Lets the page do what it has to do, for example after a click: answers, timers, navigations.
    pub fn settle(self: *Page, options: SettleOptions) !Settled {
        self.begin(options.timeout_ms);
        defer self.is_awaited = false;
        return self.run(self.engine.documentId(), options.quiet_ms);
    }

    fn begin(self: *Page, timeout_ms: u64) void {
        self.navigation_error = null;
        self.is_awaited = true;
        self.deadline = self.after(timeout_ms);
    }

    fn after(self: *const Page, ms: u64) Io.Timeout {
        const timeout: Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(std.math.cast(i64, ms) orelse std.math.maxInt(i32)), .clock = .awake } };
        return timeout.toDeadline(self.host.io);
    }

    /// Lets scripts end after so long, until `script_end` is changed again.
    pub fn limitScripts(self: *Page, ms: u64) void {
        self.script_end = self.after(ms);
    }

    /// Whether another page has changed what is stored since the last `step`.
    pub fn hasStorageEvents(self: *const Page) bool {
        return self.context.storage.pendingEventsForContext(self.engine.state.context_id) > 0;
    }

    /// Whether the time of the last `goto` or `settle` is over.
    pub fn isLate(self: *const Page) bool {
        return self.leftMs(self.deadline) == 0;
    }

    fn mustStop(ctx: *anyopaque) bool {
        const self: *const Page = @ptrCast(@alignCast(ctx));
        if (self.is_awaited and self.isLate() or self.leftMs(self.script_end) == 0) return true;
        return self.isAskedToStop();
    }

    pub fn isAskedToStop(self: *const Page) bool {
        return if (self.asked_stop) |asked| asked.is_due(asked.ctx) else false;
    }

    /// When a wait for a file is to ask `isAskedToStop` again.
    pub fn nextLook(self: *const Page) Io.Timeout {
        return if (self.asked_stop == null) self.deadline else self.after(@min(look_ms, self.leftMs(self.deadline)));
    }

    fn leftMs(self: *const Page, deadline: Io.Timeout) u64 {
        const left = deadline.toDurationFromNow(self.host.io) orelse return std.math.maxInt(u64);
        return std.math.lossyCast(u64, left.raw.toMilliseconds());
    }

    fn open(self: *Page, wanted: documents.Wanted) !void {
        var loading: documents.Loading = try .init(self, wanted);
        defer loading.deinit();
        const document = try loading.begin() orelse while (true) {
            const job = try self.traffic.next(loading.job, self.deadline) orelse return error.Timeout;
            if (try loading.take(job)) |document| break document;
        };
        try self.arrive(&document);
    }

    fn arrive(self: *Page, document: *const documents.Document) !void {
        try self.origins.note(self.host.gpa, document.url, document.space, document.referrer);
        const root = if (document.files_root) |path| try self.host.gpa.dupe(u8, path) else null;
        const old_root = self.files_root;
        // Scripts of the new document read files while the engine takes it.
        self.files_root = root;
        const before = self.engine.documentId();
        errdefer if (self.engine.documentId() == before) {
            if (root) |path| self.host.gpa.free(path);
            self.files_root = old_root;
        } else if (old_root) |path| self.host.gpa.free(path);
        try self.engine.navigateHtmlWithHeaders(document.url, document.html, .{
            .content_security_policy = document.security_policy,
            .encoding = document.encoding,
            .status = document.status,
            .status_text = document.status_text,
            .all = document.headers,
            .body = document.body,
        });
        if (old_root) |path| self.host.gpa.free(path);
        self.traffic.cancel(NotFor{ .document = self.engine.documentId() });
        self.status = document.status;
        self.seen_document = self.engine.documentId();
    }

    /// One that comes out of the history can send the user on as well.
    fn seeDocument(self: *Page) void {
        const id = self.engine.documentId();
        if (id == self.seen_document) return;
        self.seen_document = id;
        self.is_passing = true;
    }

    /// What was there before an input.
    pub const Before = struct { document: u64, wanted: ?[*]const u8 };

    /// For a thread that uses `step`, before each input of a user. Give the answer to `afterInput`.
    pub fn beforeInput(self: *const Page) Before {
        return .{ .document = self.engine.documentId(), .wanted = if (self.engine.state.unloaded) |*next| next.url.ptr else null };
    }

    /// A document that the user leaves stays in the history, even when it was not loaded yet.
    pub fn afterInput(self: *Page, before: Before) void {
        self.seeDocument();
        const now = self.beforeInput();
        if (now.document == before.document and now.wanted != null and now.wanted != before.wanted) self.is_passing = false;
    }

    /// `before` is the document that the person saw when this began. Pages in between leave no history.
    fn run(self: *Page, before: u64, quiet_ms: u64) !Settled {
        var followed: usize = 0;
        var busy_at = self.nowMs();
        var step_ms: u64 = 0;
        while (true) {
            const fired = try self.engine.tickTimers(step_ms) + try self.engine.deliverStorageEvents();
            step_ms = 0;
            if (self.engine.takeUnloadedNavigation()) |taken| {
                var next = taken;
                defer next.deinit(self.host.gpa);
                followed += 1;
                self.follow(&next, before, followed) catch |err| {
                    if (err == error.OutOfMemory or err == error.Canceled) return err;
                    self.navigation_error = err;
                };
                busy_at = self.nowMs();
                continue;
            }
            self.traffic.cancel(NotFor{ .document = self.engine.documentId() });
            try self.saveWanted();
            if (self.isLate()) return .timeout;

            const due_ms = self.engine.nextDueMs();
            if (!self.traffic.isIdle()) {
                busy_at = self.nowMs();
                // Virtual time stands still while the page waits for an answer.
                const pause = if (self.virtual_ms != null) self.deadline else self.atMost(if (fired > 0) 0 else due_ms);
                if (try self.traffic.next(null, pause)) |job| switch (job.request.purpose) {
                    .file => try page_files.deliver(self, job),
                    .script => try fetches.deliver(self, job),
                    .download => try self.goOnSaving(job),
                    .document => unreachable,
                };
                continue;
            }
            const quiet_left = quiet_ms -| (self.nowMs() -| busy_at);
            if (quiet_left == 0) return .settled;
            if (fired > 0 and self.virtual_ms == null) continue;
            // An answer that the last tick had no time for.
            if (fired == 0 or due_ms != null) {
                const wait_ms = due_ms orelse return .settled;
                if (wait_ms > quiet_left) return .settled;
                if (self.virtual_ms) |*passed| {
                    // At least something, as a page can always have a timer that is due at once.
                    step_ms = @max(wait_ms, 1);
                    passed.* += step_ms;
                } else self.atMost(wait_ms).sleep(self.host.io) catch |err| return err;
            }
        }
    }

    /// Begins to go to an address that a person or a program names. `step` does the rest, and the present
    /// document goes on until then. Another navigation that was under way ends.
    pub fn start(self: *Page, url: []const u8) !void {
        return self.startFor(&.{ .method = .GET, .url = @constCast(url), .body = &.{} });
    }

    /// As `start`, for what a client has asked the engine for.
    pub fn startFor(self: *Page, next: *const engine_mod.SubmissionRecord) !void {
        self.stop();
        self.followed = 0;
        if (!try self.mayDepart()) return;
        return self.depart(.{
            .url = next.url,
            .referrer = if (next.referrer) |from| .{ .url = from.url, .policy = .parse(from.policy) } else null,
        });
    }

    /// As `start`, for what a page asks for, which `wanted.from` names.
    pub fn startFrom(self: *Page, wanted: documents.Wanted) !void {
        std.debug.assert(wanted.from != null);
        self.stop();
        self.followed = 0;
        if (!try self.mayDepart()) return;
        return self.depart(wanted);
    }

    /// As `start`, for the document that is there.
    pub fn startReload(self: *Page) !void {
        self.stop();
        self.followed = 0;
        if (!try self.mayDepart()) return;
        self.is_replacing = true;
        return self.depart(.{ .url = self.engine.currentUrl() });
    }

    /// Goes so many entries back or forward in the history, and ends a navigation that is under way.
    /// False when there is no such entry; then nothing happens.
    pub fn go(self: *Page, delta: i32) !bool {
        const state = self.engine.state;
        const wanted = @as(i64, @intCast(state.history_index orelse return false)) + delta;
        if (delta == 0 or wanted < 0 or wanted >= state.history.items.len) return false;
        self.stop();
        self.followed = 0;
        const is_there = try self.engine.go(delta);
        self.seeDocument();
        return is_there;
    }

    /// Gives up a navigation that is under way.
    pub fn stop(self: *Page) void {
        self.engine.dropUnloadedNavigation();
        if (self.loading) |*loading| loading.deinit();
        self.loading = null;
        self.is_replacing = false;
    }

    /// One round of what there is to do, without waiting: timers, answers, navigations. For how many
    /// milliseconds there is no more of it, or null when only an answer can bring more; `PageOptions.wake`
    /// tells of those. Not for a page with virtual time.
    pub fn step(self: *Page) !?u64 {
        std.debug.assert(self.virtual_ms == null);
        self.deadline = .none;
        const fired = try self.engine.tickTimers(0) + try self.engine.deliverStorageEvents();
        self.seeDocument();
        if (self.engine.takeUnloadedNavigation()) |taken| {
            var next = taken;
            defer next.deinit(self.host.gpa);
            if (self.loading != null) {
                self.stop();
                try self.engine.failNavigation("net::ERR_ABORTED");
            }
            const may_depart = try self.mayDepart();
            self.is_replacing = self.is_passing;
            self.followed = if (self.is_passing) self.followed + 1 else 0;
            if (!may_depart) self.stop() else if (self.followed > max_followed) try self.giveUp(error.TooManyRedirects) else try self.depart(wantedOf(&next, self.engine.currentUrl()));
        }
        self.traffic.cancel(NotFor{ .document = self.engine.documentId() });
        try self.saveWanted();
        var delivered: usize = 0;
        while (delivered < max_fires_per_tick) : (delivered += 1) {
            const job = try self.traffic.next(null, .{ .duration = .{ .raw = .zero, .clock = .awake } }) orelse break;
            switch (job.request.purpose) {
                .file => try page_files.deliver(self, job),
                .script => try fetches.deliver(self, job),
                .download => try self.goOnSaving(job),
                .document => try self.advance(self.loading.?.take(job)),
            }
        }
        const state = self.engine.state;
        if (!state.loads.is_window_waiting and state.unloaded == null) self.is_passing = false;
        return if (fired > 0 or delivered > 0) 0 else self.engine.nextDueMs();
    }

    /// Asks the page, and the user if it wants to stay. When it stays, whoever wanted to leave hears of it.
    fn mayDepart(self: *Page) !bool {
        if (try self.engine.mayLeave()) return true;
        try self.engine.failNavigation("net::ERR_ABORTED");
        return false;
    }

    fn depart(self: *Page, wanted: documents.Wanted) !void {
        self.navigation_error = null;
        self.loading = documents.Loading.init(self, wanted) catch |err| return self.giveUp(err);
        try self.advance(self.loading.?.begin());
    }

    /// Asks for the files that the page wants on the disk.
    fn saveWanted(self: *Page) !void {
        while (self.saving.items.len < max_saving) {
            const taken = self.engine.takeDownload() orelse return;
            var wanted = taken;
            defer wanted.deinit(self.host.gpa);
            try self.saving.ensureUnusedCapacity(self.host.gpa, 1);
            self.saving.appendAssumeCapacity(try .init(self, .{
                .url = wanted.url,
                .from = wanted.from,
                .download = .{ .name = wanted.name, .frame = wanted.frame },
            }));
            const i = self.saving.items.len - 1;
            try self.endSaving(i, self.saving.items[i].begin());
        }
    }

    fn goOnSaving(self: *Page, job: *traffic_mod.Job) !void {
        const i = for (self.saving.items, 0..) |*loading, i| {
            if (loading.job == job) break i;
        } else unreachable;
        try self.endSaving(i, self.saving.items[i].take(job));
    }

    /// Unless another answer has to come.
    fn endSaving(self: *Page, i: usize, made: anyerror!?documents.Document) !void {
        const document = made catch |err| {
            var loading = self.saving.swapRemove(i);
            defer loading.deinit();
            if (err == error.OutOfMemory or err == error.Canceled) return err;
            if (err != error.IsDownload) loading.refuseDownload(err) catch |refused| if (refused == error.OutOfMemory) return refused;
            return;
        };
        std.debug.assert(document == null);
    }

    /// Goes on with `loading` when it has made a step.
    fn advance(self: *Page, made: anyerror!?documents.Document) !void {
        const document = (made catch |err| return self.giveUp(err)) orelse return;
        const is_replacing = self.is_replacing;
        var loading = self.loading.?;
        self.loading = null;
        self.is_replacing = false;
        defer loading.deinit();
        const before = self.engine.documentId();
        self.arrive(&document) catch |err| return if (self.engine.documentId() == before) self.giveUp(err) else err;
        self.is_passing = true;
        if (is_replacing) try self.engine.dropPreviousHistoryEntry();
    }

    /// The document that is there stays, and whoever asked for the other one hears why.
    fn giveUp(self: *Page, err: anyerror) !void {
        if (err == error.OutOfMemory or err == error.Canceled) return err;
        self.navigation_error = err;
        try self.engine.failNavigation(net_errors.nameOf(err));
        self.stop();
    }

    fn follow(self: *Page, next: *const engine_mod.SubmissionRecord, before: u64, count: usize) !void {
        if (count > max_followed) return error.TooManyRedirects;
        const from = try self.host.gpa.dupe(u8, self.engine.currentUrl());
        defer self.host.gpa.free(from);
        const is_passing = self.engine.documentId() != before;
        try self.open(wantedOf(next, from));
        if (is_passing) try self.engine.dropPreviousHistoryEntry();
    }

    /// The end of a wait of `ms`, or of everything if that comes first.
    fn atMost(self: *const Page, ms: ?u64) Io.Timeout {
        const wanted = ms orelse return self.deadline;
        const short = @min(wanted, self.leftMs(self.deadline));
        const timeout: Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(std.math.cast(i64, short) orelse return self.deadline), .clock = .awake } };
        return timeout.toDeadline(self.host.io);
    }

    pub fn waitForClient(self: *Page) !bool {
        const client = self.client orelse return false;
        return client.call(client.ctx);
    }

    fn nowMs(self: *const Page) u64 {
        return self.virtual_ms orelse std.math.lossyCast(u64, Io.Clock.awake.now(self.host.io).toMilliseconds());
    }

    pub fn dropReply(self: *Page) void {
        switch (self.reply) {
            .none => {},
            .job => |job| self.traffic.release(job),
            .file => |file| self.host.gpa.free(file.body),
        }
        self.reply = .none;
    }

    /// The `Referer` of a request that the document at `from` makes, or null. It points into `buf`.
    pub fn refererOf(self: *const Page, arena: std.mem.Allocator, from: []const u8, to: []const u8, buf: *[net.url.max_referer_bytes]u8) !?[]const u8 {
        if (self.host.options.profile == .privacy and !try headers_mod.isSameSite(arena, from, to)) return null;
        return self.origins.referrerOf(from).referer(from, to, buf);
    }

    pub fn cookiesFor(self: *Page, arena: std.mem.Allocator, url: []const u8, context: storage.cookie.CookieAccessContext) ![]u8 {
        return self.context.cookies.cookieHeaderAlloc(arena, url, self.engine.state.epoch_s, context);
    }

    pub fn keepCookies(self: *Page, url: []const u8, headers: *const fetch.HeaderBlock, is_same_site: bool) !void {
        for (headers.items) |h| if (std.ascii.eqlIgnoreCase(h.name, "set-cookie")) {
            _ = try self.context.cookies.setCookieFrom(url, h.value, self.engine.state.epoch_s, .{ .is_http_api = true, .is_same_site = is_same_site });
        };
    }

    /// A file for a page made of files. The caller frees it with the allocator of the host.
    pub fn readFile(self: *Page, path: []const u8, root: []const u8) ![]u8 {
        const options = &self.host.options;
        if (options.files == .none) return error.AccessDenied;
        return local_files.read(self.host.gpa, self.host.io, path, if (options.files == .any) null else root, options.max_response_bytes);
    }
};

/// What the page at `from` asked for itself.
fn wantedOf(next: *const engine_mod.SubmissionRecord, from: []const u8) documents.Wanted {
    return .{
        .url = next.url,
        .from = if (next.initiator) |source| source.url else from,
        .is_opaque = if (next.initiator) |source| source.is_opaque else false,
        .is_cross_site = if (next.initiator) |source| source.is_cross_site else false,
        .method = if (next.method == .POST) .POST else .GET,
        .body = next.body,
        .content_type = next.content_type,
    };
}

/// Requests of documents that have gone.
const NotFor = struct {
    document: u64,

    pub fn picks(self: NotFor, job: *const traffic_mod.Job) bool {
        return job.request.purpose != .document and job.request.purpose != .download and job.request.document != self.document;
    }
};
