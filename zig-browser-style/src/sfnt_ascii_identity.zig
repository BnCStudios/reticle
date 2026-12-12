//! Bounded positive default-Latin glyph identity proof. No substitution,
//! contextual application, alternate-language shaping, or script guessing.
const std = @import("std");
pub const Error = error{ InvalidIdentityTable, UnsupportedIdentityTable, SubstitutionNeeded };
const limit = 4096;

fn tail(b: []const u8, at: usize) Error![]const u8 {
    return if (at <= b.len) b[at..] else error.InvalidIdentityTable;
}
fn u(b: []const u8, at: usize) Error!u16 {
    const s = try tail(b, at);
    return if (s.len >= 2) std.mem.readInt(u16, s[0..2], .big) else error.InvalidIdentityTable;
}
fn big(b: []const u8, at: usize) Error!u32 {
    const s = try tail(b, at);
    return if (s.len >= 4) std.mem.readInt(u32, s[0..4], .big) else error.InvalidIdentityTable;
}
fn off(b: []const u8, at: usize) Error![]const u8 {
    const value = try u(b, at);
    return if (value != 0) tail(b, value) else error.InvalidIdentityTable;
}
fn len(b: []const u8, i: usize, stride: usize) Error!usize {
    const n = try u(b, i);
    return if (n <= limit and (try tail(b, i + 2)).len >= @as(usize, n) * stride) n else error.InvalidIdentityTable;
}
fn tag(b: []const u8, at: usize) Error![]const u8 {
    const s = try tail(b, at);
    return if (s.len >= 4) s[0..4] else error.InvalidIdentityTable;
}
fn eq(b: []const u8, key: []const u8) bool {
    return std.mem.eql(u8, b, key);
}
fn oneOf(b: []const u8, values: []const []const u8) bool {
    for (values) |v| if (eq(b, v)) return true;
    return false;
}
fn table(font: []const u8, name: []const u8) Error![]const u8 {
    const n = try u(font, 4);
    if (try big(font, 0) != 0x00010000 or n == 0 or n > 256 or font.len < 12 + @as(usize, n) * 16) return error.UnsupportedIdentityTable;
    var found: ?[]const u8 = null;
    for (0..n) |i| {
        const at = 12 + i * 16;
        const field = try tag(font, at);
        if (oneOf(field, &.{ "morx", "mort", "kerx", "trak", "fvar", "avar", "HVAR", "gvar", "Silf" })) return error.UnsupportedIdentityTable;
        if (!eq(field, name)) continue;
        const start = try big(font, at + 8);
        const data = try tail(font, start);
        const size = try big(font, at + 12);
        if (start < 12 + @as(usize, n) * 16 or size > data.len or found != null) return error.InvalidIdentityTable;
        found = data[0..size];
    }
    return found orelse error.UnsupportedIdentityTable;
}
fn covering(b: []const u8, g: u16, class_def: bool) Error!?usize {
    switch (try u(b, 0)) {
        1 => {
            if (class_def) {
                const start = try u(b, 2);
                const n = try len(b, 4, 2);
                if (g >= start and g - start < n) return try u(b, 6 + 2 * @as(usize, g - start));
            } else {
                for (0..try len(b, 2, 2)) |i| if (try u(b, 4 + i * 2) == g) return i;
            }
        },
        2 => for (0..try len(b, 2, 6)) |i| {
            const at = 4 + 6 * i;
            const lo = try u(b, at);
            const hi = try u(b, at + 2);
            if (hi < lo) return error.InvalidIdentityTable;
            if (lo <= g and g <= hi) return @as(usize, try u(b, at + 4)) + if (class_def) @as(usize, 0) else g - lo;
        },
        else => return error.UnsupportedIdentityTable,
    }
    return null;
}
fn extension(sub: []const u8, lookup_kind: u16, ext: u16) Error!struct { body: []const u8, kind: u16 } {
    if (lookup_kind != ext) return .{ .body = sub, .kind = lookup_kind };
    if (try u(sub, 0) != 1) return error.UnsupportedIdentityTable;
    const inner = try u(sub, 2);
    const offset = try big(sub, 4);
    if (inner == ext or offset < 8) return error.InvalidIdentityTable;
    return .{ .body = try tail(sub, offset), .kind = inner };
}
fn chain(b: []const u8, run: []const u16, i: usize) Error!bool {
    if (try u(b, 0) != 3) return error.UnsupportedIdentityTable;
    var at: usize = 2;
    const before = try len(b, at, 2);
    var hit = i >= before;
    at += 2;
    if (hit) for (0..before) |j| {
        if (try covering(try off(b, at + j * 2), run[i - j - 1], false) == null) {
            hit = false;
            break;
        }
    };
    at += before * 2;
    const middle = try len(b, at, 2);
    if (middle == 0) return error.InvalidIdentityTable;
    at += 2;
    hit = hit and middle <= run.len - i;
    if (hit) for (0..middle) |j| {
        if (try covering(try off(b, at + j * 2), run[i + j], false) == null) {
            hit = false;
            break;
        }
    };
    at += middle * 2;
    const after = try len(b, at, 2);
    at += 2;
    hit = hit and after <= run.len - i - middle;
    if (hit) for (0..after) |j| {
        if (try covering(try off(b, at + j * 2), run[i + middle + j], false) == null) {
            hit = false;
            break;
        }
    };
    _ = try len(b, at + after * 2, 4);
    return hit;
}
// Class-based chaining context (GSUB type 6 format 2). Only prove no
// coverage+context match; never evaluate or suppress nested substitutions.
fn chainClasses(b: []const u8, run: []const u16, start: usize) Error!bool {
    if (try u(b, 0) != 2) return error.UnsupportedIdentityTable;
    if (try covering(try off(b, 2), run[start], false) == null) return false;
    const back_classes = try off(b, 4);
    const input_classes = try off(b, 6);
    const ahead_classes = try off(b, 8);
    const lead = try covering(input_classes, run[start], true) orelse 0;
    if (lead >= try len(b, 10, 2)) return false;
    if (try u(b, 12 + lead * 2) == 0) return false;
    const set = try off(b, 12 + lead * 2);
    for (0..try len(set, 0, 2)) |i| {
        const rule = try off(set, 2 + i * 2);
        var at: usize = 0;
        const back = try len(rule, at, 2);
        var hit = start >= back;
        at += 2;
        if (hit) for (0..back) |k| {
            if ((try covering(back_classes, run[start - k - 1], true) orelse 0) != try u(rule, at + 2 * k)) {
                hit = false;
                break;
            }
        };
        at += back * 2;
        const input = try u(rule, at);
        if (input == 0 or input > limit or (try tail(rule, at + 2)).len < 2 * (@as(usize, input) - 1)) return error.InvalidIdentityTable;
        at += 2;
        hit = hit and input <= run.len - start;
        if (hit) for (1..input) |k| {
            if ((try covering(input_classes, run[start + k], true) orelse 0) != try u(rule, at + 2 * (k - 1))) {
                hit = false;
                break;
            }
        };
        at += 2 * (@as(usize, input) - 1);
        const ahead = try len(rule, at, 2);
        at += 2;
        hit = hit and ahead <= run.len - start - input;
        if (hit) for (0..ahead) |k| {
            if ((try covering(ahead_classes, run[start + input + k], true) orelse 0) != try u(rule, at + 2 * k)) {
                hit = false;
                break;
            }
        };
        _ = try len(rule, at + ahead * 2, 4);
        if (hit) return true;
    }
    return false;
}

