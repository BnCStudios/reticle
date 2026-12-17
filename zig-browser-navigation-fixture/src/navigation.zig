const std = @import("std");
const document = @import("document.zig");
const eql = std.mem.eql;

pub const max_routes = 32;
pub const max_redirects = 4;
pub const max_history = 32;
pub const max_url = 256;
pub const max_storage_entries = 8;
pub const max_storage_key = 32;
pub const max_storage_value = 64;

pub const Origin = enum {
    alpha,
    beta,

    pub fn url(self: Origin) []const u8 {
        return switch (self) {
            .alpha => "https://alpha.test",
            .beta => "https://beta.test",
        };
    }

    pub fn fromName(value: []const u8) !Origin {
        if (eql(u8, value, "alpha") or eql(u8, value, Origin.alpha.url())) return .alpha;
        if (eql(u8, value, "beta") or eql(u8, value, Origin.beta.url())) return .beta;
        return error.UnsupportedOrigin;
    }
};

pub const Session = enum {
    a,
    b,

    pub fn fromText(value: []const u8) !Session {
        if (eql(u8, value, "session-a")) return .a;
        if (eql(u8, value, "session-b")) return .b;
        return error.UnknownSession;
    }
};

pub const Route = struct {
    url: []const u8,
    status: u16,
    body: ?[]const u8 = null,
    location: ?[]const u8 = null,
};

pub const Url = struct { origin: Origin, path: []const u8 };

pub fn parseUrl(address: []const u8) !Url {
    if (address.len > max_url) return error.UrlTooLong;
    for ([_]Origin{ .alpha, .beta }) |o| {
        const base = o.url();
        if (std.mem.startsWith(u8, address, base)) {
            const path = address[base.len..];
            if (path.len == 0 or path[0] != '/') return error.UnsupportedOrigin;
            try checkPath(path);
            return .{ .origin = o, .path = path };
        }
    }
    return error.UnsupportedOrigin;
}

pub fn checkPath(path: []const u8) !void {
    if (path.len == 0 or path[0] != '/' or path.len > max_url or std.mem.startsWith(u8, path, "//"))
        return error.UnsupportedPath;
    var names = std.mem.splitScalar(u8, path, '/');
    while (names.next()) |part| {
        if (eql(u8, part, ".") or eql(u8, part, "..")) return error.UnsupportedPath;
        for (part) |c| {
            if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.'))
                return error.UnsupportedPath;
        }
    }
}

pub fn formatUrl(target: Url, buf: *[max_url]u8) ![]const u8 {
    const base = target.origin.url();
    if (base.len + target.path.len > max_url) return error.UrlTooLong;
    @memcpy(buf[0..base.len], base);
    @memcpy(buf[base.len..][0..target.path.len], target.path);
    return buf[0 .. base.len + target.path.len];
}

pub const Router = struct {
    routes: []const Route,

    pub fn init(routes: []const Route) !Router {
        if (routes.len == 0 or routes.len > max_routes) return error.RouteLimit;
        for (routes, 0..) |route, index| {
            _ = try parseUrl(route.url);
            for (routes[0..index]) |other| {
                if (eql(u8, route.url, other.url)) return error.DuplicateRoute;
            }
        }
        return .{ .routes = routes };
    }

    fn lookup(self: Router, candidate: Url) !*const Route {
        for (self.routes) |*route| {
            const parsed = try parseUrl(route.url);
            if (parsed.origin == candidate.origin and eql(u8, parsed.path, candidate.path)) return route;
        }
        return error.UnmappedRoute;
    }
};

pub const MarkerStore = struct {
    values: [2][2]?[]const u8 = @splat(@splat(null)),

    pub fn seed(self: *MarkerStore, session: Session, origin: Origin, marker: []const u8) !void {
        if (marker.len == 0 or marker.len > 64 or !std.unicode.utf8ValidateSlice(marker))
            return error.InvalidMarker;
        self.values[@backingInt(session)][@backingInt(origin)] = marker;
    }

    pub fn get(self: *const MarkerStore, session: Session, origin: Origin) ?[]const u8 {
        return self.values[@backingInt(session)][@backingInt(origin)];
    }
};

