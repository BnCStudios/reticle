//! What a client wants every request of the page to say. The host puts it in.

const std = @import("std");
const NetworkHeader = @import("notes.zig").NetworkHeader;
const network_conditions = @import("network_conditions.zig");
const Request = @import("request.zig").Request;

const Allocator = std.mem.Allocator;

pub const Overrides = struct {
    /// Owned by the client's last message about them.
    headers: std.heap.ArenaAllocator.State = .{},
    list: []const NetworkHeader = &.{},
    /// Empty for that of the host.
    user_agent: []u8 = &.{},
    accept_language: []u8 = &.{},
    platform: []u8 = &.{},
    network: network_conditions.Conditions = .{},
    /// For the documents that begin from now on.
    bypasses_csp: bool = false,
    scripts_are_off: bool = false,

    pub fn deinit(self: *Overrides, gpa: Allocator) void {
        self.headers.promote(gpa).deinit();
        gpa.free(self.user_agent);
        gpa.free(self.accept_language);
        gpa.free(self.platform);
        self.* = undefined;
    }

    fn setAgent(self: *Overrides, gpa: Allocator, agent: []const u8, language: []const u8, platform: []const u8) !void {
        const own_agent = try gpa.dupe(u8, agent);
        errdefer gpa.free(own_agent);
        const own_language = try gpa.dupe(u8, language);
        errdefer gpa.free(own_language);
        const own_platform = try gpa.dupe(u8, platform);
        gpa.free(self.user_agent);
        gpa.free(self.accept_language);
        gpa.free(self.platform);
        self.user_agent = own_agent;
        self.accept_language = own_language;
        self.platform = own_platform;
    }
};

/// Takes the place of all that were set before.
pub fn setHeaders(it: Request) ![]u8 {
    const given = if (it.params) |params| params.get("headers") else null;
    if (given == null or given.? != .object) return it.invalid("headers: an object is required");
    const devtools = it.engine.state.devtools;
    var arena: std.heap.ArenaAllocator = .init(devtools.allocator);
    var is_kept = false;
    defer if (!is_kept) arena.deinit();
    const list = try arena.allocator().alloc(NetworkHeader, given.?.object.count());
    for (list, given.?.object.keys(), given.?.object.values()) |*header, name, value| {
        if (value != .string or !isHeader(name, value.string)) return it.invalid("headers: this name or value cannot be sent");
        header.* = .{ .name = try arena.allocator().dupe(u8, name), .value = try arena.allocator().dupe(u8, value.string) };
    }
    const own = &devtools.overrides;
    own.headers.promote(devtools.allocator).deinit();
    own.headers = arena.state;
    is_kept = true;
    own.list = list;
    return it.done();
}

pub fn setUserAgent(it: Request) ![]u8 {
    const agent = it.string("userAgent") orelse return it.invalid("userAgent: a string is required");
    const language = it.string("acceptLanguage") orelse "";
    if (!isHeader("a", agent) or !isHeader("a", language)) return it.invalid("userAgent: this value cannot be sent");
    const devtools = it.engine.state.devtools;
    try devtools.overrides.setAgent(devtools.allocator, agent, language, it.string("platform") orelse "");
    return it.done();
}

pub fn setBypassCsp(it: Request) ![]u8 {
    it.engine.state.devtools.overrides.bypasses_csp = it.boolean("enabled") orelse return it.invalid("enabled: a boolean is required");
    return it.done();
}

pub fn setScripts(it: Request) ![]u8 {
    it.engine.state.devtools.overrides.scripts_are_off = it.boolean("value") orelse return it.invalid("value: a boolean is required");
    return it.done();
}

/// Whether both can be a line of a request.
pub fn isHeader(name: []const u8, value: []const u8) bool {
    for (value) |c| if ((c < ' ' and c != '\t') or c == 0x7f) return false;
    for (name) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "!#$%&'*+-.^_`|~", c) == null) return false;
    return name.len > 0;
}
