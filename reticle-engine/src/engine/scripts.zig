//! Running the `<script>` elements of a page: HTML, "prepare the script element" and "execute the
//! script element". The document is parsed as a whole first, and its scripts run afterwards in the
//! order in which the parser would have come to them. What a script removes before the parser would
//! have made it comes back, see `parser_places.zig`.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const engine_mod = @import("../engine.zig");
const integrity = @import("integrity.zig");
const loads_mod = @import("loads.zig");
const module_scripts = @import("module_scripts.zig");
const parser_places = @import("parser_places.zig");
const frames_mod = @import("frames.zig");
const script_kinds = @import("script_kinds.zig");
const FileText = @import("file_text.zig").FileText;

const contexts = @import("../devtools/contexts.zig");
const page_events_mod = @import("../devtools/page_events.zig");
const BrowserEngine = engine_mod.BrowserEngine;
const NodeId = dom_runtime_mod.NodeId;
const Rules = @import("csp.zig").Rules;
const custom_elements = @import("../bridge/custom_elements.zig");
const none = dom_runtime_mod.none;

pub const max_scripts_per_page: usize = 128;

/// A script that waits for the end of the parser.
pub const Deferred = struct {
    node: NodeId,
    is_module: bool,
    /// The address of the script, or that of the document for one in the markup.
    url: []u8,
    /// Null when `url` has it.
    text: ?[]u8,
    rules: Rules,

    fn deinit(self: *Deferred, allocator: std.mem.Allocator) void {
        self.rules.deinit(allocator);
        allocator.free(self.url);
        if (self.text) |text| allocator.free(text);
        self.* = undefined;
    }
};

pub const DeferredList = struct {
    items: std.ArrayList(Deferred) = .empty,

    pub fn clear(self: *DeferredList, allocator: std.mem.Allocator) void {
        for (self.items.items) |*script| script.deinit(allocator);
        self.items.clearRetainingCapacity();
    }

    pub fn deinit(self: *DeferredList, allocator: std.mem.Allocator) void {
        self.clear(allocator);
        self.items.deinit(allocator);
    }
};

/// Runs the scripts of the document that do not wait for the end of the parser. To be followed by
/// `executeDeferredScripts`.
pub fn executeInlineScripts(self: *BrowserEngine) !void {
    const st = self.state;
    const named = try st.dom.getElementsByTagName(st.allocator, "script");
    defer st.allocator.free(named);
    // Others can have the name in a document of XML.
    var count: usize = 0;
    for (named) |id| if (dom_runtime_mod.scripts.isScript(st.dom.get(id).?)) {
        named[count] = id;
        count += 1;
    };
    const scripts = named[0..count];
    try st.loads.scripts.appendSlice(st.allocator, scripts);
    var places = try parser_places.Places.init(st.allocator, &st.dom, scripts);
    defer places.deinit(st.allocator);
    // Script may take these out of the document too.
    try st.loads.scripts.appendSlice(st.allocator, places.map.keys());

    defer if (st.csp) |*csp| {
        csp.position = std.math.maxInt(u32);
    };
    var executed: usize = 0;
    // The parser numbers elements in the order in which it comes to them.
    const body = st.dom.body_id;
    var has_body = false;
    for (scripts, 0..) |sid, i| {
        if (i > 0) try places.putBack(&st.dom, sid, scripts[i - 1]);
        if (!has_body and sid > body) {
            has_body = true;
            try st.bridge.adoptBodyHandlers();
        }
        if (st.csp) |*csp| csp.position = sid;
        try reachNode(self, sid);
        if (st.dom.is_closed) return;
        if (executed >= max_scripts_per_page) {
            st.console.push(.err, "too many scripts: the rest of the markup's do not run") catch {};
            break;
        }
        try self.startParsedFiles(sid, .before_script);
        const ran = ran: {
            st.writers.script = sid;
            defer st.writers.script = none;
            break :ran try prepare(self, sid);
        };
        if (ran) executed += 1;
        if (try self.readWritten(executed)) {
            has_body = true;
            break;
        }
        // While the policies after this script are not in force yet.
        try self.decideStyles();
    }
    try reachNode(self, none);
    if (!has_body) try st.bridge.adoptBodyHandlers();
}

