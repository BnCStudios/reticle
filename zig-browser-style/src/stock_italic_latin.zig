//! Explicit opt-in stock Inter italic proof for the pinned Linux profile.
//! No ambient face discovery, synthetic slant or fallback. The caller owns
//! same-origin font response policy, style resolution and byte lifetime.
const std = @import("std");
const metrics = @import("sfnt_metrics.zig");
const outline = @import("sfnt_outline.zig");
const identity = @import("sfnt_ascii_identity.zig");
const pair = @import("sfnt_pair_position.zig");
const advance = @import("ascii_advance_run.zig");
pub const sha256 = "c8c09e4bd08de7b901b4561f16ce9bb1ab3ffa420cfaef9f2a40286e14300e75";
const features = &[_][4]u8{ "cv02".*, "cv03".*, "cv04".*, "cv11".* };
pub const react_noto_sha256 = "5d7618dda819443fd07301c84adcee9fe8960c873ea5e5e1f0f59db384b78082";
pub const Profile = enum { inter, noto_sans };
pub const Error = error{ WrongReferenceFace, UnprovedItalicRun };
pub const Glyph = struct { glyph: u16, slot: advance.Slot };

pub const Face = struct {
    bytes: []const u8,
    metrics: metrics.Font,
    outlines: outline.OutlineFont,
    profile: Profile,

    pub fn init(bytes: []const u8) !Face {
        return initFor(.inter, bytes);
    }
    pub fn initFor(profile: Profile, bytes: []const u8) !Face {
        var found: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes, &found, .{});
        if (!std.mem.eql(u8, &std.fmt.bytesToHex(found, .lower), switch (profile) {
            .inter => sha256,
            .noto_sans => react_noto_sha256,
        })) return error.WrongReferenceFace;
        return .{ .bytes = bytes, .metrics = try metrics.Font.parse(bytes), .outlines = try outline.OutlineFont.parse(bytes), .profile = profile };
    }

    /// Same Latin shaping feature set and true glyph IDs, no generic
    /// punctuation/direction, no tracking and no ambient run selection.
    pub fn position(self: *const Face, px: u16, weight: u16, italic: bool, enabled: []const [4]u8, text: []const u8, out: []Glyph) !u32 {
        const shaping_dims = switch (self.profile) {
            .inter => px == 14 and std.mem.eql([4]u8, enabled, features),
            .noto_sans => px == 20 and enabled.len == 0,
        };
        if (!shaping_dims or weight != 400 or !italic or text.len == 0 or text.len > advance.limit or out.len != text.len) return error.UnprovedItalicRun;
        var latin = false;
        var base: [advance.limit]u16 = undefined;
        var chosen: [advance.limit]u16 = undefined;
        for (text, 0..) |b, i| {
            if (!std.ascii.isAlphabetic(b) and b != ' ' and b != '(' and b != ')') return error.UnprovedItalicRun;
            latin = latin or std.ascii.isAlphabetic(b);
            base[i] = self.metrics.glyphForCodepoint(b) orelse return error.UnprovedItalicRun;
        }
        if (!latin) return error.UnprovedItalicRun;
        switch (self.profile) {
            .inter => try identity.applyPinnedStockSingles(self.bytes, enabled, base[0..text.len], chosen[0..text.len]),
            .noto_sans => {
                try identity.verifyPinnedStockReference(self.bytes, base[0..text.len]);
                @memcpy(chosen[0..text.len], base[0..text.len]);
            },
        }
        const gpos = try pair.PairTable.fromPinnedStockMarkFree(self.bytes, chosen[0..text.len]);
        var steps: [advance.limit]advance.Step = undefined;
        var pens: [advance.limit]advance.Slot = undefined;
        for (chosen[0..text.len], 0..) |g, i| steps[i] = .{
            .hmtx_advance = self.metrics.advanceForGlyph(g) orelse return error.UnprovedItalicRun,
            .gpos_delta = if (i + 1 == text.len) 0 else try gpos.adjustment(g, chosen[i + 1]),
        };
        const width = try advance.positionLocalTracked(steps[0..text.len], self.metrics.units_per_em, px, 0, pens[0..text.len]);
        for (out, chosen[0..text.len], pens[0..text.len]) |*x, g, s| x.* = .{ .glyph = g, .slot = s };
        return width;
    }
};