fn validStorageKey(key: []const u8) bool {
    if (key.len == 0 or key.len > max_storage_key) return false;
    for (key) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '.' or c == '-' or c == '_')) return false;
    }
    return true;
}

fn validStorageValue(value: []const u8) bool {
    return value.len > 0 and value.len <= max_storage_value and std.unicode.utf8ValidateSlice(value);
}

pub const StorageCell = struct {
    key_buf: [max_storage_key]u8 = undefined,
    key_len: usize = 0,
    val_buf: [max_storage_value]u8 = undefined,
    val_len: usize = 0,

    fn key(self: *const StorageCell) []const u8 {
        return self.key_buf[0..self.key_len];
    }

    fn value(self: *const StorageCell) []const u8 {
        return self.val_buf[0..self.val_len];
    }
};

pub const OriginStorage = struct {
    buckets: [2][2][max_storage_entries]StorageCell = @splat(@splat(@splat(.{}))),

    pub fn assertInvariants(self: *const OriginStorage) void {
        for (self.buckets) |session_buckets| {
            for (session_buckets) |bucket| {
                for (bucket, 0..) |cell, i| {
                    if (cell.key_len == 0) {
                        std.debug.assert(cell.val_len == 0);
                        continue;
                    }
                    std.debug.assert(cell.key_len <= max_storage_key);
                    std.debug.assert(cell.val_len > 0 and cell.val_len <= max_storage_value);
                    for (bucket[0..i]) |prev| {
                        if (prev.key_len == 0) continue;
                        std.debug.assert(!eql(u8, prev.key(), cell.key()));
                    }
                }
            }
        }
    }

    pub fn set(self: *OriginStorage, session: Session, origin: Origin, key: []const u8, value: []const u8) !void {
        self.assertInvariants();
        if (!validStorageKey(key)) return error.InvalidStorageKey;
        if (!validStorageValue(value)) return error.InvalidStorageValue;
        const bucket = &self.buckets[@backingInt(session)][@backingInt(origin)];
        var free_slot: ?*StorageCell = null;
        for (bucket) |*cell| {
            if (cell.key_len == 0) {
                if (free_slot == null) free_slot = cell;
            } else if (eql(u8, cell.key(), key)) {
                free_slot = cell;
                break;
            }
        }
        const target = free_slot orelse return error.StorageFull;
        @memcpy(target.key_buf[0..key.len], key);
        target.key_len = key.len;
        @memcpy(target.val_buf[0..value.len], value);
        target.val_len = value.len;
        self.assertInvariants();
    }

    pub fn get(self: *const OriginStorage, session: Session, origin: Origin, key: []const u8) !?[]const u8 {
        self.assertInvariants();
        if (!validStorageKey(key)) return error.InvalidStorageKey;
        const bucket = &self.buckets[@backingInt(session)][@backingInt(origin)];
        for (bucket) |*cell| {
            if (cell.key_len > 0 and eql(u8, cell.key(), key)) return cell.value();
        }
        return null;
    }

    pub fn remove(self: *OriginStorage, session: Session, origin: Origin, key: []const u8) !bool {
        self.assertInvariants();
        if (!validStorageKey(key)) return error.InvalidStorageKey;
        const bucket = &self.buckets[@backingInt(session)][@backingInt(origin)];
        for (bucket) |*cell| {
            if (cell.key_len > 0 and eql(u8, cell.key(), key)) {
                cell.key_len = 0;
                cell.val_len = 0;
                self.assertInvariants();
                return true;
            }
        }
        return false;
    }

    pub fn count(self: *const OriginStorage, session: Session, origin: Origin) usize {
        self.assertInvariants();
        var total: usize = 0;
        for (self.buckets[@backingInt(session)][@backingInt(origin)]) |cell| {
            if (cell.key_len > 0) total += 1;
        }
        return total;
    }
};

