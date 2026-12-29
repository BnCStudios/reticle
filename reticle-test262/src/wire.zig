//! What the runner sends to an engine process and what it gets back.

const std = @import("std");

pub const Source = struct {
    name: []const u8,
    text: []const u8,
};

pub const Request = struct {
    harness: []const Source,
    /// The original file; `strict` asks the engine process to add the directive.
    test_file: Source,
    strict: bool,
    /// Whether the original file is module code.
    is_module: bool = false,
    /// The checkout, where the modules are that files import.
    root: []const u8 = "",
};

pub const Stage = enum { harness, parse, resolution, runtime };

/// A JavaScript exception that reached the host.
pub const Thrown = struct {
    stage: Stage,
    /// The harness file, for `Stage.harness`.
    file: []const u8 = "",
    /// Name of the exception's constructor.
    type: []const u8,
    message: []const u8 = "",
};

/// The engine gave up with an error of its own that is not a JavaScript
/// exception, such as a size limit or a construct it does not implement.
pub const Refused = struct {
    stage: Stage,
    file: []const u8 = "",
    reason: []const u8,
};

pub const Response = struct {
    result: union(enum) {
        completed,
        thrown: Thrown,
        refused: Refused,
    },
    prints: []const []const u8 = &.{},
};

pub const max_prints = 32;
pub const max_text = 300;

/// Bounded, printable, single-line copy of engine-provided text.
pub fn clip(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        const len = std.unicode.utf8ByteSequenceLength(text[i]) catch 1;
        const end = @min(i + len, text.len);
        const valid = end - i == len and std.unicode.utf8ValidateSlice(text[i..end]);
        if (out.items.len + len > max_text) {
            try out.appendSlice(arena, "...");
            break;
        }
        if (!valid) {
            try out.append(arena, '?');
            i += 1;
            continue;
        }
        if (len == 1 and std.ascii.isControl(text[i])) {
            try out.append(arena, ' ');
        } else {
            try out.appendSlice(arena, text[i..end]);
        }
        i = end;
    }
    return out.items;
}
