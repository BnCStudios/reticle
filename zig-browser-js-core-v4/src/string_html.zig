//! ECMAScript Annex B CreateHTML operates on strings, not on the DOM.
//! It escapes only U+0022 in attribute values; it is not an HTML sanitizer.
const std = @import("std");

const Error = error{ WorkLimit, StringLimit };

pub const Wrapper = struct {
    tag: []const u8,
    attribute: ?[]const u8 = null,

    const quote = "&quot;";

    /// Inputs are already canonical WTF-8, and the output is private to
    /// the caller until success. Every boundary has an ASCII delimiter.
    pub fn write(self: Wrapper, contents: []const u8, value: []const u8, out: []u8, fuel: *usize) Error!usize {
        var size = 5 +| self.tag.len *| 2 +| contents.len;
        if (self.attribute) |name| {
            size +|= 4 +| name.len +| value.len;
            if (size > out.len) return error.StringLimit;
            if (size > fuel.*) return error.WorkLimit;
            size +|= std.mem.countScalar(u8, value, '"') *| (quote.len - 1);
        }
        if (size > out.len) return error.StringLimit;
        if (size > fuel.*) return error.WorkLimit;
        fuel.* -= size;

        var writer = std.Io.Writer.fixed(out[0..size]);
        self.render(&writer, contents, value) catch return error.StringLimit;
        return writer.buffered().len;
    }

    fn render(self: Wrapper, writer: *std.Io.Writer, contents: []const u8, value: []const u8) std.Io.Writer.Error!void {
        try writer.writeAll("<");
        try writer.writeAll(self.tag);
        if (self.attribute) |name| {
            try writer.writeAll(" ");
            try writer.writeAll(name);
            try writer.writeAll("=\"");
            // U+0022 never occurs inside a WTF-8 multibyte sequence.
            var parts = std.mem.splitScalar(u8, value, '"');
            try writer.writeAll(parts.first());
            while (parts.next()) |part| {
                try writer.writeAll(quote);
                try writer.writeAll(part);
            }
            try writer.writeAll("\"");
        }
        try writer.writeAll(">");
        try writer.writeAll(contents);
        try writer.writeAll("</");
        try writer.writeAll(self.tag);
        try writer.writeAll(">");
    }
};

test "CreateHTML exact byte budget includes every expanded quote and both tags" {
    const link = Wrapper{ .tag = "a", .attribute = "href" };
    const want = "<a href=\"&quot;&quot;🐝&quot;\">X</a>";
    var output: [want.len]u8 = @splat('!');
    var left: usize = want.len - 1;
    try std.testing.expectError(error.WorkLimit, link.write("X", "\"\"🐝\"", &output, &left));
    left = want.len;
    try std.testing.expectError(error.StringLimit, link.write("X", "\"\"🐝\"", output[0 .. want.len - 1], &left));
    try std.testing.expect(std.mem.allEqual(u8, &output, '!'));
    const n = try link.write("X", "\"\"🐝\"", &output, &left);
    try std.testing.expectEqualStrings(want, output[0..n]);
    try std.testing.expectEqual(@as(usize, 0), left);
}
