//! Windows that pages open; `engine.popups`. Each is a tab. All of them are on one thread, and a number
//! finds the one that is still there.
const std = @import("std");
const engine_mod = @import("engine");
const shell_mod = @import("shell.zig");

const Tab = shell_mod.Tab;
const api = engine_mod.popups;

/// So many tabs that a page has opened are there at once.
const max_open = 32;

/// What a tab is that a page has opened.
pub const Origin = struct {
    /// The number of the one that did.
    by: u64,
    has_opener: bool,
    sandbox: @FieldType(api.Opening, "sandbox"),
};

pub fn hostFor(tab: *Tab) api.Popups {
    return .{ .ctx = tab, .open = open, .find = find, .isOpen = isOpen, .act = act, .close = closeOwn };
}

fn tabOf(ctx: *anyopaque) *Tab {
    return @ptrCast(@alignCast(ctx));
}

fn numbered(asker: *const Tab, number: u64) ?*Tab {
    for (asker.shell.tabs.items.items) |tab| if (tab.number == number) return if (tab.is_closing or tab.session == null) null else tab;
    return null;
}

/// Next to its opener. The engine has made sure that a person did something that asks for it.
fn open(ctx: *anyopaque, opening: *const api.Opening) anyerror!?u64 {
    const opener = tabOf(ctx);
    const shell = opener.shell;
    if (opener.is_closing) return null;
    var count: usize = 0;
    for (shell.tabs.items.items) |tab| if (tab.origin) |origin| {
        count += @intFromBool(origin.by == opener.number);
    };
    if (count >= max_open) return null;
    const index = shell.tabs.indexOf(opener) orelse return null;
    const is_in_front = index == shell.tabs.shown;
    const tab = try shell.add(index + 1, false, opening.journey.url, "");
    errdefer tab.is_closing = true;
    tab.origin = .{ .by = opener.number, .has_opener = opening.has_opener, .sandbox = opening.sandbox };
    try shell.begin(tab);
    const state = tab.session.?.engine.state;
    const name = try state.allocator.dupe(u8, opening.name);
    state.allocator.free(state.bridge.shared.name);
    state.bridge.shared.name = name;
    try send(tab, opener, &opening.journey);
    if (is_in_front) {
        _ = shell.tabs.show(index + 1);
        try shell.shown();
    }
    return tab.number;
}

/// `tab` goes there. What is known of the document that sends it goes along.
pub fn send(tab: *Tab, from: *Tab, journey: *const api.Journey) !void {
    const page = tab.session.?.page;
    const known = &from.session.?.page.origins;
    const gpa = tab.shell.gpa;
    try page.origins.note(gpa, journey.from, known.spaceOf(journey.from), if (journey.has_referrer) known.referrerOf(journey.from) else .no_referrer);
    if (std.mem.eql(u8, journey.url, "about:blank")) return;
    try page.startFrom(.{
        .url = journey.url,
        .from = journey.from,
        .is_opaque = journey.is_opaque,
        .is_cross_site = journey.is_cross_site,
        .method = if (journey.method == .POST) .POST else .GET,
        .body = journey.body,
        .content_type = journey.content_type,
    });
    tab.is_stirred.store(true, .release);
}

fn find(ctx: *anyopaque, name: []const u8) ?u64 {
    const asker = tabOf(ctx);
    for (asker.shell.tabs.items.items) |tab| {
        if (tab == asker or tab.is_closing) continue;
        const session = &(tab.session orelse continue);
        if (!isOpenerOf(asker, tab) and !isOpenerOf(tab, asker)) continue;
        if (std.mem.eql(u8, session.engine.state.bridge.shared.name, name)) return tab.number;
    }
    return null;
}

/// Whether the two know each other like this.
fn isOpenerOf(a: *const Tab, b: *const Tab) bool {
    const origin = b.origin orelse return false;
    return origin.has_opener and origin.by == a.number;
}

fn isOpen(ctx: *anyopaque, window: u64) bool {
    return numbered(tabOf(ctx), window) != null;
}

/// The page has the handle of the window, but what may be done with it depends on the document whose
/// script runs, even if the method is borrowed from another one.
fn mayAct(asker: *Tab, target: *Tab) bool {
    const top = &asker.session.?.engine.state.bridge;
    const vm = &top.js.inner;
    const caller: @TypeOf(top) = if (vm.frames) |frame|
        @ptrCast(@alignCast(vm.realmAt(vm.chunks.items[frame.chunk_index].realm).host.?.ctx))
    else
        top;
    if (caller.sandbox.popups or caller.dom.is_closed) return false;
    if (caller.main() == top and isOpenerOf(target, asker)) return true;
    if (caller.current_origin.isSameOrigin(target.session.?.engine.state.bridge.current_origin)) return true;
    const origin = target.origin orelse return false;
    if (!origin.has_opener) return false;
    const opener = numbered(asker, origin.by) orelse return false;
    const parent = &opener.session.?.engine.state.bridge;
    return caller.main() == parent or caller.current_origin.isSameOrigin(parent.current_origin);
}

fn act(ctx: *anyopaque, window: u64, wanted: api.Act) anyerror!void {
    const asker = tabOf(ctx);
    const tab = numbered(asker, window) orelse return;
    switch (wanted) {
        // Scripts close only what scripts have opened.
        .close => if (tab.origin != null and mayAct(asker, tab)) {
            tab.is_closing = true;
        },
        .go => |go| {
            if (!mayAct(asker, tab)) return error.SecurityError;
            if (!go.may_go and !isOpenerOf(asker, tab)) return error.SecurityError;
            try send(tab, asker, &go.journey);
        },
        .message => |*letter| try tab.session.?.engine.receiveMessage(asker.number, letter),
    }
    tab.is_stirred.store(true, .release);
}

fn closeOwn(ctx: *anyopaque) anyerror!void {
    const tab = tabOf(ctx);
    if (tab.origin == null and tab.session.?.engine.state.history.items.len > 1) {
        tab.session.?.engine.state.console.push(.warn, "Scripts may close only the windows that were opened by them.") catch {};
        return;
    }
    tab.is_closing = true;
}
