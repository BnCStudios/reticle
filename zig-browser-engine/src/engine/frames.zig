//! What the frames of a document show: HTML, "process the iframe attributes" and "navigate".
//!
//! An `<iframe>` gets an empty document as soon as it is in a document with a window, and then asks for
//! the one that it names. The request is one of the document that has the frame, whose `load` event
//! waits for it and for all that the frame loads. Each document has a window of its own, see
//! `windows.zig`. A frame that is taken out of its document is gone, also if it comes back.
//!
//! Script sees only documents of its own origin that say nothing about who may show them. Of any
//! other the frame shows nothing yet, and its window is closed.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const html_mod = @import("html");
const storage_mod = @import("storage");
const bridge_frames = @import("../bridge/frames.zig");
const Bridge = @import("../bridge.zig").Bridge;
const parse_cost = @import("../bridge/content.zig").parse_cost;
const contexts_mod = @import("../devtools/contexts.zig");
const new_document_mod = @import("../devtools/new_document.zig");
const devtools_frames = @import("../devtools/frames.zig");
const devtools_navigation = @import("../devtools/navigation.zig");
const lifecycle = @import("../devtools/lifecycle.zig");
const engine_mod = @import("../engine.zig");
const csp_mod = @import("csp.zig");
const data_url = @import("data_url.zig");
const files_mod = @import("files.zig");
const isFragmentChange = @import("fragment.zig").isFragmentChange;
const loads_mod = @import("loads.zig");
const windows_mod = @import("windows.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const EngineState = engine_mod.EngineState;
const Frame = bridge_frames.Frame;
const NodeId = dom_runtime_mod.NodeId;

/// More windows than this at once, with those that script still has something of, get no document.
const max_windows = 512;
/// How deep frames can be in each other.
const max_depth = 16;
/// How many windows in each other can show the same address.
const max_same = 2;

/// What a window costs the script that makes it, in elements of a budget.
const window_cost = 20_000;

/// What an iframe that says nothing of a size has.
const default_size = .{ 300, 150 };

const aborted = "net::ERR_ABORTED";

const Source = enum(usize) { address, markup, blank };

fn engineOf(bridge: *Bridge) BrowserEngine {
    return .{ .state = .of(bridge) };
}

/// Closes the frames whose elements are no longer in the document. To be called after each change.
pub fn closeLeft(self: *BrowserEngine) !void {
    const page = &self.state.page.bridge;
    const nodes = page.dom.nodes;
    if (!nodes.is_frame_due) return;
    nodes.is_frame_due = false;
    // One that goes takes those in it along, which changes the list.
    var i: usize = 0;
    while (i < page.shared.bridges.items.len) : (i += 1) {
        const bridge = page.shared.bridges.items[i];
        self.state.js.inner.noteElements(bridge.frames.items.len);
        var k: usize = 0;
        while (k < bridge.frames.items.len) {
            const element = bridge.frames.items[k].element;
            if (!bridge.dom.is_closed and bridge.dom.isConnected(element)) k += 1 else try remove(bridge, k);
        }
    }
}

fn remove(bridge: *Bridge, i: usize) !void {
    const before = bridge_frames.count(bridge);
    var parent = engineOf(bridge);
    dropLoad(&parent, bridge.frames.items[i].element);
    const frame = bridge.frames.orderedRemove(i);
    if (frame.window) |window| {
        try contexts_mod.end(window);
        closeWindow(window);
    }
    if (!bridge.dom.is_closed) {
        try bridge_frames.noteCount(bridge, before);
        try devtools_frames.noteDetached(.of(bridge), frame.number);
    }
}

/// Closes a window and those of all frames in it, however deep these are.
fn closeWindow(window: *Bridge) void {
    window.parent = null;
    windows_mod.close(.of(window));
    for (window.frames.items) |frame| {
        devtools_navigation.failFrame(EngineState.of(window).devtools, frame.number, aborted);
        if (frame.window) |inner| closeWindow(inner);
    }
    window.frames.clearRetainingCapacity();
}

/// Makes the frame of an element show what its attributes say, after it was put into the document or
/// they changed.
pub fn update(self: *BrowserEngine, id: NodeId, is_inserted: bool) !void {
    const st = self.state;
    const bridge = &st.bridge;
    dropLoad(self, id);
    if (is_inserted) for (bridge.frames.items, 0..) |frame, i| if (frame.element == id) {
        try remove(bridge, i);
        break;
    };
    if (!st.dom.isConnected(id) or st.dom.is_closed) return;
    // One that was just put there gets its frame in its turn between the scripts.
    if (bridge_frames.of(bridge, id) == null and (!is_inserted or !try add(self, id))) return;
    const frame = bridge_frames.of(bridge, id).?;

    if (st.dom.getAttribute(id, "srcdoc")) |markup| {
        frame.is_waiting = true;
        return files_mod.keepOpen(self, .{ .kind = .frame, .node = id, .url = "about:srcdoc", .rules = null, .content = markup, .tag = @backingInt(Source.markup), .finish = show });
    }
    const address = try addressOf(self, id);
    defer if (address) |url| st.allocator.free(url);
    if (address) |url| return ask(self, id, url);
    if (is_inserted) {
        if (frame.window) |window| {
            try devtools_frames.noteCommitted(.of(window), if (hasScriptAddress(self, id)) .initial else .navigated);
            var own = engineOf(window);
            try new_document_mod.run(&own);
            if (window.dom.is_closed) return;
            for ([_]lifecycle.Step{ .DOMContentLoaded, .load }) |step| try lifecycle.reach(&engineOf(window), step);
        }
        return self.fireAt(id, .load);
    }
    try showLater(self, id);
}

/// Where the document is to come from. Null for the empty one.
fn addressOf(self: *BrowserEngine, id: NodeId) !?[]u8 {
    const st = self.state;
    const raw = st.dom.getAttribute(id, "src") orelse return null;
    if (std.mem.trim(u8, raw, " \t\r\n\x0c").len == 0) return null;
    const url = try self.resolveUrl(raw) orelse return null;
    if (isBlank(url) or std.ascii.startsWithIgnoreCase(url, "javascript:") or isInItself(self, url)) {
        st.allocator.free(url);
        return null;
    }
    return url;
}

fn hasScriptAddress(self: *BrowserEngine, id: NodeId) bool {
    const raw = self.state.dom.getAttribute(id, "src") orelse return false;
    return std.ascii.startsWithIgnoreCase(std.mem.trim(u8, raw, " \t\r\n\x0c"), "javascript:");
}

fn isBlank(url: []const u8) bool {
    const end = std.mem.indexOfAny(u8, url, "?#") orelse url.len;
    return std.mem.eql(u8, url[0..end], "about:blank");
}

/// Whether enough of the windows around the frame show this address, so that it would not end.
fn isInItself(self: *BrowserEngine, url: []const u8) bool {
    var count: usize = 0;
    var bridge: ?*Bridge = &self.state.bridge;
    while (bridge) |window| : (bridge = window.parent) {
        if (std.mem.eql(u8, loads_mod.withoutFragment(window.current_url.*), loads_mod.withoutFragment(url))) count += 1;
    }
    return count >= max_same;
}

/// What the frame of an element was about to show does not come any more.
fn dropLoad(self: *BrowserEngine, id: NodeId) void {
    files_mod.dropOpen(self, id);
    if (bridge_frames.of(&self.state.bridge, id)) |frame| devtools_navigation.failFrame(self.state.devtools, frame.number, aborted);
}

/// Lets the frame of an element in the document of `self` show what is at `url` from now on.
pub fn go(self: *BrowserEngine, id: NodeId, url: []const u8) !void {
    dropLoad(self, id);
    if (isBlank(url)) try showLater(self, id) else try ask(self, id, url);
}

/// Asks for the document at `url`, unless the policies of this one are against it.
fn ask(self: *BrowserEngine, id: NodeId, url: []const u8) !void {
    const st = self.state;
    const rules = self.rulesFor(.frame_src, null);
    const is_allowed = try self.allowsRequest(rules, url, null);
    if (!is_allowed) st.console.push(.err, "csp blocked frame") catch {};
    bridge_frames.of(&st.bridge, id).?.is_waiting = true;
    try files_mod.keepOpen(self, .{ .kind = .frame, .node = id, .url = if (is_allowed) url else "", .rules = rules, .tag = @backingInt(Source.address), .finish = show });
}

fn showLater(self: *BrowserEngine, id: NodeId) !void {
    bridge_frames.of(&self.state.bridge, id).?.is_waiting = true;
    try files_mod.keepOpen(self, .{ .kind = .frame, .node = id, .url = "about:blank", .rules = null, .content = "", .tag = @backingInt(Source.blank), .finish = show });
}

/// Makes the frame of an element, with an empty document. Returns whether there can be one more.
fn add(self: *BrowserEngine, id: NodeId) !bool {
    const st = self.state;
    const bridge = &st.bridge;
    var depth: usize = 0;
    var around = bridge.parent;
    while (around) |window| : (around = window.parent) depth += 1;
    if (depth >= max_depth or bridge.shared.bridges.items.len >= max_windows) {
        st.console.push(.err, "frame blocked: too many frames") catch {};
        return false;
    }
    const number = st.devtools.nextRequestId();
    const before = bridge_frames.count(bridge);
    try bridge.frames.append(st.allocator, .{
        .number = number,
        .element = id,
        .object = try bridge_frames.newClosed(bridge),
        .in_shadow = st.dom.getRootNode(id, .{}) != st.dom.root,
    });
    errdefer remove(bridge, bridge.frames.items.len - 1) catch {};
    if (!st.dom.hasAttribute(id, "sandbox")) _ = try open(self, id, .{ .url = "about:blank", .markup = "", .source = .blank, .loader = number });
    try bridge_frames.noteCount(bridge, before);
    try devtools_frames.noteAttached(st, number);
    return true;
}

const Content = struct {
    url: []const u8,
    markup: []const u8,
    source: Source,
    type: dom_runtime_mod.documents.Type = .html,
    /// For clients of DevTools.
    loader: u64,
    csp_header: ?[]const u8 = null,
};

/// Lets the frame of an element have a document of `content`, whose scripts have yet to run. Null when
/// there is no room for it: then the frame shows nothing.
fn open(self: *BrowserEngine, id: NodeId, content: Content) !?*EngineState {
    const st = self.state;
    const bridge = &st.bridge;
    st.js.inner.noteElements(window_cost + content.markup.len);
    var parsed: ?html_mod.Document = if (content.type == .html) try html_mod.parse(st.allocator, content.markup, st.options.limits.dom.htmlLimits()) else null;
    defer if (parsed) |*tree| tree.deinit();
    const page = &st.page.dom;
    const expanded = page.expanded_bytes;
    defer st.js.inner.noteElements(parse_cost *| (page.expanded_bytes -| expanded));
    // As a document that is made of the other one is its own.
    const is_own = content.source != .address;
    var csp: ?storage_mod.policy.CspList = null;
    errdefer if (csp) |*list| list.deinit();
    if (is_own) {
        if (st.csp) |*creator| {
            csp = .init(st.allocator);
            try csp.?.inherit(creator);
        }
    } else if (content.csp_header) |header| {
        csp = .init(st.allocator);
        try csp.?.addHeader(header);
    }
    const base = if (is_own) try documentBase(self) else null;
    defer if (base) |url| st.allocator.free(url);
    const origin: storage_mod.Origin = if (is_own) try st.current_origin.clone(st.allocator) else try .fromUrl(st.allocator, content.url);
    const width, const height = sizeOf(self, id);
    const own_csp = csp;
    csp = null;
    const made = windows_mod.makeWindow(st, .{ .source = if (parsed) |*tree| .{ .html = tree } else .{ .xml = .{ .type = content.type, .text = content.markup } }, .url = content.url, .base_url = base, .origin = origin, .csp = own_csp, .width = width, .height = height }) catch |err| {
        if (err == error.OutOfMemory) return err;
        st.console.push(.err, "frame blocked: too large") catch {};
        try closeFor(bridge, id);
        return null;
    };
    errdefer windows_mod.close(made);
    const window = &made.bridge;
    window.parent = bridge;
    made.place = .{ .frame = bridge_frames.of(bridge, id).?.number, .loader = content.loader };
    window.base_url = made.base_url;
    window.origin_number = if (is_own) bridge.origin_number else made.current_doc_id;

    const before = window.enter();
    defer window.leave(before);
    const frame = bridge_frames.of(bridge, id).?;
    const old = frame.window;
    try bridge_frames.setWindow(bridge, frame, window);
    if (old) |known| try leave(known);
    try window.install();
    try csp_mod.takeMetaPolicies(made);
    if (content.source == .blank) {
        window.ready_state = "complete";
        made.dom.meta_changed = false;
    }
    return made;
}

fn documentBase(self: *BrowserEngine) ![]u8 {
    return try self.resolveUrl("") orelse try self.state.allocator.dupe(u8, self.state.current_url);
}

/// From here on the frame of an element shows nothing that script can see.
fn closeFor(bridge: *Bridge, id: NodeId) !void {
    const frame = bridge_frames.of(bridge, id) orelse return;
    const old = frame.window;
    try bridge_frames.setWindow(bridge, frame, null);
    if (old) |known| try leave(known);
}

/// The frame has another document than that of `window`.
fn leave(window: *Bridge) !void {
    try contexts_mod.end(window);
    for (window.frames.items) |*frame| try devtools_frames.noteDetached(.of(window), frame.number);
    closeWindow(window);
}

/// The box is for layout to know. This is enough for a document that nobody sees.
fn sizeOf(self: *BrowserEngine, id: NodeId) [2]u32 {
    var size: [2]u32 = default_size;
    for (&size, [_][]const u8{ "width", "height" }) |*side, name| {
        const text = self.state.dom.getAttribute(id, name) orelse continue;
        const given = std.fmt.parseInt(u32, std.mem.trim(u8, text, " \t\r\n\x0c"), 10) catch continue;
        side.* = std.math.clamp(given, 1, engine_mod.max_viewport_dim);
    }
    return size;
}

/// The document of a frame has come, or it did not.
fn show(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    const st = self.state;
    const id = load.node;
    _ = st.files.open.remove(id);
    const frame = bridge_frames.of(&st.bridge, id) orelse return;
    frame.is_initial = false;
    const source: Source = @fromBackingInt(@intCast(load.tag));
    const content = try contentOf(self, load, source);
    defer if (content) |made| if (source == .address) st.allocator.free(made.markup);
    const made = if (content) |known| try open(self, id, known) else null;
    if (made) |window| {
        var child: BrowserEngine = .{ .state = window };
        const before = window.bridge.enter();
        defer window.bridge.leave(before);
        if (content.?.type == .html) try window.writers.keepSource(window.allocator, content.?.markup);
        defer window.writers.dropSource(window.allocator);
        try devtools_navigation.commitFrame(window);
        try devtools_frames.noteCommitted(window, .navigated);
        return child.runDocument();
    }
    if (content == null) try closeFor(&st.bridge, id);
    if (bridge_frames.of(&st.bridge, id)) |known| {
        known.is_waiting = false;
        devtools_navigation.failFrame(st.devtools, known.number, if (load.response == null) "net::ERR_FAILED" else "net::ERR_BLOCKED_BY_RESPONSE");
    }
    try self.fireAt(id, .load);
}

/// What there is to show, or null for a document that script may not see. The caller frees the markup
/// of one that came from an address.
fn contentOf(self: *BrowserEngine, load: *loads_mod.Load, source: Source) !?Content {
    const st = self.state;
    const response = if (load.response) |*known| known else return null;
    // What it may do is not known here, so script may do nothing with it.
    if (st.dom.hasAttribute(load.node, "sandbox")) return null;
    if (source != .address) return .{ .url = load.url, .markup = response.body, .source = source, .loader = load.id };
    if (data_url.isDataUrl(response.url) or !try loads_mod.isOwn(self, response.url)) return null;
    if (response.header("x-frame-options") != null) return null;
    const policy = response.header("content-security-policy");
    if (policy) |text| if (std.ascii.findIgnoreCase(text, "frame-ancestors") != null or std.ascii.findIgnoreCase(text, "sandbox") != null) return null;
    return .{
        .url = if (std.mem.indexOfScalar(u8, response.url, '#') == null and std.mem.eql(u8, response.url, loads_mod.withoutFragment(load.url))) load.url else response.url,
        .markup = try markupOf(st.allocator, response),
        .source = .address,
        .type = .ofContentType(response.header("content-type")),
        .loader = load.id,
        .csp_header = policy,
    };
}

fn markupOf(allocator: std.mem.Allocator, response: *const loads_mod.Response) ![]u8 {
    const full = response.header("content-type") orelse "text/html";
    const kind = std.mem.trim(u8, full[0 .. std.mem.indexOfScalar(u8, full, ';') orelse full.len], " \t");
    if (std.ascii.eqlIgnoreCase(kind, "text/html") or dom_runtime_mod.documents.Type.ofContentType(full) != .html) return allocator.dupe(u8, response.body);
    if (!std.ascii.startsWithIgnoreCase(kind, "text/") and !std.ascii.endsWithIgnoreCase(kind, "json") and !std.ascii.endsWithIgnoreCase(kind, "javascript")) return allocator.dupe(u8, "");
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, "<pre style=\"word-wrap: break-word; white-space: pre-wrap;\">");
    for (response.body) |c| switch (c) {
        '&' => try out.appendSlice(allocator, "&amp;"),
        '<' => try out.appendSlice(allocator, "&lt;"),
        else => try out.append(allocator, c),
    };
    return out.toOwnedSlice(allocator);
}

