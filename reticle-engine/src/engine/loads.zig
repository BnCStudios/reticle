//! Files that a page names in its markup or through script: asking the host for them, and what
//! follows as a task of its own.
//!
//! `requestLoad` is for whatever an element shows or runs. `BrowserEngine.fireAt` then tells the
//! element. The `load` event of the window waits for every request, as HTML has it. A script that
//! the parser waits for uses `loadNow`.
//!
//! A host that follows redirects asks before each one: `Request.redirects.allows(url)` while `load`
//! runs, `BrowserEngine.allowsRedirect(id, url)` before a `finishLoad`, and
//! `BrowserEngine.allowsNavigationRedirect(url)` for a document. After a `false` it asks no server any
//! more and answers with `failed` or null. An answer from an address that is not allowed is dropped.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const net_mod = @import("net");
const Asker = @import("askers.zig").Asker;
const csp_mod = @import("csp.zig");
const data_url = @import("data_url.zig");
const engine_mod = @import("../engine.zig");
const EngineState = @import("state.zig").EngineState;
const fetch_mod = @import("../fetch.zig");
const devtools_mod = @import("../devtools.zig");
const bridge_frames = @import("../bridge/frames.zig");
const Bridge = @import("../bridge.zig").Bridge;
const frames_mod = @import("frames.zig");
const images_mod = @import("images.zig");
const security_mod = @import("../security.zig");
const storage_mod = @import("storage");
const SentForm = @import("sent_form.zig").SentForm;

const BrowserEngine = engine_mod.BrowserEngine;
const DomEvent = dom_runtime_mod.Event;
const NodeId = dom_runtime_mod.NodeId;
const Place = devtools_mod.Place;
const Rules = csp_mod.Rules;
const none = dom_runtime_mod.none;

/// More than this at once fail.
const max_loads = 1024;

pub const Kind = enum { script, style, image, frame, font, request, other };

/// Whether the page may use a file of another origin only if that says so.
pub const Cors = enum {
    /// It may in any case, as for images and classic scripts without `crossorigin`.
    none,
    anonymous,
    credentials,
};

/// What the engine asks the host for.
pub const Request = struct {
    /// For `BrowserEngine.finishLoad`.
    id: u64,
    kind: Kind,
    /// Absolute, without a fragment.
    url: []const u8,
    /// Nothing else of the page happens before the answer, so it cannot come later.
    is_blocking: bool,
    /// The host sends `Origin` for all but `none`. The engine looks at the answer.
    cors: Cors = .none,
    /// `POST` for a form, which then has a body. As with documents, a redirect can make it `GET`.
    method: dom_runtime_mod.forms.FormMethod = .GET,
    body: []const u8 = "",
    content_type: ?[]const u8 = null,
    /// The document that asks, for `Referer`, `Origin`, cookies and which servers it may reach.
    from: From,
    /// For clients of DevTools.
    place: Place = .{},
    /// Only good while `load` runs.
    redirects: Redirects,
};

/// What a server learns of the document that asks. A document in a frame is not the page.
pub const From = struct {
    /// Its address, or that of the document it was made of.
    url: []const u8,
    /// Whether its origin is not that of the address: servers are told "null".
    is_opaque: bool = false,
    /// Whether it is in a page of another site, so that no server is asked as one of the same site.
    is_cross_site: bool = false,
};

/// What servers learn of a document that asks for something itself.
pub fn senderOf(st: *const EngineState) From {
    return .{
        .url = st.address(),
        // With an address of its own it has the origin of that, unless a sandbox took it.
        .is_opaque = st.bridge.sandbox.origin or st.current_origin.is_opaque and st.source_url != null,
        .is_cross_site = st.bridge.is_cross_site,
    };
}

/// What the host asks before it follows a redirect.
pub const Redirects = struct {
    ctx: *anyopaque,
    decide: *const fn (ctx: *anyopaque, url: []const u8) anyerror!bool,

    /// Whether `url`, which is absolute, may be asked for next.
    pub fn allows(self: Redirects, url: []const u8) !bool {
        return self.decide(self.ctx, url);
    }
};

pub const Answer = struct {
    status: u16 = 200,
    /// Where redirects led, if anywhere. The host has to say so.
    url: ?[]const u8 = null,
    headers: []const fetch_mod.FetchHeader = &.{},
    body: []const u8,
};

pub const Reply = union(enum) {
    /// Copied before the host is asked again.
    answer: Answer,
    /// There is no answer, or the host refuses to look for one.
    failed,
    /// As `failed`, with one of Chrome's names for the reason.
    failed_as: []const u8,
    /// `BrowserEngine.finishLoad` or `failLoad` brings it.
    later,
};

