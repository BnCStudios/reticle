//! `Page.navigate`. When the host has to load the document, the client gets its answer once the
//! document is there or `BrowserEngine.failNavigation` says that there is none.

const std = @import("std");
const devtools_mod = @import("devtools");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const EngineState = @import("../engine/state.zig").EngineState;
const isFragmentChange = @import("../engine/fragment.zig").isFragmentChange;
const frames = @import("frames.zig");
const notes = @import("notes.zig");
const page = @import("page.zig");
const Request = @import("request.zig").Request;

const json_rpc = devtools_mod.json_rpc;

pub const Navigation = struct {
    waiting: ?Waiting = null,

    const Waiting = struct { id: ?i64 };
};

pub fn navigate(it: Request) ![]u8 {
    const st = it.engine.state;
    const url = it.string("url") orelse return it.invalid("url: a string is required");
    if (it.string("frameId")) |frame| if (!std.mem.eql(u8, frame, st.devtools.frame_id)) return it.refuse("No frame with given id found");
    it.engine.checkUrlAllowed(url) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.SsrfBlocked => it.refuse("Navigation blocked by SSRF policy"),
        error.InvalidUrl => it.refuse("Cannot navigate to invalid URL"),
    };

    if (isFragmentChange(st.current_url, url)) {
        try it.engine.navigateFragment(url, false);
        return it.answer(.{ .frameId = st.devtools.frame_id, .isDownload = false });
    }
    // Only one can wait, as only one document can come.
    try fail(it.engine, "net::ERR_ABORTED");
    const is_here = it.engine.navigateToRoute(url) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else it.refuse(@errorName(err));
    if (is_here) return it.answer(committed(it.engine));

    try it.engine.noteUnloadedNavigation(.GET, url, "", null);
    const later = try it.allocator.dupe(u8, "");
    st.devtools.navigation.waiting = .{ .id = it.id };
    return later;
}

const Committed = struct { frameId: []const u8, loaderId: page.LoaderId, isDownload: bool = false };

fn committed(engine: *BrowserEngine) Committed {
    const devtools = engine.state.devtools;
    return .{ .frameId = devtools.frame_id, .loaderId = .{ .number = devtools.loader_seq } };
}

/// The document is there.
pub fn commit(engine: *BrowserEngine) !void {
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
    const it: Request = .{ .engine = engine, .allocator = devtools.allocator, .id = waiting.id, .params = null };
    const text = try it.answer(result);
    errdefer devtools.allocator.free(text);
    try devtools.events.pushAnswer(text);
    devtools.navigation.waiting = null;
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
