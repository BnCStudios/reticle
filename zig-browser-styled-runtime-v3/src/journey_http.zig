const std = @import("std");
pub const keyboard = @import("owned_keyboard.zig");

pub const max_path = 512;
pub const max_links = 16;
pub const max_link_bytes = max_links * max_path;
pub const max_history = 8;
pub const max_frame_bytes = 2 * 1024 * 1024;

pub const Path = struct {
    bytes: [max_path]u8 = undefined,
    len: usize = 0,

    pub fn slice(self: *const Path) []const u8 {
        return self.bytes[0..self.len];
    }

    pub fn absolute(raw: []const u8) !Path {
        if (raw.len == 0 or raw.len > max_path or raw[0] != '/') return error.InvalidNavigationPath;
        if (raw.len > 1) try checkReference(raw[1..]);
        var out: Path = .{};
        @memcpy(out.bytes[0..raw.len], raw);
        out.len = raw.len;
        return out;
    }

    /// Closed same-origin ASCII path subset. Query strings, fragments,
    /// percent encoding, schemes, dot segments and empty interior segments
    /// are not interpreted. Resolving them is deliberately out of scope.
    pub fn resolve(self: *const Path, reference: []const u8) !Path {
        if (reference.len == 0 or reference.len > max_path) return error.InvalidNavigationPath;
        if (reference[0] == '/') return absolute(reference);
        try checkReference(reference);
        const base = self.slice();
        const dir = (std.mem.lastIndexOfScalar(u8, base, '/') orelse return error.InvalidNavigationPath) + 1;
        if (reference.len > max_path - dir) return error.InvalidNavigationPath;
        var result: Path = .{};
        @memcpy(result.bytes[0..dir], base[0..dir]);
        @memcpy(result.bytes[dir..][0..reference.len], reference);
        result.len = dir + reference.len;
        return result;
    }

    fn checkReference(input: []const u8) !void {
        if (input.len == 0) return error.InvalidNavigationPath;
        const body = if (input[input.len - 1] == '/') input[0 .. input.len - 1] else input;
        var parts = std.mem.splitScalar(u8, body, '/');
        while (parts.next()) |part| {
            if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, ".."))
                return error.InvalidNavigationPath;
            for (part) |byte| {
                if (!std.ascii.isAlphanumeric(byte) and byte != '-' and byte != '_' and byte != '.')
                    return error.InvalidNavigationPath;
            }
        }
    }
};

pub const VerticalGeometry = struct { y_64: u32, height_64: u32 };

pub const HitRect = struct {
    x: u32,
    y: u32,
    width: u32,
    height: u32,
    vertical_64: ?VerticalGeometry = null,

    fn valid(rect: HitRect) bool {
        if (rect.width == 0 or rect.height == 0) return false;
        if (rect.vertical_64) |precise| {
            if (precise.height_64 == 0 or precise.y_64 / 64 != rect.y) return false;
            const end = (@as(u64, precise.y_64) + precise.height_64 + 63) / 64;
            if (end != @as(u64, rect.y) + rect.height) return false;
        }
        return true;
    }

    fn contains(rect: HitRect, x: u32, y: u32) bool {
        if (x < rect.x or x - rect.x >= rect.width or y < rect.y or y - rect.y >= rect.height) return false;
        if (rect.vertical_64) |precise| {
            const y_units = @as(u64, y) * 64;
            return y_units >= precise.y_64 and y_units - precise.y_64 < precise.height_64;
        }
        return true;
    }
};

pub const LinkSet = struct {
    const Span = struct { id: u32, offset: u16, len: u16, hit: ?HitRect };
    entries: [max_links]Span = undefined,
    bytes: [max_link_bytes]u8 = undefined,
    count: usize = 0,
    used: usize = 0,

    /// Copy a raw author attribute from a visible projected link. Resolving
    /// it is deferred to activation, so unsupported links do not prevent
    /// rendering their surrounding page. Callers may omit inert links.
    pub fn add(self: *LinkSet, id: u32, raw_href: []const u8) !void {
        return self.addEntry(id, raw_href, null);
    }

    pub fn addHit(self: *LinkSet, id: u32, raw_href: []const u8, hit: HitRect) !void {
        if (!hit.valid()) return error.InvalidNavigationHitGeometry;
        return self.addEntry(id, raw_href, hit);
    }

    fn addEntry(self: *LinkSet, id: u32, raw_href: []const u8, hit: ?HitRect) !void {
        if (id == 0 or self.href(id) != null) return error.InvalidNavigationAction;
        if (self.count >= max_links or raw_href.len > max_path or raw_href.len > self.bytes.len - self.used)
            return error.NavigationLinkLimit;
        @memcpy(self.bytes[self.used..][0..raw_href.len], raw_href);
        self.entries[self.count] = .{ .id = id, .offset = @intCast(self.used), .len = @intCast(raw_href.len), .hit = hit };
        self.count += 1;
        self.used += raw_href.len;
    }

    pub fn href(self: *const LinkSet, id: u32) ?[]const u8 {
        for (self.entries[0..self.count]) |entry| {
            if (entry.id == id) return self.bytes[entry.offset..][0..entry.len];
        }
        return null;
    }

    pub fn documentOffset(self: *const LinkSet, id: u32, viewport_height: u32, current: u32, max_y: u32) !u32 {
        for (self.entries[0..self.count]) |entry| {
            if (entry.id != id) continue;
            const rect = entry.hit orelse break;
            const top: i64 = rect.y;
            const bottom = top + rect.height;
            const viewport_end = @as(i64, current) + viewport_height;
            if (rect.height > viewport_height) return error.UnsupportedOwnedKeyboardRoster;
            // Leave a fully visible target in place. A partially visible
            // box aligns to the nearest clipped edge. No intersecting pixel
            // (including a touching edge) uses the centered target.
            const desired: i64 = if (top >= current and bottom <= viewport_end)
                current
            else if (bottom > current and top < viewport_end)
                (if (top < current) top else bottom - viewport_height)
            else
                @divFloor(top * 2 + rect.height - viewport_height + 1, 2);
            return @intCast(std.math.clamp(desired, 0, @as(i64, max_y)));
        }
        return error.UnsupportedOwnedKeyboardRoster;
    }

    fn sameRoster(a: *const LinkSet, b: *const LinkSet) bool {
        if (a.count != b.count) return false;
        for (a.entries[0..a.count], b.entries[0..b.count]) |before, after| {
            if (before.id != after.id or (before.hit == null) != (after.hit == null) or
                !std.mem.eql(u8, a.href(before.id).?, b.href(after.id).?)) return false;
        }
        return true;
    }

    pub fn sameGeometry(a: *const LinkSet, b: *const LinkSet) bool {
        if (!a.sameRoster(b)) return false;
        for (a.entries[0..a.count], b.entries[0..b.count]) |before, after| {
            if (!std.meta.eql(before.hit, after.hit)) return false;
        }
        return true;
    }

    fn actionAt(self: *const LinkSet, x: u32, y: u32) !u32 {
        var found: ?u32 = null;
        for (self.entries[0..self.count]) |entry| {
            const hit = entry.hit orelse continue;
            if (!hit.contains(x, y)) continue;
            if (found != null) return error.AmbiguousNavigationHit;
            found = entry.id;
        }
        return found orelse error.NoNavigationHit;
    }
};