/// How the host gives a page its files. Without one, every request fails.
pub const Loader = struct {
    ctx: ?*anyopaque = null,
    /// Must not call the engine but for `request.redirects`. What the reply points to has to outlive
    /// the call.
    load: *const fn (ctx: ?*anyopaque, request: Request) anyerror!Reply,
};

/// The host's answer.
pub const Response = struct {
    status: u16,
    /// After redirects.
    url: []u8,
    headers: []fetch_mod.OwnedHeader,
    body: []u8,
    /// Whether the page may use it but not know what is in it, as another origin does not share it.
    is_opaque: bool = false,

    pub fn copy(allocator: std.mem.Allocator, asked: []const u8, answer: Answer) !Response {
        const url = try allocator.dupe(u8, answer.url orelse asked);
        errdefer allocator.free(url);
        const body = try allocator.dupe(u8, answer.body);
        errdefer allocator.free(body);
        const headers = try allocator.alloc(fetch_mod.OwnedHeader, answer.headers.len);
        var filled: usize = 0;
        errdefer {
            for (headers[0..filled]) |*made| made.deinit(allocator);
            allocator.free(headers);
        }
        for (answer.headers, headers) |given, *made| {
            const name = try allocator.dupe(u8, given.name);
            errdefer allocator.free(name);
            made.* = .{ .name = name, .value = try allocator.dupe(u8, given.value) };
            filled += 1;
        }
        return .{ .status = answer.status, .url = url, .headers = headers, .body = body };
    }

    pub fn deinit(self: *Response, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.body);
        for (self.headers) |*made| made.deinit(allocator);
        allocator.free(self.headers);
        self.* = undefined;
    }

    pub fn header(self: *const Response, name: []const u8) ?[]const u8 {
        for (self.headers) |known| if (std.ascii.eqlIgnoreCase(known.name, name)) return known.value;
        return null;
    }

    pub fn isOk(self: *const Response) bool {
        return self.status >= 200 and self.status < 300;
    }
};

/// What follows, in a task of its own. `load.response` is null when the request failed; whoever
/// takes it out of `load` has to free it.
pub const Finish = *const fn (self: *BrowserEngine, load: *Load) anyerror!void;

pub const Load = struct {
    id: u64,
    kind: Kind,
    /// Whose file it is. It lives as long as the request.
    node: NodeId,
    url: []u8,
    /// `Wanted.from`
    from: ?[]u8,
    form: ?*SentForm = null,
    /// Whose address and policies a document without a server gets, if not those of the one with the frame.
    asker: ?Asker,
    in_order: bool,
    delays_window: bool,
    is_shared: bool,
    /// Whether the host was asked for it, so that its answer is that for all who wait for the same.
    is_asked: bool = false,
    was_connected: bool = false,
    cors: Cors,
    rules: ?Rules,
    is_foreign: bool = false,
    place: Place,
    tag: usize,
    finish: Finish,
    state: enum { new, asked, answered } = .new,
    response: ?Response = null,
    /// Nothing takes the place of what is there, as for a download.
    is_aborted: bool = false,

    pub fn deinit(self: *Load, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        if (self.from) |url| allocator.free(url);
        if (self.form) |form| form.destroy();
        if (self.asker) |*asker| asker.deinit(allocator);
        if (self.rules) |*rules| rules.deinit(allocator);
        if (self.response) |*response| response.deinit(allocator);
        self.* = undefined;
    }
};

pub const Queue = struct {
    /// In the order of the requests.
    items: std.ArrayList(Load) = .empty,
    /// The document is there but for these.
    is_window_waiting: bool = false,
    /// Recheck completion outside script, after any replacement has been enqueued.
    needs_completion: bool = false,
    images_checked_at: u64 = 0,
    /// What `finish` is running for.
    current: NodeId = none,
    /// `<script>` elements that run, or that the engine comes back to. They are kept like `current`.
    scripts: std.ArrayList(NodeId) = .empty,

    pub fn clear(self: *Queue, allocator: std.mem.Allocator) void {
        for (self.items.items) |*load| load.deinit(allocator);
        self.items.clearRetainingCapacity();
        self.is_window_waiting = false;
        self.needs_completion = false;
        self.images_checked_at = 0;
        self.scripts.clearRetainingCapacity();
    }

    pub fn deinit(self: *Queue, allocator: std.mem.Allocator) void {
        self.clear(allocator);
        self.scripts.deinit(allocator);
        self.items.deinit(allocator);
    }

    fn indexOf(self: *const Queue, id: u64) ?usize {
        for (self.items.items, 0..) |*load, i| if (load.id == id) return i;
        return null;
    }
};

