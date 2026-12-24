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
const JsString = js_v2.value.JsString;

/// One DOM text mirrored into a script object property. The JS heap never frees, so a new string
/// is made only when the text changed, and text that grows at its end shares one buffer.
const MirroredText = struct {
    /// String last written to the property. Any other value there was assigned by the page.
    js: ?*JsString = null,
    /// JS-heap buffer behind `js` once the text has grown; `tail_len` bytes of it are in use.
    tail: []u8 = &.{},
    tail_len: usize = 0,

    const min_tail_bytes: usize = 64;

    fn isUntouched(self: *const MirroredText, obj: *const JsObject, name: []const u8) bool {
        const current = obj.getOwn(name) orelse return false;
        return current == .string and current.string == self.js;
    }

    /// Text the page assigned to the property since the last `write`, or null.
    fn pageAssigned(self: *const MirroredText, vm: *Vm, obj: *const JsObject, name: []const u8) !?*JsString {
        const current = obj.getOwn(name) orelse return null;
        if (current == .string and current.string == self.js) return null;
        const text = try vm.valueToString(current);
        if (self.js) |js| {
            if (std.mem.eql(u8, js.bytes, text.bytes)) return null;
        }
        return text;
    }

    fn write(self: *MirroredText, vm: *Vm, obj: *JsObject, name: []const u8, text: []const u8) !void {
        if (obj.getOwn(name)) |current| {
            // Also keeps a string the page itself assigned.
            if (current == .string and std.mem.eql(u8, current.string.bytes, text)) {
                self.js = current.string;
                return;
            }
        }
        if (self.js) |js| {
            if (std.mem.eql(u8, js.bytes, text)) return obj.set(vm.heap.alloc(), name, .{ .string = js });
        }
        const fresh = try self.makeString(&vm.heap, text);
        self.js = fresh;
        try obj.set(vm.heap.alloc(), name, .{ .string = fresh });
    }

    /// Shared string for `text`, reusing the previous one when nothing changed.
    fn string(self: *MirroredText, heap: *js_v2.value.Heap, text: []const u8) !*JsString {
        if (self.js) |js| {
            if (std.mem.eql(u8, js.bytes, text)) return js;
        }
        const fresh = try self.makeString(heap, text);
        self.js = fresh;
        return fresh;
    }

    fn makeString(self: *MirroredText, heap: *js_v2.value.Heap, text: []const u8) !*JsString {
        const old = self.js orelse return heap.newString(text);
        const grew_a_little = text.len >= min_tail_bytes and text.len <= old.bytes.len * 2;
        if (!grew_a_little or !std.mem.startsWith(u8, text, old.bytes)) return heap.newString(text);

        const in_tail = self.tail.len > 0 and old.bytes.ptr == self.tail.ptr and old.bytes.len == self.tail_len;
        if (!in_tail or text.len > self.tail.len) {
            const capacity = text.len * 2;
            if (heap.string_bytes + capacity > heap.limits.max_string_bytes) return heap.newString(text);
            const grown = try heap.alloc().alloc(u8, capacity);
            heap.string_bytes += capacity;
            @memcpy(grown[0..old.bytes.len], old.bytes);
            self.tail = grown;
        }
        // Strings the page already holds end at or before `old.bytes.len`, so they never change.
        @memcpy(self.tail[old.bytes.len..text.len], text[old.bytes.len..]);
        self.tail_len = text.len;
        try heap.countObj();
        const fresh = try heap.alloc().create(JsString);
        fresh.* = .{ .bytes = self.tail[0..text.len] };
        return fresh;
    }
};

/// Element properties computed from the subtree. They are accessors on the element prototype, so
/// a page only pays for the ones its scripts read. The JS heap never frees strings: a script that
/// reads one of them after every key still uses up a copy of that text each time.
const ContentProperty = enum { textContent, innerHTML, outerHTML };

const ContentText = struct {
    text: MirroredText = .{},
    /// DOM generation `text` was computed for.
    generation: ?u64 = null,
};

pub const WrapperEntry = struct {
    node_id: NodeId,
    obj: *JsObject,
    /// DOM generation the properties were last written for.
    generation: ?u64 = null,
    /// Last text handed out for each content property, indexed by `ContentProperty`.
    content: std.EnumArray(ContentProperty, ContentText) = .initFill(.{}),
    class_name: MirroredText = .{},
    id: MirroredText = .{},
    value: MirroredText = .{},
};

/// The event a running listener was called for. Listeners can nest, so these form a chain.
const ActiveEvent = struct {
    obj: *JsObject,
    event: *DomEvent,
    outer: ?*const ActiveEvent,
};

/// Whether the engine ran out of something, as opposed to a request of the page that cannot work.
/// Decided by name, so that a new limit counts without being listed here.
pub fn isEngineFailure(err: anyerror) bool {
    const name = @errorName(err);
    // CSS drops a declaration whose variables grow too much; the server decides about redirects.
    for ([_][]const u8{ "VarDepthExceeded", "VarOutputTooLarge", "TooManyRedirects" }) |page| {
        if (std.mem.eql(u8, name, page)) return false;
    }
    if (std.mem.endsWith(u8, name, "Exceeded") or std.mem.endsWith(u8, name, "TooLarge") or std.mem.startsWith(u8, name, "TooMany")) return true;
    return switch (err) {
        error.OutOfMemory, error.StackOverflow, error.StackUnderflow, error.WrapperSyncFailed => true,
        else => false,
    };
}

