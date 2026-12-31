//! The methods of the DevTools protocol that are about the browser and its targets. Those of a page are
//! in the engine.

const std = @import("std");
const host_mod = @import("host");
const browser_mod = @import("browser.zig");
const filter_mod = @import("filter.zig");
const message_mod = @import("message.zig");

const Allocator = std.mem.Allocator;
const Browser = browser_mod.Browser;
const Message = message_mod.Message;
const Session = browser_mod.Session;

pub const product = "reticle/0.1.0";
pub const protocol_version = "1.3";

const Call = struct {
    browser: *Browser,
    session: *Session,
    route: message_mod.ReplyRoute,
    method: []const u8,
    /// Until the answer.
    arena: Allocator,
    params: std.json.ObjectMap,

    fn answer(it: Call, result: anytype) void {
        it.route.result(result);
    }

    fn done(it: Call) void {
        it.answer(struct {}{});
    }

    fn get(it: Call, comptime T: type, name: []const u8) error{InvalidParams}!?T {
        const value = it.params.get(name) orelse return null;
        return switch (T) {
            []const u8 => if (value == .string) value.string else error.InvalidParams,
            bool => if (value == .bool) value.bool else error.InvalidParams,
            i64 => if (value == .integer) value.integer else error.InvalidParams,
            std.json.ObjectMap => if (value == .object) value.object else error.InvalidParams,
            else => comptime unreachable,
        };
    }

    fn need(it: Call, comptime T: type, name: []const u8) error{InvalidParams}!T {
        return try it.get(T, name) orelse error.InvalidParams;
    }

    /// The one that `browserContextId` names, or the one that the session is in.
    fn context(it: Call) !*browser_mod.Context {
        if (try it.get([]const u8, "browserContextId")) |name| return it.browser.findContext(name) orelse error.NoContext;
        return if (it.session.target.owner()) |own| own.context else it.browser.contexts.items[0];
    }

    /// The one that `targetId` names, or the one of the session.
    fn target(it: Call) !browser_mod.Target {
        const name = try it.get([]const u8, "targetId") orelse return it.session.target;
        return it.browser.findTarget(name) orelse error.NoTarget;
    }

    fn tab(it: Call) !*browser_mod.Tab {
        return (try it.target()).owner() orelse error.NoTarget;
    }
};

const Method = *const fn (Call) anyerror!void;

const methods: std.StaticStringMap(Method) = .initComptime(.{
    .{ "Browser.cancelDownload", cancelDownload },
    .{ "Browser.close", close },
    .{ "Browser.getVersion", getVersion },
    .{ "Browser.getWindowBounds", getWindowBounds },
    .{ "Browser.getWindowForTarget", getWindowForTarget },
    .{ "Browser.grantPermissions", grantPermissions },
    .{ "Browser.setDownloadBehavior", setDownloadBehavior },
    .{ "Browser.setWindowBounds", setWindowBounds },
    .{ "Page.bringToFront", activateTarget },
    .{ "Page.close", closePage },
    .{ "Page.crash", crashPage },
    .{ "Page.setDownloadBehavior", setDownloadBehavior },
    .{ "Runtime.runIfWaitingForDebugger", runIfWaiting },
    .{ "Target.activateTarget", activateTarget },
    .{ "Target.attachToBrowserTarget", attachToBrowser },
    .{ "Target.attachToTarget", attachToTarget },
    .{ "Target.closeTarget", closeTarget },
    .{ "Target.createBrowserContext", createContext },
    .{ "Target.createTarget", createTarget },
    .{ "Target.detachFromTarget", detachFromTarget },
    .{ "Target.disposeBrowserContext", disposeContext },
    .{ "Target.getBrowserContexts", getContexts },
    .{ "Target.getTargetInfo", getTargetInfo },
    .{ "Target.getTargets", getTargets },
    .{ "Target.setAutoAttach", setAutoAttach },
    .{ "Target.setDiscoverTargets", setDiscoverTargets },
});

/// A context answers these on its own thread, which has the cookies.
const of_context: std.StaticStringMap(void) = .initComptime(.{
    .{"Storage.clearCookies"}, .{"Storage.getCookies"}, .{"Storage.setCookies"},
});