/// Whether the `load` event of the window has to wait.
pub fn isWindowDelayed(self: *const BrowserEngine) bool {
    if (self.state.writers.isOpen(self.state.dom.root)) return true;
    for (self.state.loads.items.items) |*load| if (load.delays_window) return true;
    return frames_mod.isWaiting(self);
}

/// How many requests of the page and its frames are open.
pub fn openLoads(self: *const BrowserEngine) usize {
    var count: usize = 0;
    for (self.state.bridge.shared.bridges.items) |bridge| {
        if (!bridge.dom.is_closed) count += EngineState.of(bridge).loads.items.items.len;
    }
    return count;
}

/// The window that has the request with this number.
fn windowOf(self: *const BrowserEngine, id: u64) ?BrowserEngine {
    for (self.state.bridge.shared.bridges.items) |bridge| {
        const st: *EngineState = .of(bridge);
        if (!st.dom.is_closed and st.loads.indexOf(id) != null) return .{ .state = st };
    }
    return null;
}

/// What working out an address costs a script that needs it, in elements of a budget.
pub const address_cost = 768;

/// `address_cost` with what the length of the texts adds.
pub fn addressCost(base: []const u8, text: []const u8) usize {
    return address_cost +| (base.len +| text.len) / 4;
}

/// The address that `raw` stands for in the document, or null when it is none.
pub fn resolveUrl(self: *BrowserEngine, raw: []const u8) !?[]u8 {
    const st = self.state;
    const text = std.mem.trim(u8, raw, " \t\r\n\x0c");
    var steps: usize = 0;
    const own_base = baseHref(self, &steps);
    if (st.js.inner.isRunning()) st.js.inner.noteElements(steps +| addressCost(own_base orelse "", raw));
    var base = try st.allocator.dupe(u8, st.base_url orelse st.current_url);
    defer st.allocator.free(base);
    if (own_base) |href| {
        if (try resolveAgainst(st.allocator, base, href)) |found| {
            st.allocator.free(base);
            base = found;
        }
    }
    const encoding = st.bridge.encoding;
    if (st.js.inner.isRunning()) st.js.inner.noteElements(encodingCost(text, encoding));
    return resolveIn(st.allocator, base, text, encoding);
}

fn baseHref(self: *BrowserEngine, steps: *usize) ?[]const u8 {
    const doc = &self.state.dom;
    var id = if (doc.get(doc.head_id)) |head| head.first_child else return null;
    while (doc.get(id)) |node| : (id = node.next_sibling) {
        steps.* += 1;
        if (node.kind == .element and dom_runtime_mod.names.isHtml(node) and std.mem.eql(u8, node.tag, "base")) if (doc.getAttribute(id, "href")) |href| return href;
    }
    return null;
}

/// What writing the query of an address in the encoding of a document costs script, in list elements.
/// The first characters are looked for in an index.
pub fn encodingCost(text: []const u8, encoding: net_mod.charset.Encoding) usize {
    return if (net_mod.charset.changesQuery(text, encoding)) 512 * @as(usize, @min(text.len, 64)) +| 2 *| text.len else 0;
}

/// `resolveAgainst` for an address that a document in `encoding` gives.
pub fn resolveIn(allocator: std.mem.Allocator, base: []const u8, text: []const u8, encoding: net_mod.charset.Encoding) !?[]u8 {
    const found = try resolveAgainst(allocator, base, text) orelse return null;
    if (!hasOwnQuery(found[0 .. std.mem.indexOfScalar(u8, found, ':') orelse 0])) return found;
    errdefer allocator.free(found);
    const written = try withEncodedQuery(allocator, text, encoding) orelse return found;
    defer allocator.free(written);
    const better = try resolveAgainst(allocator, base, written);
    allocator.free(found);
    return better;
}

/// Whether the query of an address with this scheme is in the encoding of its document. All others are
/// in UTF-8.
pub fn hasOwnQuery(scheme: []const u8) bool {
    for ([_][]const u8{ "http", "https", "ftp", "file" }) |known| if (std.mem.eql(u8, scheme, known)) return true;
    return false;
}

/// The address `text` with its query as a document in `encoding` sends it. Null when it already is so.
/// The caller frees it.
pub fn withEncodedQuery(allocator: std.mem.Allocator, text: []const u8, encoding: net_mod.charset.Encoding) !?[]u8 {
    const end = std.mem.indexOfScalar(u8, text, '#') orelse text.len;
    const start = 1 + (std.mem.indexOfScalar(u8, text[0..end], '?') orelse return null);
    if (!net_mod.charset.changesQuery(text[start..end], encoding)) return null;
    const query = try allocator.dupe(u8, text[start..end]);
    defer allocator.free(query);
    var len: usize = 0;
    for (query) |c| if (c != '\t' and c != '\r' and c != '\n') {
        query[len] = c;
        len += 1;
    };
    const written = try net_mod.charset.encodeQuery(allocator, query[0..len], encoding);
    defer allocator.free(written);
    return try std.mem.concat(allocator, u8, &.{ text[0..start], written, text[end..] });
}

