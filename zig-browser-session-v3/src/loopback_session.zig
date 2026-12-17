const std = @import("std");
const assert = std.debug.assert;
const form = @import("live_form");
const sluice_client = @import("sluice_client");
const sluice_core_io = @import("sluice_core_io");
const sluice_http_wire = @import("sluice_http_wire");

pub const max_sessions: usize = 4;
pub const max_tabs: usize = 4;
pub const max_history: usize = 8;
pub const max_origins: usize = 8;
pub const max_storage_entries: usize = 4;
pub const max_key_bytes: usize = 24;
pub const max_value_bytes: usize = 64;

pub const max_path_bytes: usize = 256;
pub const max_body_bytes: usize = 16 * 1024;
pub const max_redirects_cap: u8 = 8;
pub const wire_scratch_bytes: usize = 4096;
pub const resp_buf_bytes: usize = sluice_http_wire.header_bytes_max + max_body_bytes;

pub const FetchBounds = struct {
    max_redirects: u8 = 4,
    max_body_bytes: usize = max_body_bytes,
    read_timeout_ms: u32 = 1_500,
    write_timeout_ms: u32 = 1_500,
    total_timeout_ms: u32 = 3_000,
    idle_timeout_ms: u32 = 1_500,

    pub fn assertInvariants(self: *const FetchBounds) void {
        assert(self.max_redirects <= max_redirects_cap);
        assert(self.max_body_bytes > 0 and self.max_body_bytes <= max_body_bytes);
        assert(self.read_timeout_ms > 0);
        assert(self.write_timeout_ms > 0);
        assert(self.total_timeout_ms > 0);
        assert(self.idle_timeout_ms > 0);
    }
};

pub const Token = struct {
    session: u32,
    tab: u32,
    revision: u64,
    action: u32,
};

pub const Direction = enum { back, forward };

const Cell = struct {
    key: [max_key_bytes]u8 = undefined,
    key_len: usize = 0,
    value: [max_value_bytes]u8 = undefined,
    value_len: usize = 0,
};

const OriginBucket = struct {
    port: u16 = 0,
    cells: [max_storage_entries]Cell = @splat(.{}),

    fn reset(self: *OriginBucket) void {
        self.port = 0;
        for (&self.cells) |*cell| {
            cell.key_len = 0;
            cell.value_len = 0;
        }
    }
};

const HistoryEntry = struct {
    origin_port: u16 = 0,
    status: u16 = 0,
    redirects_followed: u8 = 0,
    path_len: usize = 0,
    path: [max_path_bytes]u8 = @splat(0),
    body_len: usize = 0,
    body: [max_body_bytes]u8 = undefined,

    fn pathSlice(self: *const HistoryEntry) []const u8 {
        return self.path[0..self.path_len];
    }

    fn bodySlice(self: *const HistoryEntry) []const u8 {
        return self.body[0..self.body_len];
    }
};

const Tab = struct {
    id: u32 = 0,
    revision: u64 = 0,
    len: usize = 0,
    cursor: usize = 0,
    history: [max_history]HistoryEntry = undefined,
    render: form.Engine = .{},

    fn reset(self: *Tab) void {
        self.id = 0;
        self.revision = 0;
        self.len = 0;
        self.cursor = 0;
        self.render = .{};
    }
};

const FetchScratch = struct {
    wire_scratch: [wire_scratch_bytes]u8 = undefined,
    resp_buf: [resp_buf_bytes]u8 = undefined,
    visited: [max_redirects_cap + 1][max_path_bytes]u8 = undefined,
    visited_lens: [max_redirects_cap + 1]usize = @splat(0),
    body: [max_body_bytes]u8 = undefined,
    final_path: [max_path_bytes]u8 = @splat(0),
    final_path_len: usize = 0,
    body_len: usize = 0,
    final_status: u16 = 0,
    redirects_followed: u8 = 0,
};

fn validToken(bytes: []const u8, limit: usize) bool {
    if (bytes.len == 0 or bytes.len > limit) return false;
    for (bytes) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '.' and c != '-' and c != '_') return false;
    }
    return true;
}

pub fn isValidPath(path: []const u8) bool {
    if (path.len == 0 or path.len > max_path_bytes) return false;
    if (path[0] != '/') return false;
    if (path.len >= 2 and path[1] == '/') return false;
    for (path) |c| {
        if (c <= 0x20 or c >= 0x7f) return false;
    }
    return true;
}

