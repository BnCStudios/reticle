//! `ResizeObserver` (CSS "Resize Observer"): hears of elements whose box got another size.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const layout_mod = @import("layout");
const bridge_mod = @import("../bridge.zig");
const dom_rect = @import("dom_rect.zig");
const members_mod = @import("members.zig");
const shared_mod = @import("shared.zig");
const view_observers = @import("view_observers.zig");

const Bridge = bridge_mod.Bridge;
const Call = members_mod.Call;
const JsObject = js_mod.value.JsObject;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const method = members_mod.method;

const Watched = enum { @"content-box", @"border-box", @"device-pixel-content-box" };

pub const Target = struct {
    box: Watched,
    /// The size that script heard of last.
    known: [2]f64 = .{ 0, 0 },
    is_active: bool = false,
};

const Observers = js_mod.internal.Slot(struct { id: u64, callback: Value }, "ResizeObserver");

const Entry = view_observers.Plain(struct {
    target: Value,
    content_rect: Value,
    border_box: Value,
    content_box: Value,
    device_box: Value,
}, "ResizeObserverEntry", .{
    .{ "target", "target" },
    .{ "contentRect", "content_rect" },
    .{ "borderBoxSize", "border_box" },
    .{ "contentBoxSize", "content_box" },
    .{ "devicePixelContentBoxSize", "device_box" },
});

const Size = view_observers.Plain(struct { inline_size: f64, block_size: f64 }, "ResizeObserverSize", .{
    .{ "inlineSize", "inline_size" },
    .{ "blockSize", "block_size" },
});

pub const entry_members = Entry.members;
pub const size_members = Size.members;

pub const members: []const members_mod.Member = &.{
    method("disconnect", 0, disconnect),
    method("observe", 1, observe),
    method("unobserve", 1, unobserve),
};

pub fn isObserver(val: Value) bool {
    return Observers.of(val) != null;
}

pub fn isEntry(val: Value) bool {
    return Entry.Slot.of(val) != null;
}

pub fn isSize(val: Value) bool {
    return Size.Slot.of(val) != null;
}

pub fn construct(self: *Bridge, proto: *JsObject, callback: Value) !Value {
    const entries = &self.shared.views.entries;
    const made = try Observers.create(&self.js.inner, proto, .{ .id = entries.next_id, .callback = callback });
    _ = try entries.add(self.allocator, .{ .id = entries.next_id, .object = made.object, .window = shared_mod.ifOpen(self), .targets = .{ .resize = .empty } });
    return made;
}

fn idOf(it: *const Call) u64 {
    return Observers.of(it.this).?.id;
}

fn observe(it: *Call) !Value {
    const id = try it.elementArg(0);
    const given = it.arg(1);
    var box: Watched = .@"content-box";
    if (!given.isNullish()) {
        if (!given.isObjectLike()) return it.fail("TypeError", "The provided value is not of type 'ResizeObserverOptions'.", .{});
        const wanted = try it.vm.getNamed(given, "box");
        if (wanted != .undefined) {
            const text = (try it.vm.valueToString(wanted)).bytes;
            box = std.meta.stringToEnum(Watched, text) orelse {
                return it.fail("TypeError", "Failed to read the 'box' property from 'ResizeObserverOptions': The provided value '{s}' is not a valid enum value of type ResizeObserverBoxOptions.", .{text});
            };
        }
    }
    const self = it.bridge;
    const entry = self.shared.views.entries.find(idOf(it)).?;
    if (entry.window == null) return .undefined;
    const targets = &entry.targets.resize;
    if (targets.get(id)) |known| {
        if (known.box == box) return .undefined;
        try view_observers.unobserve(self, idOf(it), id);
    }
    try targets.put(self.allocator, id, .{ .box = box });
    self.shared.views.is_asked = true;
    return .undefined;
}

fn unobserve(it: *Call) !Value {
    try view_observers.unobserve(it.bridge, idOf(it), try it.elementArg(0));
    return .undefined;
}

fn disconnect(it: *Call) !Value {
    view_observers.disconnect(it.bridge, idOf(it));
    return .undefined;
}

