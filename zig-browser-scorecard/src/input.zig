//! What every reader shares: bounded JSON, and refusals that name their reason.

const std = @import("std");

pub const Error = error{ Refused, OutOfMemory };

pub const Context = struct {
    arena: std.mem.Allocator,
    /// Why the last `error.Refused` was returned.
    reason: []const u8 = "",

    pub fn refuse(self: *Context, comptime fmt: []const u8, args: anytype) Error {
        self.reason = try std.fmt.allocPrint(self.arena, fmt, args);
        return error.Refused;
    }

    pub fn parse(self: *Context, bytes: []const u8, max_bytes: usize) Error!std.json.ObjectMap {
        if (bytes.len > max_bytes) return self.refuse("larger than {d} bytes", .{max_bytes});
        const value = std.json.parseFromSliceLeaky(std.json.Value, self.arena, bytes, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return self.refuse("not usable JSON: {t}", .{err}),
        };
        if (value != .object) return self.refuse("not a JSON object", .{});
        return value.object;
    }

    pub const Unknown = enum { refuse_unknown, ignore_unknown };

    pub fn typed(self: *Context, comptime T: type, value: std.json.Value, what: []const u8, unknown: Unknown) Error!T {
        return std.json.parseFromValueLeaky(T, self.arena, value, .{
            .ignore_unknown_fields = unknown == .ignore_unknown,
        }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return self.refuse("{s} does not have the expected form: {t}", .{ what, err }),
        };
    }

    /// Names end up in keys and in the plain-text table, so they may not
    /// contain spaces, line breaks or terminal escapes.
    pub fn requireName(self: *Context, what: []const u8, name: []const u8) Error!void {
        const good = for (name) |c| {
            if (!std.ascii.isPrint(c) or c == ' ') break false;
        } else name.len > 0 and name.len <= 200;
        if (!good) return self.refuse("bad {s} \"{f}\"", .{ what, Shown{ .text = name } });
    }

    pub fn requireSha256(self: *Context, what: []const u8, text: []const u8) Error!void {
        if (!isLowerHex(text, 64)) return self.refuse("{s} is not a SHA-256: \"{f}\"", .{ what, Shown{ .text = text } });
    }

    /// Members the reader does not look at, sorted, so they are not lost silently.
    pub fn unread(self: *Context, object: std.json.ObjectMap, comptime Known: type) Error![]const []const u8 {
        var names: std.ArrayList([]const u8) = .empty;
        for (object.keys()) |key| {
            const known = for (std.meta.fieldNames(Known)) |name| {
                if (std.mem.eql(u8, name, key)) break true;
            } else false;
            if (known) continue;
            try self.requireName("member name", key);
            try names.append(self.arena, key);
        }
        std.mem.sort([]const u8, names.items, {}, lessThan);
        return names.items;
    }
};

/// Text from an input, made safe for a one-line message.
pub const Shown = struct {
    text: []const u8,

    pub fn format(self: Shown, w: *std.Io.Writer) std.Io.Writer.Error!void {
        const limit = 200;
        for (self.text[0..@min(self.text.len, limit)]) |c| try w.writeByte(if (std.ascii.isPrint(c)) c else '?');
        if (self.text.len > limit) try w.writeAll("...");
    }
};

pub fn isLowerHex(text: []const u8, len: usize) bool {
    if (text.len != len) return false;
    for (text) |c| switch (c) {
        '0'...'9', 'a'...'f' => {},
        else => return false,
    };
    return true;
}

pub fn sha256(arena: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return arena.dupe(u8, &std.fmt.bytesToHex(digest, .lower));
}

pub fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}
