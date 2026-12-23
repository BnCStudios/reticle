//! Messages of the DevTools pipe protocol: NUL-terminated JSON.

const std = @import("std");
const judge = @import("judge.zig");
const wire = @import("wire.zig");

pub const pinned_version = "158.0.8127.107";
pub const pinned_sha256 = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614";

const max_message = 64 * 1024 * 1024;

/// Accumulates pipe bytes and hands back complete messages.
pub const Splitter = struct {
    gpa: std.mem.Allocator,
    buf: std.ArrayList(u8) = .empty,
    start: usize = 0,
    scanned: usize = 0,

    pub fn deinit(self: *Splitter) void {
        self.buf.deinit(self.gpa);
        self.* = undefined;
    }

    pub fn push(self: *Splitter, bytes: []const u8) !void {
        if (self.start > 0) {
            const rest = self.buf.items.len - self.start;
            std.mem.copyForwards(u8, self.buf.items[0..rest], self.buf.items[self.start..]);
            self.buf.items.len = rest;
            self.scanned -= self.start;
            self.start = 0;
        }
        if (self.buf.items.len + bytes.len > max_message) return error.MessageTooLarge;
        try self.buf.appendSlice(self.gpa, bytes);
    }

    /// The slice is valid until the next `push`.
    pub fn next(self: *Splitter) ?[]const u8 {
        const end = std.mem.indexOfScalarPos(u8, self.buf.items, self.scanned, 0) orelse {
            self.scanned = self.buf.items.len;
            return null;
        };
        defer {
            self.start = end + 1;
            self.scanned = end + 1;
        }
        return self.buf.items[self.start..end];
    }
};

/// Accepts only the pinned build, e.g. `HeadlessChrome/158.0.8127.107`.
pub fn isPinned(product: []const u8) bool {
    const slash = std.mem.indexOfScalar(u8, product, '/') orelse return false;
    return std.mem.eql(u8, product[0..slash], "HeadlessChrome") and
        std.mem.eql(u8, product[slash + 1 ..], pinned_version);
}

pub fn field(value: std.json.Value, path: []const []const u8) ?std.json.Value {
    var cur = value;
    for (path) |name| {
        if (cur != .object) return null;
        cur = cur.object.get(name) orelse return null;
    }
    return cur;
}

pub fn string(value: std.json.Value, path: []const []const u8) ?[]const u8 {
    const v = field(value, path) orelse return null;
    return if (v == .string) v.string else null;
}

pub const Exception = struct {
    type: []const u8,
    message: []const u8,
    /// The exception carries a script stack frame.
    has_frame: bool,
    /// Handle of a thrown object, for asking the page about it.
    object_id: ?[]const u8 = null,
};

/// Reads the `exceptionDetails` member of a Runtime reply, if there is one.
pub fn exception(result: std.json.Value) ?Exception {
    const details = field(result, &.{"exceptionDetails"}) orelse return null;
    const text = string(details, &.{"text"}) orelse "";
    const thrown = field(details, &.{"exception"}) orelse return .{ .type = "(unknown)", .message = text, .has_frame = false };
    const description = string(thrown, &.{"description"}) orelse string(thrown, &.{"value"}) orelse text;
    const first_line = std.mem.indexOfScalar(u8, description, '\n') orelse description.len;
    const kind = string(thrown, &.{"className"}) orelse string(thrown, &.{"type"}) orelse "(unknown)";
    // V8 descriptions start with the error's own name; the type is kept apart.
    var message = description[0..first_line];
    if (std.mem.startsWith(u8, message, kind) and std.mem.startsWith(u8, message[kind.len..], ": ")) message = message[kind.len + 2 ..];
    return .{
        .type = kind,
        .message = message,
        .has_frame = std.mem.indexOf(u8, description, "\n    at ") != null,
        .object_id = string(thrown, &.{"objectId"}),
    };
}

pub const binding = "__test262_print";

/// What the events say about the page of the current file. A browser serves
/// many files in turn, so an event counts only if it names this page's
/// session, frame, document or script context.
pub const Page = struct {
    session: []const u8,
    frame: []const u8,
    /// Document that last finished loading in the frame.
    loaded: []const u8 = "",
    /// The frame's current script context; none while a page is replaced.
    context: ?i64 = null,
    prints: std.ArrayList([]const u8) = .empty,
    /// An async test has reported its result.
    finished: bool = false,
    module_url: []const u8 = "",
    module_rejected: bool = false,

    pub const Event = union(enum) { none, crashed, request: std.json.Value };

    /// `message` must stay allocated in `arena` as long as the page is used.
    pub fn accept(self: *Page, arena: std.mem.Allocator, message: std.json.Value) !Event {
        const method = string(message, &.{"method"}) orelse return .none;
        const params = field(message, &.{"params"}) orelse return .none;
        if (!std.mem.eql(u8, string(message, &.{"sessionId"}) orelse return .none, self.session)) return .none;

        if (std.mem.eql(u8, method, "Inspector.targetCrashed")) return .crashed;
        if (std.mem.eql(u8, method, "Fetch.requestPaused")) return .{ .request = params };
        if (std.mem.eql(u8, method, "Page.lifecycleEvent")) {
            const name = string(params, &.{"name"}) orelse return .none;
            if (std.mem.eql(u8, name, "load") and self.isFrame(params, &.{"frameId"})) self.loaded = string(params, &.{"loaderId"}) orelse "";
        } else if (std.mem.eql(u8, method, "Runtime.executionContextsCleared")) {
            self.context = null;
        } else if (std.mem.eql(u8, method, "Runtime.executionContextCreated")) {
            const is_default = field(params, &.{ "context", "auxData", "isDefault" }) orelse return .none;
            if (is_default == .bool and is_default.bool and self.isFrame(params, &.{ "context", "auxData", "frameId" })) {
                self.context = integer(params, &.{ "context", "id" });
            }
        } else if (std.mem.eql(u8, method, "Runtime.bindingCalled")) {
            if (!self.isContext(params) or !std.mem.eql(u8, string(params, &.{"name"}) orelse "", binding)) return .none;
            const text = string(params, &.{"payload"}) orelse "";
            const final = judge.isFinal(text);
            if (final) self.finished = true;
            if (self.prints.items.len < wire.max_prints or final) try self.prints.append(arena, try wire.clip(arena, text));
        } else if (std.mem.eql(u8, method, "Debugger.scriptFailedToParse")) {
            if (self.isContext(params) and std.mem.eql(u8, string(params, &.{"url"}) orelse "", self.module_url)) self.module_rejected = true;
        }
        return .none;
    }

    fn isFrame(self: *const Page, params: std.json.Value, path: []const []const u8) bool {
        return std.mem.eql(u8, string(params, path) orelse return false, self.frame);
    }

    fn isContext(self: *const Page, params: std.json.Value) bool {
        const current = self.context orelse return false;
        return integer(params, &.{"executionContextId"}) == current;
    }
};

fn integer(value: std.json.Value, path: []const []const u8) ?i64 {
    const v = field(value, path) orelse return null;
    return if (v == .integer) v.integer else null;
}
