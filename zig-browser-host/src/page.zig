//! One page: an engine, what it loads, and its time.

const std = @import("std");
const fetch = @import("fetch");
const engine_mod = @import("engine");
const storage = @import("storage");
const documents = @import("documents.zig");
const fetches = @import("fetches.zig");
const host_mod = @import("host.zig");
const local_files = @import("local_files.zig");
const page_files = @import("page_files.zig");
const traffic_mod = @import("traffic.zig");
const Origins = @import("origins.zig").Origins;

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
};

pub const SettleOptions = struct {
    /// Real time. A script that runs is not stopped by it, only by `limits`.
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
            .traffic = .{ .host = host },
            .virtual_ms = if (options.time == .virtual) 0 else null,
        };
        const id = context.next_page;
        context.next_page += 1;
        self.engine = try .init(host.gpa, .{
            .viewport_width = options.width,
            .viewport_height = options.height,
            .fonts = options.fonts,
            .time_zone = options.time_zone,
            .limits = options.limits,
            .clock = if (options.time == .real) engine_mod.realClock(&host.io) else null,
            .initial_epoch_ms = if (options.time == .virtual) options.time.virtual else 0,
            .loader = .{ .ctx = self, .load = page_files.load },
            .fetcher = .{ .ctx = self, .start = fetches.start, .cancel = fetches.cancel },
            .shared_storage = &context.storage,
            .shared_cookies = &context.cookies,
            .context_id = id,
        });
        return self;
    }

    pub fn destroy(self: *Page) void {
        const gpa = self.host.gpa;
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
        self.begin(options.timeout_ms);
        const before = self.engine.documentId();
        self.engine.dropUnloadedNavigation();
        try self.open(.{ .url = url });
        return .{ .end = try self.run(before, options.quiet_ms), .status = self.status };
    }

    /// Gets the document again, in place of the one that is there.
    pub fn reload(self: *Page, options: GotoOptions) !Visit {
        self.begin(options.timeout_ms);
        const url = try self.host.gpa.dupe(u8, self.engine.currentUrl());
        defer self.host.gpa.free(url);
        const before = self.engine.documentId();
        self.engine.dropUnloadedNavigation();
        try self.open(.{ .url = url });
        try self.engine.dropPreviousHistoryEntry();
        return .{ .end = try self.run(before, options.quiet_ms), .status = self.status };
    }

    /// Lets the page do what it has to do, for example after a click: answers, timers, navigations.
    pub fn settle(self: *Page, options: SettleOptions) !Settled {
        self.begin(options.timeout_ms);
        return self.run(self.engine.documentId(), options.quiet_ms);
    }

    fn begin(self: *Page, timeout_ms: u64) void {
        self.navigation_error = null;
        const timeout: Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(std.math.cast(i64, timeout_ms) orelse std.math.maxInt(i32)), .clock = .awake } };
        self.deadline = timeout.toDeadline(self.host.io);
    }

    /// Whether the time of the last `goto` or `settle` is over.
    pub fn isLate(self: *const Page) bool {
        return self.leftMs() == 0;
    }

    fn leftMs(self: *const Page) u64 {
        const left = self.deadline.toDurationFromNow(self.host.io) orelse return std.math.maxInt(u64);
        return std.math.lossyCast(u64, left.raw.toMilliseconds());
    }

    fn open(self: *Page, wanted: documents.Wanted) !void {
        var arena_state: std.heap.ArenaAllocator = .init(self.host.gpa);
        defer arena_state.deinit();
        const document = try documents.get(self, arena_state.allocator(), wanted);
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
        try self.engine.navigateHtmlWithHeaders(document.url, document.html, .{ .content_security_policy = document.security_policy });
        if (old_root) |path| self.host.gpa.free(path);
        self.traffic.cancel(NotFor{ .document = self.engine.documentId() });
        self.status = document.status;
    }

    /// `before` is the document that the person saw when this began. Pages in between leave no history.
    fn run(self: *Page, before: u64, quiet_ms: u64) !Settled {
        var followed: usize = 0;
        var busy_at = self.nowMs();
        var step_ms: u64 = 0;
        while (true) {
            const fired = try self.engine.tickTimers(step_ms);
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
            if (self.isLate()) return .timeout;

            const due_ms = self.engine.nextDueMs();
            if (!self.traffic.isIdle()) {
                busy_at = self.nowMs();
                // Virtual time stands still while the page waits for an answer.
                const pause = if (self.virtual_ms != null) self.deadline else self.atMost(if (fired > 0) 0 else due_ms);
                if (try self.traffic.next(null, pause)) |job| switch (job.request.purpose) {
                    .file => try page_files.deliver(self, job),
                    .script => try fetches.deliver(self, job),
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

    fn follow(self: *Page, next: *const engine_mod.SubmissionRecord, before: u64, count: usize) !void {
        if (count > max_followed) return error.TooManyRedirects;
        const from = try self.host.gpa.dupe(u8, self.engine.currentUrl());
        defer self.host.gpa.free(from);
        const is_passing = self.engine.documentId() != before;
        try self.open(.{
            .url = next.url,
            .from = from,
            .method = if (next.method == .POST) .POST else .GET,
            .body = next.body,
            .content_type = next.content_type,
        });
        if (is_passing) try self.engine.dropPreviousHistoryEntry();
    }

    /// The end of a wait of `ms`, or of everything if that comes first.
    fn atMost(self: *const Page, ms: ?u64) Io.Timeout {
        const wanted = ms orelse return self.deadline;
        const short = @min(wanted, self.leftMs());
        const timeout: Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(std.math.cast(i64, short) orelse return self.deadline), .clock = .awake } };
        return timeout.toDeadline(self.host.io);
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

    pub fn cookiesFor(self: *Page, arena: std.mem.Allocator, url: []const u8, context: storage.cookie.CookieAccessContext) ![]u8 {
        return self.context.cookies.cookieHeaderAlloc(arena, url, self.engine.state.epoch_s, context);
    }

    pub fn keepCookies(self: *Page, url: []const u8, headers: *const fetch.HeaderBlock) !void {
        for (headers.items) |h| if (std.ascii.eqlIgnoreCase(h.name, "set-cookie")) {
            _ = try self.context.cookies.setCookie(url, h.value, self.engine.state.epoch_s, true);
        };
    }

    /// A file for a page made of files. The caller frees it with the allocator of the host.
    pub fn readFile(self: *Page, path: []const u8, root: []const u8) ![]u8 {
        const options = &self.host.options;
        if (options.files == .none) return error.AccessDenied;
        return local_files.read(self.host.gpa, self.host.io, path, if (options.files == .any) null else root, options.max_response_bytes);
    }
};

/// Requests of documents that have gone.
const NotFor = struct {
    document: u64,

    pub fn picks(self: NotFor, job: *const traffic_mod.Job) bool {
        return job.request.document != self.document;
    }
};