/// Whether the browser answers a method that comes over the session of a page.
pub fn isOfBrowser(method: []const u8) bool {
    if (std.mem.eql(u8, method, "Runtime.runIfWaitingForDebugger")) return false;
    return methods.has(method) or of_context.has(method) or std.mem.startsWith(u8, method, "Target.") or std.mem.startsWith(u8, method, "Browser.");
}

/// Answers a message. Whether a worker has taken over the text for that.
pub fn call(browser: *Browser, session: *Session, message: Message, text: []u8) error{OutOfMemory}!bool {
    var arena_state: std.heap.ArenaAllocator = .init(browser.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // The session may go with the answer, but the client stays until the caller lets it go.
    const route: message_mod.ReplyRoute = .{ .client = session.client, .session = session.id, .id = message.id };
    return run(browser, session, route, message, text, arena) catch |err| {
        const code: message_mod.Code, const why: []const u8 = switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidParams => .{ .invalid_params, "Invalid parameters" },
            error.NoContext => .{ .server_error, "Failed to find browser context with given id" },
            error.NoDownload => .{ .invalid_params, "No download item found for the given GUID" },
            error.NoFolder => .{ .invalid_params, "downloadPath not provided" },
            error.NoMethod => .{ .method_not_found, try std.fmt.allocPrint(arena, "'{s}' wasn't found", .{message.method}) },
            error.NoSession => .{ .invalid_params, "No session with given id" },
            error.NoTarget => .{ .invalid_params, "No target with given id found" },
            error.NotFlat => .{ .invalid_params, "Only flat sessions are supported" },
            error.SessionsUsedUp => .{ .server_error, "Too many sessions" },
            error.TooManyContexts => .{ .server_error, "Too many browser contexts" },
            error.TooManySessions => .{ .server_error, "Too many sessions within each other" },
            error.TooManyTargets => .{ .server_error, "Too many targets" },
            else => .{ .server_error, @errorName(err) },
        };
        route.fail(code, why);
        return false;
    };
}

fn run(browser: *Browser, session: *Session, route: message_mod.ReplyRoute, message: Message, text: []u8, arena: Allocator) !bool {
    const is_of_context = of_context.has(message.method);
    const method = methods.get(message.method);
    if (method == null and !is_of_context) return error.NoMethod;
    const params = std.json.parseFromSliceLeaky(std.json.Value, arena, message.params, .{}) catch |err| return if (err == error.OutOfMemory) err else error.InvalidParams;
    const it: Call = .{ .browser = browser, .session = session, .route = route, .method = message.method, .arena = arena, .params = params.object };
    if (is_of_context) {
        try (try it.context()).worker.passToContext(session.id, session.client, message, text);
        return true;
    }
    try method.?(it);
    return false;
}

fn close(it: Call) !void {
    it.done();
    it.route.client.close();
    it.browser.over.set(it.browser.io);
}

/// There are no site permission prompts or grants. An empty list denies all.
fn grantPermissions(it: Call) !void {
    _ = try it.context();
    if (try it.get([]const u8, "origin")) |origin| {
        const uri = std.Uri.parse(origin) catch return error.InvalidParams;
        if (uri.host == null or uri.user != null or uri.password != null) return error.InvalidParams;
    }
    const list = it.params.get("permissions") orelse return error.InvalidParams;
    if (list != .array) return error.InvalidParams;
    for (list.array.items) |permission| {
        if (permission != .string or permission.string.len == 0) return error.InvalidParams;
    }
    if (list.array.items.len != 0) return it.route.fail(.invalid_params, "Granting site permissions is not supported");
    it.done();
}

/// Nothing goes to the disk before a client has named a folder. That is what `default` means as well,
/// because nobody sees where this browser would put a file.
fn setDownloadBehavior(it: Call) !void {
    const wanted = try it.need([]const u8, "behavior");
    const context = try it.context();
    const behavior: host_mod.DownloadBehavior = for ([_]struct { []const u8, host_mod.DownloadBehavior }{
        .{ "allow", .allow }, .{ "allowAndName", .allow_and_name }, .{ "deny", .deny }, .{ "default", .deny },
    }) |known| {
        if (std.mem.eql(u8, wanted, known[0])) break known[1];
    } else return error.InvalidParams;
    const hears = try it.get(bool, "eventsEnabled") orelse false;
    try context.worker.downloads.set(behavior, try it.get([]const u8, "downloadPath"));
    if (std.mem.startsWith(u8, it.method, "Browser.")) try Browser.hearDownloads(context, it.session, hears, it.browser.gpa);
    it.done();
}

