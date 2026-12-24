const js_mod = @import("js");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

pub fn jsonStringifyValue(vm: *Vm, val: Value) ![]const u8 {
    if (vm.global_env.get("JSON")) |json_val| {
        if (json_val == .object) {
            if (json_val.object.get("stringify")) |str_fn| {
                const res = try vm.callValue(str_fn, json_val, &.{val});
                if (res == .string) return res.string.bytes;
                if (res == .undefined) return "null";
                return (try vm.valueToString(res)).bytes;
            }
        }
    }
    return (try vm.valueToString(val)).bytes;
}

pub fn jsonParseValue(vm: *Vm, raw_json: []const u8) !Value {
    if (vm.global_env.get("JSON")) |json_val| {
        if (json_val == .object) {
            if (json_val.object.get("parse")) |parse_fn| {
                const js_str = try vm.heap.newString(raw_json);
                return try vm.callValue(parse_fn, json_val, &.{.{ .string = js_str }});
            }
        }
    }
    return .{ .string = try vm.heap.newString(raw_json) };
}
