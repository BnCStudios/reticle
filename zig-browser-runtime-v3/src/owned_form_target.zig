//! A deliberately narrow HTML GET submission: one text field, followed by
//! the activated submitter if named. No URL resolution, network I/O or DOM
//! borrowing. The caller supplies a trusted, exact target independently of
//! the form, and must keep the transport bound to the original loopback peer.
const std = @import("std");

pub const max_target = 512;
pub const max_value = 256;
pub const max_name = 64;

pub const Pair = struct {
    name: []const u8,
    value: []const u8,
};

pub const Origin = enum { same_loopback };

pub const Error = error{
    FormValueMissing,
    InvalidFormValue,
    InvalidFormName,
    InvalidFormAction,
    FormTargetLimit,
    UnlistedFormTarget,
};

pub const Target = struct {
    origin: Origin = .same_loopback,
    bytes: [max_target]u8 = @splat(0),
    len: usize = 0,
    action_len: usize = 0,

    pub fn slice(self: *const Target) []const u8 {
        return self.bytes[0..self.len];
    }

    pub fn action(self: *const Target) []const u8 {
        return self.bytes[0..self.action_len];
    }

    fn append(self: *Target, data: []const u8) Error!void {
        if (data.len > self.bytes.len - self.len) return error.FormTargetLimit;
        @memcpy(self.bytes[self.len..][0..data.len], data);
        self.len += data.len;
    }

    // URL Standard application/x-www-form-urlencoded percent-encode set.
    // Encode the UTF-8 bytes, not scalar values. In particular, '~' escapes.
    fn component(self: *Target, data: []const u8) Error!void {
        const hex = "0123456789ABCDEF";
        for (data) |byte| {
            if (plain(byte)) {
                try self.append(&.{byte});
            } else if (byte == ' ') {
                try self.append("+");
            } else {
                try self.append(&.{ '%', hex[byte >> 4], hex[byte & 15] });
            }
        }
    }

    fn entry(self: *Target, pair: Pair) Error!void {
        try self.component(pair.name);
        try self.append("=");
        try self.component(pair.value);
    }
};

fn plain(byte: u8) bool {
    return switch (byte) {
        'a'...'z', 'A'...'Z', '0'...'9', '*', '-', '.', '_' => true,
        else => false,
    };
}

// Require a literal origin-relative path. No authority, dot segments,
// escapes, existing query or fragment are in this submission profile.
fn checkAction(path: []const u8) Error!void {
    if (path.len == 0 or path[0] != '/') return error.InvalidFormAction;
    if (path.len > max_target) return error.FormTargetLimit;
    var start: usize = 1;
    while (start < path.len) {
        var end = start;
        while (end < path.len and path[end] != '/') : (end += 1) {
            if (!plain(path[end]) or path[end] == '*') return error.InvalidFormAction;
        }
        const segment = path[start..end];
        if (segment.len == 0 or std.mem.eql(u8, segment, ".") or std.mem.eql(u8, segment, ".."))
            return error.InvalidFormAction;
        start = end + 1;
    }
}

fn checkPair(pair: Pair) Error!void {
    if (pair.name.len == 0 or pair.name.len > max_name) return error.InvalidFormName;
    for (pair.name) |byte| {
        if (!plain(byte)) return error.InvalidFormName;
    }
    if (pair.value.len > max_value or !std.unicode.utf8ValidateSlice(pair.value))
        return error.InvalidFormValue;
    for (pair.value) |byte| {
        if (byte == 0 or byte == '\r' or byte == '\n') return error.InvalidFormValue;
    }
}

/// The caller determines which controls are successful and their document
/// order; only field-then-button is supported. No partial result on failure.
pub fn authorize(
    action_path: []const u8,
    field: Pair,
    required: bool,
    submitter: ?Pair,
    allowed_exact_target: []const u8,
) Error!Target {
    try checkAction(action_path);
    try checkPair(field);
    if (required and field.value.len == 0) return error.FormValueMissing;
    var target: Target = .{ .action_len = action_path.len };
    try target.append(action_path);
    try target.append("?");
    try target.entry(field);
    if (submitter) |button| {
        if (button.name.len != 0) {
            try checkPair(button);
            try target.append("&");
            try target.entry(button);
        }
    }
    if (!std.mem.eql(u8, target.slice(), allowed_exact_target)) return error.UnlistedFormTarget;
    return target;
}

const testing = std.testing;

test "GET text and activated button encode UTF-8, plus and separators in order" {
    const expected = "/results?q=caf%C3%A9+%26+tea%2B%3F&go=search+now";
    const target = try authorize("/results", .{ .name = "q", .value = "café & tea+?" }, true, .{ .name = "go", .value = "search now" }, expected);
    try testing.expectEqualStrings(expected, target.slice());
    try testing.expectEqualStrings("/results", target.action());
    try testing.expectEqual(Origin.same_loopback, target.origin);
}

