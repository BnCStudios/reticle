const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");

const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;

pub fn parseJsonToJsValue(self: *Bridge, json_opt: ?[]const u8) !Value {
    const raw = json_opt orelse return .null_val;
    if (raw.len == 0 or std.mem.eql(u8, raw, "null")) return .null_val;
    const vm = &self.js.inner;
    return js_mod.json.parseText(vm, try vm.heap.newString(raw)) catch |err| switch (err) {
        error.JsException => .null_val,
        else => return err,
    };
}

pub fn stringifyJsValueAlloc(self: *Bridge, val: Value) ![]u8 {
    if (val == .undefined or val == .null_val) return self.allocator.dupe(u8, "null");
    const text = js_mod.json.textOf(&self.js.inner, val) catch |err| switch (err) {
        error.JsException => .undefined,
        else => return err,
    };
    return self.allocator.dupe(u8, if (text == .string) text.string.bytes else "null");
}
