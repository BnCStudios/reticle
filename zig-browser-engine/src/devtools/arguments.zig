//! `Runtime.CallArgument`: the values that a client passes to a function.

const std = @import("std");
const js_mod = @import("js");
const Bridge = @import("../bridge.zig").Bridge;
const by_value = @import("by_value.zig");
const contexts = @import("contexts.zig");
const Request = @import("request.zig").Request;

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

/// Runs no script. Returns why it cannot be done, if a client asked for something that is not there.
pub fn read(it: Request, bridge: *Bridge, out: *std.ArrayList(Value)) !?[]const u8 {
    const params = it.params orelse return null;
    const given = switch (params.get("arguments") orelse return null) {
        .array => |list| list.items,
        else => return "arguments: an array is required",
    };
    const vm = &it.engine.state.js.inner;
    try out.ensureTotalCapacityPrecise(it.allocator, given.len);
    for (given) |one| {
        const fields = switch (one) {
            .object => |fields| fields,
            else => return "arguments: every one has to be an object",
        };
        out.appendAssumeCapacity(if (fields.get("objectId")) |id| found: {
            if (id != .string) return "Invalid remote object id";
            switch (it.engine.state.devtools.findRemoteObject(id.string)) {
                .value => |val| {
                    // As in Chrome, nothing goes from one world to another.
                    if (contexts.ofValue(vm, val)) |own| if (own.world != bridge.world) return "Argument should belong to the same JavaScript world as target object";
                    break :found val;
                },
                .missing => |why| return why,
            }
        } else if (fields.get("unserializableValue")) |text|
            (if (text == .string) try unserializable(vm, text.string) else null) orelse return "Couldn't parse value object in call argument"
        else if (fields.get("value")) |json|
            try fromJson(vm, json, by_value.max_depth)
        else
            .undefined);
    }
    return null;
}

fn unserializable(vm: *Vm, text: []const u8) !?Value {
    for ([_]struct { []const u8, f64 }{
        .{ "NaN", std.math.nan(f64) },
        .{ "Infinity", std.math.inf(f64) },
        .{ "-Infinity", -std.math.inf(f64) },
        .{ "-0", -0.0 },
    }) |known| if (std.mem.eql(u8, text, known[0])) return .{ .number = known[1] };
    if (text.len < 2 or text[text.len - 1] != 'n') return null;
    const big = js_mod.bigint.parseString(vm.heap.alloc(), vm.backing, text[0 .. text.len - 1], vm.heap.limits.max_bigint_limbs) catch |err| {
        return if (err == error.OutOfMemory) error.OutOfMemory else null;
    };
    return .{ .bigint = big };
}

fn fromJson(vm: *Vm, json: std.json.Value, left: usize) !Value {
    if (left == 0) return error.ReferenceChainTooLong;
    switch (json) {
        .null => return .null_val,
        .bool => |b| return .{ .bool_val = b },
        .integer => |i| return .{ .number = @floatFromInt(i) },
        .float => |f| return .{ .number = f },
        .number_string => |digits| return .{ .number = std.fmt.parseFloat(f64, digits) catch std.math.nan(f64) },
        .string => |s| return .{ .string = try vm.heap.newString(s) },
        .array => |list| {
            const made = try vm.heap.newArray();
            for (list.items) |item| try made.items.append(vm.heap.alloc(), try fromJson(vm, item, left - 1));
            return .{ .array = made };
        },
        .object => |fields| {
            const made = try vm.heap.newObject(vm.realm.object_proto);
            var each = fields.iterator();
            while (each.next()) |field| try made.set(vm.heap.alloc(), field.key_ptr.*, try fromJson(vm, field.value_ptr.*, left - 1));
            return .{ .object = made };
        },
    }
}
