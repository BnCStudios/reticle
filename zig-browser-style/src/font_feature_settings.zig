const std = @import("std");
const Tag = enum(u3) { cv02, cv03, cv04, cv11, ss02, zero, tnum };
pub const Settings = packed struct(u8) {
    mask: u7 = 0,
    tabular_explicitly_disabled: bool = false,
    pub fn isNormal(self: Settings) bool {
        return self.mask == 0;
    }
    /// CSS Fonts resolves these settings after font-variant. A low-level
    /// tnum value of 0 suppresses the high-level tabular request.
    pub fn withTabular(self: Settings, tabular: bool) Settings {
        var combined = self;
        if (tabular and !self.tabular_explicitly_disabled)
            combined.mask |= @as(u7, 1) << @backingInt(Tag.tnum);
        return combined;
    }
    pub fn write(self: Settings, out: *[7][4]u8) [][4]u8 {
        var n: usize = 0;
        inline for (std.enums.values(Tag)) |key| {
            if (self.mask & (@as(u7, 1) << @backingInt(key)) != 0) {
                out[n] = @tagName(key)[0..4].*;
                n += 1;
            }
        }
        return out[0..n];
    }
    pub fn parse(raw: []const u8) error{UnsupportedValue}!Settings {
        var rest = trim(raw);
        if (std.ascii.eqlIgnoreCase(rest, "normal")) return .{};
        var out: Settings = .{};
        var count: usize = 0;
        while (true) {
            if (count == 12 or rest.len < 6 or (rest[0] != '"' and rest[0] != '\'') or rest[5] != rest[0])
                return error.UnsupportedValue;
            const key = std.meta.stringToEnum(Tag, rest[1..5]) orelse return error.UnsupportedValue;
            const bit = @as(u7, 1) << @backingInt(key);
            const end = std.mem.indexOfScalarPos(u8, rest, 6, ',') orelse rest.len;
            const value = trim(rest[6..end]);
            if (value.len == 0 or std.ascii.eqlIgnoreCase(value, "on") or std.mem.eql(u8, value, "1")) {
                out.mask |= bit;
                if (key == .tnum) out.tabular_explicitly_disabled = false;
            } else if (std.ascii.eqlIgnoreCase(value, "off") or std.mem.eql(u8, value, "0")) {
                out.mask &= ~bit;
                if (key == .tnum) out.tabular_explicitly_disabled = true;
            } else return error.UnsupportedValue;
            count += 1;
            if (end == rest.len) return out;
            rest = trim(rest[end + 1 ..]);
        }
    }
};
fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, " \t\r\n\x0c");
}

test "known feature tags are case sensitive and the last toggle wins" {
    var slots: [7][4]u8 = undefined;
    const out = try Settings.parse("\"cv02\", 'cv11' on, 'cv02' off, \"ss02\" 1");
    try std.testing.expectEqualSlices([4]u8, &.{ "cv11".*, "ss02".* }, out.write(&slots));
    for ([_][]const u8{ "'rlig' 0", "'CV02'", "'cv02' 2", "'cv02',", "'a'" }) |bad|
        try std.testing.expectError(error.UnsupportedValue, Settings.parse(bad));
}
