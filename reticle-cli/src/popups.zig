//! Windows that pages open; `engine.popups`. All that have something of each other are pages of one
//! context, so one thread at a time has them, and a number finds the page that is still there.

const std = @import("std");
const engine_mod = @import("engine");
const message_mod = @import("message.zig");
const served_page = @import("served_page.zig");
const Worker = @import("worker.zig").Worker;

const Id = message_mod.Id;
const ServedPage = served_page.ServedPage;
const api = engine_mod.popups;

/// So many windows that a page has opened are there at once.
const max_open = 32;

/// What a page is that another one has opened.
pub const Origin = struct {
    /// The number of the one that did.
    by: u64,
    has_opener: bool,
    sandbox: @FieldType(api.Opening, "sandbox"),
};

/// What the browser hears of a new window.
pub const News = struct {
    worker: *Worker,
    page: Id,
    opener: Id,
    has_opener: bool,
    width: u32,
    height: u32,
    /// It has the texts and this itself.
    arena: std.heap.ArenaAllocator,
    frame: []const u8,
    url: []const u8,

    pub fn destroy(self: *News) void {
        var arena = self.arena;
        arena.deinit();
    }
};

/// Where a window goes once the clients let it.
pub const Start = struct {
    arena: std.heap.ArenaAllocator,
    journey: api.Journey,

    pub fn create(gpa: std.mem.Allocator, journey: *const api.Journey) !Start {
        var state: std.heap.ArenaAllocator = .init(gpa);
        errdefer state.deinit();
        const arena = state.allocator();
        var own = journey.*;
        own.url = try arena.dupe(u8, own.url);
        own.from = try arena.dupe(u8, own.from);
        own.body = try arena.dupe(u8, own.body);
        if (own.content_type) |text| own.content_type = try arena.dupe(u8, text);
        return .{ .arena = state, .journey = own };
    }

    pub fn deinit(self: *Start) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

pub fn hostFor(page: *ServedPage) api.Popups {
    return .{ .ctx = page, .open = open, .find = find, .isOpen = isOpen, .act = act, .close = closeOwn };
}

fn pageOf(ctx: *anyopaque) *ServedPage {
    return @ptrCast(@alignCast(ctx));
}

fn numbered(worker: *const Worker, number: u64) ?*ServedPage {
    for (worker.pages.items) |page| if (page.number == number) return if (page.is_closing) null else page;
    return null;
}

fn open(ctx: *anyopaque, opening: *const api.Opening) anyerror!?u64 {
    const opener = pageOf(ctx);
    const worker = opener.worker;
    const gpa = worker.gpa;
    var count: usize = 0;
    for (worker.pages.items) |page| if (page.origin) |origin| {
        count += @intFromBool(origin.by == opener.number);
    };
    if (count >= max_open or opener.is_closing) return null;

    const engine = &opener.page.engine;
    const width = opening.width orelse engine.state.options.viewport_width;
    const height = opening.height orelse engine.state.options.viewport_height;
    const news = try newsOf(opener, opening, width, height);
    var is_told = false;
    defer if (!is_told) news.destroy();

    try worker.pages.ensureUnusedCapacity(gpa, 1);
    const page: *ServedPage = try .create(worker, news.page, width, height, .{
        .by = opener.number,
        .has_opener = opening.has_opener,
        .sandbox = opening.sandbox,
    });
    var is_listed = false;
    errdefer if (!is_listed) page.destroy();
    try setName(page, opening.name);
    try prepare(page, opener, &opening.journey);
    try worker.browser.inbox.put(gpa, worker.io, .{ .opened = news });
    is_told = true;
    worker.pages.appendAssumeCapacity(page);
    is_listed = true;
    worker.stir();
    return page.number;
}

fn newsOf(opener: *ServedPage, opening: *const api.Opening, width: u32, height: u32) !*News {
    var state: std.heap.ArenaAllocator = .init(opener.worker.gpa);
    errdefer state.deinit();
    const arena = state.allocator();
    const news = try arena.create(News);
    const frame = try opener.page.engine.frameName(arena, .{ .frame = opening.frame });
    const url = try message_mod.printable(arena, opening.journey.url);
    news.* = .{
        .worker = opener.worker,
        .page = message_mod.newId(opener.worker.io),
        .opener = opener.name,
        .has_opener = opening.has_opener,
        .width = width,
        .height = height,
        .arena = state,
        .frame = frame,
        .url = url,
    };
    return news;
}

fn setName(page: *ServedPage, name: []const u8) !void {
    const st = page.page.engine.state;
    const shared = st.bridge.shared;
    const own = try st.allocator.dupe(u8, name);
    st.allocator.free(shared.name);
    shared.name = own;
}

/// `page` goes there as soon as it may. What is known of the document that sends it goes along.
fn prepare(page: *ServedPage, from: *ServedPage, journey: *const api.Journey) !void {
    const gpa = page.worker.gpa;
    const known = &from.page.origins;
    try page.page.origins.note(gpa, journey.from, known.spaceOf(journey.from), if (journey.has_referrer) known.referrerOf(journey.from) else .no_referrer);
    const start: Start = try .create(gpa, journey);
    if (page.start) |*old| old.deinit();
    page.start = start;
}

/// The clients let the page go to where it was opened for.
pub fn begin(page: *ServedPage) !void {
    page.is_held = false;
    var start = page.start orelse return;
    page.start = null;
    defer start.deinit();
    const journey = &start.journey;
    const Wanted = @typeInfo(@TypeOf(@import("host").Page.startFrom)).@"fn".param_types[1].?;
    var wanted: Wanted = .{
        .url = journey.url,
        .from = journey.from,
        .method = if (journey.method == .POST) .POST else .GET,
        .body = journey.body,
        .content_type = journey.content_type,
    };
    if (@hasField(api.Journey, "is_opaque")) {
        wanted.is_opaque = journey.is_opaque;
        wanted.is_cross_site = journey.is_cross_site;
    }
    return page.page.startFrom(wanted);
}

fn find(ctx: *anyopaque, name: []const u8) ?u64 {
    const asker = pageOf(ctx);
    for (asker.worker.pages.items) |page| {
        if (page == asker or page.is_closing) continue;
        if (!isOpenerOf(asker, page) and !isOpenerOf(page, asker)) continue;
        if (std.mem.eql(u8, page.page.engine.state.bridge.shared.name, name)) return page.number;
    }
    return null;
}

/// Whether the two know each other like this.
fn isOpenerOf(a: *const ServedPage, b: *const ServedPage) bool {
    const origin = b.origin orelse return false;
    return origin.has_opener and origin.by == a.number;
}

fn isOpen(ctx: *anyopaque, window: u64) bool {
    return numbered(pageOf(ctx).worker, window) != null;
}

/// The page owns the window handle, but the calling frame supplies the
/// authority. Use the incumbent script's realm, even for a borrowed method.
fn mayAct(asker: *ServedPage, target: *ServedPage) bool {
    const top = &asker.page.engine.state.bridge;
    const vm = &top.js.inner;
    const caller: @TypeOf(top) = if (vm.frames) |frame|
        @ptrCast(@alignCast(vm.realmAt(vm.chunks.items[frame.chunk_index].realm).host.?.ctx))
    else
        top;
    if (caller.sandbox.popups or caller.dom.is_closed) return false;
    if (caller.main() == top and isOpenerOf(target, asker)) return true;
    if (caller.current_origin.isSameOrigin(target.page.engine.state.bridge.current_origin)) return true;
    const origin = target.origin orelse return false;
    if (!origin.has_opener) return false;
    const opener = numbered(asker.worker, origin.by) orelse return false;
    const parent = &opener.page.engine.state.bridge;
    return caller.main() == parent or caller.current_origin.isSameOrigin(parent.current_origin);
}

fn act(ctx: *anyopaque, window: u64, wanted: api.Act) anyerror!void {
    const asker = pageOf(ctx);
    const worker = asker.worker;
    const page = numbered(worker, window) orelse return;
    switch (wanted) {
        // Scripts close only what scripts have opened.
        .close => if (page.origin != null and mayAct(asker, page)) try close(page),
        .go => |go| {
            if (!mayAct(asker, page)) return error.SecurityError;
            if (!go.may_go and !isOpenerOf(asker, page)) return error.SecurityError;
            try prepare(page, asker, &go.journey);
        },
        .message => |*letter| try page.page.engine.receiveMessage(asker.number, letter),
    }
    worker.stir();
}

fn closeOwn(ctx: *anyopaque) anyerror!void {
    const page = pageOf(ctx);
    if (page.is_closing) return;
    if (page.origin == null and page.page.engine.state.history.items.len > 1) {
        page.page.engine.state.console.push(.warn, "Scripts may close only the windows that were opened by them.") catch {};
        return;
    }
    try close(page);
}

/// As soon as no script of the page runs, and if its user does not want to stay.
fn close(page: *ServedPage) !void {
    try page.worker.leavePage(page.name);
    page.is_closing = true;
}