fn isRedirectStatus(status: u16) bool {
    return status == 301 or status == 302 or status == 303 or status == 307 or status == 308;
}

fn isAllowedContentType(header: ?[]const u8) bool {
    const raw = header orelse return false;
    const semi = std.mem.indexOfScalar(u8, raw, ';') orelse raw.len;
    const media_type = std.mem.trim(u8, raw[0..semi], " \t");
    return std.ascii.eqlIgnoreCase(media_type, "text/html");
}

fn isAllowedContentEncoding(header: ?[]const u8) bool {
    const raw = header orelse return true;
    const trimmed = std.mem.trim(u8, raw, " \t");
    return trimmed.len == 0 or std.ascii.eqlIgnoreCase(trimmed, "identity");
}

/// Resolves a redirect `Location` header while strictly enforcing same-origin
/// `http://127.0.0.1:<origin_port>` confinement. Relative paths starting with `/`
/// (not `//`) and absolute same-origin URLs are accepted; cross-origin targets,
/// alternate schemes, protocol-relative URLs, and malformed paths are rejected.
pub fn resolveRedirectLocation(
    origin_port: u16,
    raw_location: []const u8,
    out_buf: *[max_path_bytes]u8,
) !usize {
    assert(origin_port > 0);
    const loc = std.mem.trim(u8, raw_location, " \t");
    if (loc.len == 0) return error.MissingRedirectLocation;

    if (loc[0] == '/') {
        if (loc.len >= 2 and loc[1] == '/') return error.CrossOriginRedirect;
        if (!isValidPath(loc)) return error.InvalidRedirectLocation;
        @memcpy(out_buf[0..loc.len], loc);
        return loc.len;
    }

    var prefix_buf: [32]u8 = undefined;
    const expected_prefix = std.fmt.bufPrint(&prefix_buf, "http://127.0.0.1:{d}", .{origin_port}) catch unreachable;
    if (loc.len >= expected_prefix.len and std.ascii.eqlIgnoreCase(loc[0..expected_prefix.len], expected_prefix)) {
        const rest = loc[expected_prefix.len..];
        if (rest.len == 0) {
            out_buf[0] = '/';
            return 1;
        }
        if (rest[0] == '/') {
            if (!isValidPath(rest)) return error.InvalidRedirectLocation;
            @memcpy(out_buf[0..rest.len], rest);
            return rest.len;
        }
        return error.CrossOriginRedirect;
    }

    if (std.mem.indexOf(u8, loc, "://") != null or std.mem.indexOfScalar(u8, loc, ':') != null) {
        return error.CrossOriginRedirect;
    }
    return error.InvalidRedirectLocation;
}