test "keyboard document target centers if wholly out of view and aligns clipped edges" {
    var roster: LinkSet = .{};
    try roster.addHit(3, "/third", .{ .x = 0, .y = 524, .width = 176, .height = 40 });
    for ([_][2]u32{ .{ 264, 414 }, .{ 265, 304 }, .{ 280, 304 }, .{ 305, 305 }, .{ 525, 524 }, .{ 563, 524 }, .{ 564, 414 } }) |pair| {
        try std.testing.expectEqual(pair[1], try roster.documentOffset(3, 260, pair[0], 640));
    }
    try std.testing.expectEqual(@as(u32, 400), try roster.documentOffset(3, 260, 264, 400));
    try std.testing.expectEqual(@as(u32, 414), try roster.documentOffset(3, 261, 263, 639));
    try std.testing.expectError(error.UnsupportedOwnedKeyboardRoster, roster.documentOffset(3, 39, 264, 640));
    try std.testing.expectError(error.UnsupportedOwnedKeyboardRoster, roster.documentOffset(4, 260, 264, 640));
}

/// An independently rendered frame and exactly its action map. Transfer
/// only these bytes on repaint; keep the current entry and realm unchanged.
pub const VisualRevision = struct { frame_json: []u8, links: LinkSet };
pub const OwnedActivation = union(enum) { navigate: []const u8, canceled, repaint: VisualRevision };

pub const Owner = struct {
    ctx: *anyopaque,
    destroy: *const fn (*anyopaque) void,
    dispatch: *const fn (*anyopaque) anyerror!OwnedActivation,
};

pub const ScrollViewport = struct {
    width: u32,
    height: u32,

    pub fn valid(self: ScrollViewport) bool {
        return self.width >= 58 and self.width <= 4096 and self.height != 0 and self.height <= 4096;
    }

    fn target(self: ScrollViewport, x: u32, y: u32) bool {
        // The pinned static profile admits only one root scrollport. An
        // in-viewport hit therefore resolves to the root, not to link IDs
        // or to a separately scrollable descendant.
        return x < self.width and y < self.height;
    }
};

const ScrollRequest = union(enum) { absolute_y: i32, wheel: struct { x: u32, y: u32, delta_y: i32 } };

pub const ScrollProjection = struct {
    visual: VisualRevision,
    offset_y: u32,
    max_y: u32,
    vertical_flow: [32]u8 = @splat(0),
};

pub const Keyboard = struct {
    project: *const fn (*anyopaque, ScrollViewport, keyboard.State) anyerror!VisualRevision,
    state: keyboard.State = .body,
    document: ?KeyboardDocument = null,
};

pub const KeyboardDocument = struct {
    roster: LinkSet,
    project: *const fn (*anyopaque, ScrollViewport, u32, u32, keyboard.State, *const LinkSet) anyerror!VisualRevision,
};

pub const Scroll = struct {
    ctx: *anyopaque,
    destroy: *const fn (*anyopaque) void,
    project: *const fn (*anyopaque, ScrollViewport, u32, u32) anyerror!VisualRevision,
    keyboard_owner: ?Keyboard = null,
    resize: ?*const fn (*anyopaque, ScrollViewport, u32, [32]u8, ?keyboard.State) anyerror!ScrollProjection = null,
    offset_y: u32 = 0,
    max_y: u32,
    viewport: ScrollViewport,
    vertical_flow: [32]u8 = @splat(0),
};

/// Exactly one authority can retain state behind a committed frame.
pub const Authority = union(enum) {
    none,
    script: Owner,
    scroll: Scroll,

    fn deinit(self: Authority) void {
        switch (self) {
            .none => {},
            .script => |script| script.destroy(script.ctx),
            .scroll => |scroll| scroll.destroy(scroll.ctx),
        }
    }
};

pub const Prepared = struct {
    /// Owned renderer output. Use the same allocator as Session; ownership
    /// transfers on callback success, including when the session rejects it.
    frame_json: []u8,
    links: LinkSet = .{},
    authority: Authority = .none,

    fn deinit(self: Prepared, allocator: std.mem.Allocator) void {
        allocator.free(self.frame_json);
        self.authority.deinit();
    }
};

pub const View = struct {
    revision: u64,
    origin_port: u16,
    path: []const u8,
    frame_json: []const u8,
    index: usize,
    length: usize,
    back: bool,
    forward: bool,
    offset_y: ?u32 = null,
    max_y: ?u32 = null,
    keyboard_focus: ?keyboard.State = null,
};

const Entry = struct { path: Path, page: Prepared };

pub const Direction = enum { back, forward };
pub const HistoryRestoration = enum { manual, auto_scroll };

