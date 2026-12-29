//! What a crawl does with one page.

const std = @import("std");
const dom_runtime = @import("dom_runtime");
const engine_mod = @import("engine");
const host_mod = @import("host");
const crawl_mod = @import("crawl.zig");
const markdown = @import("markdown.zig");
const message = @import("message.zig");
const names = @import("crawl_names.zig");
const robots_mod = @import("crawl_robots.zig");

const Allocator = std.mem.Allocator;
const Crawl = crawl_mod.Crawl;
const Io = std.Io;
const NodeId = dom_runtime.NodeId;

/// Of one page.
const max_links = 10_000;
const max_link_bytes = 1 << 20;

/// All in the arena.
pub const Result = struct {
    arena: std.heap.ArenaAllocator,
    /// With its end.
    line: []const u8 = "",
    is_page: bool = false,
    /// The server that the page came from in the end.
    site: ?[]const u8 = null,
    space: host_mod.AddressSpace = .public,
    /// Of the same site, without those that robots.txt denies, each once.
    links: std.ArrayList([]const u8) = .empty,
    has_cut_links: bool = false,

    pub fn deinit(self: *Result) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

/// The server of a web address in the form of `net.url`, without the scheme: a site often has both.
pub fn siteOf(url: []const u8) ?[]const u8 {
    const rest = std.mem.cutPrefix(u8, url, "http://") orelse std.mem.cutPrefix(u8, url, "https://") orelse return null;
    return rest[0 .. std.mem.indexOfAny(u8, rest, "/?#") orelse rest.len];
}

pub fn withoutFragment(url: []const u8) []const u8 {
    return url[0 .. std.mem.indexOfScalar(u8, url, '#') orelse url.len];
}

/// Of one of the `sites`.
fn isOf(sites: [2][]const u8, url: []const u8) bool {
    const site = siteOf(url) orelse return false;
    return std.mem.eql(u8, site, sites[0]) or std.mem.eql(u8, site, sites[1]);
}

/// What goes wrong with the page is in the result. An error ends the crawl.
pub fn read(crawl: *Crawl, fonts: *engine_mod.FontLibrary, entry: *const crawl_mod.Entry, sites: [2][]const u8) !Result {
    var result: Result = .{ .arena = .init(crawl.gpa) };
    errdefer result.deinit();
    var line: Io.Writer.Allocating = .init(result.arena.allocator());
    var reading: Reading = .{ .crawl = crawl, .entry = entry, .result = &result, .sites = sites, .line = &line.writer };
    reading.run(fonts) catch |err| {
        if (reading.is_fatal or err == error.Canceled) return err;
        line.clearRetainingCapacity();
        var json: std.json.Stringify = .{ .writer = &line.writer };
        try json.beginObject();
        try reading.first(&json);
        try json.objectField("error");
        try json.write(@errorName(err));
        try json.endObject();
        result.is_page = false;
        result.links.clearRetainingCapacity();
    };
    try line.writer.writeByte('\n');
    result.line = line.written();
    return result;
}

const Reading = struct {
    crawl: *Crawl,
    entry: *const crawl_mod.Entry,
    result: *Result,
    sites: [2][]const u8,
    line: *Io.Writer,
    /// Whether an error is one of the crawl.
    is_fatal: bool = false,

    fn first(self: *const Reading, json: *std.json.Stringify) !void {
        try json.objectField("url");
        try json.write(self.entry.url);
        try json.objectField("depth");
        try json.write(self.entry.depth);
    }

    fn run(self: *Reading, fonts: *engine_mod.FontLibrary) !void {
        const crawl = self.crawl;
        const entry = self.entry;
        const options = crawl.options;
        const arena = self.result.arena.allocator();
        if (entry.failure) |err| return err;
        try self.ask(entry.url, entry.space);

        // Of its own, so that no page depends on which others the thread has read.
        var context: host_mod.Context = .init(crawl.gpa);
        defer context.deinit();
        const page: *host_mod.Page = try .create(&crawl.host, &context, .{
            .width = options.width,
            .height = options.height,
            .fonts = fonts,
            .stop = .{ .ctx = crawl, .is_due = isOver },
        });
        defer page.destroy();
        const visit = try page.gotoWithin(entry.space, entry.url, .{ .timeout_ms = options.@"timeout-ms" });

        const url = try arena.dupe(u8, withoutFragment(page.engine.currentUrl()));
        const site = siteOf(url) orelse return error.OtherSite;
        // Only an address that a person named may lead to another one.
        if (entry.depth == 0) {
            self.sites[1] = site;
            self.result.site = site;
        } else if (!isOf(self.sites, url)) return error.OtherSite;
        self.result.space = page.spaceOf();
        if (!std.mem.eql(u8, url, entry.url)) try self.ask(url, self.result.space);
        // An error page may link to ever more of its kind.
        if (visit.status < 400 and entry.depth < options.depth orelse std.math.maxInt(u32)) try self.findLinks(&page.engine);

        var json: std.json.Stringify = .{ .writer = self.line };
        try json.beginObject();
        try self.first(&json);
        try json.objectField("final_url");
        try json.write(try message.printable(arena, url));
        try json.objectField("title");
        try json.write(try message.printable(arena, try page.engine.titleAlloc(arena)));
        try json.objectField("status");
        try json.write(visit.status);
        try json.objectField("settled");
        try json.write(visit.end == .settled);
        if (options.format != .html) {
            const text = try markdown.of(crawl.gpa, &page.engine);
            defer crawl.gpa.free(text);
            try self.keep(&json, "markdown", "md", text);
        }
        if (options.format != .markdown) {
            const dom = page.engine.dom();
            const text = try engine_mod.outerHtml(crawl.gpa, dom, dom.root, .{ .max_output_bytes = std.math.maxInt(usize) });
            defer crawl.gpa.free(text);
            try self.keep(&json, "html", "html", text);
        }
        try json.endObject();
        self.result.is_page = true;
    }

    fn isOver(ctx: *anyopaque) bool {
        const crawl: *const Crawl = @ptrCast(@alignCast(ctx));
        return crawl.is_over.load(.monotonic);
    }

    /// Fails when robots.txt keeps the page from being read.
    fn ask(self: *Reading, url: []const u8, space: ?host_mod.AddressSpace) !void {
        if (self.crawl.options.@"ignore-robots") return;
        const robots = &self.crawl.robots;
        const at = targetOf(url);
        const place = try robots.hold(url[0..at], space);
        defer robots.letGo(place);
        return switch (try place.rules.verdict(self.crawl.gpa, url[at..])) {
            .allowed => {},
            .denied => error.RobotsDenied,
            .unknown => error.RobotsUnreachable,
        };
    }

    /// Writes a file, or without a directory the text itself into the line.
    fn keep(self: *Reading, json: *std.json.Stringify, name: []const u8, extension: []const u8, text: []const u8) !void {
        const arena = self.result.arena.allocator();
        const dir = self.crawl.dir orelse {
            try json.objectField(name);
            return json.write(if (std.unicode.utf8ValidateSlice(text)) text else try message.printable(arena, text));
        };
        const file = try names.of(arena, self.entry.url, extension);
        dir.writeFile(self.crawl.io, .{ .sub_path = file, .data = text }) catch |err| {
            self.is_fatal = true;
            return err;
        };
        try json.objectField(try std.mem.concat(arena, u8, &.{ name, "_file" }));
        try json.write(file);
    }

    fn findLinks(self: *Reading, engine: *engine_mod.BrowserEngine) !void {
        const crawl = self.crawl;
        const arena = self.result.arena.allocator();
        const doc = engine.dom();
        const robots = &crawl.robots;
        const time: Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(crawl.options.@"timeout-ms"), .clock = .awake } };
        const deadline = time.toDeadline(crawl.io);
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        defer seen.deinit(crawl.gpa);
        var held: ?struct { place: *robots_mod.Robots.Place, origin: []const u8 } = null;
        defer if (held) |it| robots.letGo(it.place);
        var bytes: usize = 0;
        var next: ?NodeId = doc.root;
        while (next) |id| : (next = after(doc, id)) {
            const node = doc.get(id) orelse break;
            if (node.kind != .element or !dom_runtime.names.isHtml(node)) continue;
            if (!std.mem.eql(u8, node.tag, "a") and !std.mem.eql(u8, node.tag, "area")) continue;
            const href = doc.getAttribute(id, "href") orelse continue;
            const whole = try engine.resolveUrl(href) orelse continue;
            defer engine.state.allocator.free(whole);
            const found = withoutFragment(whole);
            if (!isOf(self.sites, found) or !std.unicode.utf8ValidateSlice(found) or seen.contains(found)) continue;
            const is_late = if (deadline.toDurationFromNow(crawl.io)) |left| left.raw.toMilliseconds() <= 0 else false;
            if (seen.count() == max_links or bytes + found.len > max_link_bytes or is_late) {
                self.result.has_cut_links = true;
                break;
            }
            const url = try arena.dupe(u8, found);
            bytes += url.len;
            try seen.put(crawl.gpa, url, {});
            if (!crawl.options.@"ignore-robots") {
                const at = targetOf(url);
                if (held == null or !std.mem.eql(u8, held.?.origin, url[0..at])) {
                    if (held) |it| robots.letGo(it.place);
                    held = null;
                    held = .{ .place = try robots.hold(url[0..at], self.result.space), .origin = url[0..at] };
                }
                // A server that does not answer is reported when the turn of the link comes.
                if (try held.?.place.rules.verdict(crawl.gpa, url[at..]) == .denied) continue;
            }
            try self.result.links.append(arena, url);
        }
    }
};

/// Where the path of a web address starts.
fn targetOf(url: []const u8) usize {
    const start = (std.mem.indexOf(u8, url, "://") orelse return url.len) + 3;
    return std.mem.indexOfAnyPos(u8, url, start, "/?#") orelse url.len;
}

/// The next node in the order of the document.
fn after(doc: *const dom_runtime.Dom, id: NodeId) ?NodeId {
    var node = doc.get(id) orelse return null;
    if (node.first_child != dom_runtime.none) return node.first_child;
    while (node.next_sibling == dom_runtime.none) {
        if (node.parent == dom_runtime.none) return null;
        node = doc.get(node.parent) orelse return null;
    }
    return node.next_sibling;
}