fn fetchLoopbackDocument(
    io: std.Io,
    origin_port: u16,
    initial_path: []const u8,
    bounds: FetchBounds,
    scratch: *FetchScratch,
) !void {
    bounds.assertInvariants();
    if (origin_port == 0) return error.InvalidPort;
    if (!isValidPath(initial_path)) return error.InvalidPath;

    var current_path: [max_path_bytes]u8 = @splat(0);
    @memcpy(current_path[0..initial_path.len], initial_path);
    var current_path_len: usize = initial_path.len;

    @memcpy(scratch.visited[0][0..initial_path.len], initial_path);
    scratch.visited_lens[0] = initial_path.len;
    var visited_count: usize = 1;

    var host_buf: [32]u8 = undefined;
    const host = std.fmt.bufPrint(&host_buf, "127.0.0.1:{d}", .{origin_port}) catch unreachable;
    const addr: sluice_core_io.Address = .{
        .ip_v4 = .{ 127, 0, 0, 1 },
        .port = origin_port,
    };

    var redirects: u8 = 0;
    while (true) {
        const resp = sluice_client.requestHttp1(
            io,
            addr,
            .{
                .method = .GET,
                .path = current_path[0..current_path_len],
                .host = host,
                .headers = &.{
                    .{ .name = "Accept", .value = "text/html" },
                },
                .ssrf_policy = .{ .allow_loopback = true },
                .enforce_ssrf = true,
                .read_timeout_ms = bounds.read_timeout_ms,
                .write_timeout_ms = bounds.write_timeout_ms,
                .total_timeout_ms = bounds.total_timeout_ms,
                .idle_timeout_ms = bounds.idle_timeout_ms,
                .max_body_bytes = bounds.max_body_bytes,
                .keep_alive = false,
            },
            &scratch.wire_scratch,
            &scratch.resp_buf,
        ) catch |err| switch (err) {
            error.PayloadTooLarge, error.HeadersTooLarge, error.BodyTooLarge => return error.ResponseBodyTooLarge,
            error.Timeout, error.ReadTimeout, error.WriteTimeout, error.IdleTimeout, error.TotalTimeout => return error.NetworkTimeout,
            else => return error.NetworkError,
        };

        if (isRedirectStatus(resp.status)) {
            if (redirects >= bounds.max_redirects) return error.TooManyRedirects;
            const loc = resp.getHeader("location") orelse return error.MissingRedirectLocation;
            var next_path: [max_path_bytes]u8 = @splat(0);
            const next_len = try resolveRedirectLocation(origin_port, loc, &next_path);
            const next_slice = next_path[0..next_len];

            for (0..visited_count) |i| {
                if (std.mem.eql(u8, scratch.visited[i][0..scratch.visited_lens[i]], next_slice)) {
                    return error.RedirectLoop;
                }
            }
            assert(visited_count < scratch.visited.len);
            @memcpy(scratch.visited[visited_count][0..next_len], next_slice);
            scratch.visited_lens[visited_count] = next_len;
            visited_count += 1;

            @memcpy(current_path[0..next_len], next_slice);
            current_path_len = next_len;
            redirects += 1;
            continue;
        }

        if (resp.status != 200) return error.HttpStatusRejected;
        if (!isAllowedContentEncoding(resp.getHeader("content-encoding"))) return error.UnsupportedContentEncoding;
        if (!isAllowedContentType(resp.getHeader("content-type"))) return error.UnsupportedContentType;
        if (resp.body.len == 0) return error.DocumentRejected;
        if (resp.body.len > bounds.max_body_bytes or resp.body.len > max_body_bytes) {
            return error.ResponseBodyTooLarge;
        }

        scratch.final_status = resp.status;
        scratch.redirects_followed = redirects;
        scratch.final_path_len = current_path_len;
        @memcpy(scratch.final_path[0..current_path_len], current_path[0..current_path_len]);
        scratch.body_len = resp.body.len;
        @memcpy(scratch.body[0..resp.body.len], resp.body);
        return;
    }
}