pub const Session = struct {
    allocator: std.mem.Allocator,
    port: u16,
    revision: u64 = 0,
    index: usize = 0,
    count: usize = 0,
    history: [max_history]Entry = undefined,

    pub fn init(allocator: std.mem.Allocator, port: u16) Session {
        return .{ .allocator = allocator, .port = port };
    }

    pub fn deinit(self: *Session) void {
        for (self.history[0..self.count]) |entry| entry.page.deinit(self.allocator);
        self.* = undefined;
    }

    /// Borrow slices until the next mutating call or deinit. Serialize the
    /// view before accepting another command. Travel publishes a new revision.
    pub fn view(self: *const Session) ?View {
        if (self.count == 0) return null;
        const entry = &self.history[self.index];
        const scroll: ?Scroll = switch (entry.page.authority) {
            .scroll => |value| value,
            .none, .script => null,
        };
        return .{
            .revision = self.revision,
            .origin_port = self.port,
            .path = entry.path.slice(),
            .frame_json = entry.page.frame_json,
            .index = self.index,
            .length = self.count,
            .back = self.index > 0,
            .forward = self.index + 1 < self.count,
            .offset_y = if (scroll) |held| held.offset_y else null,
            .max_y = if (scroll) |held| held.max_y else null,
            .keyboard_focus = if (scroll) |held| if (held.keyboard_owner) |key| key.state else null else null,
        };
    }

    /// The callback fetches only port/path on the literal loopback origin,
    /// stages linked resources/render output, and returns a complete frame.
    /// No callback sees an unchecked destination. The callback must not
    /// reenter this Session or publish state itself.
    pub fn open(self: *Session, raw: []const u8, host: anytype, comptime prepare: anytype) !View {
        if (self.count != 0) return error.AlreadyOpen;
        const path = try Path.absolute(raw);
        return self.navigate(path, host, prepare);
    }

    pub fn activate(self: *Session, revision: u64, id: u32, host: anytype, comptime prepare: anytype) !View {
        if (revision == 0 or revision != self.revision) return error.StaleRevision;
        if (self.count == 0) return error.NotOpen;
        const entry = &self.history[self.index];
        const link = entry.page.links.href(id) orelse return error.UnknownNavigationAction;
        // Only links that definitely navigate need an available slot
        // before dispatch. A scripted cancellation/repaint never allocates
        // history. A real scripted navigation still crosses navigate's
        // capacity guard before the host can fetch or publish anything.
        if (self.index + 1 >= max_history and entry.page.authority != .script) return error.HistoryLimit;
        if (self.revision == std.math.maxInt(u64)) return error.RevisionExhausted;
        const live = switch (entry.page.authority) {
            .none, .scroll => link,
            .script => |owner| switch (try owner.dispatch(owner.ctx)) {
                .navigate => |href| href,
                .canceled => {
                    self.revision += 1;
                    return self.view().?;
                },
                .repaint => |next| {
                    const previous = entry.page.frame_json;
                    entry.page.frame_json = next.frame_json;
                    entry.page.links = next.links;
                    self.revision += 1;
                    self.allocator.free(previous);
                    return self.view().?;
                },
            },
        };
        const destination = try entry.path.resolve(live);
        return self.navigate(destination, host, prepare);
    }

    /// Resolve a coordinate against the visible link rectangles of the
    /// committed frame; use the same dispatch path as a semantic activation.
    pub fn click(self: *Session, revision: u64, x: u32, y: u32, host: anytype, comptime prepare: anytype) !View {
        if (revision == 0 or revision != self.revision) return error.StaleRevision;
        if (self.count == 0) return error.NotOpen;
        const entry = &self.history[self.index];
        const id = entry.page.links.actionAt(x, y) catch |err| {
            if (err != error.NoNavigationHit) return err;
            const scroll = switch (entry.page.authority) {
                .scroll => |*value| value,
                .none, .script => return err,
            };
            if (!scroll.viewport.target(x, y)) return err;
            const focus = if (scroll.keyboard_owner) |*value| value else return err;
            if (focus.state == .body) return err;
            // This owner certifies only the root and fully visible,
            // nonoverlapping links; the complement of its hit map
            // cannot be a different focusable/scrollable element.
            return self.commitKeyboardFocus(entry, scroll, focus, .body);
        };
        return self.activate(revision, id, host, prepare);
    }

    pub fn scrollTo(self: *Session, revision: u64, y: i32) !View {
        return self.commitScroll(revision, .{ .absolute_y = y });
    }

    pub fn scrollWheel(self: *Session, revision: u64, x: u32, y: u32, delta_y: i32) !View {
        return self.commitScroll(revision, .{ .wheel = .{ .x = x, .y = y, .delta_y = delta_y } });
    }

    pub fn pressKey(self: *Session, revision: u64, key: keyboard.Key, host: anytype, comptime prepare: anytype) !View {
        if (revision == 0 or revision != self.revision) return error.StaleRevision;
        if (self.count == 0) return error.NotOpen;
        const entry = &self.history[self.index];
        const held = switch (entry.page.authority) {
            .scroll => |*value| value,
            .none, .script => return error.UnsupportedOwnedKeyboardScope,
        };
        const focus = if (held.keyboard_owner) |*value| value else return error.UnsupportedOwnedKeyboardScope;
        if (key == .enter) {
            const id = focus.state.owner() orelse return self.view().?;
            if (focus.document) |*document| {
                const href = document.roster.href(id) orelse return error.UnsupportedOwnedKeyboardRoster;
                return self.navigate(try entry.path.resolve(href), host, prepare);
            }
            return self.activate(revision, id, host, prepare);
        }
        const roster = if (focus.document) |*document| &document.roster else &entry.page.links;
        var ids: [max_links]u32 = undefined;
        for (roster.entries[0..roster.count], ids[0..roster.count]) |span, *id|
            id.* = span.id;
        const state = try focus.state.adjacent(ids[0..roster.count], key == .shift_tab);
        return self.commitKeyboardFocus(entry, held, focus, state);
    }

    fn commitKeyboardFocus(self: *Session, entry: *Entry, held: *Scroll, focus: *Keyboard, state: keyboard.State) !View {
        const fresh = std.math.add(u64, self.revision, 1) catch return error.RevisionExhausted;
        const offset = if (focus.document) |*document| target: {
            const id = state.owner() orelse break :target held.offset_y;
            break :target try document.roster.documentOffset(id, held.viewport.height, held.offset_y, held.max_y);
        } else held.offset_y;
        const visual = if (focus.document) |*document|
            try document.project(held.ctx, held.viewport, offset, held.max_y, state, &document.roster)
        else
            try focus.project(held.ctx, held.viewport, state);
        errdefer self.allocator.free(visual.frame_json);
        if (visual.frame_json.len == 0 or visual.frame_json.len > max_frame_bytes) return error.NavigationFrameLimit;
        if (focus.document == null and !entry.page.links.sameGeometry(&visual.links)) return error.UnsupportedOwnedKeyboardReflow;
        const old = entry.page.frame_json;
        held.offset_y = offset;
        entry.page.frame_json = visual.frame_json;
        entry.page.links = visual.links;
        focus.state = state;
        self.revision = fresh;
        self.allocator.free(old);
        return self.view().?;
    }

    pub fn resizeViewport(self: *Session, revision: u64, viewport: ScrollViewport) !View {
        if (revision == 0 or revision != self.revision) return error.StaleRevision;
        if (self.count == 0) return error.NotOpen;
        const entry = &self.history[self.index];
        const scroll = switch (entry.page.authority) {
            .scroll => |*value| value,
            .none, .script => return error.UnsupportedOwnedViewportScope,
        };
        const stage = scroll.resize orelse return error.UnsupportedOwnedViewportScope;
        if (scroll.keyboard_owner) |*focus| {
            if (focus.document != null) return error.UnsupportedOwnedViewportScope;
        }
        if (!viewport.valid()) return error.InvalidViewportArgument;
        if (scroll.viewport.width == viewport.width and scroll.viewport.height == viewport.height)
            return self.view().?;
        const fresh = std.math.add(u64, self.revision, 1) catch return error.RevisionExhausted;
        const focus = if (scroll.keyboard_owner) |owner| owner.state else null;
        const next = try stage(scroll.ctx, viewport, scroll.offset_y, scroll.vertical_flow, focus);
        errdefer self.allocator.free(next.visual.frame_json);
        if (next.offset_y != @min(scroll.offset_y, next.max_y)) return error.UnstableScrollGeometry;
        if (focus) |state| {
            if (next.max_y != 0 or !entry.page.links.sameRoster(&next.visual.links))
                return error.UnsupportedOwnedKeyboardRoster;
            if (state.owner()) |id| {
                if (next.visual.links.href(id) == null) return error.UnsupportedOwnedKeyboardRoster;
            }
        }
        return self.publishViewport(entry, scroll, fresh, viewport, next);
    }

    fn commitScroll(self: *Session, revision: u64, request: ScrollRequest) !View {
        if (revision == 0 or revision != self.revision) return error.StaleRevision;
        if (self.count == 0) return error.NotOpen;
        const entry = &self.history[self.index];
        const scroll = switch (entry.page.authority) {
            .scroll => |*value| value,
            .none, .script => return error.UnsupportedOwnedScrollScope,
        };
        const wanted: i64 = switch (request) {
            .absolute_y => |y| y,
            .wheel => |event| wheel: {
                if (!scroll.viewport.target(event.x, event.y)) return error.InvalidScrollPointer;
                break :wheel @as(i64, scroll.offset_y) + event.delta_y;
            },
        };
        const offset: u32 = @intCast(std.math.clamp(wanted, 0, @as(i64, scroll.max_y)));
        if (offset == scroll.offset_y) return self.view().?;
        const fresh = std.math.add(u64, self.revision, 1) catch return error.RevisionExhausted;
        const frame = try scrollVisual(scroll, offset);
        errdefer self.allocator.free(frame.frame_json);
        return self.publishViewport(entry, scroll, fresh, scroll.viewport, .{
            .visual = frame,
            .offset_y = offset,
            .max_y = scroll.max_y,
            .vertical_flow = scroll.vertical_flow,
        });
    }

    fn scrollVisual(scroll: *const Scroll, offset: u32) !VisualRevision {
        if (scroll.keyboard_owner) |*focus| {
            if (focus.document) |*document|
                return document.project(scroll.ctx, scroll.viewport, offset, scroll.max_y, focus.state, &document.roster);
        }
        return scroll.project(scroll.ctx, scroll.viewport, offset, scroll.max_y);
    }

    fn publishViewport(self: *Session, entry: *Entry, scroll: *Scroll, revision: u64, viewport: ScrollViewport, next: ScrollProjection) !View {
        const frame = next.visual;
        if (frame.frame_json.len == 0 or frame.frame_json.len > max_frame_bytes) return error.NavigationFrameLimit;
        const old = entry.page.frame_json;
        entry.page.frame_json = frame.frame_json;
        entry.page.links = frame.links;
        scroll.offset_y = next.offset_y;
        scroll.max_y = next.max_y;
        scroll.vertical_flow = next.vertical_flow;
        scroll.viewport = viewport;
        self.revision = revision;
        self.allocator.free(old);
        return self.view().?;
    }

    pub fn travel(self: *Session, direction: Direction) !View {
        if (self.count == 0) return error.NotOpen;
        const next = switch (direction) {
            .back => if (self.index > 0) self.index - 1 else return error.NoBackEntry,
            .forward => if (self.index + 1 < self.count) self.index + 1 else return error.NoForwardEntry,
        };
        const revision = std.math.add(u64, self.revision, 1) catch return error.RevisionExhausted;
        self.index = next;
        self.revision = revision;
        return self.view().?;
    }

    /// Owned fixture history observes document reacquisition, not a BFCache.
    /// Prepare first; a failed reload does not advance index or revision.
    pub fn travelReload(self: *Session, direction: Direction, restoration: HistoryRestoration, host: anytype, comptime prepare: anytype) !View {
        if (self.count == 0) return error.NotOpen;
        const next = switch (direction) {
            .back => if (self.index > 0) self.index - 1 else return error.NoBackEntry,
            .forward => if (self.index + 1 < self.count) self.index + 1 else return error.NoForwardEntry,
        };
        return self.reacquire(next, restoration, false, host, prepare);
    }

    /// Reload the current GET entry, never navigate away or consume its
    /// forward branch. The host repeats its existing URL/resource checks.
    /// Newly fetched HTML/linked CSS must produce a consistent frame and
    /// action ledger at our committed viewport before anything is replaced.
    pub fn reload(self: *Session, revision: u64, restoration: HistoryRestoration, host: anytype, comptime prepare: anytype) !View {
        if (self.count == 0) return error.NotOpen;
        if (revision == 0 or revision != self.revision) return error.StaleRevision;
        return self.reacquire(self.index, restoration, true, host, prepare);
    }

    fn reacquire(self: *Session, next: usize, restoration: HistoryRestoration, same_entry: bool, host: anytype, comptime prepare: anytype) !View {
        const revision = std.math.add(u64, self.revision, 1) catch return error.RevisionExhausted;
        const entry = &self.history[next];
        const previous_y: u32 = switch (restoration) {
            .manual => 0,
            .auto_scroll => switch (entry.page.authority) {
                .scroll => |saved| saved.offset_y,
                .none, .script => return error.UnsupportedOwnedScrollRestoration,
            },
        };
        var candidate: Prepared = try prepare(host, entry.path.slice(), self.port);
        errdefer candidate.deinit(self.allocator);
        if (candidate.frame_json.len == 0 or candidate.frame_json.len > max_frame_bytes)
            return error.NavigationFrameLimit;
        if (same_entry) try verifyReloadAuthority(&entry.page.authority, &candidate.authority);
        if (restoration == .auto_scroll) try self.restorePrepared(&candidate, previous_y);
        // Single publication point. Only the selected entry is replaced;
        // older/forward entries, route identity, and history size survive.
        entry.page.deinit(self.allocator);
        entry.page = candidate;
        self.index = next;
        self.revision = revision;
        return self.view().?;
    }

    fn verifyReloadAuthority(previous: *const Authority, candidate: *const Authority) !void {
        if (std.meta.activeTag(previous.*) != std.meta.activeTag(candidate.*))
            return error.UnsupportedReloadAuthority;
        const old = switch (previous.*) {
            .scroll => |*value| value,
            .none, .script => return,
        };
        const fresh = &candidate.scroll;
        if (!fresh.viewport.valid() or old.viewport.width != fresh.viewport.width or old.viewport.height != fresh.viewport.height or
            fresh.offset_y != 0 or (old.keyboard_owner == null) != (fresh.keyboard_owner == null))
            return error.UnsupportedReloadAuthority;
        // Reload creates the fresh document; a stale focus ID cannot be
        // published against newly produced actions from that document.
        if (fresh.keyboard_owner) |*focus| {
            const old_focus = if (old.keyboard_owner) |*previous_focus| previous_focus else return error.UnsupportedReloadAuthority;
            if (focus.state != .body or (focus.document == null) != (old_focus.document == null))
                return error.UnsupportedReloadAuthority;
        }
    }

    fn restorePrepared(self: *const Session, candidate: *Prepared, previous_y: u32) !void {
        const scroll = switch (candidate.authority) {
            .scroll => |*value| value,
            .none, .script => return error.UnsupportedOwnedScrollRestoration,
        };
        // The reauthenticated projection at zero supplies the current
        // viewport's range. The stored offset is entry-local, not a frame
        // cache and not an authorization to restore script state.
        if (scroll.offset_y != 0) return error.UnstableScrollGeometry;
        const offset = @min(previous_y, scroll.max_y);
        if (offset == 0) return;
        const visual = try scrollVisual(scroll, offset);
        errdefer self.allocator.free(visual.frame_json);
        if (visual.frame_json.len == 0 or visual.frame_json.len > max_frame_bytes)
            return error.NavigationFrameLimit;
        self.allocator.free(candidate.frame_json);
        candidate.frame_json = visual.frame_json;
        candidate.links = visual.links;
        scroll.offset_y = offset;
    }

    fn navigate(self: *Session, path: Path, host: anytype, comptime prepare: anytype) !View {
        if (self.port < 1024) return error.InvalidPort;
        const revision = std.math.add(u64, self.revision, 1) catch return error.RevisionExhausted;
        const next_index = if (self.count == 0) 0 else self.index + 1;
        if (next_index >= max_history) return error.HistoryLimit;
        const candidate: Prepared = try prepare(host, path.slice(), self.port);
        errdefer candidate.deinit(self.allocator);
        if (candidate.frame_json.len == 0 or candidate.frame_json.len > max_frame_bytes)
            return error.NavigationFrameLimit;

        // Publication point. All capacity checks, fetches, and renderer work
        // precede this; discarding a forward branch has no failure path.
        for (self.history[next_index..self.count]) |entry| entry.page.deinit(self.allocator);
        self.history[next_index] = .{ .path = path, .page = candidate };
        self.index = next_index;
        self.count = next_index + 1;
        self.revision = revision;
        return self.view().?;
    }
};

