//! `Page.navigate`. When the host has to load the document, the client gets its answer once the
//! document is there or `BrowserEngine.failNavigation` says that there is none.

const std = @import("std");
const devtools_mod = @import("devtools");
const devtools_state = @import("../devtools.zig");
const net = @import("net");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const EngineState = @import("../engine/state.zig").EngineState;
const isFragmentChange = @import("../engine/fragment.zig").isFragmentChange;
const engine_frames = @import("../engine/frames.zig");
const frames = @import("frames.zig");
const notes = @import("notes.zig");
const page = @import("page.zig");
const Request = @import("request.zig").Request;

const json_rpc = devtools_mod.json_rpc;

/// `Page.ReferrerPolicy`, as headers have it.
const policies: std.StaticStringMap([]const u8) = .initComptime(.{
    .{ "noReferrer", "no-referrer" },
    .{ "noReferrerWhenDowngrade", "no-referrer-when-downgrade" },
    .{ "origin", "origin" },
    .{ "originWhenCrossOrigin", "origin-when-cross-origin" },
    .{ "sameOrigin", "same-origin" },
    .{ "strictOrigin", "strict-origin" },
    .{ "strictOriginWhenCrossOrigin", "strict-origin-when-cross-origin" },
    .{ "unsafeUrl", "unsafe-url" },
});

pub const Navigation = struct {
    waiting: ?Waiting = null,
    /// Those that wait for the document of a frame.
    frames: std.ArrayList(FrameWaiting) = .empty,

    const Waiting = struct { id: ?i64 };
    const FrameWaiting = struct { id: ?i64, frame: u64 };

    pub fn deinit(self: *Navigation, gpa: std.mem.Allocator) void {
        self.frames.deinit(gpa);
        self.* = undefined;
    }
};

pub fn navigate(it: Request) ![]u8 {
    const st = it.engine.state;
    const url = it.string("url") orelse return it.invalid("url: a string is required");
    it.engine.checkUrlAllowed(url) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.SsrfBlocked => it.refuse("Navigation blocked by SSRF policy"),
        error.InvalidUrl => it.refuse(invalid_url),
    };
    const referrer = it.string("referrer") orelse "";
    if (referrer.len > 0) _ = net.url.Url.parse(referrer) catch return it.invalid("Invalid referrerURL");
    const policy = if (it.string("referrerPolicy")) |name| policies.get(name) orelse return it.invalid("Invalid referrerPolicy") else "";
    if (it.string("frameId")) |frame| if (!std.mem.eql(u8, frame, st.devtools.frame_id)) return navigateFrame(it, frame, url);

    if (isFragmentChange(st.current_url, url)) {
        try it.engine.navigateFragment(url, false);
        return it.answer(.{ .frameId = st.devtools.frame_id, .isDownload = false });
    }
    // Only one can wait, as only one document can come.
    try fail(it.engine, "net::ERR_ABORTED");
    const is_here = it.engine.navigateToRoute(url) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else it.refuse(@errorName(err));
    if (is_here) return it.answer(committed(it.engine));

    const later = try it.allocator.dupe(u8, "");
    errdefer it.allocator.free(later);
    const from = if (referrer.len > 0) try st.allocator.dupe(u8, referrer) else null;
    errdefer if (from) |text| st.allocator.free(text);
    try it.engine.noteUnloadedNavigation(.GET, url, "", null);
    if (from) |text| st.unloaded.?.referrer = .{ .url = text, .policy = policy };
    st.devtools.navigation.waiting = .{ .id = it.id };
    return later;
}

const invalid_url = "Cannot navigate to invalid URL";

/// The frame goes there as if its element said so: the policies of the document around it hold.
fn navigateFrame(it: Request, name: []const u8, raw_url: []const u8) ![]u8 {
    const st = it.engine.state;
    const holder = frames.holderOf(st, name) orelse return it.refuse("No frame with given id found");
    const url = try it.engine.resolveUrl(raw_url) orelse return it.refuse(invalid_url);
    defer st.allocator.free(url);
    if (holder.window) |window| if (isFragmentChange(window.current_url, url)) {
        var own: BrowserEngine = .{ .state = window };
        const before = window.bridge.enter();
        defer window.bridge.leave(before);
        try own.navigateFragment(url, false);
        return it.answer(.{ .frameId = name, .isDownload = false });
    };
    const number = frames.numberIn(st, name).?;
    const waiting = &st.devtools.navigation.frames;
    try waiting.ensureUnusedCapacity(st.devtools.allocator, 1);
    const later = try it.allocator.dupe(u8, "");
    errdefer it.allocator.free(later);
    var parent: BrowserEngine = .{ .state = holder.parent };
    const before = parent.state.bridge.enter();
    defer parent.state.bridge.leave(before);
    try engine_frames.go(&parent, holder.element, url, null, null);
    waiting.appendAssumeCapacity(.{ .id = it.id, .frame = number });
    return later;
}

