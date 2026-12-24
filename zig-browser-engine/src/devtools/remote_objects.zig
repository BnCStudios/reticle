const std = @import("std");
const js_mod = @import("js");
const devtools_mod = @import("../devtools.zig");

const DevToolsBridge = devtools_mod.DevToolsBridge;

pub const max_remote_objects: usize = 256;

pub const RemoteObjectEntry = struct {
    in_use: bool = false,
    id: u64 = 0,
    val: js_mod.Value = .undefined,
};

pub fn clearRemoteObjects(self: *DevToolsBridge) void {
    for (&self.remote_objects) |*e| e.* = .{};
}

pub fn registerRemoteObject(self: *DevToolsBridge, val: js_mod.Value) ?u64 {
    for (&self.remote_objects) |*e| {
        if (!e.in_use) {
            const id = self.next_remote_object_id;
            self.next_remote_object_id += 1;
            e.* = .{ .in_use = true, .id = id, .val = val };
            return id;
        }
    }
    // Evict oldest slot (index 0) deterministically if registry is full.
    const id = self.next_remote_object_id;
    self.next_remote_object_id += 1;
    self.remote_objects[0] = .{ .in_use = true, .id = id, .val = val };
    return id;
}

pub fn lookupRemoteObject(self: *const DevToolsBridge, object_id: []const u8) ?js_mod.Value {
    if (!std.mem.startsWith(u8, object_id, "obj-")) return null;
    const parsed = std.fmt.parseInt(u64, object_id[4..], 10) catch return null;
    for (self.remote_objects) |e| {
        if (e.in_use and e.id == parsed) return e.val;
    }
    return null;
}

pub fn releaseRemoteObject(self: *DevToolsBridge, object_id: []const u8) void {
    if (!std.mem.startsWith(u8, object_id, "obj-")) return;
    const parsed = std.fmt.parseInt(u64, object_id[4..], 10) catch return;
    for (&self.remote_objects) |*e| {
        if (e.in_use and e.id == parsed) {
            e.* = .{};
            return;
        }
    }
}
