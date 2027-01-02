const std = @import("std");
const net_mod = @import("net");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const render_mod = @import("render");
const storage_mod = @import("storage");
const css_mod = @import("css");
const collection_mod = @import("bridge/collection.zig");
const cross_origin_mod = @import("bridge/cross_origin.zig");
const document_mod = @import("bridge/document.zig");
const event_target_mod = @import("bridge/event_target.zig");
const failures_mod = @import("bridge/failures.zig");
const focus_mod = @import("bridge/focus.zig");
const frames_mod = @import("bridge/frames.zig");
const handlers_mod = @import("bridge/handlers.zig");
const history_mod = @import("bridge/history.zig");
const host_fn_mod = @import("bridge/host_fn.zig");
const image_element_mod = @import("bridge/image_element.zig");
const interfaces_mod = @import("bridge/interfaces.zig");
const json_mod = @import("bridge/json.zig");
const markup_writing_mod = @import("bridge/markup_writing.zig");
const messages_mod = @import("bridge/messages.zig");
const registry_mod = @import("bridge/registry.zig");
const rejections_mod = @import("bridge/rejections.zig");
const console_api_mod = @import("bridge/console_api.zig");
const contexts_mod = @import("devtools/contexts.zig");
const exceptions_mod = @import("devtools/exceptions.zig");
const sandbox_mod = @import("bridge/sandbox.zig");
const shared_mod = @import("bridge/shared.zig");
const strings_mod = @import("bridge/strings.zig");
const style_declaration_mod = @import("bridge/style_declaration.zig");
const sheet_imports_mod = @import("engine/sheet_imports.zig");
const sheet_urls_mod = @import("engine/sheet_urls.zig");
const style_sheets_mod = @import("bridge/style_sheets.zig");
const web_storage_mod = @import("bridge/web_storage.zig");
const window_mod = @import("bridge/window.zig");
const wrappers_mod = @import("bridge/wrappers.zig");
const computed_style = @import("computed_style.zig");
const used_values = @import("used_values.zig");
const StyleResolver = @import("style_resolver.zig").StyleResolver;
const console_mod = @import("console.zig");
const devtools_mod = @import("devtools.zig");
const fetch_mod = @import("fetch.zig");
const storage_bindings_mod = @import("storage_bindings.zig");
const images_mod = @import("engine/images.zig");
const loads_mod = @import("engine/loads.zig");
const streaming_mod = @import("streaming.zig");
const timers_mod = @import("timers.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const EventDispatcher = dom_runtime_mod.EventDispatcher;
const JsObject = js_mod.value.JsObject;

pub const numbers = @import("bridge/numbers.zig");
pub const isEngineFailure = failures_mod.isEngineFailure;
pub const extractNodeId = host_fn_mod.extractNodeId;

/// Who gave an element its event handler attribute.
pub const HandlerSource = enum { markup, script };

pub const HostCallbacks = struct {
    ctx: ?*anyopaque = null,
    history_push_state: ?*const fn (?*anyopaque, []const u8, ?[]const u8, bool) anyerror!void = null,
    history_go: ?*const fn (?*anyopaque, i32) anyerror!bool = null,
    history_length: ?*const fn (?*anyopaque) usize = null,
    history_state_json: ?*const fn (?*anyopaque) ?[]const u8 = null,
    /// The last is the window whose script asks.
    location_assign: ?*const fn (?*anyopaque, []const u8, bool, *Bridge) anyerror!void = null,
    /// The address that scripts see, which a change of the fragment that still waits has already.
    shown_url: ?*const fn (?*anyopaque) []const u8 = null,
    location_reload: ?*const fn (?*anyopaque) anyerror!void = null,
    submit_form: ?*const fn (?*anyopaque, NodeId, ?NodeId, bool) anyerror!bool = null,
    /// Sends a click of a script and does what the element does when clicked. Whether nothing canceled it.
    send_click: ?*const fn (?*anyopaque, NodeId, *dom_runtime_mod.Event) anyerror!bool = null,
    /// Focuses the first of these elements that can take focus.
    focus_first: ?*const fn (?*anyopaque, []const NodeId) anyerror!void = null,
    /// Tells the user what is wrong with the first of these invalid controls that can take focus.
    report_invalid: ?*const fn (?*anyopaque, []const NodeId) anyerror!void = null,
    blur_element: ?*const fn (?*anyopaque, NodeId) anyerror!void = null,
    /// How far the text of a field is scrolled, after scrolling it to where a number is given.
    scroll_field: ?*const fn (?*anyopaque, NodeId, [2]?f32) anyerror![2]f32 = null,
    /// Called after each call by which script can have changed the document.
    document_changed: ?*const fn (?*anyopaque) anyerror!void = null,
    /// Opens or closes a document, or writes markup into it.
    write_document: ?*const fn (?*anyopaque, NodeId, markup_writing_mod.Step) anyerror!void = null,
    /// Keeps the trees of the nodes that the host has with `Dom.keepNodesIn`, as unused ones go now.
    keep_nodes: ?*const fn (?*anyopaque) void = null,
    nodes_freed: ?*const fn (?*anyopaque) void = null,
    /// Which `<style>` elements the policies of the page allow. Null when all are.
    style_decisions: ?*const fn (?*anyopaque) anyerror!?*const computed_style.StyleDecisions = null,
    /// Whether the policies of the page let the text of an attribute such as `onclick` of an element run.
    allows_handler: ?*const fn (?*anyopaque, NodeId, []const u8, HandlerSource) anyerror!bool = null,
    /// The address of the file that the script with this number came in, or null for one in the markup.
    script_file: ?*const fn (?*anyopaque, usize) ?[]const u8 = null,
    /// The address that a text stands for in the document, which the caller frees, or null when it is none.
    resolve_url: ?*const fn (?*anyopaque, []const u8) anyerror!?[]u8 = null,
    /// The box of an element after layout, or null when it has none.
    element_box: ?*const fn (?*anyopaque, NodeId) anyerror!?used_values.Box = null,
    /// The whole document after layout, which holds until it changes.
    layout_page: ?*const fn (?*anyopaque) anyerror!*render_mod.PageContext = null,
    /// What there is to know of the image of an `<img>`. Its address holds until the document changes.
    image_facts: ?*const fn (?*anyopaque, NodeId) images_mod.Facts = null,
    /// Scrolls the box of an element, or the document for null, to where a number is given.
    scroll_box: ?*const fn (?*anyopaque, ?NodeId, [2]?f32) anyerror!void = null,
    /// Tells a client that listens what the page says to its console.
    console_called: ?*const fn (?*anyopaque, *Bridge, console_api_mod.Kind, []const js_mod.Value) anyerror!void = null,
    /// Tells a client that listens of an exception that nothing caught.
    exception_thrown: ?*const fn (?*anyopaque, *Bridge, exceptions_mod.Failure, file: ?[]const u8) anyerror!void = null,
};

pub const Bridge = struct {
    allocator: std.mem.Allocator,
    dom: *Dom,
    events: *EventDispatcher,
    console: *console_mod.ConsoleRing,
    timers: *timers_mod.TimerQueue,
    js: *js_mod.Engine,
    profile: *storage_mod.ProfileSnapshot,
    cookies: *storage_mod.CookieJar,
    storage_manager: *storage_mod.StorageManager,
    context_id: u64 = 1,
    current_origin: *storage_mod.Origin,
    current_url: *[]u8,
    epoch_s: *i64,
    devtools: *devtools_mod.DevToolsBridge,
    shared: *shared_mod.Shared,
    /// Whether `shared` goes with this one, which is that of the page.
    has_shared: bool,
    /// Its global object and built-ins. As long as there are objects of it, there is this.
    realm: *js_mod.Realm = undefined,
    /// For an isolated world: the window whose document it shows. What belongs to the document rather than
    /// to its scripts is there, and `main` finds it.
    isolated_from: ?*Bridge = null,
    /// Which isolated world of the client this is, the same in every window. 0 for the scripts of the page.
    world: u32 = 0,
    /// The isolated worlds of this window, which go with it.
    worlds: std.ArrayList(*Bridge) = .empty,
    /// What clients of DevTools know it by.
    context: contexts_mod.Context = .{},
    /// The window that has the frame of this one, until that is gone.
    parent: ?*Bridge = null,
    /// In the order in which their elements were put into the document.
    frames: std.ArrayList(frames_mod.Frame) = .empty,
    /// The same for two windows whose documents have one origin although that is opaque.
    origin_number: u64 = 0,
    /// Against which a document without an address of its own resolves others.
    base_url: ?[]const u8 = null,
    sandbox: sandbox_mod.Sandbox = .{},
    /// What the document was read from. Its forms and the queries of its addresses are written in it.
    encoding: net_mod.charset.Encoding = .utf8,
    /// Whether the document, or one between it and the page, is of another site than the page, so that the
    /// servers of its site are not to know the user by it.
    is_cross_site: bool = false,
    /// `EngineOptions.is_private`
    is_private: bool = false,
    /// Under which `localStorage` and the like are kept, where that is not under the origin.
    storage_origin: ?*storage_mod.Origin = null,
    /// What views of other windows gave the scripts of this one.
    cross_origin: cross_origin_mod.Functions = .initFill(null),
    messages: messages_mod.Queue = .{},
    /// For the current collection.
    is_visited: bool = false,
    /// Whether nothing of `realm` is left, so that no function can have this any more.
    is_forgotten: bool = false,
    doc_obj: ?*JsObject = null,
    window_obj: ?*JsObject = null,
    location_obj: ?*JsObject = null,
    history_obj: ?*JsObject = null,
    element_proto: ?*JsObject = null,
    /// Has the property that each event gets as its own.
    event_model: ?*JsObject = null,
    data_transfer_proto: ?*JsObject = null,
    /// `window.event`.
    window_event: ?*JsObject = null,
    window_handlers: handlers_mod.List = .empty,
    /// While the window hears of an error, further ones only go to the console.
    is_reporting: bool = false,
    interfaces: interfaces_mod.Table = .{},
    /// What the functions on the prototypes have, set when those are made. It stays as long as `self`.
    homes: std.EnumArray(interfaces_mod.Interface, host_fn_mod.Home) = .initUndefined(),
    local_storage_obj: ?*JsObject = null,
    session_storage_obj: ?*JsObject = null,
    performance_mark_proto: ?*JsObject = null,
    performance_measure_proto: ?*JsObject = null,
    /// The wall clock when the document began.
    time_origin_ms: f64 = 0,
    ready_state: []const u8 = "loading",
    /// `document.currentScript`.
    current_script: NodeId = dom_runtime_mod.none,
    host: HostCallbacks = .{},
    fetch_host: ?fetch_mod.FetchHost = null,
    storage_host: ?storage_bindings_mod.StorageBindingsHost = null,
    streaming_host: ?streaming_mod.StreamingHost = null,
    /// What requests say of the browser, unless a client has them say something else.
    user_agent: []const u8 = "",
    accept_language: []const u8 = "",
    /// `EngineOptions.is_automated`
    is_automated: bool = true,
    /// The files that the page waits for.
    loads: ?*const loads_mod.Queue = null,
    rejections: rejections_mod.Queue = .{},
    console_labels: console_api_mod.Labels = .{},
    viewport_width_ptr: ?*const u32 = null,
    viewport_height_ptr: ?*const u32 = null,
    color_scheme_ptr: ?*const css_mod.ColorScheme = null,
    reduced_motion_ptr: ?*const css_mod.ReducedMotion = null,
    medium_ptr: ?*const css_mod.Medium = null,
    font_units: ?css_mod.FontUnits = null,
    external_stylesheets: []const []const u8 = &.{},
    decodes: std.ArrayList(image_element_mod.Decode) = .empty,
    styles: StyleResolver,
    /// The style sheets of elements whose rules script changed since the styles were last needed.
    changed_sheets: std.ArrayList(*style_sheets_mod.Sheet) = .empty,
    /// How many script made.
    made_sheets: u32 = 0,
    /// `adoptedStyleSheets`, by the document or shadow root.
    adopted: style_sheets_mod.AdoptedTable = .empty,
    /// What the style sheets of elements import.
    imports: sheet_imports_mod.Table = .{},
    /// Where long style sheets are from.
    sheet_bases: sheet_urls_mod.Bases,
    /// What the accessors of `CSSStyleDeclaration` are for.
    style_properties: []const style_declaration_mod.Named = &.{},

    /// How many listeners the page may have, or the bridge of the page for that of a frame.
    pub const Sharing = union(enum) { max_listeners: usize, with: *Bridge };

    pub fn init(
        allocator: std.mem.Allocator,
        dom: *Dom,
        events: *EventDispatcher,
        console: *console_mod.ConsoleRing,
        timers: *timers_mod.TimerQueue,
        js: *js_mod.Engine,
        profile: *storage_mod.ProfileSnapshot,
        current_origin: *storage_mod.Origin,
        current_url: *[]u8,
        epoch_s: *i64,
        devtools: *devtools_mod.DevToolsBridge,
        shared: Sharing,
    ) !Bridge {
        const common = switch (shared) {
            .max_listeners => |max| try shared_mod.Shared.create(allocator, max),
            .with => |page| page.shared,
        };
        return .{
            .allocator = allocator,
            .dom = dom,
            .events = events,
            .console = console,
            .timers = timers,
            .js = js,
            .profile = profile,
            .cookies = &profile.cookies,
            .storage_manager = &profile.storage,
            .current_origin = current_origin,
            .current_url = current_url,
            .epoch_s = epoch_s,
            .devtools = devtools,
            .shared = common,
            .has_shared = shared == .max_listeners,
            .styles = .init(allocator),
            .sheet_bases = .init(allocator),
        };
    }

    pub fn deinit(self: *Bridge) void {
        self.clearState();
        self.worlds.deinit(self.allocator);
        self.styles.deinit();
        self.changed_sheets.deinit(self.allocator);
        self.adopted.deinit(self.allocator);
        self.imports.deinit(self.allocator);
        self.sheet_bases.deinit();
        self.frames.deinit(self.allocator);
        self.decodes.deinit(self.allocator);
        self.rejections.deinit(self.allocator);
        self.messages.deinit(self.allocator);
        self.console_labels.deinit(self.allocator);
        self.allocator.free(self.style_properties);
        if (self.has_shared) self.shared.destroy(self.allocator) else self.shared.remove(self);
        self.* = undefined;
    }

    pub fn clearState(self: *Bridge) void {
        if (self.has_shared) self.shared.clear(self.allocator, self.dom);
        for (self.worlds.items) |world| {
            world.deinit();
            self.allocator.destroy(world);
        }
        self.worlds.clearRetainingCapacity();
        self.decodes.clearRetainingCapacity();
        self.frames.clearRetainingCapacity();
        self.window_handlers = .empty;
        self.window_event = null;
        self.is_reporting = false;
        self.doc_obj = null;
        self.window_obj = null;
        self.location_obj = null;
        self.history_obj = null;
        self.element_proto = null;
        self.event_model = null;
        self.rejections.clear();
        self.messages.clear(self.allocator);
        self.cross_origin = .initFill(null);
        self.console_labels.clear(self.allocator);
        self.data_transfer_proto = null;
        self.interfaces = .{};
        self.styles.forget();
        self.styles.cache.forgetNames();
        self.changed_sheets.clearRetainingCapacity();
        self.adopted.clearRetainingCapacity();
        self.imports.clear(self.allocator);
        self.sheet_bases.clear();
        self.local_storage_obj = null;
        self.session_storage_obj = null;
        self.performance_mark_proto = null;
        self.performance_measure_proto = null;
        self.ready_state = "loading";
        self.current_script = dom_runtime_mod.none;
        if (self.fetch_host) |*fh| fh.clearProtos();
        if (self.storage_host) |*sh| sh.clearRuntime();
        if (self.streaming_host) |*sth| sth.state.clearRuntime();
    }

    pub const install = registry_mod.install;

    pub fn storageOrigin(self: *const Bridge) *storage_mod.Origin {
        return self.storage_origin orelse self.current_origin;
    }

    /// Whether the document keeps nothing for later, as a sandbox or its address leaves it without an
    /// origin. A page without one is the user's own.
    pub fn isWithoutData(self: *const Bridge) bool {
        return self.sandbox.origin or self.current_origin.is_opaque and self.origin_number != self.shared.page().origin_number;
    }

    /// Whether the document keeps nothing as it is a guest in a page that protects its user.
    pub fn isRefusedGuest(self: *const Bridge) bool {
        return self.is_private and self.is_cross_site;
    }

    /// The window itself, whose scripts are those of the page.
    pub fn main(self: *Bridge) *Bridge {
        return self.isolated_from orelse self;
    }

    pub const isScripted = shared_mod.isScripted;
    pub const at = shared_mod.at;
    pub const enter = shared_mod.enter;
    pub const leave = shared_mod.leave;

    pub const setReadyState = document_mod.setReadyState;
    pub const dispatchDocumentLifecycleEvent = document_mod.dispatchDocumentLifecycleEvent;
    pub const readDomTitleAlloc = document_mod.readDomTitleAlloc;
    pub const refreshHistoryObject = history_mod.refreshHistoryObject;
    pub const parseJsonToJsValue = json_mod.parseJsonToJsValue;
    pub const stringifyJsValueAlloc = json_mod.stringifyJsValueAlloc;
    pub const dispatchStorageEvent = web_storage_mod.dispatchStorageEvent;
    pub const dispatchWindowEvent = window_mod.dispatchWindowEvent;
    pub const dispatchHashChange = window_mod.dispatchHashChange;
    pub const adoptBodyHandlers = handlers_mod.adoptBody;
    pub const documentChanged = wrappers_mod.documentChanged;
    pub const wrapNode = wrappers_mod.wrapNode;
    pub const noteStyleSheets = @import("bridge/style_api.zig").noteSheets;

    // For this package only.
    pub const writeDomTitle = document_mod.writeDomTitle;
    pub const interfacePrototype = interfaces_mod.prototype;
    pub const hurryWhenFull = collection_mod.hurryWhenFull;
    pub const callListener = event_target_mod.callListener;
    pub const reportException = failures_mod.reportException;
    pub const runRejections = rejections_mod.run;
    pub const failDispatch = failures_mod.failDispatch;
    pub const markDispatch = failures_mod.markDispatch;
    pub const noteFailure = failures_mod.noteFailure;
    pub const refused = failures_mod.refused;
    pub const focusFirst = focus_mod.focusFirst;
    pub const leaveFocus = focus_mod.leaveFocus;
    pub const leaveHidden = focus_mod.leaveHidden;
    pub const settleDecodes = image_element_mod.settleDecodes;
    pub const valueString = wrappers_mod.valueString;
    pub const internString = strings_mod.internString;
};
