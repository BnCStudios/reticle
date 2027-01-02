//! Methods and accessors of the document's interfaces. A list of `Member` says what an interface
//! has; `add` puts it on the prototype. What every native function of the document has to do is
//! done here once: finding the node behind `this`, counting the arguments, wording the errors.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const attribute_nodes = @import("attribute_nodes.zig");
const class_list = @import("class_list.zig");
const css_rules = @import("css_rules.zig");
const custom_elements = @import("custom_elements.zig");
const documents = @import("documents.zig");
const dom_exception = @import("dom_exception.zig");
const dom_rect = @import("dom_rect.zig");
const event_object = @import("event_object.zig");
const host_fn_mod = @import("host_fn.zig");
const interface_names = @import("interface_names.zig");
const intersection_observer = @import("intersection_observer.zig");
const media_list = @import("media_list.zig");
const mutation_observer = @import("mutation_observer.zig");
const node_lists = @import("node_lists.zig");
const owners = @import("owners.zig");
const range = @import("range.zig");
const resize_observer = @import("resize_observer.zig");
const selection = @import("selection.zig");
const shared = @import("shared.zig");
const sheet_lists = @import("sheet_lists.zig");
const strings_mod = @import("strings.zig");
const style_declaration = @import("style_declaration.zig");
const style_sheets = @import("style_sheets.zig");
const traversal = @import("traversal.zig");
const visual_viewport = @import("visual_viewport.zig");
const xml = @import("xml.zig");
const xml_http_request = @import("xml_http_request.zig");

const Dom = dom_runtime_mod.Dom;
const Node = dom_runtime_mod.Node;
const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const Bridge = bridge_mod.Bridge;
const Interface = interface_names.Interface;

pub const Fn = fn (*Call) anyerror!Value;

pub const Member = struct {
    name: []const u8,
    /// How many arguments the method needs, which is its `length`.
    length: u8 = 0,
    call: ?*const Fn = null,
    get: ?*const Fn = null,
    set: ?*const Fn = null,
    constant: ?u32 = null,
    /// Belongs to the constructor, so `this` can be anything.
    is_static: bool = false,
};

pub fn method(comptime name: []const u8, comptime length: u8, comptime call: Fn) Member {
    return .{ .name = name, .length = length, .call = call };
}

pub fn getter(comptime name: []const u8, comptime get: Fn) Member {
    return .{ .name = name, .get = get };
}

pub fn accessor(comptime name: []const u8, comptime get: Fn, comptime set: Fn) Member {
    return .{ .name = name, .get = get, .set = set };
}

pub fn constant(comptime name: []const u8, comptime val: u32) Member {
    return .{ .name = name, .constant = val };
}

pub const Place = struct {
    interface: Interface,
    name: []const u8,
    kind: enum { method, get, set } = .method,
    length: u8 = 0,
    is_static: bool = false,
};