pub fn resolveAgainst(allocator: std.mem.Allocator, base: []const u8, text: []const u8) !?[]u8 {
    if (data_url.isDataUrl(text)) return try allocator.dupe(u8, text);
    var buf: [net_mod.url.max_url_bytes]u8 = undefined;
    if (net_mod.url.Url.parse(base)) |parsed| {
        if (parsed.resolve(text)) |url| {
            if (url.formatHrefWithFragment(&buf)) |href| return try allocator.dupe(u8, href) else |_| {}
        } else |err| if (err == error.InvalidUrl) return null;
    } else |_| {}
    return try security_mod.resolveUrlAlloc(allocator, base, text);
}

pub fn withoutFragment(url: []const u8) []const u8 {
    return url[0 .. std.mem.indexOfScalar(u8, url, '#') orelse url.len];
}

pub const Wanted = struct {
    kind: Kind,
    /// Whose file it is.
    node: NodeId,
    /// Absolute. The request for an empty one fails without asking the host.
    url: []const u8,
    /// Whether it waits for every earlier request of which this is also true.
    in_order: bool = false,
    /// Whether the `load` event of the window waits for it.
    delays_window: bool = true,
    /// For a picture of the document: `finish` gets it from `images.loaded`, so that the host is asked only
    /// once for what several wait for, whether it comes or not.
    is_shared: bool = false,
    cors: Cors = .none,
    /// What the caller asked the policies of the page by, for the redirects. Null for what the host is
    /// not asked for.
    rules: ?Rules,
    /// The address of a document of another origin that wants the file, if not this one does.
    from: ?[]const u8 = null,
    /// The form that asks. The request takes it once it is made.
    form: ?*SentForm = null,
    /// The document that `Load.asker` is to be of.
    asker: ?*const EngineState = null,
    /// What is already there and only waits for its turn. Then the host is not asked.
    content: ?[]const u8 = null,
    /// For the caller's own use.
    tag: usize = 0,
    finish: Finish,
};

/// Asks for a file. Whether the policies of the page allow it is for the caller to find out.
/// Returns a number for `cancelLoad`.
pub fn requestLoad(self: *BrowserEngine, wanted: Wanted) !u64 {
    const st = self.state;
    const queue = &st.loads;
    try queue.items.ensureUnusedCapacity(st.allocator, 1);
    const id = st.devtools.nextRequestId();
    var response: ?Response = if (wanted.content) |body| try .copy(st.allocator, wanted.url, .{ .body = body }) else null;
    errdefer if (response) |*made| made.deinit(st.allocator);
    const is_asked = response == null and wanted.url.len > 0 and queue.items.items.len < max_loads;
    var rules: ?Rules = if (wanted.rules) |given| try given.copy(st.allocator) else null;
    errdefer if (rules) |*own| own.deinit(st.allocator);
    const from: ?[]u8 = if (wanted.from) |url| try st.allocator.dupe(u8, url) else null;
    errdefer if (from) |url| st.allocator.free(url);
    var asker: ?Asker = if (wanted.asker) |window| try .of(window) else null;
    errdefer if (asker) |*own| own.deinit(st.allocator);
    queue.items.appendAssumeCapacity(.{
        .id = id,
        .kind = wanted.kind,
        .node = wanted.node,
        .url = try st.allocator.dupe(u8, wanted.url),
        .from = from,
        .form = wanted.form,
        .asker = asker,
        .in_order = wanted.in_order,
        .delays_window = wanted.delays_window,
        .is_shared = wanted.is_shared,
        .was_connected = wanted.kind == .image and st.dom.isConnected(wanted.node),
        .cors = wanted.cors,
        .rules = rules,
        .place = if (wanted.kind == .frame) .{ .frame = bridge_frames.of(&st.bridge, wanted.node).?.number, .loader = id } else st.place,
        .tag = wanted.tag,
        .finish = wanted.finish,
        .state = if (is_asked) .new else .answered,
        .response = response,
    });
    return id;
}

/// Nothing follows from the request any more. What `finish` is called for is no longer open.
pub fn cancelLoad(self: *BrowserEngine, id: u64) void {
    const queue = &self.state.loads;
    const i = queue.indexOf(id) orelse return;
    var load = retireLoad(self, i);
    passOn(queue, &load);
    load.deinit(self.state.allocator);
}