const TestHost = struct {
    calls: usize = 0,
    fail: bool = false,
    empty: bool = false,
    overlap: bool = false,

    fn prepare(self: *TestHost, path: []const u8, port: u16) !Prepared {
        try std.testing.expectEqual(@as(u16, 46789), port);
        self.calls += 1;
        if (self.fail or std.mem.eql(u8, path, "/fail")) return error.BadFixture;
        var links: LinkSet = .{};
        try links.addHit(1, "relative.html", .{ .x = 3, .y = 10, .width = 15, .height = 2, .vertical_64 = .{ .y_64 = 641, .height_64 = 127 } });
        try links.addHit(2, "/css-and-layout.html", .{ .x = 3, .y = 13, .width = 15, .height = 4 });
        if (self.overlap) try links.addHit(5, "/overlap.html", .{ .x = 4, .y = 11, .width = 6, .height = 2 });
        try links.add(3, "//outside.example/foreign");
        try links.add(4, "/fail");
        return .{
            .frame_json = try std.testing.allocator.dupe(u8, if (self.empty) "" else path),
            .links = links,
        };
    }
};

test "root and document relative paths share the literal origin, malformed routes fail closed" {
    const page = try Path.absolute("/docs/a/index.html");
    try std.testing.expectEqualStrings("/docs/a/link.html", (try page.resolve("link.html")).slice());
    try std.testing.expectEqualStrings("/root/page.html", (try page.resolve("/root/page.html")).slice());
    try std.testing.expectEqualStrings("/", (try page.resolve("/")).slice());
    const directory = try Path.absolute("/a/b/");
    try std.testing.expectEqualStrings("/a/b/deep/file-01_a.html", (try directory.resolve("deep/file-01_a.html")).slice());
    for ([_][]const u8{
        "",      "https://other.invalid/", "//outside.invalid/a", "http:foo",      "/../a",    "/a/../b",
        "/a//b", "a/.",                    "./a",                 "page#fragment", "page?a=b", "/bad%2fpath",
        "\\a",
        "ä.html",
        "a b",
    }) |raw| try std.testing.expectError(error.InvalidNavigationPath, page.resolve(raw));
    try std.testing.expectError(error.InvalidNavigationPath, Path.absolute("missing-root"));
    const long_path: [max_path]u8 = @splat('b');
    try std.testing.expectError(error.InvalidNavigationPath, page.resolve(&long_path));
}

