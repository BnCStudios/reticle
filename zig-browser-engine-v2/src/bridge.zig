const std = @import("std");
const dom_runtime_v2 = @import("dom_runtime_v2");
const js_v2 = @import("js_v2");
const console_mod = @import("console.zig");
const timers_mod = @import("timers.zig");
const net_v1 = @import("net_v1");
const storage_v2 = @import("storage_v2");
const devtools_mod = @import("devtools.zig");
const fetch_mod = @import("fetch.zig");
const storage_bindings_mod = @import("storage_bindings.zig");
const streaming_mod = @import("streaming.zig");
const forms_mod = @import("forms.zig");
const security_mod = @import("security.zig");
const html_v2 = @import("html_v2");
const css_v2 = @import("css_v2");
const modern_dom_css = @import("modern_dom_css.zig");

const Dom = dom_runtime_v2.Dom;
const NodeId = dom_runtime_v2.NodeId;
const EventDispatcher = dom_runtime_v2.EventDispatcher;
const DomEvent = dom_runtime_v2.Event;
const Value = js_v2.Value;
const Vm = js_v2.vm.Vm;
const JsObject = js_v2.value.JsObject;

pub const WrapperEntry = struct {
    node_id: NodeId,
    obj: *JsObject,
    last_text_content: []u8,
    last_inner_html: []u8,
    last_outer_html: []u8,
    last_class_name: []u8,
    last_id: []u8,
    last_value: []u8,

    fn deinit(self: *WrapperEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.last_text_content);
        allocator.free(self.last_inner_html);
        allocator.free(self.last_outer_html);
        allocator.free(self.last_class_name);
        allocator.free(self.last_id);
        allocator.free(self.last_value);
    }
};

pub const JsListener = struct {
    bridge: *Bridge,
    node_id: NodeId,
    callback: Value,
    in_use: bool = false,
};

pub const max_window_listeners: usize = 128;

pub const WindowListener = struct {
    event_type: []u8 = &.{},
    callback: Value = .undefined,
    in_use: bool = false,
};

pub const HostCallbacks = struct {
    ctx: ?*anyopaque = null,
    history_push_state: ?*const fn (?*anyopaque, []const u8, ?[]const u8, bool) anyerror!void = null,
    history_go: ?*const fn (?*anyopaque, i32) anyerror!bool = null,
    history_length: ?*const fn (?*anyopaque) usize = null,
    history_state_json: ?*const fn (?*anyopaque) ?[]const u8 = null,
    location_assign: ?*const fn (?*anyopaque, []const u8, bool) anyerror!void = null,
    location_reload: ?*const fn (?*anyopaque) anyerror!void = null,
    submit_form: ?*const fn (?*anyopaque, NodeId, ?NodeId, bool) anyerror!bool = null,
};

