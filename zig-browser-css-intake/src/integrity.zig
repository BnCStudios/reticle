//! Bounded SHA-2 Subresource Integrity for exact response bytes. Transport
//! origin and resource capabilities are deliberately outside this module.
const std = @import("std");
const sha = std.crypto.hash.sha2;

const whitespace = " \t\r\n\x0c";
const Algorithm = enum {
    sha256,
    sha384,
    sha512,

    fn digestLength(self: Algorithm) usize {
        return switch (self) {
            .sha256 => sha.Sha256.digest_length,
            .sha384 => sha.Sha384.digest_length,
            .sha512 => sha.Sha512.digest_length,
        };
    }
};

pub const Metadata = struct {
    family: Algorithm,
    candidates: [24][]const u8 = undefined,
    len: usize = 0,

    /// A supplied integrity attribute with no usable supported digest is
    /// refused by this capability profile, rather than treated as unsigned.
    pub fn parse(raw: []const u8) error{UnsupportedStylesheetPolicy}!Metadata {
        if (raw.len > 2048) return error.UnsupportedStylesheetPolicy;
        var words = std.mem.tokenizeAny(u8, raw, whitespace);
        var result: ?Metadata = null;
        while (words.next()) |word| {
            const end = std.mem.indexOfScalar(u8, word, '?') orelse word.len;
            const token = word[0..end];
            const dash = std.mem.indexOfScalar(u8, token, '-') orelse continue;
            const family = std.meta.stringToEnum(Algorithm, token[0..dash]) orelse continue;
            const encoded = token[dash + 1 ..];
            if (!validAlphabet(encoded)) continue;
            if (result == null or @backingInt(family) > @backingInt(result.?.family))
                result = .{ .family = family };
            var current = &result.?;
            if (family != current.family) continue;
            if (current.len == current.candidates.len) return error.UnsupportedStylesheetPolicy;
            current.candidates[current.len] = encoded;
            current.len += 1;
        }
        const current = result orelse return error.UnsupportedStylesheetPolicy;
        const size = current.family.digestLength();
        for (current.candidates[0..current.len]) |encoded| {
            if (encoded.len == std.base64.standard.Encoder.calcSize(size) or
                encoded.len == std.base64.standard_no_pad.Encoder.calcSize(size)) return current;
        }
        return error.UnsupportedStylesheetPolicy;
    }

    pub fn matches(self: Metadata, body: []const u8) bool {
        var digest: [sha.Sha512.digest_length]u8 = undefined;
        switch (self.family) {
            inline else => |alg| {
                const Hash = switch (alg) {
                    .sha256 => sha.Sha256,
                    .sha384 => sha.Sha384,
                    .sha512 => sha.Sha512,
                };
                Hash.hash(body, digest[0..Hash.digest_length], .{});
            },
        }
        var spelling: [88]u8 = undefined;
        const canonical = std.base64.standard.Encoder.encode(&spelling, digest[0..self.family.digestLength()]);
        const unpadded = std.mem.trimEnd(u8, canonical, "=");
        for (self.candidates[0..self.len]) |encoded| {
            const expected = if (std.mem.endsWith(u8, encoded, "=")) canonical else unpadded;
            if (encoded.len != expected.len) continue;
            for (encoded, expected) |ch, want| {
                const normalized = switch (ch) {
                    '-' => '+',
                    '_' => '/',
                    else => ch,
                };
                if (normalized != want) break;
            } else return true;
        }
        return false;
    }
};

fn validAlphabet(raw: []const u8) bool {
    if (raw.len == 0) return false;
    const plain = std.mem.trimEnd(u8, raw, "=");
    if (plain.len == 0 or raw.len - plain.len > 2) return false;
    for (plain) |ch| {
        if (!std.ascii.isAlphanumeric(ch) and ch != '+' and ch != '/' and ch != '-' and ch != '_') return false;
    }
    return true;
}

test "strongest SHA-2 family and any peer protect exact bytes" {
    const good256 = "sha256-ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0=";
    const good384 = "sha384-ywB1P0WjXou1oD1pmsZQBycsMqsO3tFjGotgWkP/W+2AhgcroefMI1i67KE0yCWn";
    const other384 = "sha384-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
    try std.testing.expect((try Metadata.parse(good384)).matches("abc"));
    try std.testing.expect(!(try Metadata.parse(good384)).matches("abc\n"));
    try std.testing.expect((try Metadata.parse(good256 ++ " " ++ other384 ++ "\t" ++ good384)).matches("abc"));
    try std.testing.expect(!(try Metadata.parse(other384 ++ " " ++ good256)).matches("abc"));
    try std.testing.expect((try Metadata.parse("sha256-ungWv48Bz-pBQUDeXa4iI7ADYaOWF3qctBD_YfIAFa0")).matches("abc"));
    try std.testing.expectError(error.UnsupportedStylesheetPolicy, Metadata.parse(good256 ++ " sha512-AQID"));
    try std.testing.expectError(error.UnsupportedStylesheetPolicy, Metadata.parse("unknown-ABC"));
}
