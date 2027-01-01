//! The browser of a person in a window. The main thread belongs to the window. One other thread has the
//! browser with all its pages. What the person does waits in a queue between them, and the last picture
//! stays on the screen while a page is busy.
const std = @import("std");
const builtin = @import("builtin");
const platform = @import("platform.zig");
const session_mod = @import("session");
const gate = session_mod.gate;
const keys = session_mod.keys;
const compat_mod = session_mod.compat;
const profile_mod = session_mod.profile;
const view = session_mod.view;
const Shell = session_mod.shell.Shell;

const start_width = 1280;
const start_height = 860;
/// How long a script may keep the browser from its person before Escape or closing the tab ends it.
const patience_ms = 1000;
/// Writing waits for a moment without input, but not longer than this.
const tabs_pause_ms = 2_000;
const store_pause_ms = 30_000;
const calm_ms = 400;

pub const Wanted = struct {
    address: ?[]const u8,
    profile: ?[]const u8,
    is_ephemeral: bool,
    /// Null for the own name, or another one for sites that need it.
    user_agent: ?[]const u8,
};

const Shared = struct {
    io: std.Io,
    /// Set for everything that the browser has to look at.
    stirred: std.Io.Event = .unset,
    is_closed: std.atomic.Value(bool) = .init(false),
    /// Ends the scripts that run now.
    is_interrupted: std.atomic.Value(bool) = .init(false),
    /// Since when the browser is busy with one thing, or 0.
    busy_since: std.atomic.Value(i64) = .init(0),
    intake: session_mod.queue.Intake,
    lock: std.Io.Mutex = .init,
    // Guarded by lock.
    size: ?struct { size: view.Size, scale: f32 } = null,
    is_focused: bool = true,
    picture: []gate.Pixel = &.{},
    picture_size: view.Size = .{ .width = 0, .height = 0 },
    failure: ?anyerror = null,

    fn nowMs(self: *const Shared) i64 {
        return std.Io.Timestamp.now(self.io, .awake).toMilliseconds();
    }

    fn fail(self: *Shared, err: anyerror) void {
        self.lock.lockUncancelable(self.io);
        if (self.failure == null) self.failure = err;
        self.lock.unlock(self.io);
        self.is_closed.store(true, .release);
        self.stirred.set(self.io);
    }
};

fn onFrame(ctx: *anyopaque, frame: platform.Frame) void {
    const s: *Shared = @ptrCast(@alignCast(ctx));
    s.lock.lockUncancelable(s.io);
    defer s.lock.unlock(s.io);
    const size: view.Size = .{ .width = frame.width, .height = frame.height };
    if (s.size == null or !std.meta.eql(s.size.?.size, size) or s.size.?.scale != frame.scale or s.is_focused != frame.is_focused) {
        s.size = .{ .size = size, .scale = frame.scale };
        s.is_focused = frame.is_focused;
        s.stirred.set(s.io);
    }
    const has = s.picture_size;
    // While the window changes its size, what was painted last stays where it is.
    if (has.width < size.width or has.height < size.height) @memset(frame.pixels, .{ 246, 244, 241, 255 });
    const width = @min(has.width, size.width);
    for (0..@min(has.height, size.height)) |y| @memcpy(frame.pixels[y * size.width ..][0..width], s.picture[y * has.width ..][0..width]);
}

fn onInput(ctx: *anyopaque, input: platform.Input) void {
    const s: *Shared = @ptrCast(@alignCast(ctx));
    var is_urgent = false;
    if (input.event == .key_down) {
        const key = input.event.key_down;
        const action = session_mod.shortcuts.of(key, builtin.os.tag == .macos);
        is_urgent = key.vk == keys.vk.escape or (action != null and (action.? == .close_tab or action.? == .quit));
        const since = s.busy_since.load(.acquire);
        if (is_urgent and since != 0 and s.nowMs() - since > patience_ms) s.is_interrupted.store(true, .release);
    }
    s.intake.give(input.event, is_urgent);
    s.stirred.set(s.io);
}

fn onFail(ctx: *anyopaque, err: anyerror) void {
    const s: *Shared = @ptrCast(@alignCast(ctx));
    s.fail(err);
}

fn stir(ctx: *anyopaque) void {
    const s: *Shared = @ptrCast(@alignCast(ctx));
    s.stirred.set(s.io);
}

fn isStopped(ctx: *anyopaque) bool {
    const s: *Shared = @ptrCast(@alignCast(ctx));
    return s.is_closed.load(.acquire) or s.is_interrupted.load(.acquire);
}

fn setTitle(_: *anyopaque, title: []const u8) void {
    platform.setTitle(title);
}

fn setCursor(_: *anyopaque, cursor: platform.Cursor) void {
    platform.setCursor(cursor);
}

fn control(_: *anyopaque, wanted: platform.Control) void {
    platform.control(wanted);
}