fn contextCoverage(b: []const u8, run: []const u16, start: usize) Error!bool {
    if (try u(b, 0) != 3) return error.UnsupportedIdentityTable;
    const n = try u(b, 2);
    const replacements = try u(b, 4);
    if (n == 0 or n > limit or replacements > limit or
        (try tail(b, 6)).len < @as(usize, n) * 2 + @as(usize, replacements) * 4)
        return error.InvalidIdentityTable;
    if (n > run.len - start) return false;
    for (0..n) |k| if (try covering(try off(b, 6 + k * 2), run[start + k], false) == null) return false;
    return true;
}
const LigatureMatch = struct { glyph: u16, consumed: u16 };

fn ligatureAt(b: []const u8, run: []const u16, i: usize) Error!?LigatureMatch {
    if (try u(b, 0) != 1) return error.UnsupportedIdentityTable;
    const k = (try covering(try off(b, 2), run[i], false)) orelse return null;
    if (k >= try len(b, 4, 2)) return error.InvalidIdentityTable;
    const sets = try off(b, 6 + k * 2);
    for (0..try len(sets, 0, 2)) |j| {
        const sub = try off(sets, 2 + j * 2);
        const n = try u(sub, 2);
        if (n < 2 or n > 256 or (try tail(sub, 4)).len < 2 * (@as(usize, n) - 1)) return error.InvalidIdentityTable;
        if (n > run.len - i) continue;
        const hit = for (1..n) |m| {
            if (try u(sub, 4 + 2 * (m - 1)) != run[i + m]) break false;
        } else true;
        if (hit) {
            const chosen = try u(sub, 0);
            if (chosen == 0) return error.InvalidIdentityTable;
            return .{ .glyph = chosen, .consumed = n };
        }
    }
    return null;
}

