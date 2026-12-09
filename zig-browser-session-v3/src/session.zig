const std = @import("std");
const form = @import("live_form");

pub const Page = enum { home, library, checkout, invalid };
const html = std.EnumArray(Page, []const u8).init(.{
    .home = "<main><h1>Home</h1><button>Read now</button><button disabled>Unavailable</button></main>",
    .library = "<main><h1>Library</h1><button>Keep reading</button></main>",
    .checkout = "<main><h1>Checkout</h1><button>Save for later</button></main>",
    .invalid = "<main><button>",
});
const Origin = enum { alpha, beta };

fn origin(page: Page) Origin {
    return switch (page) {
        .home, .library => .alpha,
        .checkout => .beta,
        .invalid => unreachable,
    };
}

const max_storage_entries = 4;
const max_key_bytes = 24;
const max_value_bytes = 64;
const Cell = struct {
    key: [max_key_bytes]u8 = undefined,
    key_len: usize = 0,
    value: [max_value_bytes]u8 = undefined,
    value_len: usize = 0,
};
const Storage = [max_storage_entries]Cell;
const Origins = std.EnumArray(Origin, Storage);

fn validToken(bytes: []const u8, limit: usize) bool {
    if (bytes.len == 0 or bytes.len > limit) return false;
    for (bytes) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '.' and c != '-' and c != '_') return false;
    }
    return true;
}

pub const max_tabs = 4;
pub const max_history = 8;
pub const Token = struct { tab: u32, revision: u64, action: u32 };

const Tab = struct {
    id: u32 = 0,
    revision: u64 = 0,
    history: [max_history]Page = undefined,
    len: usize = 0,
    cursor: usize = 0,
    render: form.Engine = .{},
};

pub const Session = struct {
    sequence: u64 = 0,
    last_id: u32 = 0,
    storage: Origins = Origins.initFill(@splat(.{})),
    tabs: [max_tabs]Tab = @splat(.{}),

    pub fn init(self: *Session) void {
        self.sequence = 0;
        self.last_id = 0;
        self.storage = Origins.initFill(@splat(.{}));
        for (&self.tabs) |*tab| {
            tab.id = 0;
            tab.render = .{};
        }
    }

    fn next(self: *const Session) !u64 {
        return std.math.add(u64, self.sequence, 1) catch error.RevisionExhausted;
    }

    fn load(tab: *Tab, page: Page) !void {
        const bytes = html.get(page);
        @memcpy(tab.render.staging[0..bytes.len], bytes);
        switch (tab.render.load(bytes.len)) {
            .loaded => {},
            .exhausted => return error.RevisionExhausted,
            else => return error.DocumentRejected,
        }
    }

    fn publish(self: *Session, tab: *Tab, rev: u64) void {
        self.sequence = rev;
        tab.revision = rev;
    }

    fn lookup(self: *Session, id: u32) !*Tab {
        if (id == 0) return error.UnknownTab;
        for (&self.tabs) |*tab| if (tab.id == id) return tab;
        return error.UnknownTab;
    }

    pub fn open(self: *Session, page: Page) !u32 {
        const rev = try self.next();
        const id = std.math.add(u32, self.last_id, 1) catch return error.TabIdentityExhausted;
        for (&self.tabs) |*tab| {
            if (tab.id != 0) continue;
            tab.render.rev = 0;
            try load(tab, page);
            tab.id = id;
            tab.history[0] = page;
            tab.len = 1;
            tab.cursor = 0;
            self.last_id = id;
            self.publish(tab, rev);
            return id;
        }
        return error.TooManyTabs;
    }

    pub fn close(self: *Session, id: u32) !void {
        const tab = try self.lookup(id);
        tab.id = 0;
    }

    pub fn navigate(self: *Session, id: u32, page: Page) !void {
        const tab = try self.lookup(id);
        const cursor = tab.cursor + 1;
        if (cursor == tab.history.len) return error.HistoryFull;
        const rev = try self.next();
        try load(tab, page);
        tab.history[cursor] = page;
        tab.cursor = cursor;
        tab.len = cursor + 1;
        self.publish(tab, rev);
    }

    pub const Direction = enum { back, forward };
    pub fn travel(self: *Session, id: u32, direction: Direction) !void {
        const tab = try self.lookup(id);
        const cursor = switch (direction) {
            .back => if (tab.cursor == 0) return error.NoBack else tab.cursor - 1,
            .forward => if (tab.cursor + 1 == tab.len) return error.NoForward else tab.cursor + 1,
        };
        const rev = try self.next();
        try load(tab, tab.history[cursor]);
        tab.cursor = cursor;
        self.publish(tab, rev);
    }

    pub fn act(self: *Session, target: u32, token: Token) !void {
        if (target != token.tab) return error.WrongTab;
        const tab = try self.lookup(target);
        if (token.revision != tab.revision) return error.StaleAction;
        const rev = try self.next();
        switch (tab.render.act(tab.render.rev, token.action)) {
            .applied => self.publish(tab, rev),
            .stale => return error.StaleAction,
            .invalid => return error.InvalidAction,
            .unavailable => return error.UnavailableAction,
        }
    }

    fn bucket(self: *Session, id: u32) !*Storage {
        const tab = try self.lookup(id);
        return self.storage.getPtr(origin(tab.history[tab.cursor]));
    }

    // Only the tab's published page selects the bucket. Callers have no origin
    // override. This store is separate from the displayed/action revision.
    pub fn setStorage(self: *Session, id: u32, key: []const u8, value: []const u8) !void {
        if (!validToken(key, max_key_bytes)) return error.InvalidStorageKey;
        if (!validToken(value, max_value_bytes)) return error.InvalidStorageValue;
        const items = try self.bucket(id);
        var slot: ?*Cell = null;
        for (items) |*cell| {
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

    pub fn getStorage(self: *Session, id: u32, key: []const u8) !?[]const u8 {
        if (!validToken(key, max_key_bytes)) return error.InvalidStorageKey;
        const items = try self.bucket(id);
        for (items) |*cell| {
            if (std.mem.eql(u8, cell.key[0..cell.key_len], key)) return cell.value[0..cell.value_len];
        }
        return null;
    }

    pub const Action = struct { name: []const u8, token: Token, enabled: bool };
    pub const View = struct {
        tab: u32,
        revision: u64,
        page: Page,
        can_back: bool,
        can_forward: bool,
        actions: []const Action,
    };

    // Caller owns the output slots. Action names borrow the active frame and
    // must not outlive an operation mutating the session.
    pub fn view(self: *Session, id: u32, out: []Action) !View {
        const tab = try self.lookup(id);
        var count: usize = 0;
        for (0..tab.render.displayCount()) |i| {
            const node = tab.render.displayNode(i).?;
            const action = node.action orelse continue;
            if (count == out.len) return error.ActionOutputTooSmall;
            out[count] = .{
                .name = node.text,
                .token = .{ .tab = id, .revision = tab.revision, .action = action },
                .enabled = !node.disabled,
            };
            count += 1;
        }
        return .{
            .tab = id,
            .revision = tab.revision,
            .page = tab.history[tab.cursor],
            .can_back = tab.cursor > 0,
            .can_forward = tab.cursor + 1 < tab.len,
            .actions = out[0..count],
        };
    }
};