/// The parser would have made all nodes before `to` by now, and with them the elements that scripts
/// have defined.
fn reachNode(self: *BrowserEngine, to: NodeId) !void {
    const st = self.state;
    dom_runtime_mod.custom_elements.reach(&st.dom, to) catch |err| return self.noteScriptFailure("custom element", err);
    custom_elements.settleParsed(&st.bridge) catch |err| try self.noteScriptFailure("custom element", err);
}

/// Runs the scripts that wait for the end of the parser. Their files are only asked for now.
pub fn executeDeferredScripts(self: *BrowserEngine) !void {
    const st = self.state;
    defer st.loads.scripts.clearRetainingCapacity();
    while (st.deferred_scripts.items.items.len > 0) {
        var script = st.deferred_scripts.items.orderedRemove(0);
        defer script.deinit(st.allocator);
        if (script.text) |text| {
            try runModule(self, script.node, .{ .text = .{ .text = text, .url = script.url } }, trustOf(self, script.node, script.rules));
            continue;
        }
        const kind: script_kinds.Kind = if (script.is_module) .module else .classic;
        var response = try self.loadNow(.script, script.url, corsFor(self, script.node, kind), script.rules);
        defer if (response) |*answer| answer.deinit(st.allocator);
        try runFile(self, script.node, kind, script.url, if (response) |*answer| answer else null, script.rules);
    }
}

/// Runs what a change of the document has made ready: a script that was inserted, or that got an
/// address or text. An `<iframe>` that was inserted gets its window in its turn. To be called after every change by script.
pub fn runInserted(self: *BrowserEngine) !void {
    const st = self.state;
    if (st.dom.first_changed_script == none) return;
    // Those that a script inserts while it runs belong to it.
    const found = &st.loads.scripts;
    const start = found.items.len;
    defer found.shrinkRetainingCapacity(start);
    while (st.dom.takeChangedScript()) |id| try found.append(st.allocator, id);
    const end = found.items.len;

    // What the change threw is still on its way to the caller.
    const vm = &st.js.inner;
    const thrown = vm.thrown;
    const held = .{thrown orelse .undefined};
    const record = vm.hold(&held);
    vm.holds = &record;
    defer {
        vm.holds = record.outer;
        vm.thrown = thrown;
    }
    vm.thrown = null;
    for (start..end) |i| {
        const id = found.items[i];
        const node = st.dom.get(id) orelse continue;
        if (dom_runtime_mod.files.kindOf(node) != .iframe) {
            _ = try prepare(self, id);
        } else if (!st.dom.isInert(id)) try frames_mod.update(self, id, true);
    }
}

/// HTML, "prepare the script element". Returns whether the script ran.
pub fn prepare(self: *BrowserEngine, id: NodeId) !bool {
    return prepareAt(self, id, self.state.dom.isConnected(id));
}

