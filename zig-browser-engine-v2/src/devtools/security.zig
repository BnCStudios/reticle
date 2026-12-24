const std = @import("std");
const devtools_v2 = @import("devtools_v2");

const json_rpc = devtools_v2.json_rpc;

pub fn handleSecurityGetViolations(engine: anytype, allocator: std.mem.Allocator, req_id: ?i64) ![]u8 {
    const st = engine.state;
    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"ssrfBlocks\":");
    try w.int(st.devtools.ssrf_blocks);
    try w.raw(",\"cspBlocks\":");
    try w.int(st.devtools.csp_blocks);
    try w.raw(",\"cspViolations\":[");
    if (st.csp) |*csp| {
        for (csp.violations.items, 0..) |v, idx| {
            if (idx > 0) try w.byte(',');
            try w.raw("{\"directive\":");
            try w.string(@tagName(v.directive));
            try w.raw(",\"blockedUri\":");
            try w.string(v.blocked_uri);
            try w.byte('}');
        }
    }
    try w.raw("]}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}