pub const Page = struct {
    url: []const u8,
    origin: Origin,
    doc: document.Document,
};

pub const Trace = struct {
    requests: [max_redirects + 1][]const u8 = undefined,
    len: usize = 0,
    io_operations: usize = 0,
    credential_provider_calls: usize = 0,
    request_header_names: []const []const u8 = &.{},

    pub fn slice(self: *const Trace) []const []const u8 {
        return self.requests[0..self.len];
    }
};

pub const Snapshot = struct {
    page: *const Page,
    visible_marker: ?[]const u8,
    history_len: usize,
    history_index: usize,
};

pub const Navigator = struct {
    router: Router,
    session: Session,
    markers: *const MarkerStore,
    pages: [max_history]Page = undefined,
    len: usize = 0,
    index: usize = 0,

    pub fn init(router: Router, session: Session, markers: *const MarkerStore) Navigator {
        return .{ .router = router, .session = session, .markers = markers };
    }

    pub fn assertInvariants(self: *const Navigator) void {
        std.debug.assert(self.len <= max_history);
        if (self.len == 0) {
            std.debug.assert(self.index == 0);
        } else {
            std.debug.assert(self.index < self.len);
        }
    }

    pub fn current(self: *const Navigator) !Snapshot {
        self.assertInvariants();
        if (self.len == 0) return error.NoPage;
        const page = &self.pages[self.index];
        return .{
            .page = page,
            .visible_marker = self.markers.get(self.session, page.origin),
            .history_len = self.len,
            .history_index = self.index,
        };
    }

    pub fn navigate(self: *Navigator, address: []const u8) !Trace {
        return self.commit(try parseUrl(address));
    }

    pub fn follow(self: *Navigator, name: []const u8) !Trace {
        const page = (try self.current()).page;
        const href = try page.doc.lookup(name);
        return self.commit(try resolveTarget(page.origin, href));
    }

    pub fn back(self: *Navigator) !void {
        self.assertInvariants();
        if (self.len == 0 or self.index == 0) return error.NoHistory;
        self.index -= 1;
        self.assertInvariants();
    }

    pub fn forward(self: *Navigator) !void {
        self.assertInvariants();
        if (self.len == 0 or self.index + 1 >= self.len) return error.NoHistory;
        self.index += 1;
        self.assertInvariants();
    }

    fn commit(self: *Navigator, requested: Url) !Trace {
        self.assertInvariants();
        const slot = if (self.len == 0) 0 else self.index + 1;
        if (slot == self.pages.len) return error.HistoryLimit;

        var next = requested;
        var trace: Trace = .{};
        for (0..max_redirects + 1) |hop| {
            const route = try self.router.lookup(next);
            for (trace.slice()) |previous| {
                if (eql(u8, previous, route.url)) return error.RedirectLoop;
            }
            trace.requests[trace.len] = route.url;
            trace.len += 1;
            switch (route.status) {
                200 => {
                    if (route.location != null) return error.UnexpectedResponse;
                    const doc = try document.parse(route.body orelse return error.MissingDocument);
                    self.pages[slot] = .{ .url = route.url, .origin = next.origin, .doc = doc };
                    self.index = slot;
                    self.len = slot + 1;
                    self.assertInvariants();
                    return trace;
                },
                302 => {
                    if (route.body != null) return error.UnexpectedResponse;
                    if (hop == max_redirects) return error.RedirectLimit;
                    const candidate = try resolveTarget(next.origin, route.location orelse return error.MissingLocation);
                    if (candidate.origin != next.origin) return error.CrossOriginRedirectUnsupported;
                    next = candidate;
                },
                else => return error.UnsupportedStatus,
            }
        }
        unreachable;
    }
};