/// The frame shows the document of `window`.
pub fn commitFrame(window: *EngineState) !void {
    const devtools = window.devtools;
    try answerFrame(devtools, window.place.frame, .{ .frameId = frames.nameOf(devtools, window.place.frame), .loaderId = page.loaderOf(window), .isDownload = false });
}

/// The frame does not get the document that a client wants there. Without memory clients do not hear of it.
pub fn failFrame(devtools: *devtools_state.DevToolsBridge, frame: u64, text: []const u8) void {
    answerFrame(devtools, frame, .{ .frameId = frames.nameOf(devtools, frame), .errorText = text, .isDownload = false }) catch {};
}

fn answerFrame(devtools: *devtools_state.DevToolsBridge, frame: u64, result: anytype) !void {
    const waiting = &devtools.navigation.frames;
    const i = for (waiting.items, 0..) |known, i| {
        if (known.frame == frame) break i;
    } else return;
    try push(devtools, waiting.items[i].id, result);
    _ = waiting.orderedRemove(i);
}

const Committed = struct { frameId: []const u8, loaderId: page.LoaderId, isDownload: bool = false };

fn committed(engine: *BrowserEngine) Committed {
    const devtools = engine.state.devtools;
    return .{ .frameId = devtools.frame_id, .loaderId = .{ .number = devtools.loader_seq } };
}

/// The document is there.
pub fn commit(engine: *BrowserEngine) !void {
    const devtools = engine.state.devtools;
    while (devtools.navigation.frames.items.len > 0) {
        const count = devtools.navigation.frames.items.len;
        failFrame(devtools, devtools.navigation.frames.items[count - 1].frame, "net::ERR_ABORTED");
        if (devtools.navigation.frames.items.len == count) break;
    }
    try answer(engine, committed(engine));
}

/// The host asks a server for the next document, or for where an answer of one has sent it.
pub fn noteAsked(engine: *BrowserEngine, sent: Asked) !void {
    const st = engine.state;
    if (sent.redirect == null or st.devtools.loader_next == null) {
        try endAsked(engine, "net::ERR_ABORTED");
        st.devtools.loader_last += 1;
        st.devtools.loader_next = st.devtools.loader_last;
    }
    try st.devtools.noteSent(st.epoch_s, st.timers.now_ms, .{
        .id = notes.document_request,
        .document_url = sent.url,
        .url = sent.url,
        .method = sent.method,
        .kind = "Document",
        .headers = sent.headers,
        .body = sent.body,
        .redirect = sent.redirect,
    });
}

pub const Asked = struct {
    url: []const u8,
    method: []const u8 = "GET",
    headers: []const notes.NetworkHeader = &.{},
    body: []const u8 = "",
    redirect: ?notes.Redirect = null,
};

/// No document comes of the request that clients know of, if there is one.
fn endAsked(engine: *BrowserEngine, text: []const u8) !void {
    const st = engine.state;
    if (st.devtools.loader_next == null) return;
    try st.devtools.noteNetworkLoadingFailed(st.epoch_s, st.timers.now_ms, notes.document_request, "Document", text, std.mem.eql(u8, text, "net::ERR_ABORTED"));
    st.devtools.loader_next = null;
}

/// The host has given up getting a document. Without memory clients do not hear of it.
pub fn dropAsked(engine: *BrowserEngine) void {
    endAsked(engine, "net::ERR_ABORTED") catch {};
    engine.state.devtools.loader_next = null;
}

/// The page that is there stays. `text` is one of Chrome's names, such as `net::ERR_NAME_NOT_RESOLVED`.
pub fn fail(engine: *BrowserEngine, text: []const u8) !void {
    try endAsked(engine, text);
    try answer(engine, .{ .frameId = engine.state.devtools.frame_id, .errorText = text, .isDownload = false });
}

fn answer(engine: *BrowserEngine, result: anytype) !void {
    const devtools = engine.state.devtools;
    const waiting = devtools.navigation.waiting orelse return;
    try push(devtools, waiting.id, result);
    devtools.navigation.waiting = null;
}

fn push(devtools: *devtools_state.DevToolsBridge, id: ?i64, result: anytype) !void {
    const gpa = devtools.allocator;
    const members = try std.json.Stringify.valueAlloc(gpa, result, .{});
    defer gpa.free(members);
    const text = try json_rpc.formatResponse(gpa, id, members);
    errdefer gpa.free(text);
    try devtools.events.pushAnswer(text);
}

pub const Within = enum { fragment, historyApi };

/// The document has another address now.
pub fn movedWithin(st: *EngineState, how: Within) !void {
    if (!st.devtools.page_enabled) return;
    try st.devtools.events.pushValue("Page.navigatedWithinDocument", .{
        .frameId = frames.nameOf(st.devtools, st.place.frame),
        .url = st.current_url,
        .navigationType = @tagName(how),
    });
}
