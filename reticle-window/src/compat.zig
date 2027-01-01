//! The sites that are told that this is a Chrome, because they have nothing for a browser that they do not
//! know. A site is an origin. One gets there when it refuses the browser under its own name, or when a person
//! says so, and what a person says counts for good.
const std = @import("std");
const host = @import("host");
const storage = @import("storage");
const profile = @import("profile.zig");
const user_agent = @import("user_agent.zig");

/// The one that was there first goes when there are more.
pub const max_sites = 4096;
/// How much of an answer is looked at, and how much of the text that it shows.
const max_scan = 256 << 10;
const max_shown = 8 << 10;

pub const Answer = host.Agents.Answer;
pub const Look = enum { none, off, on };

pub const Compat = struct {
    gpa: std.mem.Allocator,
    /// False for one that a person took out, so that no answer of its server brings it back.
    sites: std.StringArrayHashMapUnmanaged(bool) = .empty,
    /// Whether `sites` is other than what was saved.
    has_news: bool = false,

    pub fn deinit(self: *Compat) void {
        for (self.sites.keys()) |origin| self.gpa.free(origin);
        self.sites.deinit(self.gpa);
        self.* = undefined;
    }

    /// For `host.Options.agents`. This has to stay where it is as long as the host is there.
    pub fn agents(self: *Compat) host.Agents {
        return .{ .ctx = self, .of = nameFor, .isRefused = isRefused };
    }

    /// Of the site of `url`: `none` when it has no server.
    pub fn look(self: *const Compat, url: []const u8) Look {
        const origin = (originOf(self.gpa, url) catch return .none) orelse return .none;
        defer self.gpa.free(origin);
        return if (self.sites.get(origin) orelse false) .on else .off;
    }

    /// What a person wants for the site of `url`.
    pub fn set(self: *Compat, url: []const u8, is_on: bool) !void {
        try self.put(try originOf(self.gpa, url) orelse return, is_on);
    }

    /// Takes over `origin`.
    fn put(self: *Compat, origin: []const u8, is_on: bool) !void {
        const entry = self.sites.getOrPut(self.gpa, origin) catch |err| {
            self.gpa.free(origin);
            return err;
        };
        if (entry.found_existing) self.gpa.free(origin);
        entry.value_ptr.* = is_on;
        self.has_news = true;
        if (self.sites.count() > max_sites) {
            const oldest = self.sites.keys()[0];
            self.sites.orderedRemoveAt(0);
            self.gpa.free(oldest);
        }
    }

    fn nameFor(ctx: *anyopaque, url: []const u8) []const u8 {
        const self: *const Compat = @ptrCast(@alignCast(ctx));
        return if (self.look(url) == .on) user_agent.compat else user_agent.default;
    }

    fn isRefused(ctx: *anyopaque, answer: *const Answer) anyerror!bool {
        const self: *Compat = @ptrCast(@alignCast(ctx));
        if (!isRefusal(answer)) return false;
        const origin = try originOf(self.gpa, answer.url) orelse return false;
        if (self.sites.contains(origin)) {
            self.gpa.free(origin);
            return false;
        }
        try self.put(origin, true);
        return true;
    }

    /// Writes what is new. Without a profile all of it ends with the browser.
    pub fn save(self: *Compat, to: ?*profile.Profile) !void {
        const own = to orelse return;
        if (!self.has_news) return;
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        try own.writeSites(try self.saved(arena.allocator()));
        self.has_news = false;
    }

    fn saved(self: *const Compat, arena: std.mem.Allocator) !profile.SavedSites {
        var lists: [2]std.ArrayList([]const u8) = @splat(.empty);
        for (self.sites.keys(), self.sites.values()) |origin, is_on| try lists[@intFromBool(is_on)].append(arena, origin);
        return .{ .off = lists[0].items, .on = lists[1].items };
    }

    /// What `save` wrote the last time.
    pub fn restore(self: *Compat, from: *profile.Profile) !void {
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        const last = try from.readSites(arena.allocator()) orelse return;
        for ([_][]const []const u8{ last.off, last.on }, [_]bool{ false, true }) |list, is_on| {
            for (list) |origin| self.set(origin, is_on) catch |err| if (err == error.OutOfMemory) return err;
        }
        self.has_news = false;
    }
};

