//! The browser: tabs around sessions, with what a person needs to use them. Everything but `Tab.stir`
//! happens on one thread. Host-neutral; `Desk` is what it wants from the window.
const std = @import("std");
const engine_mod = @import("engine");
const dom_runtime = @import("dom_runtime");
const host = @import("host");
const layout = @import("layout");
const session_mod = @import("session.zig");
const bar_mod = @import("bar.zig");
const compat_mod = @import("compat.zig");
const find = @import("find.zig");
const gate = @import("gate.zig");
const keys = @import("keys.zig");
const omnibox = @import("omnibox.zig");
const pages = @import("pages.zig");
const popups = @import("popups.zig");
const profile = @import("profile.zig");
const shortcuts = @import("shortcuts.zig");
const tabs_mod = @import("tabs.zig");
const view = @import("view.zig");

const NodeId = dom_runtime.NodeId;
const Session = session_mod.Session;
const Target = bar_mod.Target;

/// What a window without a title bar of its own needs from the system.
pub const Control = enum { move, minimize, maximize };
pub const Cursor = enum { arrow, hand, text };

pub const Desk = struct {
    ctx: *anyopaque,
    /// Has `pump` called soon. From any thread.
    stir: *const fn (ctx: *anyopaque) void,
    setTitle: *const fn (ctx: *anyopaque, title: []const u8) void,
    setCursor: *const fn (ctx: *anyopaque, cursor: Cursor) void,
    control: *const fn (ctx: *anyopaque, control: Control) void,
    /// Whether scripts have to end now.
    isStopped: *const fn (ctx: *anyopaque) bool,
};

pub const Options = struct {
    desk: Desk,
    clipboard: ?session_mod.Clipboard = null,
    fonts: ?*engine_mod.FontLibrary = null,
    time_zone: session_mod.TimeZone = .{},
    is_mac: bool = false,
    /// The one of the network. Without it all sites get the same name of the browser.
    compat: ?*compat_mod.Compat = null,
    /// Where files for the disk go. Without it none is saved.
    downloads: ?[]const u8 = null,
    /// Whether the window has no title bar.
    needs_controls: bool = false,
    size: view.Size = .{ .width = 1280, .height = 860 },
    scale: f32 = 1,
};

/// How long the page on display goes on before the window is looked after again.
const shown_budget_ms = 8;
const hidden_budget_ms = 3;
/// Pages that nobody sees do what is due this often.
const hidden_pause_ms = 100;
const phase_ms = 120;
/// How fast what is left of the way of a wheel gets less.
const glide_ms = 45;
const line_px = 40;
const notice_ms = 5000;

pub const Closed = struct {
    url: []u8,
    title: []u8,
    zoom: f32,

    pub fn deinit(self: *Closed, gpa: std.mem.Allocator) void {
        gpa.free(self.url);
        gpa.free(self.title);
        self.* = undefined;
    }
};

pub const Tab = struct {
    shell: *Shell,
    /// For windows that know each other.
    number: u64,
    /// Null for one of the last time that nobody has looked at yet.
    session: ?Session = null,
    /// The address and title that are kept.
    url: []u8,
    title: []u8,
    zoom: f32 = 1,
    /// Null unless a page opened it.
    origin: ?popups.Origin = null,
    /// It goes as soon as no script runs.
    is_closing: bool = false,
    /// What a person asked for, until it is there or fails.
    pending: ?[]u8 = null,
    /// Which address the next failure is about.
    wanted: ?[]u8 = null,
    /// The page that stands at `about:blank` for one that could not be shown, and the address of that one.
    stand_in: ?struct { page: u64, url: []u8 } = null,
    /// What `title` was read from.
    learned: ?struct { document: u64, generation: u64 } = null,
    is_stirred: std.atomic.Value(bool) = .init(true),
    due_ms: ?i64 = null,
    looked_ms: i64 = 0,
    glide: ?Glide = null,
    /// Parts of a pixel that fingers have moved the page.
    rest: [2]f32 = .{ 0, 0 },

    /// Called from the threads of requests.
    fn stir(ctx: *anyopaque) void {
        const self: *Tab = @ptrCast(@alignCast(ctx));
        self.is_stirred.store(true, .release);
        self.shell.options.desk.stir(self.shell.options.desk.ctx);
    }

    fn mustStop(ctx: *anyopaque) bool {
        const self: *Tab = @ptrCast(@alignCast(ctx));
        return self.shell.options.desk.isStopped(self.shell.options.desk.ctx);
    }

    /// Whether something has come for the page. Nobody calls `stir` when another tab changes what is stored.
    fn isStirred(self: *const Tab) bool {
        const session = &(self.session orelse return false);
        return self.is_stirred.load(.acquire) or session.page.hasStorageEvents();
    }

    pub fn isLoading(self: *const Tab) bool {
        const session = &(self.session orelse return false);
        return session.isLeaving() or session.engine.state.loads.is_window_waiting;
    }

    /// What the bar says. A page cannot choose it: what a page goes to is shown once it is there.
    pub fn address(self: *const Tab) []const u8 {
        return self.pending orelse self.url;
    }

    fn keep(self: *Tab, field: *[]u8, text: []const u8) !void {
        if (std.mem.eql(u8, field.*, text)) return;
        const own = try self.shell.gpa.dupe(u8, text);
        self.shell.gpa.free(field.*);
        field.* = own;
        self.shell.has_news = true;
    }

    fn note(self: *Tab, field: *?[]u8, text: ?[]const u8) !void {
        const own = if (text) |new| try self.shell.gpa.dupe(u8, new) else null;
        if (field.*) |old| self.shell.gpa.free(old);
        field.* = own;
    }

    /// `html` is shown at `about:blank` in place of `url`.
    fn standIn(self: *Tab, html: []const u8, url: []const u8) !void {
        const own = try self.shell.gpa.dupe(u8, url);
        if (self.stand_in) |old| self.shell.gpa.free(old.url);
        self.stand_in = .{ .page = std.hash.Wyhash.hash(0, html), .url = own };
    }

    /// The address that the page on display stands for, or null when it is the page of its own address.
    fn stoodFor(self: *const Tab) ?[]const u8 {
        const known = self.stand_in orelse return null;
        const state = (self.session orelse return null).engine.state;
        const entry = &state.history.items[state.history_index orelse return null];
        if (!std.mem.eql(u8, entry.url, "about:blank") or std.hash.Wyhash.hash(0, entry.html) != known.page) return null;
        return known.url;
    }

    fn destroy(self: *Tab) void {
        const gpa = self.shell.gpa;
        if (self.session) |*session| session.deinit();
        gpa.free(self.url);
        gpa.free(self.title);
        if (self.pending) |text| gpa.free(text);
        if (self.wanted) |text| gpa.free(text);
        if (self.stand_in) |known| gpa.free(known.url);
        gpa.destroy(self);
    }
};

/// The rest of the way that something scrolls.
const Glide = struct {
    /// Null for the document.
    node: ?NodeId,
    document: u64,
    left: [2]f32,
    last_ms: i64,
};

const Finder = struct {
    wanted: []u8,
    found: find.Found = .{},
    at: usize = 0,
    /// Which search `found` is of, counted from the start of the browser.
    round: u64 = 0,
    /// The page that `found` is of.
    seen: ?struct { tab: u64, stamp: gate.Stamp } = null,
};

/// Which marks are on the page.
const FindKey = struct { round: u64, at: usize };

