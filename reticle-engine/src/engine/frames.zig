//! What the frames of a document show: HTML, "process the iframe attributes" and "navigate".
//!
//! An `<iframe>` gets an empty document as soon as it is in a document with a window, and then asks for
//! the one that it names. The request is one of the document that has the frame, whose `load` event
//! waits for it and for all that the frame loads. Each document has a window of its own, see
//! `windows.zig`. A frame that is taken out of its document is gone, also if it comes back.
//!
//! A document that did not come, or that does not let the frame show it, leaves an empty one there that
//! no other document has the origin of. What scripts see of a document of another origin is in
//! `bridge/cross_origin.zig`.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const html_mod = @import("html");
const net_mod = @import("net");
const storage_mod = @import("storage");
const bridge_frames = @import("../bridge/frames.zig");
const cross_origin = @import("../bridge/cross_origin.zig");
const Bridge = @import("../bridge.zig").Bridge;
const parse_cost = @import("../bridge/content.zig").parse_cost;
const contexts_mod = @import("../devtools/contexts.zig");
const new_document_mod = @import("../devtools/new_document.zig");
const devtools_frames = @import("../devtools/frames.zig");
const devtools_navigation = @import("../devtools/navigation.zig");
const lifecycle = @import("../devtools/lifecycle.zig");
const engine_mod = @import("../engine.zig");
const Asker = @import("askers.zig").Asker;
const csp_mod = @import("csp.zig");
const frame_policies = @import("frame_policies.zig");
const data_url = @import("data_url.zig");
const files_mod = @import("files.zig");
const isFragmentChange = @import("fragment.zig").isFragmentChange;
const loads_mod = @import("loads.zig");
const windows_mod = @import("windows.zig");
const SentForm = @import("sent_form.zig").SentForm;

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

const Source = enum(usize) { address, markup, blank, nothing };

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

    if (st.dom.getAttribute(id, "srcdoc")) |markup| return showMarkup(self, id, markup);
    // Scripts in addresses are not supported. Running one would not take the document away.
    if (!is_inserted and isScript(st.dom.getAttribute(id, "src") orelse "")) return;
    const address = try addressOf(self, id);
    defer if (address) |url| st.allocator.free(url);
    if (address) |url| return ask(self, id, url, null, null);
    if (is_inserted) {
        if (frame.window) |window| {
            try devtools_frames.noteCommitted(.of(window), if (isScript(st.dom.getAttribute(id, "src") orelse "")) .initial else .navigated);
            var own = engineOf(window);
            try new_document_mod.run(&own);
            if (window.dom.is_closed) return;
            for ([_]lifecycle.Step{ .DOMContentLoaded, .load }) |step| try lifecycle.reach(&engineOf(window), step);
        }
        return self.fireAt(id, .load);
    }
    try showLater(self, id, .blank, null);
}

/// Where the document is to come from. Null for the empty one.
fn addressOf(self: *BrowserEngine, id: NodeId) !?[]u8 {
    const st = self.state;
    const raw = st.dom.getAttribute(id, "src") orelse return null;
    if (std.mem.trim(u8, raw, " \t\r\n\x0c").len == 0) return null;
    const url = try self.resolveUrl(raw) orelse return null;
    if (isBlank(url) or isScript(url) or isInItself(self, url)) {
        st.allocator.free(url);
        return null;
    }
    return url;
}

