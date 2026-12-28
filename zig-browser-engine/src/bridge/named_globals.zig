//! Elements as global variables: HTML, "named access on the Window object". An object that the window
//! inherits from finds them when script asks, so everything else of that name comes first.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const frames = @import("frames.zig");
const node_lists = @import("node_lists.zig");
const owners = @import("owners.zig");

const Bridge = bridge_mod.Bridge;
const Dom = dom_runtime_mod.Dom;
const JsObject = js_mod.value.JsObject;
const NodeId = dom_runtime_mod.NodeId;
const Property = js_mod.value.Property;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const dom_names = dom_runtime_mod.names;
const internal = js_mod.internal;
const none = dom_runtime_mod.none;

const Found = union(enum) { nothing, one: NodeId, many };

const Named = struct {
    pub const names: internal.Names = .{ .get = get, .list = list };

    /// What was found last, while the document stays as it is.
    key: [32]u8 = undefined,
    key_len: u8 = 0,
    version: u64 = 0,
    found: Found = .nothing,
};

const Objects = internal.Slot(Named, "WindowProperties");

/// What the prototype of the window inherits from, before `above`.
pub fn create(bridge: *Bridge, above: *JsObject) !*JsObject {
    const vm = &bridge.js.inner;
    const made = (try Objects.create(vm, above, .{})).object;
    try js_mod.install.toStringTag(vm, made, "WindowProperties");
    return made;
}

pub fn isNamed(dom: *const Dom, id: NodeId, name: []const u8) bool {
    const n = dom.get(id).?;
    if (n.kind != .element or n.attrs.items.len == 0) return false;
    if (std.mem.eql(u8, dom.getAttribute(id, "id") orelse "", name)) return true;
    if (!dom_names.isHtml(n)) return false;
    for ([_][]const u8{ "embed", "form", "img", "object" }) |tag| {
        if (std.mem.eql(u8, n.tag, tag)) return std.mem.eql(u8, dom.getAttribute(id, "name") orelse "", name);
    }
    return false;
}

fn find(bridge: *Bridge, state: *Named, name: []const u8) !Found {
    const dom = bridge.dom;
    if (name.len == 0 or !dom.nodes.used_names.mayHave(name)) return .nothing;
    if (state.version == dom.generation and std.mem.eql(u8, state.key[0..state.key_len], name)) return state.found;
    var found: Found = .nothing;
    var steps: usize = 0;
    var cur = dom.root;
    while (cur != none) : (cur = node_lists.nextInTree(dom, dom.root, cur)) {
        steps += 1;
        if (!isNamed(dom, cur, name)) continue;
        if (found == .one) {
            found = .many;
            break;
        }
        found = .{ .one = cur };
    }
    if (name.len <= state.key.len) {
        @memcpy(state.key[0..name.len], name);
        state.key_len = @intCast(name.len);
        state.version = dom.generation;
        state.found = found;
    }
    try bridge.js.inner.chargeElements(16 * steps);
    return found;
}

fn get(vm: *Vm, obj: *const JsObject, key: []const u8) js_mod.Error!?Property {
    // An index means a frame.
    if (js_mod.objects.arrayIndex(key) != null) return null;
    const bridge = owners.bridgeOf(vm, obj);
    if (frames.named(bridge, key)) |frame| {
        if (obj.proto) |proto| if (try vm.find(proto, key) != null) return null;
        const window = frames.objectFor(bridge, frame) catch |err| return vm.mapNativeError(err);
        return .{ .key = key, .val = window, .writable = true, .enumerable = false, .configurable = true };
    }
    const found = find(bridge, Objects.of(.{ .object = @constCast(obj) }).?, key) catch |err| return vm.mapNativeError(err);
    if (found == .nothing) return null;
    // What this object inherits comes first. What the window has itself does so too, unless script asks
    // this object alone.
    if (obj.proto) |proto| if (try vm.find(proto, key) != null) return null;
    const val = switch (found) {
        .nothing => unreachable,
        .one => |id| bridge.wrapNode(id),
        .many => node_lists.globalsNamed(bridge, key),
    } catch |err| return vm.mapNativeError(err);
    return .{ .key = key, .val = val, .writable = true, .enumerable = false, .configurable = true };
}

/// They are not among the keys.
fn list(_: *Vm, _: *const JsObject, _: *js_mod.value.JsArray) js_mod.Error!void {}
