const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const html_mod = @import("html");
const charset = @import("net").charset;
const dom_markup = @import("../dom_markup.zig");
const engine_mod = @import("../engine.zig");
const document_load_mod = @import("document_load.zig");
const security_mod = @import("../security.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const Type = dom_runtime_mod.documents.Type;

/// Starts incremental HTML ingestion using `html_mod.StreamParser`.
/// Call `stream.feed(chunk)` zero or more times, then `stream.finish()` to
/// commit the parsed DOM, run CSP/inline scripts, and fire lifecycle events.
/// Always call `defer stream.deinit()` so abandoned streams free cleanly.
pub fn beginStreamingNavigation(
    self: *BrowserEngine,
    url: []const u8,
    headers: security_mod.ResponseHeaders,
) !DocumentStream {
    const st = self.state;
    try self.checkUrlAllowed(url);

    for (headers.set_cookies) |sc| {
        _ = try st.cookies.setCookie(url, sc, st.epoch_s, true);
    }

    const u_dup = try st.allocator.dupe(u8, url);
    errdefer st.allocator.free(u_dup);
    const csp_dup: ?[]u8 = if (headers.content_security_policy) |c| try st.allocator.dupe(u8, c) else null;
    errdefer if (csp_dup) |c| st.allocator.free(c);

    const kind: Type = .ofContentType(headers.content_type);
    const parser: ?html_mod.StreamParser = if (kind == .html) try .init(st.allocator, .{ .scripting = !st.devtools.overrides.scripts_are_off }) else null;

    return .{
        .engine = self,
        .type = kind,
        .parser = parser,
        .url = u_dup,
        .csp_header = csp_dup,
        .encoding = headers.encoding,
    };
}

pub fn navigateHtmlStreamed(
    self: *BrowserEngine,
    url: []const u8,
    chunks: []const []const u8,
) !void {
    return self.navigateHtmlStreamedWithHeaders(url, chunks, .{});
}

pub fn navigateHtmlStreamedWithHeaders(
    self: *BrowserEngine,
    url: []const u8,
    chunks: []const []const u8,
    headers: security_mod.ResponseHeaders,
) !void {
    var stream = try self.beginStreamingNavigation(url, headers);
    defer stream.deinit();
    for (chunks) |chunk| {
        try stream.feed(chunk);
    }
    try stream.finish();
}

/// Incremental HTML document ingestion handle backed by `html_mod.StreamParser`.
pub const DocumentStream = struct {
    engine: *BrowserEngine,
    type: Type,
    /// Null for XML, which is only parsed when all of it is there.
    parser: ?html_mod.StreamParser,
    url: []u8,
    csp_header: ?[]u8 = null,
    encoding: charset.Encoding,
    raw_html: std.ArrayList(u8) = .empty,
    total_bytes: usize = 0,
    finished: bool = false,

    pub fn feed(self: *DocumentStream, chunk: []const u8) !void {
        if (self.finished) return error.StreamAlreadyFinished;
        if (self.parser) |*parser| {
            try parser.feed(chunk);
        } else if (chunk.len > self.engine.state.options.limits.dom.max_html_bytes -| self.total_bytes) return error.InputTooLarge;
        try self.raw_html.appendSlice(self.engine.state.allocator, chunk);
        self.total_bytes += chunk.len;
    }

    pub fn finish(self: *DocumentStream) !void {
        if (self.finished) return error.StreamAlreadyFinished;
        const st = self.engine.state;
        const alloc = st.allocator;

        var dom_transferred = false;
        var new_dom = try self.makeDom();
        errdefer if (!dom_transferred) new_dom.deinit();

        try st.history.ensureUnusedCapacity(alloc, 1);
        var in_history = false;
        const u_snap = try alloc.dupe(u8, self.url);
        errdefer if (!in_history) alloc.free(u_snap);
        const h_snap = try alloc.dupe(u8, self.raw_html.items);
        errdefer if (!in_history) alloc.free(h_snap);
        const csp_snap: ?[]u8 = if (self.csp_header) |c| try alloc.dupe(u8, c) else null;
        errdefer if (!in_history) if (csp_snap) |c| alloc.free(c);

        dom_transferred = true;
        if (self.type == .html) st.writers.keepSource(alloc, self.raw_html.items) catch |err| {
            new_dom.deinit();
            return err;
        };
        defer st.writers.dropSource(alloc);
        try self.engine.loadDocumentFromDom(self.url, new_dom, self.total_bytes, self.csp_header, self.encoding);

        if (st.history_index) |idx| {
            var trim_idx = idx + 1;
            while (trim_idx < st.history.items.len) : (trim_idx += 1) {
                st.history.items[trim_idx].deinit(alloc);
            }
            st.history.items.len = idx + 1;
        }
        if (st.history.items.len >= st.options.limits.max_history) {
            st.history.items[0].deinit(alloc);
            _ = st.history.orderedRemove(0);
        }

        st.history.appendAssumeCapacity(.{
            .url = u_snap,
            .html = h_snap,
            .csp_header = csp_snap,
            .type = self.type,
            .encoding = self.encoding,
            .doc_id = st.current_doc_id,
            .state_json = null,
        });
        in_history = true;
        st.history_index = st.history.items.len - 1;
        try st.bridge.refreshHistoryObject();
        try self.engine.flushPendingNavigation();
    }

    fn makeDom(self: *DocumentStream) !dom_runtime_mod.Dom {
        const st = self.engine.state;
        const limits = document_load_mod.limitsOf(st);
        if (self.parser) |*parser| {
            var parsed = try parser.finish();
            defer parsed.deinit();
            self.finished = true;
            return dom_markup.domFromParsedHtml(st.allocator, &parsed, limits);
        }
        self.finished = true;
        return .loadXml(st.allocator, self.raw_html.items, self.type, limits);
    }

    pub fn deinit(self: *DocumentStream) void {
        const alloc = self.engine.state.allocator;
        if (self.parser) |*parser| parser.deinit();
        self.raw_html.deinit(alloc);
        alloc.free(self.url);
        if (self.csp_header) |c| alloc.free(c);
        self.* = undefined;
    }
};
