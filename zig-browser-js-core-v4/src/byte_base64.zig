//! ECMAScript Uint8Array Base64 conversion over borrowed UTF-8/WTF-8 source and
//! caller-owned scratch. No observable JS operations or allocation here.
const std = @import("std");

pub const Alphabet = enum { base64, base64url };
pub const Last = enum { loose, strict, stop };
pub const Status = enum { done, syntax, work_limit };
pub const Decode = struct {
    status: Status = .done,
    read: usize = 0,
    written: usize = 0,
    steps: usize = 0,
};

fn sextet(ch: u8, alphabet: Alphabet) ?u8 {
    return switch (ch) {
        'A'...'Z' => ch - 'A',
        'a'...'z' => ch - 'a' + 26,
        '0'...'9' => ch - '0' + 52,
        '+', '-' => if (ch == (if (alphabet == .base64) @as(u8, '+') else '-')) 62 else null,
        '/', '_' => if (ch == (if (alphabet == .base64) @as(u8, '/') else '_')) 63 else null,
        else => null,
    };
}

const Cursor = struct {
    input: []const u8,
    limit: usize,
    index: usize = 0,

    fn next(self: *Cursor) error{WorkLimit}!?u8 {
        while (self.index < self.input.len) {
            if (self.index == self.limit) return error.WorkLimit;
            const ch = self.input[self.index];
            self.index += 1;
            switch (ch) {
                '\t', '\n', '\x0c', '\r', ' ' => continue,
                else => return ch,
            }
        }
        return null;
    }
};

fn finalChunk(chunk: u24, n: u3, strict: bool, output: []u8) bool {
    const extra = if (n == 2) chunk & 15 else chunk & 3;
    if (strict and extra != 0) return false;
    const aligned = chunk << (if (n == 2) @as(u5, 12) else 6);
    output[0] = @truncate(aligned >> 16);
    if (n == 3) output[1] = @truncate(aligned >> 8);
    return true;
}

/// Any successfully consumed prefix is ASCII, hence byte indices are also JS
/// code-unit offsets. Whitespace beyond a full destination is not consumed.
pub fn decode(input: []const u8, output: []u8, alphabet: Alphabet, last: Last, max_steps: usize) Decode {
    var result = Decode{};
    if (output.len == 0) return result;
    var cursor = Cursor{ .input = input, .limit = max_steps };
    var chunk: u24 = 0;
    var n: u3 = 0;
    while (true) {
        const status: Status = decode_step: {
            const ch = cursor.next() catch break :decode_step .work_limit;
            if (ch == null or ch.? == '=') {
                if (ch == null and n == 0) {
                    result.read = cursor.index;
                    break :decode_step .done;
                }
                if (ch == null) {
                    if (last == .stop) break :decode_step .done;
                    if (last == .strict or n == 1) break :decode_step .syntax;
                } else {
                    if (n < 2) break :decode_step .syntax;
                    const after = cursor.next() catch break :decode_step .work_limit;
                    if (n == 2 and after == null and last == .stop) break :decode_step .done;
                    if (n == 2) {
                        if (after != '=' or (cursor.next() catch break :decode_step .work_limit) != null)
                            break :decode_step .syntax;
                    } else if (after != null) {
                        break :decode_step .syntax;
                    }
                }
                if (!finalChunk(chunk, n, last == .strict, output[result.written..]))
                    break :decode_step .syntax;
                result.written += n - 1;
                result.read = cursor.index;
                break :decode_step .done;
            }
            const digit = sextet(ch.?, alphabet) orelse break :decode_step .syntax;
            if (output.len - result.written == n -| 1) break :decode_step .done;
            chunk = chunk << 6 | digit;
            n += 1;
            if (n < 4) continue;
            output[result.written] = @truncate(chunk >> 16);
            output[result.written + 1] = @truncate(chunk >> 8);
            output[result.written + 2] = @truncate(chunk);
            result.written += 3;
            result.read = cursor.index;
            if (result.written == output.len) break :decode_step .done;
            chunk = 0;
            n = 0;
            continue;
        };
        result.status = status;
        result.steps = cursor.index;
        return result;
    }
}

pub fn encoder(alphabet: Alphabet, omit_padding: bool) std.base64.Base64Encoder {
    return switch (alphabet) {
        .base64 => if (omit_padding) std.base64.standard_no_pad.Encoder else std.base64.standard.Encoder,
        .base64url => if (omit_padding) std.base64.url_safe_no_pad.Encoder else std.base64.url_safe.Encoder,
    };
}

test "read counts, chunk capacity and trailing validation" {
    var b: [8]u8 = @splat(0);
    try std.testing.expectEqual(Decode{ .read = 6, .written = 3, .steps = 6 }, decode(" Zm9 v !!", b[0..3], .base64, .loose, 20));
    try std.testing.expectEqualStrings("foo", b[0..3]);
    try std.testing.expectEqual(Decode{ .steps = 3 }, decode("Zm9!", b[0..1], .base64, .loose, 20));
    try std.testing.expectEqual(Decode{ .status = .syntax, .steps = 3 }, decode("Zg!", b[0..1], .base64, .loose, 20));
    try std.testing.expectEqual(Decode{ .read = 7, .written = 1, .steps = 7 }, decode(" Zg= = ", b[0..1], .base64, .strict, 20));
    try std.testing.expectEqualStrings("f", b[0..1]);
    try std.testing.expectEqual(Decode{ .read = 4, .written = 3, .steps = 9 }, decode("Zm9v Zg= ", &b, .base64, .stop, 20));
    try std.testing.expectEqual(Decode{ .status = .syntax, .read = 4, .written = 3, .steps = 8 }, decode("Zm9v Zh=", &b, .base64, .strict, 20));
    try std.testing.expectEqualStrings("foo", b[0..3]);
}

test "strict padding, URL alphabet, unicode whitespace and fuel" {
    var b: [8]u8 = @splat(0);
    try std.testing.expectEqual(Decode{ .status = .syntax, .steps = 4 }, decode("Zh==", &b, .base64, .strict, 20));
    try std.testing.expectEqual(Decode{ .read = 4, .written = 1, .steps = 4 }, decode("Zh==", &b, .base64, .loose, 20));
    try std.testing.expectEqual(Decode{ .read = 4, .written = 2, .steps = 4 }, decode("-_8=", &b, .base64url, .strict, 20));
    try std.testing.expectEqualSlices(u8, &.{ 251, 255 }, b[0..2]);
    try std.testing.expectEqual(Decode{ .status = .syntax, .steps = 1 }, decode("+/8=", &b, .base64url, .strict, 20));
    try std.testing.expectEqual(Decode{ .status = .syntax, .steps = 5, .read = 4, .written = 3 }, decode("Zm9v\u{00a0}", &b, .base64, .loose, 20));
    try std.testing.expectEqual(Decode{ .status = .work_limit, .steps = 5, .read = 4, .written = 3 }, decode("Zm9v Zg", &b, .base64, .loose, 5));
    try std.testing.expectEqual(Decode{}, decode("!", b[0..0], .base64, .strict, 0));
}
