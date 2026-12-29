//! The values that a client holds by name. They live until it lets go of them or the document goes.

const std = @import("std");
const js_mod = @import("js");
const devtools_mod = @import("../devtools.zig");

const DevToolsBridge = devtools_mod.DevToolsBridge;

/// More than any client holds that lets go of what it has used.
const max_remote_objects = 65_536;

pub const RemoteObjects = struct {
    values: std.AutoHashMapUnmanaged(u64, js_mod.Value) = .empty,
    next_id: u64 = 1,
    /// Those before were of documents that are gone.
    first_of_document: u64 = 1,

    pub fn deinit(self: *RemoteObjects, allocator: std.mem.Allocator) void {
        self.values.deinit(allocator);
    }
};

pub const Lookup = union(enum) { value: js_mod.Value, missing: []const u8 };

/// The document goes, and with it all that a client held of it.
pub fn clearRemoteObjects(self: *DevToolsBridge) void {
    self.remote_objects.values.clearRetainingCapacity();
    self.searches.clear(self.allocator);
    self.known_nodes.clear(self.allocator);
    self.remote_objects.first_of_document = self.remote_objects.next_id;
}

pub fn registerRemoteObject(self: *DevToolsBridge, val: js_mod.Value) !u64 {
    const objects = &self.remote_objects;
    if (objects.values.count() >= max_remote_objects) return error.TooManyRemoteObjects;
    const id = objects.next_id;
    try objects.values.put(self.allocator, id, val);
    objects.next_id += 1;
    return id;
}

/// The value, or Chrome's words for why it is not there. The libraries look for the first of them.
pub fn findRemoteObject(self: *const DevToolsBridge, object_id: []const u8) Lookup {
    const id = numberOf(object_id) orelse return .{ .missing = "Invalid remote object id" };
    if (self.remote_objects.values.get(id)) |val| return .{ .value = val };
    return .{ .missing = if (id < self.remote_objects.first_of_document) "Cannot find context with specified id" else "Could not find object with given id" };
}

pub fn releaseRemoteObject(self: *DevToolsBridge, object_id: []const u8) void {
    _ = self.remote_objects.values.remove(numberOf(object_id) orelse return);
}

fn numberOf(object_id: []const u8) ?u64 {
    if (!std.mem.startsWith(u8, object_id, "obj-")) return null;
    return std.fmt.parseInt(u64, object_id["obj-".len..], 10) catch null;
}
