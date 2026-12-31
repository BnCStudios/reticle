//! Script data, escaped script data and double-escaped script data.
//! The tokenizer handles the actual end tag, including any attributes.

const std = @import("std");

pub const Scan = struct {
    /// Offset of the first appropriate end tag, once its name delimiter is known.
    end: ?usize = null,
    /// Bytes of script text that can be emitted before restarting in script data.
    safe: usize,
};

/// HTML §13.2.5.15–31. The escape transitions always look for "script",
/// while the appropriate end tag depends on the last start tag.
pub fn scan(text: []const u8, tag: []const u8) Scan {
    if (tag.len == 0) return .{ .safe = text.len };
    for (tag) |c| if (!std.ascii.isAlphabetic(c)) return .{ .safe = text.len };

    var escape_start: ?usize = null;
    var double_escaped = false;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        // Both dash-dash states return to script data on '>'. The two
        // dashes from the opening "<!--" count, including in "<!-->".
        if (escape_start != null and text[i] == '>' and text[i - 1] == '-' and text[i - 2] == '-') {
            escape_start = null;
            double_escaped = false;
            continue;
        }
        if (text[i] != '<') continue;
        const tail = text[i + 1 ..];
        if (escape_start == null) {
            if (std.mem.startsWith(u8, tail, "!--")) {
                escape_start = i;
                i += 3;
                continue;
            }
            if (std.mem.startsWith(u8, "!--", tail)) return .{ .safe = i };
        } else if (double_escaped) {
            // A matching "</script" here only exits the double escape.
            if (matches(tail, "/script")) double_escaped = false;
            continue;
        } else if (matches(tail, "script")) {
            double_escaped = true;
            continue;
        }

        if (tail.len == 0 or tail[0] != '/') continue;
        const name = tail[1..];
        if (matches(name, tag)) return .{ .end = i, .safe = i };
        if (std.ascii.startsWithIgnoreCase(tag, name)) return .{ .safe = escape_start orelse i };
    }
    return .{ .safe = escape_start orelse text.len };
}

fn matches(text: []const u8, name: []const u8) bool {
    if (text.len <= name.len or !std.ascii.startsWithIgnoreCase(text, name)) return false;
    return switch (text[name.len]) {
        ' ', '\t', '\n', '\r', '\x0c', '/', '>' => true,
        else => false,
    };
}

test "script data requires an appropriate end tag and a delimiter" {
    try std.testing.expect(scan("</script>", "").end == null);
    try std.testing.expect(scan("</script", "script").end == null);
    try std.testing.expect(scan("</script!></scriptX>", "script").end == null);
    try std.testing.expectEqual(1, scan("X</sCript ", "script").end.?);
    try std.testing.expectEqual(1, scan("X</ScRipT/", "script").end.?);
    try std.testing.expectEqual(4, scan("<!--</script>", "script").end.?);
}

test "a script escape can hide an end tag until double-escaped text ends" {
    const bodies = [_][]const u8{
        "<script>",
        "<!--><script>",
        "<!--<scriptx>",
        "<!--<ScRiPt/abc></SCRIPT \n>still escaped",
        "<!--<script></scriptX></script>tail",
        "<!--<script>---><script>",
        "<!--<script>--!></script>tail",
        "<!--<script></script><script></script>",
    };
    for (bodies) |body| {
        var buf: [128]u8 = undefined;
        const text = try std.fmt.bufPrint(&buf, "{s}</script>", .{body});
        try std.testing.expectEqual(body.len, scan(text, "script").end.?);
    }
    const other = "<!--<script></other></script>";
    try std.testing.expectEqual(other.len, scan(other ++ "</other>", "other").end.?);
}

test "script data can resume at each safe prefix across escape and end-tag splits" {
    const body = "a<!--<script>--><!---->b<!--<script>c</script>d";
    const text = body ++ "</ScRiPt attr>";
    for (0..text.len + 1) |cut| {
        const first = scan(text[0..cut], "script");
        try std.testing.expect(first.safe <= cut and first.safe <= body.len);
        const resumed = scan(text[first.safe..], "script");
        try std.testing.expectEqual(body.len, first.safe + resumed.end.?);
    }
    try std.testing.expectEqual(1, scan("a<!-", "script").safe);
    try std.testing.expectEqual(1, scan("a</ScRi", "script").safe);
    try std.testing.expectEqual(1, scan("a<!--<script></script>", "script").safe);
    try std.testing.expectEqual(8, scan("a<!---->", "script").safe);
}