fn ligature(b: []const u8, run: []const u16, i: usize) Error!bool {
    return (try ligatureAt(b, run, i)) != null;
}

fn verifyLookup(lookup: []const u8, run: []const u16, mark: bool, local_noto: bool, stock: bool) Error!void {
    const flags = try u(lookup, 2);
    if (flags != 0 and flags != 8 and !(mark and local_noto and flags == 16)) return error.UnsupportedIdentityTable;
    const outer = try u(lookup, 0);
    for (0..try len(lookup, 4, 2)) |i| {
        const x = try extension(try off(lookup, 6 + 2 * i), outer, if (mark) 9 else 7);
        if (mark) {
            if (flags == 16 and x.kind != 6) return error.UnsupportedIdentityTable;
            // The pinned Mono font also uses a mark-feature SinglePos;
            // verify no covered ASCII glyph, before considering positioning.
            if (!((x.kind >= 4 and x.kind <= 6) or (stock and x.kind == 1)) or try u(x.body, 0) != 1)
                return error.UnsupportedIdentityTable;
            const covers = try off(x.body, 2);
            for (run) |g| if (try covering(covers, g, false) != null) return error.UnsupportedIdentityTable;
            continue;
        }
        switch (x.kind) {
            1, 2, 3 => {
                const format = try u(x.body, 0);
                if (format != 1 and !(x.kind == 1 and format == 2)) return error.UnsupportedIdentityTable;
                const covers = try off(x.body, 2);
                for (run) |g| if (try covering(covers, g, false) != null) return error.SubstitutionNeeded;
            },
            4, 6 => for (0..run.len) |j| {
                const match = if (x.kind == 4)
                    try ligature(x.body, run, j)
                else if (stock and try u(x.body, 0) == 2)
                    try chainClasses(x.body, run, j)
                else
                    try chain(x.body, run, j);
                if (match) return error.SubstitutionNeeded;
            },
            5 => {
                if (!stock) return error.UnsupportedIdentityTable;
                for (0..run.len) |j| if (try contextCoverage(x.body, run, j)) return error.SubstitutionNeeded;
            },
            else => return error.UnsupportedIdentityTable,
        }
    }
}
fn verifyLayout(data: []const u8, run: []const u16, positioning: bool, local_noto: bool, disable_optional_ligatures: bool, stock: bool, script: []const u8) Error!void {
    switch (try big(data, 0)) {
        0x00010000 => {},
        0x00010001 => if (try big(data, 10) != 0) return error.UnsupportedIdentityTable,
        else => return error.UnsupportedIdentityTable,
    }
    const scripts = try off(data, 4);
    const features = try off(data, 6);
    const lookups = try off(data, 8);
    const latin = for (0..try len(scripts, 0, 6)) |i| {
        const j = 2 + i * 6;
        if (eq(try tag(scripts, j), script)) break try off(scripts, j + 4);
    } else return error.UnsupportedIdentityTable;
    const languages = 1 + try len(latin, 2, 6);
    for (1..languages) |i| {
        if (oneOf(try tag(latin, 4 + 6 * (i - 1)), &.{ "ENG ", "ENU " })) return error.UnsupportedIdentityTable;
    }
    const nf = try len(features, 0, 6);
    const nl = try len(lookups, 0, 2);
    var standard: [64]u16 = undefined;
    var nstandard: usize = 0;
    for (0..if (positioning and !local_noto) languages else 1) |j| {
        const lang = try off(latin, if (j == 0) 0 else 8 + 6 * (j - 1));
        if (try u(lang, 0) != 0 or try u(lang, 2) != 0xffff) return error.UnsupportedIdentityTable;
        var selected: [64]u16 = undefined;
        var n: usize = 0;
        for (0..try len(lang, 4, 2)) |i| {
            const index = try u(lang, 6 + 2 * i);
            if (index >= nf) return error.InvalidIdentityTable;
            const at = 2 + @as(usize, index) * 6;
            const name = try tag(features, at);
            const mark = positioning and oneOf(name, &.{ "mark", "mkmk" });
            if (positioning) {
                // CSS feature defaults do not enable uppercase spacing.
                if (stock and eq(name, "cpsp")) continue;
                if (!mark and !eq(name, "kern")) return error.UnsupportedIdentityTable;
            } else {
                // CSS font-variant-ligatures:none disables these optional
                // GSUB feature tags, not any required composition/ligature.
                // A shared lookup remains visible under an active tag.
                if (disable_optional_ligatures and oneOf(name, &.{ "liga", "clig", "dlig", "hlig", "calt" })) continue;
                if (oneOf(name, &.{ "aalt", "case", "dlig", "frac", "ordn", "sinf", "ss01", "ss02", "ss03", "ss04", "subs", "sups", "zero" })) continue;
                if (local_noto and oneOf(name, &.{ "c2sc", "dnom", "lnum", "numr", "onum", "pnum", "rtlm", "salt", "smcp", "tnum" })) continue;
                if (stock and oneOf(name, &.{
                    "cv01", "cv02", "cv03", "cv04", "cv05", "cv06", "cv07", "cv08", "cv09", "cv10", "cv11", "cv12", "cv13", "cv14",
                    "ss05", "ss06", "ss07", "ss08",
                })) continue;
                if (!oneOf(name, &.{ "ccmp", "locl", "liga", "clig", "calt", "rvrn", "rlig", "rclt" })) return error.UnsupportedIdentityTable;
            }
            const feat = try off(features, at + 4);
            if (try u(feat, 0) != 0) return error.UnsupportedIdentityTable;
            for (0..try len(feat, 2, 2)) |k| {
                const index_lookup = try u(feat, 4 + k * 2);
                if (index_lookup >= nl) return error.InvalidIdentityTable;
                const lookup = try off(lookups, 2 + @as(usize, index_lookup) * 2);
                if (mark) {
                    try verifyLookup(lookup, run, true, local_noto, stock);
                    continue;
                }
                if (std.mem.indexOfScalar(u16, selected[0..n], index_lookup) != null) continue;
                if (n == selected.len) return error.UnsupportedIdentityTable;
                selected[n] = index_lookup;
                n += 1;
                if (!positioning) try verifyLookup(lookup, run, false, local_noto, stock);
            }
        }
        if (j == 0) {
            @memcpy(standard[0..n], selected[0..n]);
            nstandard = n;
        } else if (!std.mem.eql(u16, standard[0..nstandard], selected[0..n])) return error.UnsupportedIdentityTable;
    }
}
// Expose only the single guarded script proof, not a general lookup bypass.
const readU16 = u;
const readU32 = big;
const readOffset = off;
const readCount = len;
const readTag = tag;
const fontTable = table;
const glyphCoverage = covering;
const lookupExtension = extension;
const lookupChain = chain;
const markOrSubstitution = verifyLookup;
const IsolatedRead = struct {
    pub const Err = Error;
    pub const u = readU16;
    pub const big = readU32;
    pub const off = readOffset;
    pub const len = readCount;
    pub const tag = readTag;
    pub const table = fontTable;
    pub const covering = glyphCoverage;
    pub const extension = lookupExtension;
    pub const chain = lookupChain;
    pub const verifyLookup = markOrSubstitution;
};
/// Exact SHA-bound upright local face and one known Cyrl base glyph only.
pub fn verifyPinnedLocalNotoIsolatedCyrillic(font: []const u8, glyph: u16) Error!void {
    return @import("sfnt_isolated_cyrl.zig").verify(IsolatedRead, font, glyph);
}

