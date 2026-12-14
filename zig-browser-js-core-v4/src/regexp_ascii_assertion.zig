//! Zero-width RegExp assertions for the existing ASCII subject domain.
//! Word membership does not acquire extra characters unless both Unicode
//! and ignoreCase are set; Unicode modes are not admitted here.
const std = @import("std");

pub const Kind = enum { input_start, input_end, word_boundary, nonword_boundary };

pub const Context = struct {
    input_start: bool = false,
    input_end: bool = false,
    word_crossing: bool = false,

    pub fn at(subject: []const u8, position: usize, multiline: bool) Context {
        std.debug.assert(position <= subject.len);
        const previous: ?u8 = if (position == 0) null else subject[position - 1];
        const next: ?u8 = if (position == subject.len) null else subject[position];
        return .{
            .input_start = previous == null or (multiline and isLineTerminator(previous)),
            .input_end = next == null or (multiline and isLineTerminator(next)),
            .word_crossing = isWord(previous) != isWord(next),
        };
    }

    pub fn matches(self: Context, kind: Kind) bool {
        return switch (kind) {
            .input_start => self.input_start,
            .input_end => self.input_end,
            .word_boundary => self.word_crossing,
            .nonword_boundary => !self.word_crossing,
        };
    }
};

fn isLineTerminator(byte: ?u8) bool {
    return byte == '\r' or byte == '\n';
}

fn isWord(byte: ?u8) bool {
    return if (byte) |c| std.ascii.isAlphanumeric(c) or c == '_' else false;
}
