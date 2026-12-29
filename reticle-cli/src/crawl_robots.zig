//! What servers say in `robots.txt` about who may read them, after RFC 9309.

const std = @import("std");
const host_mod = @import("host");

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// The name in a line `User-agent`.
const our_name = "reticle";
/// What comes after it does not count.
const max_bytes = 500 << 10;

pub const Verdict = enum { allowed, denied, unknown };

pub const Rules = struct {
    /// What `list` points into.
    arena: std.heap.ArenaAllocator.State = .{},
    list: []const Rule = &.{},
    /// Nothing may be read as long as the server does not say what may.
    is_unreachable: bool = false,

    const Rule = struct { pattern: []const u8, is_allowed: bool };

    pub fn parse(gpa: Allocator, whole_text: []const u8) !Rules {
        // The line that the limit cuts through would say something else than it does.
        const text = if (whole_text.len <= max_bytes) whole_text else whole_text[0 .. std.mem.lastIndexOfAny(u8, whole_text[0..max_bytes], "\r\n") orelse 0];
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        // Those for this program, and those for all that have no group of their own.
        var lists: [2]std.ArrayList(Rule) = @splat(.empty);
        var is_named = false;
        var applies: [2]bool = @splat(false);
        var is_in_names = false;
        var lines = std.mem.splitAny(u8, std.mem.cutPrefix(u8, text, "\u{feff}") orelse text, "\r\n");
        while (lines.next()) |whole| {
            const line = whole[0 .. std.mem.indexOfScalar(u8, whole, '#') orelse whole.len];
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            const key = std.mem.trim(u8, line[0..colon], " \t");
            const value = std.mem.trim(u8, line[colon + 1 ..], " \t");
            if (std.ascii.eqlIgnoreCase(key, "user-agent")) {
                if (!is_in_names) applies = @splat(false);
                is_in_names = true;
                var end: usize = 0;
                while (end < value.len and (std.ascii.isAlphabetic(value[end]) or value[end] == '-' or value[end] == '_')) end += 1;
                if (std.ascii.eqlIgnoreCase(value[0..end], our_name)) {
                    applies[0] = true;
                    is_named = true;
                }
                if (std.mem.startsWith(u8, value, "*")) applies[1] = true;
                continue;
            }
            const is_allowed = std.ascii.eqlIgnoreCase(key, "allow");
            if (!is_allowed and !std.ascii.eqlIgnoreCase(key, "disallow")) continue;
            is_in_names = false;
            if (value.len == 0 or !applies[0] and !applies[1]) continue;
            const rule: Rule = .{ .pattern = try normal(arena.allocator(), value, .pattern), .is_allowed = is_allowed };
            for (&lists, applies) |*list, applied| if (applied) try list.append(arena.allocator(), rule);
        }
        const list = lists[if (is_named) 0 else 1].items;
        return .{ .list = list, .arena = arena.state };
    }

    pub fn deinit(self: *Rules, gpa: Allocator) void {
        self.arena.promote(gpa).deinit();
        self.* = undefined;
    }

    /// `target` is the path with the query. The longest pattern decides, and among those the one that allows.
    pub fn verdict(self: *const Rules, gpa: Allocator, target: []const u8) !Verdict {
        if (self.is_unreachable) return .unknown;
        if (self.list.len == 0) return .allowed;
        const path = try normal(gpa, target, .path);
        defer gpa.free(path);
        var longest: usize = 0;
        var is_allowed = true;
        for (self.list) |rule| {
            if (rule.pattern.len < longest or (rule.pattern.len == longest and !rule.is_allowed)) continue;
            if (!fits(rule.pattern, path)) continue;
            longest = rule.pattern.len;
            is_allowed = rule.is_allowed;
        }
        return if (is_allowed) .allowed else .denied;
    }
};

/// `*` stands for any text, and `$` at the end for the end.
fn fits(whole: []const u8, path: []const u8) bool {
    const is_whole = std.mem.endsWith(u8, whole, "$");
    const pattern = if (is_whole) whole[0 .. whole.len - 1] else whole;
    var parts = std.mem.splitScalar(u8, pattern, '*');
    const first = parts.first();
    if (!std.mem.startsWith(u8, path, first)) return false;
    var at = first.len;
    var has_star = false;
    while (parts.next()) |part| {
        has_star = true;
        if (is_whole and parts.peek() == null) return path.len - at >= part.len and std.mem.endsWith(u8, path, part);
        at = (std.mem.indexOfPos(u8, path, at, part) orelse return false) + part.len;
    }
    return has_star or !is_whole or at == path.len;
}

/// One spelling for what means the same.
fn normal(gpa: Allocator, text: []const u8, kind: enum { pattern, path }) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        var c = text[i];
        var is_escaped = c <= ' ' or c >= 0x7f;
        if (c == '*' or c == '$') is_escaped = kind == .path or (c == '$' and i + 1 < text.len);
        if (c == '%' and i + 2 < text.len and std.ascii.isHex(text[i + 1]) and std.ascii.isHex(text[i + 2])) {
            c = std.fmt.parseInt(u8, text[i + 1 ..][0..2], 16) catch unreachable;
            is_escaped = !std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "-._~", c) == null;
            i += 2;
        }
        if (is_escaped) try out.print(gpa, "%{X:0>2}", .{c}) else try out.append(gpa, c);
    }
    return out.toOwnedSlice(gpa);
}

