//! Splices for the bounded parser-write host. Existing token slices stay valid:
//! the document arena owns all stream generations until parsing completes.
const std = @import("std");
const Span = @import("tokenizer.zig").Span;

pub const max_scripts = 8;
pub const max_inserted = 16 * 1024;

pub const Source = union(enum) {
    original: Span,
    inserted: struct { write: u8, span: Span },
    mixed,
};

const Edit = struct { at: usize, len: usize };

pub const Input = struct {
    current_len: usize,
    inserted_len: usize = 0,
    edits: std.ArrayList(Edit) = .empty,

    pub fn deinit(input: *Input, a: std.mem.Allocator) void {
        input.edits.deinit(a);
    }

    pub fn splice(input: *Input, a: std.mem.Allocator, source: []const u8, at: usize, bytes: []const u8, limit: usize) ![]const u8 {
        if (source.len != input.current_len or at > source.len) return error.InvalidParserSource;
        if (bytes.len == 0) return source;
        if (input.edits.items.len == max_scripts) return error.ParserScriptLimit;
        if (source.len > limit or bytes.len > limit - source.len or bytes.len > max_inserted - input.inserted_len) return error.InputTooLarge;
        if (!std.unicode.utf8ValidateSlice(bytes)) return error.InvalidUtf8;
        const result = try a.alloc(u8, source.len + bytes.len);
        errdefer a.free(result);
        @memcpy(result[0..at], source[0..at]);
        @memcpy(result[at..][0..bytes.len], bytes);
        @memcpy(result[at + bytes.len ..], source[at..]);
        try input.edits.append(a, .{ .at = at, .len = bytes.len });
        input.current_len = result.len;
        input.inserted_len += bytes.len;
        return result;
    }

    /// Resolve a nonempty parser-token span at final cursor coordinates.
    /// Parser writes never splice earlier than the current tokenizer cursor.
    /// Only wholly contiguous bytes get a local coordinate. Mixed spans are
    /// not primary-source proof even if the resulting tag looks original.
    pub fn locate(input: Input, expanded: Span) ?Source {
        if (expanded.start >= expanded.end or expanded.end > input.current_len) return null;
        var where = expanded;
        var i = input.edits.items.len;
        while (i != 0) {
            i -= 1;
            const edit = input.edits.items[i];
            if (where.end <= edit.at) continue;
            const inserted_end = edit.at + edit.len;
            if (where.start >= inserted_end) {
                where = .{ .start = where.start - edit.len, .end = where.end - edit.len };
            } else if (where.start >= edit.at and where.end <= inserted_end) {
                return .{ .inserted = .{ .write = @intCast(i + 1), .span = .{ .start = where.start - edit.at, .end = where.end - edit.at } } };
            } else return .mixed;
        }
        return .{ .original = where };
    }
};

test "nested splices preserve the exact owning stream and reject mixed spans" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var input: Input = .{ .current_len = 2 };
    defer input.deinit(a);
    const outer = try input.splice(a, "ab", 1, "CD", 10);
    const nested = try input.splice(a, outer, 2, "XYZ", 10);
    try std.testing.expectEqualStrings("aCXYZDb", nested);
    try std.testing.expectEqualDeep(Source{ .inserted = .{ .write = 1, .span = .{ .start = 1, .end = 2 } } }, input.locate(.{ .start = 5, .end = 6 }).?);
    try std.testing.expectEqualDeep(Source{ .original = .{ .start = 1, .end = 2 } }, input.locate(.{ .start = 6, .end = 7 }).?);
    try std.testing.expectEqualDeep(Source{ .inserted = .{ .write = 2, .span = .{ .start = 0, .end = 3 } } }, input.locate(.{ .start = 2, .end = 5 }).?);
    try std.testing.expectEqual(Source.mixed, input.locate(.{ .start = 1, .end = 7 }).?);
    try std.testing.expect(input.locate(.{ .start = 6, .end = 8 }) == null);
    try std.testing.expect(input.locate(.{ .start = 2, .end = 2 }) == null);
    try std.testing.expectError(error.InputTooLarge, input.splice(a, nested, 7, "too long", 10));
    try std.testing.expectError(error.InvalidUtf8, input.splice(a, nested, 7, "\xff", 10));
    try std.testing.expectEqual(@as(usize, 7), input.current_len);
    try std.testing.expectEqual(@as(usize, 2), input.edits.items.len);
}