pub const Bridge = struct {
    allocator: std.mem.Allocator,
    dom: *Dom,
    events: *EventDispatcher,
    console: *console_mod.ConsoleRing,
    timers: *timers_mod.TimerQueue,
    js: *js_v2.Engine,
    profile: *storage_v2.ProfileSnapshot,
    storage_manager: *storage_v2.StorageManager,
    context_id: u64 = 1,
    current_origin: *storage_v2.Origin,
    current_url: *[]u8,
    epoch_s: *i64,
    devtools: *devtools_mod.DevToolsBridge,
    max_wrappers: usize,
    wrappers: std.ArrayList(WrapperEntry) = .empty,
    listeners: []JsListener,
    listener_count: usize = 0,
    doc_obj: ?*JsObject = null,
    window_obj: ?*JsObject = null,
    location_obj: ?*JsObject = null,
    history_obj: ?*JsObject = null,
    element_proto: ?*JsObject = null,
    class_list_proto: ?*JsObject = null,
    local_storage_obj: ?*JsObject = null,
    session_storage_obj: ?*JsObject = null,
    last_title: []u8 = &.{},
    last_cookie: []u8 = &.{},
    last_location_href: []u8 = &.{},
    ready_state: []const u8 = "loading",
    window_listeners: [max_window_listeners]WindowListener = @splat(.{}),
    host: HostCallbacks = .{},
    fetch_host: ?fetch_mod.FetchHost = null,
    storage_host: ?storage_bindings_mod.StorageBindingsHost = null,
    streaming_host: ?streaming_mod.StreamingHost = null,
    viewport_width_ptr: ?*const u32 = null,
    viewport_height_ptr: ?*const u32 = null,
    color_scheme_ptr: ?*const css_v2.ColorScheme = null,
    external_stylesheets: []const []const u8 = &.{},
    syncing: bool = false,

    pub fn init(
        allocator: std.mem.Allocator,
        dom: *Dom,
        events: *EventDispatcher,
        console: *console_mod.ConsoleRing,
        timers: *timers_mod.TimerQueue,
        js: *js_v2.Engine,
        profile: *storage_v2.ProfileSnapshot,
        current_origin: *storage_v2.Origin,
        current_url: *[]u8,
        epoch_s: *i64,
        devtools: *devtools_mod.DevToolsBridge,
        max_wrappers: usize,
        max_listeners: usize,
    ) !Bridge {
        std.debug.assert(max_wrappers > 0);
        std.debug.assert(max_listeners > 0);
        const listeners = try allocator.alloc(JsListener, max_listeners);
        for (listeners) |*l| {
            l.* = .{
                .bridge = undefined,
                .node_id = dom_runtime_v2.none,
                .callback = .undefined,
                .in_use = false,
            };
        }
        return .{
            .allocator = allocator,
            .dom = dom,
            .events = events,
            .console = console,
            .timers = timers,
            .js = js,
            .profile = profile,
            .storage_manager = &profile.storage,
            .current_origin = current_origin,
            .current_url = current_url,
            .epoch_s = epoch_s,
            .devtools = devtools,
            .max_wrappers = max_wrappers,
            .listeners = listeners,
        };
    }

    pub fn deinit(self: *Bridge) void {
        self.clearState();
        self.wrappers.deinit(self.allocator);
        self.allocator.free(self.listeners);
        self.* = undefined;
    }

    pub fn clearState(self: *Bridge) void {
        for (self.wrappers.items) |*w| w.deinit(self.allocator);
        self.wrappers.clearRetainingCapacity();
        for (self.listeners) |*l| l.in_use = false;
        self.listener_count = 0;
        if (self.last_title.len > 0) {
            self.allocator.free(self.last_title);
            self.last_title = &.{};
        }
        if (self.last_cookie.len > 0) {
            self.allocator.free(self.last_cookie);
            self.last_cookie = &.{};
        }
        if (self.last_location_href.len > 0) {
            self.allocator.free(self.last_location_href);
            self.last_location_href = &.{};
        }
        for (&self.window_listeners) |*wl| {
            if (wl.in_use and wl.event_type.len > 0) {
                self.allocator.free(wl.event_type);
            }
            wl.* = .{};
        }
        self.doc_obj = null;
        self.window_obj = null;
        self.location_obj = null;
        self.history_obj = null;
        self.element_proto = null;
        self.class_list_proto = null;
        self.local_storage_obj = null;
        self.session_storage_obj = null;
        self.ready_state = "loading";
        if (self.fetch_host) |*fh| fh.clearProtos();
        if (self.storage_host) |*sh| sh.clearRuntime();
        if (self.streaming_host) |*sth| sth.state.clearRuntime();
        self.syncing = false;
    }

    pub fn install(self: *Bridge) !void {
        const vm = &self.js.inner;
        const ha = vm.heap.alloc();

        // 1. console.log / info / warn / error -> ConsoleRing
        const console_obj = try vm.heap.newObject(vm.object_proto);
        try addHostMethod(vm, console_obj, "log", self, jsConsoleLog);
        try addHostMethod(vm, console_obj, "info", self, jsConsoleInfo);
        try addHostMethod(vm, console_obj, "warn", self, jsConsoleWarn);
        try addHostMethod(vm, console_obj, "error", self, jsConsoleError);
        try vm.setGlobal("console", .{ .object = console_obj });

        // 2. Timers, microtasks, and animation frames -> TimerQueue & VM microtask queue
        try vm.defineHostFn("setTimeout", self, jsSetTimeout);
        try vm.defineHostFn("clearTimeout", self, jsClearTimeout);
        try vm.defineHostFn("setInterval", self, jsSetInterval);
        try vm.defineHostFn("clearInterval", self, jsClearInterval);
        try vm.defineHostFn("queueMicrotask", self, jsQueueMicrotask);
        try vm.defineHostFn("requestAnimationFrame", self, jsRequestAnimationFrame);
        try vm.defineHostFn("cancelAnimationFrame", self, jsCancelAnimationFrame);

        // 3. Event & StorageEvent constructors
        try vm.defineHostFn("Event", self, jsEventCtor);
        try vm.defineHostFn("StorageEvent", self, jsStorageEventCtor);

        // 4. Shared prototypes for Element and classList
        const class_list_proto = try vm.heap.newObject(vm.object_proto);
        try addHostMethod(vm, class_list_proto, "add", self, jsClassListAdd);
        try addHostMethod(vm, class_list_proto, "remove", self, jsClassListRemove);
        try addHostMethod(vm, class_list_proto, "toggle", self, jsClassListToggle);
        try addHostMethod(vm, class_list_proto, "contains", self, jsClassListContains);
        self.class_list_proto = class_list_proto;

        const elem_proto = try vm.heap.newObject(vm.object_proto);
        try addHostMethod(vm, elem_proto, "appendChild", self, jsElemAppendChild);
        try addHostMethod(vm, elem_proto, "removeChild", self, jsElemRemoveChild);
        try addHostMethod(vm, elem_proto, "getAttribute", self, jsElemGetAttribute);
        try addHostMethod(vm, elem_proto, "setAttribute", self, jsElemSetAttribute);
        try addHostMethod(vm, elem_proto, "removeAttribute", self, jsElemRemoveAttribute);
        try addHostMethod(vm, elem_proto, "addEventListener", self, jsElemAddEventListener);
        try addHostMethod(vm, elem_proto, "dispatchEvent", self, jsElemDispatchEvent);
        try addHostMethod(vm, elem_proto, "getElementById", self, jsDocGetElementById);
        try addHostMethod(vm, elem_proto, "querySelector", self, jsDocQuerySelector);
        try addHostMethod(vm, elem_proto, "querySelectorAll", self, jsDocQuerySelectorAll);
        try addHostMethod(vm, elem_proto, "insertAdjacentHTML", self, jsElemInsertAdjacentHtml);
        try addHostMethod(vm, elem_proto, "getHTML", self, jsElemGetHtml);
        try addHostMethod(vm, elem_proto, "attachShadow", self, jsElemAttachShadow);
        try addHostMethod(vm, elem_proto, "checkValidity", self, jsElemCheckValidity);
        try addHostMethod(vm, elem_proto, "reportValidity", self, jsElemReportValidity);
        try addHostMethod(vm, elem_proto, "submit", self, jsFormSubmit);
        try addHostMethod(vm, elem_proto, "requestSubmit", self, jsFormRequestSubmit);
        self.element_proto = elem_proto;

        // 5. document object
        const doc_obj = try vm.heap.newObject(vm.object_proto);
        try addHostMethod(vm, doc_obj, "getElementById", self, jsDocGetElementById);
        try addHostMethod(vm, doc_obj, "querySelector", self, jsDocQuerySelector);
        try addHostMethod(vm, doc_obj, "querySelectorAll", self, jsDocQuerySelectorAll);
        try addHostMethod(vm, doc_obj, "createElement", self, jsDocCreateElement);
        try addHostMethod(vm, doc_obj, "addEventListener", self, jsElemAddEventListener);
        try addHostMethod(vm, doc_obj, "dispatchEvent", self, jsElemDispatchEvent);
        try doc_obj.set(ha, "__zbe_nid", .{ .number = @floatFromInt(self.dom.root) });

        const cur_title = try self.readDomTitleAlloc();
        if (self.last_title.len > 0) self.allocator.free(self.last_title);
        self.last_title = cur_title;
        try doc_obj.set(ha, "title", .{ .string = try vm.heap.newString(self.last_title) });
        try doc_obj.set(ha, "readyState", .{ .string = try vm.heap.newString(self.ready_state) });

        if (self.dom.body_id != dom_runtime_v2.none) {
            const body_val = try self.wrapNode(self.dom.body_id);
            try doc_obj.set(ha, "body", body_val);
        } else {
            try doc_obj.set(ha, "body", .null_val);
        }
        if (self.dom.html_id != dom_runtime_v2.none) {
            const html_val = try self.wrapNode(self.dom.html_id);
            try doc_obj.set(ha, "documentElement", html_val);
        } else {
            try doc_obj.set(ha, "documentElement", .null_val);
        }

        self.doc_obj = doc_obj;
        try self.refreshDocumentCookie();
        try vm.setGlobal("document", .{ .object = doc_obj });
        try vm.defineHostFn("__zbe_getCookie", self, jsDocumentCookieGet);
        try vm.defineHostFn("__zbe_setCookie", self, jsDocumentCookieSet);

        // 6. localStorage and sessionStorage
        const storage_proto = try vm.heap.newObject(vm.object_proto);
        try addHostMethod(vm, storage_proto, "getItem", self, jsStorageGetItem);
        try addHostMethod(vm, storage_proto, "setItem", self, jsStorageSetItem);
        try addHostMethod(vm, storage_proto, "removeItem", self, jsStorageRemoveItem);
        try addHostMethod(vm, storage_proto, "clear", self, jsStorageClear);
        try addHostMethod(vm, storage_proto, "key", self, jsStorageKey);

        const local_obj = try vm.heap.newObject(storage_proto);
        try local_obj.set(ha, "__zbe_storage_area", .{ .number = 0 });
        self.local_storage_obj = local_obj;
        try vm.setGlobal("localStorage", .{ .object = local_obj });

        const session_obj = try vm.heap.newObject(storage_proto);
        try session_obj.set(ha, "__zbe_storage_area", .{ .number = 1 });
        self.session_storage_obj = session_obj;
        try vm.setGlobal("sessionStorage", .{ .object = session_obj });

        try self.refreshStorageLengths();

        // 7. location object (full WHATWG Location properties & methods)
        const loc_obj = try vm.heap.newObject(vm.object_proto);
        try addHostMethod(vm, loc_obj, "assign", self, jsLocationAssign);
        try addHostMethod(vm, loc_obj, "replace", self, jsLocationReplace);
        try addHostMethod(vm, loc_obj, "reload", self, jsLocationReload);
        try addHostMethod(vm, loc_obj, "toString", self, jsLocationToString);
        self.location_obj = loc_obj;
        try self.refreshLocationObject();
        try vm.setGlobal("location", .{ .object = loc_obj });

        // 8. history object
        const hist_obj = try vm.heap.newObject(vm.object_proto);
        try addHostMethod(vm, hist_obj, "pushState", self, jsHistoryPushState);
        try addHostMethod(vm, hist_obj, "replaceState", self, jsHistoryReplaceState);
        try addHostMethod(vm, hist_obj, "back", self, jsHistoryBack);
        try addHostMethod(vm, hist_obj, "forward", self, jsHistoryForward);
        try addHostMethod(vm, hist_obj, "go", self, jsHistoryGo);
        self.history_obj = hist_obj;
        try self.refreshHistoryObject();
        try vm.setGlobal("history", .{ .object = hist_obj });

        // 9. window / self global object
        const win_obj = try vm.heap.newObject(vm.object_proto);
        try addHostMethod(vm, win_obj, "addEventListener", self, jsWindowAddEventListener);
        try addHostMethod(vm, win_obj, "removeEventListener", self, jsWindowRemoveEventListener);
        try addHostMethod(vm, win_obj, "dispatchEvent", self, jsWindowDispatchEvent);
        try addHostMethod(vm, win_obj, "getComputedStyle", self, jsWindowGetComputedStyle);
        try addHostMethod(vm, win_obj, "matchMedia", self, jsWindowMatchMedia);
        try win_obj.set(ha, "document", .{ .object = doc_obj });
        try win_obj.set(ha, "location", .{ .object = loc_obj });
        try win_obj.set(ha, "history", .{ .object = hist_obj });
        try win_obj.set(ha, "localStorage", .{ .object = local_obj });
        try win_obj.set(ha, "sessionStorage", .{ .object = session_obj });
        try win_obj.set(ha, "console", .{ .object = console_obj });
        try win_obj.set(ha, "window", .{ .object = win_obj });
        try win_obj.set(ha, "self", .{ .object = win_obj });
        try win_obj.set(ha, "onpopstate", .null_val);
        try win_obj.set(ha, "onload", .null_val);
        try win_obj.set(ha, "onbeforeunload", .null_val);
        try win_obj.set(ha, "onstorage", .null_val);
        if (vm.global_env.get("setTimeout")) |v| try win_obj.set(ha, "setTimeout", v);
        if (vm.global_env.get("clearTimeout")) |v| try win_obj.set(ha, "clearTimeout", v);
        if (vm.global_env.get("setInterval")) |v| try win_obj.set(ha, "setInterval", v);
        if (vm.global_env.get("clearInterval")) |v| try win_obj.set(ha, "clearInterval", v);
        if (vm.global_env.get("queueMicrotask")) |v| try win_obj.set(ha, "queueMicrotask", v);
        if (vm.global_env.get("requestAnimationFrame")) |v| try win_obj.set(ha, "requestAnimationFrame", v);
        if (vm.global_env.get("cancelAnimationFrame")) |v| try win_obj.set(ha, "cancelAnimationFrame", v);
        if (vm.global_env.get("URL")) |v| try win_obj.set(ha, "URL", v);
        if (vm.global_env.get("URLSearchParams")) |v| try win_obj.set(ha, "URLSearchParams", v);
        self.window_obj = win_obj;
        try vm.setGlobal("window", .{ .object = win_obj });
        try vm.setGlobal("self", .{ .object = win_obj });
        try vm.defineHostFn("addEventListener", self, jsWindowAddEventListener);
        try vm.defineHostFn("removeEventListener", self, jsWindowRemoveEventListener);
        try vm.defineHostFn("getComputedStyle", self, jsWindowGetComputedStyle);
        try vm.defineHostFn("matchMedia", self, jsWindowMatchMedia);

        // 10. Fetch, Headers, Request, Response, AbortController, AbortSignal, FormData
        if (self.fetch_host) |*fh| {
            fh.refresh_cookie_ctx = self;
            fh.refresh_cookie_fn = bridgeRefreshCookieCb;
            fh.sync_dom_fn = bridgeSyncDomCb;
            try fetch_mod.installApis(fh);
            if (vm.global_env.get("fetch")) |fv| try win_obj.set(ha, "fetch", fv);
        }

        // 11. CacheStorage (`caches`) & IndexedDB-lite (`indexedDB`, `IDBKeyRange`)
        if (self.storage_host) |*sh| {
            try storage_bindings_mod.installApis(sh, win_obj);
        }

        // 12. Streaming (`EventSource`, `WebSocket`)
        if (self.streaming_host) |*sth| {
            try streaming_mod.installApis(sth, win_obj);
        }
    }

    pub fn setReadyState(self: *Bridge, state_name: []const u8) !void {
        self.ready_state = state_name;
        if (self.doc_obj) |doc_obj| {
            const vm = &self.js.inner;
            try doc_obj.set(vm.heap.alloc(), "readyState", .{ .string = try vm.heap.newString(state_name) });
        }
    }

    pub fn refreshLocationObject(self: *Bridge) !void {
        const loc_obj = self.location_obj orelse return;
        const vm = &self.js.inner;
        const ha = vm.heap.alloc();
        const raw = self.current_url.*;

        const href_dup = try self.allocator.dupe(u8, raw);
        if (self.last_location_href.len > 0) self.allocator.free(self.last_location_href);
        self.last_location_href = href_dup;

        try loc_obj.set(ha, "href", .{ .string = try vm.heap.newString(raw) });
        const origin_str = try self.current_origin.serialize(self.allocator);
        defer self.allocator.free(origin_str);
        try loc_obj.set(ha, "origin", .{ .string = try vm.heap.newString(origin_str) });

        if (net_v1.url.Url.parse(raw)) |u| {
            const proto = if (u.scheme == .https) "https:" else "http:";
            try loc_obj.set(ha, "protocol", .{ .string = try vm.heap.newString(proto) });
            try loc_obj.set(ha, "hostname", .{ .string = try vm.heap.newString(u.host()) });
            var port_buf: [8]u8 = undefined;
            const port_s: []const u8 = if (u.port == u.scheme.defaultPort())
                ""
            else
                std.fmt.bufPrint(&port_buf, "{d}", .{u.port}) catch "";
            try loc_obj.set(ha, "port", .{ .string = try vm.heap.newString(port_s) });
            if (port_s.len > 0) {
                const host_s = try std.fmt.allocPrint(self.allocator, "{s}:{s}", .{ u.host(), port_s });
                defer self.allocator.free(host_s);
                try loc_obj.set(ha, "host", .{ .string = try vm.heap.newString(host_s) });
            } else {
                try loc_obj.set(ha, "host", .{ .string = try vm.heap.newString(u.host()) });
            }
            try loc_obj.set(ha, "pathname", .{ .string = try vm.heap.newString(u.path()) });
            if (u.query()) |q| {
                const search_s = try std.fmt.allocPrint(self.allocator, "?{s}", .{q});
                defer self.allocator.free(search_s);
                try loc_obj.set(ha, "search", .{ .string = try vm.heap.newString(search_s) });
            } else {
                try loc_obj.set(ha, "search", .{ .string = try vm.heap.newString("") });
            }
            if (u.fragment()) |frag| {
                const hash_s = try std.fmt.allocPrint(self.allocator, "#{s}", .{frag});
                defer self.allocator.free(hash_s);
                try loc_obj.set(ha, "hash", .{ .string = try vm.heap.newString(hash_s) });
            } else {
                try loc_obj.set(ha, "hash", .{ .string = try vm.heap.newString("") });
            }
        } else |_| {
            try loc_obj.set(ha, "protocol", .{ .string = try vm.heap.newString("about:") });
            try loc_obj.set(ha, "host", .{ .string = try vm.heap.newString("") });
            try loc_obj.set(ha, "hostname", .{ .string = try vm.heap.newString("") });
            try loc_obj.set(ha, "port", .{ .string = try vm.heap.newString("") });
            try loc_obj.set(ha, "pathname", .{ .string = try vm.heap.newString(if (std.mem.startsWith(u8, raw, "about:")) raw[6..] else raw) });
            try loc_obj.set(ha, "search", .{ .string = try vm.heap.newString("") });
            try loc_obj.set(ha, "hash", .{ .string = try vm.heap.newString("") });
        }
    }

    pub fn refreshHistoryObject(self: *Bridge) !void {
        const hist_obj = self.history_obj orelse return;
        const vm = &self.js.inner;
        const ha = vm.heap.alloc();
        const len_val: usize = if (self.host.history_length) |f| f(self.host.ctx) else 0;
        try hist_obj.set(ha, "length", .{ .number = @floatFromInt(len_val) });

        const state_json = if (self.host.history_state_json) |f| f(self.host.ctx) else null;
        const state_val = try self.parseJsonToJsValue(state_json);
        try hist_obj.set(ha, "state", state_val);
    }

    pub fn parseJsonToJsValue(self: *Bridge, json_opt: ?[]const u8) !Value {
        const raw = json_opt orelse return .null_val;
        if (raw.len == 0 or std.mem.eql(u8, raw, "null")) return .null_val;
        const vm = &self.js.inner;
        if (vm.global_env.get("JSON")) |json_obj| {
            if (json_obj == .object) {
                if (json_obj.object.get("parse")) |parse_fn| {
                    const s = try vm.heap.newString(raw);
                    return vm.callValue(parse_fn, json_obj, &.{.{ .string = s }}) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        else => .null_val,
                    };
                }
            }
        }
        return .null_val;
    }

    pub fn stringifyJsValueAlloc(self: *Bridge, val: Value) ![]u8 {
        if (val == .undefined or val == .null_val) return self.allocator.dupe(u8, "null");
        const vm = &self.js.inner;
        if (vm.global_env.get("JSON")) |json_obj| {
            if (json_obj == .object) {
                if (json_obj.object.get("stringify")) |str_fn| {
                    const res = vm.callValue(str_fn, json_obj, &.{val}) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        else => return self.allocator.dupe(u8, "null"),
                    };
                    if (res == .string) return self.allocator.dupe(u8, res.string.bytes);
                }
            }
        }
        return self.allocator.dupe(u8, "null");
    }

    pub fn dispatchDocumentLifecycleEvent(self: *Bridge, event_type: []const u8) !void {
        if (self.dom.root == dom_runtime_v2.none) return;
        var ev = DomEvent{
            .type_name = event_type,
            .bubbles = true,
            .cancelable = false,
        };
        _ = self.events.dispatch(self.dom, self.dom.root, &ev) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
        try self.dispatchWindowEvent(event_type, null);
    }

    pub fn dispatchWindowEvent(self: *Bridge, event_type: []const u8, state_json: ?[]const u8) !void {
        const win_obj = self.window_obj orelse return;
        const vm = &self.js.inner;
        const ha = vm.heap.alloc();

        try self.syncWrappersToDom();

        const ev_obj = try vm.heap.newObject(vm.object_proto);
        try ev_obj.set(ha, "type", .{ .string = try vm.heap.newString(event_type) });
        try ev_obj.set(ha, "target", .{ .object = win_obj });
        try ev_obj.set(ha, "currentTarget", .{ .object = win_obj });
        try ev_obj.set(ha, "bubbles", .{ .bool_val = false });
        try ev_obj.set(ha, "cancelable", .{ .bool_val = std.mem.eql(u8, event_type, "beforeunload") });
        try ev_obj.set(ha, "defaultPrevented", .{ .bool_val = false });
        if (std.mem.eql(u8, event_type, "popstate")) {
            const st_val = try self.parseJsonToJsValue(state_json);
            try ev_obj.set(ha, "state", st_val);
        }

        // Fire inline property handler (onpopstate / onload / onbeforeunload)
        const prop_name: ?[]const u8 = if (std.mem.eql(u8, event_type, "popstate"))
            "onpopstate"
        else if (std.mem.eql(u8, event_type, "load"))
            "onload"
        else if (std.mem.eql(u8, event_type, "beforeunload"))
            "onbeforeunload"
        else
            null;
        if (prop_name) |pn| {
            if (win_obj.getOwn(pn)) |cb| {
                if (cb == .function or cb == .native_fn) {
                    vm.resetInstructionCount();
                    _ = vm.callValue(cb, .{ .object = win_obj }, &.{.{ .object = ev_obj }}) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        else => {},
                    };
                    vm.drainMicrotasks() catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        else => {},
                    };
                }
            }
        }

        // Snapshot matching listeners so handlers can mutate listeners safely.
        var cbs: [max_window_listeners]Value = undefined;
        var count: usize = 0;
        for (self.window_listeners) |wl| {
            if (wl.in_use and std.mem.eql(u8, wl.event_type, event_type)) {
                cbs[count] = wl.callback;
                count += 1;
            }
        }
        for (cbs[0..count]) |cb| {
            vm.resetInstructionCount();
            _ = vm.callValue(cb, .{ .object = win_obj }, &.{.{ .object = ev_obj }}) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {},
            };
            vm.drainMicrotasks() catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {},
            };
        }
        try self.syncWrappersToDom();
    }

    pub fn dispatchStorageEvent(self: *Bridge, ev: *const storage_v2.StorageEvent) !void {
        const win_obj = self.window_obj orelse return;
        const vm = &self.js.inner;
        const ha = vm.heap.alloc();

        const ev_obj = try vm.heap.newObject(vm.object_proto);
        try ev_obj.set(ha, "type", .{ .string = try vm.heap.newString("storage") });
        try ev_obj.set(ha, "target", .{ .object = win_obj });
        try ev_obj.set(ha, "currentTarget", .{ .object = win_obj });
        try ev_obj.set(ha, "bubbles", .{ .bool_val = false });
        try ev_obj.set(ha, "cancelable", .{ .bool_val = false });
        if (ev.key) |k| {
            try ev_obj.set(ha, "key", .{ .string = try vm.heap.newString(k) });
        } else {
            try ev_obj.set(ha, "key", .null_val);
        }
        if (ev.old_value) |ov| {
            try ev_obj.set(ha, "oldValue", .{ .string = try vm.heap.newString(ov) });
        } else {
            try ev_obj.set(ha, "oldValue", .null_val);
        }
        if (ev.new_value) |nv| {
            try ev_obj.set(ha, "newValue", .{ .string = try vm.heap.newString(nv) });
        } else {
            try ev_obj.set(ha, "newValue", .null_val);
        }
        if (ev.url) |u| {
            try ev_obj.set(ha, "url", .{ .string = try vm.heap.newString(u) });
        } else {
            try ev_obj.set(ha, "url", .{ .string = try vm.heap.newString("") });
        }
        const area_obj = if (ev.area == .local) self.local_storage_obj else self.session_storage_obj;
        try ev_obj.set(ha, "storageArea", if (area_obj) |ao| .{ .object = ao } else .null_val);

        if (win_obj.getOwn("onstorage")) |cb| {
            if (cb == .function or cb == .native_fn) {
                vm.resetInstructionCount();
                _ = vm.callValue(cb, .{ .object = win_obj }, &.{.{ .object = ev_obj }}) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => {},
                };
                vm.drainMicrotasks() catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => {},
                };
            }
        }

        var cbs: [max_window_listeners]Value = undefined;
        var count: usize = 0;
        for (self.window_listeners) |wl| {
            if (wl.in_use and std.mem.eql(u8, wl.event_type, "storage")) {
                cbs[count] = wl.callback;
                count += 1;
            }
        }
        for (cbs[0..count]) |cb| {
            vm.resetInstructionCount();
            _ = vm.callValue(cb, .{ .object = win_obj }, &.{.{ .object = ev_obj }}) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {},
            };
            vm.drainMicrotasks() catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {},
            };
        }
        try self.syncWrappersToDom();
    }

    pub fn refreshDocumentCookie(self: *Bridge) !void {
        const doc_obj = self.doc_obj orelse return;
        const vm = &self.js.inner;
        const cookie_hdr = try self.profile.cookies.cookieHeaderAlloc(
            self.allocator,
            self.current_url.*,
            self.epoch_s.*,
            .{ .is_http_api = false, .is_same_site = true },
        );
        if (self.last_cookie.len > 0) self.allocator.free(self.last_cookie);
        self.last_cookie = cookie_hdr;
        try doc_obj.set(vm.heap.alloc(), "cookie", .{ .string = try vm.heap.newString(self.last_cookie) });
    }

    pub fn refreshStorageLengths(self: *Bridge) !void {
        const vm = &self.js.inner;
        const ha = vm.heap.alloc();
        if (self.local_storage_obj) |obj| {
            const n = self.storage_manager.length(.local, self.current_origin) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => 0,
            };
            try obj.set(ha, "length", .{ .number = @floatFromInt(n) });
        }
        if (self.session_storage_obj) |obj| {
            const n = self.storage_manager.length(.session, self.current_origin) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => 0,
            };
            try obj.set(ha, "length", .{ .number = @floatFromInt(n) });
        }
    }

    /// Commits any JS property assignments (`textContent`, `innerHTML`, `className`,
    /// `id`, `value`, `document.title`) back into `dom_runtime_v2.Dom`.
    pub fn syncWrappersToDom(self: *Bridge) !void {
        if (self.syncing) return;
        self.syncing = true;
        defer self.syncing = false;

        const vm = &self.js.inner;

        // 1. Sync document.title and document.cookie
        if (self.doc_obj) |doc_obj| {
            if (doc_obj.getOwn("title")) |tval| {
                const tstr = try vm.valueToString(tval);
                if (!std.mem.eql(u8, tstr.bytes, self.last_title)) {
                    try self.writeDomTitle(tstr.bytes);
                    const dup = try self.allocator.dupe(u8, tstr.bytes);
                    if (self.last_title.len > 0) self.allocator.free(self.last_title);
                    self.last_title = dup;
                }
            }
            if (doc_obj.getOwn("cookie")) |cval| {
                const cstr = try vm.valueToString(cval);
                if (!std.mem.eql(u8, cstr.bytes, self.last_cookie)) {
                    _ = try self.profile.cookies.setCookie(
                        self.current_url.*,
                        cstr.bytes,
                        self.epoch_s.*,
                        false,
                    );
                    self.devtools.trace.record(
                        self.epoch_s.*,
                        self.timers.now_ms,
                        .cookie,
                        "document.cookie.set",
                        self.current_url.*,
                    ) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                    };
                    try self.refreshDocumentCookie();
                }
            }
        }

        // 2. Sync each wrapped element (index loop to avoid slice invalidation)
        var w_idx: usize = 0;
        while (w_idx < self.wrappers.items.len) : (w_idx += 1) {
            const w = &self.wrappers.items[w_idx];
            if (self.dom.get(w.node_id) == null) continue;

            var html_changed = false;
            if (w.obj.getOwn("innerHTML")) |ih_val| {
                const ih_str = try vm.valueToString(ih_val);
                if (!std.mem.eql(u8, ih_str.bytes, w.last_inner_html)) {
                    modern_dom_css.setInnerHtmlWithFragment(self.allocator, self.dom, w.node_id, ih_str.bytes) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        else => {},
                    };
                    html_changed = true;
                }
            }

            if (!html_changed) {
                if (w.obj.getOwn("outerHTML")) |oh_val| {
                    const oh_str = try vm.valueToString(oh_val);
                    if (!std.mem.eql(u8, oh_str.bytes, w.last_outer_html)) {
                        modern_dom_css.setOuterHtmlWithFragment(self.allocator, self.dom, w.node_id, oh_str.bytes) catch |err| switch (err) {
                            error.OutOfMemory => return error.OutOfMemory,
                            else => {},
                        };
                        html_changed = true;
                    }
                }
            }

            if (!html_changed) {
                if (w.obj.getOwn("textContent")) |tc_val| {
                    const tc_str = try vm.valueToString(tc_val);
                    if (!std.mem.eql(u8, tc_str.bytes, w.last_text_content)) {
                        self.dom.setTextContent(w.node_id, tc_str.bytes) catch |err| switch (err) {
                            error.OutOfMemory => return error.OutOfMemory,
                            else => {},
                        };
                    }
                }
            }

            if (w.obj.getOwn("className")) |cn_val| {
                const cn_str = try vm.valueToString(cn_val);
                if (!std.mem.eql(u8, cn_str.bytes, w.last_class_name)) {
                    self.dom.setAttribute(w.node_id, "class", cn_str.bytes) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        else => {},
                    };
                }
            }

            if (w.obj.getOwn("id")) |id_val| {
                const id_str = try vm.valueToString(id_val);
                if (!std.mem.eql(u8, id_str.bytes, w.last_id)) {
                    self.dom.setAttribute(w.node_id, "id", id_str.bytes) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        else => {},
                    };
                }
            }

            if (w.obj.getOwn("value")) |v_val| {
                const v_str = try vm.valueToString(v_val);
                if (!std.mem.eql(u8, v_str.bytes, w.last_value)) {
                    dom_runtime_v2.forms.setValue(self.dom, w.node_id, v_str.bytes) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        else => {},
                    };
                }
            }

            try self.refreshWrapperEntryByIndex(w_idx);
        }

        // 3. Detect `location.href = "..."` assignment
        if (self.location_obj) |loc_obj| {
            if (loc_obj.getOwn("href")) |hv| {
                const hstr = try vm.valueToString(hv);
                if (!std.mem.eql(u8, hstr.bytes, self.last_location_href)) {
                    const target = try self.allocator.dupe(u8, hstr.bytes);
                    defer self.allocator.free(target);
                    if (self.host.location_assign) |assign_fn| {
                        self.syncing = false;
                        assign_fn(self.host.ctx, target, false) catch |err| switch (err) {
                            error.OutOfMemory => return error.OutOfMemory,
                            else => {},
                        };
                        return;
                    }
                }
            }
        }
    }

    pub fn refreshAllWrappers(self: *Bridge) !void {
        var idx: usize = 0;
        while (idx < self.wrappers.items.len) : (idx += 1) {
            try self.refreshWrapperEntryByIndex(idx);
        }
        if (self.doc_obj) |doc_obj| {
            const vm = &self.js.inner;
            const cur_title = try self.readDomTitleAlloc();
            if (self.last_title.len > 0) self.allocator.free(self.last_title);
            self.last_title = cur_title;
            try doc_obj.set(vm.heap.alloc(), "title", .{ .string = try vm.heap.newString(self.last_title) });
            try self.refreshDocumentCookie();
        }
        try self.refreshStorageLengths();
    }

    fn findWrapperObj(self: *const Bridge, node_id: NodeId) ?*JsObject {
        for (self.wrappers.items) |w| {
            if (w.node_id == node_id) return w.obj;
        }
        return null;
    }

    pub fn wrapNode(self: *Bridge, node_id: NodeId) anyerror!Value {
        if (node_id == dom_runtime_v2.none or self.dom.get(node_id) == null) {
            return .null_val;
        }
        for (self.wrappers.items, 0..) |w, idx| {
            if (w.node_id == node_id) {
                try self.refreshWrapperEntryByIndex(idx);
                return .{ .object = self.wrappers.items[idx].obj };
            }
        }
        if (self.wrappers.items.len >= self.max_wrappers) {
            return error.HeapLimitExceeded;
        }

        const vm = &self.js.inner;
        const ha = vm.heap.alloc();
        const obj = try vm.heap.newObject(self.element_proto);
        try obj.set(ha, "__zbe_nid", .{ .number = @floatFromInt(node_id) });

        const n = self.dom.get(node_id).?;
        var upper_buf: [64]u8 = undefined;
        const tag_len = @min(n.tag.len, upper_buf.len);
        for (n.tag[0..tag_len], 0..) |c, i| upper_buf[i] = std.ascii.toUpper(c);
        try obj.set(ha, "tagName", .{ .string = try vm.heap.newString(upper_buf[0..tag_len]) });

        const cl_obj = try vm.heap.newObject(self.class_list_proto);
        try cl_obj.set(ha, "__zbe_nid", .{ .number = @floatFromInt(node_id) });
        try obj.set(ha, "classList", .{ .object = cl_obj });

        const entry = WrapperEntry{
            .node_id = node_id,
            .obj = obj,
            .last_text_content = &.{},
            .last_inner_html = &.{},
            .last_outer_html = &.{},
            .last_class_name = &.{},
            .last_id = &.{},
            .last_value = &.{},
        };
        try self.wrappers.append(self.allocator, entry);
        const new_idx = self.wrappers.items.len - 1;
        errdefer {
            var popped = self.wrappers.pop();
            if (popped) |*p| p.deinit(self.allocator);
        }

        try self.refreshWrapperEntryByIndex(new_idx);
        return .{ .object = obj };
    }

    fn refreshWrapperEntryByIndex(self: *Bridge, idx: usize) !void {
        const vm = &self.js.inner;
        const ha = vm.heap.alloc();
        const node_id = self.wrappers.items[idx].node_id;
        const obj = self.wrappers.items[idx].obj;

        const tc = self.dom.getTextContent(self.allocator, node_id) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
        };
        self.allocator.free(self.wrappers.items[idx].last_text_content);
        self.wrappers.items[idx].last_text_content = tc;
        try obj.set(ha, "textContent", .{ .string = try vm.heap.newString(tc) });

        const ih = modern_dom_css.serializeInnerHtmlAlloc(self.allocator, self.dom, node_id, .{}, &.{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => try self.allocator.dupe(u8, ""),
        };
        self.allocator.free(self.wrappers.items[idx].last_inner_html);
        self.wrappers.items[idx].last_inner_html = ih;
        try obj.set(ha, "innerHTML", .{ .string = try vm.heap.newString(ih) });

        const oh = modern_dom_css.serializeOuterHtmlAlloc(self.allocator, self.dom, node_id, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => try self.allocator.dupe(u8, ""),
        };
        self.allocator.free(self.wrappers.items[idx].last_outer_html);
        self.wrappers.items[idx].last_outer_html = oh;
        try obj.set(ha, "outerHTML", .{ .string = try vm.heap.newString(oh) });

        const cls = self.dom.getAttribute(node_id, "class") orelse "";
        const cls_dup = try self.allocator.dupe(u8, cls);
        self.allocator.free(self.wrappers.items[idx].last_class_name);
        self.wrappers.items[idx].last_class_name = cls_dup;
        try obj.set(ha, "className", .{ .string = try vm.heap.newString(cls_dup) });

        const id_str = self.dom.getAttribute(node_id, "id") orelse "";
        const id_dup = try self.allocator.dupe(u8, id_str);
        self.allocator.free(self.wrappers.items[idx].last_id);
        self.wrappers.items[idx].last_id = id_dup;
        try obj.set(ha, "id", .{ .string = try vm.heap.newString(id_dup) });

        const val_str = dom_runtime_v2.forms.getValue(self.dom, self.allocator, node_id) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidNode => try self.allocator.dupe(u8, ""),
        };
        self.allocator.free(self.wrappers.items[idx].last_value);
        self.wrappers.items[idx].last_value = val_str;
        try obj.set(ha, "value", .{ .string = try vm.heap.newString(val_str) });

        if (self.dom.get(node_id)) |node| {
            if (node.isShadowRoot()) {
                const mode_str: []const u8 = switch (node.shadow_mode) {
                    .open => "open",
                    .closed => "closed",
                };
                try obj.set(ha, "mode", .{ .string = try vm.heap.newString(mode_str) });
                try obj.set(ha, "delegatesFocus", .{ .bool_val = node.shadow_delegates_focus });
                try obj.set(ha, "clonable", .{ .bool_val = node.shadow_clonable });
                try obj.set(ha, "serializable", .{ .bool_val = node.shadow_serializable });
                if (self.findWrapperObj(node.shadow_host)) |host_obj| {
                    try obj.set(ha, "host", .{ .object = host_obj });
                } else {
                    try obj.set(ha, "host", .null_val);
                }
            } else if (self.dom.shadowRoot(node_id)) |sr_id| {
                // WHATWG DOM: element.shadowRoot returns the ShadowRoot only when mode == "open".
                if (self.dom.shadowMode(sr_id) == .open) {
                    const sr_val: Value = if (self.findWrapperObj(sr_id)) |existing|
                        .{ .object = existing }
                    else
                        try self.wrapNode(sr_id);
                    try obj.set(ha, "shadowRoot", sr_val);
                } else {
                    try obj.set(ha, "shadowRoot", .null_val);
                }
            } else {
                try obj.set(ha, "shadowRoot", .null_val);
            }
        }
    }

    pub fn readDomTitleAlloc(self: *const Bridge) ![]u8 {
        const titles = try self.dom.getElementsByTagName(self.allocator, "title");
        defer self.allocator.free(titles);
        if (titles.len > 0) {
            return self.dom.getTextContent(self.allocator, titles[0]);
        }
        return self.allocator.dupe(u8, "");
    }

    fn writeDomTitle(self: *Bridge, new_title: []const u8) !void {
        const titles = try self.dom.getElementsByTagName(self.allocator, "title");
        defer self.allocator.free(titles);
        if (titles.len > 0) {
            try self.dom.setTextContent(titles[0], new_title);
            return;
        }
        const parent = if (self.dom.head_id != dom_runtime_v2.none)
            self.dom.head_id
        else if (self.dom.html_id != dom_runtime_v2.none)
            self.dom.html_id
        else
            self.dom.root;
        if (parent != dom_runtime_v2.none) {
            const tid = try self.dom.createElement("title");
            try self.dom.setTextContent(tid, new_title);
            try self.dom.appendChild(parent, tid);
        }
    }

    fn registerJsListener(self: *Bridge, node_id: NodeId, type_name: []const u8, callback: Value) !void {
        var slot: ?*JsListener = null;
        for (self.listeners) |*l| {
            if (!l.in_use) {
                slot = l;
                break;
            }
        }
        const entry = slot orelse return error.ListenerLimitExceeded;
        entry.* = .{
            .bridge = self,
            .node_id = node_id,
            .callback = callback,
            .in_use = true,
        };
        self.listener_count += 1;
        _ = self.events.addEventListener(node_id, type_name, domEventTrampoline, entry, .{}) catch |err| {
            entry.in_use = false;
            self.listener_count -= 1;
            return err;
        };
    }
};

