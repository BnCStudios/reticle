//! `document.open`, `write` and `close`: HTML, "dynamic markup insertion". The document of a window is
//! parsed as a whole before its scripts run. When one of them writes, what is behind it goes out of the
//! document again, and `OpenParser` reads on from there with what is written; `readWritten` then reads
//! the rest of the source. After loading, `open` makes such a parser for a document without anything.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const html_mod = @import("html");
const engine_mod = @import("../engine.zig");
const collection = @import("../bridge/collection.zig");
const custom_elements = @import("../bridge/custom_elements.zig");
const data_url = @import("data_url.zig");
const files_mod = @import("files.zig");
const frames_mod = @import("frames.zig");
const host_callbacks = @import("host_callbacks.zig");
const lifecycle_mod = @import("../devtools/lifecycle.zig");
const loads_mod = @import("loads.zig");
const markup_writing = @import("../bridge/markup_writing.zig");
const script_kinds = @import("script_kinds.zig");
const scripts = @import("scripts.zig");
const shared = @import("../bridge/shared.zig");
const written_nodes = @import("written_nodes.zig");

const Allocator = std.mem.Allocator;
const BrowserEngine = engine_mod.BrowserEngine;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;

/// A document whose parser still takes input.
const Writer = struct {
    document: NodeId,
    parser: *html_mod.OpenParser,
    nodes: written_nodes.WrittenNodes = .{},
    /// Whether `open` made it, and not the parser of the window.
    is_by_script: bool,
    is_closed: bool = false,
    /// Whether the window has the handlers of the body.
    has_body: bool = false,
    /// How many scripts of the parser run, each within the one before.
    depth: usize = 0,
    /// The script with a file for which the parser waits until no script runs.
    waiting: NodeId = none,
    executed: usize = 0,

    fn create(allocator: Allocator, dom: *const Dom, document: NodeId, is_by_script: bool) !*Writer {
        const self = try allocator.create(Writer);
        errdefer allocator.destroy(self);
        var limits = dom.limits.htmlLimits();
        limits.scripting = limits.scripting and document == dom.root;
        // Replaying up to a script must preserve the original mode, including for srcdoc.
        limits.cannot_change_mode = !is_by_script;
        self.* = .{ .document = document, .parser = try .create(allocator, limits), .is_by_script = is_by_script };
        if (!is_by_script) self.parser.doc.mode = dom.get(document).?.document_mode;
        return self;
    }

    fn destroy(self: *Writer, allocator: Allocator) void {
        self.nodes.deinit(allocator);
        self.parser.destroy();
        allocator.destroy(self);
    }
};

/// Those of the document of a window, and with the page also those of all documents without one.
pub const Writers = struct {
    list: std.ArrayList(*Writer) = .empty,
    /// The markup of the document while its scripts run.
    source: ?[]u8 = null,
    /// The script to which the parser of the document has come.
    script: NodeId = none,
    /// "Ignore-destructive-writes counter".
    ignoring: usize = 0,
    /// How often `open` has replaced what the document had.
    openings: usize = 0,

    pub fn deinit(self: *Writers, allocator: Allocator) void {
        self.clear(allocator);
        self.dropSource(allocator);
        self.list.deinit(allocator);
    }

    /// Before the nodes of all documents go.
    pub fn clear(self: *Writers, allocator: Allocator) void {
        for (self.list.items) |writer| writer.destroy(allocator);
        self.list.clearRetainingCapacity();
        self.script = none;
        self.ignoring = 0;
        self.openings = 0;
    }

    pub fn keepSource(self: *Writers, allocator: Allocator, source: []const u8) !void {
        const copy = try allocator.dupe(u8, source);
        self.dropSource(allocator);
        self.source = copy;
    }

    pub fn dropSource(self: *Writers, allocator: Allocator) void {
        if (self.source) |source| allocator.free(source);
        self.source = null;
    }

    /// Whether the loading of the document has nothing more to do, as `open` has begun another one.
    pub fn wasOpened(self: *const Writers) bool {
        return self.openings > 0;
    }

    fn of(self: *const Writers, document: NodeId) ?*Writer {
        for (self.list.items) |writer| if (writer.document == document) return writer;
        return null;
    }

    /// Whether more can still come into the document.
    pub fn isOpen(self: *const Writers, document: NodeId) bool {
        return self.of(document) != null;
    }

    fn remove(self: *Writers, allocator: Allocator, writer: *Writer) void {
        const i = std.mem.indexOfScalar(*Writer, self.list.items, writer) orelse return;
        _ = self.list.orderedRemove(i);
        writer.destroy(allocator);
    }

    /// What the parser of the document goes on with. A document without a window has it all in its tree.
    pub fn keepNodes(self: *const Writers, dom: *Dom) void {
        const writer = self.of(dom.root) orelse return;
        dom.keepNodesIn(.{ writer.nodes.live.items, writer.waiting });
    }

    pub fn forgetFreed(self: *Writers, allocator: Allocator, dom: *const Dom) void {
        var i: usize = 0;
        while (i < self.list.items.len) {
            const writer = self.list.items[i];
            writer.nodes.forgetFreed(dom);
            if (dom.get(writer.document) == null) self.remove(allocator, writer) else i += 1;
        }
    }
};

