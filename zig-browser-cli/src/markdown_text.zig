//! The text of a Markdown document as it grows: white space, the starts of lines, and characters that
//! would mean something.

const std = @import("std");

pub const Text = struct {
    gpa: std.mem.Allocator,
    out: std.ArrayList(u8) = .empty,
    /// What stands between the text so far and whatever comes next.
    gap: Gap = .none,
    /// All on one line.
    is_flat: bool = false,
    /// Whether white space came before the first character.
    starts_with_gap: bool = false,
    /// What each line begins with, for the lists and quotes around it.
    prefix: std.ArrayList(u8) = .empty,
    /// What the next line begins with instead of the end of `prefix`: marks of items that have no text yet.
    pending: std.ArrayList(u8) = .empty,
    /// Where the last closing mark ended.
    closed: ?usize = null,

    pub const Gap = enum(u8) { none, space, line, block };

    pub fn deinit(self: *Text) void {
        self.out.deinit(self.gpa);
        self.prefix.deinit(self.gpa);
        self.pending.deinit(self.gpa);
    }

    pub fn leave(self: *Text, gap: Gap) void {
        // Nothing comes between the mark of an item and its text.
        if (self.pending.items.len > 0 and self.gap != .none) return;
        if (@backingInt(gap) > @backingInt(self.gap)) self.gap = gap;
    }

    pub const Mark = struct { prefix: usize, pending: usize };

    /// Begins an item or a quote. Its first line begins with `first`, the others with `rest`, which is as
    /// long. It shows only once there is text.
    pub fn open(self: *Text, first: []const u8, rest: []const u8) !Mark {
        std.debug.assert(first.len == rest.len);
        const mark: Mark = .{ .prefix = self.prefix.items.len, .pending = self.pending.items.len };
        if (self.is_flat) return mark;
        try self.prefix.appendSlice(self.gpa, rest);
        errdefer self.prefix.items.len = mark.prefix;
        try self.pending.appendSlice(self.gpa, first);
        if (self.gap == .none) self.gap = .line;
        return mark;
    }

    pub fn close(self: *Text, mark: Mark) void {
        self.prefix.items.len = mark.prefix;
        self.pending.items.len = @min(self.pending.items.len, mark.pending);
    }

    pub fn isInItem(self: *const Text) bool {
        return self.prefix.items.len > 0 and self.prefix.items[self.prefix.items.len - 1] == ' ' and !std.mem.endsWith(u8, self.prefix.items, "> ");
    }

    /// Ends the gap. Whether a line begins here.
    fn begin(self: *Text) !bool {
        const gap = self.gap;
        self.gap = .none;
        const is_first = self.out.items.len == 0;
        if (is_first) self.starts_with_gap = gap != .none;
        if (self.is_flat) {
            if (!is_first and gap != .none) try self.out.append(self.gpa, ' ');
            return false;
        }
        if (!is_first) switch (gap) {
            .none => return false,
            .space => {
                try self.out.append(self.gpa, ' ');
                return false;
            },
            // Two spaces end a line and not the paragraph.
            .line => try self.out.appendSlice(self.gpa, if (self.pending.items.len > 0) "\n" else "  \n"),
            .block => {
                const outer = self.prefix.items[0 .. self.prefix.items.len - self.pending.items.len];
                try self.out.append(self.gpa, '\n');
                try self.out.appendSlice(self.gpa, std.mem.trimEnd(u8, outer, " "));
                try self.out.append(self.gpa, '\n');
            },
        };
        try self.out.appendSlice(self.gpa, self.prefix.items[0 .. self.prefix.items.len - self.pending.items.len]);
        try self.out.appendSlice(self.gpa, self.pending.items);
        self.pending.clearRetainingCapacity();
        return true;
    }

    /// Text that is Markdown already, without a line break.
    pub fn raw(self: *Text, text: []const u8) !void {
        if (text.len == 0) return;
        _ = try self.begin();
        try self.out.appendSlice(self.gpa, text);
    }

    /// A line of its own, as it is.
    pub fn line(self: *Text, text: []const u8) !void {
        try self.out.append(self.gpa, '\n');
        const prefix = if (text.len == 0) std.mem.trimEnd(u8, self.prefix.items, " ") else self.prefix.items;
        try self.out.appendSlice(self.gpa, prefix);
        try self.out.appendSlice(self.gpa, text);
    }

    pub fn rule(self: *Text) !void {
        if (self.is_flat) return self.leave(.space);
        self.leave(.block);
        try self.raw("---");
        self.leave(.block);
    }

    /// Text of the page.
    pub fn write(self: *Text, text: []const u8) !void {
        var i: usize = 0;
        while (i < text.len) {
            const c = text[i];
            // A space that keeps words together is one like others here.
            const is_wide = std.mem.startsWith(u8, text[i..], "\u{a0}");
            if (is_wide or std.ascii.isWhitespace(c)) {
                self.leave(.space);
                i += if (is_wide) 2 else 1;
                continue;
            }
            const is_new = if (self.gap != .none or self.out.items.len == 0) try self.begin() else false;
            if (is_new) {
                const length = startOfLine(text[i..]);
                if (length > 0) {
                    // Before the last character, such as the dot of `1.`.
                    try self.out.appendSlice(self.gpa, text[i..][0 .. length - 1]);
                    try self.out.append(self.gpa, '\\');
                    try self.out.append(self.gpa, text[i + length - 1]);
                    i += length;
                    continue;
                }
            }
            if (isMarkup(text, i)) try self.out.append(self.gpa, '\\');
            try self.out.append(self.gpa, c);
            i += 1;
        }
    }

    fn isMarkup(text: []const u8, i: usize) bool {
        const next = if (i + 1 < text.len) text[i + 1] else ' ';
        return switch (text[i]) {
            '\\', '`', '*', '[', ']' => true,
            // Within a word it means nothing.
            '_' => i == 0 or !std.ascii.isAlphanumeric(text[i - 1]) or !std.ascii.isAlphanumeric(next),
            '~' => next == '~',
            '<' => std.ascii.isAlphabetic(next) or next == '/' or next == '!' or next == '?',
            '&' => std.ascii.isAlphabetic(next) or next == '#',
            else => false,
        };
    }

    /// How much of the text would be the mark of a heading, an item, a quote or a line.
    fn startOfLine(text: []const u8) usize {
        const end = for (text, 0..) |c, i| {
            if (std.ascii.isWhitespace(c)) break i;
        } else text.len;
        const word = text[0..end];
        if (word[0] == '>') return 1;
        if (word[0] == '#') return if (std.mem.allEqual(u8, word, '#') and word.len <= 6) 1 else 0;
        if (word[0] == '+' or word[0] == '-' or word[0] == '=') return if (word.len == 1 or std.mem.allEqual(u8, word, word[0])) 1 else 0;
        if (word.len >= 2 and word.len <= 10 and (word[word.len - 1] == '.' or word[word.len - 1] == ')')) {
            for (word[0 .. word.len - 1]) |c| if (!std.ascii.isDigit(c)) return 0;
            return word.len;
        }
        return 0;
    }
};

test "text that looks like Markdown" {
    const gpa = std.testing.allocator;
    for ([_][2][]const u8{
        .{ "  one \n two\u{a0}\u{a0}three ", "one two three" },
        .{ "# no", "\\# no" },
        .{ "#tag", "#tag" },
        .{ "- no", "\\- no" },
        .{ "-5", "-5" },
        .{ "---", "\\---" },
        .{ "12. May", "12\\. May" },
        .{ "3.5", "3.5" },
        .{ "> a", "\\> a" },
        .{ "a * b_c _d_ [1] `x` \\", "a \\* b_c \\_d\\_ \\[1\\] \\`x\\` \\\\" },
        .{ "a < b <b> &amp; & c ~5 ~~no", "a < b \\<b> \\&amp; & c ~5 \\~~no" },
    }) |case| {
        var text: Text = .{ .gpa = gpa };
        defer text.deinit();
        try text.write(case[0]);
        try std.testing.expectEqualStrings(case[1], text.out.items);
    }
}
