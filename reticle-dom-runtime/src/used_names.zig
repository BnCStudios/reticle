//! Which texts elements have had as their `id` or `name`. Script asks for a name that no element has
//! much more often than for another, and is told so without a walk through the document.

const std = @import("std");

pub const UsedNames = struct {
    const Bits = std.StaticBitSet(1 << 14);

    /// One bit for many texts, so a bit says only that there may have been one. None is taken back.
    bits: Bits = .empty,

    fn placeOf(text: []const u8) usize {
        return @as(u14, @truncate(std.hash.Wyhash.hash(0, text)));
    }

    /// To be called with every attribute that an element gets.
    pub fn note(self: *UsedNames, attribute: []const u8, text: []const u8) void {
        if (text.len == 0 or !(std.mem.eql(u8, attribute, "id") or std.mem.eql(u8, attribute, "name"))) return;
        self.bits.set(placeOf(text));
    }

    pub fn mayHave(self: *const UsedNames, text: []const u8) bool {
        return self.bits.isSet(placeOf(text));
    }
};
