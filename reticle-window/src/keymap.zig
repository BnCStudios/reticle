//! The keys of Linux and macOS as the numbers that Windows has for them, which the rest of this package
//! uses. Pure, so every system can test all of it.
const keys = @import("keys.zig");
const vk = keys.vk;

/// A key of Linux: what the layout makes of it, and where it is on the keyboard. A Latin letter or digit
/// counts by its layout, as in Ctrl+C. Other characters count by their place, so that Ctrl+C is where it
/// was after a change to a Greek or Russian layout. Keyboards on the screen have places of their own, so a
/// character is never one of the keys that type none.
pub fn fromLinux(keysym: u32, code: u32) ?u8 {
    switch (keysym) {
        'a'...'z' => return @intCast(keysym - 'a' + 'A'),
        'A'...'Z', '0'...'9', ' ' => return @intCast(keysym),
        '+', '=' => return vk.plus,
        '-', '_' => return vk.minus,
        else => {},
    }
    if (named(keysym)) |key| return key;
    const place = fromPlace(code);
    // From here on there are keys that do something, or dead ones.
    if (keysym == 0 or (keysym >= 0xfd00 and keysym < 0x1000000)) return place;
    return switch (place orelse 0) {
        '0'...'9', 'A'...'Z', 0xba...0xc0, 0xdb...0xe2 => place,
        else => vk.character,
    };
}

fn named(keysym: u32) ?u8 {
    return switch (keysym) {
        0xfe20 => vk.tab,
        0xff08 => vk.backspace,
        0xff09 => vk.tab,
        0xff0d, 0xff8d => vk.enter,
        0xff1b => vk.escape,
        0xff50, 0xff95 => vk.home,
        0xff51, 0xff96 => vk.left,
        0xff52, 0xff97 => vk.up,
        0xff53, 0xff98 => vk.right,
        0xff54, 0xff99 => vk.down,
        0xff55, 0xff9a => vk.page_up,
        0xff56, 0xff9b => vk.page_down,
        0xff57, 0xff9c => vk.end,
        0xff63, 0xff9e => vk.insert,
        0xff67 => vk.menu,
        0xffb0...0xffb9 => @intCast(keysym - 0xffb0 + vk.numpad_0),
        0xffbe...0xffc9 => @intCast(keysym - 0xffbe + vk.f1),
        0xffe1, 0xffe2 => vk.shift,
        0xffe3, 0xffe4 => vk.control,
        0xffe5 => vk.caps_lock,
        0xffe7, 0xffe8 => vk.meta,
        0xffe9, 0xffea, 0xfe03 => vk.alt,
        0xffeb => vk.meta,
        0xffec => vk.right_meta,
        0xffff, 0xff9f => vk.delete,
        else => null,
    };
}

const places = blk: {
    var table: [256]u8 = @splat(0);
    table[1] = vk.escape;
    row(&table, 2, "1234567890");
    table[12] = vk.minus;
    table[13] = vk.plus;
    table[14] = vk.backspace;
    table[15] = vk.tab;
    row(&table, 16, "QWERTYUIOP");
    row(&table, 26, &.{ vk.bracket_left, vk.bracket_right, vk.enter, vk.control });
    row(&table, 30, "ASDFGHJKL");
    row(&table, 39, &.{ 0xba, 0xde, 0xc0, vk.shift, 0xdc });
    row(&table, 44, "ZXCVBNM");
    row(&table, 51, &.{ 0xbc, 0xbe, 0xbf, vk.shift, 0x6a, vk.alt, vk.space, vk.caps_lock });
    for (0..10) |i| table[59 + i] = vk.f1 + i;
    row(&table, 71, &.{ 0x67, 0x68, 0x69, vk.numpad_subtract, 0x64, 0x65, 0x66, vk.numpad_add, 0x61, 0x62, 0x63, 0x60, 0x6e });
    row(&table, 86, &.{ 0xe2, vk.f1 + 10, vk.f1 + 11 });
    row(&table, 96, &.{ vk.enter, vk.control, 0x6f });
    table[100] = vk.alt;
    row(&table, 102, &.{ vk.home, vk.up, vk.page_up, vk.left, vk.right, vk.end, vk.down, vk.page_down, vk.insert, vk.delete });
    row(&table, 125, &.{ vk.meta, vk.right_meta, vk.menu });
    row(&table, 158, &.{ vk.browser_back, vk.browser_forward });
    table[173] = vk.f5;
    break :blk table;
};

fn row(table: []u8, first: usize, values: []const u8) void {
    @memcpy(table[first..][0..values.len], values);
}

/// By the number of the key in Linux, as if the keyboard were an American one.
fn fromPlace(code: u32) ?u8 {
    if (code >= places.len or places[code] == 0) return null;
    return places[code];
}

const mac_places = blk: {
    var table: [128]u8 = @splat(0);
    row(&table, 0, "ASDFHGZXCV");
    row(&table, 11, "BQWERYT123465");
    row(&table, 24, &.{ vk.plus, '9', '7', vk.minus, '8', '0', vk.bracket_right, 'O', 'U', vk.bracket_left, 'I', 'P', vk.enter, 'L', 'J', 0xde, 'K', 0xba, 0xdc, 0xbc, 0xbf, 'N', 'M', 0xbe, vk.tab, vk.space, 0xc0, vk.backspace });
    row(&table, 53, &.{ vk.escape, vk.right_meta, vk.meta, vk.shift, vk.caps_lock, vk.alt, vk.control, vk.shift, vk.alt, vk.control });
    row(&table, 65, &.{0x6e});
    row(&table, 67, &.{0x6a});
    row(&table, 69, &.{vk.numpad_add});
    row(&table, 75, &.{ 0x6f, vk.enter });
    row(&table, 78, &.{vk.numpad_subtract});
    row(&table, 82, &.{ 0x60, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66, 0x67 });
    row(&table, 91, &.{ 0x68, 0x69 });
    row(&table, 96, &.{ vk.f5, vk.f1 + 5, vk.f1 + 6, vk.f3, vk.f1 + 7, vk.f1 + 8 });
    table[103] = vk.f1 + 10;
    table[109] = vk.f1 + 9;
    table[111] = vk.f1 + 11;
    row(&table, 115, &.{ vk.home, vk.page_up, vk.delete, vk.f1 + 3, vk.end, vk.f1 + 1, vk.page_down, vk.f1, vk.left, vk.right, vk.down, vk.up });
    break :blk table;
};

/// A key of macOS by its `keyCode`, which tells the place on the keyboard.
pub fn fromMac(code: u32) ?u8 {
    if (code >= mac_places.len or mac_places[code] == 0) return null;
    return mac_places[code];
}