/// The clipboard of the system. Agents have no way to it.
const Clipboard = struct {
    gpa: std.mem.Allocator,

    fn read(_: *anyopaque, allocator: std.mem.Allocator, origin: session_mod.InputOrigin) anyerror!?[]u8 {
        return if (origin == .human) platform.readClipboard(allocator) else null;
    }

    fn write(ctx: *anyopaque, text: []const u8, origin: session_mod.InputOrigin) anyerror!void {
        const self: *Clipboard = @ptrCast(@alignCast(ctx));
        if (origin != .human) return error.ClipboardUnavailable;
        return platform.writeClipboard(self.gpa, text);
    }
};

const Actor = struct {
    s: *Shared,
    gpa: std.mem.Allocator,
    shell: *Shell,
    network: *session_mod.Network,
    profile: ?*profile_mod.Profile,
    compat: *compat_mod.Compat,
    input_ms: i64 = 0,
    tabs_ms: i64 = 0,
    store_ms: i64 = 0,
    /// What has been told of already.
    tabs_error: ?anyerror = null,
    sites_error: ?anyerror = null,
    store_error: ?anyerror = null,

    fn run(self: *Actor) !void {
        const s = self.s;
        while (!s.is_closed.load(.acquire) and !self.shell.is_quitting) {
            s.stirred.reset();
            s.is_interrupted.store(false, .release);
            s.lock.lockUncancelable(s.io);
            const size = s.size;
            const is_focused = s.is_focused;
            s.lock.unlock(s.io);
            const taken = s.intake.take();
            var events = taken.events;
            defer events.deinit(self.gpa);

            s.busy_since.store(@max(1, s.nowMs()), .release);
            defer s.busy_since.store(0, .release);
            if (size) |new| {
                try self.shell.setControls(platform.needsControls());
                try self.shell.resize(new.size, new.scale);
            }
            // Keys that are let go of in another window are not reported to this one.
            if (events.items.len == 0 and !platform.inForeground(is_focused)) self.shell.blur();
            if (taken.refused > 0) self.shell.tell(std.fmt.allocPrint(self.gpa, "{d} keys and clicks came while the page was stuck and are lost", .{taken.refused}));
            for (events.items) |event| {
                if (self.shell.is_quitting or s.is_closed.load(.acquire)) break;
                try self.shell.input(event);
            }
            if (events.items.len > 0) self.input_ms = s.nowMs();
            if (self.shell.is_quitting) break;
            const due_ms = try self.shell.pump();
            if (self.shell.is_quitting) break;
            if (try self.shell.draw()) |picture| try self.publish(picture);
            const save_ms = self.save();
            s.busy_since.store(0, .release);
            const wait_ms = @min(due_ms orelse std.math.maxInt(u64), save_ms orelse std.math.maxInt(u64), 1000);
            if (wait_ms > 0) s.stirred.waitTimeout(s.io, .{ .duration = .{ .raw = .fromMilliseconds(@intCast(wait_ms)), .clock = .awake } }) catch |err| if (err == error.Canceled) return err;
        }
    }

    fn publish(self: *Actor, picture: []const gate.Pixel) !void {
        const s = self.s;
        s.lock.lockUncancelable(s.io);
        defer s.lock.unlock(s.io);
        if (s.picture.len != picture.len) {
            self.gpa.free(s.picture);
            s.picture = &.{};
            s.picture_size = .{ .width = 0, .height = 0 };
            s.picture = try self.gpa.alloc(gate.Pixel, picture.len);
        }
        @memcpy(s.picture, picture);
        s.picture_size = self.shell.view.size;
        platform.wake();
    }

    /// Writes what is due. In how many milliseconds more may be, or null.
    fn save(self: *Actor) ?u64 {
        const profile = self.profile orelse return null;
        const now = self.s.nowMs();
        const is_calm = now - self.input_ms >= calm_ms;
        if (self.shell.has_news or self.compat.has_news) {
            const waited = now - self.tabs_ms;
            if (waited < tabs_pause_ms) return @intCast(tabs_pause_ms - waited);
            if (!is_calm and waited < 5 * tabs_pause_ms) return calm_ms;
            self.tabs_ms = now;
            self.saveTabs(profile);
            self.saveSites(profile);
        }
        const waited = now - self.store_ms;
        if (waited < store_pause_ms) return @intCast(store_pause_ms - waited);
        if (!is_calm and waited < 5 * store_pause_ms) return calm_ms;
        self.store_ms = now;
        self.saveStore(profile);
        return store_pause_ms;
    }

    fn saveTabs(self: *Actor, profile: *profile_mod.Profile) void {
        const result = self.writeTabs(profile);
        warnOnce("The tabs were not saved", result, &self.tabs_error);
    }

    fn saveSites(self: *Actor, profile: *profile_mod.Profile) void {
        warnOnce("The sites for compat mode were not saved", self.compat.save(profile), &self.sites_error);
    }

    fn saveStore(self: *Actor, profile: *profile_mod.Profile) void {
        warnOnce("Cookies and storage were not saved", profile.writeStore(&self.network.context), &self.store_error);
    }

    fn writeTabs(self: *Actor, profile: *profile_mod.Profile) !void {
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        try profile.writeTabs(try self.shell.saved(arena.allocator()));
        self.shell.has_news = false;
    }

    fn finish(self: *Actor) void {
        const profile = self.profile orelse return;
        self.saveTabs(profile);
        self.saveSites(profile);
        self.saveStore(profile);
    }
};