pub fn resolveTarget(base: Origin, target: []const u8) !Url {
    if (target.len > max_url) return error.UrlTooLong;
    if (target.len > 0 and target[0] == '/') {
        try checkPath(target);
        return .{ .origin = base, .path = target };
    }
    return parseUrl(target);
}

test "relative navigation resolves exactly and cross-origin document uses its own session" {
    const router = try Router.init(&.{
        .{ .url = "https://alpha.test/index", .status = 200, .body = "<title>Alpha</title><a href=\"https://beta.test/home\">Beta</a>" },
        .{ .url = "https://beta.test/home", .status = 200, .body = "<title>Beta</title>" },
    });
    var markers: MarkerStore = .{};
    try markers.seed(.a, .alpha, "alpha-a");
    try markers.seed(.a, .beta, "beta-a");
    try markers.seed(.b, .alpha, "alpha-b");
    var first = Navigator.init(router, .a, &markers);
    var second = Navigator.init(router, .b, &markers);
    _ = try first.navigate("https://alpha.test/index");
    _ = try second.navigate("https://alpha.test/index");
    try std.testing.expectEqualStrings("alpha-a", (try first.current()).visible_marker.?);
    try std.testing.expectEqualStrings("alpha-b", (try second.current()).visible_marker.?);
    const trace = try first.follow("Beta");
    try std.testing.expectEqualStrings("https://beta.test/home", trace.slice()[0]);
    try std.testing.expectEqualStrings("beta-a", (try first.current()).visible_marker.?);
    try first.back();
    try std.testing.expectEqualStrings("alpha-a", (try first.current()).visible_marker.?);
    try first.forward();
    try std.testing.expectEqualStrings("beta-a", (try first.current()).visible_marker.?);
    try std.testing.expectError(error.NoHistory, first.forward());
}

test "redirect failure is atomic and successful redirect commits only destination" {
    const router = try Router.init(&.{
        .{ .url = "https://alpha.test/", .status = 200, .body = "<title>Home</title><a href=\"/bad\">Broken</a><a href=\"/go\">Good</a>" },
        .{ .url = "https://alpha.test/go", .status = 302, .location = "/done" },
        .{ .url = "https://alpha.test/bad", .status = 302, .location = "/missing" },
        .{ .url = "https://alpha.test/done", .status = 200, .body = "<title>Done</title>" },
    });
    const markers: MarkerStore = .{};
    var nav = Navigator.init(router, .a, &markers);
    _ = try nav.navigate("https://alpha.test/");
    const before = try nav.current();
    try std.testing.expectError(error.UnmappedRoute, nav.follow("Broken"));
    const after = try nav.current();
    try std.testing.expectEqual(before.page, after.page);
    try std.testing.expectEqual(before.history_len, after.history_len);
    try std.testing.expectEqual(before.history_index, after.history_index);
    const trace = try nav.follow("Good");
    try std.testing.expectEqual(@as(usize, 2), trace.len);
    try std.testing.expectEqualStrings("https://alpha.test/go", trace.slice()[0]);
    try std.testing.expectEqualStrings("https://alpha.test/done", trace.slice()[1]);
    try std.testing.expectEqual(@as(usize, 2), (try nav.current()).history_len);
    try nav.back();
    try std.testing.expectEqualStrings("Home", (try nav.current()).page.doc.title);
}