/// One call of a member.
pub const Call = struct {
    vm: *Vm,
    bridge: *Bridge,
    this: Value,
    args: []const Value,
    place: *const Place,
    /// The node of `this`, if the interface is one of nodes.
    id: NodeId = dom_runtime_mod.none,

    pub fn arg(self: *const Call, i: usize) Value {
        return if (i < self.args.len) self.args[i] else .undefined;
    }

    pub fn dom(self: *const Call) *Dom {
        return self.bridge.dom;
    }

    /// The node of `this`. Creating nodes moves it.
    pub fn node(self: *const Call) *const Node {
        return self.bridge.dom.get(self.id).?;
    }

    /// An argument as text, which can run script.
    pub fn text(self: *const Call, i: usize) ![]const u8 {
        return (try self.vm.valueToString(self.arg(i))).bytes;
    }

    /// `text` where null stands for nothing.
    pub fn textOrEmpty(self: *const Call, i: usize) ![]const u8 {
        return if (self.arg(i) == .null_val) "" else try self.text(i);
    }

    /// An argument that is a text or none. An omitted one is none too.
    pub fn nullableText(self: *const Call, i: usize) ![]const u8 {
        return if (self.arg(i).isNullish()) "" else try self.text(i);
    }

    /// An argument as an `unsigned long`.
    pub fn index(self: *const Call, i: usize) !u32 {
        return @bitCast((Value{ .number = try self.vm.toNumber(self.arg(i)) }).toInt32());
    }

    pub fn nodeArg(self: *const Call, i: usize) !NodeId {
        return self.optionalNode(i) orelse self.wrongType(i, "Node");
    }

    pub fn elementArg(self: *const Call, i: usize) !NodeId {
        const id = self.optionalNode(i) orelse return self.wrongType(i, "Element");
        return if (self.dom().get(id).?.kind == .element) id else self.wrongType(i, "Element");
    }

    /// The node that is given for argument `i`, or null for anything else.
    pub fn optionalNode(self: *const Call, i: usize) ?NodeId {
        const id = host_fn_mod.extractNodeId(self.arg(i)) orelse return null;
        return if (self.dom().get(id) != null) id else null;
    }

    pub fn wrongType(self: *const Call, i: usize, interface: []const u8) anyerror {
        return self.fail("TypeError", "parameter {d} is not of type '{s}'.", .{ i + 1, interface });
    }

    /// Throws what Chrome throws from here: its messages start with the name of the member.
    pub fn fail(self: *const Call, name: []const u8, comptime format: []const u8, args: anytype) anyerror {
        const allocator = self.bridge.allocator;
        const interface = @tagName(self.place.interface);
        const reason = try std.fmt.allocPrint(allocator, format, args);
        defer allocator.free(reason);
        const message = switch (self.place.kind) {
            .method => try std.fmt.allocPrint(allocator, "Failed to execute '{s}' on '{s}': {s}", .{ self.place.name, interface, reason }),
            .get => try std.fmt.allocPrint(allocator, "Failed to read the '{s}' property from '{s}': {s}", .{ self.place.name, interface, reason }),
            .set => try std.fmt.allocPrint(allocator, "Failed to set the '{s}' property on '{s}': {s}", .{ self.place.name, interface, reason }),
        };
        defer allocator.free(message);
        if (std.mem.eql(u8, name, "TypeError")) return self.vm.throwJsError(name, message);
        return dom_exception.throw(self.bridge, name, message);
    }

    pub fn illegal(self: *const Call) anyerror {
        return self.vm.throwJsError("TypeError", "Illegal invocation");
    }

    /// The object of a node, or null for `none`.
    pub fn wrap(self: *const Call, id: NodeId) !Value {
        return try self.bridge.wrapNode(id);
    }

    fn isThis(self: *const Call, only: ?*JsObject) bool {
        return self.this == .object and self.this.object == only;
    }

    /// The object of `this`, which can carry state.
    pub fn object(self: *const Call) *JsObject {
        return self.this.object;
    }

    pub fn string(self: *const Call, bytes: []const u8) !Value {
        return .{ .string = try strings_mod.newCharged(self.vm, bytes) };
    }

    /// `string` for text that is short and often the same.
    pub fn shared(self: *const Call, bytes: []const u8) !Value {
        return .{ .string = try self.bridge.internString(bytes) };
    }
};

pub fn number(n: anytype) Value {
    return .{ .number = @floatFromInt(n) };
}

/// The node that an object of one stands for.
pub fn nodeOf(val: Value) NodeId {
    return host_fn_mod.extractNodeId(val).?;
}

/// What an iterable has, or null for anything else. Can run script.
pub fn sequence(vm: *Vm, val: Value) !?[]const Value {
    return (try vm.collectWith(val, try iteratorMethod(vm, val) orelse return null)).items.items;
}

/// What makes the iterator of an iterable, or null for anything else. Can run script.
pub fn iteratorMethod(vm: *Vm, val: Value) !?Value {
    if (!val.isObjectLike()) return null;
    const found = try vm.getProperty(val, .{ .symbol = vm.sym_iterator });
    return if (found.isNullish()) null else found;
}