/// Whether it is the one of the window.
fn isOfWindow(self: *const BrowserEngine, document: NodeId) bool {
    return document == self.state.dom.root;
}

/// HTML, "document open steps".
pub fn openDocument(self: *BrowserEngine, document: NodeId) !void {
    const st = self.state;
    const writers = &st.writers;
    const is_of_window = isOfWindow(self, document);
    if (is_of_window and writers.script != none) return;
    const old = writers.of(document);
    if (old) |writer| if (writer.depth > 0 or !writer.is_by_script) return;

    try writers.list.ensureUnusedCapacity(st.allocator, 1);
    const writer = try Writer.create(st.allocator, &st.dom, document, true);
    errdefer writer.destroy(st.allocator);
    try writer.nodes.startIn(st.allocator, document);
    writer.parser.follow();

    try st.js.inner.chargeElements(4 *| st.dom.nodes.count +| 16 *| st.bridge.shared.listener_count);
    // The first script on the stack says where the document is from.
    if (is_of_window and !st.isPage()) try frames_mod.noteOpened(self, shared.entry(&st.bridge));
    try markup_writing.eraseListeners(&st.bridge, document);
    if (is_of_window) {
        writers.openings += 1;
        self.dropPendingNavigation();
        st.deferred_scripts.clear(st.allocator);
        st.loads.is_window_waiting = false;
    }
    while (st.dom.get(document)) |n| {
        if (n.first_child == none) break;
        _ = try st.dom.removeChild(document, n.first_child);
    }
    st.dom.getMut(document).?.document_mode = .no_quirks;
    try frames_mod.closeLeft(self);
    // What went is worth looking for, and it may take the room that the new one needs.
    st.dom.nodes.growth.nodes +|= st.dom.nodes.count;
    collection.hurryForNodes(&st.bridge);
    if (is_of_window) st.dom.findLandmarks();
    // Nobody listens any more.
    if (is_of_window) {
        try st.bridge.setReadyState("loading");
        if (st.isPage()) try lifecycle_mod.reopen(self);
    } else if (st.dom.factsOf(document)) |facts| facts.ready_state = "loading";
    if (old) |known| writers.remove(st.allocator, known);
    writers.list.appendAssumeCapacity(writer);
}

/// HTML, "document write steps". What is written shows at once.
pub fn writeDocument(self: *BrowserEngine, document: NodeId, text: []const u8) !void {
    const st = self.state;
    const writers = &st.writers;
    const vm = &st.js.inner;
    const writer = writers.of(document) orelse made: {
        if (isOfWindow(self, document)) {
            if (writers.script != none) break :made try writeIntoSource(self) orelse return;
            if (writers.ignoring > 0) return;
        }
        try openDocument(self, document);
        break :made writers.of(document) orelse return;
    };
    if (writer.depth == 0 and !writer.is_by_script) return;
    try vm.chargeText(8 *| text.len);
    try vm.chargeBytes(writer.parser.costOfWriting(text));
    defer collection.hurryForNodes(&st.bridge);
    try writer.parser.write(text);
    if (writer.waiting == none) try read(self, writer);
}

/// HTML, "document close steps".
pub fn closeDocument(self: *BrowserEngine, document: NodeId) !void {
    const writer = self.state.writers.of(document) orelse return;
    if (!writer.is_by_script) return;
    writer.is_closed = true;
    if (writer.waiting == none and writer.depth == 0) try read(self, writer);
}

