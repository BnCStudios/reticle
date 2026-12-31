//! Windows that a page opens. Each is a page of its own with a heap of its own, so what the two have of
//! each other is a number, and `Popups` of the host does what one asks of the other.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const storage_mod = @import("storage");
const Bridge = @import("../bridge.zig").Bridge;
const bridge_frames = @import("../bridge/frames.zig");
const cross_origin = @import("../bridge/cross_origin.zig");
const messages = @import("../bridge/messages.zig");
const devtools_popups = @import("../devtools/popups.zig");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const EngineState = @import("state.zig").EngineState;
const Sandbox = @import("../bridge/sandbox.zig").Sandbox;

/// The windows that the host has for pages. Those that a script can reach share its thread.
pub const Popups = struct {
    ctx: *anyopaque,
    /// The number of a new window, or null when there may be no more of them.
    open: *const fn (ctx: *anyopaque, opening: *const Opening) anyerror!?u64,
    /// The one with this name that the page knows: one that it opened, or its opener.
    find: *const fn (ctx: *anyopaque, name: []const u8) ?u64,
    isOpen: *const fn (ctx: *anyopaque, window: u64) bool,
    /// Nothing happens to a window that is gone. `error.SecurityError` when it may not go there.
    act: *const fn (ctx: *anyopaque, window: u64, act: Act) anyerror!void,
    /// The page wants to close itself.
    close: *const fn (ctx: *anyopaque) anyerror!void,
};

/// Where a window goes. Absolute, and `from` is the address of the document that wants it.
pub const Journey = struct {
    url: []const u8,
    from: []const u8,
    is_opaque: bool = false,
    is_cross_site: bool = false,
    method: dom_runtime_mod.forms.FormMethod = .GET,
    body: []const u8 = "",
    content_type: ?[]const u8 = null,
    /// Whether the server may hear of `from`.
    has_referrer: bool = true,
};

pub const Opening = struct {
    /// `about:blank` for one that stays empty.
    journey: Journey,
    /// Empty for one without a name.
    name: []const u8 = "",
    width: ?u32 = null,
    height: ?u32 = null,
    /// Whether the new window has something of this one.
    has_opener: bool,
    sandbox: Sandbox = .{},
    /// The number of the frame that opens it, for `frameName`.
    frame: u64,
};

pub const Act = union(enum) {
    close,
    /// The window goes there only if `may_go`, or if it was opened by the page that asks.
    go: struct { journey: Journey, may_go: bool },
    message: Letter,
};

/// What `postMessage` sends to a window of another page.
pub const Letter = struct {
    /// Of `message_bytes.write`.
    data: []const u8,
    /// Of the document that sends it, as the event shows it.
    origin: []const u8,
    /// Whose document may have it. Null for any.
    wanted: ?*const storage_mod.Origin,
};

/// Chrome lets a page open a window so long after the user did something in it.
const activation_ms = 5000;

/// The user has done something in the window.
pub fn noteActivation(window: *EngineState) void {
    window.activated_ms = window.timers.nowMs();
}

/// The window whose activation counts for `asker`: its own, or that of a frame in it or of a window
/// around it with the same origin.
pub fn activatedFor(asker: *Bridge) bool {
    for (asker.shared.bridges.items) |used| {
        const st: *EngineState = .of(used);
        const since = st.activated_ms orelse continue;
        if (used.dom.is_closed or st.timers.nowMs() -| since > activation_ms) continue;
        if (isAround(asker, used) or isAround(used, asker) and bridge_frames.isSameOrigin(used, asker)) return true;
    }
    return false;
}

fn isAround(outer: *const Bridge, inner: *const Bridge) bool {
    var around: ?*const Bridge = inner;
    while (around) |known| : (around = known.parent) if (known == outer) return true;
    return false;
}

/// One thing that the user does opens one window.
fn spendActivation(page: *Bridge) void {
    for (page.shared.bridges.items) |window| EngineState.of(window).activated_ms = null;
}