fn cancelDownload(it: Call) !void {
    const context = try it.context();
    if (!context.worker.downloads.cancel(try it.need([]const u8, "guid"))) return error.NoDownload;
    it.done();
}

fn getVersion(it: Call) !void {
    it.answer(.{
        .protocolVersion = protocol_version,
        .product = product,
        .revision = "",
        .userAgent = it.browser.host.options.user_agent,
        .jsVersion = "",
    });
}

const WindowBounds = struct { left: i64, top: i64, width: u32, height: u32, windowState: []const u8 = "normal" };

fn boundsOf(tab: *const browser_mod.Tab) WindowBounds {
    const b = &tab.bounds;
    return .{ .left = b.left, .top = b.top, .width = b.width, .height = b.height };
}

fn windowOf(it: Call) !*browser_mod.Tab {
    const number = try it.need(i64, "windowId");
    for (it.browser.tabs.items) |tab| if (tab.window == number) return tab;
    return error.NoTarget;
}

fn getWindowForTarget(it: Call) !void {
    const tab = try it.tab();
    it.answer(.{ .windowId = tab.window, .bounds = boundsOf(tab) });
}

fn getWindowBounds(it: Call) !void {
    it.answer(.{ .bounds = boundsOf(try windowOf(it)) });
}

/// Every page is a window of its own that nobody sees, so only the size matters.
fn setWindowBounds(it: Call) !void {
    const tab = try windowOf(it);
    const inner: Call = .{ .browser = it.browser, .session = it.session, .route = it.route, .method = it.method, .arena = it.arena, .params = try it.need(std.json.ObjectMap, "bounds") };
    var bounds = tab.bounds;
    inline for (.{ "width", "height" }) |name| if (try inner.get(i64, name)) |value| {
        @field(bounds, name) = std.math.cast(u32, value) orelse return error.InvalidParams;
        if (value == 0) return error.InvalidParams;
    };
    inline for (.{ "left", "top" }) |name| if (try inner.get(i64, name)) |value| {
        @field(bounds, name) = value;
    };
    try tab.context.worker.resize(tab.page, bounds.width, bounds.height);
    tab.bounds = bounds;
    it.done();
}

fn activateTarget(it: Call) !void {
    _ = try it.tab();
    it.done();
}

/// On the session of a tab. For a page it comes after what the page still has to answer.
fn runIfWaiting(it: Call) !void {
    it.browser.letTabStart(it.session);
    it.done();
}

fn attachToBrowser(it: Call) !void {
    if (it.session.isDeep()) return error.TooManySessions;
    const session = try it.browser.attach(it.session, .browser, .asked);
    it.answer(.{ .sessionId = @as([]const u8, &session.id.?) });
}

fn attachToTarget(it: Call) !void {
    if (!(try it.get(bool, "flatten") orelse false)) return error.NotFlat;
    const target = it.browser.findTarget(try it.need([]const u8, "targetId")) orelse return error.NoTarget;
    if (it.session.isDeep()) return error.TooManySessions;
    const session = try it.browser.attach(it.session, target, .asked);
    it.answer(.{ .sessionId = @as([]const u8, &session.id.?) });
}

fn detachFromTarget(it: Call) !void {
    const name = try it.need([]const u8, "sessionId");
    const session = it.browser.findSession(it.session.client, name) orelse return error.NoSession;
    if (session == it.session) return error.InvalidParams;
    it.browser.detach(session);
    it.done();
}

/// The page is the unit of failure here. As with a renderer exit, clients
/// waiting for a result get Inspector.targetCrashed and then detach.
fn crashPage(it: Call) !void {
    if (it.session.target != .page) return error.NoTarget;
    it.browser.noteCrash(it.session.target.page, "crashed");
}

