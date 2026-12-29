//! `alert`, `confirm` and `prompt`. The script waits until the host has an answer. Without a host that
//! asks somebody they return at once, as in Chrome when the user has turned dialogs off.

const js_mod = @import("js");
const Bridge = @import("../bridge.zig").Bridge;
const engine_dialogs = @import("../engine/dialogs.zig");
const members = @import("members.zig");

const Call = members.Call;
const Value = js_mod.Value;

const window: []const members.Member = &.{
    members.method("alert", 0, alert),
    members.method("confirm", 0, confirm),
    members.method("prompt", 0, prompt),
};

pub fn install(self: *Bridge) !void {
    try members.add(self, self.window_obj.?, .Window, window);
}

fn textOf(it: *Call, index: usize) ![]const u8 {
    if (index >= it.args.len or it.args[index] == .undefined) return "";
    const text = (try it.vm.toUsvString(it.args[index])).bytes;
    try it.vm.chargeBytes(text.len);
    return text;
}

fn ask(it: *Call, kind: engine_dialogs.Kind) !engine_dialogs.Answer {
    const message = try textOf(it, 0);
    const default = if (kind == .prompt) try textOf(it, 1) else "";
    return engine_dialogs.show(.of(it.bridge), .{ .kind = kind, .message = message, .default = default });
}

fn alert(it: *Call) !Value {
    const answer = try ask(it, .alert);
    answer.deinit(it.bridge.allocator);
    return .undefined;
}

fn confirm(it: *Call) !Value {
    const answer = try ask(it, .confirm);
    defer answer.deinit(it.bridge.allocator);
    return .{ .bool_val = answer.is_accepted };
}

fn prompt(it: *Call) !Value {
    const answer = try ask(it, .prompt);
    defer answer.deinit(it.bridge.allocator);
    if (!answer.is_accepted) return .null_val;
    const text = answer.text orelse "";
    try it.vm.chargeBytes(text.len);
    return .{ .string = try it.vm.heap.newString(text) };
}
