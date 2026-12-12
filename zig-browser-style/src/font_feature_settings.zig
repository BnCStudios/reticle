const std = @import("std");
const Tag = enum(u3) { cv02, cv03, cv04, cv11, ss02, zero, tnum };
pub const ReferenceTag = enum(u2) { calt, rlig, ss11 };
pub const Toggle = enum(u2) { omitted, off, on };
pub const Reference = packed struct(u8) {
    calt: Toggle = .omitted,
    rlig: Toggle = .omitted,
    ss11: Toggle = .omitted,
    reserved: u2 = 0,

    pub fn writeMentioned(self: Reference, out: *[3][4]u8) [][4]u8 {
        var n: usize = 0;
        inline for (std.enums.values(ReferenceTag)) |key| {
            if (@field(self, @tagName(key)) != .omitted) {
                out[n] = @tagName(key)[0..4].*;
                n += 1;
            }
        }
        return out[0..n];
    }
};
pub const Settings = packed struct(u16) {
    mask: u7 = 0,
    tabular_explicitly_disabled: bool = false,
    reference: Reference = .{},
    pub fn isNormal(self: Settings) bool {
        return self.mask == 0 and !self.hasReference();
    }
    pub fn hasReference(self: Settings) bool {
        return @as(u8, @bitCast(self.reference)) != 0;
    }
    /// CSS Fonts resolves these settings after font-variant. A low-level
    /// tnum value of 0 suppresses the high-level tabular request.
    pub fn withTabular(self: Settings, tabular: bool) Settings {
        var combined = self;
        if (tabular and !self.tabular_explicitly_disabled)
            combined.mask |= @as(u7, 1) << @backingInt(Tag.tnum);
        return combined;
    }
    /// The legacy positive feature interface does not consume reference toggles.
    /// Callers must reject hasReference() or execute the selected-face proof.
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
            const name = rest[1..5];
            const end = std.mem.indexOfScalarPos(u8, rest, 6, ',') orelse rest.len;
            const value = trim(rest[6..end]);
            const active = if (value.len == 0 or std.ascii.eqlIgnoreCase(value, "on") or std.mem.eql(u8, value, "1"))
                true
            else if (std.ascii.eqlIgnoreCase(value, "off") or std.mem.eql(u8, value, "0"))
                false
            else
                return error.UnsupportedValue;
            if (std.meta.stringToEnum(Tag, name)) |key| {
                const bit = @as(u7, 1) << @backingInt(key);
                if (active) out.mask |= bit else out.mask &= ~bit;
                if (key == .tnum) out.tabular_explicitly_disabled = !active;
            } else if (std.meta.stringToEnum(ReferenceTag, name)) |key| switch (key) {
                inline else => |tag| @field(out.reference, @tagName(tag)) = if (active) .on else .off,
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
    for ([_][]const u8{ "'CV02'", "'cv02' 2", "'cv02',", "'a'" }) |bad|
        try std.testing.expectError(error.UnsupportedValue, Settings.parse(bad));
}

test "explicitly disabling a normally-on feature is not omission" {
    const features = try Settings.parse("'calt', 'calt' off, 'rlig', 'ss11' 1");
    try std.testing.expect(!features.isNormal());
    try std.testing.expectEqual(Reference{ .calt = .off, .rlig = .on, .ss11 = .on }, features.reference);
    try std.testing.expectEqual(Reference{}, (try Settings.parse("normal")).reference);
    var tags: [3][4]u8 = undefined;
    try std.testing.expectEqualSlices([4]u8, &.{ "calt".*, "rlig".*, "ss11".* }, features.reference.writeMentioned(&tags));
    try std.testing.expectEqual(Reference{ .rlig = .off }, (try Settings.parse("'rlig' 0")).withTabular(true).reference);
}
