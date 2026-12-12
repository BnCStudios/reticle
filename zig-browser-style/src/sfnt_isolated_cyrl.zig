//! Strict proof over the active Cyrl OpenType topology for one complete,
//! mark-free source glyph in the pinned upright local Noto face.
//! This does not implement substitutions, kerning, Bidi, joining or fallback.
const std = @import("std");

pub fn verify(comptime R: type, font: []const u8, glyph: u16) R.Err!void {
    if (glyph == 0) return error.UnsupportedIdentityTable;
    const gdef = try R.table(font, "GDEF");
    const version = try R.big(gdef, 0);
    if (version != 0x00010000 and version != 0x00010002 and version != 0x00010003)
        return error.UnsupportedIdentityTable;
    const class = (try R.covering(try R.off(gdef, 4), glyph, true)) orelse
        return error.UnsupportedIdentityTable;
    if (class != 1) return error.UnsupportedIdentityTable;
    try script(R, try R.table(font, "GSUB"), glyph, false);
    try script(R, try R.table(font, "GPOS"), glyph, true);
}

fn oneOf(x: []const u8, cases: []const []const u8) bool {
    for (cases) |c| if (std.mem.eql(u8, x, c)) return true;
    return false;
}

fn script(comptime R: type, data: []const u8, glyph: u16, positioning: bool) R.Err!void {
    switch (try R.big(data, 0)) {
        0x00010000 => {},
        0x00010001 => if (try R.big(data, 10) != 0) return error.UnsupportedIdentityTable,
        else => return error.UnsupportedIdentityTable,
    }
    const scripts = try R.off(data, 4);
    const features = try R.off(data, 6);
    const lookups = try R.off(data, 8);
    const cyrl = for (0..try R.len(scripts, 0, 6)) |i| {
        const at = 2 + i * 6;
        if (std.mem.eql(u8, try R.tag(scripts, at), "cyrl"))
            break try R.off(scripts, at + 4);
    } else return error.UnsupportedIdentityTable;
    const langs = try R.len(cyrl, 2, 6);
    if (langs > 8) return error.UnsupportedIdentityTable;
    const feature_count = try R.len(features, 0, 6);
    const lookup_count = try R.len(lookups, 0, 2);
    var seen: [128]bool = @splat(false);
    if (lookup_count > seen.len or feature_count > 128) return error.UnsupportedIdentityTable;
    for (0..langs + 1) |i| {
        const lang = try R.off(cyrl, if (i == 0) 0 else 8 + (i - 1) * 6);
        if (try R.u(lang, 0) != 0 or try R.u(lang, 2) != 0xffff) return error.UnsupportedIdentityTable;
        for (0..try R.len(lang, 4, 2)) |j| {
            const id = try R.u(lang, 6 + 2 * j);
            if (id >= feature_count) return error.InvalidIdentityTable;
            const at = 2 + @as(usize, id) * 6;
            const name = try R.tag(features, at);
            // These recognized style features aren't enabled in the
            // normal horizontal/default CSS feature profile at the caller.
            if (!positioning and oneOf(name, &.{
                "aalt", "c2sc", "case", "dnom", "frac", "lnum", "numr",
                "onum", "ordn", "pnum", "rtlm", "salt", "smcp", "ss03",
                "ss04", "subs", "sups", "tnum", "zero",
            })) continue;
            const category: enum { substitution, pair, mark } = if (!positioning) sub: {
                if (!oneOf(name, &.{ "ccmp", "locl", "liga", "clig", "calt", "rlig", "rvrn", "rclt" }))
                    return error.UnsupportedIdentityTable;
                break :sub .substitution;
            } else if (std.mem.eql(u8, name, "kern"))
                .pair
            else if (oneOf(name, &.{ "mark", "mkmk" }))
                .mark
            else
                return error.UnsupportedIdentityTable;
            const feature = try R.off(features, at + 4);
            if (try R.u(feature, 0) != 0) return error.UnsupportedIdentityTable;
            for (0..try R.len(feature, 2, 2)) |k| {
                const index = try R.u(feature, 4 + k * 2);
                if (index >= lookup_count) return error.InvalidIdentityTable;
                const lookup = try R.off(lookups, 2 + @as(usize, index) * 2);
                // Category is material; only substitution lookups are
                // de-duplicated across language records.
                switch (category) {
                    .substitution => if (!seen[index]) {
                        try R.verifyLookup(lookup, &.{glyph}, false, true, false);
                        seen[index] = true;
                    },
                    .mark => try R.verifyLookup(lookup, &.{glyph}, true, true, false),
                    .pair => try noPairPosition(R, lookup, glyph),
                }
            }
        }
    }
}

fn noPairPosition(comptime R: type, lookup: []const u8, glyph: u16) R.Err!void {
    const flags = try R.u(lookup, 2);
    if (flags != 0 and flags != 8) return error.UnsupportedIdentityTable;
    const outer = try R.u(lookup, 0);
    for (0..try R.len(lookup, 4, 2)) |i| {
        const table = try R.extension(try R.off(lookup, 6 + 2 * i), outer, 9);
        switch (table.kind) {
            2 => {
                const format = try R.u(table.body, 0);
                if (format != 1 and format != 2) return error.UnsupportedIdentityTable;
                _ = try R.covering(try R.off(table.body, 2), glyph, false);
                // The pair cannot apply without a second base glyph.
            },
            8 => if (try R.chain(table.body, &.{glyph}, 0))
                return error.UnsupportedIdentityTable,
            // No single/attachment positioning bypass under a kern tag.
            else => return error.UnsupportedIdentityTable,
        }
    }
}
