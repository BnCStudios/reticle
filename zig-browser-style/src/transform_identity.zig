//! Standalone classifier for a bounded already-resolved transform list.
//! Geometric identity is not the absence of a transform: a non-none
//! transform still establishes containing and stacking contexts.
const std = @import("std");
pub const Error = error{UnprovedIdentity};
pub const Role = enum {
    absent,
    identity_transform,

    pub fn createsContext(v: Role) bool {
        return v == .identity_transform;
    }
};
const ws = " \t\r\n\x0c";
fn clean(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, ws);
}
fn match(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

// Verifies exact textual zero, including leading sign and strict decimal;
// never turns numerical underflow into a false identity.
fn decimalZero(raw: []const u8) bool {
    const b = if (raw.len != 0 and (raw[0] == '+' or raw[0] == '-')) raw[1..] else raw;
    var digits: usize = 0;
    var point = false;
    for (b) |c| {
        if (c == '0') {
            digits += 1;
            continue;
        }
        if (c == '.' and !point) {
            point = true;
            continue;
        }
        return false;
    }
    return digits != 0 and b[b.len - 1] != '.';
}
fn zeroIn(raw: []const u8, suffixes: []const []const u8) bool {
    const b = clean(raw);
    if (decimalZero(b)) return true;
    for (suffixes) |ext| {
        if (std.ascii.endsWithIgnoreCase(b, ext) and b.len > ext.len and decimalZero(b[0 .. b.len - ext.len]))
            return true;
    }
    return false;
}
fn exactOne(raw: []const u8) bool {
    const b = clean(raw);
    const a = if (b.len != 0 and b[0] == '+') b[1..] else b;
    if (std.mem.eql(u8, a, "1")) return true;
    if (a.len < 3 or !std.mem.startsWith(u8, a, "1.")) return false;
    for (a[2..]) |c| if (c != '0') return false;
    return true;
}

/// A neutral 2D translate for a source-owned affine composition. Keep it
/// separate from the legacy ordinary translate profile's chosen identity
/// classification, but never infer exact zero from underflowed numbers.
pub fn exactPlanarTranslation(name: []const u8, arguments: []const u8) bool {
    var args = std.mem.splitScalar(u8, arguments, ',');
    const x = args.next() orelse return false;
    if (!zeroIn(x, &.{ "px", "%", "em", "rem" })) return false;
    const y = args.next();
    if (!match(name, "translate")) return (match(name, "translateX") or match(name, "translateY")) and y == null;
    if (y) |next| if (!zeroIn(next, &.{ "px", "%", "em", "rem" })) return false;
    return args.next() == null;
}

pub fn classify(resolved: []const u8) Error!Role {
    var src = clean(resolved);
    if (match(src, "none")) return .absent;
    if (src.len == 0 or src.len > 256) return error.UnprovedIdentity;
    var count: usize = 0;
    while (src.len != 0) {
        if (count == 8) return error.UnprovedIdentity;
        const i = std.mem.indexOfScalar(u8, src, '(') orelse return error.UnprovedIdentity;
        const j = std.mem.indexOfScalarPos(u8, src, i + 1, ')') orelse return error.UnprovedIdentity;
        const name = src[0..i];
        var args = std.mem.splitScalar(u8, src[i + 1 .. j], ',');
        if (match(name, "translate3d")) {
            const x = args.next() orelse return error.UnprovedIdentity;
            const y = args.next() orelse return error.UnprovedIdentity;
            const z = args.next() orelse return error.UnprovedIdentity;
            if (!zeroIn(x, &.{ "px", "%" }) or !zeroIn(y, &.{ "px", "%" }) or !zeroIn(z, &.{"px"})) return error.UnprovedIdentity;
        } else if (match(name, "rotate") or match(name, "skewX") or match(name, "skewY")) {
            if (!zeroIn(args.next() orelse return error.UnprovedIdentity, &.{ "deg", "rad", "grad", "turn" })) return error.UnprovedIdentity;
        } else if (match(name, "scaleX") or match(name, "scaleY")) {
            if (!exactOne(args.next() orelse return error.UnprovedIdentity)) return error.UnprovedIdentity;
        } else return error.UnprovedIdentity;
        if (args.next() != null) return error.UnprovedIdentity;
        count += 1;
        src = clean(src[j + 1 ..]);
    }
    return .identity_transform;
}

test "resolved React values keep a non-none identity owner" {
    const t = std.testing;
    const original = try classify("translate3d(0,0,0) rotate(0) skewX(0) skewY(0) scaleX(1) scaleY(1)");
    try t.expect(original.createsContext());
    try t.expect(!(try classify("none")).createsContext());
    try t.expectEqual(Role.identity_transform, try classify("translate3d(-0px, 0%, +0px) rotate(.0deg) skewY(-0rad) scaleX(+1.000)"));
}
test "underflow nonzero invalid suffix and unresolved syntax refuse" {
    for ([_][]const u8{
        "translate3d(4px,0,0)",              "translate3d(0,0,0%)",            "translate3d(0,0,0,0)",
        "translate3d(var(--x),0,0)",         "rotate(1e-10000deg)",            "rotate(0foo)",
        "scaleX(1.00000000000000000000001)", "scaleY(-1)",                     "rotate(0.)",
        "none rotate(0)",                    "rotate(0) translate3d(0,0,1px)", "skewY(0 0)",
    }) |raw| try std.testing.expectError(error.UnprovedIdentity, classify(raw));
}