const Captor = enum { page, bar, finder, thumb };

pub const Shell = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    options: Options,
    network: *session_mod.Network,
    bar: bar_mod.Bar,
    view: view.View,
    tabs: tabs_mod.Tabs(Tab, Closed),
    /// Taken out of `tabs`, but a script may still run in one.
    leaving: std.ArrayList(*Tab) = .empty,
    next_number: u64 = 1,
    focus: enum { page, address, find } = .page,
    finder: ?Finder = null,
    rounds: u64 = 0,
    hover: Target = .none,
    pressed: Target = .none,
    cursor: Cursor = .arrow,
    /// Who gets the pointer until all buttons are up.
    captor: ?Captor = null,
    buttons: std.EnumSet(keys.Button) = .empty,
    /// Where the thumb was taken, and how far the page was scrolled then.
    grip: struct { y: i32 = 0, from: f32 = 0 } = .{},
    /// A link that the pressed button opens in a new tab.
    link: ?struct { button: keys.Button, url: []u8, is_shown: bool } = null,
    /// Keys whose press the browser took, so that no page hears of their release.
    swallowed: [256]bool = @splat(false),
    swallows_text: bool = false,
    /// Tabs or addresses are others than those that were kept.
    has_news: bool = false,
    is_quitting: bool = false,
    title: []u8 = &.{},
    notice: ?struct { text: []u8, until_ms: i64 } = null,
    downloads: host.Downloads,
    /// What became of files, from the threads that save them.
    news: struct { lock: std.Io.Mutex = .init, text: ?[]u8 = null } = .{},
    picture: []gate.Pixel = &.{},
    /// The one before, to see whether anything is different.
    last_picture: []gate.Pixel = &.{},
    is_picture_old: bool = true,
    page_pixels: []gate.Pixel = &.{},
    painted: ?struct { tab: u64, stamp: gate.Stamp, size: view.Size, factor: f32, find: ?FindKey } = null,

    /// `network` is the caller's and has to outlive this. It stays where it is, because its tabs know it.
    pub fn create(gpa: std.mem.Allocator, io: std.Io, network: *session_mod.Network, options: Options) !*Shell {
        const self = try gpa.create(Shell);
        errdefer gpa.destroy(self);
        self.* = .{
            .gpa = gpa,
            .io = io,
            .options = options,
            .network = network,
            .bar = try .init(gpa, .{ .fonts = options.fonts, .clipboard = options.clipboard }),
            .view = .{ .size = options.size, .scale = options.scale, .max = session_mod.max_viewport },
            .tabs = .init(gpa),
            .downloads = .{ .gpa = gpa, .io = io, .listener = .{ .ctx = self, .call = hearOfFile } },
        };
        errdefer self.bar.deinit();
        try self.bar.showControls(options.needs_controls);
        try self.fitBar();
        if (options.downloads) |folder| try self.downloads.set(.allow, folder);
        return self;
    }

    pub fn destroy(self: *Shell) void {
        for (self.tabs.items.items) |tab| tab.destroy();
        for (self.leaving.items) |tab| tab.destroy();
        self.leaving.deinit(self.gpa);
        self.tabs.deinit();
        self.downloads.deinit();
        if (self.news.text) |text| self.gpa.free(text);
        if (self.notice) |notice| self.gpa.free(notice.text);
        self.closeFinder();
        self.dropLink();
        self.bar.deinit();
        self.gpa.free(self.title);
        self.gpa.free(self.picture);
        self.gpa.free(self.last_picture);
        self.gpa.free(self.page_pixels);
        self.gpa.destroy(self);
    }

    fn nowMs(self: *const Shell) i64 {
        return std.Io.Timestamp.now(self.io, .awake).toMilliseconds();
    }

    pub fn current(self: *const Shell) ?*Tab {
        return self.tabs.current();
    }

    // Tabs

    /// Null for one that is gone.
    fn indexOf(self: *const Shell, number: u64) ?usize {
        return for (self.tabs.items.items, 0..) |tab, i| {
            if (tab.number == number) break i;
        } else null;
    }

    /// The tabs of the last time. Only the one on display loads.
    pub fn restore(self: *Shell, last: profile.Saved) !void {
        for (last.tabs) |one| {
            const tab = try self.add(self.tabs.items.items.len, false, one.url, one.title);
            tab.zoom = std.math.clamp(if (std.math.isFinite(one.zoom)) one.zoom else 1, view.min_zoom, view.max_zoom);
        }
        if (last.tabs.len == 0) return;
        _ = self.tabs.show(@min(last.active, last.tabs.len - 1));
        try self.shown();
        self.has_news = false;
    }

    /// The tabs for the next time, in `arena`.
    pub fn saved(self: *const Shell, arena: std.mem.Allocator) !profile.Saved {
        const list = try arena.alloc(profile.SavedTab, self.tabs.items.items.len);
        for (list, self.tabs.items.items) |*to, tab| to.* = .{ .url = tab.url, .title = tab.title, .zoom = tab.zoom };
        return .{ .active = self.tabs.shown, .tabs = list };
    }

    pub fn add(self: *Shell, index: usize, is_shown: bool, url: []const u8, title: []const u8) !*Tab {
        const tab = try self.gpa.create(Tab);
        errdefer self.gpa.destroy(tab);
        const own_url = try self.gpa.dupe(u8, url);
        errdefer self.gpa.free(own_url);
        const own_title = try self.gpa.dupe(u8, title);
        errdefer self.gpa.free(own_title);
        tab.* = .{ .shell = self, .number = self.next_number, .url = own_url, .title = own_title };
        try self.tabs.insert(index, tab, is_shown);
        self.next_number += 1;
        self.has_news = true;
        return tab;
    }

    /// Next to the tab on display if `is_next`, or else at the end.
    pub fn open(self: *Shell, url: []const u8, is_shown: bool, is_next: bool) !*Tab {
        const count = self.tabs.items.items.len;
        const tab = try self.add(if (is_next and count > 0) self.tabs.shown + 1 else count, is_shown, url, "");
        try self.begin(tab);
        try self.go(tab, url);
        if (is_shown) try self.shown();
        return tab;
    }

    /// Gives a tab its page, which is still empty.
    pub fn begin(self: *Shell, tab: *Tab) !void {
        const size = self.view.layoutSize(self.view.page(), tab.zoom);
        tab.session = try .open(self.network, .{
            .width = size.width,
            .height = size.height,
            .fonts = self.options.fonts,
            .time_zone = self.options.time_zone,
            .wake = .{ .ctx = tab, .call = Tab.stir },
            .stop = .{ .ctx = tab, .is_due = Tab.mustStop },
            .popups = popups.hostFor(tab),
            .downloads = &self.downloads,
            .opener = if (tab.origin) |origin| (if (origin.has_opener) origin.by else null) else null,
            .sandbox = if (tab.origin) |origin| origin.sandbox else .{},
        });
        tab.session.?.engine.state.options.clipboard = self.options.clipboard;
    }

    /// Another tab is on display.
    pub fn shown(self: *Shell) !void {
        self.leaveAddress();
        self.captor = null;
        self.dropLink();
        self.has_news = true;
        const tab = self.current() orelse return;
        if (tab.session == null) {
            try self.begin(tab);
            const url = try self.gpa.dupe(u8, tab.url);
            defer self.gpa.free(url);
            try self.go(tab, url);
        }
        try self.fit(tab);
        tab.is_stirred.store(true, .release);
    }

    fn fit(self: *Shell, tab: *Tab) !void {
        const size = self.view.layoutSize(self.view.page(), tab.zoom);
        if (tab.session) |*session| session.resize(size.width, size.height) catch |err| try self.crashed(tab, err);
    }

    fn fitBar(self: *Shell) !void {
        const top = self.view.layoutSize(self.view.bar(), 1);
        try self.bar.top.engine.setViewport(top.width, top.height);
        const finder = self.view.layoutSize(self.view.finder(), 1);
        try self.bar.finder.engine.setViewport(finder.width, finder.height);
        self.is_picture_old = true;
    }

    pub fn resize(self: *Shell, size: view.Size, scale: f32) !void {
        if (size.width == 0 or size.height == 0 or (std.meta.eql(size, self.view.size) and scale == self.view.scale)) return;
        self.view.size = size;
        self.view.scale = scale;
        try self.fitBar();
        if (self.current()) |tab| try self.fit(tab);
    }

    /// The system has told whether the window has a title bar.
    pub fn setControls(self: *Shell, needs_controls: bool) !void {
        if (self.options.needs_controls == needs_controls) return;
        self.options.needs_controls = needs_controls;
        try self.bar.showControls(needs_controls);
    }

    /// Goes to an address that a person named.
    pub fn go(self: *Shell, tab: *Tab, url: []const u8) !void {
        const session = &tab.session.?;
        tab.glide = null;
        try tab.note(&tab.wanted, url);
        if (std.ascii.eqlIgnoreCase(url, omnibox.start_page)) {
            session.page.stop();
            return self.showStart(tab);
        }
        try tab.note(&tab.pending, url);
        session.page.start(url) catch |err| try self.crashed(tab, err);
        try self.settle(tab);
        Tab.stir(tab);
    }

    fn showStart(self: *Shell, tab: *Tab) !void {
        const html = try pages.start(self.gpa, self.options.is_mac);
        defer self.gpa.free(html);
        try tab.note(&tab.pending, null);
        tab.session.?.engine.navigateHtmlWithHeaders(omnibox.start_page, html, .{}) catch |err| return self.crashed(tab, err);
        try self.learn(tab);
    }

    /// Looks what became of a navigation.
    fn settle(self: *Shell, tab: *Tab) !void {
        const session = &tab.session.?;
        if (session.page.navigation_error) |err| {
            session.page.navigation_error = null;
            try self.failed(tab, err);
        }
        if (!session.isLeaving()) try tab.note(&tab.pending, null);
        try self.learn(tab);
    }

    fn failed(self: *Shell, tab: *Tab, err: anyerror) !void {
        try tab.note(&tab.pending, null);
        switch (err) {
            // The page that is there stays.
            error.NoContent, error.RequestAborted, error.Canceled => return,
            error.IsDownload => {
                if (tab.session.?.engine.state.history_index != null) return;
                // A tab that was opened for the file has nothing to show.
                if (tab.origin == null) return self.showStart(tab);
                tab.is_closing = true;
                return;
            },
            else => {},
        }
        const url = try self.gpa.dupe(u8, tab.wanted orelse return);
        defer self.gpa.free(url);
        // The way back to it goes through the host, which does not know it.
        if (std.ascii.eqlIgnoreCase(url, omnibox.start_page)) return self.showStart(tab);
        const html = try pages.failure(self.gpa, url, err);
        defer self.gpa.free(html);
        const engine = tab.session.?.engine;
        const is_again = engine.state.history_index != null and std.mem.eql(u8, engine.currentUrl(), url);
        engine.navigateHtmlWithHeaders(url, html, .{}) catch |other| {
            if (other == error.OutOfMemory) return other;
            engine.navigateHtmlWithHeaders("about:blank", html, .{}) catch |last| return self.crashed(tab, last);
            try tab.standIn(html, url);
        };
        if (is_again) try engine.dropPreviousHistoryEntry();
        try tab.keep(&tab.url, url);
    }

    /// Called from any thread.
    fn hearOfFile(ctx: *anyopaque, event: host.DownloadEvent) void {
        const self: *Shell = @ptrCast(@alignCast(ctx));
        self.tell(switch (event) {
            .begun => |file| std.fmt.allocPrint(self.gpa, "Saving {s}", .{file.name}),
            .progress => |file| switch (file.state) {
                .in_progress => return,
                .completed => std.fmt.allocPrint(self.gpa, "Saved {s}", .{std.fs.path.basename(file.path orelse "the file")}),
                .canceled => self.gpa.dupe(u8, "A file was not saved"),
            },
        });
    }

    /// Shows a text of `gpa` before the address for a while. From any thread.
    pub fn tell(self: *Shell, made: error{OutOfMemory}![]u8) void {
        const text = made catch return;
        self.news.lock.lockUncancelable(self.io);
        if (self.news.text) |old| self.gpa.free(old);
        self.news.text = text;
        self.news.lock.unlock(self.io);
        self.options.desk.stir(self.options.desk.ctx);
    }

    fn takeNews(self: *Shell) ?[]u8 {
        self.news.lock.lockUncancelable(self.io);
        defer self.news.lock.unlock(self.io);
        defer self.news.text = null;
        return self.news.text;
    }

    /// The page cannot go on. What its engine still knows cannot be trusted, so it gets a new one.
    pub fn crashed(self: *Shell, tab: *Tab, err: anyerror) error{ OutOfMemory, Canceled, PageLost }!void {
        if (err == error.Canceled) return error.Canceled;
        const html = try pages.failure(self.gpa, tab.url, err);
        defer self.gpa.free(html);
        if (tab.session) |*session| session.deinit();
        tab.session = null;
        tab.glide = null;
        tab.learned = null;
        self.begin(tab) catch return error.PageLost;
        try tab.standIn(html, tab.url);
        tab.session.?.engine.navigateHtmlWithHeaders("about:blank", html, .{}) catch return error.PageLost;
    }

    /// Takes the address and title from the document.
    fn learn(self: *Shell, tab: *Tab) !void {
        const engine = tab.session.?.engine;
        if (engine.state.history_index == null) return;
        try tab.keep(&tab.url, tab.stoodFor() orelse engine.currentUrl());
        const now: @typeInfo(@TypeOf(tab.learned)).optional.child = .{ .document = engine.documentId(), .generation = engine.state.dom.generation };
        if (std.meta.eql(tab.learned, @as(@TypeOf(tab.learned), now))) return;
        const raw = try engine.titleAlloc(self.gpa);
        defer self.gpa.free(raw);
        const title = try session_mod.validUtf8(self.gpa, std.mem.trim(u8, raw, " \t\r\n"));
        defer self.gpa.free(title);
        try tab.keep(&tab.title, title);
        tab.learned = now;
    }

    /// What a tab is called.
    fn nameOf(tab: *const Tab) []const u8 {
        if (tab.title.len > 0) return tab.title;
        const parts = omnibox.partsOf(tab.address());
        if (parts.server.len > 0) return parts.server;
        return if (parts.rest.len > 0) parts.rest else "New tab";
    }

    pub fn closeTab(self: *Shell, index: usize) !void {
        const tab = self.tabs.items.items[index];
        const was_shown = index == self.tabs.shown;
        try self.leaving.ensureUnusedCapacity(self.gpa, 1);
        const url = try self.gpa.dupe(u8, tab.url);
        errdefer self.gpa.free(url);
        const title = try self.gpa.dupe(u8, tab.title);
        const is_worth_it = !std.mem.eql(u8, url, omnibox.start_page) and url.len > 0;
        var closed: Closed = .{ .url = url, .title = title, .zoom = tab.zoom };
        _ = self.tabs.remove(index, if (is_worth_it) closed else null);
        if (!is_worth_it) closed.deinit(self.gpa);
        tab.is_closing = true;
        self.leaving.appendAssumeCapacity(tab);
        self.has_news = true;
        if (self.tabs.items.items.len == 0) self.is_quitting = true else if (was_shown) try self.shown();
    }

    fn reopen(self: *Shell) !void {
        var closed = self.tabs.takeClosed() orelse return;
        defer closed.saved.deinit(self.gpa);
        const tab = try self.add(closed.index, true, closed.saved.url, closed.saved.title);
        tab.zoom = closed.saved.zoom;
        try self.shown();
    }

    // Time

    /// Lets the pages do what is due. In how many milliseconds something is due again, or null when only
    /// `Desk.stir` can tell.
    pub fn pump(self: *Shell) !?u64 {
        self.reap();
        // A page can open and close others while this goes on.
        var i: usize = 0;
        while (i < self.tabs.items.items.len) {
            const tab = self.tabs.items.items[i];
            if (tab.is_closing) {
                try self.closeTab(i);
                continue;
            }
            const is_shown = i == self.tabs.shown;
            i += 1;
            if (tab.session == null) continue;
            const now = self.nowMs();
            const may_ms = if (is_shown) now else tab.looked_ms + hidden_pause_ms;
            const is_due = tab.isStirred() or (tab.due_ms != null and tab.due_ms.? <= now);
            if (is_due and may_ms <= now) try self.advance(tab, if (is_shown) shown_budget_ms else hidden_budget_ms);
        }
        // Only now, as each of them can have stirred those before it.
        var next: ?i64 = null;
        for (self.tabs.items.items, 0..) |tab, index| {
            const wants = if (tab.isStirred()) self.nowMs() else tab.due_ms orelse continue;
            next = sooner(next, if (index == self.tabs.shown) wants else @max(wants, tab.looked_ms + hidden_pause_ms));
        }
        self.reap();
        const now = self.nowMs();
        if (self.current()) |tab| if (tab.glide != null) {
            self.glideOn(tab, now) catch |err| try self.crashed(tab, err);
            if (tab.glide != null) next = sooner(next, now + 16);
        };
        if (self.takeNews()) |text| {
            if (self.notice) |old| self.gpa.free(old.text);
            self.notice = .{ .text = text, .until_ms = now + notice_ms };
        }
        if (self.notice) |notice| if (notice.until_ms <= now) {
            self.gpa.free(notice.text);
            self.notice = null;
        } else {
            next = sooner(next, notice.until_ms);
        };
        for (self.tabs.items.items) |tab| if (tab.isLoading()) {
            next = sooner(next, now + phase_ms);
            break;
        };
        return if (next) |ms| @intCast(@max(0, ms - self.nowMs())) else null;
    }

    fn sooner(a: ?i64, b: i64) i64 {
        return @min(a orelse b, b);
    }

    fn reap(self: *Shell) void {
        for (self.leaving.items) |tab| tab.destroy();
        self.leaving.clearRetainingCapacity();
    }

    fn advance(self: *Shell, tab: *Tab, budget_ms: i64) !void {
        const began = self.nowMs();
        tab.is_stirred.store(false, .release);
        while (true) {
            const session = &tab.session.?;
            if (session.engine.state.unloaded) |*next| try tab.note(&tab.wanted, next.url) else if (session.page.loading) |*loading| try tab.note(&tab.wanted, loading.wanted.url);
            const due = session.advance(0) catch |err| return self.crashed(tab, err);
            try self.settle(tab);
            const now = self.nowMs();
            tab.looked_ms = now;
            tab.due_ms = if (due) |ms| now + @as(i64, @intCast(@min(ms, std.math.maxInt(i32)))) else null;
            if (due == null or due.? > 0 or now - began >= budget_ms or tab.is_closing) return;
        }
    }

    // Input

    /// Applies what a person did. Nothing is refused, whatever was on the screen then.
    pub fn input(self: *Shell, event: keys.Event) !void {
        switch (event) {
            .move => |move| try self.pointer(event, move.at),
            .wheel => |turn| try self.pointer(event, turn.at),
            .pointer_down, .pointer_up => |press| try self.pointer(event, press.at),
            .key_down => |key| try self.keyDown(key, event),
            .text => if (!self.swallows_text) switch (self.focus) {
                .page => _ = try self.toPage(event),
                .address => _ = try session_mod.deliver(&self.bar.top.engine, event, false),
                .find => {
                    _ = try session_mod.deliver(&self.bar.finder.engine, event, false);
                    try self.lookForTyped();
                },
            },
            .key_up => |key| try self.keyUp(key, event),
        }
    }

    /// The window lost the keyboard, so nobody tells when keys are released.
    pub fn blur(self: *Shell) void {
        self.swallowed = @splat(false);
        self.swallows_text = false;
        for (self.tabs.items.items) |tab| if (tab.session) |*session| session.forgetKeys();
    }

    fn keyDown(self: *Shell, key: keys.Key, event: keys.Event) !void {
        self.swallows_text = false;
        if (shortcuts.of(key, self.options.is_mac)) |action| {
            const is_repeat = self.swallowed[key.vk];
            self.swallowed[key.vk] = true;
            self.swallows_text = true;
            switch (action) {
                .next_tab, .previous_tab, .zoom_in, .zoom_out, .find_next, .find_previous => {},
                else => if (is_repeat) return,
            }
            return self.act(action);
        }
        switch (self.focus) {
            .page => {
                if (key.vk == keys.vk.escape) if (self.current()) |tab| if (tab.isLoading()) {
                    self.swallowed[key.vk] = true;
                    return self.stopLoading(tab);
                };
                const outcome = try self.toPage(event) orelse return;
                if (!outcome.default_prevented and !outcome.navigated) try self.scrollByKey(key);
            },
            .address => switch (key.vk) {
                keys.vk.enter => {
                    self.swallowed[key.vk] = true;
                    try self.goToTyped(key.modifiers.alt);
                },
                keys.vk.escape, keys.vk.tab => {
                    self.swallowed[key.vk] = true;
                    self.leaveAddress();
                },
                else => _ = try session_mod.deliver(&self.bar.top.engine, event, false),
            },
            .find => switch (key.vk) {
                keys.vk.enter => {
                    self.swallowed[key.vk] = true;
                    try self.findOn(!key.modifiers.shift);
                },
                keys.vk.escape => {
                    self.swallowed[key.vk] = true;
                    self.closeFinder();
                },
                keys.vk.tab => {
                    self.swallowed[key.vk] = true;
                    self.focus = .page;
                },
                else => {
                    _ = try session_mod.deliver(&self.bar.finder.engine, event, false);
                    try self.lookForTyped();
                },
            },
        }
    }

    fn keyUp(self: *Shell, key: keys.Key, event: keys.Event) !void {
        if (self.swallowed[key.vk]) {
            self.swallowed[key.vk] = false;
            self.swallows_text = false;
            return;
        }
        const tab = self.current() orelse return;
        const session = &(tab.session orelse return);
        // Whoever has the keyboard now, the page that saw a key go down also sees it come up.
        if (session.held_keys[key.vk] != .up) _ = try self.toPage(event);
    }

    fn toPage(self: *Shell, event: keys.Event) !?session_mod.Outcome {
        const tab = self.current() orelse return null;
        const session = &(tab.session orelse return null);
        const outcome = session.human(event) catch |err| {
            try self.crashed(tab, err);
            return null;
        };
        Tab.stir(tab);
        return outcome;
    }

    pub fn act(self: *Shell, action: shortcuts.Action) !void {
        if (action == .new_tab) {
            _ = try self.open(omnibox.start_page, true, false);
            return self.editAddress();
        }
        const tab = self.current() orelse return;
        switch (action) {
            .new_tab => unreachable,
            .close_tab => try self.closeTab(self.tabs.shown),
            .reopen_tab => try self.reopen(),
            .next_tab => if (self.tabs.step(true)) try self.shown(),
            .previous_tab => if (self.tabs.step(false)) try self.shown(),
            .tab => |index| if (self.tabs.show(index)) try self.shown(),
            .last_tab => if (self.tabs.show(self.tabs.items.items.len - 1)) try self.shown(),
            .address => try self.editAddress(),
            .back => try self.travel(tab, -1),
            .forward => try self.travel(tab, 1),
            .reload => {
                const session = &tab.session.?;
                if (std.mem.eql(u8, session.engine.currentUrl(), omnibox.start_page)) return;
                if (tab.stoodFor()) |lost| {
                    const url = try self.gpa.dupe(u8, lost);
                    defer self.gpa.free(url);
                    return self.go(tab, url);
                }
                try tab.note(&tab.wanted, session.engine.currentUrl());
                session.page.startReload() catch |err| return self.crashed(tab, err);
                try self.settle(tab);
                Tab.stir(tab);
            },
            .find => try self.openFinder(),
            .find_next => try self.findOn(true),
            .find_previous => try self.findOn(false),
            .zoom_in => try self.setZoom(tab, view.zoomed(tab.zoom, true)),
            .zoom_out => try self.setZoom(tab, view.zoomed(tab.zoom, false)),
            .zoom_reset => try self.setZoom(tab, 1),
            .quit => self.is_quitting = true,
        }
    }

    /// Gives the site that the bar shows the other name of the browser, and asks it again.
    fn toggleCompat(self: *Shell) !void {
        const compat = self.options.compat orelse return;
        const tab = self.current() orelse return;
        const url = try self.gpa.dupe(u8, tab.address());
        defer self.gpa.free(url);
        const is_on = switch (compat.look(url)) {
            .none => return,
            .off => true,
            .on => false,
        };
        try compat.set(url, is_on);
        if (tab.pending != null) try self.go(tab, url) else try self.act(.reload);
    }

    fn travel(self: *Shell, tab: *Tab, delta: i32) !void {
        const session = &tab.session.?;
        const state = session.engine.state;
        const index = @as(i64, @intCast(state.history_index orelse return)) + delta;
        if (index < 0 or index >= state.history.items.len) return;
        tab.glide = null;
        try tab.note(&tab.wanted, state.history.items[@intCast(index)].url);
        _ = session.page.go(delta) catch |err| return self.crashed(tab, err);
        try self.settle(tab);
        Tab.stir(tab);
    }

    fn stopLoading(self: *Shell, tab: *Tab) !void {
        const session = &tab.session.?;
        session.page.stop();
        try tab.note(&tab.pending, null);
        // A page that never came leaves an empty tab.
        if (session.engine.state.history_index == null) try self.showStart(tab);
    }

    fn setZoom(self: *Shell, tab: *Tab, zoom: f32) !void {
        if (tab.zoom == zoom) return;
        tab.zoom = zoom;
        self.has_news = true;
        try self.fit(tab);
    }

    // The address

    fn editAddress(self: *Shell) !void {
        const tab = self.current() orelse return;
        const url = tab.address();
        self.focus = .address;
        // Shown first, because what is hidden cannot be edited.
        try self.showBar();
        try self.bar.top.edit("typed", if (std.mem.eql(u8, url, omnibox.start_page)) "" else url);
    }

    fn leaveAddress(self: *Shell) void {
        if (self.focus == .address) self.focus = .page;
    }

    fn goToTyped(self: *Shell, in_new_tab: bool) !void {
        const typed = try self.bar.top.value("typed");
        defer self.gpa.free(typed);
        self.leaveAddress();
        const url = omnibox.destination(self.gpa, self.io, typed) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory;
        defer self.gpa.free(url);
        if (in_new_tab) _ = try self.open(url, true, true) else try self.go(self.current() orelse return, url);
    }

    // Find

    fn openFinder(self: *Shell) !void {
        self.leaveAddress();
        if (self.finder == null) {
            self.finder = .{ .wanted = try self.gpa.dupe(u8, "") };
            self.is_picture_old = true;
        }
        self.focus = .find;
        // The words of the last time stay, ready to be typed over.
        try self.bar.finder.edit("wanted", null);
        try self.lookForTyped();
    }

    fn closeFinder(self: *Shell) void {
        const finder = &(self.finder orelse return);
        self.gpa.free(finder.wanted);
        finder.found.deinit(self.gpa);
        self.finder = null;
        self.is_picture_old = true;
        if (self.focus == .find) self.focus = .page;
    }

    fn lookForTyped(self: *Shell) !void {
        const finder = &(self.finder orelse return);
        const typed = try self.bar.finder.value("wanted");
        if (std.mem.eql(u8, typed, finder.wanted)) return self.gpa.free(typed);
        self.gpa.free(finder.wanted);
        finder.wanted = typed;
        finder.seen = null;
        finder.at = 0;
        try self.search();
        // The first one that is not above what is to be seen.
        for (0..finder.found.places.items.len) |i| if (finder.found.marksOf(i)[0].rect.y >= 0) {
            finder.at = i;
            break;
        };
        try self.showFound();
    }

    fn findOn(self: *Shell, is_forward: bool) !void {
        if (self.finder == null) return self.openFinder();
        const finder = &self.finder.?;
        try self.search();
        const count = finder.found.places.items.len;
        if (count == 0) return;
        finder.at = (finder.at + if (is_forward) 1 else count - 1) % count;
        try self.showFound();
    }

    /// Looks again when the page is another one or has changed.
    fn search(self: *Shell) !void {
        const finder = &(self.finder orelse return);
        const tab = self.current() orelse return;
        const session = &(tab.session orelse return);
        const stamp = try session.stamp();
        if (finder.seen) |seen| if (seen.tab == tab.number and seen.stamp.eql(stamp)) return;
        const found: find.Found = if (try session.check(stamp) != null) .{} else find.search(self.gpa, session.engine, finder.wanted) catch |err| if (err == error.OutOfMemory) return err else .{};
        finder.found.deinit(self.gpa);
        finder.found = found;
        self.rounds += 1;
        finder.round = self.rounds;
        finder.seen = .{ .tab = tab.number, .stamp = stamp };
        finder.at = @min(finder.at, found.places.items.len -| 1);
        if (found.places.items.len > 0) for (finder.found.marksOf(finder.at)) |*mark| {
            mark.is_current = true;
        };
    }

    /// Scrolls to the place that was found, unless it is to be seen.
    fn showFound(self: *Shell) !void {
        const finder = &(self.finder orelse return);
        for (finder.found.marks.items) |*mark| mark.is_current = false;
        if (finder.found.places.items.len == 0) return;
        const marks = finder.found.marksOf(finder.at);
        for (marks) |*mark| mark.is_current = true;
        const tab = self.current() orelse return;
        const engine = tab.session.?.engine;
        const rect = marks[0].rect;
        const width: f32 = @floatFromInt(engine.state.options.viewport_width);
        const height: f32 = @floatFromInt(engine.state.options.viewport_height);
        const under = @as(f32, view.finder_height) / tab.zoom;
        const dy = if (rect.y < under or rect.bottom() > height) rect.y - height / 3 else 0;
        const dx = if (rect.x < 0 or rect.right() > width) rect.x - width / 3 else 0;
        if (dx == 0 and dy == 0) return;
        tab.glide = null;
        _ = try engine.scroll(dx, dy);
        try self.search();
    }

    // The pointer

    fn at(self: *Shell, point: keys.Point) Captor {
        if (self.finder != null and self.view.finder().holds(point)) return .finder;
        if (self.view.bar().holds(point)) return .bar;
        if (self.thumb()) |box| if (box.holds(point)) return .thumb;
        return .page;
    }

    fn pointer(self: *Shell, event: keys.Event, point: keys.Point) !void {
        const place = self.captor orelse self.at(point);
        switch (event) {
            .pointer_down => |press| {
                self.buttons.insert(press.button);
                self.captor = place;
            },
            .pointer_up => |press| {
                self.buttons.remove(press.button);
                if (self.buttons.count() == 0) self.captor = null;
            },
            else => {},
        }
        if (event == .wheel and place != .page and place != .thumb) return;
        switch (place) {
            .page => {
                self.hover = .none;
                try self.pointPage(event);
            },
            .bar => try self.pointStrip(&self.bar.top, event, self.view.toBar(point)),
            .finder => {
                const box = self.view.finder();
                try self.pointStrip(&self.bar.finder, event, self.view.toBar(.{ .x = point.x - @as(i32, @intCast(box.x)), .y = point.y - @as(i32, @intCast(box.y)) }));
            },
            .thumb => if (event == .wheel) try self.pointPage(event) else try self.dragThumb(event, point),
        }
    }

    fn pointStrip(self: *Shell, strip: anytype, event: keys.Event, point: keys.Point) !void {
        const target = try strip.targetAt(point.x, point.y);
        self.hover = target;
        const is_field = target == .find_text or (target == .address and self.focus == .address);
        self.setCursor(if (is_field) .text else .arrow);
        var moved = event;
        switch (moved) {
            .move => |*move| {
                move.at = point;
                // The choice of a text goes on wherever the pointer goes.
                if (self.captor != null and (self.pressed == .address or self.pressed == .find_text)) _ = try session_mod.deliver(&strip.engine, moved, false);
            },
            .pointer_down => |*press| {
                press.at = point;
                self.pressed = target;
                try self.pressStrip(strip, target, press.*, moved);
            },
            .pointer_up => |*press| {
                press.at = point;
                const pressed = self.pressed;
                self.pressed = .none;
                if (pressed == .address or pressed == .find_text) {
                    _ = try session_mod.deliver(&strip.engine, moved, false);
                } else if (std.meta.eql(pressed, target)) try self.click(target, press.button);
            },
            else => {},
        }
    }

    fn pressStrip(self: *Shell, strip: anytype, target: Target, press: keys.Press, event: keys.Event) !void {
        if (target != .address) self.leaveAddress();
        if (press.button != .left) return;
        switch (target) {
            .tab => |number| if (self.indexOf(number)) |i| if (self.tabs.show(i)) try self.shown(),
            .address => if (self.focus == .address) {
                _ = try session_mod.deliver(&strip.engine, event, false);
            } else {
                // The first click takes the whole address, as in other browsers.
                try self.editAddress();
                self.pressed = .none;
            },
            .find_text => {
                self.focus = .find;
                _ = try session_mod.deliver(&strip.engine, event, false);
            },
            .none => if (self.options.needs_controls) {
                self.options.desk.control(self.options.desk.ctx, if (press.clicks == 2) .maximize else .move);
                // The system has the pointer from here on, and tells nobody that the button comes up.
                self.buttons = .empty;
                self.captor = null;
                self.pressed = .none;
            },
            else => {},
        }
    }

    fn click(self: *Shell, target: Target, button: keys.Button) !void {
        if (button == .middle) return switch (target) {
            .tab, .close_tab => |number| if (self.indexOf(number)) |i| self.closeTab(i),
            else => {},
        };
        if (button != .left) return;
        const desk = &self.options.desk;
        switch (target) {
            .close_tab => |number| if (self.indexOf(number)) |i| try self.closeTab(i),
            .new_tab => try self.act(.new_tab),
            .back => try self.act(.back),
            .forward => try self.act(.forward),
            .reload => if (self.current()) |tab| {
                if (tab.isLoading()) try self.stopLoading(tab) else try self.act(.reload);
            },
            .zoom => try self.act(.zoom_reset),
            .compat => try self.toggleCompat(),
            .minimize => desk.control(desk.ctx, .minimize),
            .maximize => desk.control(desk.ctx, .maximize),
            .close_window => self.is_quitting = true,
            .find_next => try self.act(.find_next),
            .find_previous => try self.act(.find_previous),
            .find_close => self.closeFinder(),
            .none, .tab, .address, .find_text => {},
        }
    }

    fn setCursor(self: *Shell, cursor: Cursor) void {
        if (self.cursor == cursor) return;
        self.cursor = cursor;
        self.options.desk.setCursor(self.options.desk.ctx, cursor);
    }

    fn pointPage(self: *Shell, event: keys.Event) !void {
        const tab = self.current() orelse return;
        const session = &(tab.session orelse return);
        const is_shown_page = try session.check(try session.stamp()) == null;
        var moved = event;
        switch (moved) {
            .move => |*move| {
                move.at = self.view.toPage(move.at, tab.zoom);
                const target = if (is_shown_page) try session.engine.hitTestDom(@floatFromInt(move.at.x), @floatFromInt(move.at.y)) else null;
                self.setCursor(cursorOver(session.engine, target));
            },
            .wheel => |*turn| {
                turn.at = self.view.toPage(turn.at, tab.zoom);
                if (is_shown_page) try self.turnWheel(tab, turn.*);
                return;
            },
            .pointer_down => |*press| {
                press.at = self.view.toPage(press.at, tab.zoom);
                self.focus = .page;
                self.dropLink();
                const primary = if (self.options.is_mac) press.modifiers.meta else press.modifiers.ctrl;
                if (is_shown_page and (press.button == .middle or (press.button == .left and primary))) if (try linkAt(session.engine, press.at)) |url| {
                    self.link = .{ .button = press.button, .url = url, .is_shown = press.modifiers.shift };
                    return;
                };
            },
            .pointer_up => |*press| {
                press.at = self.view.toPage(press.at, tab.zoom);
                if (self.link) |link| if (link.button == press.button) {
                    defer self.dropLink();
                    const url = try linkAt(session.engine, press.at) orelse return;
                    defer self.gpa.free(url);
                    if (std.mem.eql(u8, url, link.url)) try self.openLink(tab, url, link.is_shown);
                    return;
                };
            },
            else => unreachable,
        }
        _ = try self.toPage(moved);
    }

    fn dropLink(self: *Shell) void {
        if (self.link) |link| self.gpa.free(link.url);
        self.link = null;
    }

    fn openLink(self: *Shell, from: *Tab, url: []const u8, is_shown: bool) !void {
        const tab = try self.add(self.tabs.shown + 1, is_shown, url, "");
        try self.begin(tab);
        // Unlike an address that a person types, it may not lead from the internet to their own network.
        const engine = from.session.?.engine;
        popups.send(tab, from, &.{ .url = url, .from = engine.currentUrl(), .is_opaque = engine.currentOrigin().is_opaque }) catch |err| try self.crashed(tab, err);
        Tab.stir(tab);
        if (is_shown) try self.shown();
    }

    fn turnWheel(self: *Shell, tab: *Tab, turn: keys.Turn) !void {
        const primary = if (self.options.is_mac) turn.modifiers.meta else turn.modifiers.ctrl;
        const by = turn.pixels();
        if (primary) return if (by[1] != 0) self.setZoom(tab, view.zoomed(tab.zoom, by[1] < 0));
        const engine = tab.session.?.engine;
        const state = engine.state;
        const factor = if (turn.exact != null) self.view.factor(tab.zoom) else tab.zoom;
        var way: [2]f32 = .{ by[0] / factor, by[1] / factor };
        if (turn.modifiers.shift and way[0] == 0) way = .{ way[1], 0 };
        var own = turn;
        own.exact = way;
        const before: [2]f32 = .{ state.scroll_x, state.scroll_y };
        const document = engine.documentId();
        const outcome = try self.toPage(.{ .wheel = own }) orelse return;
        if (outcome.default_prevented or tab.session == null or tab.session.?.engine.documentId() != document) return;
        // The engine has scrolled the document all the way at once.
        try engine.scrollTo(before);
        const node = try scrollerAt(engine, turn.at, way);
        if (turn.exact != null) for (&way, &tab.rest) |*to, *rest| {
            rest.* += to.*;
            to.* = @trunc(rest.*);
            rest.* -= to.*;
        } else for (&way) |*to| {
            to.* = @round(to.*);
        };
        try self.scroll(tab, node, way, turn.exact == null);
    }

    fn scrollByKey(self: *Shell, key: keys.Key) !void {
        if (key.modifiers.ctrl or key.modifiers.alt or key.modifiers.meta) return;
        const tab = self.current() orelse return;
        const engine = tab.session.?.engine;
        const doc = engine.dom();
        if (doc.activeElement()) |id| if (engine_mod.input.isTextEditable(doc, id) or engine_mod.input.isFormControl(doc, id)) return;
        const height: f32 = @floatFromInt(engine.state.options.viewport_height);
        const most = @round(height * 0.875);
        const whole = 1e7;
        const way: [2]f32 = switch (key.vk) {
            keys.vk.down => .{ 0, line_px },
            keys.vk.up => .{ 0, -line_px },
            keys.vk.right => .{ line_px, 0 },
            keys.vk.left => .{ -line_px, 0 },
            keys.vk.page_down => .{ 0, most },
            keys.vk.page_up => .{ 0, -most },
            keys.vk.space => .{ 0, if (key.modifiers.shift) -most else most },
            keys.vk.home => .{ 0, -whole },
            keys.vk.end => .{ 0, whole },
            else => return,
        };
        try self.scroll(tab, null, way, @abs(way[1]) < whole);
    }

    /// Scrolls on from wherever it is on the way to.
    fn scroll(self: *Shell, tab: *Tab, node: ?NodeId, way: [2]f32, is_smooth: bool) !void {
        const document = tab.session.?.engine.documentId();
        const now = self.nowMs();
        var glide: Glide = .{ .node = node, .document = document, .left = way, .last_ms = now };
        if (tab.glide) |old| if (old.node == node and old.document == document) {
            glide.last_ms = old.last_ms;
            // Turning back means now.
            for (&glide.left, old.left) |*to, left| if (to.* * left > 0) {
                to.* += left;
            };
        };
        tab.glide = glide;
        if (!is_smooth) tab.glide.?.last_ms = now - 10_000;
        try self.glideOn(tab, now);
    }

    fn glideOn(self: *Shell, tab: *Tab, now: i64) !void {
        const glide = &tab.glide.?;
        const engine = tab.session.?.engine;
        if (engine.documentId() != glide.document) {
            tab.glide = null;
            return;
        }
        // The first step is as long as one frame.
        const passed: f32 = @floatFromInt(if (glide.last_ms == now) @as(i64, 16) else now - glide.last_ms);
        glide.last_ms = now;
        const part = 1 - @exp(-passed / glide_ms);
        var step: [2]f32 = undefined;
        for (&step, &glide.left) |*to, *left| {
            const whole = @round(left.* * part);
            to.* = if (@abs(left.*) <= 1.5) left.* else if (whole == 0) std.math.sign(left.*) else whole;
            left.* -= to.*;
        }
        const has_moved = if (glide.node) |node| blk: {
            const box = try boxOf(engine, node) orelse break :blk false;
            break :blk try engine.scrollElementTo(node, .{ box.scroll_x + step[0], box.scroll_y + step[1] });
        } else try engine.scroll(step[0], step[1]);
        // At the end of the page there is no more way, however much is left.
        if (!has_moved or (glide.left[0] == 0 and glide.left[1] == 0)) tab.glide = null;
        _ = self;
    }

    // The scroll bar

    const Extent = struct { whole: f32, shown: f32, from: f32 };

    fn extent(self: *Shell) ?Extent {
        const tab = self.current() orelse return null;
        const session = &(tab.session orelse return null);
        const page = session.engine.ensureLayout() catch return null;
        if (page.tree.nodes.items.len == 0) return null;
        const root = &page.tree.nodes.items[0];
        return .{ .whole = @round(root.geom.scroll_size.h), .shown = root.geom.padding.h, .from = root.scroll_y };
    }

    fn thumb(self: *Shell) ?view.Box {
        const e = self.extent() orelse return null;
        return self.view.thumb(e.whole, e.shown, e.from);
    }

    fn dragThumb(self: *Shell, event: keys.Event, point: keys.Point) !void {
        self.setCursor(.arrow);
        const e = self.extent() orelse return;
        const tab = self.current().?;
        switch (event) {
            .pointer_down => {
                tab.glide = null;
                self.grip = .{ .y = point.y, .from = e.from };
            },
            .move => if (self.captor == .thumb) {
                const to = self.grip.from + self.view.dragged(e.whole, e.shown, point.y - self.grip.y);
                try tab.session.?.engine.scrollTo(.{ tab.session.?.engine.state.scroll_x, @round(std.math.clamp(to, 0, e.whole - e.shown)) });
            },
            else => {},
        }
    }

    // The picture

    fn showBar(self: *Shell) !void {
        const items = self.tabs.items.items;
        const looks = try self.gpa.alloc(bar_mod.TabLook, items.len);
        defer self.gpa.free(looks);
        for (looks, items) |*look, tab| look.* = .{ .number = tab.number, .title = nameOf(tab), .is_loading = tab.isLoading() };
        const tab = self.current();
        const state = if (tab) |one| (if (one.session) |*session| session.engine.state else null) else null;
        const index = if (state) |st| st.history_index else null;
        const url = if (tab) |one| one.address() else omnibox.start_page;
        try self.bar.show(&.{
            .width = self.view.layoutSize(self.view.bar(), 1).width,
            .tabs = looks,
            .shown = self.tabs.shown,
            .url = url,
            .compat = if (self.options.compat) |compat| compat.look(url) else .none,
            .can_back = index != null and index.? > 0,
            .can_forward = index != null and index.? + 1 < state.?.history.items.len,
            .zoom = if (tab) |one| one.zoom else 1,
            .is_editing = self.focus == .address,
            .hover = self.hover,
            .phase = @intCast(@mod(@divFloor(self.nowMs(), phase_ms), bar_mod.turn)),
            .needs_controls = self.options.needs_controls,
            .notice = if (self.notice) |notice| notice.text else null,
        });
    }

    fn showTitle(self: *Shell) !void {
        const name = if (self.current()) |tab| nameOf(tab) else "New tab";
        const title = try std.fmt.allocPrint(self.gpa, "{s} — Reticle", .{name});
        if (std.mem.eql(u8, title, self.title)) return self.gpa.free(title);
        self.gpa.free(self.title);
        self.title = title;
        self.options.desk.setTitle(self.options.desk.ctx, title);
    }

    /// The inside of the window as top-down BGRA until the next call, or null when it is as it was.
    pub fn draw(self: *Shell) !?[]const gate.Pixel {
        try self.showTitle();
        try self.showBar();
        const bar_box = self.view.bar();
        var is_new = self.is_picture_old;
        if (try self.bar.top.update(.{ .width = bar_box.width, .height = bar_box.height }, self.view.scale)) is_new = true;
        if (self.finder) |*finder| {
            try self.search();
            const count = finder.found.places.items.len;
            try self.bar.showFound(finder.at, if (finder.wanted.len == 0) null else count, count == find.max_found, self.hover);
            const box = self.view.finder();
            if (try self.bar.finder.update(.{ .width = box.width, .height = box.height }, self.view.scale)) is_new = true;
        }
        if (try self.paintPage()) is_new = true;
        if (!is_new) return null;

        const size = self.view.size;
        const count = @as(usize, size.width) * size.height;
        std.mem.swap([]gate.Pixel, &self.picture, &self.last_picture);
        if (self.picture.len != count) {
            self.gpa.free(self.picture);
            self.picture = &.{};
            self.picture = try self.gpa.alloc(gate.Pixel, count);
        }
        const page_box = self.view.page();
        if (bar_box.width < size.width or page_box.y + page_box.height < size.height) @memset(self.picture, .{ 255, 255, 255, 255 });
        self.put(self.page_pixels, page_box);
        self.shade();
        self.put(self.bar.top.pixels, bar_box);
        if (self.finder != null) self.put(self.bar.finder.pixels, self.view.finder());
        // Many pages note in their elements where the pointer is, which nobody sees.
        const is_same = !self.is_picture_old and std.mem.eql(u8, std.mem.sliceAsBytes(self.picture), std.mem.sliceAsBytes(self.last_picture));
        self.is_picture_old = false;
        return if (is_same) null else self.picture;
    }

    fn paintPage(self: *Shell) !bool {
        const tab = self.current() orelse return false;
        const session = &(tab.session orelse return false);
        const box = self.view.page();
        const factor = self.view.factor(tab.zoom);
        const key: ?FindKey = if (self.finder) |*finder| (if (finder.found.places.items.len > 0) .{ .round = finder.round, .at = finder.at } else null) else null;
        const now: @typeInfo(@TypeOf(self.painted)).optional.child = .{
            .tab = tab.number,
            .stamp = try session.stamp(),
            .size = .{ .width = box.width, .height = box.height },
            .factor = factor,
            .find = key,
        };
        if (self.painted) |last| if (std.meta.eql(last, now)) return false;
        const pixels = try session.renderLarger(now.size, factor, if (self.finder) |*finder| finder.found.marks.items else &.{});
        self.gpa.free(self.page_pixels);
        self.page_pixels = pixels;
        self.painted = now;
        return true;
    }

    fn put(self: *Shell, pixels: []const gate.Pixel, box: view.Box) void {
        if (pixels.len != @as(usize, box.width) * box.height) return;
        for (0..box.height) |y| @memcpy(self.picture[(box.y + y) * self.view.size.width + box.x ..][0..box.width], pixels[y * box.width ..][0..box.width]);
    }

    /// Paints the thumb of the scroll bar over the page.
    fn shade(self: *Shell) void {
        const whole = self.thumb() orelse return;
        const margin: u32 = @intFromFloat(@round(2 * self.view.scale));
        if (whole.width <= 2 * margin or whole.height <= 2 * margin) return;
        const strength: u32 = if (self.captor == .thumb) 150 else 90;
        for (whole.y + margin..whole.y + whole.height - margin) |y| {
            const row = self.picture[y * self.view.size.width ..][whole.x + margin .. whole.x + whole.width - margin];
            for (row) |*pixel| for (pixel[0..3]) |*c| {
                c.* = @intCast((@as(u32, c.*) * (255 - strength) + 95 * strength) / 255);
            };
        }
    }
};