const Boxes = struct {
    content: layout_mod.Rect = .{},
    border: [2]f64 = .{ 0, 0 },

    /// All 0 for an element without a box and for one that is made of lines.
    fn of(layouts: *view_observers.Layouts, bridge: *Bridge, id: NodeId) !Boxes {
        const page = try layouts.of(bridge.at(id)) orelse return .{};
        const node = &page.tree.nodes.items[page.boxes.get(id) orelse return .{}];
        if (node.style.display == .inline_flow and node.kind != .image) return .{};
        const geom = &node.geom;
        return .{
            .content = .{ .x = geom.content.x - geom.padding.x, .y = geom.content.y - geom.padding.y, .w = geom.content.w, .h = geom.content.h },
            .border = .{ geom.border.w, geom.border.h },
        };
    }

    fn size(self: *const Boxes, box: Watched) [2]f64 {
        return switch (box) {
            .@"content-box" => .{ self.content.w, self.content.h },
            .@"border-box" => self.border,
            .@"device-pixel-content-box" => .{ @round(self.content.w), @round(self.content.h) },
        };
    }
};

fn depthOf(bridge: *Bridge, id: NodeId) !usize {
    var depth: usize = 0;
    var cur = bridge.dom.get(id);
    while (cur) |node| : (depth += 1) cur = bridge.dom.get(if (node.parent != dom_runtime_mod.none) node.parent else node.shadow_host);
    try bridge.js.inner.chargeElements(4 + depth);
    return depth;
}

pub const Gathered = struct {
    /// How deep the highest of them is, or null when there are none.
    top: ?usize = null,
    /// Whether some were not deep enough.
    are_skipped: bool = false,
};

/// Finds the elements below `depth` that have another size than the observers of the window know.
pub fn gather(bridge: *Bridge, depth: usize) !Gathered {
    var out: Gathered = .{};
    var layouts: view_observers.Layouts = .{};
    for (bridge.shared.views.entries.items.items) |entry| {
        if (entry.targets != .resize or !view_observers.isOf(entry, bridge)) continue;
        const targets = &entry.targets.resize;
        try bridge.js.inner.chargeElements(4 * targets.count());
        for (targets.keys(), targets.values()) |id, *target| {
            target.is_active = false;
            if (std.meta.eql((try Boxes.of(&layouts, bridge, id)).size(target.box), target.known)) continue;
            const own = try depthOf(bridge, id);
            if (own <= depth) {
                out.are_skipped = true;
                continue;
            }
            target.is_active = true;
            out.top = @min(out.top orelse own, own);
        }
    }
    return out;
}

/// The entries for what `gather` found, or null when it found nothing for this observer. The caller has
/// no collection run meanwhile.
pub fn entriesFor(bridge: *Bridge, targets: anytype) !?Value {
    const vm = &bridge.js.inner;
    var layouts: view_observers.Layouts = .{};
    var list: ?*js_mod.value.JsArray = null;
    for (targets.keys(), targets.values()) |id, *target| {
        if (!target.is_active) continue;
        target.is_active = false;
        const boxes: Boxes = try .of(&layouts, bridge, id);
        target.known = boxes.size(target.box);
        if (list == null) list = try vm.heap.newArray();
        try vm.chargeElements(64);
        try list.?.items.append(vm.heap.alloc(), try Entry.Slot.create(vm, try bridge.interfacePrototype(.ResizeObserverEntry), .{
            .target = try bridge.wrapNode(id),
            .content_rect = try dom_rect.newReadOnly(bridge, .{ .x = boxes.content.x, .y = boxes.content.y, .width = boxes.content.w, .height = boxes.content.h }),
            .border_box = try sizeList(bridge, boxes.border),
            .content_box = try sizeList(bridge, boxes.size(.@"content-box")),
            .device_box = try sizeList(bridge, boxes.size(.@"device-pixel-content-box")),
        }));
    }
    return .{ .array = list orelse return null };
}

fn sizeList(bridge: *Bridge, size: [2]f64) !Value {
    const vm = &bridge.js.inner;
    const one = try Size.Slot.create(vm, try bridge.interfacePrototype(.ResizeObserverSize), .{ .inline_size = size[0], .block_size = size[1] });
    return try view_observers.frozenArray(vm, &.{one});
}

pub fn callbackOf(object: *JsObject) Value {
    return Observers.of(.{ .object = object }).?.callback;
}