pub const Choice = union(enum) {
    /// One of this page.
    window: *Bridge,
    /// One of another page.
    popup: u64,
    new,
    /// The document may not send that one anywhere.
    refused,
};

/// HTML, "choosing a navigable". Without a host for them no windows are opened.
pub fn choose(own: *Bridge, name: []const u8) Choice {
    if (name.len == 0 or std.ascii.eqlIgnoreCase(name, "_self")) return .{ .window = own };
    const is_odd = std.mem.indexOfAny(u8, name, "\t\r\n") != null and std.mem.indexOfScalar(u8, name, '<') != null;
    const found = if (std.ascii.eqlIgnoreCase(name, "_parent"))
        own.parent orelse own
    else if (std.ascii.eqlIgnoreCase(name, "_top"))
        own.shared.page()
    else if (is_odd or std.ascii.eqlIgnoreCase(name, "_blank"))
        null
    else
        bridge_frames.findNamed(own, name);
    if (found) |window| return if (cross_origin.mayNavigate(own, window)) .{ .window = window } else .refused;
    if (own.sandbox.popups) return .refused;
    const popups = hostOf(own);
    if (popups != null and !is_odd and name[0] != '_') if (popups.?.find(popups.?.ctx, name)) |number| {
        return if (mayAct(own, number)) .{ .popup = number } else .refused;
    };
    return if (popups == null) .{ .window = own } else .new;
}

pub fn hostOf(window: *Bridge) ?*const Popups {
    return if (EngineState.of(window).page.options.popups) |*popups| popups else null;
}

pub const Wanted = struct {
    url: []const u8 = "about:blank",
    name: []const u8 = "",
    /// As the script wrote them.
    features: []const u8 = "",
    width: ?u32 = null,
    height: ?u32 = null,
    has_opener: bool = true,
    has_referrer: bool = true,
    method: dom_runtime_mod.forms.FormMethod = .GET,
    body: []const u8 = "",
    content_type: ?[]const u8 = null,

    fn journey(wanted: *const Wanted, st: *const EngineState) Journey {
        const source = @import("loads.zig").senderOf(st);
        return .{
            .url = wanted.url,
            .from = source.url,
            .is_opaque = source.is_opaque,
            .is_cross_site = source.is_cross_site,
            .method = wanted.method,
            .body = wanted.body,
            .content_type = wanted.content_type,
            .has_referrer = wanted.has_referrer,
        };
    }
};

/// Opens a window for the document of `st`, whose sandbox lets it. Null when there is none. The address
/// is one that `checkUrlAllowed` has let pass.
pub fn open(st: *EngineState, wanted: *const Wanted) !?u64 {
    const own = &st.bridge;
    const popups = hostOf(own) orelse return null;
    if (!activatedFor(own)) {
        st.console.push(.err, "window blocked: the user did nothing that asks for one") catch {};
        return null;
    }
    // Script cannot leave it while it is asked whether it may be left.
    if (st.page.is_asking_to_leave or own.dom.is_closed) return null;
    const number = try popups.open(popups.ctx, &.{
        .journey = wanted.journey(st),
        .name = if (std.ascii.eqlIgnoreCase(wanted.name, "_blank")) "" else wanted.name,
        .width = wanted.width,
        .height = wanted.height,
        .has_opener = wanted.has_opener,
        .sandbox = if (own.sandbox.escaping_popups) own.sandbox else .{},
        .frame = st.place.frame,
    }) orelse {
        st.console.push(.err, "window blocked: there are too many") catch {};
        return null;
    };
    spendActivation(own);
    try devtools_popups.noteOpened(st, wanted);
    return number;
}

/// Sends a window of another page to an address that `checkUrlAllowed` has let pass.
pub fn send(st: *EngineState, window: u64, wanted: *const Wanted) !void {
    const popups = hostOf(&st.bridge) orelse return;
    if (!mayAct(&st.bridge, window)) return error.SecurityError;
    const sandbox = &st.bridge.sandbox;
    try popups.act(popups.ctx, window, .{ .go = .{
        .journey = wanted.journey(st),
        .may_go = !sandbox.navigation or !sandbox.top_navigation,
    } });
}