/// The rules of the servers that were asked last. For several threads.
pub const Robots = struct {
    gpa: Allocator,
    host: *host_mod.Host,
    timeout_ms: u32,
    lock: Io.Mutex = .init,
    change: Io.Condition = .init,
    /// More than there are threads, so that one is always without a user.
    places: []Place,
    now: u64 = 0,

    pub const Place = struct {
        origin: []u8 = &.{},
        is_asking: bool = false,
        users: usize = 0,
        last_use: u64 = 0,
        rules: Rules = .{},
    };

    pub fn init(gpa: Allocator, host: *host_mod.Host, threads: usize, timeout_ms: u32) !Robots {
        const places = try gpa.alloc(Place, threads + 64);
        @memset(places, .{});
        return .{ .gpa = gpa, .host = host, .timeout_ms = timeout_ms, .places = places };
    }

    pub fn deinit(self: *Robots) void {
        for (self.places) |*place| {
            self.gpa.free(place.origin);
            place.rules.deinit(self.gpa);
        }
        self.gpa.free(self.places);
        self.* = undefined;
    }

    /// The rules of the server of `origin`, for `letGo`. A thread may have one at a time.
    pub fn hold(self: *Robots, origin: []const u8, space: ?host_mod.AddressSpace) !*Place {
        const io = self.host.io;
        try self.lock.lock(io);
        defer self.lock.unlock(io);
        self.now += 1;
        for (self.places) |*place| {
            if (!std.mem.eql(u8, place.origin, origin)) continue;
            place.users += 1;
            errdefer place.users -= 1;
            while (place.is_asking) try self.change.wait(io, &self.lock);
            place.last_use = self.now;
            return place;
        }
        var oldest: ?*Place = null;
        for (self.places) |*place| {
            if (place.users == 0 and (oldest == null or place.last_use < oldest.?.last_use)) oldest = place;
        }
        const place = oldest.?;
        const own = try self.gpa.dupe(u8, origin);
        self.gpa.free(place.origin);
        place.rules.deinit(self.gpa);
        place.* = .{ .origin = own, .is_asking = true, .users = 1, .last_use = self.now };
        {
            self.lock.unlock(io);
            defer self.lock.lockUncancelable(io);
            place.rules = self.ask(own, space) catch .{ .is_unreachable = true };
        }
        place.is_asking = false;
        self.change.broadcast(io);
        return place;
    }

    pub fn letGo(self: *Robots, place: *Place) void {
        self.lock.lockUncancelable(self.host.io);
        defer self.lock.unlock(self.host.io);
        place.users -= 1;
    }

    fn ask(self: *Robots, origin: []const u8, space: ?host_mod.AddressSpace) !Rules {
        const url = try std.mem.concat(self.gpa, u8, &.{ origin, "/robots.txt" });
        defer self.gpa.free(url);
        const file = try host_mod.getFile(self.host, self.gpa, url, .{ .space = space, .timeout_ms = self.timeout_ms, .max_bytes = 4 << 20 });
        defer self.gpa.free(file.body);
        return switch (file.status) {
            200...299 => .parse(self.gpa, file.body),
            // Too much to do is no answer.
            429, 500...599 => .{ .is_unreachable = true },
            else => .{},
        };
    }
};

test Rules {
    const gpa = std.testing.allocator;
    const text = "\u{feff}Sitemap: x\nDisallow: /before\n" ++
        "User-agent: *\r\nDisallow: /every\r\n\r\n" ++
        "user-agent : other\nUSER-AGENT: Reticle/9.1 # and more\n\nCrawl-delay: 3\nDisallow: /a # not /b\nAllow: /a/open\nDisallow: /*.pdf$\nDisallow: /c*d*e\n" ++
        "Disallow:\nDisallow: /same\nAllow: /same\nDisallow: /%7euser/%c3%a4\nDisallow: /\u{f6}\nDisallow: /star%2A$x\nnonsense\n" ++
        "User-agent: other\nDisallow: /other\nUser-agent: reticle\nDisallow: /second";
    var rules: Rules = try .parse(gpa, text);
    defer rules.deinit(gpa);
    for ([_]struct { []const u8, bool }{
        .{ "/", true },              .{ "/everyone", true }, .{ "/before", true }, .{ "/a", false },
        .{ "/abc", false },          .{ "/a/open/x", true }, .{ "/b", true },      .{ "/x.pdf", false },
        .{ "/x.pdf?y", true },       .{ "/c1d2e3", false },  .{ "/ced", true },    .{ "/same", true },
        .{ "/~user/%C3%A4", false }, .{ "/%C3%B6", false },  .{ "/other", true },  .{ "/second", false },
        .{ "/star*$x", false },      .{ "/starry$x", true }, .{ "/%61", false },   .{ "/%", true },
        .{ "/x.pdf.pdf", false },    .{ "/A", true },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try std.testing.expectEqual(@as(Verdict, if (case[1]) .allowed else .denied), try rules.verdict(gpa, case[0]));
    }

    for ([_]struct { []const u8, Verdict }{
        .{ "", .allowed },
        .{ "User-agent: *\nDisallow: /", .denied },
        // A group of its own counts even when it says nothing.
        .{ "User-agent: *\nDisallow: /\nUser-agent: reticle\nDisallow:", .allowed },
        .{ "User-agent: reticle-other\nDisallow: /", .allowed },
        .{ "User-agent: *\nDisallow: /$\nAllow: /", .denied },
        .{ "User-agent: *\nDisallow: *$", .denied },
        // What the limit cuts off or through says nothing.
        .{ "User-agent: *\n#" ++ @as([max_bytes - 26]u8, @splat('x')) ++ "\nDisallow: /", .allowed },
        .{ "User-agent: *\n#" ++ @as([max_bytes - 27]u8, @splat('x')) ++ "\nDisallow: /p", .allowed },
    }) |case| {
        var other: Rules = try .parse(gpa, case[0]);
        defer other.deinit(gpa);
        try std.testing.expectEqual(case[1], try other.verdict(gpa, "/"));
    }
}
