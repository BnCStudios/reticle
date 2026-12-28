//! `ResizeObserver` and `IntersectionObserver`: which elements they watch. What they see is found when
//! a frame is due, by `engine/frame_observers.zig`.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const box_metrics = @import("box_metrics.zig");
const intersection_observer = @import("intersection_observer.zig");
const members_mod = @import("members.zig");
const Numbered = @import("numbered.zig").Numbered;
const render_mod = @import("render");
const resize_observer = @import("resize_observer.zig");

const Bridge = bridge_mod.Bridge;
const Dom = dom_runtime_mod.Dom;
const JsObject = js_mod.value.JsObject;
const NodeId = dom_runtime_mod.NodeId;
const PageContext = render_mod.PageContext;
const Value = js_mod.Value;

pub const Targets = union(enum) {
    resize: std.array_hash_map.Auto(NodeId, resize_observer.Target),
    intersection: std.array_hash_map.Auto(NodeId, intersection_observer.Target),

    pub fn ids(self: *const Targets) []const NodeId {
        return switch (self.*) {
            inline else => |*map| map.keys(),
        };
    }

    pub fn clear(self: *Targets) void {
        switch (self.*) {
            inline else => |*map| map.clearRetainingCapacity(),
        }
    }

    fn removeAt(self: *Targets, i: usize) void {
        switch (self.*) {
            inline else => |*map| map.orderedRemoveAt(i),
        }
    }
};

pub const Entry = struct {
    id: u64,
    object: *JsObject,
    /// The one that made it. Null when that is closed.
    window: ?*Bridge,
    targets: Targets,

    pub fn deinit(self: *Entry, allocator: std.mem.Allocator) void {
        switch (self.targets) {
            inline else => |*map| map.deinit(allocator),
        }
    }
};

/// Whether the scripts of `window`, or those of a world of it, made this one.
pub fn isOf(entry: *const Entry, window: *const Bridge) bool {
    return (entry.window orelse return false).main() == window;
}

pub const Table = struct {
    entries: Numbered(Entry) = .{},
    /// Whether the next frame has to look, although nothing may have changed.
    is_asked: bool = false,

    pub fn clear(self: *Table, allocator: std.mem.Allocator) void {
        self.entries.clear(allocator);
        self.is_asked = false;
    }

    pub fn hasTargets(self: *const Table) bool {
        for (self.entries.items.items) |entry| if (entry.targets.ids().len > 0) return true;
        return false;
    }

    /// How many nodes they watch.
    pub fn count(self: *const Table) usize {
        var total: usize = 0;
        for (self.entries.items.items) |entry| total += entry.targets.ids().len;
        return total;
    }

    pub fn forgetGone(self: *Table, dom: *const Dom) void {
        for (self.entries.items.items) |entry| {
            var left = entry.targets.ids().len;
            while (left > 0) {
                left -= 1;
                if (dom.get(entry.targets.ids()[left]) == null) entry.targets.removeAt(left);
            }
        }
    }
};

/// The layouts that the nodes are in, each with that of its window. Valid until script runs.
pub const Layouts = struct {
    window: ?*Bridge = null,
    page: ?*PageContext = null,

    /// Null when the engine cannot lay out the window.
    pub fn of(self: *Layouts, window: *Bridge) !?*PageContext {
        if (self.window != window) {
            self.page = try box_metrics.pageOf(window);
            self.window = window;
        }
        return self.page;
    }
};

/// Takes `node` from what the observer `id` watches.
pub fn unobserve(bridge: *Bridge, id: u64, node: NodeId) !void {
    const targets = &bridge.shared.views.entries.find(id).?.targets;
    switch (targets.*) {
        inline else => |*map| {
            const i = map.getIndex(node) orelse return;
            try bridge.js.inner.chargeElements(map.count() / 8);
            map.orderedRemoveAt(i);
        },
    }
}

pub fn disconnect(bridge: *Bridge, id: u64) void {
    bridge.shared.views.entries.find(id).?.targets.clear();
}

/// An array that script cannot change.
pub fn frozenArray(vm: *js_mod.vm.Vm, values: []const Value) !Value {
    const array = try vm.heap.newArray();
    try array.items.appendSlice(vm.heap.alloc(), values);
    lock(array);
    return .{ .array = array };
}

/// Lets script change nothing of the array.
pub fn lock(array: *js_mod.value.JsArray) void {
    array.extensible = false;
    array.sealed = true;
    array.frozen = true;
}

/// What an object without methods has under each name.
pub fn Plain(comptime T: type, comptime name: []const u8, comptime fields: anytype) type {
    return struct {
        pub const Slot = js_mod.internal.Slot(T, name);

        pub const members: []const members_mod.Member = blk: {
            var out: [fields.len]members_mod.Member = undefined;
            for (fields, &out) |field, *member| member.* = members_mod.getter(field[0], Read(field[1]).get);
            const all = out;
            break :blk &all;
        };

        fn Read(comptime field: []const u8) type {
            return struct {
                fn get(it: *members_mod.Call) anyerror!Value {
                    const val = @field(Slot.of(it.this).?, field);
                    return switch (@TypeOf(val)) {
                        f64 => .{ .number = val },
                        bool => .{ .bool_val = val },
                        else => val,
                    };
                }
            };
        }
    };
}
