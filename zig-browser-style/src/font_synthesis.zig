//! Pinned Chromium literal synthesis controls and certified real-face choice.
//! This leaf does not synthesize an outline or authorize fallback.
const std = @import("std");

pub const Mode = enum { none, auto };
pub const Policy = struct {
    weight: Mode = .auto,
    style: Mode = .auto,
    small_caps: Mode = .auto,

    pub const disabled: Policy = .{ .weight = .none, .style = .none, .small_caps = .none };
};
/// What the caller actually requested, independent of the synthesis policy.
pub const Context = struct {
    policy: Policy,
    slant: enum { upright, italic } = .upright,
    caps: enum { normal, small_caps } = .normal,

    pub fn upright(self: Context) bool {
        return self.slant == .upright and self.caps == .normal;
    }

    // Closed roster with real upright outlines only; never use this
    // result when authentic styled faces or simulated casing are present.
    pub fn allowsOnlyUpright(self: Context) bool {
        return (self.slant == .upright or self.policy.style == .none) and self.caps == .normal;
    }
};
pub const Shorthand = union(enum) { literal: Policy, inherit, initial };
pub const Longhand = union(enum) { literal: Mode, inherit, initial };
pub const Error = error{InvalidLiteral};

fn next(raw: *[]const u8) Error!?[]const u8 {
    const ws = " \t\r\n\x0c";
    while (true) {
        raw.* = std.mem.trimStart(u8, raw.*, ws);
        if (raw.len == 0) return null;
        if (!std.mem.startsWith(u8, raw.*, "/*")) break;
        const end = std.mem.indexOfPos(u8, raw.*, 2, "*/") orelse return error.InvalidLiteral;
        raw.* = raw.*[end + 2 ..];
    }
    var n: usize = 0;
    while (n < raw.len and (std.ascii.isAlphabetic(raw.*[n]) or raw.*[n] == '-')) : (n += 1) {}
    if (n == 0) return error.InvalidLiteral;
    const value = raw.*[0..n];
    raw.* = raw.*[n..];
    return value;
}

fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

/// Takes only a literal value. Cascade owns !important, rollback, variable
/// resolution and escaped identifiers. This profile holds unproved forms.
pub fn parseShorthand(raw: []const u8) Error!Shorthand {
    var rest = raw;
    const first = try next(&rest) orelse return error.InvalidLiteral;
    if (eq(first, "none") or eq(first, "initial") or eq(first, "inherit") or eq(first, "unset")) {
        if (try next(&rest) != null) return error.InvalidLiteral;
        if (eq(first, "none")) return .{ .literal = .disabled };
        if (eq(first, "initial")) return .initial;
        return .inherit;
    }
    var policy: Policy = .disabled;
    var term: ?[]const u8 = first;
    while (term) |name| : (term = try next(&rest)) {
        const slot: *Mode = if (eq(name, "weight")) &policy.weight else if (eq(name, "style"))
            &policy.style
        else if (eq(name, "small-caps")) &policy.small_caps else return error.InvalidLiteral;
        if (slot.* == .auto) return error.InvalidLiteral;
        slot.* = .auto;
    }
    return .{ .literal = policy };
}

pub fn parseLonghand(raw: []const u8) Error!Longhand {
    var rest = raw;
    const word = try next(&rest) orelse return error.InvalidLiteral;
    if (try next(&rest) != null) return error.InvalidLiteral;
    if (eq(word, "auto")) return .{ .literal = .auto };
    if (eq(word, "none")) return .{ .literal = .none };
    if (eq(word, "inherit") or eq(word, "unset")) return .inherit;
    if (eq(word, "initial")) return .initial;
    return error.InvalidLiteral;
}

test "shorthand expands independent bits and keeps inherited/default distinction" {
    try std.testing.expectEqual(Policy.disabled, (try parseShorthand(" NONE ")).literal);
    try std.testing.expectEqual(Policy{ .small_caps = .none }, (try parseShorthand("style /*gap*/ weight")).literal);
    try std.testing.expectEqual(Shorthand.inherit, try parseShorthand("unset"));
    try std.testing.expectEqual(Shorthand.initial, try parseShorthand("initial"));
    try std.testing.expectEqual(Longhand.inherit, try parseLonghand("inherit"));
    try std.testing.expectEqual(Longhand{ .literal = .auto }, try parseLonghand("auto"));
    for ([_][]const u8{ "weight none", "weight weight", "position", "oblique-only", "weight\\20 style", "revert", "auto", "var(--s)", "/*" }) |v|
        try std.testing.expectError(error.InvalidLiteral, parseShorthand(v));
}
