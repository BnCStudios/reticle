const std = @import("std");
const devtools_mod = @import("devtools");
const agent_mod = @import("../agent.zig");

const json_rpc = devtools_mod.json_rpc;
const input = devtools_mod.input;

pub fn inputResponse(allocator: std.mem.Allocator, req_id: ?i64, result: anyerror!input.Outcome) ![]u8 {
    _ = result catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err));
    };
    return json_rpc.formatResponse(allocator, req_id, "{}");
}

pub fn handleAgentAct(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const request = switch (agent_mod.parseAct(params, engine.state.devtools.first_node)) {
        .ok => |r| r,
        .invalid => |msg| return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, msg),
    };
    const result = agent_mod.act(engine, request) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err));
    };
    switch (result) {
        .refused => |reason| return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, reason.message()),
        .performed => |outcome| {
            var w = json_rpc.JsonWriter.init(allocator);
            defer w.deinit();
            try w.raw("{\"performed\":true,\"clicked\":");
            try w.boolean(outcome.clicked);
            try w.raw(",\"textInserted\":");
            try w.boolean(outcome.text_inserted);
            try w.raw(",\"defaultPrevented\":");
            try w.boolean(outcome.default_prevented);
            try w.raw(",\"navigated\":");
            try w.boolean(outcome.navigated);
            try w.raw(",\"submitted\":");
            try w.boolean(outcome.submitted);
            try w.raw(",\"typedCharacters\":");
            try w.int(outcome.typed_characters);
            try w.byte('}');
            return json_rpc.formatResponse(allocator, req_id, w.buf.items);
        },
    }
}