fn addHostMethod(
    vm: *Vm,
    obj: *JsObject,
    name: []const u8,
    bridge: *Bridge,
    func: js_v2.NativeFnPtr,
) !void {
    const nf = try vm.heap.newNativeFn(name, func, bridge);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = nf });
}

fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

fn bridgeFromCtx(ctx: ?*anyopaque) *Bridge {
    return @ptrCast(@alignCast(ctx.?));
}

fn extractNodeId(val: Value) ?NodeId {
    if (val != .object) return null;
    const nid_val = val.object.getOwn("__zbe_nid") orelse return null;
    if (nid_val != .number) return null;
    const n = nid_val.number;
    if (!std.math.isFinite(n) or n < 0 or n >= @as(f64, @floatFromInt(dom_runtime_v2.none))) return null;
    return @intFromFloat(n);
}

// ---------------------------------------------------------------------------
// Console bindings
// ---------------------------------------------------------------------------

fn logConsoleArgs(vm: *Vm, bridge: *Bridge, level: console_mod.ConsoleLevel, args: []const Value) !Value {
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(bridge.allocator);
    for (args, 0..) |a, i| {
        if (i > 0) try buf.append(bridge.allocator, ' ');
        const s = try vm.valueToString(a);
        try buf.appendSlice(bridge.allocator, s.bytes);
    }
    try bridge.console.push(level, buf.items);
    return .undefined;
}

