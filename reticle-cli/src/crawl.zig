//! `reticle crawl`: many pages, and what they link to. Several threads load pages, each one at a time.
//!
//! The pages are a list. Those where the crawl starts are first, and the links of a page come in when all
//! pages before it have been reported. So the list and the report are the same for any number of threads. No
//! page is loaded that is far ahead of the report, which bounds what waits for it.

const std = @import("std");
const engine_mod = @import("engine");
const host_mod = @import("host");
const command = @import("command.zig");
const crawl_page = @import("crawl_page.zig");
const message = @import("message.zig");
const Robots = @import("crawl_robots.zig").Robots;

const Allocator = std.mem.Allocator;
const Io = std.Io;

const max_jobs = 256;

/// A page that is to be read. The texts live as long as the crawl.
pub const Entry = struct {
    url: []const u8,
    /// The number of the page where the crawl started that led here.
    start: usize,
    depth: u32 = 0,
    /// Of the page that links to it. No server may be nearer. Null for an address that a person named.
    space: ?host_mod.AddressSpace = null,
    /// Why what was given is no address of a page.
    failure: ?anyerror = null,
};

pub const Crawl = struct {
    gpa: Allocator,
    io: Io,
    options: *const command.Crawling,
    host: host_mod.Host,
    robots: Robots,
    dir: ?Io.Dir,
    out: *Io.Writer,
    is_over: std.atomic.Value(bool) = .init(false),

    lock: Io.Mutex = .init,
    change: Io.Condition = .init,
    // From here on only with the lock.
    /// For what lives as long as the crawl. Its size is bounded by the number of pages.
    arena: std.heap.ArenaAllocator,
    entries: std.ArrayList(Entry) = .empty,
    known: std.StringHashMapUnmanaged(void) = .empty,
    /// The servers where the crawl started and where that led, by the number of the page.
    sites: std.ArrayList([2][]const u8) = .empty,
    next: usize = 0,
    reported: usize = 0,
    /// Those from `reported` on, in a ring.
    results: []?crawl_page.Result,
    failure: ?anyerror = null,
    has_page: bool = false,
    is_full: bool = false,
    has_cut_links: bool = false,

    /// False when there is no place for one more.
    fn add(self: *Crawl, entry: Entry) !bool {
        if (self.known.contains(entry.url)) return true;
        if (self.entries.items.len >= self.options.@"max-pages") {
            self.is_full = true;
            return false;
        }
        const arena = self.arena.allocator();
        var own = entry;
        own.url = try arena.dupe(u8, entry.url);
        try self.known.put(self.gpa, own.url, {});
        try self.entries.append(self.gpa, own);
        return true;
    }

    /// False when there is no place for one more.
    fn begin(self: *Crawl, text: []const u8, known_failure: ?anyerror) !bool {
        const start = self.sites.items.len;
        const url: []const u8, const failure: ?anyerror = if (known_failure) |err|
            .{ try message.printable(self.gpa, text), err }
        else if (host_mod.addressOf(self.gpa, self.io, text)) |url|
            .{ url, if (crawl_page.siteOf(url) == null) error.UnsupportedScheme else null }
        else |err| if (err == error.OutOfMemory) return err else .{ try message.printable(self.gpa, text), err };
        defer self.gpa.free(url);
        const page = if (failure == null) crawl_page.withoutFragment(url) else url;
        const before = self.entries.items.len;
        const is_in = try self.add(.{ .url = page, .start = start, .failure = failure });
        if (self.entries.items.len > before) {
            const site = try self.arena.allocator().dupe(u8, crawl_page.siteOf(page) orelse "");
            try self.sites.append(self.gpa, .{ site, site });
        }
        return is_in;
    }

    fn beginAll(self: *Crawl) !void {
        for (self.options.url) |text| {
            if (!std.mem.eql(u8, text, "-")) {
                if (!try self.begin(text, null)) return;
                continue;
            }
            var buffer: [16 * 1024]u8 = undefined;
            var reader = Io.File.stdin().readerStreaming(self.io, &buffer);
            while (true) {
                const line = reader.interface.takeDelimiter('\n') catch |err| switch (err) {
                    error.StreamTooLong => {
                        const is_in = try self.begin(reader.interface.buffered()[0..200], error.InvalidUrl);
                        _ = reader.interface.discardDelimiterInclusive('\n') catch |other| if (other == error.EndOfStream) break else return other;
                        if (!is_in) return;
                        continue;
                    },
                    else => return err,
                } orelse break;
                const trimmed = std.mem.trim(u8, line, " \t\r");
                if (trimmed.len > 0 and !try self.begin(trimmed, null)) return;
            }
        }
    }

    const Turn = struct { index: usize, entry: Entry, sites: [2][]const u8 };

    /// Waits for a page to read. Null when none will come.
    fn take(self: *Crawl) !?Turn {
        try self.lock.lock(self.io);
        defer self.lock.unlock(self.io);
        while (true) {
            if (self.failure != null or self.reported == self.entries.items.len) return null;
            if (self.next < self.entries.items.len and self.next - self.reported < self.results.len) {
                const index = self.next;
                self.next += 1;
                const entry = self.entries.items[index];
                return .{ .index = index, .entry = entry, .sites = self.sites.items[entry.start] };
            }
            try self.change.wait(self.io, &self.lock);
        }
    }

    /// Takes over the result, and reports all that waited for it.
    fn hand(self: *Crawl, index: usize, given: crawl_page.Result) !void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        self.results[index % self.results.len] = given;
        if (self.failure != null) return;
        while (self.results[self.reported % self.results.len]) |*result| {
            const entry = self.entries.items[self.reported];
            if (entry.depth == 0) if (result.site) |site| {
                self.sites.items[entry.start][1] = try self.arena.allocator().dupe(u8, site);
            };
            for (result.links.items) |url| {
                if (!try self.add(.{ .url = url, .start = entry.start, .depth = entry.depth + 1, .space = result.space })) break;
            }
            self.has_page = self.has_page or result.is_page;
            self.has_cut_links = self.has_cut_links or result.has_cut_links;
            try self.out.writeAll(result.line);
            try self.out.flush();
            result.deinit();
            self.results[self.reported % self.results.len] = null;
            self.reported += 1;
        }
        self.change.broadcast(self.io);
    }

    fn work(self: *Crawl) void {
        self.workOn() catch |err| {
            self.lock.lockUncancelable(self.io);
            defer self.lock.unlock(self.io);
            if (self.failure == null) self.failure = err;
            self.is_over.store(true, .monotonic);
            self.change.broadcast(self.io);
        };
    }

    fn workOn(self: *Crawl) !void {
        const fonts: *engine_mod.InstalledFonts = try .create(self.gpa, self.io);
        defer fonts.destroy();
        while (try self.take()) |turn| {
            const result = try crawl_page.read(self, &fonts.library, &turn.entry, turn.sites);
            try self.hand(turn.index, result);
        }
    }
};