fn boxOf(engine: *engine_mod.BrowserEngine, node: NodeId) !?*const layout.LayoutNode {
    const page = try engine.ensureLayout();
    return &page.tree.nodes.items[page.boxes.get(node) orelse return null];
}

/// The innermost element under the pointer that can still scroll that way. Null for the document.
fn scrollerAt(engine: *engine_mod.BrowserEngine, point: keys.Point, way: [2]f32) !?NodeId {
    const doc = engine.dom();
    var next = try engine.hitTestDom(@floatFromInt(point.x), @floatFromInt(point.y));
    while (next) |id| : (next = bar_mod.parentOf(doc, id)) {
        const box = try boxOf(engine, id) orelse continue;
        const tag = (doc.get(id) orelse continue).tag;
        if (std.mem.eql(u8, tag, "html") or std.mem.eql(u8, tag, "body")) return null;
        const down = @round(box.geom.scroll_size.h - box.geom.padding.h);
        const right = @round(box.geom.scroll_size.w - box.geom.padding.w);
        if (box.style.overflow_y.scrolls() and ((way[1] > 0 and box.scroll_y < down) or (way[1] < 0 and box.scroll_y > 0))) return id;
        if (box.style.overflow_x.scrolls() and ((way[0] > 0 and box.scroll_x < right) or (way[0] < 0 and box.scroll_x > 0))) return id;
    }
    return null;
}

