//! `navigator`: what the requests of a page say of the browser too, and what is the same wherever it
//! runs. It has nothing for what the browser cannot do, so that pages can find out.

const std = @import("std");
const builtin = @import("builtin");
const js_mod = @import("js");
const Bridge = @import("../bridge.zig").Bridge;
const members_mod = @import("members.zig");
const view_observers = @import("view_observers.zig");

const Call = members_mod.Call;
const JsObject = js_mod.value.JsObject;
const Value = js_mod.Value;
const getter = members_mod.getter;

/// Pages choose by it how much to do at once. It is no fact of the computer, so that runs are alike.
const processors = 4;
/// A client can send a header of any length.
const max_languages = 64;

pub const Table = struct {
    object: ?*JsObject = null,
    /// `languages`, for as long as the header it was made from stays the same.
    languages: ?*js_mod.value.JsArray = null,
    header_hash: u64 = 0,
};

pub const members: []const members_mod.Member = &.{
    getter("vendorSub", text("")),
    getter("productSub", text("20030107")),
    getter("vendor", text("")),
    getter("maxTouchPoints", noTouch),
    getter("hardwareConcurrency", hardwareConcurrency),
    getter("cookieEnabled", cookieEnabled),
    getter("appCodeName", text("Mozilla")),
    getter("appName", text("Netscape")),
    getter("appVersion", appVersion),
    getter("platform", platform),
    getter("product", text("Gecko")),
    getter("userAgent", userAgent),
    getter("language", language),
    getter("languages", languages),
    getter("onLine", isOnline),
    getter("webdriver", isAutomated),
};

pub fn install(self: *Bridge) !void {
    try members_mod.add(self, self.window_obj.?, .Window, &.{getter("navigator", ofWindow)});
}

fn ofWindow(it: *Call) !Value {
    const table = &it.bridge.interfaces.navigator;
    if (table.object == null) {
        const proto = try it.bridge.interfacePrototype(.Navigator);
        // Chrome has none, so it is only there for those who asked for it.
        if (it.bridge.is_private) try members_mod.add(it.bridge, proto, .Navigator, &.{getter("globalPrivacyControl", yes)});
        table.object = try it.vm.heap.newObject(proto);
    }
    return .{ .object = table.object.? };
}

fn text(comptime shown: []const u8) members_mod.Fn {
    return struct {
        fn get(it: *Call) anyerror!Value {
            return it.shared(shown);
        }
    }.get;
}

fn yes(_: *Call) !Value {
    return members_mod.boolean(true);
}

fn isAutomated(it: *Call) !Value {
    return members_mod.boolean(it.bridge.is_automated);
}

fn isOnline(it: *Call) !Value {
    return members_mod.boolean(!it.bridge.devtools.overrides.network.is_offline);
}

fn noTouch(_: *Call) !Value {
    return members_mod.number(0);
}

fn hardwareConcurrency(_: *Call) !Value {
    return members_mod.number(processors);
}

fn cookieEnabled(it: *Call) !Value {
    return members_mod.boolean(!it.bridge.current_origin.is_opaque and !it.bridge.isRefusedGuest());
}

fn agentOf(bridge: *const Bridge) []const u8 {
    const own = bridge.devtools.overrides.user_agent;
    return if (own.len > 0) own else bridge.user_agent;
}

fn userAgent(it: *Call) !Value {
    return it.string(agentOf(it.bridge));
}

fn appVersion(it: *Call) !Value {
    const agent = agentOf(it.bridge);
    return it.string(std.mem.cutPrefix(u8, agent, "Mozilla/") orelse agent);
}

fn platform(it: *Call) !Value {
    const own = it.bridge.devtools.overrides.platform;
    return if (own.len > 0) it.string(own) else it.shared(switch (builtin.os.tag) {
        .windows => "Win32",
        .macos => "MacIntel",
        .linux => if (builtin.cpu.arch == .aarch64) "Linux aarch64" else "Linux x86_64",
        else => "",
    });
}

/// The languages of an `Accept-Language` header, the first the one that people like most.
const Languages = struct {
    parts: std.mem.SplitIterator(u8, .scalar),

    fn of(bridge: *const Bridge) Languages {
        const own = bridge.devtools.overrides.accept_language;
        return .{ .parts = std.mem.splitScalar(u8, if (own.len > 0) own else bridge.accept_language, ',') };
    }

    fn next(self: *Languages) ?[]const u8 {
        while (self.parts.next()) |part| {
            const end = std.mem.indexOfScalar(u8, part, ';') orelse part.len;
            const name = std.mem.trim(u8, part[0..end], " \t");
            if (name.len > 0) return name;
        }
        return null;
    }
};

fn language(it: *Call) !Value {
    var all: Languages = .of(it.bridge);
    return it.string(all.next() orelse "");
}

/// The same array each time, until a client changes them.
fn languages(it: *Call) !Value {
    const table = &it.bridge.interfaces.navigator;
    var all: Languages = .of(it.bridge);
    const hash = std.hash.Wyhash.hash(0, all.parts.buffer);
    if (table.languages) |known| if (table.header_hash == hash) return .{ .array = known };
    const names = try it.vm.heap.newArray();
    // Until it is in the table, nothing else has it.
    table.languages = names;
    table.header_hash = hash;
    errdefer table.languages = null;
    while (all.next()) |name| {
        if (names.items.items.len >= max_languages) break;
        try names.items.append(it.vm.heap.alloc(), try it.string(name));
    }
    view_observers.lock(names);
    return .{ .array = names };
}