pub const LoopbackSession = struct {
    id: u32 = 0,
    sequence: u64 = 0,
    last_tab_id: u32 = 0,
    origins: [max_origins]OriginBucket = undefined,
    tabs: [max_tabs]Tab = undefined,

    pub fn reset(self: *LoopbackSession, id: u32) void {
        self.id = id;
        self.sequence = 0;
        self.last_tab_id = 0;
        for (&self.origins) |*bucket| bucket.reset();
        for (&self.tabs) |*tab| tab.reset();
    }

    fn nextRevision(self: *const LoopbackSession) !u64 {
        return std.math.add(u64, self.sequence, 1) catch error.RevisionExhausted;
    }

    fn publish(self: *LoopbackSession, tab: *Tab, rev: u64) void {
        assert(rev > self.sequence);
        self.sequence = rev;
        tab.revision = rev;
    }

    fn lookupTab(self: *LoopbackSession, tab_id: u32) !*Tab {
        if (tab_id == 0) return error.UnknownTab;
        for (&self.tabs) |*tab| {
            if (tab.id == tab_id) return tab;
        }
        return error.UnknownTab;
    }

    fn loadIntoTab(tab: *Tab, html_bytes: []const u8) !void {
        if (html_bytes.len == 0 or html_bytes.len > tab.render.staging.len) {
            return error.ResponseBodyTooLarge;
        }
        @memcpy(tab.render.staging[0..html_bytes.len], html_bytes);
        switch (tab.render.load(html_bytes.len)) {
            .loaded => {},
            .exhausted => return error.RevisionExhausted,
            .too_large => return error.ResponseBodyTooLarge,
            .invalid => return error.DocumentRejected,
        }
    }

    fn findOrCreateOriginBucket(self: *LoopbackSession, origin_port: u16) !*OriginBucket {
        assert(origin_port > 0);
        var free_slot: ?*OriginBucket = null;
        for (&self.origins) |*bucket| {
            if (bucket.port == origin_port) return bucket;
            if (bucket.port == 0 and free_slot == null) free_slot = bucket;
        }
        const slot = free_slot orelse return error.TooManyOrigins;
        slot.reset();
        slot.port = origin_port;
        return slot;
    }

    fn findOriginBucket(self: *LoopbackSession, origin_port: u16) ?*OriginBucket {
        assert(origin_port > 0);
        for (&self.origins) |*bucket| {
            if (bucket.port == origin_port) return bucket;
        }
        return null;
    }

    pub const NavResult = struct {
        session: u32,
        tab: u32,
        revision: u64,
        origin_port: u16,
        final_path: []const u8,
        status: u16,
        redirects_followed: u8,
    };

    pub fn open(
        self: *LoopbackSession,
        io: std.Io,
        origin_port: u16,
        path: []const u8,
        bounds: FetchBounds,
        scratch: *FetchScratch,
    ) !NavResult {
        const rev = try self.nextRevision();
        const new_id = std.math.add(u32, self.last_tab_id, 1) catch return error.TabIdentityExhausted;
        var slot: ?*Tab = null;
        for (&self.tabs) |*tab| {
            if (tab.id == 0) {
                slot = tab;
                break;
            }
        }
        const tab = slot orelse return error.TooManyTabs;

        try fetchLoopbackDocument(io, origin_port, path, bounds, scratch);
        tab.render.rev = 0;
        try loadIntoTab(tab, scratch.body[0..scratch.body_len]);

        tab.id = new_id;
        tab.len = 1;
        tab.cursor = 0;
        var entry = &tab.history[0];
        entry.origin_port = origin_port;
        entry.status = scratch.final_status;
        entry.redirects_followed = scratch.redirects_followed;
        entry.path_len = scratch.final_path_len;
        @memcpy(entry.path[0..scratch.final_path_len], scratch.final_path[0..scratch.final_path_len]);
        entry.body_len = scratch.body_len;
        @memcpy(entry.body[0..scratch.body_len], scratch.body[0..scratch.body_len]);

        self.last_tab_id = new_id;
        self.publish(tab, rev);

        return .{
            .session = self.id,
            .tab = tab.id,
            .revision = tab.revision,
            .origin_port = entry.origin_port,
            .final_path = entry.pathSlice(),
            .status = entry.status,
            .redirects_followed = entry.redirects_followed,
        };
    }

    pub fn navigate(
        self: *LoopbackSession,
        io: std.Io,
        tab_id: u32,
        origin_port: u16,
        path: []const u8,
        bounds: FetchBounds,
        scratch: *FetchScratch,
    ) !NavResult {
        const tab = try self.lookupTab(tab_id);
        const next_cursor = tab.cursor + 1;
        if (next_cursor == tab.history.len) return error.HistoryFull;
        const rev = try self.nextRevision();

        try fetchLoopbackDocument(io, origin_port, path, bounds, scratch);
        try loadIntoTab(tab, scratch.body[0..scratch.body_len]);

        var entry = &tab.history[next_cursor];
        entry.origin_port = origin_port;
        entry.status = scratch.final_status;
        entry.redirects_followed = scratch.redirects_followed;
        entry.path_len = scratch.final_path_len;
        @memcpy(entry.path[0..scratch.final_path_len], scratch.final_path[0..scratch.final_path_len]);
        entry.body_len = scratch.body_len;
        @memcpy(entry.body[0..scratch.body_len], scratch.body[0..scratch.body_len]);

        tab.cursor = next_cursor;
        tab.len = next_cursor + 1;
        self.publish(tab, rev);

        return .{
            .session = self.id,
            .tab = tab.id,
            .revision = tab.revision,
            .origin_port = entry.origin_port,
            .final_path = entry.pathSlice(),
            .status = entry.status,
            .redirects_followed = entry.redirects_followed,
        };
    }

    /// Zero-refetch Back/Forward traversal restoring the cached HTML body
    /// from the committed history entry and publishing a fresh revision.
    pub fn travel(self: *LoopbackSession, tab_id: u32, direction: Direction) !NavResult {
        const tab = try self.lookupTab(tab_id);
        const next_cursor = switch (direction) {
            .back => if (tab.cursor == 0) return error.NoBack else tab.cursor - 1,
            .forward => if (tab.cursor + 1 == tab.len) return error.NoForward else tab.cursor + 1,
        };
        const rev = try self.nextRevision();
        const entry = &tab.history[next_cursor];
        try loadIntoTab(tab, entry.bodySlice());
        tab.cursor = next_cursor;
        self.publish(tab, rev);

        return .{
            .session = self.id,
            .tab = tab.id,
            .revision = tab.revision,
            .origin_port = entry.origin_port,
            .final_path = entry.pathSlice(),
            .status = entry.status,
            .redirects_followed = entry.redirects_followed,
        };
    }

    pub fn close(self: *LoopbackSession, tab_id: u32) !void {
        const tab = try self.lookupTab(tab_id);
        tab.id = 0;
    }

    pub fn act(self: *LoopbackSession, target_tab: u32, token: Token) !void {
        if (token.session != self.id) return error.WrongSession;
        if (target_tab != token.tab) return error.WrongTab;
        const tab = try self.lookupTab(target_tab);
        if (token.revision != tab.revision) return error.StaleAction;
        const rev = try self.nextRevision();
        switch (tab.render.act(tab.render.rev, token.action)) {
            .applied => self.publish(tab, rev),
            .stale => return error.StaleAction,
            .invalid => return error.InvalidAction,
            .unavailable => return error.UnavailableAction,
        }
    }

    pub fn setStorage(self: *LoopbackSession, tab_id: u32, key: []const u8, value: []const u8) !void {
        if (!validToken(key, max_key_bytes)) return error.InvalidStorageKey;
        if (!validToken(value, max_value_bytes)) return error.InvalidStorageValue;
        const tab = try self.lookupTab(tab_id);
        const port = tab.history[tab.cursor].origin_port;
        const bucket = try self.findOrCreateOriginBucket(port);

        var slot: ?*Cell = null;
        for (&bucket.cells) |*cell| {
            if (cell.key_len == 0) {
                if (slot == null) slot = cell;
            } else if (std.mem.eql(u8, cell.key[0..cell.key_len], key)) {
                slot = cell;
                break;
            }
        }
        const cell = slot orelse return error.StorageFull;
        @memcpy(cell.key[0..key.len], key);
        @memcpy(cell.value[0..value.len], value);
        cell.key_len = key.len;
        cell.value_len = value.len;
    }

    pub fn getStorage(self: *LoopbackSession, tab_id: u32, key: []const u8) !?[]const u8 {
        if (!validToken(key, max_key_bytes)) return error.InvalidStorageKey;
        const tab = try self.lookupTab(tab_id);
        const port = tab.history[tab.cursor].origin_port;
        const bucket = self.findOriginBucket(port) orelse return null;
        for (&bucket.cells) |*cell| {
            if (cell.key_len > 0 and std.mem.eql(u8, cell.key[0..cell.key_len], key)) {
                return cell.value[0..cell.value_len];
            }
        }
        return null;
    }

    pub const Action = struct {
        name: []const u8,
        token: Token,
        enabled: bool,
    };

    pub const View = struct {
        mode: []const u8 = "live_loopback",
        session: u32,
        tab: u32,
        revision: u64,
        origin_port: u16,
        path: []const u8,
        redirects_followed: u8,
        can_back: bool,
        can_forward: bool,
        actions: []const Action,
    };

    pub fn view(self: *LoopbackSession, tab_id: u32, out: []Action) !View {
        const tab = try self.lookupTab(tab_id);
        const entry = &tab.history[tab.cursor];
        var count: usize = 0;
        for (0..tab.render.displayCount()) |i| {
            const node = tab.render.displayNode(i).?;
            const action = node.action orelse continue;
            if (count == out.len) return error.ActionOutputTooSmall;
            out[count] = .{
                .name = node.text,
                .token = .{
                    .session = self.id,
                    .tab = tab_id,
                    .revision = tab.revision,
                    .action = action,
                },
                .enabled = !node.disabled,
            };
            count += 1;
        }
        return .{
            .session = self.id,
            .tab = tab_id,
            .revision = tab.revision,
            .origin_port = entry.origin_port,
            .path = entry.pathSlice(),
            .redirects_followed = entry.redirects_followed,
            .can_back = tab.cursor > 0,
            .can_forward = tab.cursor + 1 < tab.len,
            .actions = out[0..count],
        };
    }
};