test "GET encode set differs from URL path and query escaping" {
    const value = "AZaz09*-._ ~%/=#!'()\t🌲";
    const expected = "/?q=AZaz09*-._+%7E%25%2F%3D%23%21%27%28%29%09%F0%9F%8C%B2";
    const target = try authorize("/", .{ .name = "q", .value = value }, true, null, expected);
    try testing.expectEqualStrings(expected, target.slice());
}

test "required text is not trimmed; optional empty text and unnamed submitter" {
    const empty: Pair = .{ .name = "q", .value = "" };
    try testing.expectError(error.FormValueMissing, authorize("/", empty, true, null, "/?q="));
    const omitted = try authorize("/", empty, false, .{ .name = "", .value = "Search" }, "/?q=");
    try testing.expectEqualStrings("/?q=", omitted.slice());
    const spaces = try authorize("/", .{ .name = "q", .value = "  " }, true, null, "/?q=++");
    try testing.expectEqualStrings("/?q=++", spaces.slice());
}

test "named button with an empty value preserves duplicate keys and document order" {
    const target = try authorize("/a/b/", .{ .name = "q", .value = "one" }, true, .{ .name = "q", .value = "" }, "/a/b/?q=one&q=");
    try testing.expectEqualStrings("/a/b/?q=one&q=", target.slice());
}

test "allowlist requires exact path, case, encoding, order and byte length" {
    const field: Pair = .{ .name = "q", .value = "a +" };
    const button: Pair = .{ .name = "go", .value = "y" };
    for ([_][]const u8{
        "/?q=a+%2B",                      "/?q=a+%2B&go=y&extra", "/?q=a+%2b&go=y",
        "/?q=a%20%2B&go=y",               "/?go=y&q=a+%2B",       "/x?q=a+%2B&go=y",
        "http://localhost/?q=a+%2B&go=y",
    }) |expected| {
        try testing.expectError(error.UnlistedFormTarget, authorize("/", field, true, button, expected));
    }
}

test "action is a literal origin-relative path only" {
    const field: Pair = .{ .name = "q", .value = "1" };
    for ([_][]const u8{
        "",      "results", "//host", "https://host", "/a//b", "/.",   "/a/../b",
        "/%2f",  "/a\\b",   "/a?b",   "/a#b",         "/a:b",  "/a b",
        "/é",
        "/\r\n",
    }) |path| {
        try testing.expectError(error.InvalidFormAction, authorize(path, field, true, null, ""));
    }
}

test "invalid names and non-single-line or malformed values fail closed" {
    const field: Pair = .{ .name = "q", .value = "ok" };
    const long_name: [max_name + 1]u8 = @splat('x');
    const long_value: [max_value + 1]u8 = @splat('x');
    for ([_][]const u8{ "", "a&b", "a=b", "a+b", "a b", &long_name }) |name| {
        const bad: Pair = .{ .name = name, .value = "v" };
        try testing.expectError(error.InvalidFormName, authorize("/", bad, false, null, ""));
        if (name.len != 0) try testing.expectError(error.InvalidFormName, authorize("/", field, true, bad, ""));
    }
    for ([_][]const u8{ "\x00", "a\rb", "a\nb", "\xff", "\xc0\xaf", "\xed\xa0\x80", &long_value }) |value| {
        const bad: Pair = .{ .name = "v", .value = value };
        try testing.expectError(error.InvalidFormValue, authorize("/", bad, false, null, ""));
        try testing.expectError(error.InvalidFormValue, authorize("/", field, true, bad, ""));
    }
}

test "exact target budget succeeds; single-byte and percent-escape overflow fail" {
    const text: [max_value]u8 = @splat('x');
    const padding: [250]u8 = @splat('y');
    const plus: [170]u8 = @splat('+');
    const field: Pair = .{ .name = "q", .value = &text };
    const expected = "/?q=" ++ text ++ "&b=" ++ padding[0..249].*;
    const target = try authorize("/", field, true, .{ .name = "b", .value = padding[0..249] }, expected[0..]);
    try testing.expectEqual(@as(usize, max_target), target.slice().len);
    try testing.expectError(error.FormTargetLimit, authorize("/", field, true, .{ .name = "b", .value = &padding }, ""));
    try testing.expectError(error.FormTargetLimit, authorize("/", .{ .name = "q", .value = &plus }, true, null, ""));
}

test "authorized result owns path and query independently of both input buffers" {
    var path = "/results".*;
    var value = "yes".*;
    const target = try authorize(&path, .{ .name = "q", .value = &value }, true, null, "/results?q=yes");
    @memset(&path, 'x');
    @memset(&value, 'n');
    try testing.expectEqualStrings("/results", target.action());
    try testing.expectEqualStrings("/results?q=yes", target.slice());
}