fn jsConsoleLog(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return logConsoleArgs(vmFromOpaque(vm_p), bridgeFromCtx(ctx), .log, args);
}

fn jsConsoleInfo(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return logConsoleArgs(vmFromOpaque(vm_p), bridgeFromCtx(ctx), .info, args);
}

fn jsConsoleWarn(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return logConsoleArgs(vmFromOpaque(vm_p), bridgeFromCtx(ctx), .warn, args);
}

fn jsConsoleError(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return logConsoleArgs(vmFromOpaque(vm_p), bridgeFromCtx(ctx), .err, args);
}

// ---------------------------------------------------------------------------
// Timers
// ---------------------------------------------------------------------------

fn jsSetTimeout(_: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .{ .number = 0 };
    const cb = args[0];
    if (cb != .function and cb != .native_fn) return .{ .number = 0 };
    const delay_f = if (args.len >= 2) args[1].toNumber() else 0.0;
    const delay_ms: u64 = if (std.math.isFinite(delay_f) and delay_f > 0)
        @intFromFloat(@min(delay_f, 86_400_000.0))
    else
        0;
    const id = try bridge.timers.schedule(cb, delay_ms);
    return .{ .number = @floatFromInt(id) };
}

fn jsClearTimeout(_: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .undefined;
    const n = args[0].toNumber();
    if (std.math.isFinite(n) and n >= 1 and n <= @as(f64, @floatFromInt(std.math.maxInt(u32)))) {
        _ = bridge.timers.cancel(@intFromFloat(n));
    }
    return .undefined;
}