/// Caller binds a complete mark-free ASCII Latin run to explicit English.
pub fn verify(font: []const u8, run: []const u16) Error!void {
    return verifyBound(font, run, false, false, false);
}

/// Caller has verified the exact immutable Noto face and English/default
/// feature scope. Optional alternates are inactive; mark filtering sets
/// can never position this proved GDEF mark-free run.
pub fn verifyPinnedLocalNoto(font: []const u8, run: []const u16) Error!void {
    return verifyBound(font, run, true, false, false);
}

pub fn verifyWithoutOptionalLigatures(font: []const u8, run: []const u16, local_noto: bool) Error!void {
    return verifyBound(font, run, local_noto, true, false);
}

/// Only for already SHA-pinned installed reference faces, English,
// default feature settings and complete ASCII runs.
pub fn verifyPinnedStockReference(font: []const u8, run: []const u16) Error!void {
    return verifyBound(font, run, true, false, true);
}

fn verifyBound(font: []const u8, run: []const u16, local_noto: bool, disable_optional_ligatures: bool, stock: bool) Error!void {
    return verifyWithMaterializedLigatures(font, run, local_noto, disable_optional_ligatures, stock, &.{});
}
fn verifyWithMaterializedLigatures(font: []const u8, run: []const u16, local_noto: bool, disable_optional_ligatures: bool, stock: bool, ligatures: []const u16) Error!void {
    if (run.len == 0 or run.len > 256) return error.UnsupportedIdentityTable;
    const gdef = try table(font, "GDEF");
    const version = try big(gdef, 0);
    if (version != 0x00010000 and version != 0x00010002 and version != 0x00010003) return error.UnsupportedIdentityTable;
    const classes = try off(gdef, 4);
    for (run) |g| {
        const cls = try covering(classes, g, true) orelse 0;
        if (g == 0 or (cls > 1 and (cls != 2 or
            std.mem.indexOfScalar(u16, ligatures, g) == null)))
            return error.UnsupportedIdentityTable;
    }
    try verifyLayout(try table(font, "GSUB"), run, false, local_noto, disable_optional_ligatures, stock, "latn");
    try verifyLayout(try table(font, "GPOS"), run, true, local_noto, false, stock, "latn");
}

