const std = @import("std");
const input_types = @import("input_types.zig");

const KeyInput = input_types.KeyInput;

/// Name of the pressed key for logs. Anything that could be typed text becomes "character",
/// because it may be part of a password.
pub fn loggedKeyName(in: KeyInput) []const u8 {
    if (in.text.len > 0 and !std.ascii.isControl(in.text[0])) return "character";
    const named = [_][]const u8{
        "Enter",   "Tab",   "Escape", "Backspace",   "Delete",   "Insert",     "Home",
        "End",     "Shift", "PageUp", "PageDown",    "ArrowUp",  "ArrowDown",  "ArrowLeft",
        "Control", "Alt",   "Meta",   "ContextMenu", "CapsLock", "ArrowRight", "Unidentified",
        "F1",      "F2",    "F3",     "F4",          "F5",       "F6",         "F7",
        "F8",      "F9",    "F10",    "F11",         "F12",
    };
    for (named) |name| {
        if (std.mem.eql(u8, in.key, name)) return name;
    }
    return "character";
}

const letter_codes: [26][4]u8 = blk: {
    var out: [26][4]u8 = undefined;
    for (&out, 0..) |*c, i| c.* = .{ 'K', 'e', 'y', 'A' + @as(u8, @intCast(i)) };
    break :blk out;
};

const digit_codes: [10][6]u8 = blk: {
    var out: [10][6]u8 = undefined;
    for (&out, 0..) |*c, i| c.* = .{ 'D', 'i', 'g', 'i', 't', '0' + @as(u8, @intCast(i)) };
    break :blk out;
};

/// Physical key `code` for a key value on a US layout; empty when there is no such key.
pub fn codeForKey(key: []const u8) []const u8 {
    for ([_][]const u8{ "Tab", "Enter", "Escape", "Backspace", "Delete" }) |name| {
        if (std.mem.eql(u8, key, name)) return name;
    }
    if (key.len != 1) return "";
    const c = key[0];
    if (std.ascii.isAlphabetic(c)) return &letter_codes[std.ascii.toUpper(c) - 'A'];
    if (std.ascii.isDigit(c)) return &digit_codes[c - '0'];
    return switch (c) {
        ' ' => "Space",
        ')' => &digit_codes[0],
        '!' => &digit_codes[1],
        '@' => &digit_codes[2],
        '#' => &digit_codes[3],
        '$' => &digit_codes[4],
        '%' => &digit_codes[5],
        '^' => &digit_codes[6],
        '&' => &digit_codes[7],
        '*' => &digit_codes[8],
        '(' => &digit_codes[9],
        '-', '_' => "Minus",
        '=', '+' => "Equal",
        '[', '{' => "BracketLeft",
        ']', '}' => "BracketRight",
        '\\', '|' => "Backslash",
        ';', ':' => "Semicolon",
        '\'', '"' => "Quote",
        '`', '~' => "Backquote",
        ',', '<' => "Comma",
        '.', '>' => "Period",
        '/', '?' => "Slash",
        else => "",
    };
}

fn needsShift(key: []const u8) bool {
    if (key.len != 1) return false;
    return std.ascii.isUpper(key[0]) or std.mem.indexOfScalar(u8, "~!@#$%^&*()_+{}|:\"<>?", key[0]) != null;
}

/// Builds the keydown for one named key ("Enter", "Tab", "Space", "Backspace", "Delete"), one
/// printable character, or the select-all chord "Control+A" or "Meta+A".
pub fn keyDownFor(key: []const u8) ?KeyInput {
    if (std.mem.eql(u8, key, "Backspace")) return .{ .kind = .key_down, .key = "Backspace", .code = "Backspace" };
    if (std.mem.eql(u8, key, "Delete")) return .{ .kind = .key_down, .key = "Delete", .code = "Delete" };
    if (std.ascii.eqlIgnoreCase(key, "Control+A")) return .{ .kind = .key_down, .key = "a", .code = "KeyA", .modifiers = .{ .ctrl = true } };
    if (std.ascii.eqlIgnoreCase(key, "Meta+A")) return .{ .kind = .key_down, .key = "a", .code = "KeyA", .modifiers = .{ .meta = true } };
    if (std.mem.eql(u8, key, "Tab")) return .{ .kind = .key_down, .key = "Tab", .code = "Tab" };
    if (std.mem.eql(u8, key, "Escape")) return .{ .kind = .key_down, .key = "Escape", .code = "Escape" };
    if (std.mem.eql(u8, key, "Enter")) return .{ .kind = .key_down, .key = "Enter", .code = "Enter", .text = "\r" };
    if (std.mem.eql(u8, key, "Space")) return .{ .kind = .key_down, .key = " ", .code = "Space", .text = " " };
    if (key.len == 0) return null;
    const len = std.unicode.utf8ByteSequenceLength(key[0]) catch return null;
    if (len != key.len or !std.unicode.utf8ValidateSlice(key)) return null;
    if (key.len == 1 and std.ascii.isControl(key[0])) return null;
    return .{
        .kind = .key_down,
        .key = key,
        .code = codeForKey(key),
        .text = key,
        .modifiers = .{ .shift = needsShift(key) },
    };
}
