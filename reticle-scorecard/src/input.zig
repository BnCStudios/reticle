//! What every reader shares: bounded JSON, and refusals that name their reason.

const std = @import("std");

pub const Error = error{ Refused, OutOfMemory };

pub const max_name = 200;

pub const Context = struct {
    arena: std.mem.Allocator,
    /// Why the last `error.Refused` was returned.
    reason: []const u8 = "",
    /// Set only by tests, which read the fixtures.
    accept_synthetic: bool = false,

    pub fn refuse(self: *Context, comptime fmt: []const u8, args: anytype) Error {
        self.reason = try std.fmt.allocPrint(self.arena, fmt, args);
        return error.Refused;
    }

    /// Fixtures carry `"synthetic": true` so that made-up rows can never be
    /// shown as results.
    pub fn requireMeasured(self: *Context, synthetic: bool) Error!void {
        if (synthetic and !self.accept_synthetic) return self.refuse("synthetic fixture, not a measurement", .{});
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
        } else name.len > 0 and name.len <= max_name;
        if (!good) return self.refuse("bad {s} \"{f}\"", .{ what, Shown{ .text = name } });
    }

    /// An older or newer report could mean something else by the same members,
    /// so nothing else in it is read.
    pub fn requireFormat(self: *Context, value: std.json.Value, expected: []const u8) Error!void {
        if (value != .string) return self.refuse("\"format\" is not text", .{});
        if (std.mem.eql(u8, value.string, expected)) return;
        return self.refuse("is in the format \"{f}\"; only {s} is read, so measure again with this source", .{ Shown{ .text = value.string }, expected });
    }

    pub fn requireSha256(self: *Context, what: []const u8, text: []const u8) Error!void {
        if (!isLowerHex(text, 64)) return self.refuse("{s} is not a SHA-256: \"{f}\"", .{ what, Shown{ .text = text } });
    }

    /// Collects the paths of members that `T` does not have, such as
    /// `machine.new_member` or `gate.findings[].new_member`, so that they are
    /// not lost silently. `prefix` is empty or ends with a dot.
    pub fn addUnread(self: *Context, names: *std.ArrayList([]const u8), prefix: []const u8, value: std.json.Value, comptime T: type) Error!void {
        const info = @typeInfo(T);
        if (info == .optional) return self.addUnread(names, prefix, value, info.optional.child);
        if (info == .pointer) {
            if (value != .array) return;
            const items = try std.mem.concat(self.arena, u8, &.{ prefix[0 .. prefix.len - 1], "[]." });
            for (value.array.items) |item| try self.addUnread(names, items, item, info.pointer.child);
            return;
        }
        if (info != .@"struct" or value != .object) return;
        for (value.object.keys(), value.object.values()) |key, item| {
            const path = try std.mem.concat(self.arena, u8, &.{ prefix, key });
            if (comptime isMap(T)) {
                const Item = @FieldType(@FieldType(T, "map").KV, "value");
                try self.addUnread(names, try std.mem.concat(self.arena, u8, &.{ path, "." }), item, Item);
                continue;
            }
            const known = inline for (comptime std.meta.fieldNames(T)) |name| {
                if (std.mem.eql(u8, name, key)) {
                    try self.addUnread(names, try std.mem.concat(self.arena, u8, &.{ path, "." }), item, @FieldType(T, name));
                    break true;
                }
            } else false;
            if (known) continue;
            const listed = for (names.items) |name| {
                if (std.mem.eql(u8, name, path)) break true;
            } else false;
            if (listed) continue;
            try self.requireName("member name", path);
            if (names.items.len == 100) return self.refuse("more than 100 unknown members", .{});
            try names.append(self.arena, path);
        }
    }

    /// `std.json.ArrayHashMap`, whose keys are data.
    fn isMap(comptime T: type) bool {
        return @hasField(T, "map") and @hasDecl(T, "jsonParse");
    }
};

pub fn sorted(names: [][]const u8) []const []const u8 {
    std.mem.sort([]const u8, names, {}, lessThan);
    return names;
}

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

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}