/// The same for a script that `was_placed` in the document when its turn came, whatever is so now.
pub fn prepareAt(self: *BrowserEngine, id: NodeId, was_placed: bool) !bool {
    const st = self.state;
    const doc = &st.dom;
    const script = (doc.get(id) orelse return false).script;
    const is_parsed = script.is_parsed;
    if (script.is_started) return false;
    doc.getMut(id).?.script.is_parsed = false;
    const is_html = dom_runtime_mod.names.isHtml(doc.get(id).?);
    const is_async = is_html and doc.hasAttribute(id, "async");
    if (is_parsed and !is_async) doc.getMut(id).?.script.is_ordered = false;

    const text = try doc.getChildText(st.allocator, id);
    defer st.allocator.free(text);
    const address = script_kinds.addressOf(doc, id);
    if (address == null and text.len == 0) return false;
    if (!was_placed) return false;
    const kind = script_kinds.kindOf(doc, id) orelse return false;
    if (is_parsed) doc.getMut(id).?.script.is_ordered = true;
    doc.getMut(id).?.script.is_started = true;
    if (!st.bridge.isScripted()) return false;
    if (kind == .classic and is_html and (doc.hasAttribute(id, "nomodule") or !script_kinds.isForLoading(doc, id))) return false;

    const nonce = doc.getNonce(id);
    var rules = self.rulesFor(.script_src_elem, nonce);
    rules.is_by_script = !is_parsed;
    const in_order = !is_async and doc.get(id).?.script.is_ordered;

    // A host without a loader can have put the file into the element.
    const has_file = st.options.loader == null and is_parsed and address != null and std.mem.trim(u8, text, " \t\r\n").len > 0;
    if (address == null or has_file) {
        const base = if (has_file) try self.resolveUrl(address.?) orelse return false else try documentBase(self);
        defer st.allocator.free(base);
        var is_opaque = false;
        if (has_file) {
            if (!try self.allowsRequest(rules, base, null)) {
                st.console.push(.err, "csp blocked external script") catch {};
                return false;
            }
            is_opaque = corsFor(self, id, kind) == .none and !try loads_mod.isOwn(self, base);
        }
        if (!try self.allowsInlineScript(rules, text)) {
            st.console.push(.err, "csp blocked inline script") catch {};
            return false;
        }
        if (kind == .classic) {
            try runClassic(self, id, text, base, has_file, is_opaque, rules);
            return true;
        }
        if (is_parsed and !is_async) {
            try postpone(self, id, true, base, text, rules);
        } else {
            _ = try self.requestLoad(.{ .kind = .script, .node = id, .url = base, .rules = rules, .content = text, .in_order = in_order, .finish = inlineModuleReady });
        }
        return true;
    }

    const url = try self.resolveUrl(address.?) orelse try st.allocator.dupe(u8, "");
    defer st.allocator.free(url);
    const is_allowed = url.len > 0 and address.?.len > 0 and try self.allowsRequest(rules, url, null);
    if (url.len > 0 and !is_allowed) st.console.push(.err, "csp blocked external script") catch {};
    if (is_allowed and is_parsed and !is_async) {
        if (kind == .module or doc.hasAttribute(id, "defer")) {
            try postpone(self, id, kind == .module, url, null, rules);
            return true;
        }
        var response = try self.loadNow(.script, url, corsFor(self, id, kind), rules);
        defer if (response) |*answer| answer.deinit(st.allocator);
        try runFile(self, id, kind, url, if (response) |*answer| answer else null, rules);
        return true;
    }
    _ = try self.requestLoad(.{
        .kind = .script,
        .node = id,
        .url = if (is_allowed) url else "",
        .in_order = in_order,
        .cors = corsFor(self, id, kind),
        .rules = rules,
        .finish = if (kind == .module) moduleReady else classicReady,
    });
    return true;
}

fn postpone(self: *BrowserEngine, id: NodeId, is_module: bool, url: []const u8, text: ?[]const u8, rules: Rules) !void {
    const st = self.state;
    try st.deferred_scripts.items.ensureUnusedCapacity(st.allocator, 1);
    const kept_url = try st.allocator.dupe(u8, url);
    errdefer st.allocator.free(kept_url);
    var kept_rules = try rules.copy(st.allocator);
    errdefer kept_rules.deinit(st.allocator);
    const kept_text = if (text) |given| try st.allocator.dupe(u8, given) else null;
    st.deferred_scripts.items.appendAssumeCapacity(.{ .node = id, .is_module = is_module, .url = kept_url, .text = kept_text, .rules = kept_rules });
}

/// Against which the addresses in the document are resolved.
pub fn documentBase(self: *BrowserEngine) ![]u8 {
    return try self.resolveUrl("") orelse try self.state.allocator.dupe(u8, self.state.current_url);
}

fn classicReady(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    try runFile(self, load.node, .classic, load.url, if (load.response) |*response| response else null, load.rules.?);
}