/// Optional ligatures are disabled. Prove every explicit feature absent
/// in the *entire* immutable face, not merely inactive for Latin: a
/// generated punctuation fragment may resolve to the default script.
pub fn verifyPinnedStockNoLigatureIdentity(font: []const u8, run: []const u16, enabled: []const [4]u8) Error!void {
    return verifyPinnedStockUnsubstitutedIdentity(font, run, enabled, true);
}

pub fn verifyPinnedStockUnsubstitutedIdentity(font: []const u8, run: []const u16, enabled: []const [4]u8, disable_optional_ligatures: bool) Error!void {
    try verifyBound(font, run, true, disable_optional_ligatures, true);
    for ([_][]const u8{ "GSUB", "GPOS" }, 0..) |name, i| {
        const layout = try table(font, name);
        try verifyLayout(layout, run, i == 1, true, i == 0 and disable_optional_ligatures, true, "DFLT");
        const features = try off(layout, 6);
        for (0..try len(features, 0, 6)) |index| {
            const key = try tag(features, 2 + index * 6);
            for (enabled) |feature| if (eq(key, &feature)) return error.UnsupportedIdentityTable;
        }
    }
}

/// Complete common-script ASCII run with both permitted script resolutions.
pub fn verifyPinnedLocalNotoNeutral(font: []const u8, run: []const u16) Error!void {
    try verifyBound(font, run, true, false, false);
    try verifyLayout(try table(font, "GSUB"), run, false, true, false, false, "DFLT");
    try verifyLayout(try table(font, "GPOS"), run, true, true, false, false, "DFLT");
}

