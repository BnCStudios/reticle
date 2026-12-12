//! Byte prefix recognition before linked stylesheet tokenization.
const std = @import("std");

pub const ByteInput = enum { legacy, utf8_document, other_document_encoding };

pub fn forTransport(profile: ByteInput, explicit_utf8: bool) ByteInput {
    // An explicit transport label establishes UTF-8 independent of the
    // HTML fallback. It does not change the historical raw-input mode.
    return if (explicit_utf8 and profile == .other_document_encoding) .utf8_document else profile;
}

pub fn preamble(raw: []const u8, profile: ByteInput) error{UnsupportedStylesheetEncoding}!usize {
    const legacy = "@charset \"UTF-8\";";
    if (profile == .legacy) return if (std.mem.startsWith(u8, raw, legacy)) legacy.len else 0;
    // A recognized UTF-8 BOM is its own byte encoding proof. Keep the
    // original response intact for byte limits and identity verification.
    // This slice has no other decoder and never replaces malformed bytes.
    const bom = "\xef\xbb\xbf";
    const start: usize = if (std.mem.startsWith(u8, raw, bom)) bom.len else 0;
    const body = raw[start..];
    if (start != 0 and (std.mem.startsWith(u8, body, bom) or !std.unicode.utf8ValidateSlice(body)))
        return error.UnsupportedStylesheetEncoding;
    const prefix = "@charset \"";
    if (std.mem.startsWith(u8, body, prefix)) {
        // Preserve the exact zero-offset CSS preamble grammar. Only the
        // canonical UTF-8 label may differ in ASCII letter case.
        if (body.len < legacy.len or
            !std.ascii.eqlIgnoreCase(body[prefix.len..][0.."UTF-8".len], "UTF-8") or
            !std.mem.eql(u8, body[prefix.len + "UTF-8".len ..][0..2], "\";"))
            return error.UnsupportedStylesheetEncoding;
        return start + legacy.len;
    }
    if (start == 0 and profile == .other_document_encoding) for (body) |byte| {
        // Without a separate UTF-8 proof, a non-ASCII CSS byte can differ
        // under the parent’s fallback code page. Refuse rather than guess.
        if (byte >= 0x80) return error.UnsupportedStylesheetEncoding;
    };
    return start;
}

test "only the exact linked UTF-8 preamble is admitted for encoded HTTP documents" {
    try std.testing.expectEqual(@as(usize, "@charset \"UTF-8\";".len), try preamble("@charset \"utF-8\";div{}", .other_document_encoding));
    try std.testing.expectEqual(@as(usize, 0), try preamble("@charset \"utf-8\";div{}", .legacy));
    try std.testing.expectEqual(@as(usize, 0), try preamble(" @charset \"UTF-8\";div{}", .utf8_document));
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, preamble("@charset \"utf8\";div{}", .utf8_document));
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, preamble("@charset \"iso-8859-15\";div{}", .utf8_document));
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, preamble(".café{}", .other_document_encoding));
    try std.testing.expectEqual(@as(usize, 0), try preamble(".café{}", .utf8_document));
}

test "one checked UTF-8 BOM takes precedence over document encoding" {
    const prefix = "\xef\xbb\xbf";
    const utf8 = "/* Café */ div { color: red }";
    const prelude = "@charset \"uTf-8\";";
    for ([_]ByteInput{ .utf8_document, .other_document_encoding }) |profile| {
        try std.testing.expectEqual(prefix.len, try preamble(prefix ++ utf8, profile));
        try std.testing.expectEqual(prefix.len + prelude.len, try preamble(prefix ++ prelude ++ utf8, profile));
        try std.testing.expectError(error.UnsupportedStylesheetEncoding, preamble(prefix ++ prefix ++ utf8, profile));
        try std.testing.expectError(error.UnsupportedStylesheetEncoding, preamble(prefix ++ "/* \xe9 */", profile));
        try std.testing.expectError(error.UnsupportedStylesheetEncoding, preamble(prefix ++ "@charset \"windows-1252\";" ++ utf8, profile));
    }
    try std.testing.expectEqual(@as(usize, 0), try preamble(prefix ++ utf8, .legacy));
}

test "positive HTTP proof is independent of the HTML encoding, not a relaxation" {
    const body = "/* Café */ div { color: red }";
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, preamble(body, forTransport(.other_document_encoding, false)));
    try std.testing.expectEqual(@as(usize, 0), try preamble(body, forTransport(.other_document_encoding, true)));
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, preamble("@charset \"windows-1252\";" ++ body, forTransport(.other_document_encoding, true)));
    try std.testing.expectEqual(ByteInput.legacy, forTransport(.legacy, true));
}
