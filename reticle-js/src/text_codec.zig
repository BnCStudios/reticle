//! The encodings that the program around the engine has for `TextDecoder`. Without them there is UTF-8.

const std = @import("std");

pub const TextCodec = struct {
    /// "Get an encoding". Null for a label that is none.
    find: *const fn (label: []const u8) ?Found,
    /// Appends the UTF-8 of the characters that `bytes` finish. After the last piece, or an error,
    /// `state` is as at the start.
    decode: *const fn (gpa: std.mem.Allocator, out: *std.ArrayList(u8), state: *State, bytes: []const u8, piece: Piece) error{ OutOfMemory, Invalid }!void,

    pub const Found = struct {
        /// Static.
        name: []const u8,
        /// Before the first piece.
        state: State,
    };

    pub const Piece = struct {
        is_last: bool,
        /// Whether what cannot be read is an error.
        is_fatal: bool,
    };

    /// What the program keeps between the pieces. It is copied as it is.
    pub const State = struct { bytes: [16]u8 align(8) = @splat(0) };
};