fn closeTarget(it: Call) !void {
    const tab = try it.tab();
    // Before the session goes with the page.
    if (it.params.contains("targetId")) it.answer(.{ .success = true }) else it.done();
    it.browser.closeTab(tab);
}

/// The page can ask the user whether to stay.
fn closePage(it: Call) !void {
    const tab = it.session.target.owner() orelse return error.NoTarget;
    try tab.context.worker.leavePage(tab.page);
    it.done();
}

fn createContext(it: Call) !void {
    const owner = if (try it.get(bool, "disposeOnDetach") orelse false) it.session.client else null;
    if (try it.get([]const u8, "proxyServer")) |proxy| if (proxy.len > 0) return error.ProxiesAreNotSupported;
    const context = try it.browser.openContext(owner);
    it.answer(.{ .browserContextId = @as([]const u8, &context.id) });
}

fn disposeContext(it: Call) !void {
    const context = it.browser.findContext(try it.need([]const u8, "browserContextId")) orelse return error.NoContext;
    if (context == it.browser.contexts.items[0]) return error.NoContext;
    if (it.session.target.owner()) |tab| if (tab.context == context) return error.InvalidParams;
    it.browser.closeContext(context);
    it.done();
}

fn getContexts(it: Call) !void {
    const contexts = it.browser.contexts.items;
    const names = try it.arena.alloc([]const u8, contexts.len - 1);
    for (contexts[1..], names) |context, *name| name.* = &context.id;
    it.answer(.{ .browserContextIds = names, .defaultBrowserContextId = @as([]const u8, &contexts[0].id) });
}

fn createTarget(it: Call) !void {
    const url = try it.need([]const u8, "url");
    const options = &it.browser.options;
    var bounds: browser_mod.Bounds = .{ .width = options.width, .height = options.height };
    inline for (.{ "width", "height" }) |name| if (try it.get(i64, name)) |value| {
        @field(bounds, name) = std.math.cast(u32, value) orelse return error.InvalidParams;
        if (value == 0) return error.InvalidParams;
    };
    const tab = try it.browser.openTab(try it.context(), if (url.len == 0) "about:blank" else url, bounds);
    const is_tab = try it.get(bool, "forTab") orelse false;
    it.answer(.{ .targetId = @as([]const u8, if (is_tab) &tab.tab else &tab.page) });
}

fn getTargetInfo(it: Call) !void {
    it.answer(.{ .targetInfo = it.browser.infoOf(try it.target()) });
}

fn getTargets(it: Call) !void {
    const wanted = try filter_mod.parse(it.params.get("filter"));
    var infos: std.ArrayList(Browser.Info) = .empty;
    for (it.browser.tabs.items) |tab| {
        if (wanted.contains(.page)) try infos.append(it.arena, it.browser.infoOf(.{ .page = tab }));
        if (wanted.contains(.tab)) try infos.append(it.arena, it.browser.infoOf(.{ .tab = tab }));
    }
    it.answer(.{ .targetInfos = infos.items });
}

fn setAutoAttach(it: Call) !void {
    const is_on = try it.need(bool, "autoAttach");
    if (is_on and !(try it.get(bool, "flatten") orelse false)) return error.NotFlat;
    const session = it.session;
    session.attaches = if (is_on) try filter_mod.parse(it.params.get("filter")) else .empty;
    session.holds = is_on and (try it.get(bool, "waitForDebuggerOnStart") orelse false);
    if (is_on) try it.browser.attachAll(session) else while (it.browser.childOf(session)) |child| it.browser.detach(child);
    it.done();
}

fn setDiscoverTargets(it: Call) !void {
    const session = it.session;
    const is_on = try it.need(bool, "discover");
    session.discovers = if (is_on) try filter_mod.parse(it.params.get("filter")) else .empty;
    for (it.browser.tabs.items) |tab| for ([_]browser_mod.Target{ .{ .page = tab }, .{ .tab = tab } }) |target| {
        const info = it.browser.infoOf(target);
        if (session.discovers.contains(info.type)) it.browser.tell(session, "Target.targetCreated", .{ .targetInfo = info });
    };
    it.done();
}
