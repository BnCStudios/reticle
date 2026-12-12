//! Checked HTTP HTML response to parser bytes. This owner does not fetch or
//! authorize resources: transport owns MIME, exact routes and the raw cap.
const std = @import("std");
const html = @import("browser_tree");
const html_bytes = html.byte_input;
const transport = @import("transport");
const paint = @import("painter");

pub const Decoded = struct {
    utf8: []const u8,
    encoding: html_bytes.Encoding,
    provenance: html_bytes.Provenance,

    /// The referring document's encoding still matters for CSS even when
    /// its parser input is UTF-8. Never derive authority from transcoded bytes.
    pub fn cssEnvironment(self: Decoded) @TypeOf(@as(paint.Preferences, .{}).linked_css_byte_input) {
        return switch (self.encoding) {
            .@"utf-8" => .utf8_document,
            .@"utf-16le", .@"utf-16be" => .utf16_document,
            else => .other_document_encoding,
        };
    }
};

pub fn decode(a: std.mem.Allocator, response: *const transport.DocumentResponse) !Decoded {
    const decoded = try html_bytes.decodeDocument(a, response.body, .{
        .transport_label = response.charset(),
        .fallback = .@"windows-1252",
        .max_decoded_bytes = paint.document_byte_limit,
        .meta_profile = .chromium_158_top_level,
    });
    return .{ .utf8 = decoded.utf8, .encoding = decoded.encoding, .provenance = decoded.provenance };
}

/// Until the passive journey actually owns refresh scheduling, admitting a
/// document with a pending HTTP Refresh would expose an invalid committed page.
pub fn passiveJourney(a: std.mem.Allocator, response: *const transport.DocumentResponse) !Decoded {
    if (response.refresh_present) return error.UnsupportedDocumentRefresh;
    const result = try decode(a, response);
    try requireNoAuthoredRefresh(a, result.utf8);
    return result;
}

fn requireNoAuthoredRefresh(a: std.mem.Allocator, source: []const u8) !void {
    // HTML character references cannot synthesize attribute names. Only
    // this negative prefilter avoids the extra scan. A hit is decided by the
    // decoded real HTML tree, not by raw keyword/value matching.
    if (std.ascii.findIgnoreCase(source, "http-equiv") == null) return;
    if (std.ascii.findIgnoreCase(source, "shadowrootmode") != null)
        return error.UnprovedDocumentRefresh;
    var scratch: std.heap.ArenaAllocator = .init(a);
    defer scratch.deinit();
    const rows = try html.parseDom(scratch.allocator(), source, .{});
    // The ordinary DOM excludes inert template content; nested foreign
    // markup has no HTML pragma except at actual HTML integration points.
    for (rows) |row| {
        if (row.kind != .element or !std.mem.eql(u8, row.value, "meta") or
            !std.mem.eql(u8, row.namespace orelse "", "http://www.w3.org/1999/xhtml")) continue;
        for (row.attributes) |attr| {
            if (attr.namespace != null or !std.ascii.eqlIgnoreCase(attr.name, "http-equiv")) continue;
            // Value comes from the HTML tokenizer: entity-decoded and
            // first duplicate wins. This enumerated keyword is not trimmed
            // by Chromium (verified on authored whitespace control).
            if (std.ascii.eqlIgnoreCase(attr.value, "refresh"))
                return error.UnsupportedDocumentRefresh;
            break;
        }
    }
}

test "passive document does not confuse actual HTML refresh with text or inert metadata" {
    const active = [_][]const u8{
        "<meta http-equiv=ReFrEsH content='0;url=/next'>",
        "<meta http-equiv='refr&#101;sh' content='0;url=/next'>",
        "<meta http-equiv=refresh http-equiv=content-type content='0;url=/next'>",
    };
    for (active) |source| try std.testing.expectError(error.UnsupportedDocumentRefresh, requireNoAuthoredRefresh(std.testing.allocator, source));
    const passive = [_][]const u8{
        "<!-- <META HtTp-eQuIv=Refresh content='0;url=/next'> -->",
        "<template><meta http-equiv=refresh content='0;url=/next'></template>",
        "<meta http-equiv=content-type http-equiv=refresh content='text/html; charset=utf-8'>",
        "<meta http-equiv=' refresh ' content='0;url=/next'>",
    };
    for (passive) |source| try requireNoAuthoredRefresh(std.testing.allocator, source);
}