/// A frame cannot borrow the main document's authority over another window.
pub fn mayAct(own: *Bridge, window: u64) bool {
    if (own.sandbox.popups) return false;
    const page = own.shared.page();
    if (openerOf(page) == window) return own.main() == page;
    return own.main() == page or bridge_frames.isSameOrigin(own, page);
}

/// The same for an address that nothing has checked.
pub fn sendChecked(from: *Bridge, window: u64, url: []const u8) !void {
    var engine: BrowserEngine = .{ .state = .of(from) };
    try engine.checkUrlAllowed(url);
    try send(engine.state, window, &.{ .url = url });
}

/// The window that opened a page, as long as it is there.
pub fn openerOf(window: *Bridge) ?u64 {
    const number = EngineState.of(window).page.options.opener orelse return null;
    const popups = hostOf(window) orelse return null;
    return if (popups.isOpen(popups.ctx, number)) number else null;
}

/// Where the link leads, unless that is its own window. Returns false for that.
pub fn followLink(self: *BrowserEngine, link: dom_runtime_mod.NodeId, href: []const u8) !bool {
    const st = self.state;
    const own = &st.bridge;
    const said = st.dom.getAttribute(link, "target") orelse self.baseTarget() orelse return false;
    if (std.ascii.startsWithIgnoreCase(std.mem.trim(u8, href, " \t\r\n\x0c"), "javascript:")) return false;
    const choice = choose(own, said);
    if (choice == .window and choice.window == own) return false;
    if (choice == .refused) {
        st.console.push(.err, "link blocked: the frame may not go there") catch {};
        return true;
    }
    const url = try self.resolveUrl(href) orelse return true;
    defer st.allocator.free(url);
    if (choice == .window) {
        const window = choice.window;
        try window.host.location_assign.?(window.host.ctx, url, false, own);
        return true;
    }
    try self.checkUrlAllowed(url);
    const relation: Relation = .of(st.dom.getAttribute(link, "rel") orelse "", said);
    const wanted: Wanted = .{ .url = url, .name = said, .has_opener = relation.has_opener, .has_referrer = relation.has_referrer };
    switch (choice) {
        .popup => |number| try send(st, number, &wanted),
        .new => _ = try open(st, &wanted),
        .window, .refused => unreachable,
    }
    return true;
}

/// What a link or a form says about the window that it opens.
pub const Relation = struct {
    has_opener: bool,
    has_referrer: bool,

    pub fn of(rel: []const u8, target: []const u8) Relation {
        var words = std.mem.tokenizeAny(u8, rel, " \t\r\n\x0c");
        var self: Relation = .{ .has_opener = !std.ascii.eqlIgnoreCase(target, "_blank"), .has_referrer = true };
        var is_closed = false;
        while (words.next()) |word| {
            if (std.ascii.eqlIgnoreCase(word, "opener")) self.has_opener = true;
            if (std.ascii.eqlIgnoreCase(word, "noreferrer")) self.has_referrer = false;
            if (std.ascii.eqlIgnoreCase(word, "noopener")) is_closed = true;
        }
        if (is_closed or !self.has_referrer) self.has_opener = false;
        return self;
    }
};

/// The page of the host has a message for this one. `source` is the number of the window that sent it.
pub fn receive(self: *BrowserEngine, source: u64, letter: *const Letter) !void {
    try messages.take(&self.state.bridge, source, letter);
}

test "what a link says about its window" {
    const expectEqual = std.testing.expectEqual;
    try expectEqual(Relation{ .has_opener = false, .has_referrer = true }, Relation.of("", "_BLANK"));
    try expectEqual(Relation{ .has_opener = true, .has_referrer = true }, Relation.of("opener", "_blank"));
    try expectEqual(Relation{ .has_opener = false, .has_referrer = true }, Relation.of("NoOpener opener", "side"));
    try expectEqual(Relation{ .has_opener = false, .has_referrer = false }, Relation.of("opener\tnoreferrer", "side"));
}