test "bounded visible actions are copied and duplicate IDs cannot replace a trusted route" {
    var links: LinkSet = .{};
    var raw = "page.html".*;
    try links.add(8, &raw);
    raw[0] = 'x';
    try std.testing.expectError(error.InvalidNavigationAction, links.add(8, "/different"));
    try std.testing.expectError(error.InvalidNavigationAction, links.add(0, "/zero"));
    try std.testing.expectEqualStrings("page.html", links.href(8).?);
    for (9..8 + max_links) |id| try links.add(@intCast(id), "/next");
    try std.testing.expectError(error.NavigationLinkLimit, links.add(99, "/full"));
}

test "frame, route and forward history survive stale, malformed, and failed navigation" {
    var host: TestHost = .{};
    var session = Session.init(std.testing.allocator, 46789);
    defer session.deinit();
    try std.testing.expect(session.view() == null);
    const start = try session.open("/docs/index.html", &host, TestHost.prepare);
    try std.testing.expectEqual(1, start.revision);
    try std.testing.expectEqualStrings("/docs/index.html", start.frame_json);
    try std.testing.expectError(error.AlreadyOpen, session.open("/else", &host, TestHost.prepare));
    try std.testing.expectError(error.StaleRevision, session.activate(2, 1, &host, TestHost.prepare));
    try std.testing.expectError(error.UnknownNavigationAction, session.activate(1, 99, &host, TestHost.prepare));
    try std.testing.expectError(error.InvalidNavigationPath, session.activate(1, 3, &host, TestHost.prepare));
    try std.testing.expectEqual(1, host.calls);
    const next = try session.activate(1, 1, &host, TestHost.prepare);
    try std.testing.expectEqualStrings("/docs/relative.html", next.path);
    try std.testing.expectEqual(2, next.revision);
    const back = try session.travel(.back);
    try std.testing.expectEqual(3, back.revision);
    try std.testing.expect(back.forward);
    try std.testing.expectError(error.BadFixture, session.activate(3, 4, &host, TestHost.prepare));
    host.empty = true;
    try std.testing.expectError(error.NavigationFrameLimit, session.activate(3, 2, &host, TestHost.prepare));
    host.empty = false;
    try std.testing.expectEqual(3, session.view().?.revision);
    try std.testing.expect(session.view().?.forward);
    try std.testing.expectEqualStrings("/docs/relative.html", (try session.travel(.forward)).frame_json);
    _ = try session.travel(.back);
    const branch = try session.activate(5, 2, &host, TestHost.prepare);
    try std.testing.expectEqual(6, branch.revision);
    try std.testing.expectEqualStrings("/css-and-layout.html", branch.path);
    try std.testing.expect(!branch.forward);
    try std.testing.expectError(error.NoForwardEntry, session.travel(.forward));
    try std.testing.expectEqual(5, host.calls);
}

test "rejected startup and history exhaustion send no extra callback and preserve last frame" {
    var host: TestHost = .{};
    var refused = Session.init(std.testing.allocator, 99);
    defer refused.deinit();
    try std.testing.expectError(error.InvalidPort, refused.open("/index.html", &host, TestHost.prepare));
    try std.testing.expectEqual(0, host.calls);
    var session = Session.init(std.testing.allocator, 46789);
    defer session.deinit();
    _ = try session.open("/index.html", &host, TestHost.prepare);
    for (1..max_history) |revision| _ = try session.activate(revision, 2, &host, TestHost.prepare);
    try std.testing.expectError(error.HistoryLimit, session.activate(max_history, 2, &host, TestHost.prepare));
    try std.testing.expectEqual(max_history, host.calls);
    try std.testing.expectEqual(max_history, session.view().?.length);
    try std.testing.expectEqual(max_history, session.view().?.revision);
}

test "coordinates use the same semantic route and enforce exact visible half-open bounds" {
    var host: TestHost = .{};
    var session = Session.init(std.testing.allocator, 46789);
    defer session.deinit();
    _ = try session.open("/docs/index.html", &host, TestHost.prepare);
    try std.testing.expectError(error.StaleRevision, session.click(0, 3, 11, &host, TestHost.prepare));
    for ([_][2]u32{ .{ 3, 10 }, .{ 3, 12 }, .{ 18, 11 }, .{ 0, 0 }, .{ 1000, 1000 } }) |point|
        try std.testing.expectError(error.NoNavigationHit, session.click(1, point[0], point[1], &host, TestHost.prepare));
    try std.testing.expectEqual(1, host.calls);
    const clicked = try session.click(1, 3, 11, &host, TestHost.prepare);
    try std.testing.expectEqualStrings("/docs/relative.html", clicked.path);
    try std.testing.expectEqual(2, clicked.revision);
    _ = try session.travel(.back);
    const semantic = try session.activate(3, 1, &host, TestHost.prepare);
    try std.testing.expectEqualStrings("/docs/relative.html", semantic.path);
    try std.testing.expectEqual(4, semantic.revision);
    try std.testing.expectEqual(3, host.calls);
}

test "overlapping coordinates cannot select a route or modify the committed frame" {
    var host: TestHost = .{ .overlap = true };
    var session = Session.init(std.testing.allocator, 46789);
    defer session.deinit();
    _ = try session.open("/docs/index.html", &host, TestHost.prepare);
    try std.testing.expectError(error.AmbiguousNavigationHit, session.click(1, 4, 11, &host, TestHost.prepare));
    try std.testing.expectEqual(1, session.view().?.revision);
    try std.testing.expectEqual(1, host.calls);
    var links: LinkSet = .{};
    try std.testing.expectError(error.InvalidNavigationHitGeometry, links.addHit(1, "/bad", .{
        .x = 3,
        .y = 0,
        .width = 5,
        .height = 2,
        .vertical_64 = .{ .y_64 = 1000, .height_64 = 2 },
    }));
    try std.testing.expect(links.href(1) == null);
}