fn jsSetInterval(_: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .{ .number = 0 };
    const cb = args[0];
    if (cb != .function and cb != .native_fn) return .{ .number = 0 };
    const delay_f = if (args.len >= 2) args[1].toNumber() else 1;
    const delay_ms: u64 = if (std.math.isFinite(delay_f) and delay_f > 0)
        @intFromFloat(@min(delay_f, 86_400_000.0))
    else
        1;
    const id = try bridge.timers.scheduleInterval(cb, delay_ms);
    return .{ .number = @floatFromInt(id) };
}

fn jsClearInterval(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    return jsClearTimeout(vm_p, ctx, this_val, args);
}

fn jsQueueMicrotask(vm_p: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0) return vm.throwJsError("TypeError", "queueMicrotask requires a callback function");
    const cb = args[0];
    if (cb != .function and cb != .native_fn) {
        return vm.throwJsError("TypeError", "queueMicrotask argument must be a function");
    }
    const p = try vm.heap.newPromise();
    try vm.enqueueMicrotask(.{
        .reaction = .{
            .kind = .then,
            .on_fulfilled = cb,
            .on_rejected = .undefined,
            .next_promise = p,
        },
        .fulfilled = true,
        .arg = .undefined,
    });
    return .undefined;
}

fn jsRequestAnimationFrame(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return vm.throwJsError("TypeError", "requestAnimationFrame requires a callback");
    const cb = args[0];
    if (cb != .function and cb != .native_fn) {
        return vm.throwJsError("TypeError", "requestAnimationFrame callback must be a function");
    }
    const id = try bridge.timers.scheduleAnimationFrame(cb);
    return .{ .number = @floatFromInt(id) };
}

fn jsCancelAnimationFrame(_: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .undefined;
    const n = args[0].toNumber();
    if (std.math.isFinite(n) and n >= 1 and n <= @as(f64, @floatFromInt(std.math.maxInt(u32)))) {
        _ = bridge.timers.cancelAnimationFrame(@intFromFloat(n));
    }
    return .undefined;
}

fn jsStorageEventCtor(vm_p: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(vm.object_proto);
    const type_str = if (args.len > 0) try vm.valueToString(args[0]) else try vm.heap.newString("storage");
    try obj.set(ha, "type", .{ .string = type_str });
    try obj.set(ha, "key", .null_val);
    try obj.set(ha, "oldValue", .null_val);
    try obj.set(ha, "newValue", .null_val);
    try obj.set(ha, "url", .{ .string = try vm.heap.newString("") });
    try obj.set(ha, "storageArea", .null_val);
    if (args.len > 1 and args[1] == .object) {
        const init_obj = args[1].object;
        if (init_obj.get("key")) |v| try obj.set(ha, "key", v);
        if (init_obj.get("oldValue")) |v| try obj.set(ha, "oldValue", v);
        if (init_obj.get("newValue")) |v| try obj.set(ha, "newValue", v);
        if (init_obj.get("url")) |v| try obj.set(ha, "url", v);
        if (init_obj.get("storageArea")) |v| try obj.set(ha, "storageArea", v);
    }
    return .{ .object = obj };
}

// ---------------------------------------------------------------------------
// Event constructor & DOM event trampoline
// ---------------------------------------------------------------------------

fn jsEventCtor(vm_p: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(vm.object_proto);
    const type_str = if (args.len > 0) try vm.valueToString(args[0]) else try vm.heap.newString("");
    var bubbles = true;
    var cancelable = true;
    if (args.len > 1 and args[1] == .object) {
        if (args[1].object.get("bubbles")) |b| bubbles = b.isTruthy();
        if (args[1].object.get("cancelable")) |c| cancelable = c.isTruthy();
    }
    try obj.set(ha, "type", .{ .string = type_str });
    try obj.set(ha, "bubbles", .{ .bool_val = bubbles });
    try obj.set(ha, "cancelable", .{ .bool_val = cancelable });
    try obj.set(ha, "defaultPrevented", .{ .bool_val = false });
    return .{ .object = obj };
}

fn jsEventPreventDefault(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const ev: *DomEvent = @ptrCast(@alignCast(ctx.?));
    ev.preventDefault();
    if (this_val == .object) {
        for (this_val.object.props.items) |*p| {
            if (std.mem.eql(u8, p.key, "defaultPrevented")) {
                p.val = .{ .bool_val = ev.default_prevented };
                break;
            }
        }
    }
    return .undefined;
}

fn jsEventStopPropagation(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const ev: *DomEvent = @ptrCast(@alignCast(ctx.?));
    ev.stopPropagation();
    return .undefined;
}

fn jsEventStopImmediatePropagation(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const ev: *DomEvent = @ptrCast(@alignCast(ctx.?));
    ev.stopImmediatePropagation();
    return .undefined;
}

fn domEventTrampoline(ctx: ?*anyopaque, event: *DomEvent, _: *Dom) void {
    const listener: *JsListener = @ptrCast(@alignCast(ctx.?));
    if (!listener.in_use) return;
    const bridge = listener.bridge;
    const vm = &bridge.js.inner;
    const ha = vm.heap.alloc();

    bridge.syncWrappersToDom() catch {};

    const ev_obj = vm.heap.newObject(vm.object_proto) catch return;
    const type_s = vm.heap.newString(event.type_name) catch return;
    ev_obj.set(ha, "type", .{ .string = type_s }) catch return;
    ev_obj.set(ha, "bubbles", .{ .bool_val = event.bubbles }) catch return;
    ev_obj.set(ha, "cancelable", .{ .bool_val = event.cancelable }) catch return;
    ev_obj.set(ha, "defaultPrevented", .{ .bool_val = event.default_prevented }) catch return;

    const target_val = bridge.wrapNode(event.target) catch .null_val;
    const cur_val = bridge.wrapNode(event.current_target) catch .null_val;
    ev_obj.set(ha, "target", target_val) catch return;
    ev_obj.set(ha, "currentTarget", cur_val) catch return;

    const pd_fn = vm.heap.newNativeFn("preventDefault", jsEventPreventDefault, event) catch return;
    const sp_fn = vm.heap.newNativeFn("stopPropagation", jsEventStopPropagation, event) catch return;
    const sip_fn = vm.heap.newNativeFn("stopImmediatePropagation", jsEventStopImmediatePropagation, event) catch return;
    ev_obj.set(ha, "preventDefault", .{ .native_fn = pd_fn }) catch return;
    ev_obj.set(ha, "stopPropagation", .{ .native_fn = sp_fn }) catch return;
    ev_obj.set(ha, "stopImmediatePropagation", .{ .native_fn = sip_fn }) catch return;

    vm.resetInstructionCount();
    _ = vm.callValue(listener.callback, cur_val, &.{.{ .object = ev_obj }}) catch {};
    vm.drainMicrotasks() catch {};
    bridge.syncWrappersToDom() catch {};
}

// ---------------------------------------------------------------------------
// Document bindings
// ---------------------------------------------------------------------------

fn jsDocGetElementById(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    if (args.len == 0) return .null_val;
    const id_s = try vm.valueToString(args[0]);
    const scope_id = extractNodeId(this_val) orelse bridge.dom.root;
    const nid = (if (scope_id == bridge.dom.root)
        bridge.dom.getElementById(id_s.bytes)
    else
        bridge.dom.getElementByIdIn(scope_id, id_s.bytes)) orelse return .null_val;
    return try bridge.wrapNode(nid);
}

fn jsDocQuerySelector(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    if (args.len == 0) return .null_val;
    const sel_s = try vm.valueToString(args[0]);
    const scope_id = extractNodeId(this_val) orelse bridge.dom.root;
    const nid = (if (scope_id == bridge.dom.root)
        bridge.dom.querySelector(bridge.allocator, sel_s.bytes)
    else
        bridge.dom.querySelectorIn(bridge.allocator, scope_id, sel_s.bytes)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .null_val,
    } orelse return .null_val;
    return try bridge.wrapNode(nid);
}