/// Goes on with the source of the page if the last script has written. Returns whether it did, which
/// is then read to its end. `executed` is how many scripts ran before.
pub fn readWritten(self: *BrowserEngine, executed: usize) !bool {
    const st = self.state;
    const writer = st.writers.of(st.dom.root) orelse return false;
    writer.depth = 0;
    writer.executed += executed;
    if (st.csp) |*csp| csp.position = std.math.maxInt(u32);
    // Each round either comes to the end or runs a script that it waits for.
    while (!st.dom.is_closed and st.writers.isOpen(st.dom.root)) readOn(self, writer) catch |err| {
        st.writers.remove(st.allocator, writer);
        try self.noteScriptFailure("document.write", err);
    };
    return true;
}

/// To be called while no script runs.
fn readOn(self: *BrowserEngine, writer: *Writer) !void {
    const script = writer.waiting;
    writer.waiting = none;
    if (script != none) try execute(self, writer, script, true);
    if (writer.waiting == none and !self.state.dom.is_closed) try read(self, writer);
}

fn readOnLater(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    const writer = self.state.writers.of(self.state.dom.root) orelse return;
    if (writer.waiting == load.node) try readOn(self, writer);
}

/// Parses until there is no more input, or a script has to wait for its file, and runs the scripts on
/// the way.
fn read(self: *BrowserEngine, writer: *Writer) anyerror!void {
    const st = self.state;
    const is_nested = writer.depth > 0;
    while (true) {
        const is_whole = !is_nested and (writer.is_closed or !writer.is_by_script);
        const found = writer.parser.next(if (is_whole) .end else .written) catch |err| {
            try follow(self, writer, .any);
            return err;
        };
        try follow(self, writer, if (found == null) .any else .before_script);
        if (st.dom.is_closed) return;
        const script = writer.nodes.live.items[found orelse break];
        if (!isOfWindow(self, writer.document)) {
            if (st.dom.getMut(script)) |n| n.script = .{};
            continue;
        }
        if (st.js.inner.isRunning() and st.dom.isConnected(script) and isBlocking(&st.dom, script)) {
            if (writer.is_by_script) _ = try self.requestLoad(.{ .kind = .other, .node = script, .url = "", .rules = null, .content = "", .finish = readOnLater });
            writer.waiting = script;
            return;
        }
        try execute(self, writer, script, st.dom.isConnected(script));
        // The script may have taken the frame out.
        if (st.dom.is_closed) return;
        if (writer.waiting != none) return;
    }
    if (!is_nested and writer.parser.is_over) try finish(self, writer);
}

/// Whether the parser waits for the file of a script. As in Chrome, one that is in its address is there.
fn isBlocking(dom: *const Dom, script: NodeId) bool {
    const address = script_kinds.addressOf(dom, script) orelse return false;
    if (script_kinds.kindOf(dom, script) != .classic or data_url.isDataUrl(address)) return false;
    return !dom.hasAttribute(script, "async") and !dom.hasAttribute(script, "defer");
}

fn execute(self: *BrowserEngine, writer: *Writer, script: NodeId, was_placed: bool) !void {
    if (writer.executed >= scripts.max_scripts_per_page) return;
    writer.executed += 1;
    const outer = writer.parser.enterScript();
    writer.depth += 1;
    defer {
        writer.depth -= 1;
        writer.parser.leaveScript(outer);
    }
    _ = try scripts.prepareAt(self, script, was_placed);
    // While the policies after this script are not in force yet.
    try self.decideStyles();
}

/// Brings the live document up to the parser.
fn follow(self: *BrowserEngine, writer: *Writer, order: files_mod.Order) !void {
    const st = self.state;
    errdefer writer.parser.is_over = true;
    st.dom.getMut(writer.document).?.document_mode = writer.parser.doc.mode;
    if (writer.parser.changes.list.items.len == 0) return;
    try writer.nodes.follow(&st.dom, writer.parser);
    st.js.inner.noteElements(writer.nodes.copied_bytes / 4);
    writer.nodes.copied_bytes = 0;
    if (!isOfWindow(self, writer.document)) return;
    st.dom.findLandmarks();
    try host_callbacks.followChanges(self, order);
    try custom_elements.settleParsed(&st.bridge);
    if (st.dom.is_closed or writer.has_body or st.dom.body_id == none) return;
    writer.has_body = true;
    try st.bridge.adoptBodyHandlers();
}