/// The answer to a request that nobody wants any more goes to the next one that waits for the same. Before
/// there is an answer, that one asks for itself.
fn passOn(queue: *Queue, load: *Load) void {
    if (!load.is_asked or load.state != .answered) return;
    for (queue.items.items) |*other| {
        if (other.state != .new or !isSamePicture(other, load)) continue;
        other.response = load.response;
        load.response = null;
        other.is_asked = true;
        other.is_foreign = load.is_foreign;
        other.is_aborted = load.is_aborted;
        other.state = .answered;
        return;
    }
}

/// The host has answered `load`, and there is no picture. That also goes for all that wait for it now, but not
/// for what script asks for when it hears of it.
pub fn failWaiting(self: *BrowserEngine, load: *const Load) void {
    if (!load.is_asked) return;
    for (self.state.loads.items.items) |*other| {
        if (other.state != .new or !isSamePicture(other, load)) continue;
        other.is_aborted = load.is_aborted;
        other.state = .answered;
    }
}

fn isSamePicture(a: *const Load, b: *const Load) bool {
    return a.is_shared and b.is_shared and a.cors == b.cors and std.mem.eql(u8, withoutFragment(a.url), withoutFragment(b.url));
}

/// Take the request before invoking any callback. Late answers cannot find it.
/// The page runs finishWindows at the next safe point, even if no answer is due.
pub fn retireLoad(self: *BrowserEngine, index: usize) Load {
    const st = self.state;
    const load = st.loads.items.orderedRemove(index);
    if (load.delays_window and st.loads.is_window_waiting) st.page.loads.needs_completion = true;
    return load;
}

/// A removed image no longer holds up the document. Images created off-tree
/// keep their requests, as do images moved within the document.
pub fn retireRemovedImages(self: *BrowserEngine) !void {
    const st = self.state;
    const queue = &st.loads;
    if (!queue.is_window_waiting or queue.images_checked_at == st.dom.generation) return;
    queue.images_checked_at = st.dom.generation;
    var i = queue.items.items.len;
    while (i > 0) {
        i -= 1;
        const load = &queue.items.items[i];
        if (load.kind != .image or !load.delays_window) continue;
        if (st.dom.isConnected(load.node)) {
            load.was_connected = true;
            continue;
        }
        if (!load.was_connected) continue;
        const id = load.node;
        const image = st.files.images.getPtr(id) orelse continue;
        if (image.load != load.id) continue;
        var removed = retireLoad(self, i);
        passOn(queue, &removed);
        removed.deinit(st.allocator);
        image.deinit(st.allocator);
        _ = st.files.images.swapRemove(id);
        const before = st.bridge.enter();
        defer st.bridge.leave(before);
        try st.bridge.settleDecodes(id, false);
    }
}

/// The file at `url`, or null. For what the parser waits for.
pub fn loadNow(self: *BrowserEngine, kind: Kind, url: []const u8, cors: Cors, rules: ?Rules) !?Response {
    const id = self.state.devtools.nextRequestId();
    return switch (try ask(self, .{ .id = id, .kind = kind, .url = url, .is_blocking = true, .cors = cors, .rules = rules, .place = self.state.place })) {
        .response => |response| response,
        .failed => null,
        // It is too late then.
        .later => {
            try tellFailure(self.state, id, kind, unknown_reason);
            return null;
        },
    };
}

/// The answer to a request that the host answered with `.later`; null when there is none. An answer
/// to a page that has gone is dropped. What follows from it happens in the next tick.
pub fn finishLoad(self: *BrowserEngine, id: u64, answer: ?Answer) !void {
    const window = windowOf(self, id) orelse return;
    const queue = &window.state.loads;
    const load = &queue.items.items[queue.indexOf(id).?];
    if (load.state != .asked) return;
    if (answer) |given| {
        var hops: Hops = .{ .engine = window, .url = load.url, .rules = load.rules, .is_foreign = load.is_foreign, .kind = load.kind, .form = load.form };
        load.response = try admit(&hops, given, load.cors);
    }
    try if (load.response) |*response| tellEnd(window.state, load.id, load.kind, load.place, response) else tellFailure(window.state, load.id, load.kind, unknown_reason);
    load.state = .answered;
}

/// As `finishLoad` without an answer. `text` is one of Chrome's names, such as `net::ERR_CONNECTION_REFUSED`.
pub fn failLoad(self: *BrowserEngine, id: u64, text: []const u8) !void {
    const window = windowOf(self, id) orelse return;
    const queue = &window.state.loads;
    const load = &queue.items.items[queue.indexOf(id).?];
    if (load.state != .asked) return;
    try tellFailure(window.state, load.id, load.kind, text);
    load.is_aborted = std.mem.eql(u8, text, "net::ERR_ABORTED");
    load.state = .answered;
}