pub fn boolean(b: bool) Value {
    return .{ .bool_val = b };
}

/// Whether objects of this interface stand for nodes of the document.
fn isOfNodes(interface: Interface) bool {
    return interface != .Attr and interface.is(.Node);
}

fn native(comptime func: Fn, comptime place: Place) js_mod.NativeFnPtr {
    return struct {
        const here = place;
        fn call(vm: *anyopaque, ctx: ?*anyopaque, this: Value, args: []const Value) anyerror!Value {
            var it: Call = .{ .vm = @ptrCast(@alignCast(vm)), .bridge = @ptrCast(@alignCast(ctx.?)), .this = this, .args = args, .place = &here };
            const on_attribute = place.interface == .Node and attribute_nodes.isAttribute(this);
            if (place.is_static) {
                // Nothing to check.
            } else if (comptime isOfNodes(place.interface)) {
                if (!on_attribute) try enter(&it);
            } else {
                if (!isOneOf(place.interface, &it)) return it.illegal();
                it.bridge = owners.windowOf(it.bridge, this);
            }
            if (place.length > 0 and args.len < place.length) return tooFew(&it);
            const generation = it.bridge.dom.generation;
            return finish(it.bridge, generation, if (on_attribute) onAttribute(place)(&it) else func(&it));
        }
    }.call;
}

/// Ends a native function that began when the document was at `generation`.
pub fn finish(bridge: *Bridge, generation: u64, result: anyerror!Value) anyerror!Value {
    if (bridge.dom.generation != generation) try documentChangedAtEnd(bridge, result catch .undefined);
    if (bridge.dom.text_events.items.len > 0) selection.tellLater(bridge) catch |err| return bridge.noteFailure(err);
    return result catch |err| bridge.noteFailure(err);
}

/// `documentChanged` for a native function that is done but for its result.
pub fn documentChangedAtEnd(bridge: *Bridge, result: Value) !void {
    try bridge.documentChanged(result);
    if (!bridge.dom.nodes.custom.isUnused()) try custom_elements.settle(bridge, result, .at_end);
}

/// What this member of `Node` does on an `Attr`.
fn onAttribute(comptime place: Place) Fn {
    if (place.interface != .Node) return unreachableMember;
    for (attribute_nodes.node) |member| if (std.mem.eql(u8, member.name, place.name)) return switch (place.kind) {
        .method => member.call.?.*,
        .get => member.get.?.*,
        .set => member.set.?.*,
    };
    @compileError("attribute_nodes.zig does not say what " ++ place.name ++ " does on an Attr");
}

fn unreachableMember(_: *Call) anyerror!Value {
    unreachable;
}

/// Whether `this` is an object of an interface that is not one of nodes. The members of the others
/// find out by themselves, as they convert nothing before.
fn isOneOf(comptime interface: Interface, it: *const Call) bool {
    const this = it.this;
    return switch (interface) {
        .Window => this.isNullish() or shared.ofWindow(it.bridge, this) != null,
        .Location => it.isThis(it.bridge.location_obj),
        .FontFaceSet => it.isThis(it.bridge.interfaces.fonts),
        .Crypto => it.isThis(it.bridge.interfaces.crypto),
        .CustomElementRegistry => it.isThis(it.bridge.elements.object),
        .Navigator => it.isThis(it.bridge.interfaces.navigator.object),
        .XMLHttpRequestEventTarget, .XMLHttpRequest, .XMLHttpRequestUpload => xml_http_request.isOf(this, interface),
        .Attr => attribute_nodes.isAttribute(this),
        .DOMImplementation => documents.isImplementation(this),
        .DOMParser => documents.isParser(this),
        .XMLSerializer => xml.isSerializer(this),
        .CSSStyleDeclaration => style_declaration.isStyle(this),
        .DOMTokenList => class_list.isList(this),
        .DOMRectReadOnly, .DOMRect => dom_rect.isRect(this),
        .DOMRectList => dom_rect.isList(this),
        .HTMLCollection, .HTMLOptionsCollection => node_lists.isCollection(this),
        .NamedNodeMap => attribute_nodes.isMap(this),
        .NodeList => node_lists.isNodeList(this),
        .StyleSheet, .CSSStyleSheet => style_sheets.isSheet(this),
        .StyleSheetList => sheet_lists.isList(this),
        .MediaList => media_list.isList(this),
        .CSSRuleList => css_rules.isList(this),
        .IntersectionObserver => intersection_observer.isObserver(this),
        .IntersectionObserverEntry => intersection_observer.isEntry(this),
        .ResizeObserver => resize_observer.isObserver(this),
        .ResizeObserverEntry => resize_observer.isEntry(this),
        .ResizeObserverSize => resize_observer.isSize(this),
        .VisualViewport => visual_viewport.isViewport(it.bridge, this),
        .MutationObserver => mutation_observer.isObserver(this),
        .MutationRecord => mutation_observer.isRecord(this),
        .AbstractRange => range.isRange(this) or range.isStatic(this),
        .Range => range.isRange(this),
        .StaticRange => range.isStatic(this),
        .Selection => selection.isSelection(this),
        .TreeWalker => traversal.isWalker(this),
        .NodeIterator => traversal.isIterator(this),
        else => if (comptime interface.is(.Event)) event_object.isOf(this, interface) else if (interface.is(.CSSRule)) css_rules.isRule(this, interface) else true,
    };
}

