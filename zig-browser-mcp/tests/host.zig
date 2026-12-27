//! Stands in for `zig-browser-host` until that package is there: the same names, but a page loads
//! nothing except its document, over HTTP and without cookies.

const std = @import("std");
const engine_mod = @import("engine");
const fetch = @import("fetch");
const storage = @import("storage");

const max_followed = 20;
const step_ms = 5;

pub const Options = struct {
    private_addresses: enum { by_page, always, never } = .by_page,
    files: enum { own_directory, any, none } = .own_directory,
};

pub const Host = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    options: Options,

    pub fn init(gpa: std.mem.Allocator, io: std.Io, options: Options) !Host {
        return .{ .gpa = gpa, .io = io, .options = options };
    }

    pub fn deinit(self: *Host) void {
        self.* = undefined;
    }
};

pub const Context = struct {
    cookies: storage.CookieJar,

    pub fn init(gpa: std.mem.Allocator) Context {
        return .{ .cookies = .init(gpa, .{}) };
    }

    pub fn deinit(self: *Context) void {
        self.cookies.deinit();
        self.* = undefined;
    }
};

pub const PageOptions = struct {
    width: u32 = 1280,
    height: u32 = 720,
    fonts: ?*engine_mod.FontLibrary = null,
};

pub const SettleOptions = struct { timeout_ms: u64 = 30_000, quiet_ms: u64 = 500 };
pub const GotoOptions = SettleOptions;
pub const Settled = enum { settled, timeout };
pub const Visit = struct { status: u16, end: Settled };

pub const Page = struct {
    host: *Host,
    context: *Context,
    engine: engine_mod.BrowserEngine,
    status: u16 = 200,
    navigation_error: ?anyerror = null,

    pub fn create(host: *Host, context: *Context, options: PageOptions) !*Page {
        const self = try host.gpa.create(Page);
        errdefer host.gpa.destroy(self);
        self.* = .{ .host = host, .context = context, .engine = try .init(host.gpa, .{
            .viewport_width = options.width,
            .viewport_height = options.height,
            .fonts = options.fonts,
            .clock = engine_mod.realClock(&host.io),
        }) };
        return self;
    }

    pub fn destroy(self: *Page) void {
        const gpa = self.host.gpa;
        self.engine.deinit();
        gpa.destroy(self);
    }

    pub fn goto(self: *Page, url: []const u8, options: GotoOptions) !Visit {
        const end = self.nowMs() +| options.timeout_ms;
        self.engine.dropUnloadedNavigation();
        try self.open(url, .GET, "", null, end);
        return .{ .end = try self.run(end, options.quiet_ms), .status = self.status };
    }

    pub fn reload(self: *Page, options: GotoOptions) !Visit {
        const end = self.nowMs() +| options.timeout_ms;
        const url = try self.host.gpa.dupe(u8, self.engine.currentUrl());
        defer self.host.gpa.free(url);
        self.engine.dropUnloadedNavigation();
        try self.open(url, .GET, "", null, end);
        try self.engine.dropPreviousHistoryEntry();
        return .{ .end = try self.run(end, options.quiet_ms), .status = self.status };
    }

    pub fn settle(self: *Page, options: SettleOptions) !Settled {
        return self.run(self.nowMs() +| options.timeout_ms, options.quiet_ms);
    }

    fn open(self: *Page, url: []const u8, method: fetch.Method, body: []const u8, content_type: ?[]const u8, end: u64) !void {
        if (std.ascii.startsWithIgnoreCase(url, "file:")) return error.AccessDenied;
        var response = try fetch.fetch(self.host.gpa, self.host.io, url, .{
            .policy = if (self.host.options.private_addresses == .never) .public_web else .loopback_only,
            .method = method,
            .body = body,
            .content_type = content_type,
            .timeout_ms = std.math.lossyCast(u32, end -| self.nowMs()),
        });
        defer response.deinit();
        try self.engine.navigateHtmlWithHeaders(url, response.body, .{ .content_security_policy = response.content_security_policy });
        self.status = response.status;
    }

    fn run(self: *Page, end: u64, quiet_ms: u64) !Settled {
        self.navigation_error = null;
        var quiet_from = self.nowMs();
        var followed: usize = 0;
        while (true) {
            _ = try self.engine.tickTimers(0);
            if (self.engine.takeUnloadedNavigation()) |taken| {
                var next = taken;
                defer next.deinit(self.host.gpa);
                followed += 1;
                if (followed > max_followed) return error.TooManyRedirects;
                self.open(next.url, if (next.method == .POST) .POST else .GET, next.body, next.content_type, end) catch |err| {
                    if (err == error.OutOfMemory) return err;
                    self.navigation_error = err;
                };
                quiet_from = self.nowMs();
                continue;
            }
            const now = self.nowMs();
            if (now >= end) return .timeout;
            if (self.engine.domSummary().active_timers == 0 or now -| quiet_from >= quiet_ms) return .settled;
            try std.Io.sleep(self.host.io, .fromMilliseconds(step_ms), .awake);
        }
    }

    fn nowMs(self: *const Page) u64 {
        return std.math.lossyCast(u64, std.Io.Clock.awake.now(self.host.io).toMilliseconds());
    }
};