/// The host follows a redirect of a request, which may be one that the engine waits for.
pub fn noteLoadRedirect(self: *BrowserEngine, id: u64, kind: Kind, place: Place, from: devtools_mod.Redirect, url: []const u8) !void {
    const st = self.state;
    const document_url = if (kind == .frame) url else for (st.bridge.shared.bridges.items) |bridge| {
        const window: *const EngineState = .of(bridge);
        if (window.place.loader == place.loader) break window.current_url;
    } else st.current_url;
    try st.devtools.noteSent(st.epoch_s, st.timers.now_ms, .{ .id = id, .place = place, .document_url = document_url, .url = url, .kind = typeName(kind), .redirect = from });
}

/// Whether a redirect of a request that the host answered with `.later` may lead to `url`, which is
/// absolute. Not when the request or its page has gone.
pub fn allowsRedirect(self: *BrowserEngine, id: u64, url: []const u8) !bool {
    const window = windowOf(self, id) orelse return false;
    const queue = &window.state.loads;
    const load = &queue.items.items[queue.indexOf(id).?];
    if (load.state != .asked) return false;
    var hops: Hops = .{ .engine = window, .url = load.url, .rules = load.rules, .is_foreign = load.is_foreign, .kind = load.kind, .form = load.form };
    defer load.is_foreign = hops.is_foreign;
    return hops.allows(url);
}

/// The way of a request from one address to the next.
const Hops = struct {
    engine: BrowserEngine,
    /// The first address.
    url: []const u8,
    rules: ?Rules,
    /// Whether any of the addresses belongs to another origin.
    is_foreign: bool,
    kind: Kind,
    form: ?*SentForm,
    /// The last address that the host asked about and may go to.
    allowed: ?[]u8 = null,

    fn deinit(self: *Hops) void {
        if (self.allowed) |url| self.engine.state.allocator.free(url);
        self.* = undefined;
    }

    fn allows(self: *Hops, next: []const u8) !bool {
        // Whether the other server lets the page know where it redirects to is in an answer that only the
        // host sees. So a script that waits gets nothing from there, also where Chrome would go on.
        if (self.kind == .request and self.is_foreign) return false;
        if (self.rules) |rules| if (rules.directive == .connect_src and try isMixed(&self.engine, next)) return false;
        if (!try csp_mod.allowsHop(&self.engine, self.rules, withoutFragment(self.url), next)) return false;
        if (self.form) |form| if (!try form.allowsHop(&self.engine, next)) return false;
        if (!self.is_foreign) self.is_foreign = !try isOwn(&self.engine, next);
        return true;
    }

    fn decide(ctx: *anyopaque, url: []const u8) anyerror!bool {
        const self: *Hops = @ptrCast(@alignCast(ctx));
        if (!try self.allows(url)) return false;
        const allocator = self.engine.state.allocator;
        const own = try allocator.dupe(u8, url);
        if (self.allowed) |before| allocator.free(before);
        self.allowed = own;
        return true;
    }
};

const Asked = union(enum) {
    response: Response,
    failed,
    /// Whether the address belongs to another origin.
    later: bool,
};

/// Null for an answer that the page may not have: from an address that is not allowed, or of another
/// origin that does not share it.
fn admit(hops: *Hops, answer: Answer, cors: Cors) !?Response {
    const self = &hops.engine;
    if (answer.url) |url| {
        if (!std.mem.eql(u8, withoutFragment(url), withoutFragment(hops.allowed orelse hops.url)) and !try hops.allows(url)) return null;
    }
    var response: Response = try .copy(self.state.allocator, hops.url, answer);
    errdefer response.deinit(self.state.allocator);
    if (cors == .none) {
        response.is_opaque = hops.is_foreign;
    } else if (!try isSharedWith(self, &response, cors)) {
        response.deinit(self.state.allocator);
        return null;
    }
    return response;
}

/// Whether what is at `url` belongs to the origin of the page.
pub fn isOwn(self: *BrowserEngine, url: []const u8) !bool {
    if (data_url.isDataUrl(url)) return true;
    var origin = storage_mod.Origin.fromUrl(self.state.allocator, url) catch |err| return if (err == error.OutOfMemory) err else false;
    defer origin.deinit(self.state.allocator);
    return self.state.current_origin.isSameOrigin(&origin);
}

fn isMixed(self: *BrowserEngine, url: []const u8) !bool {
    var origin = storage_mod.Origin.fromUrl(self.state.allocator, url) catch |err| return if (err == error.OutOfMemory) err else true;
    defer origin.deinit(self.state.allocator);
    return security_mod.isMixed(&self.state.current_origin, &origin);
}