fn finish(self: *BrowserEngine, writer: *Writer) !void {
    const st = self.state;
    const document = writer.document;
    const is_by_script = writer.is_by_script;
    st.writers.remove(st.allocator, writer);
    if (!is_by_script) return;
    if (!isOfWindow(self, document)) return markup_writing.end(&st.bridge, document);
    if (st.js.inner.isRunning() and st.deferred_scripts.items.items.len > 0) {
        _ = try self.requestLoad(.{ .kind = .other, .node = none, .url = "", .rules = null, .content = "", .finish = endLater });
    } else try end(self);
}

fn endLater(self: *BrowserEngine, _: *loads_mod.Load) anyerror!void {
    if (!self.state.writers.isOpen(self.state.dom.root)) try end(self);
}

/// HTML, "the end".
fn end(self: *BrowserEngine) !void {
    const st = self.state;
    const root = st.dom.root;
    st.bridge.setReadyState("interactive") catch |err| try self.noteScriptFailure("readystatechange", err);
    if (st.dom.is_closed or st.writers.isOpen(root)) return;
    try self.executeDeferredScripts();
    if (st.dom.is_closed) return;
    st.bridge.dispatchDocumentLifecycleEvent("DOMContentLoaded") catch |err| try self.noteScriptFailure("DOMContentLoaded", err);
    if (st.dom.is_closed or st.writers.isOpen(root)) return;
    if (st.isPage()) try lifecycle_mod.reach(self, .DOMContentLoaded);
    st.loads.is_window_waiting = true;
    try self.requestNearImages();
    try self.finishWhenLoaded();
}

/// Goes back to where the parser of HTML would be, behind the script that runs. Null if the source is
/// not there, and then nothing is written.
fn writeIntoSource(self: *BrowserEngine) !?*Writer {
    const st = self.state;
    const source = st.writers.source orelse return null;
    const vm = &st.js.inner;
    try vm.chargeText(source.len);
    try vm.chargeElements(4 *| st.dom.nodes.count);
    try st.writers.list.ensureUnusedCapacity(st.allocator, 1);
    const writer = try Writer.create(st.allocator, &st.dom, st.dom.root, false);
    errdefer writer.destroy(st.allocator);
    const parser = writer.parser;
    try parser.write(source);
    const first = st.dom.root;
    while (true) {
        const script = try parser.next(.end) orelse return error.InvalidNode;
        if (first + script == st.writers.script) break;
    }
    const made = parser.doc.nodes.items.len;
    const count: NodeId = first + @as(NodeId, @intCast(made));
    try writer.nodes.startAt(st.allocator, first, made);
    parser.follow();
    _ = parser.enterScript();
    writer.depth = 1;
    writer.has_body = st.dom.body_id < count;
    try takeBack(&st.dom, &parser.doc, first, count, st.files.parsed_end);
    st.dom.findLandmarks();
    if (st.csp) |*csp| {
        var i: usize = 0;
        while (i < csp.entries.items.len) {
            const node = csp.entries.items[i].node orelse none;
            if (node >= count and node < st.files.parsed_end) {
                csp.entries.items[i].policy.deinit();
                _ = csp.entries.orderedRemove(i);
            } else i += 1;
        }
    }
    st.writers.list.appendAssumeCapacity(writer);
    return writer;
}

/// The nodes of `parsed` have their numbers from `first` on. Takes the nodes from `count` to `end` out of the document, as the parser makes them again. What was
/// before them stays, also if it is in one of them by now.
fn takeBack(dom: *Dom, parsed: *const html_mod.Document, first: NodeId, count: NodeId, end_: NodeId) !void {
    var id = count;
    while (id > first) {
        id -= 1;
        const parent = (dom.get(id) orelse continue).parent;
        if (parent < count or parent >= end_) continue;
        const place = parsed.get(id - first);
        const above = if (place.parent == none) none else first + place.parent;
        const next = if (place.next_sibling == none) none else first + place.next_sibling;
        const is_beside = if (dom.get(next)) |n| n.parent == above else false;
        dom.insertBefore(above, id, if (is_beside) next else none) catch |err| if (err == error.OutOfMemory) return err;
    }
    for (count..end_) |later| {
        const node: NodeId = @intCast(later);
        const parent = (dom.get(node) orelse continue).parent;
        if (parent != none and (parent < count or parent >= end_)) _ = try dom.removeChild(parent, node);
    }
}
