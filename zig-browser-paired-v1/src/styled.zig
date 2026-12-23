//! Reads what the command line of `zig-browser-styled-runtime-v3` prints about
//! one static page.

const std = @import("std");
const judge = @import("judge.zig");
const session = @import("session.zig");

const Value = std.json.Value;

/// Result of one command of the styled runtime.
pub const Run = union(enum) {
    output: []const u8,
    /// It named a capability it lacks, in the one line kept here.
    refused: []const u8,
    broken: []const u8,
};

/// What it says about the authored pages it cannot handle. Every other name,
/// `Unsupported` or not, is an error until someone has looked at it.
const refusals = [_][]const u8{ "UnsupportedDimensionTarget", "UnsupportedEndTag", "UnsupportedValue" };

/// It exits with 1 after any error it returns, refusal or not, and prints
/// `zig-styled-browser: Name`. Only the name tells them apart.
pub fn classify(arena: std.mem.Allocator, status: u8, stdout: []const u8, stderr: []const u8) !Run {
    if (status == 0) return .{ .output = stdout };
    const text = std.mem.trim(u8, stderr, " \n");
    if (status == 1) for (refusals) |name| {
        const prefix = "zig-styled-browser: ";
        if (std.mem.startsWith(u8, text, prefix) and std.mem.eql(u8, text[prefix.len..], name)) return .{ .refused = text };
    };
    return .{ .broken = try std.fmt.allocPrint(arena, "exit status {d}: {s}", .{ status, std.mem.sliceTo(text, '\n') }) };
}

/// `document` comes from `inspect-document inert`, `frame` from `snapshot`.
pub fn observe(arena: std.mem.Allocator, slice: judge.Slice, html: []const u8, document: Run, frame: Run) !judge.Evidence {
    if (slice == .dom) return switch (document) {
        .output => |text| dom(arena, html, text) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => .{ .failed = try std.fmt.allocPrint(arena, "inspect-document: {t}", .{err}) },
        },
        .refused => |why| .{ .unsupported = try std.fmt.allocPrint(arena, "inspect-document refused the page: {s}", .{why}) },
        .broken => |why| .{ .failed = try std.fmt.allocPrint(arena, "inspect-document: {s}", .{why}) },
    };
    const missing = switch (slice) {
        .style => "no command prints computed style",
        .box => "no command prints element boxes",
        .pixels => "snapshot prints SVG, not pixels",
        else => "only static pages are observed",
    };
    return switch (frame) {
        .output => .{ .unsupported = missing },
        .refused => |why| .{ .unsupported = try std.fmt.allocPrint(arena, "{s}, and snapshot refused the page: {s}", .{ missing, why }) },
        .broken => |why| .{ .failed = try std.fmt.allocPrint(arena, "snapshot: {s}", .{why}) },
    };
}

/// Rewrites a `zig-document/1` observation in the form of `collect.writeNode`.
pub fn dom(arena: std.mem.Allocator, html: []const u8, text: []const u8) !judge.Evidence {
    const value = std.json.parseFromSliceLeaky(Value, arena, text, .{}) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return error.MalformedDocument,
    };
    if (!std.mem.eql(u8, session.stringAt(value, &.{"schema"}) orelse return error.MalformedDocument, "zig-document/1")) return error.UnknownSchema;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(html, &digest, .{});
    const source = session.stringAt(value, &.{"source_sha256"}) orelse return error.MalformedDocument;
    if (!std.mem.eql(u8, source, &std.fmt.bytesToHex(digest, .lower))) return error.OtherDocument;

    const observation = session.field(value, "observation") orelse return error.MalformedDocument;
    var out: std.Io.Writer.Allocating = .init(arena);
    const w = &out.writer;
    try w.writeAll("#document\n");
    if (session.stringAt(observation, &.{ "doctype", "name" })) |name| try w.print(" #doctype {s}\n", .{name});

    const rows = session.field(observation, "rows") orelse return error.MalformedDocument;
    if (rows != .array) return error.MalformedDocument;
    const depths = try arena.alloc(usize, rows.array.items.len);
    for (rows.array.items, depths, 0..) |row, *depth, i| {
        // Rows are in document order, so a parent always comes first.
        depth.* = switch (session.field(row, "parent") orelse return error.MalformedDocument) {
            .null => 1,
            .integer => |parent| if (parent >= 0 and parent < i) depths[@intCast(parent)] + 1 else return error.MalformedDocument,
            else => return error.MalformedDocument,
        };
        try w.splatByteAll(' ', depth.*);
        const kind = session.stringAt(row, &.{"kind"}) orelse return error.MalformedDocument;
        const content = session.stringAt(row, &.{"value"}) orelse return error.MalformedDocument;
        if (std.mem.eql(u8, kind, "element")) {
            try w.writeAll(content);
            const attributes = session.field(row, "attributes") orelse return error.MalformedDocument;
            if (attributes != .array) return error.MalformedDocument;
            for (attributes.array.items) |attribute| {
                for ([_]u8{ ' ', '=' }, [_][]const u8{ "name", "value" }) |separator, part| {
                    try w.writeByte(separator);
                    try std.json.Stringify.encodeJsonString(session.stringAt(attribute, &.{part}) orelse return error.MalformedDocument, .{}, w);
                }
            }
        } else if (std.mem.eql(u8, kind, "text") or std.mem.eql(u8, kind, "comment")) {
            try w.print("#{s} ", .{kind});
            try std.json.Stringify.encodeJsonString(content, .{}, w);
        } else return error.UnknownRow;
        try w.writeByte('\n');
    }
    return .{ .dom = out.written() };
}