/// The document of `self` has loaded with all that is in it. That is for the element of its frame, and
/// for the document around it, to know.
pub fn noteLoaded(self: *BrowserEngine) anyerror!void {
    const window = &self.state.bridge;
    const frame = bridge_frames.holding(window) orelse return;
    var parent = engineOf(window.parent.?);
    frame.is_waiting = false;
    const before = parent.state.bridge.enter();
    defer parent.state.bridge.leave(before);
    parent.fireAt(frame.element, .load) catch |err| try parent.noteScriptFailure("load", err);
    if (!parent.state.js.inner.isRunning()) parent.state.js.drainMicrotasks() catch |err| try parent.noteScriptFailure("promise", err);
    if (!parent.state.dom.is_closed) try parent.finishWhenLoaded();
}

/// `document.open` was called for the document of `self`, which is `url` from now on. What its frame
/// was about to show does not come any more.
pub fn noteOpened(self: *BrowserEngine, url: []const u8) !void {
    const st = self.state;
    const own = try st.allocator.dupe(u8, url);
    errdefer st.allocator.free(own);
    if (st.base_url) |*base| {
        const new = try st.allocator.dupe(u8, url);
        st.allocator.free(base.*);
        base.* = new;
        st.bridge.base_url = new;
    }
    st.allocator.free(st.current_url);
    st.current_url = own;
    const frame = bridge_frames.holding(&st.bridge) orelse return;
    var parent = engineOf(st.bridge.parent.?);
    dropLoad(&parent, frame.element);
    self.dropPendingNavigation();
    frame.is_initial = false;
    // Until the document is closed.
    frame.is_waiting = true;
}

/// Whether a frame of the document still loads.
pub fn isWaiting(self: *const BrowserEngine) bool {
    for (self.state.bridge.frames.items) |frame| if (frame.is_waiting) return true;
    return false;
}

/// Goes where the scripts of frames asked to go. No script may be running.
pub fn flushNavigations(page: *BrowserEngine) !void {
    const bridges = &page.state.bridge.shared.bridges;
    var i: usize = 1;
    while (i < bridges.items.len) : (i += 1) {
        const window = bridges.items[i];
        var self = engineOf(window);
        const nav = self.state.pending_nav orelse continue;
        self.state.pending_nav = null;
        defer nav.deinit(self.state.allocator);
        const frame = bridge_frames.holding(window) orelse continue;
        const before = window.enter();
        defer window.leave(before);
        var parent = engineOf(window.parent.?);
        switch (nav) {
            .location => |to| {
                if (isFragmentChange(self.state.current_url, to.url)) {
                    try self.navigateFragment(to.url, to.replace);
                    continue;
                }
                try go(&parent, frame.element, to.url);
            },
            else => self.state.console.push(.err, "navigation in a frame is not supported") catch {},
        }
    }
}