fn isScript(url: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(std.mem.trimStart(u8, url, &std.ascii.whitespace), "javascript:");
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

/// Lets the frame of an element in the document of `self` show what is at `url` from now on. `from`
/// and `asker` are as for `ask`.
pub fn go(self: *BrowserEngine, id: NodeId, url: []const u8, from: ?[]const u8, asker: ?*const EngineState) !void {
    dropLoad(self, id);
    if (isBlank(url)) try showLater(self, id, if (from == null) .blank else .nothing, asker) else try ask(self, id, url, from, asker);
}

/// The same for a form, which this takes.
fn send(self: *BrowserEngine, id: NodeId, sent: *SentForm) !void {
    errdefer sent.destroy();
    const st = self.state;
    dropLoad(self, id);
    if (!isBlank(sent.url)) return askWith(self, id, sent.url, null, null, sent);
    const is_own = sent.document == st.current_doc_id or st.current_origin.isSameOrigin(&sent.origin);
    bridge_frames.of(&st.bridge, id).?.is_waiting = true;
    try files_mod.keepOpen(self, .{ .kind = .frame, .node = id, .url = "about:blank", .rules = null, .content = "", .form = sent, .tag = @backingInt(if (is_own) Source.blank else Source.nothing), .finish = show });
}

/// The document again that the frame shows now, which is that of `window`.
fn showAgain(self: *BrowserEngine, id: NodeId, window: *const EngineState) !void {
    const frame = bridge_frames.of(&self.state.bridge, id).?;
    // The one that comes first is still on its way.
    if (frame.is_initial and frame.is_waiting) return;
    if (std.mem.startsWith(u8, window.current_url, "about:srcdoc")) if (self.state.dom.getAttribute(id, "srcdoc")) |markup| {
        dropLoad(self, id);
        return showMarkup(self, id, markup);
    };
    // Without a server it keeps the policies that it has, whoever sent the frame there.
    return go(self, id, window.current_url, null, window);
}

fn showMarkup(self: *BrowserEngine, id: NodeId, markup: []const u8) !void {
    bridge_frames.of(&self.state.bridge, id).?.is_waiting = true;
    return files_mod.keepOpen(self, .{ .kind = .frame, .node = id, .url = "about:srcdoc", .rules = null, .content = markup, .tag = @backingInt(Source.markup), .finish = show });
}

/// Asks for the document at `url`, unless the policies of this one are against it. `from` is the address
/// of the document that wants it there, if that is of another origin than this one. `asker` is that
/// document in any case, or null for this one: what comes from no server is made of it.
fn ask(self: *BrowserEngine, id: NodeId, url: []const u8, from: ?[]const u8, asker: ?*const EngineState) !void {
    return askWith(self, id, url, from, asker, null);
}

/// The request takes `form` unless this fails. A form says itself who asks.
fn askWith(self: *BrowserEngine, id: NodeId, url: []const u8, from: ?[]const u8, asker: ?*const EngineState, form: ?*SentForm) !void {
    const st = self.state;
    const rules = self.rulesFor(.frame_src, null);
    const is_allowed = try self.allowsRequest(rules, url, null);
    if (!is_allowed) st.console.push(.err, "csp blocked frame") catch {};
    bridge_frames.of(&st.bridge, id).?.is_waiting = true;
    try files_mod.keepOpen(self, .{ .kind = .frame, .node = id, .url = if (is_allowed) url else "", .rules = rules, .from = from, .asker = if (data_url.isDataUrl(url)) asker else null, .form = form, .tag = @backingInt(Source.address), .finish = show });
}

fn showLater(self: *BrowserEngine, id: NodeId, source: Source, asker: ?*const EngineState) !void {
    bridge_frames.of(&self.state.bridge, id).?.is_waiting = true;
    try files_mod.keepOpen(self, .{ .kind = .frame, .node = id, .url = "about:blank", .rules = null, .content = "", .asker = asker, .tag = @backingInt(source), .finish = show });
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
        .object = try cross_origin.newView(bridge, dom_runtime_mod.none),
        .in_shadow = st.dom.getRootNode(id, .{}) != st.dom.root,
    });
    errdefer remove(bridge, bridge.frames.items.len - 1) catch {};
    _ = try open(self, id, .{ .url = "about:blank", .markup = "", .kind = .made, .is_loading = false }, number, null);
    try bridge_frames.noteCount(bridge, before);
    try devtools_frames.noteAttached(st, number);
    return true;
}

const Content = struct {
    url: []const u8,
    markup: []const u8,
    kind: enum {
        /// Of what the document around has. It has the origin and the policies of that.
        made,
        /// Of a server, which says what its policies are.
        fetched,
        /// In the address itself. It has the policies of the document around but not its origin.
        local,
        /// The document did not come or may not be shown.
        nothing,
    },
    type: dom_runtime_mod.documents.Type = .html,
    is_srcdoc: bool = false,
    /// What the markup was read from. Null for that of the document around it.
    encoding: ?net_mod.charset.Encoding = null,
    csp_header: ?[]const u8 = null,
    is_loading: bool = true,

    const nothing: Content = .{ .url = "about:blank", .markup = "", .kind = .nothing };
};

