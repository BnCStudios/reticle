//! The encodings of `TextDecoder` are those that documents have.

const std = @import("std");
const TextCodec = @import("js").TextCodec;
const charset = @import("net").charset;

pub const codec: TextCodec = .{ .find = find, .decode = decode };

comptime {
    std.debug.assert(@sizeOf(charset.Decoder) <= @sizeOf(TextCodec.State) and @alignOf(charset.Decoder) <= @alignOf(TextCodec.State));
}

fn decoderIn(state: *TextCodec.State) *charset.Decoder {
    return @ptrCast(state);
}

fn find(label: []const u8) ?TextCodec.Found {
    const encoding = charset.ofLabel(label) orelse return null;
    var found: TextCodec.Found = .{ .name = charset.nameOf(encoding), .state = .{} };
    decoderIn(&found.state).* = .{ .encoding = encoding };
    return found;
}

fn decode(gpa: std.mem.Allocator, out: *std.ArrayList(u8), state: *TextCodec.State, bytes: []const u8, piece: TextCodec.Piece) error{ OutOfMemory, Invalid }!void {
    return decoderIn(state).write(gpa, out, bytes, .{ .is_last = piece.is_last, .is_fatal = piece.is_fatal });
}