pub fn crawl(gpa: Allocator, io: Io, options: command.Crawling, notes: *Io.Writer) !void {
    if (options.url.len == 0) return wrong(notes, "crawl needs an address, or - for standard input");
    if (options.jobs == 0 or options.jobs > max_jobs) return wrong(notes, std.fmt.comptimePrint("--jobs goes from 1 to {d}", .{max_jobs}));
    if (options.@"max-pages" == 0 or options.@"per-host" == 0 or options.@"timeout-ms" == 0) return wrong(notes, "--max-pages, --per-host and --timeout-ms are at least 1");

    var buffer: [4096]u8 = undefined;
    var out = Io.File.stdout().writerStreaming(io, &buffer);
    return crawlTo(gpa, io, &options, &.{}, &out.interface, notes);
}

/// `spaces` is `space_overrides` of the host, for tests.
pub fn crawlTo(gpa: Allocator, io: Io, options: *const command.Crawling, spaces: []const host_mod.SpaceOverride, out: *Io.Writer, notes: *Io.Writer) !void {
    const results = try gpa.alloc(?crawl_page.Result, 2 * options.jobs);
    @memset(results, null);
    defer gpa.free(results);
    var self: Crawl = .{
        .gpa = gpa,
        .io = io,
        .options = options,
        .host = try .init(gpa, io, .{
            .profile = options.profile,
            .files = .none,
            .space_overrides = spaces,
            .max_requests_per_server_in_all = options.@"per-host",
            .request_timeout_ms = @min(options.@"timeout-ms", 30_000),
        }),
        .robots = undefined,
        .dir = null,
        .out = out,
        .arena = .init(gpa),
        .results = results,
    };
    defer {
        for (results) |*slot| if (slot.*) |*result| result.deinit();
        self.sites.deinit(gpa);
        self.known.deinit(gpa);
        self.entries.deinit(gpa);
        self.arena.deinit();
        self.host.deinit();
    }
    self.robots = try .init(gpa, &self.host, options.jobs, self.host.options.request_timeout_ms);
    defer self.robots.deinit();
    if (options.out) |path| self.dir = try Io.Dir.cwd().createDirPathOpen(io, path, .{});
    defer if (self.dir) |dir| dir.close(io);
    try self.beginAll();

    var threads: Io.Group = .init;
    for (0..options.jobs) |i| threads.concurrent(io, Crawl.work, .{&self}) catch |err| {
        // The others do it.
        if (i == 0) return err;
        break;
    };
    try threads.await(io);
    if (self.failure) |err| return err;
    if (self.is_full) try notes.print("reticle: there was more to read than {d} pages, see --max-pages\n", .{options.@"max-pages"});
    if (self.has_cut_links) try notes.writeAll("reticle: a page had more links than were followed\n");
    if (!self.has_page) {
        try notes.writeAll("reticle: there was no page\n");
        return error.Reported;
    }
}

fn wrong(notes: *Io.Writer, comptime why: []const u8) error{ Usage, WriteFailed } {
    notes.writeAll("reticle: " ++ why ++ "\n") catch return error.WriteFailed;
    return error.Usage;
}