/// An authenticated stock SFNT and English single-ASCII run may apply
/// explicitly enabled style features whose active scopes are noncontextual
/// SingleSubst only. CSS bindings and metrics/paint must use resulting glyph
/// IDs. Unsupported overlapping or contextual behavior holds the transaction.
pub fn applyPinnedStockSingles(font: []const u8, enabled: []const [4]u8, input: []const u16, output: []u16) Error!void {
    if (enabled.len > 8 or input.len == 0 or input.len > 256 or output.len != input.len) return error.UnsupportedIdentityTable;
    try verifyPinnedStockReference(font, input);
    var changed: [256]u16 = undefined;
    @memcpy(changed[0..input.len], input);
    for (enabled, 0..) |feature, i| {
        if (!oneOf(&feature, &.{ "cv02", "cv03", "cv04", "cv11", "ss02", "zero", "tnum" })) return error.UnsupportedIdentityTable;
        for (enabled[0..i]) |prior| if (eq(&prior, &feature)) return error.UnsupportedIdentityTable;
    }
    const gsub = try table(font, "GSUB");
    const gpos = try table(font, "GPOS");
    const lang_gpos = try defaultLatin(gpos);
    const feature_gpos = try off(gpos, 6);
    const gpos_count = try len(feature_gpos, 0, 6);
    for (0..try len(lang_gpos, 4, 2)) |n| {
        const index = try u(lang_gpos, 6 + 2 * n);
        if (index >= gpos_count) return error.InvalidIdentityTable;
        const name = try tag(feature_gpos, 2 + 6 * @as(usize, index));
        for (enabled) |feature| if (eq(name, &feature)) return error.UnsupportedIdentityTable;
    }
    const lang = try defaultLatin(gsub);
    const features = try off(gsub, 6);
    const lookups = try off(gsub, 8);
    const nf = try len(features, 0, 6);
    const nl = try len(lookups, 0, 2);
    var chosen: [8]u16 = undefined;
    var numeric_alternates: [3]u16 = undefined;
    var numeric_count: usize = 0;
    var tabular_lookup: ?u16 = null;
    var from_tabular: [256]bool = @splat(false);
    var nc: usize = 0;
    for (0..try len(lang, 4, 2)) |n| {
        const index = try u(lang, 6 + 2 * n);
        if (index >= nf) return error.InvalidIdentityTable;
        const at = 2 + 6 * @as(usize, index);
        const name = try tag(features, at);
        for (enabled) |feature| {
            if (!eq(&feature, name)) continue;
            const f = try off(features, at + 4);
            // Character Variant / Stylistic Set records may carry feature
            // parameters for UI labels. A default value of 1 does not read
            // those labels; selected lookup indices remain authoritative.
            if (try len(f, 2, 2) != 1) return error.UnsupportedIdentityTable;
            const index_lookup = try u(f, 4);
            if (index_lookup >= nl or nc == chosen.len) return error.InvalidIdentityTable;
            if (std.mem.indexOfScalar(u16, chosen[0..nc], index_lookup) != null) return error.UnsupportedIdentityTable;
            chosen[nc] = index_lookup;
            nc += 1;
            if (eq(name, "tnum")) tabular_lookup = index_lookup;
            if (oneOf(name, &.{ "cv02", "cv03", "cv04" })) {
                if (numeric_count == numeric_alternates.len) return error.UnsupportedIdentityTable;
                numeric_alternates[numeric_count] = index_lookup;
                numeric_count += 1;
            }
        }
    }
    std.mem.sort(u16, chosen[0..nc], {}, comptime std.sort.asc(u16));
    for (chosen[0..nc]) |index_lookup| {
        const lookup = try off(lookups, 2 + 2 * @as(usize, index_lookup));
        if (try u(lookup, 0) != 1 or try u(lookup, 2) != 0 or try len(lookup, 4, 2) != 1)
            return error.UnsupportedIdentityTable;
        const sub = try off(lookup, 6);
        const coverage = try off(sub, 2);
        for (changed[0..input.len], input, from_tabular[0..input.len]) |*shaped, before, *was_tabular| {
            const hit = try covering(coverage, shaped.*, false) orelse continue;
            // Inter's numeric character variants have explicit coverage for
            // already selected tabular digits. Run these authenticated,
            // noncontextual filters in LookupList order on the current ID.
            // All other overlapping feature sequences remain unproved.
            if (shaped.* != before and
                (!was_tabular.* or std.mem.indexOfScalar(u16, numeric_alternates[0..numeric_count], index_lookup) == null))
                return error.UnsupportedIdentityTable;
            was_tabular.* = tabular_lookup == index_lookup;
            shaped.* = switch (try u(sub, 0)) {
                1 => shaped.* +% try u(sub, 4),
                2 => if (hit < try len(sub, 4, 2)) try u(sub, 6 + 2 * hit) else return error.InvalidIdentityTable,
                else => return error.UnsupportedIdentityTable,
            };
        }
        // Prove identity after each stage, not just endpoints: an optional
        // alternate can otherwise activate a default contextual lookup at an
        // intermediate state and perturb subsequent choice.
        try verifyPinnedStockReference(font, changed[0..input.len]);
    }
    @memcpy(output, changed[0..input.len]);
}