/// Whether this page may look at an answer that was asked for with `cors`.
pub fn isSharedWith(self: *BrowserEngine, response: *const Response, cors: Cors) !bool {
    const st = self.state;
    var origin = storage_mod.Origin.fromUrl(st.allocator, response.url) catch |err| return if (err == error.OutOfMemory) err else false;
    defer origin.deinit(st.allocator);
    if (st.current_origin.isSameOrigin(&origin)) return true;
    const decision = try storage_mod.policy.validateActualResponse(st.allocator, .{
        .request_origin = &st.current_origin,
        .target_origin = &origin,
        .method = "GET",
        .credentials = cors == .credentials,
    }, .{
        .allow_origin = response.header("access-control-allow-origin"),
        .allow_credentials = response.header("access-control-allow-credentials"),
    });
    return decision.allowed;
}

/// `url` may have a fragment, which the host does not see.
const Asking = struct { id: u64, kind: Kind, url: []const u8, is_blocking: bool, cors: Cors, rules: ?Rules, place: Place, from: ?[]const u8 = null, form: ?*SentForm = null };

fn ask(self: *BrowserEngine, wanted: Asking) !Asked {
    const st = self.state;
    const url = withoutFragment(wanted.url);
    if (try data_url.decode(st.allocator, wanted.url)) |content| {
        defer st.allocator.free(content.body);
        const headers = [_]fetch_mod.FetchHeader{.{ .name = "content-type", .value = content.media_type }};
        return .{ .response = try .copy(st.allocator, wanted.url, .{ .body = content.body, .headers = &headers }) };
    }
    const loader = st.options.loader orelse return .failed;
    self.checkUrlAllowed(url) catch |err| return if (err == error.OutOfMemory) err else .failed;
    var hops: Hops = .{ .engine = self.*, .url = wanted.url, .rules = wanted.rules, .is_foreign = !try isOwn(self, url), .kind = wanted.kind, .form = wanted.form };
    const method: dom_runtime_mod.forms.FormMethod = if (wanted.form) |form| form.method else .GET;
    const body = if (wanted.form) |form| form.body else "";
    defer hops.deinit();
    try st.devtools.noteSent(st.epoch_s, st.timers.now_ms, .{
        .id = wanted.id,
        .place = wanted.place,
        .document_url = if (wanted.kind == .frame) url else st.current_url,
        .url = url,
        .kind = typeName(wanted.kind),
        .method = @tagName(method),
        .body = body,
    });
    const reply = loader.load(loader.ctx, .{
        .id = wanted.id,
        .kind = wanted.kind,
        .url = url,
        .is_blocking = wanted.is_blocking,
        .cors = wanted.cors,
        .method = method,
        .body = body,
        .content_type = if (wanted.form) |form| form.content_type else null,
        .from = if (wanted.form) |form| .{
            .url = form.from.url,
            .is_opaque = form.from.is_opaque,
            .is_cross_site = form.from.is_cross_site or st.bridge.is_cross_site,
        } else if (wanted.from) |other| .{ .url = other, .is_cross_site = true } else senderOf(st),
        .place = wanted.place,
        .redirects = .{ .ctx = &hops, .decide = Hops.decide },
    }) catch |err| if (err == error.OutOfMemory) return err else .failed;
    var reason: []const u8 = unknown_reason;
    var response: ?Response = switch (reply) {
        .answer => |answer| try admit(&hops, answer, wanted.cors),
        .failed => null,
        .failed_as => |text| failed: {
            reason = text;
            break :failed null;
        },
        .later => return .{ .later = hops.is_foreign },
    };
    errdefer if (response) |*made| made.deinit(st.allocator);
    try if (response) |*made| tellEnd(st, wanted.id, wanted.kind, wanted.place, made) else tellFailure(st, wanted.id, wanted.kind, reason);
    return if (response) |made| .{ .response = made } else .failed;
}

/// What a client that watches the network calls it.
pub fn typeName(kind: Kind) []const u8 {
    return switch (kind) {
        .script => "Script",
        .style => "Stylesheet",
        .image => "Image",
        .request => "XHR",
        .frame => "Document",
        .font => "Font",
        .other => "Other",
    };
}

/// Runs what follows from the first request of the page and its frames that has its answer. Returns
/// whether there was one. The same goes for what the windows are to hear of rejected promises. No script
/// may be running.
pub fn runNextLoad(self: *BrowserEngine) !bool {
    const bridges = &self.state.bridge.shared.bridges;
    // Without a place in the queue it is about promises.
    var first: ?struct { bridge: *Bridge, i: ?usize, id: u64 } = null;
    var k: usize = 0;
    while (k < bridges.items.len) : (k += 1) {
        if (bridges.items[k].dom.is_closed) continue;
        var window: BrowserEngine = .{ .state = .of(bridges.items[k]) };
        if (window.state.bridge.rejections.nextId()) |id| {
            if (first == null or id < first.?.id) first = .{ .bridge = bridges.items[k], .i = null, .id = id };
        }
        for (bridges.items[k].worlds.items) |world| if (world.rejections.nextId()) |id| {
            if (first == null or id < first.?.id) first = .{ .bridge = world, .i = null, .id = id };
        };
        const i = try nextAnswered(&window) orelse continue;
        const id = window.state.loads.items.items[i].id;
        if (first == null or id < first.?.id) first = .{ .bridge = bridges.items[k], .i = i, .id = id };
    }
    const found = first orelse return false;
    var window: BrowserEngine = .{ .state = .of(found.bridge) };
    if (found.i) |i| try runLoad(&window, i) else try runRejections(&window, found.bridge);
    return true;
}

