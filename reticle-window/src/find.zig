//! Finds text in what a page paints, so hidden text is not found and text of its own boxes is.
const std = @import("std");
const engine_mod = @import("engine");
const paint = @import("paint.zig");

/// More are not looked for.
pub const max_found = 1000;

/// Parts of one place, when several texts make it up, follow each other in `marks`.
pub const Found = struct {
    marks: std.ArrayList(paint.Mark) = .empty,
    /// The first mark of each place.
    places: std.ArrayList(usize) = .empty,

    pub fn deinit(self: *Found, gpa: std.mem.Allocator) void {
        self.marks.deinit(gpa);
        self.places.deinit(gpa);
        self.* = undefined;
    }

    pub fn marksOf(self: *const Found, place: usize) []paint.Mark {
        const end = if (place + 1 < self.places.items.len) self.places.items[place + 1] else self.marks.items.len;
        return self.marks.items[self.places.items[place]..end];
    }
};

/// Where a piece of `text` comes from.
const Piece = struct { start: usize, command: usize };

/// Capitals and small letters are the same.
pub fn search(gpa: std.mem.Allocator, engine: *engine_mod.BrowserEngine, wanted: []const u8) !Found {
    var found: Found = .{};
    errdefer found.deinit(gpa);
    const needle = try gpa.dupe(u8, wanted);
    defer gpa.free(needle);
    fold(needle);
    if (std.mem.trim(u8, needle, " ").len == 0) return found;

    const page = try engine.ensureLayout();
    const commands = page.render_list.commands.items;
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    var pieces: std.ArrayList(Piece) = .empty;
    defer pieces.deinit(gpa);
    var last: ?usize = null;
    for (commands, 0..) |*command, i| {
        if (command.kind != .draw_text or command.text.len == 0) continue;
        if (last) |before| if (!continues(&commands[before], command)) try text.append(gpa, ' ');
        try pieces.append(gpa, .{ .start = text.items.len, .command = i });
        try text.appendSlice(gpa, command.text);
        last = i;
    }
    fold(text.items);

    const measurer = page.textMeasurer();
    var from: usize = 0;
    var piece: usize = 0;
    while (found.places.items.len < max_found) {
        const at = std.mem.indexOfPos(u8, text.items, from, needle) orelse break;
        const end = at + needle.len;
        from = end;
        while (piece + 1 < pieces.items.len and pieces.items[piece + 1].start <= at) piece += 1;
        try found.places.append(gpa, found.marks.items.len);
        for (pieces.items[piece..]) |part| {
            if (part.start >= end) break;
            const command = &commands[part.command];
            const first = @max(at, part.start) - part.start;
            const stop = @min(end - part.start, command.text.len);
            if (first >= stop) continue;
            var rect = command.rect;
            if (command.line == .horizontal_tb) {
                const a = measurer.clusterX(command.text, first, command.font);
                const b = measurer.clusterX(command.text, stop, command.font);
                rect.x += @min(a, b);
                rect.w = @abs(b - a);
            }
            try found.marks.append(gpa, .{ .command = part.command, .rect = rect });
        }
    }
    return found;
}

/// Whether two texts are one, such as when a part of a word is bold.
fn continues(a: anytype, b: @TypeOf(a)) bool {
    const slack = 0.25 * @min(a.rect.h, b.rect.h);
    return a.line == .horizontal_tb and b.line == .horizontal_tb and @abs(a.rect.y + a.baseline - b.rect.y - b.baseline) < @max(1, slack) and @abs(b.rect.x - a.rect.right()) < 1;
}

/// Makes capitals small, in place. Only letters whose two forms are as long as each other, which are those
/// of Latin, Greek and Cyrillic that people type.
pub fn fold(text: []u8) void {
    var i: usize = 0;
    while (i < text.len) {
        const len = std.unicode.utf8ByteSequenceLength(text[i]) catch 1;
        if (len == 1) text[i] = std.ascii.toLower(text[i]);
        if (len == 2 and i + 2 <= text.len) if (std.unicode.utf8Decode2(text[i..][0..2].*)) |c| {
            _ = std.unicode.utf8Encode(small(c), text[i..][0..2]) catch unreachable;
        } else |_| {};
        i += len;
    }
}

fn small(c: u21) u21 {
    return switch (c) {
        0xd7 => c,
        0xc0...0xd6, 0xd8...0xde, 0x391...0x3a1, 0x3a3...0x3ab, 0x410...0x42f => c + 32,
        0x400...0x40f => c + 80,
        // Pairs of a capital with an even number and the small one after it.
        0x100...0x12f, 0x132...0x137, 0x14a...0x177, 0x460...0x481, 0x48a...0x4bf, 0x4d0...0x52f => c | 1,
        // The same with an odd number.
        0x139...0x148, 0x179...0x17e, 0x4c1...0x4ce => c + (c & 1),
        else => c,
    };
}
