//! What a client wants every request of the page to say. The host puts it in.

const std = @import("std");
const NetworkHeader = @import("notes.zig").NetworkHeader;
const Request = @import("request.zig").Request;

const Allocator = std.mem.Allocator;

pub const Overrides = struct {
    /// Owned by the client's last message about them.
    headers: std.heap.ArenaAllocator.State = .{},
    list: []const NetworkHeader = &.{},
    /// Empty for that of the host.
    user_agent: []u8 = &.{},
    accept_language: []u8 = &.{},

    pub fn deinit(self: *Overrides, gpa: Allocator) void {
        self.headers.promote(gpa).deinit();
        gpa.free(self.user_agent);
        gpa.free(self.accept_language);
        self.* = undefined;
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
    const own_agent = try devtools.allocator.dupe(u8, agent);
    const own_language = devtools.allocator.dupe(u8, language) catch |err| {
        devtools.allocator.free(own_agent);
        return err;
    };
    const own = &devtools.overrides;
    devtools.allocator.free(own.user_agent);
    devtools.allocator.free(own.accept_language);
    own.user_agent = own_agent;
    own.accept_language = own_language;
    return it.done();
}

/// Whether both can be a line of a request.
pub fn isHeader(name: []const u8, value: []const u8) bool {
    for (value) |c| if ((c < ' ' and c != '\t') or c == 0x7f) return false;
    for (name) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "!#$%&'*+-.^_`|~", c) == null) return false;
    return name.len > 0;
}