/// The address of the link there, if it leads to a page. The caller frees it.
fn linkAt(engine: *engine_mod.BrowserEngine, point: keys.Point) !?[]u8 {
    const gpa = engine.state.allocator;
    const doc = engine.dom();
    const link = linkOf(doc, try engine.hitTestDom(@floatFromInt(point.x), @floatFromInt(point.y))) orelse return null;
    const url = try engine.resolveUrl(doc.getAttribute(link, "href").?) orelse return null;
    for ([_][]const u8{ "http://", "https://", "file://" }) |scheme| if (std.ascii.startsWithIgnoreCase(url, scheme)) return url;
    gpa.free(url);
    return null;
}

fn linkOf(doc: *const dom_runtime.Dom, from: ?NodeId) ?NodeId {
    var next = from;
    while (next) |id| : (next = bar_mod.parentOf(doc, id)) {
        const node = doc.get(id) orelse return null;
        if (node.kind == .element and (std.mem.eql(u8, node.tag, "a") or std.mem.eql(u8, node.tag, "area")) and doc.getAttribute(id, "href") != null) return id;
    }
    return null;
}

fn cursorOver(engine: *engine_mod.BrowserEngine, target: ?NodeId) Cursor {
    const doc = engine.dom();
    if (linkOf(doc, target) != null) return .hand;
    const id = target orelse return .arrow;
    return if (engine_mod.input.isTextEditable(doc, id)) .text else .arrow;
}