/// An isolated common-script glyph can use either default language.
/// Compare the actual GSUB feature list and validate both positioning
/// lanes; no pair adjustment can apply to a singleton.
pub fn verifyPinnedStockNeutralSingleton(font: []const u8, glyph: u16) Error!void {
    const layout = try table(font, "GSUB");
    const latin = try defaultLatin(layout);
    const neutral = try defaultScript(layout, "DFLT");
    const a = 6 + 2 * try len(latin, 4, 2);
    const b = 6 + 2 * try len(neutral, 4, 2);
    if (!eq(latin[0..a], neutral[0..b])) return error.UnsupportedIdentityTable;
    try verifyPinnedStockReference(font, &.{glyph});
    try verifyLayout(try table(font, "GPOS"), &.{glyph}, true, true, false, true, "DFLT");
}

fn stockLatinLiga(data: []const u8, script: []const u8) Error!u16 {
    const language = try defaultScript(data, script);
    const features = try off(data, 6);
    const count = try len(features, 0, 6);
    var selected: ?u16 = null;
    for (0..try len(language, 4, 2)) |i| {
        const n = try u(language, 6 + i * 2);
        if (n >= count) return error.InvalidIdentityTable;
        const index = 2 + @as(usize, n) * 6;
        const name = try tag(features, index);
        if (oneOf(name, &.{ "clig", "calt" })) return error.UnsupportedIdentityTable;
        if (!eq(name, "liga")) continue;
        const feature = try off(features, index + 4);
        if (selected != null or try u(feature, 0) != 0 or try len(feature, 2, 2) != 1) return error.UnsupportedIdentityTable;
        selected = try u(feature, 4);
    }
    return selected orelse error.UnsupportedIdentityTable;
}

/// Opt-in default Latin width-only shaping for an already SHA-pinned
/// normal stock face. One validated default liga lookup; same lookup
/// in DFLT and Latin; all other authored active features prove identity.
/// This does not provide cursor boundaries, glyph fallback, or ink.
pub fn applyPinnedStockDefaultLigatures(font: []const u8, run: []const u16, out: []u16) Error!usize {
    return applyPinnedLatinDefaultLigatures(false, font, run, out, null);
}

/// Same already verified GDEF, default-liga, DFLT/latn and remaining
/// feature proof as the stock incumbent. Also retain exact scalar spans.
/// Caller owns immutable registered face provenance and same-face Unicode
/// selection. No fallback or shaping across CSS-run boundaries.
pub fn applyPinnedLatinLigatureClusters(font: []const u8, run: []const u16, out: []u16, scalar_counts: []u8) Error!usize {
    return applyPinnedLatinDefaultLigatures(true, font, run, out, scalar_counts);
}

