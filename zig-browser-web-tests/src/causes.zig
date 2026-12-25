//! What stops tests that Chrome passes, counted. A cause is a message without
//! what differs from test to test. One that says only that some value or
//! picture is wrong names the directory as well.

const std = @import("std");
const results = @import("results.zig");
const urls = @import("urls.zig");

const Record = results.Record;

pub const Cause = struct {
    text: []const u8,
    /// Files that Chrome does better in and where this cause appears.
    files: usize = 0,
    /// Files where it is the first cause, so that sums make sense.
    first_in: usize = 0,
    /// Subtests, or whole files without subtests.
    lost: usize = 0,
    /// The shortest URL.
    example: []const u8,
    /// To count a file once.
    last_url: []const u8 = "",
};

pub const Causes = struct {
    arena: std.mem.Allocator,
    map: std.StringArrayHashMapUnmanaged(Cause) = .empty,

    pub fn add(self: *Causes, url: []const u8, text: []const u8, lost: usize, is_first: bool) !void {
        const entry = try self.map.getOrPut(self.arena, text);
        if (!entry.found_existing) entry.value_ptr.* = .{ .text = text, .example = url };
        const cause = entry.value_ptr;
        cause.lost += lost;
        if (is_first) cause.first_in += 1;
        if (!std.mem.eql(u8, cause.last_url, url)) {
            cause.files += 1;
            cause.last_url = url;
        }
        if (url.len < cause.example.len) cause.example = url;
    }

    /// Most files first.
    pub fn ranked(self: *Causes) ![]const Cause {
        const out = try self.arena.dupe(Cause, self.map.values());
        std.mem.sort(Cause, out, {}, struct {
            fn before(_: void, a: Cause, b: Cause) bool {
                if (a.files != b.files) return a.files > b.files;
                if (a.lost != b.lost) return a.lost > b.lost;
                return std.mem.lessThan(u8, a.text, b.text);
            }
        }.before);
        return out;
    }
};

/// Why a whole file gave less than it should.
pub fn ofRecord(arena: std.mem.Allocator, record: Record) ![]const u8 {
    if (record.uncaught) |message| if (record.outcome != .crash) return ofMessage(arena, record.url, message);
    if (std.mem.cutPrefix(u8, record.reason, "uncaught: ")) |message| return ofMessage(arena, record.url, message);
    if (std.mem.cutPrefix(u8, record.reason, "harness error: ")) |message| return ofMessage(arena, record.url, message);
    if (record.kind == .reftest and (std.mem.indexOf(u8, record.reason, "differs from /") != null or std.mem.indexOf(u8, record.reason, "looks like /") != null)) {
        return inDirectory(arena, "wrong picture", record.url);
    }
    if (record.outcome == .crash) return std.fmt.allocPrint(arena, "crash: {s}", .{record.reason});
    if (record.outcome == .timeout) return std.fmt.allocPrint(arena, "timeout: {s}", .{record.reason});
    return if (record.reason.len == 0) "subtest missing" else record.reason;
}

/// Kept as they are up to the first quoted text or number, or not at all.
const telling = [_][]const u8{
    " is not a function",       " is not defined",   "Cannot read properties of", "Cannot set properties of",
    "is not a constructor",     "is not iterable",   "is not an object",          "SyntaxError",
    "InstructionLimitExceeded", "CallDepthExceeded", "OutOfMemory",               "not supported",
    "not implemented",          "is not a class",    "Maximum call stack",
};

/// The cause in one message of a script or a subtest.
pub fn ofMessage(arena: std.mem.Allocator, url: []const u8, message: []const u8) ![]const u8 {
    var text = message;
    for ([_][]const u8{ "promise_test: Unhandled rejection with value: object \"", "Unhandled rejection: ", "Uncaught " }) |start| {
        text = std.mem.cutPrefix(u8, text, start) orelse text;
    }
    if (std.mem.startsWith(u8, text, "assert_")) return ofAssertion(arena, url, text);
    if (tells(text)) return withoutClass(text);
    return if (text.len == 0) "no message" else withoutValues(arena, text);
}

fn tells(text: []const u8) bool {
    for (telling) |phrase| if (std.mem.indexOf(u8, text, phrase) != null) return true;
    return false;
}

/// Some messages name the class of the error and some do not.
fn withoutClass(text: []const u8) []const u8 {
    const end = std.mem.indexOf(u8, text, "Error: ") orelse return std.mem.trimEnd(u8, text, "\" ");
    for (text[0..end]) |c| if (!std.ascii.isAlphabetic(c)) return text;
    return std.mem.trimEnd(u8, text[end + "Error: ".len ..], "\" ");
}

fn ofAssertion(arena: std.mem.Allocator, url: []const u8, text: []const u8) ![]const u8 {
    const end = std.mem.indexOfAny(u8, text, ": ") orelse text.len;
    const name = text[0..end];
    const rest = std.mem.trimStart(u8, text[end..], ": ");
    // Upstream's helpers for style tests begin with this check.
    if (std.mem.indexOf(u8, rest, " is a supported property")) |at| {
        return std.fmt.allocPrint(arena, "{s} is not a supported property", .{rest[0..at]});
    }
    if (std.mem.indexOf(u8, rest, " doesn't seem to be supported in the computed style")) |at| {
        return std.fmt.allocPrint(arena, "{s} is not in the computed style", .{rest[0..at]});
    }
    // An exception of another kind carries the engine's own message.
    if (std.mem.indexOf(u8, rest, " threw object \"")) |start| {
        const thrown = rest[start + " threw object \"".len ..];
        const whole = thrown[0 .. std.mem.indexOf(u8, thrown, "\" that is not a DOMException") orelse thrown.len];
        if (tells(whole)) return withoutClass(whole);
    }
    const what: []const u8 = if (std.mem.indexOf(u8, rest, "did not throw") != null)
        "did not throw"
    else if (std.mem.indexOf(u8, rest, "got (undefined)") != null or std.mem.endsWith(u8, rest, "got undefined"))
        "got undefined"
    else if (std.mem.indexOf(u8, rest, "got null") != null or std.mem.indexOf(u8, rest, "got (object) null") != null)
        "got null"
    else if (std.mem.indexOf(u8, rest, "but got \"\"") != null)
        "got the empty string"
    else
        "another value";
    return inDirectory(arena, try std.fmt.allocPrint(arena, "{s}: {s}", .{ name, what }), url);
}

fn inDirectory(arena: std.mem.Allocator, text: []const u8, url: []const u8) ![]const u8 {
    const path = urls.split(url).path;
    const end = std.mem.lastIndexOfScalar(u8, path, '/') orelse return text;
    return std.fmt.allocPrint(arena, "{s} in {s}", .{ text, path[@min(1, end)..end] });
}

/// `N` for a number, `".."` for quoted text.
fn withoutValues(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        if (c == '"') {
            const end = std.mem.indexOfScalarPos(u8, text, i + 1, '"') orelse text.len - 1;
            try out.appendSlice(arena, "\"..\"");
            i = end + 1;
        } else if (std.ascii.isDigit(c) and (i == 0 or !std.ascii.isAlphanumeric(text[i - 1]))) {
            while (i < text.len and (std.ascii.isDigit(text[i]) or text[i] == '.')) i += 1;
            try out.append(arena, 'N');
        } else {
            try out.append(arena, c);
            i += 1;
        }
    }
    return out.items;
}