fn moduleReady(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    try runFile(self, load.node, .module, load.url, if (load.response) |*response| response else null, load.rules.?);
}

fn inlineModuleReady(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    try runModule(self, load.node, .{ .text = .{ .text = load.response.?.body, .url = load.url } }, trustOf(self, load.node, load.rules.?));
}

fn corsFor(self: *BrowserEngine, id: NodeId, kind: script_kinds.Kind) loads_mod.Cors {
    const asked = script_kinds.corsOf(&self.state.dom, id);
    return if (kind == .module and asked == .none) .anonymous else asked;
}

/// What `rules` of the script `id` mean for what it imports.
fn trustOf(self: *BrowserEngine, id: NodeId, rules: Rules) module_scripts.Trust {
    return .{ .nonce = rules.nonce, .is_by_script = rules.is_by_script, .cors = corsFor(self, id, .module) };
}

/// Runs a script that came as a file, or tells the element that it did not come.
fn runFile(self: *BrowserEngine, id: NodeId, kind: script_kinds.Kind, asked: []const u8, response: ?*const loads_mod.Response, rules: Rules) !void {
    var answer = response;
    if (answer) |given| if (!try hasIntegrity(self, id, kind, given)) {
        self.state.console.push(.err, "integrity blocked external script") catch {};
        answer = null;
    };
    if (kind == .module) return runModule(self, id, .{ .file = .{ .asked = asked, .response = answer } }, trustOf(self, id, rules));
    const file = answer orelse return tell(self, id, .@"error");
    if (!file.isOk() or !script_kinds.isScriptType(file, kind)) return tell(self, id, .@"error");
    {
        self.state.writers.ignoring += 1;
        defer self.state.writers.ignoring -|= 1;
        const st = self.state;
        const read: FileText = try .of(st.allocator, file, .script, st.dom.getAttribute(id, "charset"), st.bridge.encoding);
        defer read.deinit(st.allocator);
        try runClassic(self, id, read.text, file.url, true, file.is_opaque, rules);
    }
    try tell(self, id, .load);
}

fn runModule(self: *BrowserEngine, id: NodeId, source: module_scripts.Source, trust: module_scripts.Trust) !void {
    self.state.writers.ignoring += 1;
    defer self.state.writers.ignoring -|= 1;
    try module_scripts.run(self, id, source, trust);
}

fn hasIntegrity(self: *BrowserEngine, id: NodeId, kind: script_kinds.Kind, response: *const loads_mod.Response) !bool {
    const wanted = self.state.dom.getAttribute(id, "integrity") orelse return true;
    if (!integrity.isWanted(wanted)) return true;
    // What another origin does not share must not be told by a digest either.
    if (corsFor(self, id, kind) == .none and !try self.isSharedWith(response, .anonymous)) return false;
    return integrity.matches(wanted, response.body);
}

pub fn tell(self: *BrowserEngine, id: NodeId, event_type: enum { load, @"error" }) !void {
    const sent = if (event_type == .load) self.fireAt(id, .load) else self.fireAt(id, .@"error");
    sent catch |err| try self.noteScriptFailure("script", err);
}

/// Runs `source` as the script `id`, also while another script waits for that. The page does not learn
/// what goes wrong in an opaque one. What it imports is resolved against `url`, which an opaque one
/// would give away by that. `is_file` says whether it came from there.
fn runClassic(self: *BrowserEngine, id: NodeId, source: []const u8, url: []const u8, is_file: bool, is_opaque: bool, rules: Rules) !void {
    const st = self.state;
    const place = try st.modules.placeOfClassic(st.allocator, if (is_opaque) "about:blank" else url, is_file, trustOf(self, id, rules));
    const origin: js_mod.ScriptOrigin = .{ .host = place, .has_muted_errors = is_opaque };
    const outer = st.bridge.current_script;
    st.bridge.current_script = if (st.dom.get(st.dom.getRootNode(id, .{})).?.shadow_host == none) id else none;
    defer st.bridge.current_script = outer;
    if (!st.js.inner.isRunning()) {
        _ = runScript(self, source, origin) catch |err| {
            try report(self, "script", asThrown(self, err, place));
            st.js.drainMicrotasks() catch |failure| try self.noteScriptFailure("microtask", failure);
        };
        return;
    }
    const vm = &st.js.inner;
    try vm.deepen();
    defer vm.call_depth -= 1;
    _ = st.js.evalFrom(source, origin) catch |err| switch (err) {
        error.JsException, error.InvalidSyntax, error.CompileError => try self.noteScriptFailure("script", asThrown(self, err, place)),
        // The budget and the memory are those of the script that waits.
        else => return err,
    };
}

