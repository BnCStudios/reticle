//! The properties of `<img>` elements, `decode` and `new Image()`, and the size of an `<input>` that
//! shows an image. The images themselves are in
//! `engine/images.zig`.

const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const images_mod = @import("../engine/images.zig");
const dom_exception = @import("dom_exception.zig");
const host_fn_mod = @import("host_fn.zig");
const members_mod = @import("members.zig");
const reflection = @import("reflection.zig");

const Bridge = bridge_mod.Bridge;
const Call = members_mod.Call;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const accessor = members_mod.accessor;
const getter = members_mod.getter;
const oneOf = reflection.oneOf;
const shown = reflection.shown;

pub const constructor_name = "Image";

pub const members: []const members_mod.Member = &.{
    shown("alt", "alt"),
    reflection.address("src", "src"),
    shown("srcset", "srcset"),
    shown("sizes", "sizes"),
    reflection.cross_origin,
    shown("useMap", "usemap"),
    reflection.flag("isMap", "ismap"),
    accessor("width", Side(0).get, reflection.Count("width").set),
    accessor("height", Side(1).get, reflection.Count("height").set),
    getter("naturalWidth", Side(0).getNatural),
    getter("naturalHeight", Side(1).getNatural),
    getter("complete", isComplete),
    getter("currentSrc", currentSrc),
    reflection.referrer_policy,
    oneOf("decoding", "decoding", &.{ "async", "sync" }, "auto"),
    reflection.fetch_priority,
    oneOf("loading", "loading", &.{"lazy"}, "eager"),
    shown("name", "name"),
    reflection.address("lowsrc", "lowsrc"),
    shown("align", "align"),
    reflection.count("hspace", "hspace"),
    reflection.count("vspace", "vspace"),
    reflection.address("longDesc", "longdesc"),
    shown("border", "border"),
    members_mod.method("decode", 0, decode),
};

/// Of `<input>`: only one of the type `image` has a size.
pub const button: []const members_mod.Member = &.{
    accessor("width", ButtonSide(0).get, reflection.Count("width").set),
    accessor("height", ButtonSide(1).get, reflection.Count("height").set),
};

fn ButtonSide(comptime axis: u1) type {
    return struct {
        fn get(it: *Call) !Value {
            if (dom_runtime_mod.input_value.Type.of(it.dom(), it.id) != .image) return members_mod.number(0);
            return Side(axis).get(it);
        }
    };
}

/// What `decode` promised about an image that is still on its way.
pub const Decode = struct { node: NodeId, promise: *js_mod.value.JsPromise };

fn factsOf(it: *const Call) images_mod.Facts {
    const find = it.bridge.host.image_facts orelse return .{};
    return find(it.bridge.host.ctx, it.id);
}

fn Side(comptime axis: u1) type {
    return struct {
        fn getNatural(it: *Call) !Value {
            return members_mod.number(if (factsOf(it).size) |size| size[axis] else 0);
        }

        /// As it is laid out. Elsewhere Chrome believes the attribute first.
        fn get(it: *Call) !Value {
            if (it.dom().isConnected(it.id)) if (it.bridge.host.element_box) |find| {
                if (try find(it.bridge.host.ctx, it.id)) |box| {
                    const content = box.page.tree.nodes.items[box.id].geom.content;
                    return .{ .number = @round(@as(f64, if (axis == 0) content.w else content.h)) };
                }
            };
            const given = it.dom().getAttribute(it.id, if (axis == 0) "width" else "height") orelse "";
            return if (reflection.parseCount(given)) |n| members_mod.number(n) else getNatural(it);
        }
    };
}

fn isComplete(it: *Call) !Value {
    return members_mod.boolean(factsOf(it).is_complete);
}

fn currentSrc(it: *Call) !Value {
    return try it.string(factsOf(it).url);
}

fn decode(it: *Call) !Value {
    const facts = factsOf(it);
    const promise = try it.vm.heap.newPromise();
    const held: struct { Value } = .{.{ .promise = promise }};
    const record = it.vm.hold(&held);
    it.vm.holds = &record;
    defer it.vm.holds = record.outer;
    if (facts.is_complete) {
        try settle(it.bridge, promise, facts.size != null);
    } else {
        try it.bridge.main().decodes.append(it.bridge.allocator, .{ .node = it.id, .promise = promise });
    }
    return .{ .promise = promise };
}

fn settle(self: *Bridge, promise: *js_mod.value.JsPromise, is_decoded: bool) !void {
    const vm = &self.js.inner;
    if (is_decoded) return vm.settlePromise(promise, true, .undefined);
    const thrown = vm.thrown;
    const held: struct { Value, Value } = .{ thrown orelse .undefined, .{ .promise = promise } };
    const record = vm.hold(&held);
    vm.holds = &record;
    defer {
        vm.holds = record.outer;
        vm.thrown = thrown;
    }
    const failure = dom_exception.throw(self, "EncodingError", "The source image cannot be decoded.");
    if (failure != error.JsException) return failure;
    try vm.settlePromise(promise, false, vm.thrown.?);
}

/// Answers every `decode` of an image that has come, or that never will. It runs no script.
pub fn settleDecodes(self: *Bridge, node: NodeId, is_decoded: bool) !void {
    var i: usize = 0;
    while (i < self.decodes.items.len) {
        const known = self.decodes.items[i];
        if (known.node != node) {
            i += 1;
            continue;
        }
        try settle(self, known.promise, is_decoded);
        _ = self.decodes.orderedRemove(i);
    }
}

pub fn makeConstructor(self: *Bridge) !Value {
    const vm = &self.js.inner;
    const proto = try self.interfacePrototype(.HTMLImageElement);
    const constructor = try vm.heap.newNativeFn(constructor_name, construct, self);
    const held: struct { Value } = .{.{ .native_fn = constructor }};
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    try js_mod.install.constant(vm, try js_mod.install.statics(vm, constructor), "prototype", proto.asValue());
    return .{ .native_fn = constructor };
}

fn construct(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const self = host_fn_mod.bridgeFromCtx(ctx);
    const vm: *Vm = @ptrCast(@alignCast(vm_ptr));
    return make(self, vm, args) catch |err| return self.noteFailure(err);
}

fn make(self: *Bridge, vm: *Vm, args: []const Value) !Value {
    const new_target = js_mod.instances.takeNewTarget(vm);
    if (new_target == .undefined) return vm.throwJsError("TypeError", "Failed to construct 'Image': Please use the 'new' operator, this DOM object constructor cannot be called as a function.");
    const proto = try js_mod.instances.ownProto(vm, new_target) orelse try self.interfacePrototype(.HTMLImageElement);
    const held = .{proto};
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    var sides: [2]?u32 = .{ null, null };
    for (&sides, 0..) |*side, i| if (i < args.len and args[i] != .undefined) {
        side.* = @bitCast((Value{ .number = try vm.toNumber(args[i]) }).toInt32());
    };
    const id = try self.dom.createElement("img");
    inline for (.{ "width", "height" }, sides) |attribute, side| if (side) |n| {
        var buf: [10]u8 = undefined;
        try self.dom.setAttribute(id, attribute, reflection.countText(&buf, n));
    };
    const made = try self.wrapNode(id);
    made.object.proto = proto;
    return made;
}
