const std = @import("std");
const Origin = @import("dom_runtime").EventOrigin;

/// Takes the place of a clipboard where the program around has none. A person and an agent do not
/// see each other's.
pub const OwnClipboard = struct {
    texts: std.EnumArray(Origin, []u8) = .initFill(&.{}),

    pub fn deinit(self: *OwnClipboard, allocator: std.mem.Allocator) void {
        for (self.texts.values) |text| allocator.free(text);
    }

    pub fn read(self: *const OwnClipboard, allocator: std.mem.Allocator, origin: Origin) !?[]u8 {
        const text = self.texts.get(origin);
        return if (text.len > 0) try allocator.dupe(u8, text) else null;
    }

    pub fn write(self: *OwnClipboard, allocator: std.mem.Allocator, text: []const u8, origin: Origin) !void {
        const copy = try allocator.dupe(u8, text);
        allocator.free(self.texts.get(origin));
        self.texts.set(origin, copy);
    }
};