pub const SessionPool = struct {
    last_session_id: u32 = 0,
    active_index: usize = 0,
    bounds: FetchBounds = .{},
    sessions: [max_sessions]LoopbackSession = undefined,
    scratch: FetchScratch = .{},

    pub fn init(self: *SessionPool) void {
        self.last_session_id = 1;
        self.active_index = 0;
        self.bounds = .{};
        for (&self.sessions) |*s| s.reset(0);
        self.sessions[0].reset(1);
    }

    pub fn active(self: *SessionPool) *LoopbackSession {
        assert(self.active_index < max_sessions);
        assert(self.sessions[self.active_index].id != 0);
        return &self.sessions[self.active_index];
    }

    pub fn createSession(self: *SessionPool) !u32 {
        const new_id = std.math.add(u32, self.last_session_id, 1) catch return error.SessionIdentityExhausted;
        for (&self.sessions, 0..) |*s, idx| {
            if (s.id == 0) {
                s.reset(new_id);
                self.last_session_id = new_id;
                self.active_index = idx;
                return new_id;
            }
        }
        return error.TooManySessions;
    }

    pub fn selectSession(self: *SessionPool, session_id: u32) !u32 {
        if (session_id == 0) return error.UnknownSession;
        for (&self.sessions, 0..) |*s, idx| {
            if (s.id == session_id) {
                self.active_index = idx;
                return s.id;
            }
        }
        return error.UnknownSession;
    }
};

