//! Module scripts and what they import. A file is asked for once per document and kind.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const engine_mod = @import("../engine.zig");
const loads_mod = @import("loads.zig");
const script_kinds = @import("script_kinds.zig");
const scripts = @import("scripts.zig");
const state_mod = @import("state.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const EngineState = state_mod.EngineState;
const JsLoad = js_mod.modules.Load;
const Module = js_mod.modules.Module;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;

const unresolved = "Failed to resolve module specifier \"{s}\". Relative references must start with either \"/\", \"./\", or \"../\".";

const Kind = enum { script, json, text };

/// What the policies of the page go by when a script imports others.
pub const Trust = struct {
    nonce: ?[]const u8 = null,
    is_by_script: bool = false,
    cors: loads_mod.Cors = .anonymous,
};

/// A module, or a classic script, which only imports.
const Entry = struct {
    /// What its own imports are resolved against.
    url: []u8,
    kind: Kind,
    /// Whether `url` is where it came from. For one in the markup it is not.
    is_file: bool,
    /// Of the script that first wanted it. The nonce is the entry's own.
    trust: Trust,
    module: ?*Module = null,
    /// Why it can never run, as a place in `Table.module_errors`.
    failure: ?usize = null,
    /// The `import()` calls that wait for the file.
    waiting: std.ArrayList(*JsLoad) = .empty,
};

/// HTML, "module map", with the classic scripts of the document. The `host` of a script or module is its
/// place in `entries` of its own window.
pub const Map = struct {
    entries: std.ArrayList(Entry) = .empty,
    /// By kind and address, and for classic scripts also by trust.
    places: std.StringHashMapUnmanaged(usize) = .empty,
    /// Whether a file did not come since this was last cleared.
    is_file_missing: bool = false,

    pub fn clear(self: *Map, allocator: std.mem.Allocator) void {
        for (self.entries.items) |*entry| {
            allocator.free(entry.url);
            if (entry.trust.nonce) |nonce| allocator.free(nonce);
            entry.waiting.deinit(allocator);
        }
        self.entries.clearRetainingCapacity();
        var keys = self.places.keyIterator();
        while (keys.next()) |key| allocator.free(key.*);
        self.places.clearRetainingCapacity();
        self.is_file_missing = false;
    }

    pub fn deinit(self: *Map, allocator: std.mem.Allocator) void {
        self.clear(allocator);
        self.entries.deinit(allocator);
        self.places.deinit(allocator);
    }

    fn add(self: *Map, allocator: std.mem.Allocator, kind: Kind, url: []const u8, is_file: bool, trust: Trust) !usize {
        try self.entries.ensureUnusedCapacity(allocator, 1);
        const own_url = try allocator.dupe(u8, url);
        errdefer allocator.free(own_url);
        const nonce = if (trust.nonce) |given| try allocator.dupe(u8, given) else null;
        self.entries.appendAssumeCapacity(.{ .url = own_url, .kind = kind, .is_file = is_file, .trust = .{ .nonce = nonce, .is_by_script = trust.is_by_script, .cors = trust.cors } });
        return self.entries.items.len - 1;
    }

    /// The entry of a file, made if there is none.
    fn placeOf(self: *Map, allocator: std.mem.Allocator, kind: Kind, url: []const u8, trust: Trust) !usize {
        return self.placeUnder(allocator, try std.fmt.allocPrint(allocator, "{t} {s}", .{ kind, url }), kind, url, true, trust);
    }

    /// The entry of a classic script whose imports are resolved against `url`. Those that do not differ
    /// in this share it.
    pub fn placeOfClassic(self: *Map, allocator: std.mem.Allocator, url: []const u8, is_file: bool, trust: Trust) !usize {
        const key = try std.fmt.allocPrint(allocator, "classic {} {t} {} {} {d} {s} {s}", .{ is_file, trust.cors, trust.is_by_script, trust.nonce != null, url.len, url, trust.nonce orelse "" });
        return self.placeUnder(allocator, key, .script, url, is_file, trust);
    }

    /// Takes `key`.
    fn placeUnder(self: *Map, allocator: std.mem.Allocator, key: []u8, kind: Kind, url: []const u8, is_file: bool, trust: Trust) !usize {
        errdefer allocator.free(key);
        const slot = try self.places.getOrPut(allocator, key);
        if (slot.found_existing) {
            allocator.free(key);
            return slot.value_ptr.*;
        }
        errdefer _ = self.places.remove(key);
        slot.value_ptr.* = try self.add(allocator, kind, url, is_file, trust);
        return slot.value_ptr.*;
    }

    pub fn fileOf(self: *const Map, place: usize) ?[]const u8 {
        const entry = &self.entries.items[place];
        return if (entry.is_file) entry.url else null;
    }
};

pub fn loader(st: *EngineState) js_mod.modules.Loader {
    return .{ .ctx = st, .load = find, .adopt = adopt, .meta = describe };
}

pub const Source = union(enum) {
    /// In the markup of the document whose address is `url`.
    text: struct { text: []const u8, url: []const u8 },
    /// `response` is null when there is no such file.
    file: struct { asked: []const u8, response: ?*const loads_mod.Response },
};

/// Runs a module script of the page with everything it needs, and tells the element. No other
/// script may be running.
pub fn run(self: *BrowserEngine, id: NodeId, source: Source, trust: Trust) !void {
    const st = self.state;
    st.js.resetInstructionCount();
    const map = &st.modules;
    map.is_file_missing = false;
    evaluate(self, source, trust) catch |err| {
        if (map.is_file_missing) {
            st.js.inner.thrown = null;
            return scripts.tell(self, id, .@"error");
        }
        // The rejection of a promise tells of it, after the microtasks of the module.
        const thrown = .{st.js.inner.thrown orelse .undefined};
        const record = st.js.inner.hold(&thrown);
        st.js.inner.holds = &record;
        defer st.js.inner.holds = record.outer;
        st.js.drainMicrotasks() catch |failure| try self.noteScriptFailure("microtask", failure);
        st.js.inner.thrown = if (err == error.JsException) thrown[0] else null;
        try scripts.report(self, "module", err);
    };
    st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
    if (source == .file) try scripts.tell(self, id, .load);
}

fn evaluate(self: *BrowserEngine, source: Source, trust: Trust) !void {
    const st = self.state;
    const map = &st.modules;
    const module = switch (source) {
        .file => |file| try make(self, try map.placeOf(st.allocator, .script, file.asked, trust), file.response),
        .text => |given| made: {
            const place = try map.add(st.allocator, .script, given.url, false, trust);
            const made = try st.js.makeModule(given.text, place);
            map.entries.items[place].module = made;
            break :made made;
        },
    };
    try check(self, try st.js.loadRequested(module));
    try st.js.linkModule(module);
    try check(self, try st.js.evaluateModule(module));
}

/// Throws what the promise was rejected with, if it was.
fn check(self: *BrowserEngine, promise: *js_mod.value.JsPromise) !void {
    if (promise.state != .rejected) return;
    promise.handled = true;
    self.state.js.inner.thrown = promise.result;
    return error.JsException;
}

/// Code that a script of another window has `eval` or `Function` of this one make imports as that script
/// does, but into this window.
fn adopt(ctx: *anyopaque, owner: *anyopaque, host: usize) js_mod.Error!?usize {
    const st: *EngineState = @ptrCast(@alignCast(ctx));
    const its: *const EngineState = @ptrCast(@alignCast(owner));
    const entry = its.modules.entries.items[host];
    const vm = &st.js.inner;
    try vm.chargeBytes(entry.url.len);
    return st.modules.placeOfClassic(st.allocator, entry.url, entry.is_file, entry.trust) catch |err| vm.mapNativeError(err);
}

fn find(ctx: *anyopaque, asked: *JsLoad) js_mod.Error!void {
    var self: BrowserEngine = .{ .state = @ptrCast(@alignCast(ctx)) };
    findFor(&self, asked) catch |err| return self.state.js.inner.mapNativeError(err);
}

fn findFor(self: *BrowserEngine, asked: *JsLoad) !void {
    const st = self.state;
    const allocator = st.allocator;
    const map = &st.modules;
    if (st.dom.is_closed) return st.js.inner.throwJsError("Error", "Cannot import module from an inactive browsing context.");
    const kind: Kind = if (asked.type) |given|
        std.meta.stringToEnum(Kind, given) orelse return refuse(self, "\"{s}\" is not a valid module type.", given)
    else
        .script;
    if (asked.type != null and kind == .script) return refuse(self, "\"{s}\" is not a valid module type.", asked.type.?);

    const importer = asked.host;
    if (importer) |i| if (asked.waiting != .import) if (map.entries.items[i].failure != null) return again(self, i);
    const base = if (importer) |i| try allocator.dupe(u8, map.entries.items[i].url) else try scripts.documentBase(self);
    defer allocator.free(base);
    const url = try resolve(allocator, base, asked.specifier) orelse {
        const err = refuse(self, unresolved, asked.specifier);
        return if (importer != null and asked.waiting != .import) remember(self, importer.?, err) else err;
    };
    defer allocator.free(url);
    const trust: Trust = if (importer) |i| map.entries.items[i].trust else .{ .is_by_script = true };
    const place = try map.placeOf(allocator, kind, url, trust);
    const entry = &map.entries.items[place];
    if (entry.module) |known| return st.js.finishLoad(asked, .{ .module = known });
    var rules = self.rulesFor(.script_src_elem, trust.nonce);
    rules.is_by_script = trust.is_by_script;
    if (!try self.allowsRequest(rules, url, null)) return missing(self, url);

    if (asked.waiting == .import) {
        try entry.waiting.append(allocator, asked);
        if (entry.waiting.items.len > 1) return;
        _ = try self.requestLoad(.{ .kind = .script, .node = st.dom.root, .url = url, .tag = place, .cors = trust.cors, .rules = rules, .delays_window = false, .finish = imported });
        return;
    }
    // What a module names has to be there before it runs.
    var response = try self.loadNow(.script, url, trust.cors, rules);
    defer if (response) |*answer| answer.deinit(allocator);
    try st.js.finishLoad(asked, .{ .module = try make(self, place, if (response) |*answer| answer else null) });
}

/// The file of `import()` has come, or has not.
fn imported(self: *BrowserEngine, load: *loads_mod.Load) anyerror!void {
    const st = self.state;
    const vm = &st.js.inner;
    const entry = &st.modules.entries.items[load.tag];
    var waiting = entry.waiting;
    entry.waiting = .empty;
    defer waiting.deinit(st.allocator);
    st.modules.is_file_missing = false;
    // Each promise is settled, whatever the engine ran out of.
    var first_failure: ?anyerror = null;
    for (waiting.items) |asked| {
        // Only a file that did not come fails with a new error each time.
        const result: js_mod.modules.Loaded = if (make(self, load.tag, if (load.response) |*response| response else null)) |module|
            .{ .module = module }
        else |err| failed: {
            if (err != error.JsException) {
                first_failure = first_failure orelse err;
                vm.thrown = null;
                if (vm.throwJsError("Error", @errorName(err)) != error.JsException) vm.thrown = null;
            }
            break :failed .{ .failed = vm.thrown orelse .undefined };
        };
        vm.thrown = null;
        const held = .{if (result == .failed) result.failed else .undefined};
        const record = vm.hold(&held);
        vm.holds = &record;
        defer vm.holds = record.outer;
        st.js.finishLoad(asked, result) catch |err| {
            first_failure = first_failure orelse err;
        };
    }
    if (first_failure) |err| return err;
}

fn make(self: *BrowserEngine, place: usize, response: ?*const loads_mod.Response) !*Module {
    const st = self.state;
    const entry = st.modules.entries.items[place];
    if (entry.module) |known| return known;
    if (entry.failure != null) return again(self, place);
    const answer = response orelse return missing(self, entry.url);
    const has_type = switch (entry.kind) {
        .script => script_kinds.isScriptType(answer, .module),
        .json => script_kinds.isJsonType(answer),
        .text => true,
    };
    if (!answer.isOk() or !has_type) return missing(self, entry.url);
    const text = script_kinds.withoutMark(answer.body);
    const module = (switch (entry.kind) {
        .script => st.js.makeModule(text, place),
        .json => st.js.makeJsonModule(text, place),
        .text => st.js.makeTextModule(text, place),
    }) catch |err| return remember(self, place, err);
    st.modules.entries.items[place].module = module;
    if (!std.mem.eql(u8, answer.url, entry.url)) {
        const url = try st.allocator.dupe(u8, answer.url);
        st.allocator.free(st.modules.entries.items[place].url);
        st.modules.entries.items[place].url = url;
    }
    return module;
}

/// Keeps what was thrown because of a module, which is thrown again whenever something needs it.
fn remember(self: *BrowserEngine, place: usize, err: anyerror) anyerror {
    const st = self.state;
    const vm = &st.js.inner;
    if (err != error.JsException) return err;
    const errors = &st.bridge.interfaces.module_errors;
    try errors.append(vm.heap.alloc(), vm.thrown orelse .undefined);
    st.modules.entries.items[place].failure = errors.items.len - 1;
    return again(self, place);
}

fn again(self: *BrowserEngine, place: usize) anyerror {
    const vm = &self.state.js.inner;
    const thrown = self.state.bridge.interfaces.module_errors.items[self.state.modules.entries.items[place].failure.?];
    vm.thrown = thrown;
    vm.leaving = .{ .val = thrown, .is_muted = false, .thrower = .{ .realm = self.state.bridge.realm.id, .host = place } };
    return error.JsException;
}

fn missing(self: *BrowserEngine, url: []const u8) anyerror {
    self.state.modules.is_file_missing = true;
    return refuse(self, "Failed to fetch dynamically imported module: {s}", url);
}

fn refuse(self: *BrowserEngine, comptime format: []const u8, text: []const u8) anyerror {
    const st = self.state;
    const message = try std.fmt.allocPrint(st.allocator, format, .{text});
    defer st.allocator.free(message);
    return st.js.inner.throwJsError("TypeError", message);
}

/// The address that a specifier stands for. A bare name stands for none.
fn resolve(allocator: std.mem.Allocator, base: []const u8, specifier: []const u8) !?[]u8 {
    const is_relative = for ([_][]const u8{ "/", "./", "../" }) |start| {
        if (std.mem.startsWith(u8, specifier, start)) break true;
    } else false;
    if (!is_relative and !try js_mod.url.isAbsolute(allocator, specifier)) return null;
    // Nothing is relative to an address such as `about:blank` or `data:`.
    if (is_relative and std.mem.indexOf(u8, base, ":/") == null) return null;
    return loads_mod.resolveAgainst(allocator, base, specifier);
}

/// Fills `import.meta`.
fn describe(ctx: *anyopaque, module: *Module, meta: *js_mod.value.JsObject) js_mod.Error!void {
    const st: *EngineState = @ptrCast(@alignCast(ctx));
    const heap = &st.js.inner.heap;
    const url = try heap.newString(st.modules.entries.items[module.host].url);
    try meta.set(heap.alloc(), "url", .{ .string = url });
    try meta.set(heap.alloc(), "resolve", .{ .native_fn = try heap.newClosure("resolve", resolveFor, url, 1) });
}

fn resolveFor(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm: *js_mod.vm.Vm = @ptrCast(@alignCast(vm_ptr));
    const base: *js_mod.value.JsString = @ptrCast(@alignCast(ctx.?));
    const specifier = (try vm.valueToString(if (args.len > 0) args[0] else .undefined)).bytes;
    const url = try resolve(vm.backing, base.bytes, specifier) orelse {
        const message = try std.fmt.allocPrint(vm.backing, "Failed to execute 'resolve' on 'import.meta': " ++ unresolved, .{specifier});
        defer vm.backing.free(message);
        return vm.throwJsError("TypeError", message);
    };
    defer vm.backing.free(url);
    return .{ .string = try vm.heap.newString(url) };
}