fn jsDocQuerySelectorAll(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const arr = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = arr };
    const sel_s = try vm.valueToString(args[0]);
    const scope_id = extractNodeId(this_val) orelse bridge.dom.root;
    const ids = (if (scope_id == bridge.dom.root)
        bridge.dom.querySelectorAll(bridge.allocator, sel_s.bytes)
    else
        bridge.dom.querySelectorAllIn(bridge.allocator, scope_id, sel_s.bytes)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{ .array = arr },
    };
    defer bridge.allocator.free(ids);
    for (ids) |nid| {
        const w = try bridge.wrapNode(nid);
        try arr.items.append(vm.heap.alloc(), w);
    }
    return .{ .array = arr };
}

fn jsDocCreateElement(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    if (args.len == 0) return .null_val;
    const tag_s = try vm.valueToString(args[0]);
    const nid = bridge.dom.createElement(tag_s.bytes) catch return .null_val;
    return try bridge.wrapNode(nid);
}

// ---------------------------------------------------------------------------
// Element bindings
// ---------------------------------------------------------------------------

fn jsElemAppendChild(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const parent_id = extractNodeId(this_val) orelse return .null_val;
    if (args.len == 0) return .null_val;
    const child_id = extractNodeId(args[0]) orelse return .null_val;
    bridge.dom.appendChild(parent_id, child_id) catch return .null_val;
    try bridge.refreshAllWrappers();
    return args[0];
}

fn jsElemRemoveChild(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const parent_id = extractNodeId(this_val) orelse return .null_val;
    if (args.len == 0) return .null_val;
    const child_id = extractNodeId(args[0]) orelse return .null_val;
    _ = bridge.dom.removeChild(parent_id, child_id) catch return .null_val;
    try bridge.refreshAllWrappers();
    return args[0];
}

fn jsElemGetAttribute(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .null_val;
    if (args.len == 0) return .null_val;
    const name_s = try vm.valueToString(args[0]);
    const val = bridge.dom.getAttribute(nid, name_s.bytes) orelse return .null_val;
    return .{ .string = try vm.heap.newString(val) };
}

fn jsElemSetAttribute(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (args.len < 2) return .undefined;
    const name_s = try vm.valueToString(args[0]);
    const val_s = try vm.valueToString(args[1]);
    bridge.dom.setAttribute(nid, name_s.bytes, val_s.bytes) catch return .undefined;
    try bridge.refreshAllWrappers();
    return .undefined;
}

fn jsElemRemoveAttribute(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (args.len == 0) return .undefined;
    const name_s = try vm.valueToString(args[0]);
    _ = bridge.dom.removeAttribute(nid, name_s.bytes);
    try bridge.refreshAllWrappers();
    return .undefined;
}

fn jsElemAddEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (args.len < 2) return .undefined;
    if (args[1] != .function and args[1] != .native_fn) return .undefined;
    const type_s = try vm.valueToString(args[0]);
    try bridge.registerJsListener(nid, type_s.bytes, args[1]);
    return .undefined;
}

fn jsElemDispatchEvent(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .{ .bool_val = false };
    if (args.len == 0) return .{ .bool_val = false };

    var type_name: []const u8 = "";
    var bubbles = true;
    var cancelable = true;
    switch (args[0]) {
        .string => |s| type_name = s.bytes,
        .object => |o| {
            if (o.get("type")) |tv| {
                const ts = try vm.valueToString(tv);
                type_name = ts.bytes;
            }
            if (o.get("bubbles")) |bv| bubbles = bv.isTruthy();
            if (o.get("cancelable")) |cv| cancelable = cv.isTruthy();
        },
        else => return .{ .bool_val = false },
    }
    if (type_name.len == 0) return .{ .bool_val = false };

    var ev = DomEvent{
        .type_name = type_name,
        .bubbles = bubbles,
        .cancelable = cancelable,
    };
    const not_prevented = bridge.events.dispatch(bridge.dom, nid, &ev) catch return .{ .bool_val = false };
    try bridge.syncWrappersToDom();
    return .{ .bool_val = not_prevented };
}

// ---------------------------------------------------------------------------
// classList bindings
// ---------------------------------------------------------------------------

fn jsClassListAdd(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    for (args) |a| {
        const s = try vm.valueToString(a);
        _ = bridge.dom.classListAdd(nid, s.bytes) catch {};
    }
    try bridge.refreshAllWrappers();
    return .undefined;
}

fn jsClassListRemove(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    for (args) |a| {
        const s = try vm.valueToString(a);
        _ = bridge.dom.classListRemove(nid, s.bytes) catch {};
    }
    try bridge.refreshAllWrappers();
    return .undefined;
}

fn jsClassListToggle(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .{ .bool_val = false };
    if (args.len == 0) return .{ .bool_val = false };
    const s = try vm.valueToString(args[0]);
    const added = bridge.dom.classListToggle(nid, s.bytes) catch return .{ .bool_val = false };
    try bridge.refreshAllWrappers();
    return .{ .bool_val = added };
}

fn jsClassListContains(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .{ .bool_val = false };
    if (args.len == 0) return .{ .bool_val = false };
    const s = try vm.valueToString(args[0]);
    return .{ .bool_val = bridge.dom.classListContains(nid, s.bytes) };
}

// ---------------------------------------------------------------------------
// Web Storage (localStorage / sessionStorage) bindings
// ---------------------------------------------------------------------------

fn extractStorageArea(this_val: Value) storage_v2.StorageArea {
    if (this_val == .object) {
        if (this_val.object.getOwn("__zbe_storage_area")) |v| {
            if (v == .number and v.number >= 0.5) return .session;
        }
    }
    return .local;
}

fn jsStorageGetItem(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = extractStorageArea(this_val);
    if (args.len == 0) return .null_val;
    const key_str = try vm.valueToString(args[0]);
    const val = try bridge.storage_manager.getItem(area, bridge.current_origin, key_str.bytes);
    if (val) |v| {
        return .{ .string = try vm.heap.newString(v) };
    }
    return .null_val;
}

fn jsStorageSetItem(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = extractStorageArea(this_val);
    if (args.len < 2) return .undefined;
    const key_str = try vm.valueToString(args[0]);
    const val_str = try vm.valueToString(args[1]);
    try bridge.storage_manager.setItemInContext(area, bridge.current_origin, key_str.bytes, val_str.bytes, bridge.context_id, bridge.current_url.*);
    try bridge.refreshStorageLengths();
    try bridge.devtools.trace.record(
        bridge.epoch_s.*,
        bridge.timers.now_ms,
        .storage,
        if (area == .local) "localStorage.setItem" else "sessionStorage.setItem",
        key_str.bytes,
    );
    return .undefined;
}

fn jsStorageRemoveItem(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = extractStorageArea(this_val);
    if (args.len == 0) return .undefined;
    const key_str = try vm.valueToString(args[0]);
    try bridge.storage_manager.removeItemInContext(area, bridge.current_origin, key_str.bytes, bridge.context_id, bridge.current_url.*);
    try bridge.refreshStorageLengths();
    try bridge.devtools.trace.record(
        bridge.epoch_s.*,
        bridge.timers.now_ms,
        .storage,
        if (area == .local) "localStorage.removeItem" else "sessionStorage.removeItem",
        key_str.bytes,
    );
    return .undefined;
}

fn jsStorageClear(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const area = extractStorageArea(this_val);
    try bridge.storage_manager.clearInContext(area, bridge.current_origin, bridge.context_id, bridge.current_url.*);
    try bridge.refreshStorageLengths();
    try bridge.devtools.trace.record(
        bridge.epoch_s.*,
        bridge.timers.now_ms,
        .storage,
        if (area == .local) "localStorage.clear" else "sessionStorage.clear",
        bridge.current_url.*,
    );
    return .undefined;
}

fn jsStorageKey(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const area = extractStorageArea(this_val);
    if (args.len == 0) return .null_val;
    const idx_f = args[0].toNumber();
    if (!std.math.isFinite(idx_f) or idx_f < 0 or idx_f >= @as(f64, @floatFromInt(std.math.maxInt(u32)))) {
        return .null_val;
    }
    const idx: usize = @intFromFloat(idx_f);
    if (try bridge.storage_manager.key(area, bridge.current_origin, idx)) |k| {
        return .{ .string = try vm.heap.newString(k) };
    }
    return .null_val;
}

fn jsDocumentCookieGet(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const hdr = try bridge.profile.cookies.cookieHeaderAlloc(
        bridge.allocator,
        bridge.current_url.*,
        bridge.epoch_s.*,
        .{ .is_http_api = false, .is_same_site = true },
    );
    defer bridge.allocator.free(hdr);
    return .{ .string = try vm.heap.newString(hdr) };
}

fn jsDocumentCookieSet(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const raw_val: Value = if (args.len > 0) args[0] else .undefined;
    const cstr = try vm.valueToString(raw_val);
    _ = try bridge.profile.cookies.setCookie(
        bridge.current_url.*,
        cstr.bytes,
        bridge.epoch_s.*,
        false,
    );
    try bridge.devtools.trace.record(
        bridge.epoch_s.*,
        bridge.timers.now_ms,
        .cookie,
        "document.cookie.set",
        bridge.current_url.*,
    );
    try bridge.refreshDocumentCookie();
    return .{ .string = cstr };
}

fn isJsIdentStart(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_' or c == '$';
}

fn isJsIdentContinue(c: u8) bool {
    return isJsIdentStart(c) or (c >= '0' and c <= '9');
}

fn skipWsAndComments(src: []const u8, start: usize) usize {
    var i = start;
    while (i < src.len) {
        const c = src[i];
        if (c == ' ' or c == '\t' or c == '\r' or c == '\n') {
            i += 1;
            continue;
        }
        if (c == '/' and i + 1 < src.len and src[i + 1] == '/') {
            i += 2;
            while (i < src.len and src[i] != '\n') : (i += 1) {}
            continue;
        }
        if (c == '/' and i + 1 < src.len and src[i + 1] == '*') {
            i += 2;
            while (i + 1 < src.len and !(src[i] == '*' and src[i + 1] == '/')) : (i += 1) {}
            i = if (i + 1 < src.len) i + 2 else src.len;
            continue;
        }
        break;
    }
    return i;
}

fn skipQuotedLiteral(src: []const u8, start: usize) usize {
    const quote = src[start];
    var i = start + 1;
    while (i < src.len) {
        if (src[i] == '\\') {
            i = @min(i + 2, src.len);
            continue;
        }
        if (src[i] == quote) return i + 1;
        i += 1;
    }
    return src.len;
}

