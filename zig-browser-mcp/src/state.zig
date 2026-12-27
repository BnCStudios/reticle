//! What the tools share: tabs, time, and how they name things and fail.

const std = @import("std");
const turret = @import("turret");
const host_mod = @import("host");
const engine_mod = @import("engine");
const Options = @import("server.zig").Options;
const Waits = @import("waits.zig").Waits;

const Allocator = std.mem.Allocator;
const BrowserEngine = engine_mod.BrowserEngine;
const Call = turret.registry.Call;

/// Longest address and title that a tool returns, in bytes.
const max_url = 2048;
const max_title = 300;
/// How long a page may go on after an action, unless the script says otherwise.
pub const default_settle_ms = 5_000;
pub const default_load_ms = 30_000;

pub const Tab = struct {
    /// Never used again, so what a script knows about a closed tab fits no other one.
    id: u32,
    page: *host_mod.Page,

    pub fn engine(tab: Tab) *BrowserEngine {
        return &tab.page.engine;
    }
};

/// Where a tab is. What most tools return.
pub const Place = struct {
    tab: u32,
    url: []const u8,
    title: []const u8,
    /// Of the answer that the document came with.
    status: u16,
    /// False when the page was still busy when the time was over. `nav.wait({})` goes on waiting.
    settled: bool,
};

/// Names what `page.observe` saw: which tab, document and revision.
pub const At = struct {
    tab: u32,
    document: u64,
    revision: u64,

    pub fn of(tab: Tab) !At {
        return .{ .tab = tab.id, .document = tab.engine().documentId(), .revision = try tab.engine().documentRevision() };
    }

    pub fn format(at: At, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print("{d}.{d}.{d}", .{ at.tab, at.document, at.revision });
    }

    pub fn parse(text: []const u8) ?At {
        var parts = std.mem.splitScalar(u8, text, '.');
        const at: At = .{
            .tab = std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null,
            .document = std.fmt.parseInt(u64, parts.next() orelse return null, 10) catch return null,
            .revision = std.fmt.parseInt(u64, parts.next() orelse return null, 10) catch return null,
        };
        return if (parts.next() == null) at else null;
    }
};

pub const State = struct {
    gpa: Allocator,
    host: *host_mod.Host,
    options: Options,
    context: host_mod.Context,
    tabs: std.ArrayList(Tab) = .empty,
    current: u32 = 0,
    next_tab: u32 = 1,
    waits: Waits = .{},
    /// The cookies that `cookies.list` returned last.
    secrets: turret.registry.Secrets,
    blobs: turret.blobs.Blobs,
    /// When the request has to be over.
    end_ms: u64 = 0,

    pub fn init(host: *host_mod.Host, options: Options) State {
        const gpa = host.gpa;
        return .{ .gpa = gpa, .host = host, .options = options, .context = .init(gpa), .secrets = .init(gpa), .blobs = .{ .gpa = gpa } };
    }

    pub fn deinit(st: *State) void {
        for (st.tabs.items) |tab| tab.page.destroy();
        st.tabs.deinit(st.gpa);
        st.waits.deinit(st.gpa);
        st.blobs.deinit();
        st.secrets.deinit();
        st.context.deinit();
        st.* = undefined;
    }

    pub fn beginRequest(st: *State) void {
        st.end_ms = st.nowMs() +| st.options.request_ms;
    }

    pub fn nowMs(st: *const State) u64 {
        return std.math.lossyCast(u64, std.Io.Clock.awake.now(st.host.io).toMilliseconds());
    }

    pub fn leftMs(st: *const State) u64 {
        return st.end_ms -| st.nowMs();
    }

    pub fn find(st: *const State, id: u32) ?Tab {
        for (st.tabs.items) |tab| if (tab.id == id) return tab;
        return null;
    }

    pub fn close(st: *State, id: u32) void {
        for (st.tabs.items, 0..) |tab, i| if (tab.id == id) {
            _ = st.tabs.orderedRemove(i);
            tab.page.destroy();
            if (st.current != id) return;
            st.current = if (st.tabs.items.len == 0) 0 else st.tabs.items[@min(i, st.tabs.items.len - 1)].id;
            return;
        };
    }
};

pub fn stateOf(call: *Call) *State {
    return call.context(State);
}

pub fn currentTab(call: *Call) !Tab {
    const st = stateOf(call);
    return st.find(st.current) orelse call.raise(error.NoTab, "no tab is open; use tabs.open", .{});
}

/// As much of `wanted_ms` as the request has left.
pub fn timeFor(call: *Call, wanted_ms: u32) !u64 {
    const left = stateOf(call).leftMs();
    if (left == 0) return call.raise(error.OutOfTime, "this script has waited as long as one request may; return, and go on in another script", .{});
    return @min(wanted_ms, left);
}

pub fn placeOf(arena: Allocator, tab: Tab, settled: bool) !Place {
    const title = try tab.engine().titleAlloc(arena);
    return .{
        .tab = tab.id,
        .url = clip(tab.engine().currentUrl(), max_url),
        .title = clip(title, max_title),
        .status = tab.page.status,
        .settled = settled,
    };
}

/// The start of `text` without half a character at its end.
pub fn clip(text: []const u8, max: usize) []const u8 {
    if (text.len <= max) return text;
    return text[0..charStart(text, max)];
}

/// The start of the character that is at `index`, or the end of the text.
pub fn charStart(text: []const u8, index: usize) usize {
    if (index >= text.len) return text.len;
    var at = index;
    while (at > 0 and text[at] & 0xC0 == 0x80) at -= 1;
    return at;
}

/// Fails for a page that did not load. The name of the error says enough, and none of it is from the page.
pub fn loadFailed(call: *Call, err: anyerror) anyerror {
    if (err == error.OutOfMemory or err == error.Canceled) return err;
    return call.raise(err, "the page did not load: {s}", .{@errorName(err)});
}

test clip {
    const testing = std.testing;
    try testing.expectEqualStrings("a", clip("a\u{e9}b", 2));
    try testing.expectEqualStrings("a\u{e9}", clip("a\u{e9}b", 3));
    try testing.expectEqualStrings("ab", clip("ab", 2));
    // Bytes that are no text do not move the end before the start.
    try testing.expectEqualStrings("", clip("\x80\x80\x80", 2));
}

test At {
    const testing = std.testing;
    const at: At = .{ .tab = 2, .document = 5, .revision = 70 };
    try testing.expectFmt("2.5.70", "{f}", .{at});
    try testing.expectEqual(at, At.parse("2.5.70").?);
    for ([_][]const u8{ "", "2.5", "2.5.70.1", "2.5.-1", "2.5.x", "99999999999.5.7" }) |text| try testing.expectEqual(null, At.parse(text));
}