const max_interned_strings: usize = 512;
const max_interned_bytes: usize = 32;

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
    /// Focuses the first of these elements that can take focus.
    focus_first: ?*const fn (?*anyopaque, []const NodeId) anyerror!void = null,
    blur_element: ?*const fn (?*anyopaque, NodeId) anyerror!void = null,
    /// Called after script had a chance to change the document and before that has effects.
    document_changed: ?*const fn (?*anyopaque) anyerror!void = null,
    /// Which `<style>` elements the policies of the page allow. Null when all are.
    style_decisions: ?*const fn (?*anyopaque) anyerror!?*const modern_dom_css.StyleDecisions = null,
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
    event_proto: ?*JsObject = null,
    active_event: ?*const ActiveEvent = null,
    /// Short strings that events repeat, such as type names and keys.
    interned: std.StringHashMapUnmanaged(*JsString) = .empty,
    class_list_proto: ?*JsObject = null,
    local_storage_obj: ?*JsObject = null,
    session_storage_obj: ?*JsObject = null,
    title: MirroredText = .{},
    cookie: MirroredText = .{},
    location_href: MirroredText = .{},
    location_hash: MirroredText = .{},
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
        self.interned.deinit(self.allocator);
        self.allocator.free(self.listeners);
        self.* = undefined;
    }

    pub fn clearState(self: *Bridge) void {
        self.wrappers.clearRetainingCapacity();
        self.interned.clearRetainingCapacity();
        for (self.listeners) |*l| l.in_use = false;
        self.listener_count = 0;
        self.title = .{};
        self.cookie = .{};
        self.location_href = .{};
        self.location_hash = .{};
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
        self.event_proto = null;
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
        try defineHostFn(vm, "setTimeout", self, jsSetTimeout);
        try defineHostFn(vm, "clearTimeout", self, jsClearTimeout);
        try defineHostFn(vm, "setInterval", self, jsSetInterval);
        try defineHostFn(vm, "clearInterval", self, jsClearInterval);
        try defineHostFn(vm, "queueMicrotask", self, jsQueueMicrotask);
        try defineHostFn(vm, "requestAnimationFrame", self, jsRequestAnimationFrame);
        try defineHostFn(vm, "cancelAnimationFrame", self, jsCancelAnimationFrame);

        // 3. Event & StorageEvent constructors
        try defineHostFn(vm, "Event", self, jsEventCtor);
        try defineHostFn(vm, "StorageEvent", self, jsStorageEventCtor);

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
        try addHostMethod(vm, elem_proto, "focus", self, jsElemFocus);
        try addHostMethod(vm, elem_proto, "blur", self, jsElemBlur);
        try addHostMethod(vm, elem_proto, "checkValidity", self, jsElemCheckValidity);
        try addHostMethod(vm, elem_proto, "reportValidity", self, jsElemReportValidity);
        try addHostMethod(vm, elem_proto, "submit", self, jsFormSubmit);
        try addHostMethod(vm, elem_proto, "requestSubmit", self, jsFormRequestSubmit);
        inline for (comptime std.enums.values(ContentProperty)) |property| {
            const accessor = ContentAccessor(property);
            try addHostAccessor(vm, elem_proto, @tagName(property), self, accessor.get, accessor.set);
        }
        try addHostAccessor(vm, elem_proto, "checked", self, jsElemCheckedGet, jsElemCheckedSet);
        self.element_proto = elem_proto;

        const event_proto = try vm.heap.newObject(vm.object_proto);
        try addHostMethod(vm, event_proto, "preventDefault", self, jsEventPreventDefault);
        try addHostMethod(vm, event_proto, "stopPropagation", self, jsEventStopPropagation);
        try addHostMethod(vm, event_proto, "stopImmediatePropagation", self, jsEventStopImmediatePropagation);
        self.event_proto = event_proto;

        // 5. document object
        const doc_obj = try vm.heap.newObject(vm.object_proto);
        try addHostMethod(vm, doc_obj, "getElementById", self, jsDocGetElementById);
        try addHostMethod(vm, doc_obj, "querySelector", self, jsDocQuerySelector);
        try addHostMethod(vm, doc_obj, "querySelectorAll", self, jsDocQuerySelectorAll);
        try addHostMethod(vm, doc_obj, "createElement", self, jsDocCreateElement);
        try addHostMethod(vm, doc_obj, "addEventListener", self, jsElemAddEventListener);
        try addHostMethod(vm, doc_obj, "dispatchEvent", self, jsElemDispatchEvent);
        try addHostAccessor(vm, doc_obj, "activeElement", self, jsDocActiveElement, null);
        try doc_obj.set(ha, "__zbe_nid", .{ .number = @floatFromInt(self.dom.root) });

        const cur_title = try self.readDomTitleAlloc();
        defer self.allocator.free(cur_title);
        try self.title.write(vm, doc_obj, "title", cur_title);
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
        try defineHostFn(vm, "__zbe_getCookie", self, jsDocumentCookieGet);
        try defineHostFn(vm, "__zbe_setCookie", self, jsDocumentCookieSet);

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
        try defineHostFn(vm, "addEventListener", self, jsWindowAddEventListener);
        try defineHostFn(vm, "removeEventListener", self, jsWindowRemoveEventListener);
        try defineHostFn(vm, "getComputedStyle", self, jsWindowGetComputedStyle);
        try defineHostFn(vm, "matchMedia", self, jsWindowMatchMedia);

        // 10. Fetch, Headers, Request, Response, AbortController, AbortSignal, FormData
        if (self.fetch_host) |*fh| {
            fh.refresh_cookie_ctx = self;
            fh.refresh_cookie_fn = bridgeRefreshCookieCb;
            fh.sync_dom_fn = bridgeSyncDomCb;
            fh.report_exception_fn = bridgeReportExceptionCb;
            fh.failures = .{ .ctx = self, .note_fn = bridgeNoteFailureCb };
            try fetch_mod.installApis(fh);
            if (vm.global_env.get("fetch")) |fv| try win_obj.set(ha, "fetch", fv);
        }

        // 11. CacheStorage (`caches`) & IndexedDB-lite (`indexedDB`, `IDBKeyRange`)
        if (self.storage_host) |*sh| {
            sh.failures = .{ .ctx = self, .note_fn = bridgeNoteFailureCb };
            try storage_bindings_mod.installApis(sh, win_obj);
        }

        // 12. Streaming (`EventSource`, `WebSocket`)
        if (self.streaming_host) |*sth| {
            sth.report_exception_ctx = self;
            sth.report_exception_fn = bridgeReportExceptionCb;
            sth.failures = .{ .ctx = self, .note_fn = bridgeNoteFailureCb };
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

        try self.location_href.write(vm, loc_obj, "href", raw);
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
            // An empty fragment is left out, although the URL keeps its "#".
            const frag = u.fragment() orelse "";
            if (frag.len > 0) {
                const hash_s = try std.fmt.allocPrint(self.allocator, "#{s}", .{frag});
                defer self.allocator.free(hash_s);
                try self.location_hash.write(vm, loc_obj, "hash", hash_s);
            } else {
                try self.location_hash.write(vm, loc_obj, "hash", "");
            }
        } else |_| {
            try loc_obj.set(ha, "protocol", .{ .string = try vm.heap.newString("about:") });
            try loc_obj.set(ha, "host", .{ .string = try vm.heap.newString("") });
            try loc_obj.set(ha, "hostname", .{ .string = try vm.heap.newString("") });
            try loc_obj.set(ha, "port", .{ .string = try vm.heap.newString("") });
            try loc_obj.set(ha, "pathname", .{ .string = try vm.heap.newString(if (std.mem.startsWith(u8, raw, "about:")) raw[6..] else raw) });
            try loc_obj.set(ha, "search", .{ .string = try vm.heap.newString("") });
            try self.location_hash.write(vm, loc_obj, "hash", "");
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
                        error.JsException => .null_val,
                        else => return err,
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
                        error.JsException => return self.allocator.dupe(u8, "null"),
                        else => return err,
                    };
                    if (res == .string) return self.allocator.dupe(u8, res.string.bytes);
                }
            }
        }
        return self.allocator.dupe(u8, "null");
    }

    /// Runs a listener and the microtasks it queued. An exception of the page goes to the console,
    /// after which the page carries on; any other error is returned.
    fn callListener(self: *Bridge, callback: Value, this_val: Value, ev_obj: *JsObject) !void {
        const vm = &self.js.inner;
        vm.resetInstructionCount();
        _ = vm.callValue(callback, this_val, &.{.{ .object = ev_obj }}) catch |err| try self.reportException(err);
        vm.drainMicrotasks() catch |err| try self.reportException(err);
    }

    /// Logs the uncaught exception behind `error.JsException`. Returns every other error.
    fn reportException(self: *Bridge, err: anyerror) !void {
        if (err != error.JsException) return err;
        const vm = &self.js.inner;
        const exception: Value = vm.thrown orelse .undefined;
        const thrown = try exception.formatAlloc(self.allocator);
        defer self.allocator.free(thrown);
        vm.thrown = null;
        const message = try std.fmt.allocPrint(self.allocator, "script error: {s}", .{thrown});
        defer self.allocator.free(message);
        try self.console.push(.err, message);
    }

    /// Makes the dispatch in progress fail with `err`, also when script catches the error that a
    /// binding returns for it. The binding that started an inner dispatch does the same to the outer.
    fn failDispatch(self: *Bridge, err: anyerror) anyerror {
        self.markDispatch(err);
        return err;
    }

    fn markDispatch(self: *Bridge, err: anyerror) void {
        const active = self.active_event orelse return;
        if (active.event.listener_failure == null) active.event.listener_failure = err;
    }

    /// Fails the dispatch in progress if `err` is an engine failure. Returns `err`.
    fn noteFailure(self: *Bridge, err: anyerror) anyerror {
        return if (isEngineFailure(err)) self.failDispatch(err) else err;
    }

    /// What a binding returns when the document refused a change: `fallback` if the page asked
    /// for something impossible, or the error if the engine failed.
    fn refused(self: *Bridge, err: anyerror, fallback: Value) !Value {
        return if (isEngineFailure(err)) self.failDispatch(err) else fallback;
    }

    fn focusFirst(self: *Bridge, nodes: []const NodeId) !void {
        const f = self.host.focus_first orelse return;
        f(self.host.ctx, nodes) catch |err| return self.failDispatch(err);
    }

    pub fn dispatchDocumentLifecycleEvent(self: *Bridge, event_type: []const u8) !void {
        if (self.dom.root == dom_runtime_v2.none) return;
        var ev = DomEvent{
            .type_name = event_type,
            .bubbles = true,
            .cancelable = false,
            .is_trusted = true,
        };
        _ = try self.events.dispatch(self.dom, self.dom.root, &ev);
        try self.dispatchWindowEvent(event_type, null);
    }

    pub fn dispatchWindowEvent(self: *Bridge, event_type: []const u8, state_json: ?[]const u8) !void {
        return self.dispatchWindowEventInner(event_type, state_json, null, true);
    }

    pub fn dispatchHashChange(self: *Bridge, old_url: []const u8, new_url: []const u8) !void {
        return self.dispatchWindowEventInner("hashchange", null, .{ old_url, new_url }, true);
    }

    fn dispatchWindowEventInner(
        self: *Bridge,
        event_type: []const u8,
        state_json: ?[]const u8,
        hash_change: ?[2][]const u8,
        is_trusted: bool,
    ) !void {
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
        try ev_obj.set(ha, "isTrusted", .{ .bool_val = is_trusted });
        if (std.mem.eql(u8, event_type, "popstate")) {
            const st_val = try self.parseJsonToJsValue(state_json);
            try ev_obj.set(ha, "state", st_val);
        }
        if (hash_change) |urls| {
            try ev_obj.set(ha, "oldURL", .{ .string = try vm.heap.newString(urls[0]) });
            try ev_obj.set(ha, "newURL", .{ .string = try vm.heap.newString(urls[1]) });
        }

        // Fire inline property handler (onpopstate / onload / onbeforeunload)
        const prop_name: ?[]const u8 = if (std.mem.eql(u8, event_type, "popstate"))
            "onpopstate"
        else if (std.mem.eql(u8, event_type, "load"))
            "onload"
        else if (std.mem.eql(u8, event_type, "beforeunload"))
            "onbeforeunload"
        else if (std.mem.eql(u8, event_type, "hashchange"))
            "onhashchange"
        else
            null;
        if (prop_name) |pn| {
            if (win_obj.getOwn(pn)) |cb| {
                if (cb == .function or cb == .native_fn) {
                    try self.callListener(cb, .{ .object = win_obj }, ev_obj);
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
        for (cbs[0..count]) |cb| try self.callListener(cb, .{ .object = win_obj }, ev_obj);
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
        try ev_obj.set(ha, "isTrusted", .{ .bool_val = true });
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
                try self.callListener(cb, .{ .object = win_obj }, ev_obj);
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
        for (cbs[0..count]) |cb| try self.callListener(cb, .{ .object = win_obj }, ev_obj);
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
        defer self.allocator.free(cookie_hdr);
        try self.cookie.write(vm, doc_obj, "cookie", cookie_hdr);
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
            if (try self.title.pageAssigned(vm, doc_obj, "title")) |assigned| {
                try self.writeDomTitle(assigned.bytes);
                try self.title.write(vm, doc_obj, "title", assigned.bytes);
            }
            if (try self.cookie.pageAssigned(vm, doc_obj, "cookie")) |assigned| {
                _ = try self.profile.cookies.setCookie(
                    self.current_url.*,
                    assigned.bytes,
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

        // 2. Sync each wrapped element (index loop to avoid slice invalidation)
        var w_idx: usize = 0;
        while (w_idx < self.wrappers.items.len) : (w_idx += 1) {
            const entry = self.wrappers.items[w_idx];
            if (self.dom.get(entry.node_id) == null) continue;

            if (wrapperIsUntouched(&entry)) {
                if (entry.generation != self.dom.generation) try self.refreshWrapperEntryByIndex(w_idx);
                continue;
            }

            try self.applyShadowedContent(entry.obj, entry.node_id);
            // A page's own toString() may have wrapped more nodes and moved the entries.
            const w = &self.wrappers.items[w_idx];
            // Reported only after the refresh below, or the assignment would fail every later sync.
            var failure: ?anyerror = null;

            if (try w.class_name.pageAssigned(vm, w.obj, "className")) |text| {
                self.dom.setAttribute(w.node_id, "class", text.bytes) catch |err| {
                    if (isEngineFailure(err)) failure = err;
                };
            }

            if (try w.id.pageAssigned(vm, w.obj, "id")) |text| {
                self.dom.setAttribute(w.node_id, "id", text.bytes) catch |err| {
                    if (isEngineFailure(err)) failure = err;
                };
            }

            if (try w.value.pageAssigned(vm, w.obj, "value")) |text| {
                dom_runtime_v2.forms.setValue(self.dom, w.node_id, text.bytes) catch |err| {
                    if (isEngineFailure(err)) failure = err;
                };
            }

            try self.refreshWrapperEntryByIndex(w_idx);
            if (failure) |err| return self.failDispatch(err);
        }

        if (self.host.document_changed) |f| f(self.host.ctx) catch |err| return self.noteFailure(err);

        // 3. Detect `location.href = "..."` and `location.hash = "..."` assignments
        if (self.location_obj) |loc_obj| {
            if (try self.location_hash.pageAssigned(vm, loc_obj, "hash")) |assigned| {
                try self.location_hash.write(vm, loc_obj, "hash", if (self.location_hash.js) |js| js.bytes else "");
                const name = if (std.mem.startsWith(u8, assigned.bytes, "#")) assigned.bytes[1..] else assigned.bytes;
                const url = self.current_url.*;
                const base = url[0 .. std.mem.indexOfScalar(u8, url, '#') orelse url.len];
                const target = try std.fmt.allocPrint(self.allocator, "{s}#{s}", .{ base, name });
                defer self.allocator.free(target);
                if (self.host.location_assign) |assign_fn| {
                    assign_fn(self.host.ctx, target, false) catch |err| {
                        if (isEngineFailure(err)) return err;
                    };
                }
            }
            if (try self.location_href.pageAssigned(vm, loc_obj, "href")) |target| {
                // `href` keeps naming the current document until the navigation happens, so one
                // assignment asks for exactly one navigation.
                try self.location_href.write(vm, loc_obj, "href", self.current_url.*);
                if (self.host.location_assign) |assign_fn| {
                    assign_fn(self.host.ctx, target.bytes, false) catch |err| {
                        if (isEngineFailure(err)) return err;
                    };
                }
            }
        }
    }

    /// A conversion of the page that throws here leaves the document behind the page's state, so
    /// for a dispatch it is a failure and not an exception of the listener.
    fn syncAroundListener(self: *Bridge) !void {
        self.syncWrappersToDom() catch |err| return if (err == error.JsException) error.WrapperSyncFailed else err;
    }

    fn wrapperIsUntouched(w: *const WrapperEntry) bool {
        for (std.enums.values(ContentProperty)) |property| {
            if (w.obj.getOwnProp(@tagName(property)) != null) return false;
        }
        if (w.obj.getOwnProp("checked") != null) return false;
        return w.class_name.isUntouched(w.obj, "className") and
            w.id.isUntouched(w.obj, "id") and
            w.value.isUntouched(w.obj, "value");
    }

    /// `Object.assign` and similar built-ins store plain values on the element without calling the
    /// prototype's setters. Applies such values to the document and uncovers the accessors again.
    fn applyShadowedContent(self: *Bridge, obj: *JsObject, node_id: NodeId) !void {
        if (isInputElement(self.dom, node_id)) {
            if (obj.getOwnProp("checked")) |own| {
                if (!own.isAccessor() and obj.delete("checked")) dom_runtime_v2.forms.assignChecked(self.dom, node_id, own.val.isTruthy());
            }
        }
        var assigned: ?struct { ContentProperty, Value } = null;
        for ([_]ContentProperty{ .textContent, .outerHTML, .innerHTML }) |property| {
            const own = obj.getOwnProp(@tagName(property)) orelse continue;
            if (own.isAccessor() or !obj.delete(@tagName(property))) continue;
            assigned = .{ property, own.val };
        }
        const property, const val = assigned orelse return;
        try self.setContent(node_id, property, try self.contentText(val));
    }

    fn contentText(self: *Bridge, val: Value) ![]const u8 {
        if (val == .null_val) return "";
        return (try self.js.inner.valueToString(val)).bytes;
    }

    fn setContent(self: *Bridge, node_id: NodeId, property: ContentProperty, text: []const u8) !void {
        const result = switch (property) {
            .textContent => self.dom.setTextContent(node_id, text),
            .innerHTML => modern_dom_css.setInnerHtmlWithFragment(self.allocator, self.dom, node_id, text),
            .outerHTML => modern_dom_css.setOuterHtmlWithFragment(self.allocator, self.dom, node_id, text),
        };
        result catch |err| {
            if (isEngineFailure(err)) return self.failDispatch(err);
        };
    }

    /// Current value of a content property. Must be called with page assignments already synced.
    fn readContent(self: *Bridge, node_id: NodeId, property: ContentProperty) !*JsString {
        const entry = for (self.wrappers.items) |*w| {
            if (w.node_id == node_id) break w;
        } else return self.internString("");
        const cached = entry.content.getPtr(property);
        if (cached.generation == self.dom.generation) return cached.text.js.?;

        const text = switch (property) {
            .textContent => self.dom.getTextContent(self.allocator, node_id),
            .innerHTML => modern_dom_css.serializeInnerHtmlAlloc(self.allocator, self.dom, node_id, .{}, &.{}),
            .outerHTML => modern_dom_css.serializeOuterHtmlAlloc(self.allocator, self.dom, node_id, .{}),
        } catch |err| if (isEngineFailure(err)) return self.failDispatch(err) else try self.allocator.dupe(u8, "");
        defer self.allocator.free(text);
        const js = try cached.text.string(&self.js.inner.heap, text);
        cached.generation = self.dom.generation;
        return js;
    }

    /// Shared JS string for short text that repeats, so that events do not fill the JS heap.
    fn internString(self: *Bridge, text: []const u8) !*JsString {
        const heap = &self.js.inner.heap;
        if (text.len > max_interned_bytes) return heap.newString(text);
        if (self.interned.get(text)) |js| return js;
        const js = try heap.newString(text);
        if (self.interned.count() < max_interned_strings) try self.interned.put(self.allocator, js.bytes, js);
        return js;
    }

    pub fn refreshAllWrappers(self: *Bridge) !void {
        var idx: usize = 0;
        while (idx < self.wrappers.items.len) : (idx += 1) {
            if (self.wrappers.items[idx].generation == self.dom.generation) continue;
            try self.refreshWrapperEntryByIndex(idx);
        }
        if (self.doc_obj) |doc_obj| {
            const vm = &self.js.inner;
            const cur_title = try self.readDomTitleAlloc();
            defer self.allocator.free(cur_title);
            try self.title.write(vm, doc_obj, "title", cur_title);
            try self.refreshDocumentCookie();
        }
        try self.refreshStorageLengths();
        if (self.host.document_changed) |f| f(self.host.ctx) catch |err| return self.noteFailure(err);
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
                if (w.generation != self.dom.generation) try self.refreshWrapperEntryByIndex(idx);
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
        if (self.findWrapperObj(n.shadow_root)) |sr_obj| try sr_obj.set(ha, "host", .{ .object = obj });

        try self.wrappers.append(self.allocator, .{ .node_id = node_id, .obj = obj });
        const new_idx = self.wrappers.items.len - 1;
        errdefer _ = self.wrappers.pop();

        try self.refreshWrapperEntryByIndex(new_idx);
        return .{ .object = obj };
    }

    fn refreshWrapperEntryByIndex(self: *Bridge, idx: usize) !void {
        const vm = &self.js.inner;
        const ha = vm.heap.alloc();
        const entry = &self.wrappers.items[idx];
        const node_id = entry.node_id;
        const obj = entry.obj;
        const generation = self.dom.generation;

        try entry.class_name.write(vm, obj, "className", self.dom.getAttribute(node_id, "class") orelse "");
        try entry.id.write(vm, obj, "id", self.dom.getAttribute(node_id, "id") orelse "");

        const val_str = dom_runtime_v2.forms.getValue(self.dom, self.allocator, node_id) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidNode => try self.allocator.dupe(u8, ""),
        };
        defer self.allocator.free(val_str);
        try entry.value.write(vm, obj, "value", val_str);

        if (self.dom.get(node_id)) |node| {
            if (node.isShadowRoot()) {
                const mode_str: []const u8 = switch (node.shadow_mode) {
                    .open => "open",
                    .closed => "closed",
                };
                try obj.set(ha, "mode", .{ .string = try self.internString(mode_str) });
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
        // Wrapping a shadow root above may have moved the entry.
        self.wrappers.items[idx].generation = generation;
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

    fn registerJsListener(self: *Bridge, node_id: NodeId, type_name: []const u8, callback: Value, options: dom_runtime_v2.ListenerOptions) !void {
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
        _ = self.events.addEventListener(node_id, type_name, domEventTrampoline, entry, options) catch |err| {
            entry.in_use = false;
            self.listener_count -= 1;
            return err;
        };
    }
};

/// `func`, but an engine failure that it returns also fails the dispatch in progress, because the VM
/// lets script catch most errors of the host.
fn guarded(comptime func: js_v2.NativeFnPtr) js_v2.NativeFnPtr {
    return struct {
        fn call(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            return func(vm_p, ctx, this_val, args) catch |err| return bridgeFromCtx(ctx).noteFailure(err);
        }
    }.call;
}

fn defineHostFn(vm: *Vm, name: []const u8, bridge: *Bridge, comptime func: js_v2.NativeFnPtr) !void {
    try vm.defineHostFn(name, bridge, guarded(func));
}

fn addHostMethod(
    vm: *Vm,
    obj: *JsObject,
    name: []const u8,
    bridge: *Bridge,
    comptime func: js_v2.NativeFnPtr,
) !void {
    const nf = try vm.heap.newNativeFn(name, guarded(func), bridge);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = nf });
}

fn addHostAccessor(
    vm: *Vm,
    obj: *JsObject,
    name: []const u8,
    bridge: *Bridge,
    comptime get: js_v2.NativeFnPtr,
    comptime set: ?js_v2.NativeFnPtr,
) !void {
    _ = try obj.defineProperty(vm.heap.alloc(), name, .{
        .has_get = true,
        .getter = .{ .native_fn = try vm.heap.newNativeFn(name, guarded(get), bridge) },
        .has_set = set != null,
        .setter = if (set) |f| .{ .native_fn = try vm.heap.newNativeFn(name, guarded(f), bridge) } else .undefined,
        .has_enumerable = true,
        .enumerable = true,
        .has_configurable = true,
        .configurable = true,
    });
}

fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

fn bridgeFromCtx(ctx: ?*anyopaque) *Bridge {
    return @ptrCast(@alignCast(ctx.?));
}

pub fn extractNodeId(val: Value) ?NodeId {
    if (val != .object) return null;
    const nid_val = val.object.getOwn("__zbe_nid") orelse return null;
    if (nid_val != .number) return null;
    const n = nid_val.number;
    if (!std.math.isFinite(n) or n < 0 or n >= @as(f64, @floatFromInt(dom_runtime_v2.none))) return null;
    return @intFromFloat(n);
}

fn ContentAccessor(comptime property: ContentProperty) type {
    return struct {
        fn get(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            const node_id = extractNodeId(this_val) orelse
                return vmFromOpaque(vm_p).throwJsError("TypeError", "Illegal invocation");
            try bridge.syncWrappersToDom();
            return .{ .string = try bridge.readContent(node_id, property) };
        }

        fn set(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            const node_id = extractNodeId(this_val) orelse
                return vmFromOpaque(vm_p).throwJsError("TypeError", "Illegal invocation");
            const text = try bridge.contentText(if (args.len > 0) args[0] else .undefined);
            // Earlier assignments to other properties take effect first.
            try bridge.syncWrappersToDom();
            try bridge.setContent(node_id, property, text);
            try bridge.refreshAllWrappers();
            return .undefined;
        }
    };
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
    try obj.set(ha, "isTrusted", .{ .bool_val = false });
    return .{ .object = obj };
}

/// The event behind `this_val` while one of its listeners runs. An event object the page kept
/// after its dispatch no longer refers to anything.
fn activeEvent(ctx: ?*anyopaque, this_val: Value) ?*DomEvent {
    if (this_val != .object) return null;
    var cur = bridgeFromCtx(ctx).active_event;
    while (cur) |active| : (cur = active.outer) {
        if (active.obj == this_val.object) return active.event;
    }
    return null;
}

fn jsEventPreventDefault(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const ev = activeEvent(ctx, this_val) orelse return .undefined;
    ev.preventDefault();
    try this_val.object.set(vmFromOpaque(vm_p).heap.alloc(), "defaultPrevented", .{ .bool_val = ev.default_prevented });
    return .undefined;
}

fn jsEventStopPropagation(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    if (activeEvent(ctx, this_val)) |ev| ev.stopPropagation();
    return .undefined;
}

fn jsEventStopImmediatePropagation(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    if (activeEvent(ctx, this_val)) |ev| ev.stopImmediatePropagation();
    return .undefined;
}

fn setEventPayload(bridge: *Bridge, ev_obj: *JsObject, payload: dom_runtime_v2.EventPayload) !void {
    const vm = &bridge.js.inner;
    const ha = vm.heap.alloc();
    switch (payload) {
        .none => {},
        .pointer => |p| {
            const numbers = [_]struct { []const u8, f64 }{
                .{ "clientX", p.client_x },
                .{ "clientY", p.client_y },
                .{ "x", p.client_x },
                .{ "y", p.client_y },
                .{ "pageX", p.page_x },
                .{ "pageY", p.page_y },
                .{ "screenX", p.client_x },
                .{ "screenY", p.client_y },
                .{ "deltaX", p.delta_x },
                .{ "deltaY", p.delta_y },
                .{ "button", @floatFromInt(p.button) },
                .{ "buttons", @floatFromInt(p.buttons) },
                .{ "detail", @floatFromInt(p.click_count) },
                .{ "pointerId", @floatFromInt(p.pointer_id) },
            };
            for (numbers) |entry| try ev_obj.set(ha, entry[0], .{ .number = entry[1] });
            try ev_obj.set(ha, "pointerType", .{ .string = try bridge.internString(p.pointer_type) });
            try setEventModifiers(vm, ev_obj, p.modifiers);
        },
        .key => |k| {
            try ev_obj.set(ha, "key", .{ .string = try bridge.internString(k.key) });
            try ev_obj.set(ha, "code", .{ .string = try bridge.internString(k.code) });
            try ev_obj.set(ha, "location", .{ .number = @floatFromInt(k.location) });
            try ev_obj.set(ha, "repeat", .{ .bool_val = k.repeat });
            try setEventModifiers(vm, ev_obj, k.modifiers);
        },
        .text_input => |t| {
            try ev_obj.set(ha, "data", if (t.data) |d| .{ .string = try bridge.internString(d) } else .null_val);
            try ev_obj.set(ha, "inputType", .{ .string = try bridge.internString(t.input_type) });
        },
    }
}

fn setEventModifiers(vm: *Vm, ev_obj: *JsObject, modifiers: dom_runtime_v2.Modifiers) !void {
    const ha = vm.heap.alloc();
    try ev_obj.set(ha, "altKey", .{ .bool_val = modifiers.alt });
    try ev_obj.set(ha, "ctrlKey", .{ .bool_val = modifiers.ctrl });
    try ev_obj.set(ha, "metaKey", .{ .bool_val = modifiers.meta });
    try ev_obj.set(ha, "shiftKey", .{ .bool_val = modifiers.shift });
}

fn setEventFields(bridge: *Bridge, ev_obj: *JsObject, event: *const DomEvent, current_target: Value) !void {
    const ha = bridge.js.inner.heap.alloc();
    try ev_obj.set(ha, "type", .{ .string = try bridge.internString(event.type_name) });
    try ev_obj.set(ha, "bubbles", .{ .bool_val = event.bubbles });
    try ev_obj.set(ha, "cancelable", .{ .bool_val = event.cancelable });
    try ev_obj.set(ha, "defaultPrevented", .{ .bool_val = event.default_prevented });
    try ev_obj.set(ha, "isTrusted", .{ .bool_val = event.is_trusted });
    try setEventPayload(bridge, ev_obj, event.payload);
    try ev_obj.set(ha, "target", try bridge.wrapNode(event.target));
    try ev_obj.set(ha, "currentTarget", current_target);
}

fn domEventTrampoline(ctx: ?*anyopaque, event: *DomEvent, _: *Dom) void {
    const listener: *JsListener = @ptrCast(@alignCast(ctx.?));
    if (!listener.in_use) return;
    runDomListener(listener, event) catch |err| {
        if (event.listener_failure == null) event.listener_failure = err;
    };
}

/// Reserves room for the fields that `setEventFields` writes: the JS heap keeps every array that
/// grew, so adding them one by one costs several times their size.
fn newEventObject(bridge: *Bridge, payload: dom_runtime_v2.EventPayload) !*JsObject {
    const heap = &bridge.js.inner.heap;
    const ev_obj = try heap.newObject(bridge.event_proto);
    const field_count: usize = switch (payload) {
        .none => 7,
        .pointer => 26,
        .key => 15,
        .text_input => 9,
    };
    try ev_obj.props.ensureTotalCapacityPrecise(heap.alloc(), field_count);
    return ev_obj;
}

fn runDomListener(listener: *JsListener, event: *DomEvent) !void {
    const bridge = listener.bridge;

    try bridge.syncAroundListener();

    // Every listener of one dispatch gets the same object, with its fields set again each time.
    const ev_obj: *JsObject = if (event.script_object) |existing|
        @ptrCast(@alignCast(existing))
    else
        try newEventObject(bridge, event.payload);
    event.script_object = ev_obj;
    const cur_val = try bridge.wrapNode(event.current_target);
    try setEventFields(bridge, ev_obj, event, cur_val);

    const active = ActiveEvent{ .obj = ev_obj, .event = event, .outer = bridge.active_event };
    bridge.active_event = &active;
    defer bridge.active_event = active.outer;

    try bridge.callListener(listener.callback, cur_val, ev_obj);
    try bridge.syncAroundListener();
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

fn jsDocActiveElement(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const doc = bridge.dom;
    if (doc.activeElement()) |id| {
        // Outside its shadow tree, focus shows only as the host.
        return bridge.wrapNode(dom_runtime_v2.shadow.retarget(doc, id, doc.root));
    }
    for ([_]NodeId{ doc.body_id, doc.html_id }) |id| {
        if (doc.isConnected(id)) return bridge.wrapNode(id);
    }
    return .null_val;
}

fn jsDocCreateElement(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    if (args.len == 0) return .null_val;
    const tag_s = try vm.valueToString(args[0]);
    const nid = bridge.dom.createElement(tag_s.bytes) catch |err| return bridge.refused(err, .null_val);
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
    bridge.dom.appendChild(parent_id, child_id) catch |err| return bridge.refused(err, .null_val);
    try bridge.refreshAllWrappers();
    return args[0];
}

fn jsElemRemoveChild(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const parent_id = extractNodeId(this_val) orelse return .null_val;
    if (args.len == 0) return .null_val;
    const child_id = extractNodeId(args[0]) orelse return .null_val;
    _ = bridge.dom.removeChild(parent_id, child_id) catch |err| return bridge.refused(err, .null_val);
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
    bridge.dom.setAttribute(nid, name_s.bytes, val_s.bytes) catch |err| return bridge.refused(err, .undefined);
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
    const options: Value = if (args.len > 2) args[2] else .undefined;
    const capture = switch (options) {
        .object => |o| if (o.get("capture")) |v| v.isTruthy() else false,
        else => options.isTruthy(),
    };
    try bridge.registerJsListener(nid, type_s.bytes, args[1], .{ .capture = capture });
    return .undefined;
}

fn isInputElement(doc: *const Dom, id: NodeId) bool {
    const n = doc.get(id) orelse return false;
    return n.kind == .element and std.mem.eql(u8, n.tag, "input");
}

fn jsElemCheckedGet(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    // All elements share one prototype, but only inputs have this property.
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (!isInputElement(bridge.dom, nid)) return .undefined;
    try bridge.syncWrappersToDom();
    return .{ .bool_val = dom_runtime_v2.forms.isChecked(bridge.dom, nid) };
}

fn jsElemCheckedSet(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const val: Value = if (args.len > 0) args[0] else .undefined;
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (!isInputElement(bridge.dom, nid)) {
        try this_val.object.set(vmFromOpaque(vm_p).heap.alloc(), "checked", val);
        return .undefined;
    }
    try bridge.syncWrappersToDom();
    dom_runtime_v2.forms.assignChecked(bridge.dom, nid, val.isTruthy());
    try bridge.refreshAllWrappers();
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
    const not_prevented = bridge.events.dispatch(bridge.dom, nid, &ev) catch |err| switch (err) {
        error.InvalidTarget => return .{ .bool_val = false },
        else => return bridge.failDispatch(err),
    };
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
        if (bridge.dom.classListAdd(nid, s.bytes)) |_| {} else |err| _ = try bridge.refused(err, .undefined);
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
        if (bridge.dom.classListRemove(nid, s.bytes)) |_| {} else |err| _ = try bridge.refused(err, .undefined);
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
    const added = bridge.dom.classListToggle(nid, s.bytes) catch |err| return bridge.refused(err, .{ .bool_val = false });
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

fn bridgeReportExceptionCb(ctx: ?*anyopaque, err: anyerror) anyerror!void {
    return bridgeFromCtx(ctx).reportException(err);
}

fn bridgeNoteFailureCb(ctx: ?*anyopaque, err: anyerror) void {
    if (isEngineFailure(err)) bridgeFromCtx(ctx).markDispatch(err);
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
    return error.ListenerLimitExceeded;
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
    try bridge.dispatchWindowEventInner(type_name, null, null, false);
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

fn jsElemFocus(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    try bridge.focusFirst(&.{nid});
    return .undefined;
}

fn jsElemBlur(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (bridge.host.blur_element) |f| {
        f(bridge.host.ctx, nid) catch |err| return bridge.failDispatch(err);
    }
    return .undefined;
}

fn jsElemCheckValidity(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return checkValidity(bridgeFromCtx(ctx), this_val, null);
}

fn jsElemReportValidity(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    var unhandled: std.ArrayList(NodeId) = .empty;
    defer unhandled.deinit(bridge.allocator);
    const valid = try checkValidity(bridge, this_val, &unhandled);
    try bridge.focusFirst(unhandled.items);
    return valid;
}

/// Collects in `unhandled` the invalid controls whose `invalid` event no listener canceled.
fn checkValidity(bridge: *Bridge, this_val: Value, unhandled: ?*std.ArrayList(NodeId)) !Value {
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .{ .bool_val = true };
    const n = bridge.dom.get(nid) orelse return .{ .bool_val = true };
    if (n.kind == .element and std.mem.eql(u8, n.tag, "form")) {
        const res = forms_mod.validateFormReporting(bridge.allocator, bridge.dom, bridge.events, nid, true, unhandled) catch |err| return bridge.failDispatch(err);
        return .{ .bool_val = res.valid };
    }
    const form_id = dom_runtime_v2.forms.findAncestorForm(bridge.dom, nid);
    const res = try forms_mod.validateControl(bridge.allocator, bridge.dom, nid, form_id);
    if (!res.valid) {
        var ev = DomEvent{ .type_name = "invalid", .bubbles = false, .cancelable = true, .is_trusted = true };
        const not_prevented = bridge.events.dispatch(bridge.dom, nid, &ev) catch |err| return bridge.failDispatch(err);
        if (not_prevented) {
            if (unhandled) |list| try list.append(bridge.allocator, nid);
        }
    }
    return .{ .bool_val = res.valid };
}

fn jsFormSubmit(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    if (bridge.host.submit_form) |f| {
        _ = f(bridge.host.ctx, nid, null, true) catch |err| return bridge.refused(err, .undefined);
    }
    return .undefined;
}

fn jsFormRequestSubmit(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();
    const nid = extractNodeId(this_val) orelse return .undefined;
    const submitter: ?NodeId = if (args.len > 0) extractNodeId(args[0]) else null;
    if (bridge.host.submit_form) |f| {
        _ = f(bridge.host.ctx, nid, submitter, false) catch |err| return bridge.refused(err, .undefined);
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
    modern_dom_css.insertAdjacentHtmlWithFragment(
        bridge.allocator,
        bridge.dom,
        nid,
        pos_s.bytes,
        html_s.bytes,
    ) catch |err| return bridge.noteFailure(err);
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
    ) catch |err| return bridge.refused(err, .{ .string = try vm.heap.newString("") });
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

    const sr_id = bridge.dom.attachShadow(nid, mode) catch |err| return bridge.noteFailure(err);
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
    const styles = if (bridge.host.style_decisions) |f| try f(bridge.host.ctx) else null;
    var cs = modern_dom_css.computeElementStyleForDom(
        bridge.allocator,
        bridge.dom,
        nid,
        styles,
        bridge.external_stylesheets,
        mctx,
        .{},
    ) catch |err| return bridge.refused(err, .{ .object = style_obj });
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
