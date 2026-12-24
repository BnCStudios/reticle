const std = @import("std");
const js_v2 = @import("js_v2");
const bridge_mod = @import("../bridge.zig");

const Value = js_v2.Value;
const Bridge = bridge_mod.Bridge;

pub fn parseJsonToJsValue(self: *Bridge, json_opt: ?[]const u8) !Value {
    const raw = json_opt orelse return .null_val;
    if (raw.len == 0 or std.mem.eql(u8, raw, "null")) return .null_val;
    const vm = &self.js.inner;
    if (vm.global_env.get("JSON")) |json_obj| {
        if (json_obj == .object) {
            if (json_obj.object.get("parse")) |parse_fn| {
                const s = try vm.heap.newString(raw);
                return vm.callValue(parse_fn, json_obj, &.{.{ .string = s }}) catch |err| switch (err) {
                    error.JsException => .null_val,
                    else => return err,
                };
            }
        }
    }
    return .null_val;
}

pub fn stringifyJsValueAlloc(self: *Bridge, val: Value) ![]u8 {
    if (val == .undefined or val == .null_val) return self.allocator.dupe(u8, "null");
    const vm = &self.js.inner;
    if (vm.global_env.get("JSON")) |json_obj| {
        if (json_obj == .object) {
            if (json_obj.object.get("stringify")) |str_fn| {
                const res = vm.callValue(str_fn, json_obj, &.{val}) catch |err| switch (err) {
                    error.JsException => return self.allocator.dupe(u8, "null"),
                    else => return err,
                };
                if (res == .string) return self.allocator.dupe(u8, res.string.bytes);
            }
        }
    }
    return self.allocator.dupe(u8, "null");
}