fn findAssignRhsEnd(src: []const u8, start: usize) usize {
    var i = start;
    var paren_depth: usize = 0;
    var bracket_depth: usize = 0;
    var brace_depth: usize = 0;
    var last_sig: u8 = 0;

    while (i < src.len) {
        const c = src[i];
        if (c == '\'' or c == '"') {
            i = skipQuotedLiteral(src, i);
            last_sig = 's';
            continue;
        }
        if (c == '`') {
            i += 1;
            while (i < src.len) {
                if (src[i] == '\\') {
                    i = @min(i + 2, src.len);
                    continue;
                }
                if (src[i] == '$' and i + 1 < src.len and src[i + 1] == '{') {
                    i += 2;
                    var tpl_depth: usize = 1;
                    while (i < src.len and tpl_depth > 0) {
                        if (src[i] == '\'' or src[i] == '"') {
                            i = skipQuotedLiteral(src, i);
                            continue;
                        }
                        if (src[i] == '{') tpl_depth += 1 else if (src[i] == '}') tpl_depth -= 1;
                        i += 1;
                    }
                    continue;
                }
                if (src[i] == '`') {
                    i += 1;
                    break;
                }
                i += 1;
            }
            last_sig = 's';
            continue;
        }
        if (c == '/' and i + 1 < src.len and src[i + 1] == '/') {
            i += 2;
            while (i < src.len and src[i] != '\n') : (i += 1) {}
            continue;
        }
        if (c == '/' and i + 1 < src.len and src[i + 1] == '*') {
            i += 2;
            while (i + 1 < src.len and !(src[i] == '*' and src[i + 1] == '/')) : (i += 1) {}
            i = if (i + 1 < src.len) i + 2 else src.len;
            continue;
        }

        if (paren_depth == 0 and bracket_depth == 0 and brace_depth == 0) {
            if (c == ';' or c == ',' or c == ')' or c == ']' or c == '}') {
                return i;
            }
            if (c == '\n') {
                const continues = switch (last_sig) {
                    0, '+', '-', '*', '/', '%', '&', '|', '^', '?', ':', '=', '(', '[', '{', ',' => true,
                    else => false,
                };
                if (!continues) return i;
                i += 1;
                continue;
            }
        }

        switch (c) {
            '(' => paren_depth += 1,
            ')' => if (paren_depth > 0) {
                paren_depth -= 1;
            },
            '[' => bracket_depth += 1,
            ']' => if (bracket_depth > 0) {
                bracket_depth -= 1;
            },
            '{' => brace_depth += 1,
            '}' => if (brace_depth > 0) {
                brace_depth -= 1;
            },
            else => {},
        }
        if (c != ' ' and c != '\t' and c != '\r' and c != '\n') {
            last_sig = c;
        }
        i += 1;
    }
    return src.len;
}

/// Rewrites live `document.cookie` reads and writes in JS source into direct
/// host-backed `__zbe_getCookie()` / `__zbe_setCookie(...)` calls while
/// preserving string literals, template literals, and comments verbatim.
/// Returns `null` when `source` contains no `document.cookie` accesses.
pub fn rewriteDocumentCookieSourceAlloc(allocator: std.mem.Allocator, source: []const u8) !?[]u8 {
    if (std.mem.indexOf(u8, source, "cookie") == null) return null;
    if (std.mem.indexOf(u8, source, "document") == null) return null;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    const changed = try rewriteCookieSlice(allocator, source, &out, 0);
    if (!changed) {
        out.deinit(allocator);
        return null;
    }
    return try out.toOwnedSlice(allocator);
}

fn rewriteCookieSlice(
    allocator: std.mem.Allocator,
    source: []const u8,
    out: *std.ArrayList(u8),
    depth: usize,
) !bool {
    if (depth > 16) {
        try out.appendSlice(allocator, source);
        return false;
    }

    var changed = false;
    var i: usize = 0;
    var prev_sig: u8 = 0;

    while (i < source.len) {
        const c = source[i];

        // Preserve single/double-quoted strings verbatim.
        if (c == '\'' or c == '"') {
            const end = skipQuotedLiteral(source, i);
            try out.appendSlice(allocator, source[i..end]);
            i = end;
            prev_sig = 's';
            continue;
        }

        // Preserve template literals, rewriting inside `${...}` interpolations.
        if (c == '`') {
            try out.append(allocator, '`');
            i += 1;
            while (i < source.len) {
                if (source[i] == '\\') {
                    const end = @min(i + 2, source.len);
                    try out.appendSlice(allocator, source[i..end]);
                    i = end;
                    continue;
                }
                if (source[i] == '$' and i + 1 < source.len and source[i + 1] == '{') {
                    try out.appendSlice(allocator, "${");
                    i += 2;
                    const expr_start = i;
                    var tpl_depth: usize = 1;
                    while (i < source.len and tpl_depth > 0) {
                        if (source[i] == '\'' or source[i] == '"') {
                            i = skipQuotedLiteral(source, i);
                            continue;
                        }
                        if (source[i] == '{') {
                            tpl_depth += 1;
                        } else if (source[i] == '}') {
                            tpl_depth -= 1;
                            if (tpl_depth == 0) break;
                        }
                        i += 1;
                    }
                    const inner_changed = try rewriteCookieSlice(allocator, source[expr_start..i], out, depth + 1);
                    if (inner_changed) changed = true;
                    if (i < source.len and source[i] == '}') {
                        try out.append(allocator, '}');
                        i += 1;
                    }
                    continue;
                }
                const tc = source[i];
                try out.append(allocator, tc);
                i += 1;
                if (tc == '`') break;
            }
            prev_sig = 's';
            continue;
        }

        // Preserve line comments verbatim.
        if (c == '/' and i + 1 < source.len and source[i + 1] == '/') {
            const start = i;
            i += 2;
            while (i < source.len and source[i] != '\n') : (i += 1) {}
            try out.appendSlice(allocator, source[start..i]);
            continue;
        }

        // Preserve block comments verbatim.
        if (c == '/' and i + 1 < source.len and source[i + 1] == '*') {
            const start = i;
            i += 2;
            while (i + 1 < source.len and !(source[i] == '*' and source[i + 1] == '/')) : (i += 1) {}
            i = if (i + 1 < source.len) i + 2 else source.len;
            try out.appendSlice(allocator, source[start..i]);
            continue;
        }

        // Match standalone `document.cookie` or `document["cookie"]` / `document['cookie']`.
        if (prev_sig != '.' and
            std.mem.startsWith(u8, source[i..], "document") and
            (i == 0 or !isJsIdentContinue(source[i - 1])) and
            (i + 8 == source.len or !isJsIdentContinue(source[i + 8])))
        {
            const after_doc = skipWsAndComments(source, i + 8);
            var after_cookie: ?usize = null;

            if (after_doc < source.len and source[after_doc] == '.') {
                const prop_start = skipWsAndComments(source, after_doc + 1);
                if (std.mem.startsWith(u8, source[prop_start..], "cookie") and
                    (prop_start + 6 == source.len or !isJsIdentContinue(source[prop_start + 6])))
                {
                    after_cookie = prop_start + 6;
                }
            } else if (after_doc < source.len and source[after_doc] == '[') {
                const key_start = skipWsAndComments(source, after_doc + 1);
                if (std.mem.startsWith(u8, source[key_start..], "'cookie'") or
                    std.mem.startsWith(u8, source[key_start..], "\"cookie\""))
                {
                    const close_pos = skipWsAndComments(source, key_start + 8);
                    if (close_pos < source.len and source[close_pos] == ']') {
                        after_cookie = close_pos + 1;
                    }
                }
            }

            if (after_cookie) |end_cookie| {
                const op_pos = skipWsAndComments(source, end_cookie);
                const is_plain_assign = op_pos < source.len and
                    source[op_pos] == '=' and
                    (op_pos + 1 == source.len or (source[op_pos + 1] != '=' and source[op_pos + 1] != '>'));
                const is_plus_assign = op_pos + 1 < source.len and
                    source[op_pos] == '+' and source[op_pos + 1] == '=';

                if (is_plain_assign or is_plus_assign) {
                    const rhs_start = skipWsAndComments(source, op_pos + (if (is_plus_assign) @as(usize, 2) else @as(usize, 1)));
                    const rhs_end = findAssignRhsEnd(source, rhs_start);
                    changed = true;
                    if (is_plus_assign) {
                        try out.appendSlice(allocator, "(__zbe_setCookie(__zbe_getCookie() + (");
                        _ = try rewriteCookieSlice(allocator, source[rhs_start..rhs_end], out, depth + 1);
                        try out.appendSlice(allocator, ")))");
                    } else {
                        try out.appendSlice(allocator, "(__zbe_setCookie(");
                        _ = try rewriteCookieSlice(allocator, source[rhs_start..rhs_end], out, depth + 1);
                        try out.appendSlice(allocator, "))");
                    }
                    i = rhs_end;
                    prev_sig = ')';
                    continue;
                } else {
                    changed = true;
                    try out.appendSlice(allocator, "(__zbe_getCookie())");
                    i = end_cookie;
                    prev_sig = ')';
                    continue;
                }
            }
        }

        try out.append(allocator, c);
        if (c != ' ' and c != '\t' and c != '\r' and c != '\n') {
            prev_sig = c;
        }
        i += 1;
    }

    return changed;
}

// ---------------------------------------------------------------------------
// FetchHost callbacks & Window / Location / History / Form JS bindings
// ---------------------------------------------------------------------------

fn bridgeRefreshCookieCb(ctx: ?*anyopaque) anyerror!void {
    const bridge = bridgeFromCtx(ctx);
    try bridge.refreshDocumentCookie();
}

fn bridgeSyncDomCb(ctx: ?*anyopaque) anyerror!void {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
}

fn jsWindowAddEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len < 2) return .undefined;
    if (args[1] != .function and args[1] != .native_fn) return .undefined;
    const type_s = try vm.valueToString(args[0]);
    for (&bridge.window_listeners) |*wl| {
        if (!wl.in_use) {
            wl.event_type = try bridge.allocator.dupe(u8, type_s.bytes);
            wl.callback = args[1];
            wl.in_use = true;
            return .undefined;
        }
    }
    return .undefined;
}

fn jsWindowRemoveEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len < 2) return .undefined;
    const type_s = try vm.valueToString(args[0]);
    for (&bridge.window_listeners) |*wl| {
        if (wl.in_use and std.mem.eql(u8, wl.event_type, type_s.bytes)) {
            const same = switch (wl.callback) {
                .function => |fa| args[1] == .function and args[1].function == fa,
                .native_fn => |na| args[1] == .native_fn and args[1].native_fn == na,
                else => false,
            };
            if (same) {
                bridge.allocator.free(wl.event_type);
                wl.* = .{};
                break;
            }
        }
    }
    return .undefined;
}

fn jsWindowDispatchEvent(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .{ .bool_val = false };
    const type_name: []const u8 = switch (args[0]) {
        .string => |s| s.bytes,
        .object => |o| if (o.get("type")) |tv| (try vm.valueToString(tv)).bytes else return .{ .bool_val = false },
        else => return .{ .bool_val = false },
    };
    try bridge.dispatchWindowEvent(type_name, null);
    return .{ .bool_val = true };
}

fn jsLocationAssign(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .undefined;
    const url_s = try vm.valueToString(args[0]);
    const copy = try bridge.allocator.dupe(u8, url_s.bytes);
    defer bridge.allocator.free(copy);
    if (bridge.host.location_assign) |f| {
        f(bridge.host.ctx, copy, false) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return vm.throwJsError("SecurityError", "Navigation blocked or failed"),
        };
    }
    return .undefined;
}