test "out of scope requests, loops and redirect hop overflow do not commit" {
    const router = try Router.init(&.{
        .{ .url = "https://alpha.test/loop", .status = 302, .location = "/loop" },
        .{ .url = "https://alpha.test/cross", .status = 302, .location = "https://beta.test/" },
        .{ .url = "https://alpha.test/r0", .status = 302, .location = "/r1" },
        .{ .url = "https://alpha.test/r1", .status = 302, .location = "/r2" },
        .{ .url = "https://alpha.test/r2", .status = 302, .location = "/r3" },
        .{ .url = "https://alpha.test/r3", .status = 302, .location = "/r4" },
        .{ .url = "https://alpha.test/r4", .status = 302, .location = "/r5" },
        .{ .url = "https://alpha.test/r5", .status = 200, .body = "<title>Late</title>" },
    });
    const markers: MarkerStore = .{};
    var nav = Navigator.init(router, .a, &markers);
    try std.testing.expectError(error.UnsupportedOrigin, nav.navigate("https://invalid.test/"));
    try std.testing.expectError(error.UnsupportedPath, nav.navigate("https://alpha.test//other"));
    try std.testing.expectError(error.RedirectLoop, nav.navigate("https://alpha.test/loop"));
    try std.testing.expectError(error.RedirectLimit, nav.navigate("https://alpha.test/r0"));
    try std.testing.expectError(error.CrossOriginRedirectUnsupported, nav.navigate("https://alpha.test/cross"));
    try std.testing.expectError(error.NoPage, nav.current());
}

test "history has a hard bound and a new branch replaces forward history" {
    const router = try Router.init(&.{
        .{ .url = "https://alpha.test/a", .status = 200, .body = "<title>A</title><a href=\"/a\">Again</a><a href=\"/b\">Next</a>" },
        .{ .url = "https://alpha.test/b", .status = 200, .body = "<title>B</title>" },
    });
    const markers: MarkerStore = .{};
    var nav = Navigator.init(router, .a, &markers);
    _ = try nav.navigate("https://alpha.test/a");
    for (1..max_history) |_| _ = try nav.follow("Again");
    try std.testing.expectError(error.HistoryLimit, nav.follow("Next"));
    const full = try nav.current();
    try std.testing.expectEqual(@as(usize, max_history), full.history_len);
    try std.testing.expectEqualStrings("A", full.page.doc.title);
    try nav.back();
    try nav.back();
    _ = try nav.follow("Next");
    const branched = try nav.current();
    try std.testing.expectEqual(@as(usize, max_history - 1), branched.history_len);
    try std.testing.expectEqualStrings("B", branched.page.doc.title);
}

test "origin storage isolates sessions and origins with hard entry cap" {
    var store: OriginStorage = .{};
    try store.set(.a, .alpha, "theme", "dark");
    try store.set(.a, .beta, "theme", "light");
    try store.set(.b, .alpha, "theme", "solar");

    try std.testing.expectEqualStrings("dark", (try store.get(.a, .alpha, "theme")).?);
    try std.testing.expectEqualStrings("light", (try store.get(.a, .beta, "theme")).?);
    try std.testing.expectEqualStrings("solar", (try store.get(.b, .alpha, "theme")).?);
    try std.testing.expectEqual(@as(?[]const u8, null), try store.get(.b, .beta, "theme"));

    try store.set(.a, .alpha, "theme", "midnight");
    try std.testing.expectEqualStrings("midnight", (try store.get(.a, .alpha, "theme")).?);
    try std.testing.expectEqual(@as(usize, 1), store.count(.a, .alpha));

    try std.testing.expect(try store.remove(.a, .alpha, "theme"));
    try std.testing.expect(!(try store.remove(.a, .alpha, "theme")));
    try std.testing.expectEqual(@as(usize, 0), store.count(.a, .alpha));

    var key_buf: [8]u8 = undefined;
    for (0..max_storage_entries) |i| {
        const key = std.fmt.bufPrint(&key_buf, "k{d}", .{i}) catch unreachable;
        try store.set(.a, .alpha, key, "v");
    }
    try std.testing.expectError(error.StorageFull, store.set(.a, .alpha, "overflow", "v"));
    try std.testing.expectError(error.InvalidStorageKey, store.set(.a, .alpha, "bad key", "v"));
    try std.testing.expectError(error.InvalidStorageValue, store.set(.a, .alpha, "ok", ""));
}
