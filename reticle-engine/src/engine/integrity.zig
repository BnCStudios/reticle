//! The `integrity` attribute: W3C Subresource Integrity.

const std = @import("std");

const Algorithm = enum(u2) { sha256, sha384, sha512 };

const spaces = " \t\n\x0c\r";

/// The strongest algorithm that `wanted` names, or null when it asks for nothing.
fn strongest(wanted: []const u8) ?Algorithm {
    var best: ?Algorithm = null;
    var tokens = std.mem.tokenizeAny(u8, wanted, spaces);
    while (tokens.next()) |token| {
        const algorithm, _ = split(token) orelse continue;
        if (best == null or @backingInt(algorithm) > @backingInt(best.?)) best = algorithm;
    }
    return best;
}

/// The algorithm and the digest of a token. What follows a question mark is reserved.
fn split(token: []const u8) ?struct { Algorithm, []const u8 } {
    const expression = token[0 .. std.mem.indexOfScalar(u8, token, '?') orelse token.len];
    const dash = std.mem.indexOfScalar(u8, expression, '-') orelse return null;
    var lower: [6]u8 = undefined;
    if (dash != lower.len) return null;
    const algorithm = std.meta.stringToEnum(Algorithm, std.ascii.lowerString(&lower, expression[0..dash])) orelse return null;
    return .{ algorithm, expression[dash + 1 ..] };
}

pub fn isWanted(wanted: []const u8) bool {
    return strongest(wanted) != null;
}

/// Whether one of the strongest digests is that of `body`. True when there are none.
pub fn matches(wanted: []const u8, body: []const u8) bool {
    return switch (strongest(wanted) orelse return true) {
        .sha256 => hasDigest(std.crypto.hash.sha2.Sha256, .sha256, wanted, body),
        .sha384 => hasDigest(std.crypto.hash.sha2.Sha384, .sha384, wanted, body),
        .sha512 => hasDigest(std.crypto.hash.sha2.Sha512, .sha512, wanted, body),
    };
}

fn hasDigest(comptime Sha2: type, best: Algorithm, wanted: []const u8, body: []const u8) bool {
    var digest: [Sha2.digest_length]u8 = undefined;
    Sha2.hash(body, &digest, .{});
    const base64 = std.base64.standard.Encoder;
    var encoded: [base64.calcSize(Sha2.digest_length)]u8 = undefined;
    const expected = base64.encode(&encoded, &digest);
    var tokens = std.mem.tokenizeAny(u8, wanted, spaces);
    while (tokens.next()) |token| {
        const algorithm, const value = split(token) orelse continue;
        if (algorithm == best and isSame(expected, value)) return true;
    }
    return false;
}

/// The alphabet for addresses means the same.
fn isSame(expected: []const u8, given: []const u8) bool {
    if (expected.len != given.len) return false;
    for (expected, given) |a, b| if (a != switch (b) {
        '-' => '+',
        '_' => '/',
        else => b,
    }) return false;
    return true;
}
