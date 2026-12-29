//! The members of events as values: how each kind is converted, what it is when nobody says it, and
//! what is wrong with a value that it cannot be.

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const cross_origin = @import("cross_origin.zig");
const data_transfer = @import("data_transfer.zig");
const event_object = @import("event_object.zig");
const form_data = @import("../fetch/form_data.zig");
const host_fn_mod = @import("host_fn.zig");
const interface_names = @import("interface_names.zig");
const members = @import("members.zig");
const plain_target = @import("plain_target.zig");
const shared = @import("shared.zig");
const web_storage = @import("web_storage.zig");

const Bridge = bridge_mod.Bridge;
const State = event_object.State;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

pub const Field = struct {
    name: []const u8,
    kind: Kind,
    /// The number that it is when nobody says it.
    usual: f64 = 0,
    is_required: bool = false,
    /// Has no accessor of its own.
    is_hidden: bool = false,
};

pub const Kind = enum {
    text,
    nullable_text,
    flag,
    long,
    ulong,
    short,
    ushort,
    double,
    /// A `double` that is shown without its fraction, except for pointers.
    coordinate,
    float,
    nullable_double,
    any,
    any_or_undefined,
    window,
    target,
    element,
    html_element,
    transfer,
    form_data,
    storage,
    promise,
    ports,

    pub fn typeName(self: Kind) []const u8 {
        return switch (self) {
            .window => "Window",
            .target => "EventTarget",
            .element => "Element",
            .html_element => "HTMLElement",
            .transfer => "DataTransfer",
            .form_data => "FormData",
            .storage => "Storage",
            .ports => "MessagePort",
            else => unreachable,
        };
    }
};

pub const Problem = enum {
    wrong_type,
    not_finite,
    no_sequence,

    pub fn text(self: Problem, allocator: std.mem.Allocator, kind: Kind) ![]u8 {
        return switch (self) {
            .wrong_type => try std.fmt.allocPrint(allocator, "Failed to convert value to '{s}'.", .{kind.typeName()}),
            .not_finite => try std.fmt.allocPrint(allocator, "The provided {s} value is non-finite.", .{if (kind == .float) "float" else "double"}),
            .no_sequence => try allocator.dupe(u8, "The provided value cannot be converted to a sequence."),
        };
    }
};

pub const Converted = union(enum) { value: Value, problem: Problem };

/// `given` as a value of this kind, which can run script. It is not undefined.
pub fn convert(self: *Bridge, kind: Kind, given: Value) anyerror!Converted {
    const vm = &self.js.inner;
    const wrong: Converted = .{ .problem = .wrong_type };
    return switch (kind) {
        .text => .{ .value = .{ .string = try vm.valueToString(given) } },
        .nullable_text => .{ .value = if (given == .null_val) .null_val else .{ .string = try vm.valueToString(given) } },
        .flag => .{ .value = members.boolean(given.isTruthy()) },
        .any, .any_or_undefined => .{ .value = given },
        .long, .ulong, .short, .ushort => .{ .value = whole(kind, (Value{ .number = try vm.toNumber(given) }).toInt32()) },
        .nullable_double => if (given == .null_val) .{ .value = given } else try real(vm, kind, given),
        .double, .coordinate, .float => try real(vm, kind, given),
        .window => if (given == .null_val or isWindow(self, given)) .{ .value = given } else wrong,
        .target => if (given == .null_val or isTarget(self, given)) .{ .value = given } else wrong,
        .element, .html_element => if (given == .null_val or isElement(self, kind, given)) .{ .value = given } else wrong,
        .transfer => if (given == .null_val or data_transfer.isTransfer(given)) .{ .value = given } else wrong,
        .storage => if (given == .null_val or web_storage.isArea(given)) .{ .value = given } else wrong,
        .form_data => if (form_data.getFormDataArray(given) != null) .{ .value = given } else wrong,
        .promise => .{ .value = if (given == .promise) given else try fulfilled(vm, given) },
        .ports => try portsOf(vm, given),
    };
}

fn whole(kind: Kind, n: i32) Value {
    return switch (kind) {
        .ulong => members.number(@as(u32, @bitCast(n))),
        .short => members.number(@as(i16, @truncate(n))),
        .ushort => members.number(@as(u16, @truncate(@as(u32, @bitCast(n))))),
        else => members.number(n),
    };
}

fn real(vm: *Vm, kind: Kind, given: Value) !Converted {
    const n = try vm.toNumber(given);
    if (!std.math.isFinite(n)) return .{ .problem = .not_finite };
    if (kind != .float) return .{ .value = .{ .number = n } };
    const short: f32 = @floatCast(n);
    return if (std.math.isFinite(short)) .{ .value = .{ .number = short } } else .{ .problem = .not_finite };
}

fn isWindow(self: *Bridge, given: Value) bool {
    return shared.ofWindow(self, given) != null or (given == .object and cross_origin.isView(given.object));
}

fn isTarget(self: *Bridge, given: Value) bool {
    return isWindow(self, given) or host_fn_mod.extractNodeId(given) != null or plain_target.listenersOf(given) != null;
}

fn isElement(self: *Bridge, kind: Kind, given: Value) bool {
    const node = self.dom.get(host_fn_mod.extractNodeId(given) orelse return false) orelse return false;
    return interface_names.isOf(node, if (kind == .element) .Element else .HTMLElement);
}

fn fulfilled(vm: *Vm, given: Value) !Value {
    const promise = try vm.heap.newPromise();
    try vm.settlePromise(promise, true, given);
    return .{ .promise = promise };
}

/// There are no ports yet, so a list of them is empty.
fn portsOf(vm: *Vm, given: Value) !Converted {
    if (!given.isObjectLike()) return .{ .problem = .no_sequence };
    const method = try vm.getProperty(given, .{ .symbol = vm.sym_iterator });
    if (!method.isCallable()) return .{ .problem = .no_sequence };
    const list = try vm.collectWith(given, method);
    if (list.items.items.len > 0) return .{ .problem = .wrong_type };
    list.frozen = true;
    list.extensible = false;
    return .{ .value = .{ .array = list } };
}

/// What a member is when nobody says it. Undefined stands for a text or a list that is empty.
pub fn usualOf(field: *const Field) Value {
    return switch (field.kind) {
        .text, .ports, .any_or_undefined => .undefined,
        .flag => members.boolean(false),
        .long, .ulong, .short, .ushort, .double, .coordinate, .float => .{ .number = field.usual },
        else => .null_val,
    };
}

pub fn put(vm: *Vm, state: *State, field: *const Field, val: Value) !void {
    if (std.mem.eql(u8, field.name, "relatedTarget")) {
        state.related = val;
        return;
    }
    if (val.strictEquals(usualOf(field)) or (field.kind == .text and val == .string and val.string.bytes.len == 0)) return state.forget(&.{field.name});
    try state.setField(vm, field.name, val);
}