/// Under which origin a third party keeps its data: apart for each site that has it in its pages, as in
/// Chrome. No address leads to such an origin.
fn partitionOf(page: *const Bridge, own: *const storage_mod.Origin, allocator: std.mem.Allocator) !storage_mod.Origin {
    const around = page.current_origin;
    const site = if (around.is_opaque) "" else storage_mod.origin.registrableDomain(around.host) orelse around.host;
    const host = try std.fmt.allocPrint(allocator, "{s}^{s}^{s}", .{ own.host, around.scheme, site });
    errdefer allocator.free(host);
    return .{ .is_opaque = false, .scheme = try allocator.dupe(u8, own.scheme), .host = host, .port = own.port };
}

/// Lets the frame of an element have a document of `content`, whose scripts have yet to run. Null when
/// there is no room for it: then the frame shows nothing. Clients of DevTools know it as `loader`.
/// What `content` has of the document around it has of `asker` instead, if there is one.
fn open(self: *BrowserEngine, id: NodeId, content: Content, loader: u64, asker: ?*Asker) !?*EngineState {
    const st = self.state;
    const bridge = &st.bridge;
    st.js.inner.noteElements(window_cost + content.markup.len);
    var sandbox = bridge.sandbox;
    if (st.dom.getAttribute(id, "sandbox")) |text| sandbox = sandbox.with(.parse(text));
    if (asker) |by| sandbox = sandbox.with(by.sandbox);
    if (content.csp_header) |header| sandbox = sandbox.with(.ofHeader(header));
    var limits = st.options.limits.dom.htmlLimits();
    limits.scripting = !sandbox.scripts and !st.devtools.overrides.scripts_are_off;
    limits.cannot_change_mode = content.is_srcdoc;
    var parsed: ?html_mod.Document = if (content.type == .html) try html_mod.parse(st.allocator, content.markup, limits) else null;
    defer if (parsed) |*tree| tree.deinit();
    const page = &st.page.dom;
    const expanded = page.expanded_bytes;
    defer st.js.inner.noteElements(parse_cost *| (page.expanded_bytes -| expanded));
    var csp: ?storage_mod.policy.CspList = null;
    errdefer if (csp) |*list| list.deinit();
    if (content.kind == .made or content.kind == .local) {
        if (asker) |by| {
            csp = by.csp;
            by.csp = null;
        } else if (st.csp) |*creator| {
            csp = .init(st.allocator);
            try csp.?.inherit(creator);
        }
    } else if (content.csp_header) |header| if (!st.devtools.overrides.bypasses_csp) {
        csp = .init(st.allocator);
        try csp.?.addHeader(header);
    };
    const base = if (content.kind == .made) try documentBase(self) else null;
    defer if (base) |url| st.allocator.free(url);
    const source = if (content.kind == .fetched) null else if (asker) |by| by.address else st.address();
    const width, const height = sizeOf(self, id);

    var own: storage_mod.Origin = switch (content.kind) {
        .made => try st.current_origin.clone(st.allocator),
        .fetched => try .fromUrl(st.allocator, content.url),
        .local, .nothing => try .initOpaque(st.allocator),
    };
    errdefer own.deinit(st.allocator);
    const is_holders = content.kind == .made and !sandbox.origin;
    // Without an origin it has no site either.
    const is_cross_site = bridge.is_cross_site or !is_holders and (sandbox.origin or !own.isSameSite(st.page.bridge.current_origin));
    if (csp) |*list| if (list.self_origin == null and (sandbox.origin or own.is_opaque)) {
        list.self_origin = if (content.kind == .fetched) try own.clone(st.allocator) else try st.current_origin.clone(st.allocator);
    };
    if (sandbox.origin and !own.is_opaque) {
        const without = try storage_mod.Origin.initOpaque(st.allocator);
        own.deinit(st.allocator);
        own = without;
    }
    const partition: ?storage_mod.Origin = if (is_cross_site and !own.is_opaque) try partitionOf(st.page.bridge.shared.page(), &own, st.allocator) else null;
    const own_csp = csp;
    csp = null;
    const own_origin = own;
    own = .{ .is_opaque = true, .scheme = &.{}, .host = &.{}, .port = 0 };
    const made = windows_mod.makeWindow(st, .{
        .source = if (parsed) |*tree| .{ .html = tree } else .{ .xml = .{ .type = content.type, .text = content.markup } },
        .url = content.url,
        .base_url = base,
        .source_url = source,
        .origin = own_origin,
        .partition = partition,
        .csp = own_csp,
        .width = width,
        .height = height,
    }) catch |err| {
        if (err == error.OutOfMemory) return err;
        st.console.push(.err, "frame blocked: too large") catch {};
        try closeFor(bridge, id);
        return null;
    };
    errdefer windows_mod.close(made);
    const window = &made.bridge;
    window.parent = bridge;
    made.place = .{ .frame = bridge_frames.of(bridge, id).?.number, .loader = loader };
    window.base_url = made.base_url;
    window.origin_number = if (is_holders) bridge.origin_number else made.current_doc_id;
    window.sandbox = sandbox;
    window.encoding = content.encoding orelse bridge.encoding;
    window.is_cross_site = is_cross_site;

    const before = window.enter();
    defer window.leave(before);
    const frame = bridge_frames.of(bridge, id).?;
    const old = frame.window;
    try bridge_frames.setWindow(bridge, frame, window);
    if (old) |known| try leave(known);
    try window.install();
    try csp_mod.takeMetaPolicies(made);
    if (!content.is_loading) {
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
    if (load.is_aborted) {
        frame.is_waiting = false;
        return devtools_navigation.failFrame(st.devtools, frame.number, aborted);
    }
    const source: Source = @fromBackingInt(@intCast(load.tag));
    // The server has no other document for the frame.
    if (source == .address) if (load.response) |*response| if (response.status == 204 or response.status == 205) {
        frame.is_waiting = false;
        return devtools_navigation.failFrame(st.devtools, frame.number, aborted);
    };
    frame.is_initial = false;
    const content = try contentOf(self, load, source);
    defer if (content.kind == .fetched or content.kind == .local) st.allocator.free(content.markup);
    const reason = if (load.response == null) "net::ERR_FAILED" else "net::ERR_BLOCKED_BY_RESPONSE";
    if (content.kind == .nothing and source != .nothing) devtools_navigation.failFrame(st.devtools, frame.number, reason);
    const asker: ?*Asker = if (load.asker) |*by| by else if (load.form) |form| (if (content.kind != .fetched) &form.asker else null) else null;
    if (try open(self, id, content, load.id, asker)) |window| {
        var child: BrowserEngine = .{ .state = window };
        const before = window.bridge.enter();
        defer window.bridge.leave(before);
        if (content.type == .html) try window.writers.keepSource(window.allocator, content.markup);
        defer window.writers.dropSource(window.allocator);
        try devtools_navigation.commitFrame(window);
        try devtools_frames.noteCommitted(window, .navigated);
        return child.runDocument();
    }
    if (bridge_frames.of(&st.bridge, id)) |known| {
        known.is_waiting = false;
        devtools_navigation.failFrame(st.devtools, known.number, reason);
    }
    try self.fireAt(id, .load);
}

/// What there is to show. The caller frees the markup of a document that came from an address.
fn contentOf(self: *BrowserEngine, load: *loads_mod.Load, source: Source) !Content {
    const st = self.state;
    const response = if (load.response) |*known| known else return .nothing;
    switch (source) {
        .nothing => return .nothing,
        .markup => return .{ .url = load.url, .markup = response.body, .kind = .made, .encoding = .utf8, .is_srcdoc = true },
        .blank => return .{ .url = load.url, .markup = response.body, .kind = .made },
        .address => {},
    }
    if (data_url.isDataUrl(response.url)) return readContent(self, response, .local, null);
    const header = response.header("content-security-policy");
    if (!try mayShow(self, response, header)) {
        st.console.push(.err, "frame blocked: its document does not allow it") catch {};
        return .nothing;
    }
    var content = try readContent(self, response, .fetched, header);
    if (std.mem.indexOfScalar(u8, response.url, '#') == null and std.mem.eql(u8, response.url, loads_mod.withoutFragment(load.url))) content.url = load.url;
    return content;
}

fn mayShow(self: *BrowserEngine, response: *const loads_mod.Response, header: ?[]const u8) !bool {
    const allocator = self.state.allocator;
    var origin = storage_mod.Origin.fromUrl(allocator, response.url) catch |err| return if (err == error.OutOfMemory) err else false;
    defer origin.deinit(allocator);
    var policy: storage_mod.policy.CspList = .init(allocator);
    defer policy.deinit();
    // One that cannot be read allows nothing.
    if (header) |text| policy.addHeader(text) catch |err| return if (err == error.OutOfMemory) err else false;
    return frame_policies.allows(&self.state.bridge, response, &policy, &origin);
}

/// The document that came. Where nothing says how to read it, one of the same origin is read as the
/// document around it.
fn readContent(self: *BrowserEngine, response: *const loads_mod.Response, kind: @FieldType(Content, "kind"), csp_header: ?[]const u8) !Content {
    const st = self.state;
    const full = response.header("content-type") orelse "text/html";
    const essence = std.mem.trim(u8, full[0 .. std.mem.indexOfScalar(u8, full, ';') orelse full.len], " \t");
    var content: Content = .{ .url = response.url, .markup = "", .kind = kind, .type = .ofContentType(full), .csp_header = csp_header };
    const is_html = std.ascii.eqlIgnoreCase(essence, "text/html") or content.type != .html;
    if (!is_html and !std.ascii.startsWithIgnoreCase(essence, "text/") and !std.ascii.endsWithIgnoreCase(essence, "json") and !std.ascii.endsWithIgnoreCase(essence, "javascript")) return content;
    const is_own = kind == .fetched and try loads_mod.isOwn(self, response.url);
    const read: net_mod.DocumentText = try .read(st.allocator, response.body, full, if (is_own) st.bridge.encoding else .windows1252);
    content.encoding = read.encoding;
    content.markup = read.text;
    if (is_html) return content;
    defer st.allocator.free(read.text);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(st.allocator);
    try out.appendSlice(st.allocator, "<pre style=\"word-wrap: break-word; white-space: pre-wrap;\">");
    for (read.text) |c| switch (c) {
        '&' => try out.appendSlice(st.allocator, "&amp;"),
        '<' => try out.appendSlice(st.allocator, "&lt;"),
        else => try out.append(st.allocator, c),
    };
    content.markup = try out.toOwnedSlice(st.allocator);
    return content;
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

/// `document.open` was called for the document of `self`, which has the address of the one in `entry` from
/// now on. What its frame was about to show does not come any more.
pub fn noteOpened(self: *BrowserEngine, entry: *Bridge) !void {
    const st = self.state;
    // One of another origin can only have caused the call.
    const by = if (bridge_frames.isSameOrigin(entry, &st.bridge)) entry else &st.bridge;
    const url = loads_mod.withoutFragment(by.current_url.*);
    const own = try st.allocator.dupe(u8, url);
    errdefer st.allocator.free(own);
    // An address such as `about:blank` says nothing of where the document is from.
    const source: ?[]u8 = if (EngineState.of(by).source_url) |known| try st.allocator.dupe(u8, known) else null;
    errdefer if (source) |known| st.allocator.free(known);
    if (st.base_url) |*base| {
        const new = try st.allocator.dupe(u8, url);
        st.allocator.free(base.*);
        base.* = new;
        st.bridge.base_url = new;
    }
    st.allocator.free(st.current_url);
    st.current_url = own;
    if (st.source_url) |known| st.allocator.free(known);
    st.source_url = source;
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

/// The window that shows the document with that number.
fn windowOf(page: *const BrowserEngine, doc_id: u64) ?*const EngineState {
    for (page.state.bridge.shared.bridges.items) |bridge| {
        const st: *const EngineState = .of(bridge);
        if (st.current_doc_id == doc_id and !st.dom.is_closed) return st;
    }
    return null;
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
        var is_taken = false;
        defer if (!is_taken) nav.deinit(self.state.allocator);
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
                if (isScript(to.url)) continue;
                const asker = windowOf(page, to.asker);
                if (asker == null and (data_url.isDataUrl(to.url) or isBlank(to.url))) {
                    self.state.console.push(.err, "navigation stopped: the document that asked for it is gone") catch {};
                    continue;
                }
                try go(&parent, frame.element, to.url, if (to.from) |source| source.url else null, asker);
            },
            .submission => |sent| {
                is_taken = true;
                try send(&parent, frame.element, sent);
            },
            .reload => try showAgain(&parent, frame.element, self.state),
            .traverse => self.state.console.push(.err, "navigation in a frame is not supported") catch {},
        }
    }
}
