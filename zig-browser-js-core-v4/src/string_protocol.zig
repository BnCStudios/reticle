//! Coercion-free dispatch policy for the admitted String/RegExp protocols.
//! The VM owns reads, actual receivers and abrupt completions. In particular,
//! fallback RegExp operations are not replaced by a literal substring match.
const std = @import("std");

pub const Operation = enum {
    split,
    replace,
    replaceAll,
    match,
    matchAll,
    search,

    pub fn requiresGlobalFlags(op: Operation) bool {
        return op == .matchAll or op == .replaceAll;
    }

    pub fn hasSecondArgument(op: Operation) bool {
        return op == .split or op == .replace or op == .replaceAll;
    }

    pub fn requiresNativeFallback(op: Operation) bool {
        return op == .match or op == .matchAll or op == .search;
    }
};

pub fn hasGlobalFlag(code_units: []const u8) bool {
    // Canonical WTF-8 does not contain ASCII bytes inside a continuation.
    return std.mem.indexOfScalar(u8, code_units, 'g') != null;
}

test "global flag recognition and fallback policy stay separate from regex parsing" {
    try std.testing.expect(hasGlobalFlag("ug"));
    try std.testing.expect(hasGlobalFlag("\u{1f642}g"));
    try std.testing.expect(!hasGlobalFlag("Gim\u{1f642}"));
    try std.testing.expect(Operation.matchAll.requiresGlobalFlags());
    try std.testing.expect(Operation.replaceAll.hasSecondArgument());
    try std.testing.expect(!Operation.search.hasSecondArgument());
    try std.testing.expect(Operation.match.requiresNativeFallback());
    try std.testing.expect(!Operation.split.requiresNativeFallback());
}
