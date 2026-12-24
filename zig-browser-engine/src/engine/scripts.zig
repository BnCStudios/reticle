const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const engine_mod = @import("../engine.zig");
const security_mod = @import("../security.zig");

const BrowserEngine = engine_mod.BrowserEngine;

pub const max_scripts_per_page: usize = 128;

pub fn executeInlineScripts(self: *BrowserEngine) !void {
    const st = self.state;
    const scripts = try st.dom.getElementsByTagName(st.allocator, "script");
    defer st.allocator.free(scripts);

    defer if (st.csp) |*csp| {
        csp.position = std.math.maxInt(u32);
    };
    var executed: usize = 0;
    for (scripts) |sid| {
        if (st.csp) |*csp| csp.position = sid;
        if (executed >= max_scripts_per_page) break;
        if (st.dom.getAttribute(sid, "type")) |t| {
            const trimmed = std.mem.trim(u8, t, " \t\r\n");
            if (trimmed.len > 0 and
                !std.ascii.eqlIgnoreCase(trimmed, "text/javascript") and
                !std.ascii.eqlIgnoreCase(trimmed, "application/javascript") and
                !std.ascii.eqlIgnoreCase(trimmed, "module"))
            {
                continue;
            }
        }
        const nonce = st.dom.getAttribute(sid, "nonce");
        if (st.dom.getAttribute(sid, "src")) |raw_src| {
            const resolved = try security_mod.resolveUrlAlloc(st.allocator, st.current_url, raw_src);
            defer st.allocator.free(resolved);
            if (!(try self.checkCsp(.script_src_elem, resolved, nonce, null))) {
                st.console.push(.err, "csp blocked external script") catch {};
                continue;
            }
            // External script tags without inline content are skipped unless preloaded.
            const inline_code = try st.dom.getTextContent(st.allocator, sid);
            defer st.allocator.free(inline_code);
            if (std.mem.trim(u8, inline_code, " \t\r\n").len == 0) continue;
        }
        const code = try st.dom.getTextContent(st.allocator, sid);
        defer st.allocator.free(code);
        if (std.mem.trim(u8, code, " \t\r\n").len == 0) continue;

        if (!(try self.checkCsp(.script_src_elem, null, nonce, code))) {
            st.console.push(.err, "csp blocked inline script") catch {};
            continue;
        }

        _ = runScript(self, code) catch |err| try self.noteScriptFailure("script", err);
        executed += 1;
        // While the policies after this script are not in force yet.
        try self.decideStyles();
    }
}

/// Logs why page code that has no caller to report to stopped. Running out of memory is returned.
pub fn noteScriptFailure(self: *BrowserEngine, source: []const u8, err: anyerror) !void {
    if (err == error.OutOfMemory) return error.OutOfMemory;
    const st = self.state;
    const message = try std.fmt.allocPrint(st.allocator, "{s} error: {s}", .{ source, @errorName(err) });
    defer st.allocator.free(message);
    try st.console.push(.err, message);
}

/// Runs a script, then any navigation it asked for. The result is `undefined` when that
/// replaced the document, because the value's heap went with it.
pub fn evalJs(self: *BrowserEngine, source: []const u8) !js_mod.Value {
    try self.fireTextEvents();
    const doc_id = self.state.current_doc_id;
    const result = runScript(self, source);
    if (result) |_| try self.fireTextEvents() else |_| {}
    try self.flushPendingNavigation();
    const val = try result;
    return if (self.state.current_doc_id == doc_id) val else .undefined;
}

fn runScript(self: *BrowserEngine, source: []const u8) !js_mod.Value {
    const st = self.state;
    try st.bridge.syncWrappersToDom();
    try st.devtools.trace.record(st.epoch_s, st.timers.now_ms, .script, "eval", st.current_url);
    const rewritten = try bridge_mod.rewriteDocumentCookieSourceAlloc(st.allocator, source);
    defer if (rewritten) |buf| st.allocator.free(buf);
    const exec_source = rewritten orelse source;
    st.js.resetInstructionCount();
    const val = try st.js.eval(exec_source);
    try st.js.drainMicrotasks();
    try st.bridge.syncWrappersToDom();
    return val;
}