const unknown_reason = "net::ERR_FAILED";

fn tellFailure(st: *EngineState, id: u64, kind: Kind, text: []const u8) !void {
    return st.devtools.noteNetworkLoadingFailed(st.epoch_s, st.timers.now_ms, id, typeName(kind), text, std.mem.eql(u8, text, "net::ERR_ABORTED"));
}

fn tellEnd(st: *EngineState, id: u64, kind: Kind, place: Place, response: *const Response) !void {
    if (st.devtools.network_enabled) {
        const headers = try st.allocator.alloc(fetch_mod.FetchHeader, response.headers.len);
        defer st.allocator.free(headers);
        for (headers, response.headers) |*shown, own| shown.* = .{ .name = own.name, .value = own.value };
        const media_type = response.header("content-type") orelse "";
        try st.devtools.noteNetworkResponseReceived(
            st.epoch_s,
            st.timers.now_ms,
            id,
            response.url,
            response.status,
            @as(std.http.Status, @fromBackingInt(@as(u10, @truncate(response.status)))).phrase() orelse "",
            std.mem.trim(u8, media_type[0 .. std.mem.indexOfScalar(u8, media_type, ';') orelse media_type.len], " \t"),
            headers,
            typeName(kind),
            place,
        );
    }
    st.devtools.keepBody(id, response.header("content-type"), response.body);
    try st.devtools.noteNetworkLoadingFinished(st.epoch_s, st.timers.now_ms, id, response.body.len);
}

/// Asks the host for what is new, and returns the place of the first request that has its answer.
fn nextAnswered(self: *BrowserEngine) !?usize {
    const queue = &self.state.loads;
    var is_held = false;
    var i: usize = 0;
    while (i < queue.items.items.len) : (i += 1) {
        const open = &queue.items.items[i];
        if (open.state == .new and open.is_shared) {
            if (try images_mod.available(self.state, open.cors, open.url) != null) open.state = .answered else if (isAskedFor(queue, open)) continue;
        }
        if (open.state == .new) open.is_asked = true;
        if (open.state == .new) switch (try ask(self, .{ .id = open.id, .kind = open.kind, .url = open.url, .is_blocking = false, .cors = open.cors, .rules = open.rules, .place = open.place, .from = open.from, .form = open.form })) {
            .response => |response| open.* = answered(open.*, response),
            .failed => open.state = .answered,
            .later => |is_foreign| {
                open.is_foreign = is_foreign;
                open.state = .asked;
            },
        };
        if (open.state == .answered and !(open.in_order and is_held)) return i;
        if (open.in_order) is_held = true;
    }
    return null;
}

/// Whether the host still owes the same picture to another request.
fn isAskedFor(queue: *const Queue, wanted: *const Load) bool {
    for (queue.items.items) |*other| {
        if (other.state == .asked and isSamePicture(other, wanted)) return true;
    }
    return false;
}

fn runLoad(self: *BrowserEngine, i: usize) !void {
    const st = self.state;
    const queue = &st.loads;
    const before = st.bridge.enter();
    defer st.bridge.leave(before);
    var load = retireLoad(self, i);
    defer load.deinit(st.allocator);
    queue.current = load.node;
    defer queue.current = none;
    st.js.resetInstructionCount();
    load.finish(self, &load) catch |err| try self.noteScriptFailure("load", err);
    st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
}

fn runRejections(self: *BrowserEngine, bridge: *Bridge) !void {
    const before = bridge.enter();
    defer bridge.leave(before);
    bridge.runRejections() catch |err| try self.noteScriptFailure("rejection", err);
}

fn answered(open: Load, response: Response) Load {
    var load = open;
    load.response = response;
    load.state = .answered;
    return load;
}

/// Tells `node` how a request of it went. The event does not bubble.
pub fn fireAt(self: *BrowserEngine, node: NodeId, event_type: enum { load, @"error" }) !void {
    const st = self.state;
    var event: DomEvent = .{ .type_name = @tagName(event_type), .bubbles = false, .cancelable = false, .is_trusted = true };
    _ = try st.events.dispatch(&st.dom, node, &event);
}