/// What a person's browser tells servers and pages of itself. `own` is a name that they gave it, which is for
/// all sites.
pub fn networkOf(compat: *Compat, own: ?[]const u8) host.Options {
    return .{
        .user_agent = own orelse user_agent.default,
        .agents = if (own == null) compat.agents() else null,
        .is_automated = false,
    };
}

/// Such as `https://a.example:8443`. Null when the page has no server. The caller frees it.
fn originOf(gpa: std.mem.Allocator, url: []const u8) error{OutOfMemory}!?[]u8 {
    if (!std.ascii.startsWithIgnoreCase(url, "http://") and !std.ascii.startsWithIgnoreCase(url, "https://")) return null;
    const end = std.mem.indexOfAnyPos(u8, url, "https://".len, "/?#") orelse url.len;
    var origin = storage.Origin.fromUrl(gpa, url[0..end]) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else null;
    defer origin.deinit(gpa);
    return if (origin.is_opaque) null else try origin.serialize(gpa);
}

/// Where Google sends a browser whose scripts it does not trust, and what it says then. Nobody else says
/// that, so it counts wherever it is.
const google_retry = "/httpservice/retry/enablejs";
const google_trouble = "having trouble accessing Google Search";
/// These count only where a reader sees them: many pages have them in scripts, or in comments for old
/// versions of Internet Explorer.
const phrases = [_][]const u8{
    "browser is not supported",
    "unsupported browser",
    "upgrade your browser",
    "please update your browser",
};

/// Whether a server has sent this instead of the page because of the name of the browser.
pub fn isRefusal(answer: *const Answer) bool {
    if (answer.status == 403 or answer.status == 406) return true;
    if (answer.location) |to| return has(to, google_retry);
    if (answer.content_type) |kind| if (!has(kind, "html")) return false;
    const html = answer.body[0..@min(answer.body.len, max_scan)];
    if (has(html, google_retry) or has(html, google_trouble)) return true;
    var buffer: [max_shown]u8 = undefined;
    const shown = textOf(html, &buffer);
    return for (phrases) |phrase| {
        if (has(shown, phrase)) break true;
    } else false;
}

fn has(text: []const u8, part: []const u8) bool {
    return std.ascii.findIgnoreCase(text, part) != null;
}

/// The start of the text between the tags, with one space for each gap. Not exact, but a parser for all
/// pages would be too much for this.
fn textOf(html: []const u8, buffer: []u8) []const u8 {
    var out: std.ArrayList(u8) = .initBuffer(buffer);
    var i: usize = 0;
    while (i < html.len and out.items.len < buffer.len) {
        const c = html[i];
        const next = if (i + 1 < html.len) html[i + 1] else ' ';
        if (c == '<' and (std.ascii.isAlphabetic(next) or next == '/' or next == '!' or next == '?')) {
            if (std.mem.startsWith(u8, html[i..], "<!--")) {
                i = (std.mem.indexOfPos(u8, html, i + 2, "-->") orelse break) + "-->".len;
                continue;
            }
            const end = (std.mem.indexOfScalarPos(u8, html, i, '>') orelse break) + 1;
            i = if (unseenEnd(html[i + 1 ..])) |to| (std.ascii.findIgnoreCasePos(html, end, to) orelse break) else end;
            continue;
        }
        i += 1;
        if (!std.ascii.isWhitespace(c)) out.appendAssumeCapacity(c) else if (out.items.len > 0 and out.getLast() != ' ') out.appendAssumeCapacity(' ');
    }
    return out.items;
}

/// What ends the element whose tag is here, if nobody sees what is in it.
fn unseenEnd(tag: []const u8) ?[]const u8 {
    inline for (.{ "script", "style", "template", "noscript", "textarea" }) |name| {
        if (std.ascii.startsWithIgnoreCase(tag, name) and (tag.len == name.len or !std.ascii.isAlphanumeric(tag[name.len]))) return "</" ++ name;
    }
    return null;
}