fn actorThread(actor: *Actor) void {
    actor.run() catch |err| actor.s.fail(err);
    actor.finish();
    platform.close();
}

fn warn(what: []const u8, err: anyerror) void {
    std.debug.print("reticle-window: {s}: {t}\n", .{ what, err });
}

/// The same thing fails again every few seconds.
fn warnOnce(what: []const u8, result: anyerror!void, last: *?anyerror) void {
    const err: ?anyerror = if (result) null else |err| err;
    if (err != null and !std.meta.eql(err, last.*)) warn(what, err.?);
    last.* = err;
}

/// Until the window is closed.
pub fn run(init: std.process.Init, wanted: Wanted) !void {
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    platform.leaveConsole();
    var zone_name: [platform.max_zone_name]u8 = undefined;
    const zone = try platform.localZone(&zone_name);

    var own_profile: ?profile_mod.Profile = if (wanted.is_ephemeral) null else try openProfile(init, wanted.profile);
    defer if (own_profile) |*profile| profile.close();
    const profile: ?*profile_mod.Profile = if (own_profile) |*one| one else null;

    const fonts = try session_mod.InstalledFonts.create(gpa, init.io);
    defer fonts.destroy();
    var compat: compat_mod.Compat = .{ .gpa = gpa };
    defer compat.deinit();
    if (profile) |one| compat.restore(one) catch |err| warn("The sites for compat mode were not read", err);
    const network: *session_mod.Network = try .create(gpa, init.io, compat_mod.networkOf(&compat, wanted.user_agent));
    defer network.destroy();
    if (profile) |one| one.readStore(&network.context) catch |err| warn("Cookies and storage were not read", err);
    const saved: profile_mod.Saved = if (profile) |one| (one.readTabs(arena) catch |err| blk: {
        warn("The tabs of the last time were not read", err);
        break :blk null;
    }) orelse .{} else .{};

    var shared: Shared = .{ .io = init.io, .intake = .init(gpa, init.io) };
    defer shared.intake.deinit();
    defer gpa.free(shared.picture);
    try platform.open(.{ .io = init.io, .title = "Reticle", .width = start_width, .height = start_height });
    var clipboard: Clipboard = .{ .gpa = gpa };
    const shell: *Shell = try .create(gpa, init.io, network, .{
        .desk = .{ .ctx = &shared, .stir = stir, .setTitle = setTitle, .setCursor = setCursor, .control = control, .isStopped = isStopped },
        .clipboard = .{ .ctx = &clipboard, .read = Clipboard.read, .write = Clipboard.write },
        .fonts = &fonts.library,
        .time_zone = .{ .offset_minutes = zone.offset_minutes, .name = zone.name },
        .is_mac = builtin.os.tag == .macos,
        .compat = if (wanted.user_agent == null) &compat else null,
        .downloads = try profile_mod.downloads(arena, builtin.os.tag, init.environ_map),
    });
    defer shell.destroy();
    var actor: Actor = .{ .s = &shared, .gpa = gpa, .shell = shell, .network = network, .profile = profile, .compat = &compat };
    actor.store_ms = shared.nowMs();
    try shell.restore(saved);
    if (wanted.address) |address| {
        const url = session_mod.omnibox.destination(arena, init.io, address) catch session_mod.omnibox.start_page;
        // A path on the command line is seen from where the program was started.
        _ = try shell.open(session_mod.addressOf(arena, init.io, address) catch url, true, false);
    } else if (saved.tabs.len == 0) {
        try shell.act(.new_tab);
    }

    const thread = try std.Thread.spawn(.{}, actorThread, .{&actor});
    const host = platform.run(&.{ .ctx = &shared, .frame = onFrame, .input = onInput, .fail = onFail });
    host catch |err| shared.fail(err);
    shared.is_closed.store(true, .release);
    shared.stirred.set(init.io);
    thread.join();
    if (shared.failure) |err| return err;
}

/// Null when another browser has it.
fn openProfile(init: std.process.Init, path: ?[]const u8) !?profile_mod.Profile {
    const where = path orelse try profile_mod.directory(init.arena.allocator(), builtin.os.tag, init.environ_map);
    return profile_mod.Profile.open(init.gpa, init.io, where) catch |err| {
        if (err != error.ProfileInUse) return err;
        std.debug.print("reticle-window: another Reticle has the profile {s}, so this one keeps nothing\n", .{where});
        return null;
    };
}