fn jsLocationReplace(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .undefined;
    const url_s = try vm.valueToString(args[0]);
    const copy = try bridge.allocator.dupe(u8, url_s.bytes);
    defer bridge.allocator.free(copy);
    if (bridge.host.location_assign) |f| {
        f(bridge.host.ctx, copy, true) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return vm.throwJsError("SecurityError", "Navigation blocked or failed"),
        };
    }
    return .undefined;
}

fn jsLocationReload(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (bridge.host.location_reload) |f| {
        f(bridge.host.ctx) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
    }
    return .undefined;
}

fn jsLocationToString(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    return .{ .string = try vm.heap.newString(bridge.current_url.*) };
}

fn jsHistoryPushOrReplace(vm: *Vm, bridge: *Bridge, args: []const Value, is_replace: bool) anyerror!Value {
    const state_val: Value = if (args.len > 0) args[0] else .null_val;
    const state_json = try bridge.stringifyJsValueAlloc(state_val);
    defer bridge.allocator.free(state_json);

    var url_opt: ?[]const u8 = null;
    if (args.len >= 3 and args[2] != .undefined and args[2] != .null_val) {
        url_opt = (try vm.valueToString(args[2])).bytes;
    }

    if (bridge.host.history_push_state) |f| {
        f(bridge.host.ctx, state_json, url_opt, is_replace) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.SecurityError => return vm.throwJsError("SecurityError", "History state URL must be same-origin"),
            else => return vm.throwJsError("Error", "History state update failed"),
        };
    }
    try bridge.refreshLocationObject();
    try bridge.refreshHistoryObject();
    return .undefined;
}

fn jsHistoryPushState(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return jsHistoryPushOrReplace(vmFromOpaque(vm_p), bridgeFromCtx(ctx), args, false);
}

fn jsHistoryReplaceState(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return jsHistoryPushOrReplace(vmFromOpaque(vm_p), bridgeFromCtx(ctx), args, true);
}

fn jsHistoryBack(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (bridge.host.history_go) |f| {
        _ = f(bridge.host.ctx, -1) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => false,
        };
    }
    return .undefined;
}

fn jsHistoryForward(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (bridge.host.history_go) |f| {
        _ = f(bridge.host.ctx, 1) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => false,
        };
    }
    return .undefined;
}

fn jsHistoryGo(_: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const delta_f = if (args.len > 0) args[0].toNumber() else 0.0;
    const delta: i32 = if (std.math.isFinite(delta_f))
        @intFromFloat(@max(-1000.0, @min(delta_f, 1000.0)))
    else
        0;
    if (bridge.host.history_go) |f| {
        _ = f(bridge.host.ctx, delta) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => false,
        };
    }
    return .undefined;
}

fn jsElemCheckValidity(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .{ .bool_val = true };
    const n = bridge.dom.get(nid) orelse return .{ .bool_val = true };
    if (n.kind == .element and std.mem.eql(u8, n.tag, "form")) {
        const res = try forms_mod.validateForm(bridge.allocator, bridge.dom, bridge.events, nid, true);
        return .{ .bool_val = res.valid };
    }
    const form_id = dom_runtime_v2.forms.findAncestorForm(bridge.dom, nid);
    const res = try forms_mod.validateControl(bridge.allocator, bridge.dom, nid, form_id);
    if (!res.valid) {
        var ev = DomEvent{ .type_name = "invalid", .bubbles = false, .cancelable = true };
        _ = bridge.events.dispatch(bridge.dom, nid, &ev) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
    }
    return .{ .bool_val = res.valid };
}

fn jsElemReportValidity(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    return jsElemCheckValidity(vm_p, ctx, this_val, args);
}

fn jsFormSubmit(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (bridge.host.submit_form) |f| {
        _ = f(bridge.host.ctx, nid, null, true) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => false,
        };
    }
    return .undefined;
}

fn jsFormRequestSubmit(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    const submitter: ?NodeId = if (args.len > 0) extractNodeId(args[0]) else null;
    if (bridge.host.submit_form) |f| {
        _ = f(bridge.host.ctx, nid, submitter, false) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => false,
        };
    }
    return .undefined;
}

// ---------------------------------------------------------------------------
// Modern HTML5 Fragment / Shadow DOM / CSSOM bindings
// ---------------------------------------------------------------------------

fn jsElemInsertAdjacentHtml(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (args.len < 2) return .undefined;
    const pos_s = try vm.valueToString(args[0]);
    const html_s = try vm.valueToString(args[1]);
    try modern_dom_css.insertAdjacentHtmlWithFragment(
        bridge.allocator,
        bridge.dom,
        nid,
        pos_s.bytes,
        html_s.bytes,
    );
    try bridge.refreshAllWrappers();
    return .undefined;
}

fn jsElemGetHtml(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .{ .string = try vm.heap.newString("") };

    var opts: html_v2.SerializeOptions = .{};
    var extra_roots: std.ArrayList(NodeId) = .empty;
    defer extra_roots.deinit(bridge.allocator);

    if (args.len > 0) {
        switch (args[0]) {
            .object => |opt_obj| {
                if (opt_obj.getOwn("serializableShadowRoots")) |ssr| {
                    opts.serializable_shadow_roots = ssr.isTruthy();
                }
                if (opt_obj.getOwn("shadowRoots")) |sr_list| {
                    switch (sr_list) {
                        .array => |arr| {
                            for (arr.items.items) |item| {
                                if (extractNodeId(item)) |sr_nid| {
                                    if (bridge.dom.get(sr_nid)) |sr_node| {
                                        if (sr_node.isShadowRoot()) {
                                            try extra_roots.append(bridge.allocator, sr_nid);
                                        }
                                    }
                                }
                            }
                        },
                        else => {},
                    }
                }
            },
            else => {},
        }
    }

    const html = modern_dom_css.serializeInnerHtmlAlloc(
        bridge.allocator,
        bridge.dom,
        nid,
        opts,
        extra_roots.items,
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{ .string = try vm.heap.newString("") },
    };
    defer bridge.allocator.free(html);
    return .{ .string = try vm.heap.newString(html) };
}

fn jsElemAttachShadow(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .null_val;

    var mode: dom_runtime_v2.shadow.ShadowMode = .open;
    var serializable = false;
    var clonable = false;
    var delegates_focus = false;

    if (args.len > 0) {
        switch (args[0]) {
            .object => |init_obj| {
                if (init_obj.getOwn("mode")) |mv| {
                    const ms = try vm.valueToString(mv);
                    if (std.mem.eql(u8, ms.bytes, "closed")) {
                        mode = .closed;
                    } else if (std.mem.eql(u8, ms.bytes, "open")) {
                        mode = .open;
                    }
                }
                if (init_obj.getOwn("serializable")) |sv| serializable = sv.isTruthy();
                if (init_obj.getOwn("clonable")) |cv| clonable = cv.isTruthy();
                if (init_obj.getOwn("delegatesFocus")) |dv| delegates_focus = dv.isTruthy();
            },
            else => {},
        }
    }

    const sr_id = try bridge.dom.attachShadow(nid, mode);
    if (bridge.dom.getMut(sr_id)) |sr_mut| {
        sr_mut.shadow_serializable = serializable;
        sr_mut.shadow_clonable = clonable;
        sr_mut.shadow_delegates_focus = delegates_focus;
    }
    try bridge.refreshAllWrappers();
    return try bridge.wrapNode(sr_id);
}

fn bridgeMediaContext(bridge: *const Bridge) css_v2.MediaContext {
    const vw: f32 = if (bridge.viewport_width_ptr) |p| @floatFromInt(p.*) else 1280.0;
    const vh: f32 = if (bridge.viewport_height_ptr) |p| @floatFromInt(p.*) else 720.0;
    const scheme: css_v2.ColorScheme = if (bridge.color_scheme_ptr) |p| p.* else .light;
    return .{
        .viewport_width = vw,
        .viewport_height = vh,
        .color_scheme = scheme,
    };
}

fn jsWindowMatchMedia(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const query: []const u8 = if (args.len > 0) (try vm.valueToString(args[0])).bytes else "";
    const mctx = bridgeMediaContext(bridge);
    const matched = try modern_dom_css.evalMatchMedia(bridge.allocator, query, mctx);

    const ha = vm.heap.alloc();
    const mql = try vm.heap.newObject(vm.object_proto);
    try mql.set(ha, "media", .{ .string = try vm.heap.newString(query) });
    try mql.set(ha, "matches", .{ .bool_val = matched });
    return .{ .object = mql };
}

fn jsStyleGetPropertyValue(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0) return .{ .string = try vm.heap.newString("") };
    const prop_s = try vm.valueToString(args[0]);
    const obj = switch (this_val) {
        .object => |o| o,
        else => return .{ .string = try vm.heap.newString("") },
    };
    if (obj.getOwn(prop_s.bytes)) |v| return v;
    var kebab_buf: [128]u8 = undefined;
    const kebab = modern_dom_css.camelToKebab(&kebab_buf, prop_s.bytes);
    if (obj.getOwn(kebab)) |v| return v;
    var camel_buf: [128]u8 = undefined;
    const camel = modern_dom_css.kebabToCamel(&camel_buf, prop_s.bytes);
    if (obj.getOwn(camel)) |v| return v;
    return .{ .string = try vm.heap.newString("") };
}

fn jsWindowGetComputedStyle(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();

    const ha = vm.heap.alloc();
    const style_obj = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, style_obj, "getPropertyValue", bridge, jsStyleGetPropertyValue);

    if (args.len == 0) return .{ .object = style_obj };
    const nid = extractNodeId(args[0]) orelse return .{ .object = style_obj };

    const mctx = bridgeMediaContext(bridge);
    var cs = modern_dom_css.computeElementStyleForDom(
        bridge.allocator,
        bridge.dom,
        nid,
        bridge.external_stylesheets,
        mctx,
        .{},
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{ .object = style_obj },
    };
    defer cs.deinit();

    var it = cs.properties.iterator();
    while (it.next()) |entry| {
        const prop_name = entry.key_ptr.*;
        const formatted = try modern_dom_css.formatComputedPropertyAlloc(
            bridge.allocator,
            &cs,
            prop_name,
            mctx.color_scheme,
        );
        defer bridge.allocator.free(formatted);

        const js_val: Value = .{ .string = try vm.heap.newString(formatted) };
        try style_obj.set(ha, prop_name, js_val);
        var camel_buf: [128]u8 = undefined;
        const camel = modern_dom_css.kebabToCamel(&camel_buf, prop_name);
        if (!std.mem.eql(u8, camel, prop_name)) {
            try style_obj.set(ha, camel, js_val);
        }
    }

    var custom_it = cs.custom_props.iterator();
    while (custom_it.next()) |entry| {
        const js_val: Value = .{ .string = try vm.heap.newString(entry.value_ptr.*) };
        try style_obj.set(ha, entry.key_ptr.*, js_val);
    }

    return .{ .object = style_obj };
}
