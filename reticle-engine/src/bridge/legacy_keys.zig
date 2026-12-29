//! `keyCode` and `charCode` of the keyboard events of the browser, with the numbers that every
//! browser has for a keyboard of the USA.

const std = @import("std");

const names = std.StaticStringMap(u16).initComptime(.{
    .{ "Backspace", 8 },    .{ "Tab", 9 },      .{ "Clear", 12 },      .{ "Enter", 13 },       .{ "Shift", 16 },
    .{ "Control", 17 },     .{ "Alt", 18 },     .{ "Pause", 19 },      .{ "CapsLock", 20 },    .{ "Escape", 27 },
    .{ " ", 32 },           .{ "PageUp", 33 },  .{ "PageDown", 34 },   .{ "End", 35 },         .{ "Home", 36 },
    .{ "ArrowLeft", 37 },   .{ "ArrowUp", 38 }, .{ "ArrowRight", 39 }, .{ "ArrowDown", 40 },   .{ "PrintScreen", 44 },
    .{ "Insert", 45 },      .{ "Delete", 46 },  .{ "Meta", 91 },       .{ "ContextMenu", 93 }, .{ "NumLock", 144 },
    .{ "ScrollLock", 145 },
});

const signs = std.StaticStringMap(u16).initComptime(.{
    .{ ";", 186 },  .{ ":", 186 }, .{ "=", 187 }, .{ "+", 187 }, .{ ",", 188 }, .{ "<", 188 },  .{ "-", 189 }, .{ "_", 189 },
    .{ ".", 190 },  .{ ">", 190 }, .{ "/", 191 }, .{ "?", 191 }, .{ "`", 192 }, .{ "~", 192 },  .{ "[", 219 }, .{ "{", 219 },
    .{ "\\", 220 }, .{ "|", 220 }, .{ "]", 221 }, .{ "}", 221 }, .{ "'", 222 }, .{ "\"", 222 }, .{ "!", '1' }, .{ "@", '2' },
    .{ "#", '3' },  .{ "$", '4' }, .{ "%", '5' }, .{ "^", '6' }, .{ "&", '7' }, .{ "*", '8' },  .{ "(", '9' }, .{ ")", '0' },
});

pub fn codeOf(key: []const u8, code: []const u8) u16 {
    if (names.get(key)) |known| return known;
    if (code.len == 4 and std.mem.startsWith(u8, code, "Key")) return code[3];
    if (code.len == 6 and std.mem.startsWith(u8, code, "Digit")) return code[5];
    if (key.len == 1 and std.ascii.isAlphanumeric(key[0])) return std.ascii.toUpper(key[0]);
    if (signs.get(key)) |known| return known;
    if (key.len >= 2 and key[0] == 'F') if (std.fmt.parseInt(u8, key[1..], 10)) |n| {
        if (n >= 1 and n <= 24) return 111 + @as(u16, n);
    } else |_| {};
    return 0;
}

/// The character that a `keypress` is about.
pub fn characterOf(key: []const u8) u21 {
    if (std.mem.eql(u8, key, "Enter")) return 13;
    const len = std.unicode.utf8ByteSequenceLength(if (key.len > 0) key[0] else return 0) catch return 0;
    return if (len == key.len) std.unicode.utf8Decode(key) catch 0 else 0;
}

test "keys have the numbers of old" {
    try std.testing.expectEqual(65, codeOf("a", "KeyA"));
    try std.testing.expectEqual(65, codeOf("A", ""));
    try std.testing.expectEqual(49, codeOf("!", "Digit1"));
    try std.testing.expectEqual(191, codeOf("?", "Slash"));
    try std.testing.expectEqual(123, codeOf("F12", "F12"));
    try std.testing.expectEqual(0, codeOf("Fn", ""));
    try std.testing.expectEqual(0, codeOf("", ""));
    try std.testing.expectEqual(0xE4, characterOf("\u{E4}"));
    try std.testing.expectEqual(0, characterOf("Tab"));
}