fn applyPinnedLatinDefaultLigatures(comptime clusters: bool, font: []const u8, run: []const u16, out: []u16, counts: if (clusters) []u8 else @TypeOf(null)) Error!usize {
    if (run.len == 0 or run.len > 256 or out.len < run.len) return error.UnsupportedIdentityTable;
    if (clusters) if (counts.len < run.len) return error.UnsupportedIdentityTable;
    // Ensure the optional feature is the only difference before and
    // after; no contextual or language-specific substitutions hidden.
    try verifyPinnedStockUnsubstitutedIdentity(font, run, &.{}, true);
    const data = try table(font, "GSUB");
    const lookup_index = try stockLatinLiga(data, "latn");
    if (lookup_index != try stockLatinLiga(data, "DFLT")) return error.UnsupportedIdentityTable;
    const lookups = try off(data, 8);
    if (lookup_index >= try len(lookups, 0, 2)) return error.InvalidIdentityTable;
    const lookup = try off(lookups, 2 + @as(usize, lookup_index) * 2);
    const flags = try u(lookup, 2);
    if (flags != 0 and flags != 8) return error.UnsupportedIdentityTable;
    const kind = try u(lookup, 0);
    const sub_count = try len(lookup, 4, 2);
    if (sub_count == 0 or sub_count > 8) return error.UnsupportedIdentityTable;
    var subs: [8][]const u8 = undefined;
    for (subs[0..sub_count], 0..) |*sub, i| {
        const entry = try extension(try off(lookup, 6 + i * 2), kind, 7);
        if (entry.kind != 4) return error.UnsupportedIdentityTable;
        sub.* = entry.body;
    }
    var at: usize = 0;
    var count: usize = 0;
    var staged: [256]u16 = undefined;
    var ligatures: [128]u16 = undefined;
    var taken: if (clusters) [256]u8 else void = undefined;
    var used: usize = 0;
    while (at < run.len) : (count += 1) {
        const replacement = found: {
            for (subs[0..sub_count]) |sub| if (try ligatureAt(sub, run, at)) |lig| break :found lig;
            break :found LigatureMatch{ .glyph = run[at], .consumed = 1 };
        };
        at += replacement.consumed;
        if (replacement.consumed > 1) {
            if (used == ligatures.len) return error.InvalidIdentityTable;
            ligatures[used] = replacement.glyph;
            used += 1;
        }
        staged[count] = replacement.glyph;
        if (clusters) taken[count] = std.math.cast(u8, replacement.consumed) orelse return error.InvalidIdentityTable;
    }
    if (count == run.len) return error.SubstitutionNeeded;
    try verifyWithMaterializedLigatures(font, staged[0..count], true, false, true, ligatures[0..used]);
    @memcpy(out[0..count], staged[0..count]);
    if (clusters) @memcpy(counts[0..count], taken[0..count]);
    return count;
}

fn defaultLatin(layout_table: []const u8) Error![]const u8 {
    return defaultScript(layout_table, "latn");
}

fn defaultScript(layout_table: []const u8, wanted: []const u8) Error![]const u8 {
    const scripts = try off(layout_table, 4);
    for (0..try len(scripts, 0, 6)) |j| {
        const at = 2 + j * 6;
        if (eq(try tag(scripts, at), wanted)) {
            const script = try off(scripts, at + 4);
            const lang = try off(script, 0);
            if (try u(lang, 0) != 0 or try u(lang, 2) != 0xffff) return error.UnsupportedIdentityTable;
            return lang;
        }
    }
    return error.UnsupportedIdentityTable;
}

/// Proof on an already digest-pinned static face. Reject a matching record
/// even in an inactive language system; no inference from glyph examples.
pub fn verifyFeaturesAbsent(font: []const u8, tags: []const [4]u8) Error!void {
    if (tags.len == 0 or tags.len > 8) return error.UnsupportedIdentityTable;
    for ([_][]const u8{ "GSUB", "GPOS" }) |key| {
        const data = try table(font, key);
        switch (try big(data, 0)) {
            0x00010000 => {},
            0x00010001 => if (try big(data, 10) != 0) return error.UnsupportedIdentityTable,
            else => return error.UnsupportedIdentityTable,
        }
        const features = try off(data, 6);
        for (0..try len(features, 0, 6)) |i| {
            const active = try tag(features, 2 + 6 * i);
            for (tags) |request| if (eq(active, &request)) return error.SubstitutionNeeded;
        }
    }
}
