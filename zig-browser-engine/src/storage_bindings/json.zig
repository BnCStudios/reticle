const js_mod = @import("js");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

pub fn jsonStringifyValue(vm: *Vm, val: Value) ![]const u8 {
    const text = try js_mod.json.textOf(vm, val);
    return if (text == .string) text.string.bytes else "null";
}

pub fn jsonParseValue(vm: *Vm, raw_json: []const u8) !Value {
    return try js_mod.json.parseText(vm, try vm.heap.newString(raw_json));
}