/// Makes an error in the syntax of the script at `place` one that it throws.
fn asThrown(self: *BrowserEngine, err: anyerror, place: usize) anyerror {
    if (err != error.InvalidSyntax and err != error.CompileError) return err;
    const vm = &self.state.js.inner;
    const failure = vm.throwSyntaxError();
    vm.leaving = .{ .val = vm.thrown orelse .undefined, .is_muted = false, .thrower = .{ .realm = self.state.bridge.realm.id, .host = place } };
    return failure;
}

/// `noteScriptFailure` while the script still counts as running, so that microtasks wait.
pub fn report(self: *BrowserEngine, source: []const u8, err: anyerror) !void {
    const vm = &self.state.js.inner;
    vm.noteEntry(@frameAddress());
    vm.call_depth += 1;
    defer vm.call_depth -= 1;
    try self.noteScriptFailure(source, err);
}

/// `noteScriptFailure` for a callback, which can be one of an isolated world.
pub fn noteCallbackFailure(self: *BrowserEngine, source: []const u8, callback: js_mod.Value, err: anyerror) !void {
    if (err == error.JsException) if (contexts.ofValue(&self.state.js.inner, callback)) |own| if (own.world != 0) return own.reportException(err);
    return self.noteScriptFailure(source, err);
}

/// Logs why page code that has no caller to report to stopped. Running out of memory is returned.
pub fn noteScriptFailure(self: *BrowserEngine, source: []const u8, err: anyerror) !void {
    if (err == error.OutOfMemory) return error.OutOfMemory;
    const st = self.state;
    switch (err) {
        error.JsException => return st.bridge.reportException(err),
        error.InvalidSyntax, error.CompileError => {
            const vm = &st.js.inner;
            const failure = vm.throwSyntaxError();
            // Not of the script that waits for this one.
            vm.leaving = .{ .val = vm.thrown orelse .undefined, .is_muted = false, .thrower = .{ .realm = st.bridge.realm.id } };
            return st.bridge.reportException(failure);
        },
        else => {},
    }
    const message = try std.fmt.allocPrint(st.allocator, "{s} error: {s}", .{ source, @errorName(err) });
    defer st.allocator.free(message);
    try st.console.push(.err, message);
    try page_events_mod.exceptionThrown(self, &st.bridge, .{ .stopped = err }, null);
}

/// Runs a script, then any navigation it asked for. The result is `undefined` when that
/// replaced the document, because the value's heap went with it.
pub fn evalJs(self: *BrowserEngine, source: []const u8) !js_mod.Value {
    try self.fireTextEvents();
    const doc_id = self.state.current_doc_id;
    const result = runScript(self, source, .{});
    if (result) |_| try self.fireTextEvents() else |_| {}
    try self.flushPendingNavigation();
    const val = try result;
    return if (self.state.current_doc_id == doc_id) val else .undefined;
}

/// For evaluated text and scripts of a client. The policies of the page do not count for them.
pub fn runScript(self: *BrowserEngine, source: []const u8, origin: js_mod.ScriptOrigin) !js_mod.Value {
    const st = self.state;
    try st.devtools.trace.record(st.epoch_s, st.timers.now_ms, .script, "eval", st.current_url);
    st.js.resetInstructionCount();
    const val = try st.js.evalFrom(source, origin);
    try st.js.drainMicrotasks();
    return val;
}