const AuthorityFixture = struct {
    script_calls: usize = 0,
    scroll_calls: usize = 0,
    destroyed: usize = 0,
    fail_projection: bool = false,
    empty_candidate: bool = false,
    bad_resize_offset: bool = false,

    fn destroy(ctx: *anyopaque) void {
        const self: *AuthorityFixture = @ptrCast(@alignCast(ctx));
        self.destroyed += 1;
    }

    fn dispatch(ctx: *anyopaque) !OwnedActivation {
        const self: *AuthorityFixture = @ptrCast(@alignCast(ctx));
        self.script_calls += 1;
        return .canceled;
    }

    fn project(ctx: *anyopaque, _: ScrollViewport, y: u32, _: u32) !VisualRevision {
        const self: *AuthorityFixture = @ptrCast(@alignCast(ctx));
        self.scroll_calls += 1;
        if (self.fail_projection) return error.UnstableScrollGeometry;
        try std.testing.expectEqual(@as(u32, 20), y);
        var links: LinkSet = .{};
        try links.add(2, "/after-scroll");
        return .{ .frame_json = try std.testing.allocator.dupe(u8, "scrolled"), .links = links };
    }

    fn resize(ctx: *anyopaque, viewport: ScrollViewport, previous_y: u32, _: [32]u8, _: ?keyboard.State) !ScrollProjection {
        const self: *AuthorityFixture = @ptrCast(@alignCast(ctx));
        try std.testing.expectEqual(@as(u32, 20), previous_y);
        try std.testing.expectEqual(@as(u32, 140), viewport.width);
        var links: LinkSet = .{};
        try links.addHit(3, "/after-resize", .{ .x = 115, .y = 0, .width = 15, .height = 10 });
        const pixels = if (self.empty_candidate) "" else "resized";
        return .{
            .visual = .{ .frame_json = try std.testing.allocator.dupe(u8, pixels), .links = links },
            .offset_y = if (self.bad_resize_offset) 7 else 8,
            .max_y = 8,
        };
    }

    fn prepare(self: *AuthorityFixture, path: []const u8, _: u16) !Prepared {
        const authority: Authority = if (std.mem.eql(u8, path, "/script"))
            .{ .script = .{ .ctx = self, .destroy = destroy, .dispatch = dispatch } }
        else if (std.mem.eql(u8, path, "/scroll"))
            .{ .scroll = .{ .ctx = self, .destroy = destroy, .project = project, .resize = resize, .max_y = 20, .viewport = .{ .width = 120, .height = 60 } } }
        else
            .none;
        var links: LinkSet = .{};
        try links.add(1, "/plain");
        return .{ .frame_json = try std.testing.allocator.dupe(u8, if (self.empty_candidate) "" else path), .links = links, .authority = authority };
    }
};

test "script and scroll authorities never borrow each other's dispatch path" {
    var host: AuthorityFixture = .{};
    {
        var session = Session.init(std.testing.allocator, 46789);
        defer session.deinit();
        const first = try session.open("/script", &host, AuthorityFixture.prepare);
        try std.testing.expect(first.offset_y == null and first.max_y == null);
        try std.testing.expectError(error.UnsupportedOwnedScrollScope, session.scrollTo(first.revision, 1));
        try std.testing.expectError(error.UnsupportedOwnedScrollScope, session.scrollWheel(first.revision, 0, 0, 5));
        const canceled = try session.activate(first.revision, 1, &host, AuthorityFixture.prepare);
        try std.testing.expectEqual(first.revision + 1, canceled.revision);
        try std.testing.expectEqualStrings("/script", canceled.frame_json);
    }
    try std.testing.expectEqual(@as(usize, 1), host.script_calls);
    try std.testing.expectEqual(@as(usize, 1), host.destroyed);
    {
        var session = Session.init(std.testing.allocator, 46789);
        defer session.deinit();
        const first = try session.open("/scroll", &host, AuthorityFixture.prepare);
        try std.testing.expectEqual(@as(?u32, 0), first.offset_y);
        try std.testing.expectEqual(@as(?u32, 20), first.max_y);
        try std.testing.expectError(error.InvalidScrollPointer, session.scrollWheel(first.revision, 120, 0, 30));
        try std.testing.expectError(error.InvalidScrollPointer, session.scrollWheel(first.revision, 0, 60, 30));
        try std.testing.expectEqual(@as(usize, 0), host.scroll_calls);
        host.fail_projection = true;
        try std.testing.expectError(error.UnstableScrollGeometry, session.scrollWheel(first.revision, 119, 59, 30));
        try std.testing.expectEqual(first.revision, session.view().?.revision);
        try std.testing.expectEqualStrings("/scroll", session.view().?.frame_json);
        host.fail_projection = false;
        const scrolled = try session.scrollWheel(first.revision, 119, 59, 30);
        const clamped = try session.scrollWheel(scrolled.revision, 10, 10, std.math.maxInt(i32));
        try std.testing.expectEqual(scrolled.revision, clamped.revision);
        try std.testing.expectError(error.StaleRevision, session.scrollWheel(first.revision, 119, 59, -1));
        try std.testing.expectEqual(@as(?u32, 20), scrolled.offset_y);
        try std.testing.expectError(error.UnknownNavigationAction, session.activate(scrolled.revision, 1, &host, AuthorityFixture.prepare));
        const plain = try session.activate(scrolled.revision, 2, &host, AuthorityFixture.prepare);
        try std.testing.expect(plain.offset_y == null and plain.max_y == null);
        try std.testing.expectEqualStrings("/after-scroll", plain.path);
    }
    try std.testing.expectEqual(@as(usize, 1), host.script_calls);
    try std.testing.expectEqual(@as(usize, 2), host.scroll_calls);
    try std.testing.expectEqual(@as(usize, 2), host.destroyed);
}

test "rejected prepared authority is destroyed exactly once" {
    var host: AuthorityFixture = .{ .empty_candidate = true };
    for ([_][]const u8{ "/script", "/scroll" }, 1..) |path, expected| {
        var session = Session.init(std.testing.allocator, 46789);
        defer session.deinit();
        try std.testing.expectError(error.NavigationFrameLimit, session.open(path, &host, AuthorityFixture.prepare));
        try std.testing.expectEqual(expected, host.destroyed);
        try std.testing.expect(session.view() == null);
    }
    try std.testing.expectEqual(@as(usize, 2), host.destroyed);
}

test "held viewport transaction clamps, preserves old state on refusal, and replaces hit geometry" {
    var host: AuthorityFixture = .{};
    var session = Session.init(std.testing.allocator, 46789);
    defer session.deinit();
    const start = try session.open("/scroll", &host, AuthorityFixture.prepare);
    const scrolled = try session.scrollTo(start.revision, 20);
    const next_size: ScrollViewport = .{ .width = 140, .height = 90 };
    try std.testing.expectError(error.StaleRevision, session.resizeViewport(start.revision, next_size));
    try std.testing.expectError(error.InvalidViewportArgument, session.resizeViewport(scrolled.revision, .{ .width = 57, .height = 10 }));
    try std.testing.expectEqual(scrolled.revision, (try session.resizeViewport(scrolled.revision, .{ .width = 120, .height = 60 })).revision);
    host.bad_resize_offset = true;
    try std.testing.expectError(error.UnstableScrollGeometry, session.resizeViewport(scrolled.revision, next_size));
    host.bad_resize_offset = false;
    host.empty_candidate = true;
    try std.testing.expectError(error.NavigationFrameLimit, session.resizeViewport(scrolled.revision, next_size));
    host.empty_candidate = false;
    try std.testing.expectEqual(scrolled.revision, session.view().?.revision);
    try std.testing.expectEqual(@as(?u32, 20), session.view().?.offset_y);
    try std.testing.expectEqualStrings("scrolled", session.view().?.frame_json);
    try std.testing.expectError(error.InvalidScrollPointer, session.scrollWheel(scrolled.revision, 125, 5, 1));
    const changed = try session.resizeViewport(scrolled.revision, next_size);
    try std.testing.expectEqual(scrolled.revision + 1, changed.revision);
    try std.testing.expectEqual(@as(?u32, 8), changed.offset_y);
    try std.testing.expectEqual(@as(?u32, 8), changed.max_y);
    try std.testing.expectEqualStrings("resized", changed.frame_json);
    try std.testing.expectEqual(changed.revision, (try session.scrollWheel(changed.revision, 125, 5, 1)).revision);
    try std.testing.expectError(error.StaleRevision, session.click(scrolled.revision, 125, 5, &host, AuthorityFixture.prepare));
    try std.testing.expectError(error.NoNavigationHit, session.click(changed.revision, 130, 5, &host, AuthorityFixture.prepare));
    const landed = try session.click(changed.revision, 125, 5, &host, AuthorityFixture.prepare);
    try std.testing.expectEqualStrings("/after-resize", landed.path);
    try std.testing.expectError(error.UnsupportedOwnedViewportScope, session.resizeViewport(landed.revision, next_size));
}