noinline fn enter(it: *Call) anyerror!void {
    const id = host_fn_mod.extractNodeId(it.this) orelse return it.illegal();
    const node = it.bridge.dom.get(id) orelse return it.illegal();
    if (!interface_names.isOf(node, it.place.interface)) return it.illegal();
    it.id = id;
    it.bridge = it.bridge.at(id);
}

noinline fn tooFew(it: *const Call) anyerror {
    const needed = it.place.length;
    return it.fail("TypeError", "{d} argument{s} required, but only {d} present.", .{ needed, if (needed == 1) "" else "s", it.args.len });
}

/// Puts `list` on an object itself, where script can neither replace nor delete it.
pub fn addOwn(bridge: *Bridge, object: *JsObject, comptime interface: Interface, comptime list: []const Member) !void {
    try add(bridge, object, interface, list);
    const alloc = bridge.js.inner.heap.alloc();
    for (list) |member| _ = try object.defineProperty(alloc, member.name, .{ .has_configurable = true, .has_writable = member.call != null });
}

/// Puts `list` on the prototype of `interface`.
pub fn add(bridge: *Bridge, proto: *JsObject, comptime interface: Interface, comptime list: []const Member) !void {
    const vm = &bridge.js.inner;
    const heap = &vm.heap;
    const alloc = heap.alloc();
    try proto.props.ensureUnusedCapacity(alloc, list.len);
    inline for (list) |member| {
        if (member.constant) |val| {
            _ = try proto.defineProperty(alloc, member.name, .{ .has_value = true, .val = number(val), .has_enumerable = true, .enumerable = true });
        } else if (member.call) |call| {
            const place = comptime Place{ .interface = interface, .name = member.name, .length = member.length, .is_static = member.is_static };
            const func = try heap.newBuiltin(member.name, native(call.*, place), bridge, member.length);
            try proto.set(alloc, member.name, .{ .native_fn = func });
        } else {
            const read = try heap.newBuiltin("get " ++ member.name, native(member.get.?.*, .{ .interface = interface, .name = member.name, .kind = .get }), bridge, 0);
            const write: Value = if (member.set) |set|
                .{ .native_fn = try heap.newBuiltin("set " ++ member.name, native(set.*, .{ .interface = interface, .name = member.name, .kind = .set }), bridge, 1) }
            else
                .undefined;
            _ = try proto.defineProperty(alloc, member.name, .{
                .has_get = true,
                .getter = .{ .native_fn = read },
                .has_set = true,
                .setter = write,
                .has_enumerable = true,
                .enumerable = true,
                .has_configurable = true,
                .configurable = true,
            });
        }
    }
}
