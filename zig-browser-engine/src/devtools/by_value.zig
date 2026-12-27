//! Values as JSON, by the rules of the protocol and not those of `JSON.stringify`.

const std = @import("std");
const js_mod = @import("js");
const devtools_mod = @import("devtools");

const Writer = devtools_mod.json_rpc.JsonWriter;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

/// V8 stops here too.
pub const max_depth = 1000;
const max_bytes = 256 * 1024 * 1024;
/// What a property costs, in elements of the budget of a script.
const property_cost = 16;

pub const Error = error{ ReferenceChainTooLong, NoValue, AnswerTooLarge } || js_mod.Error;

/// Reads properties as script does, so a getter can do anything. No collection may be possible.
pub fn write(vm: *Vm, w: *Writer, val: Value) Error!void {
    std.debug.assert(vm.blind > 0);
    vm.resetInstructionCount();
    return writeAt(vm, w, val, max_depth);
}

fn writeAt(vm: *Vm, w: *Writer, val: Value, left: usize) Error!void {
    if (left == 0) return error.ReferenceChainTooLong;
    if (w.buf.items.len > max_bytes) return error.AnswerTooLarge;
    switch (val) {
        .undefined, .null_val => return w.nullVal(),
        .bool_val => |b| return w.boolean(b),
        .number => |n| {
            if (!std.math.isFinite(n)) return w.nullVal();
            return w.number(n);
        },
        .string => |s| {
            try vm.chargeElements(s.bytes.len / 8);
            return w.string(s.bytes);
        },
        .symbol, .bigint => return error.NoValue,
        .array => |list| {
            try w.byte('[');
            var i: usize = 0;
            // A getter can change the length.
            while (i < list.items.items.len) : (i += 1) {
                if (i > 0) try w.byte(',');
                try vm.chargeElements(property_cost);
                const item = list.at(i) orelse try vm.getProperty(val, .{ .number = @floatFromInt(i) });
                try writeAt(vm, w, item, left - 1);
            }
            return w.byte(']');
        },
        else => {},
    }
    try w.byte('{');
    var is_first = true;
    const keys = try vm.ownKeys(val);
    for (keys.items.items) |key| {
        if (key != .string) continue;
        try vm.chargeElements(property_cost);
        const own = try js_mod.objects.getOwnProperty(vm, val, key) orelse continue;
        if (!own.enumerable) continue;
        const item = try vm.getProperty(val, key);
        if (item == .undefined) continue;
        if (!is_first) try w.byte(',');
        is_first = false;
        try w.string(key.string.bytes);
        try w.byte(':');
        try writeAt(vm, w, item, left - 1);
    }
    return w.byte('}');
}
