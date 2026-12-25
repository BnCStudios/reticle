//! What a font file calls itself: family names, weight and slant.

const std = @import("std");
const ttf = @import("ttf.zig");

pub const Description = struct {
    /// The family, and the wider family that a font may name besides it.
    names: [2]Name = @splat(.{}),
    weight: u16 = 400,
    italic: bool = false,

    pub fn isPlain(self: *const Description) bool {
        return !self.italic and self.weight >= 400 and self.weight <= 500;
    }

    pub fn named(self: *const Description, family: []const u8) bool {
        for (&self.names) |*name| if (name.len > 0 and std.ascii.eqlIgnoreCase(name.text(), family)) return true;
        return false;
    }
};

pub const Name = struct {
    bytes: [max_name]u8 = undefined,
    len: u8 = 0,

    pub fn text(self: *const Name) []const u8 {
        return self.bytes[0..self.len];
    }
};

const max_name = 64;
const max_records = 512;

/// The tables that a description comes from; a font may lack any of them.
pub const Tables = struct {
    os2: ?[]const u8 = null,
    head: ?[]const u8 = null,
    name: ?[]const u8 = null,

    pub fn of(font: ttf.Font) Tables {
        return .{ .os2 = font.lookupTable("OS/2".*), .head = font.lookupTable("head".*), .name = font.lookupTable("name".*) };
    }
};

pub fn describe(tables: Tables) Description {
    var self: Description = .{};
    if (tables.os2) |os2| {
        const weight = ttf.readU16(os2, 4) catch 400;
        if (weight >= 1 and weight <= 1000) self.weight = weight;
        self.italic = (ttf.readU16(os2, 62) catch 0) & 0x201 != 0;
    } else if (tables.head) |head| {
        const style = ttf.readU16(head, 44) catch 0;
        if (style & 1 != 0) self.weight = 700;
        self.italic = style & 2 != 0;
    }
    if (tables.name) |names| {
        self.names[0] = familyName(names, 1) catch .{};
        self.names[1] = familyName(names, 16) catch .{};
    }
    return self;
}

/// The English name if there is one, else the first readable one.
fn familyName(table: []const u8, id: u16) ttf.Error!Name {
    const strings = try ttf.readU16(table, 4);
    var found: Name = .{};
    for (0..@min(try ttf.readU16(table, 2), max_records)) |i| {
        const record = 6 + i * 12;
        if (try ttf.readU16(table, record + 6) != id) continue;
        const platform = try ttf.readU16(table, record);
        const english = platform == 3 and try ttf.readU16(table, record + 4) == 0x409;
        if (found.len > 0 and !english) continue;
        const start = @as(usize, strings) + try ttf.readU16(table, record + 10);
        const end = start + try ttf.readU16(table, record + 8);
        if (end > table.len) continue;
        const name = decode(table[start..end], platform != 1) orelse continue;
        found = name;
        if (english) break;
    }
    return found;
}

fn decode(bytes: []const u8, wide: bool) ?Name {
    var name: Name = .{};
    if (!wide) {
        if (bytes.len == 0 or bytes.len > max_name) return null;
        for (bytes) |b| if (!std.ascii.isPrint(b)) return null;
        @memcpy(name.bytes[0..bytes.len], bytes);
        name.len = @intCast(bytes.len);
        return name;
    }
    var i: usize = 0;
    while (i + 2 <= bytes.len) : (i += 2) {
        const unit = std.mem.readInt(u16, bytes[i..][0..2], .big);
        if (std.unicode.isSurrogateCodepoint(unit)) return null;
        if (@as(usize, name.len) + 3 > max_name) return null;
        name.len += std.unicode.utf8Encode(unit, name.bytes[name.len..]) catch return null;
    }
    return if (name.len == 0) null else name;
}
