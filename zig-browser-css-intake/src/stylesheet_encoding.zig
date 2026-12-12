//! Byte prefix recognition before linked stylesheet tokenization.
const std = @import("std");

pub const ByteInput = enum {
    legacy,
    /// UTF-8 selected by the referring document or an importing sheet.
    utf8_document,
    other_document_encoding,
    // ASCII-looking raw CSS can still decode differently in a UTF-16
    // environment. Merely transcoding the referring HTML does not re-label it.
    utf16_document,
};

pub const Projection = struct {
    preamble_bytes: usize,
    import_environment: ByteInput,
};

const EncodingError = error{UnsupportedStylesheetEncoding};

/// Turn a validated response into an input view and select the fallback to
/// pass to its own imports. A raw ASCII sheet decoded using a legacy
/// environment is still a legacy-encoded CSS sheet for this purpose.
/// Neither the route nor the authorization of its raw bytes lives here.
pub fn project(raw: []const u8, environment: ByteInput, explicit_utf8: bool) EncodingError!Projection {
    const offset = try preambleWithTransport(raw, environment, explicit_utf8);
    return .{
        .preamble_bytes = offset,
        .import_environment = if ((environment == .other_document_encoding or environment == .utf16_document) and
            (offset != 0 or explicit_utf8))
            .utf8_document
        else
            environment,
    };
}

pub fn preamble(raw: []const u8, profile: ByteInput) EncodingError!usize {
    return preambleWithTransport(raw, profile, false);
}

/// Called after the raw response has passed integrity, length and UTF-8
/// validation. A proved UTF-8 transport takes precedence over in-body hints.
/// Keep the selected range as an offset into the original response.
pub fn preambleWithTransport(raw: []const u8, profile: ByteInput, explicit_utf8: bool) EncodingError!usize {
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
        // An exact preamble may be skipped without decoding its label if
        // a stronger transport declaration already proved UTF-8. In the
        // historical paths retain the canonical UTF-8-only boundary.
        const label, const bytes = try boundedLabel(body, prefix.len);
        if (!explicit_utf8 and !std.ascii.eqlIgnoreCase(label, "UTF-8"))
            return error.UnsupportedStylesheetEncoding;
        return start + bytes;
    }
    // Actual UTF-16 CSS decoding is not implemented. A lone ASCII byte
    // is not invariant under that fallback. Do not authorize this raw view.
    if (start == 0 and !explicit_utf8 and profile == .utf16_document and body.len != 0)
        return error.UnsupportedStylesheetEncoding;
    if (start == 0 and !explicit_utf8 and profile == .other_document_encoding) for (body) |byte| {
        // Without a separate UTF-8 proof, a non-ASCII CSS byte can differ
        // under the parent’s fallback code page. Refuse rather than guess.
        if (byte >= 0x80) return error.UnsupportedStylesheetEncoding;
    };
    return start;
}

fn boundedLabel(body: []const u8, label_start: usize) EncodingError!struct { []const u8, usize } {
    const bytes = body[label_start..];
    const max_label_bytes: usize = 64;
    const quote = std.mem.indexOfScalar(u8, bytes[0..@min(bytes.len, max_label_bytes + 1)], '"') orelse
        return error.UnsupportedStylesheetEncoding;
    const label = bytes[0..quote];
    if (label.len == 0 or bytes.len - quote < 2 or bytes[quote + 1] != ';')
        return error.UnsupportedStylesheetEncoding;
    for (label) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '-' and byte != '_')
            return error.UnsupportedStylesheetEncoding;
    }
    return .{ label, label_start + quote + 2 };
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

test "positive UTF-8 HTTP proof is independent of the HTML document encoding" {
    const body = "/* Café */ div { color: red }";
    const stale = "@charset \"windows-1252\";";
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, preamble(body, .other_document_encoding));
    try std.testing.expectEqual(@as(usize, 0), try preambleWithTransport(body, .other_document_encoding, true));
    try std.testing.expectEqual(@as(usize, stale.len), try preambleWithTransport(stale ++ body, .other_document_encoding, true));
    try std.testing.expectEqual(@as(usize, stale.len), try preambleWithTransport(stale ++ body, .utf8_document, true));
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, preamble(stale ++ body, .other_document_encoding));
    try std.testing.expectEqual(@as(usize, 0), try preambleWithTransport(stale ++ body, .legacy, true));
}

test "transport proof does not recognize a malformed or excessive CSS preamble" {
    const malformed = [_][]const u8{
        "@charset \"\";p{}",
        "@charset \"windows/1252\";p{}",
        "@charset \"windows-1252\" ;p{}",
        "@charset \"" ++ @as([65]u8, @splat('x')) ++ "\";p{}",
    };
    for (malformed) |raw| try std.testing.expectError(error.UnsupportedStylesheetEncoding, preambleWithTransport(raw, .other_document_encoding, true));
}

test "stylesheet encoding proof projects only its own descendant environment" {
    const declaration = "@charset \"UTF-8\";";
    const bom = "\xef\xbb\xbf";
    const ascii = "@import 'nested.css';";
    const leaf = ".café { color: red }";
    inline for ([_][]const u8{ declaration, bom, bom ++ declaration }) |marker| {
        const root = try project(marker ++ ascii, .other_document_encoding, false);
        try std.testing.expectEqual(marker.len, root.preamble_bytes);
        try std.testing.expectEqual(ByteInput.utf8_document, root.import_environment);
        const relay = try project(ascii, root.import_environment, false);
        const imported = try project(leaf, relay.import_environment, false);
        try std.testing.expectEqual(@as(usize, 0), imported.preamble_bytes);
        try std.testing.expectEqual(ByteInput.utf8_document, imported.import_environment);
        try std.testing.expectError(error.UnsupportedStylesheetEncoding, project("@charset \"windows-1252\";" ++ leaf, relay.import_environment, false));
    }
    const legacy = try project(ascii, .other_document_encoding, false);
    try std.testing.expectEqual(ByteInput.other_document_encoding, legacy.import_environment);
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, project(leaf, legacy.import_environment, false));

    const legacy_mode = try project(declaration ++ ascii, .legacy, false);
    try std.testing.expectEqual(ByteInput.legacy, legacy_mode.import_environment);
}

test "UTF-16 document fallback is distinct from ASCII-compatible legacy" {
    const css = "div{color:red}";
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, project(css, .utf16_document, false));
    try std.testing.expectEqual(ByteInput.utf16_document, (try project("", .utf16_document, false)).import_environment);
    try std.testing.expectEqual(ByteInput.other_document_encoding, (try project(css, .other_document_encoding, false)).import_environment);
    try std.testing.expectEqual(ByteInput.utf8_document, (try project(css, .utf16_document, true)).import_environment);
    const bom = "\xef\xbb\xbf";
    const prefixed = try project(bom ++ css, .utf16_document, false);
    try std.testing.expectEqual(bom.len, prefixed.preamble_bytes);
    try std.testing.expectEqual(ByteInput.utf8_document, prefixed.import_environment);
    const declared = try project("@charset \"UTF-8\";" ++ css, .utf16_document, false);
    try std.testing.expectEqual(ByteInput.utf8_document, declared.import_environment);
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, project("@charset \"UTF-16LE\";" ++ css, .utf16_document, false));
}