test "sluice ssrf policy blocks loopback by default and allows opt-in" {
    const lo: sluice_client.IpAddr = .{ .v4 = .{ 127, 0, 0, 1 } };
    try std.testing.expect(sluice_client.isSsrfBlocked(lo));
    try std.testing.expect(!sluice_client.isSsrfBlockedWithPolicy(lo, .{ .allow_loopback = true }));

    var req_buf: [256]u8 = undefined;
    const encoded = try sluice_http_wire.encodeHttp1Request(.{
        .method = .GET,
        .path = "/home",
        .host = "127.0.0.1:8080",
    }, &req_buf);
    try std.testing.expect(std.mem.startsWith(u8, encoded, "GET /home HTTP/1.1\r\n"));
}

test "redirect location enforces same-origin confinement and path validity" {
    var out: [max_path_bytes]u8 = @splat(0);

    const n1 = try resolveRedirectLocation(8080, "/next?step=2", &out);
    try std.testing.expectEqualStrings("/next?step=2", out[0..n1]);

    const n2 = try resolveRedirectLocation(8080, "http://127.0.0.1:8080/library", &out);
    try std.testing.expectEqualStrings("/library", out[0..n2]);

    const n3 = try resolveRedirectLocation(8080, "http://127.0.0.1:8080", &out);
    try std.testing.expectEqualStrings("/", out[0..n3]);

    try std.testing.expectError(error.CrossOriginRedirect, resolveRedirectLocation(8080, "http://127.0.0.1:9090/other", &out));
    try std.testing.expectError(error.CrossOriginRedirect, resolveRedirectLocation(8080, "https://127.0.0.1:8080/tls", &out));
    try std.testing.expectError(error.CrossOriginRedirect, resolveRedirectLocation(8080, "http://example.com/evil", &out));
    try std.testing.expectError(error.CrossOriginRedirect, resolveRedirectLocation(8080, "//127.0.0.1:9090/proto", &out));
    try std.testing.expectError(error.MissingRedirectLocation, resolveRedirectLocation(8080, "   ", &out));
    try std.testing.expectError(error.InvalidRedirectLocation, resolveRedirectLocation(8080, "/bad path", &out));
}

test "content type and content encoding policy" {
    try std.testing.expect(isAllowedContentType("text/html"));
    try std.testing.expect(isAllowedContentType("text/html; charset=utf-8"));
    try std.testing.expect(isAllowedContentType("TEXT/HTML; charset=UTF-8"));
    try std.testing.expect(!isAllowedContentType("application/json"));
    try std.testing.expect(!isAllowedContentType("text/plain"));
    try std.testing.expect(!isAllowedContentType(null));

    try std.testing.expect(isAllowedContentEncoding(null));
    try std.testing.expect(isAllowedContentEncoding("identity"));
    try std.testing.expect(isAllowedContentEncoding("IDENTITY"));
    try std.testing.expect(!isAllowedContentEncoding("gzip"));
    try std.testing.expect(!isAllowedContentEncoding("br"));
}
