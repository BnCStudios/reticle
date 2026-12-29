//! Reads what this package writes, only for its tests.

const std = @import("std");
const testing = std.testing;

pub const Reader = struct {
    arena: std.mem.Allocator,
    bytes: []const u8,
    /// The start of each object, by its number.
    starts: []const usize,

    pub fn init(arena: std.mem.Allocator, bytes: []const u8) !Reader {
        try testing.expect(std.mem.startsWith(u8, bytes, "%PDF-1.7\n"));
        try testing.expect(std.mem.endsWith(u8, bytes, "\n%%EOF\n"));
        const last = std.mem.findLast(u8, bytes, "startxref\n").? + 10;
        const table = bytes[try std.fmt.parseInt(usize, bytes[last .. bytes.len - 7], 10)..];
        var lines = std.mem.splitScalar(u8, table, '\n');
        try testing.expectEqualStrings("xref", lines.next().?);
        const count = try std.fmt.parseInt(usize, lines.next().?[2..], 10);
        const starts = try arena.alloc(usize, count);
        for (starts, 0..) |*start, i| {
            const line = lines.next().?;
            // Readers jump through the table.
            try testing.expectEqual(19, line.len);
            start.* = try std.fmt.parseInt(usize, line[0..10], 10);
            const head = try std.fmt.allocPrint(arena, "{d} 0 obj\n", .{i});
            if (i > 0) try testing.expect(std.mem.startsWith(u8, bytes[start.*..], head));
        }
        return .{ .arena = arena, .bytes = bytes, .starts = starts };
    }

    pub fn object(self: *const Reader, number: usize) []const u8 {
        const rest = self.bytes[self.starts[number]..];
        return rest[0..std.mem.find(u8, rest, "\nendobj\n").?];
    }

    /// The object that `key` names in `text`.
    pub fn named(self: *const Reader, text: []const u8, key: []const u8) ![]const u8 {
        const rest = text[(std.mem.find(u8, text, key) orelse return error.Missing) + key.len ..];
        const start = std.mem.findAny(u8, rest, "0123456789").?;
        const end = std.mem.findScalarPos(u8, rest, start, ' ').?;
        return self.object(try std.fmt.parseInt(usize, rest[start..end], 10));
    }

    pub fn stream(self: *const Reader, text: []const u8) ![]const u8 {
        const start = std.mem.find(u8, text, "\nstream\n").? + 8;
        const from = std.mem.find(u8, text, "/Length ").? + 8;
        const len = try std.fmt.parseInt(usize, text[from..std.mem.findScalarPos(u8, text, from, '>').?], 10);
        try testing.expectEqualStrings("\nendstream", text[start + len ..]);
        var in: std.Io.Reader = .fixed(text[start..][0..len]);
        const window = try self.arena.alloc(u8, std.compress.flate.max_window_len);
        var out: std.compress.flate.Decompress = .init(&in, .zlib, window);
        return out.reader.allocRemaining(self.arena, .unlimited);
    }

    pub fn pageCount(self: *const Reader) usize {
        return std.mem.count(u8, self.bytes, "/Type/Page/");
    }

    /// The object of a page, from 0.
    pub fn page(self: *const Reader, index: usize) []const u8 {
        // Fonts, states and the list of the pages come first.
        return self.object(4 + index);
    }

    pub fn drawing(self: *const Reader, index: usize) ![]const u8 {
        return self.stream(try self.named(self.page(index), "/Contents "));
    }

    /// What the texts of a page say, as its fonts tell it, each on its own line.
    pub fn textOf(self: *const Reader, index: usize) ![]const u8 {
        const drawn = try self.drawing(index);
        var out: std.ArrayList(u8) = .empty;
        var texts = std.mem.splitSequence(u8, drawn, "BT /F");
        _ = texts.next();
        while (texts.next()) |part| {
            const end = std.mem.findScalar(u8, part, ' ').?;
            const font = try self.named(self.object(1), try std.fmt.allocPrint(self.arena, "/F{s} ", .{part[0..end]}));
            const map = try self.stream(try self.named(font, "/ToUnicode "));
            const letters = part[std.mem.findScalar(u8, part, '[').? + 1 .. std.mem.find(u8, part, "] TJ").?];
            var strings = std.mem.splitScalar(u8, letters, '<');
            while (strings.next()) |string| {
                const codes = string[0 .. std.mem.findScalar(u8, string, '>') orelse continue];
                var at: usize = 0;
                while (at < codes.len) : (at += 4) {
                    const key = try std.fmt.allocPrint(self.arena, "\n<{s}> <", .{codes[at..][0..4]});
                    const place = std.mem.find(u8, map, key).? + key.len;
                    const wide = map[place..std.mem.findScalarPos(u8, map, place, '>').?];
                    var i: usize = 0;
                    while (i < wide.len) : (i += 4) {
                        var buffer: [4]u8 = undefined;
                        try out.appendSlice(self.arena, buffer[0..try std.unicode.utf8Encode(try std.fmt.parseInt(u21, wide[i..][0..4], 16), &buffer)]);
                    }
                }
            }
            try out.append(self.arena, '\n');
        }
        return out.items;
    }
};
