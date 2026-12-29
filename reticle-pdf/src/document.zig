//! The file: numbered objects, one after the other, and the table that says where each starts.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Compress = std.compress.flate.Compress;

pub const Error = error{ OutOfMemory, WriteFailed, PdfTooLarge };

/// The number of an object.
pub const Ref = enum(u32) {
    _,

    pub fn format(self: Ref, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print("{d} 0 R", .{@backingInt(self)});
    }
};

pub const Document = struct {
    gpa: Allocator,
    out: *std.Io.Writer,
    max_bytes: u64,
    size: u64 = 0,
    /// Where each object starts, 0 for one that is not written yet.
    starts: std.ArrayList(u64) = .empty,
    hash: std.crypto.hash.sha2.Sha256 = .init(.{}),
    scratch: std.ArrayList(u8) = .empty,
    compress: *Compress,
    window: []u8,

    pub fn init(gpa: Allocator, out: *std.Io.Writer, max_bytes: u64) Error!Document {
        const compress = try gpa.create(Compress);
        errdefer gpa.destroy(compress);
        const window = try gpa.alloc(u8, std.compress.flate.max_window_len);
        errdefer gpa.free(window);
        var self: Document = .{ .gpa = gpa, .out = out, .max_bytes = max_bytes, .compress = compress, .window = window };
        // The second line has bytes that say to other programs that this is no text.
        try self.put("%PDF-1.7\n%\xE2\xE3\xCF\xD3\n");
        return self;
    }

    pub fn deinit(self: *Document) void {
        self.starts.deinit(self.gpa);
        self.scratch.deinit(self.gpa);
        self.gpa.destroy(self.compress);
        self.gpa.free(self.window);
    }

    fn put(self: *Document, bytes: []const u8) Error!void {
        self.size += bytes.len;
        if (self.size > self.max_bytes) return error.PdfTooLarge;
        self.hash.update(bytes);
        try self.out.writeAll(bytes);
    }

    fn print(self: *Document, comptime text: []const u8, args: anytype) Error!void {
        self.scratch.clearRetainingCapacity();
        try self.scratch.print(self.gpa, text, args);
        try self.put(self.scratch.items);
    }

    /// A number for an object that is written later.
    pub fn reserve(self: *Document) Error!Ref {
        try self.starts.append(self.gpa, 0);
        return @fromBackingInt(@intCast(self.starts.items.len));
    }

    fn begin(self: *Document, ref: Ref) Error!void {
        const start = &self.starts.items[@backingInt(ref) - 1];
        std.debug.assert(start.* == 0);
        start.* = self.size;
        try self.print("{d} 0 obj\n", .{@backingInt(ref)});
    }

    pub fn object(self: *Document, ref: Ref, content: []const u8) Error!void {
        try self.begin(ref);
        try self.put(content);
        try self.put("\nendobj\n");
    }

    /// Compresses `bytes`. `entries` go into its dictionary.
    pub fn stream(self: *Document, ref: Ref, entries: []const u8, bytes: []const u8) Error!void {
        var packed_bytes: std.Io.Writer.Allocating = try .initCapacity(self.gpa, 64 + bytes.len / 4);
        defer packed_bytes.deinit();
        self.pack(&packed_bytes.writer, bytes) catch return error.OutOfMemory;
        try self.begin(ref);
        try self.print("<<{s}/Filter/FlateDecode/Length {d}>>\nstream\n", .{ entries, packed_bytes.written().len });
        try self.put(packed_bytes.written());
        try self.put("\nendstream\nendobj\n");
    }

    fn pack(self: *Document, out: *std.Io.Writer, bytes: []const u8) !void {
        self.compress.* = try .init(out, self.window, .zlib, if (bytes.len > 1 << 20) .fastest else .default);
        try self.compress.writer.writeAll(bytes);
        try self.compress.finish();
    }

    pub fn finish(self: *Document, root: Ref, info: Ref) Error!void {
        // The same page gives the same file, so its number comes from what it holds.
        const digest = self.hash.finalResult();
        const start = self.size;
        try self.print("xref\n0 {d}\n0000000000 65535 f \n", .{self.starts.items.len + 1});
        for (self.starts.items) |at| {
            std.debug.assert(at != 0);
            try self.print("{d:0>10} 00000 n \n", .{at});
        }
        try self.print("trailer\n<</Size {d}/Root {f}/Info {f}/ID[<{x}><{x}>]>>\nstartxref\n{d}\n%%EOF\n", .{
            self.starts.items.len + 1, root, info, digest[0..16], digest[0..16], start,
        });
    }
};

/// A text for people, as titles are.
pub fn textString(gpa: Allocator, out: *std.ArrayList(u8), text: []const u8) error{OutOfMemory}!void {
    try out.appendSlice(gpa, "<FEFF");
    try appendUtf16(gpa, out, text);
    try out.append(gpa, '>');
}

/// UTF-16 in hexadecimal digits. What is no UTF-8 becomes the character for that.
pub fn appendUtf16(gpa: Allocator, out: *std.ArrayList(u8), text: []const u8) error{OutOfMemory}!void {
    var at: usize = 0;
    while (at < text.len) {
        const known = decode(text[at..]);
        const character = known orelse std.unicode.replacement_character;
        at += if (known) |c| std.unicode.utf8CodepointSequenceLength(c) catch unreachable else 1;
        if (character < 0x10000) {
            try out.print(gpa, "{X:0>4}", .{character});
        } else {
            const rest = character - 0x10000;
            try out.print(gpa, "{X:0>4}{X:0>4}", .{ 0xD800 + (rest >> 10), 0xDC00 + (rest & 0x3FF) });
        }
    }
}

fn decode(text: []const u8) ?u21 {
    const len = std.unicode.utf8ByteSequenceLength(text[0]) catch return null;
    return if (len <= text.len) std.unicode.utf8Decode(text[0..len]) catch null else null;
}

test appendUtf16 {
    const gpa = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try appendUtf16(gpa, &out, "a\u{e9}\u{1F600}\xFFb\u{FFFD}\xE2\x82");
    try std.testing.expectEqualStrings("006100E9D83DDE00FFFD0062FFFDFFFDFFFD", out.items);
}
