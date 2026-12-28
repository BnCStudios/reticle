//! The parser of a document that is still open: scripts write into its input at the place where they
//! are, and it stops behind each script, which runs before the rest is read. HTML, "dynamic markup
//! insertion".

const std = @import("std");
const changes_mod = @import("changes.zig");
const document = @import("document.zig");
const tokenizer = @import("tokenizer.zig");
const tree = @import("tree.zig");
const tree_builder = @import("tree_builder.zig");

const Error = document.Error;
const NodeId = document.NodeId;
const none = document.none;

pub const OpenParser = struct {
    allocator: std.mem.Allocator,
    doc: document.Document,
    builder: tree_builder.Builder,
    tok: tokenizer.Tokenizer,
    changes: changes_mod.Changes,
    /// What was read is before `start`, and makes room for what is written.
    buffer: []u8 = &.{},
    start: usize = 0,
    /// How much of the input is behind the place where scripts write.
    after: usize = 0,
    total_bytes: usize = 0,
    is_over: bool = false,

    /// `limits` also bound everything that is ever written.
    pub fn create(allocator: std.mem.Allocator, limits: document.Limits) Error!*OpenParser {
        const self = try allocator.create(OpenParser);
        errdefer allocator.destroy(self);
        self.* = .{
            .allocator = allocator,
            .doc = .{ .arena = .init(allocator) },
            .builder = .{ .doc = &self.doc, .limits = limits },
            .tok = undefined,
            .changes = .{ .allocator = allocator },
        };
        errdefer self.doc.deinit();
        self.tok = try .init(self.doc.arena.allocator(), "", limits.tokenizer);
        try self.doc.nodes.append(self.doc.arena.allocator(), .{ .kind = .document });
        return self;
    }

    pub fn destroy(self: *OpenParser) void {
        const allocator = self.allocator;
        self.changes.deinit();
        self.doc.deinit();
        allocator.free(self.buffer);
        allocator.destroy(self);
    }

    /// From now on `changes` has what is done to the document.
    pub fn follow(self: *OpenParser) void {
        self.doc.changes = &self.changes;
    }

    fn unread(self: *const OpenParser) []u8 {
        return self.buffer[self.start..];
    }

    /// How many bytes `write` moves beside those of `text`.
    pub fn costOfWriting(self: *const OpenParser, text: []const u8) usize {
        return if (text.len > self.start) 2 * self.buffer.len else self.unread().len - self.after;
    }

    /// Puts `text` where scripts write.
    pub fn write(self: *OpenParser, text: []const u8) Error!void {
        if (self.is_over) return;
        if (text.len > self.builder.limits.tokenizer.max_input_bytes - self.total_bytes) return error.InputTooLarge;
        if (text.len > self.start) {
            const old = self.unread();
            const grown = try self.allocator.alloc(u8, 2 * old.len + text.len + 256);
            const start = grown.len - old.len;
            @memcpy(grown[start..], old);
            self.allocator.free(self.buffer);
            self.buffer = grown;
            self.start = start;
        }
        self.total_bytes += text.len;
        const waiting = self.unread().len - self.after;
        const start = self.start - text.len;
        std.mem.copyForwards(u8, self.buffer[start..], self.buffer[self.start..][0..waiting]);
        @memcpy(self.buffer[start + waiting ..][0..text.len], text);
        self.start = start;
    }

    /// Makes the place behind what was read that where scripts write, for the script that runs next.
    /// Returns what `leaveScript` needs.
    pub fn enterScript(self: *OpenParser) usize {
        defer self.after = self.unread().len;
        return self.after;
    }

    pub fn leaveScript(self: *OpenParser, outer: usize) void {
        self.after = @min(outer, self.unread().len);
    }

    /// Reads on until the end of a `<script>` element and returns that, or null when there is no more
    /// input, either before the place where scripts write or at all. In the latter case the document
    /// is complete.
    pub fn next(self: *OpenParser, until: enum { written, end }) Error!?NodeId {
        if (self.is_over) return null;
        errdefer self.is_over = true;
        self.tok.input = self.unread();
        if (until == .written) self.tok.input.len -= self.after;
        self.tok.pos = 0;
        defer {
            self.start += self.tok.pos;
            self.tok.input = "";
            self.tok.pos = 0;
        }
        while (true) {
            const token = try self.tok.nextStreaming(until == .end) orelse try self.tok.nextPartial() orelse return null;
            const script = self.endedScript(token);
            const made = self.doc.nodes.items.len;
            try self.builder.processToken(token, &self.tok);
            if (token == .eof) {
                try tree.ensureDocumentSkeleton(&self.doc, &self.builder);
                self.is_over = true;
            }
            if (self.changes.is_broken) return error.OutOfMemory;
            if (self.is_over) return null;
            if (script != none) return script;
            if (token == .start_tag and token.start_tag.self_closing) {
                const last: NodeId = @intCast(self.doc.nodes.items.len - 1);
                if (last >= made and self.isScript(last) and self.builder.current() != last) return last;
            }
        }
    }

    fn endedScript(self: *OpenParser, token: tokenizer.Token) NodeId {
        if (token != .end_tag or !std.mem.eql(u8, token.end_tag, "script")) return none;
        const current = self.builder.current();
        return if (self.isScript(current)) current else none;
    }

    fn isScript(self: *const OpenParser, id: NodeId) bool {
        return self.doc.isElementInNs(id, .html, "script") or self.doc.isElementInNs(id, .svg, "script");
    }
};