const RestorationFixture = struct {
    active_viewport: ScrollViewport = .{ .width = 120, .height = 50 },
    limit: u32 = 100,
    bad_projection: bool = false,
    recently_projected: u32 = 0,
    reloads: u32 = 0,

    fn destroy(_: *anyopaque) void {}

    fn project(ctx: *anyopaque, viewport: ScrollViewport, y: u32, _: u32) !VisualRevision {
        const self: *RestorationFixture = @ptrCast(@alignCast(ctx));
        try std.testing.expectEqual(self.active_viewport, viewport);
        if (self.bad_projection) return error.BadRestoration;
        self.recently_projected = y;
        var links: LinkSet = .{};
        try links.add(1, "/destination");
        return .{ .frame_json = try std.testing.allocator.dupe(u8, "restored"), .links = links };
    }

    fn prepare(self: *RestorationFixture, path: []const u8, _: u16) !Prepared {
        self.reloads += 1;
        var links: LinkSet = .{};
        try links.add(1, "/destination");
        return .{
            .frame_json = try std.testing.allocator.dupe(u8, path),
            .links = links,
            .authority = .{ .scroll = .{
                .ctx = self,
                .destroy = destroy,
                .project = project,
                .max_y = self.limit,
                .viewport = self.active_viewport,
            } },
        };
    }
};

test "reauthenticated back restores a clamped entry offset in the current viewport without partial publication" {
    var host: RestorationFixture = .{};
    var session = Session.init(std.testing.allocator, 46789);
    defer session.deinit();
    const first = try session.open("/initial", &host, RestorationFixture.prepare);
    const scrolled = try session.scrollTo(first.revision, 60);
    const next = try session.activate(scrolled.revision, 1, &host, RestorationFixture.prepare);
    try std.testing.expectEqual(@as(u32, 2), host.reloads);
    host.active_viewport.height = 90;
    host.limit = 40;
    host.bad_projection = true;
    try std.testing.expectError(error.BadRestoration, session.travelReload(.back, .auto_scroll, &host, RestorationFixture.prepare));
    try std.testing.expectEqual(next.revision, session.view().?.revision);
    try std.testing.expectEqualStrings("/destination", session.view().?.path);
    try std.testing.expectEqualStrings("/destination", session.view().?.frame_json);
    try std.testing.expectEqual(@as(?u32, 0), session.view().?.offset_y);
    host.bad_projection = false;
    const restored = try session.travelReload(.back, .auto_scroll, &host, RestorationFixture.prepare);
    try std.testing.expectEqual(scrolled.revision + 2, restored.revision);
    try std.testing.expectEqual(@as(?u32, 40), restored.offset_y);
    try std.testing.expectEqual(@as(u32, 40), host.recently_projected);
    try std.testing.expectEqualStrings("restored", restored.frame_json);
    try std.testing.expect(restored.forward and !restored.back);
    try std.testing.expectError(error.StaleRevision, session.activate(scrolled.revision, 1, &host, RestorationFixture.prepare));
    try std.testing.expectEqual(@as(?u32, 0), (try session.travelReload(.forward, .auto_scroll, &host, RestorationFixture.prepare)).offset_y);
    try std.testing.expectEqual(@as(?u32, 0), (try session.travelReload(.back, .manual, &host, RestorationFixture.prepare)).offset_y);
    try std.testing.expectEqual(@as(u32, 6), host.reloads);
}

const KeyboardFixture = struct {
    reflow: bool = false,
    prepares: usize = 0,
    resize_redirect: bool = false,
    resize_scroll: bool = false,

    fn project(ctx: *anyopaque, _: ScrollViewport, focus: keyboard.State) !VisualRevision {
        const self: *KeyboardFixture = @ptrCast(@alignCast(ctx));
        return .{ .frame_json = try std.testing.allocator.dupe(u8, if (focus == .body) "body" else "focused"), .links = try self.links() };
    }

    fn resize(ctx: *anyopaque, viewport: ScrollViewport, previous_y: u32, _: [32]u8, focus: ?keyboard.State) !ScrollProjection {
        const self: *KeyboardFixture = @ptrCast(@alignCast(ctx));
        try std.testing.expectEqual(@as(u32, 0), previous_y);
        try std.testing.expectEqual(@as(?u32, 3), focus.?.owner());
        var result: LinkSet = .{};
        const width = viewport.width / 2;
        try result.addHit(3, "/destination", .{ .x = 0, .y = 0, .width = width, .height = 10 });
        try result.addHit(8, if (self.resize_redirect) "/elsewhere" else "/destination", .{ .x = 0, .y = 10, .width = width, .height = 10 });
        return .{
            .visual = .{ .frame_json = try std.testing.allocator.dupe(u8, "resized-focused"), .links = result },
            .offset_y = 0,
            .max_y = if (self.resize_scroll) 1 else 0,
        };
    }

    fn noScroll(_: *anyopaque, _: ScrollViewport, _: u32, _: u32) !VisualRevision {
        return error.BadFocusFixture;
    }

    fn destroy(_: *anyopaque) void {}

    fn links(self: *KeyboardFixture) !LinkSet {
        var result: LinkSet = .{};
        try result.addHit(3, "/destination", .{ .x = 0, .y = 0, .width = 40, .height = 10 });
        try result.addHit(8, "/destination", .{ .x = 0, .y = 10, .width = if (self.reflow) 50 else 40, .height = 10 });
        return result;
    }

    fn prepare(self: *KeyboardFixture, path: []const u8, _: u16) !Prepared {
        self.prepares += 1;
        return .{
            .frame_json = try std.testing.allocator.dupe(u8, path),
            .links = try self.links(),
            .authority = .{ .scroll = .{
                .ctx = self,
                .destroy = destroy,
                .project = noScroll,
                .resize = resize,
                .max_y = 0,
                .viewport = .{ .width = 100, .height = 60 },
                .keyboard_owner = .{ .project = project },
            } },
        };
    }
};

test "failed focus repaint retains the frame and successful Enter and history start new body focus" {
    var host: KeyboardFixture = .{};
    var session = Session.init(std.testing.allocator, 46789);
    defer session.deinit();
    const open = try session.open("/start", &host, KeyboardFixture.prepare);
    const noop = try session.pressKey(open.revision, .enter, &host, KeyboardFixture.prepare);
    try std.testing.expectEqual(open.revision, noop.revision);
    try std.testing.expect(noop.keyboard_focus.? == .body);
    host.reflow = true;
    try std.testing.expectError(error.UnsupportedOwnedKeyboardReflow, session.pressKey(open.revision, .tab, &host, KeyboardFixture.prepare));
    try std.testing.expectEqual(open.revision, session.view().?.revision);
    try std.testing.expectEqualStrings("/start", session.view().?.frame_json);
    try std.testing.expect(session.view().?.keyboard_focus.? == .body);
    host.reflow = false;
    const focused = try session.pressKey(open.revision, .tab, &host, KeyboardFixture.prepare);
    try std.testing.expectEqual(@as(?u32, 3), focused.keyboard_focus.?.owner());
    try std.testing.expectEqualStrings("focused", focused.frame_json);
    try std.testing.expectEqual(@as(usize, 1), host.prepares);
    const landed = try session.pressKey(focused.revision, .enter, &host, KeyboardFixture.prepare);
    try std.testing.expectEqualStrings("/destination", landed.path);
    try std.testing.expect(landed.keyboard_focus.? == .body);
    const back = try session.travelReload(.back, .auto_scroll, &host, KeyboardFixture.prepare);
    try std.testing.expectEqualStrings("/start", back.path);
    try std.testing.expect(back.keyboard_focus.? == .body);
    try std.testing.expectEqual(@as(usize, 3), host.prepares);
}

test "resize keeps focus and changes hit coordinates only when the whole ordered roster survives" {
    var host: KeyboardFixture = .{};
    var session = Session.init(std.testing.allocator, 46789);
    defer session.deinit();
    const open = try session.open("/start", &host, KeyboardFixture.prepare);
    const focused = try session.pressKey(open.revision, .tab, &host, KeyboardFixture.prepare);
    const viewport: ScrollViewport = .{ .width = 120, .height = 60 };
    host.resize_redirect = true;
    try std.testing.expectError(error.UnsupportedOwnedKeyboardRoster, session.resizeViewport(focused.revision, viewport));
    host.resize_redirect = false;
    host.resize_scroll = true;
    try std.testing.expectError(error.UnsupportedOwnedKeyboardRoster, session.resizeViewport(focused.revision, viewport));
    try std.testing.expectEqual(focused.revision, session.view().?.revision);
    try std.testing.expectEqualStrings("focused", session.view().?.frame_json);
    host.resize_scroll = false;
    const resized = try session.resizeViewport(focused.revision, viewport);
    try std.testing.expectEqual(focused.revision + 1, resized.revision);
    try std.testing.expectEqual(@as(?u32, 3), resized.keyboard_focus.?.owner());
    try std.testing.expectEqualStrings("resized-focused", resized.frame_json);
    try std.testing.expectEqual(@as(u32, 3), try session.history[session.index].page.links.actionAt(59, 5));
    try std.testing.expectError(error.NoNavigationHit, session.history[session.index].page.links.actionAt(60, 5));
    try std.testing.expectEqual(@as(usize, 1), host.prepares);
}

test "background pointer blur is one no-wire focus transaction and refuses reflow" {
    var host: KeyboardFixture = .{};
    var session = Session.init(std.testing.allocator, 46789);
    defer session.deinit();
    const open = try session.open("/start", &host, KeyboardFixture.prepare);
    try std.testing.expectError(error.NoNavigationHit, session.click(open.revision, 70, 8, &host, KeyboardFixture.prepare));
    const focused = try session.pressKey(open.revision, .tab, &host, KeyboardFixture.prepare);
    try std.testing.expectError(error.NoNavigationHit, session.click(focused.revision, 100, 8, &host, KeyboardFixture.prepare));
    host.reflow = true;
    try std.testing.expectError(error.UnsupportedOwnedKeyboardReflow, session.click(focused.revision, 70, 8, &host, KeyboardFixture.prepare));
    try std.testing.expectEqual(focused.revision, session.view().?.revision);
    try std.testing.expectEqual(@as(?u32, 3), session.view().?.keyboard_focus.?.owner());
    try std.testing.expectEqualStrings("focused", session.view().?.frame_json);
    host.reflow = false;
    const blurred = try session.click(focused.revision, 70, 8, &host, KeyboardFixture.prepare);
    try std.testing.expect(blurred.keyboard_focus.? == .body);
    try std.testing.expectEqual(focused.revision + 1, blurred.revision);
    try std.testing.expectEqualStrings("body", blurred.frame_json);
    try std.testing.expect(!blurred.back and !blurred.forward);
    try std.testing.expectEqual(@as(usize, 1), host.prepares);
}

test "current reload preserves forward and route identity, advances only after successful preparation" {
    var host: TestHost = .{};
    var session = Session.init(std.testing.allocator, 46789);
    defer session.deinit();
    try std.testing.expectError(error.NotOpen, session.reload(1, .manual, &host, TestHost.prepare));
    const initial = try session.open("/docs/start", &host, TestHost.prepare);
    const landed = try session.activate(initial.revision, 1, &host, TestHost.prepare);
    const back = try session.travel(.back);
    try std.testing.expect(back.forward and !back.back);
    try std.testing.expectError(error.StaleRevision, session.reload(landed.revision, .manual, &host, TestHost.prepare));
    try std.testing.expectEqual(@as(usize, 2), host.calls);
    host.fail = true;
    try std.testing.expectError(error.BadFixture, session.reload(back.revision, .manual, &host, TestHost.prepare));
    host.fail = false;
    host.empty = true;
    try std.testing.expectError(error.NavigationFrameLimit, session.reload(back.revision, .manual, &host, TestHost.prepare));
    host.empty = false;
    try std.testing.expectEqualDeep(back, session.view().?);
    const refreshed = try session.reload(back.revision, .manual, &host, TestHost.prepare);
    try std.testing.expectEqual(back.revision + 1, refreshed.revision);
    try std.testing.expectEqualStrings("/docs/start", refreshed.path);
    try std.testing.expectEqualStrings("/docs/start", refreshed.frame_json);
    try std.testing.expectEqual(back.index, refreshed.index);
    try std.testing.expectEqual(back.length, refreshed.length);
    try std.testing.expect(refreshed.forward and !refreshed.back);
    try std.testing.expectEqualStrings("/docs/relative.html", (try session.travel(.forward)).path);
    try std.testing.expectEqual(@as(usize, 5), host.calls);
}

test "current reload reprojects from source, clamps scroll, and refuses a stale viewport" {
    var host: RestorationFixture = .{};
    var session = Session.init(std.testing.allocator, 46789);
    defer session.deinit();
    const initial = try session.open("/before", &host, RestorationFixture.prepare);
    const scrolled = try session.scrollTo(initial.revision, 80);
    const prior_viewport = host.active_viewport;
    host.active_viewport.height += 10;
    host.limit = 35;
    try std.testing.expectError(error.UnsupportedReloadAuthority, session.reload(scrolled.revision, .auto_scroll, &host, RestorationFixture.prepare));
    try std.testing.expectEqualDeep(scrolled, session.view().?);
    host.active_viewport = prior_viewport;
    host.bad_projection = true;
    try std.testing.expectError(error.BadRestoration, session.reload(scrolled.revision, .auto_scroll, &host, RestorationFixture.prepare));
    try std.testing.expectEqualDeep(scrolled, session.view().?);
    host.bad_projection = false;
    const refreshed = try session.reload(scrolled.revision, .auto_scroll, &host, RestorationFixture.prepare);
    try std.testing.expectEqual(scrolled.revision + 1, refreshed.revision);
    try std.testing.expectEqual(@as(?u32, 35), refreshed.offset_y);
    try std.testing.expectEqual(@as(?u32, 35), refreshed.max_y);
    try std.testing.expectEqual(@as(u32, 35), host.recently_projected);
    try std.testing.expectEqualStrings("restored", refreshed.frame_json);
    try std.testing.expectEqualStrings("/before", refreshed.path);
    try std.testing.expectEqual(@as(usize, 1), refreshed.length);
    const manual = try session.reload(refreshed.revision, .manual, &host, RestorationFixture.prepare);
    try std.testing.expectEqual(@as(?u32, 0), manual.offset_y);
    try std.testing.expectEqualStrings("/before", manual.frame_json);
}
