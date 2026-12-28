//! MIME types as the MIME Sniffing Standard has them.

const std = @import("std");

const Allocator = std.mem.Allocator;

pub const Parameter = struct { name: []const u8, value: []const u8 };

/// Everything in it belongs to the arena that `parse` got.
pub const MimeType = struct {
    /// `text/html`, in lower case.
    essence: []const u8,
    parameters: std.ArrayList(Parameter) = .empty,

    pub fn get(self: *const MimeType, name: []const u8) ?[]const u8 {
        for (self.parameters.items) |*parameter| if (std.mem.eql(u8, parameter.name, name)) return parameter.value;
        return null;
    }

    pub fn set(self: *MimeType, arena: Allocator, name: []const u8, value: []const u8) !void {
        for (self.parameters.items) |*parameter| if (std.mem.eql(u8, parameter.name, name)) {
            parameter.value = value;
            return;
        };
        try self.parameters.append(arena, .{ .name = name, .value = value });
    }

    pub fn is(self: *const MimeType, essence: []const u8) bool {
        return std.mem.eql(u8, self.essence, essence);
    }

    pub fn isXml(self: *const MimeType) bool {
        return self.is("text/xml") or self.is("application/xml") or std.mem.endsWith(u8, self.essence, "+xml");
    }

    pub fn serialize(self: *const MimeType, arena: Allocator) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(arena, self.essence);
        for (self.parameters.items) |*parameter| {
            try out.append(arena, ';');
            try out.appendSlice(arena, parameter.name);
            try out.append(arena, '=');
            if (isToken(parameter.value)) {
                try out.appendSlice(arena, parameter.value);
                continue;
            }
            try out.append(arena, '"');
            for (parameter.value) |c| {
                if (c == '"' or c == '\\') try out.append(arena, '\\');
                try out.append(arena, c);
            }
            try out.append(arena, '"');
        }
        return out.items;
    }
};

/// Null for what is none.
pub fn parse(arena: Allocator, raw: []const u8) !?MimeType {
    const text = std.mem.trim(u8, raw, whitespace);
    const end = std.mem.indexOfScalar(u8, text, ';') orelse text.len;
    const essence = std.mem.trimEnd(u8, text[0..end], whitespace);
    const slash = std.mem.indexOfScalar(u8, essence, '/') orelse return null;
    if (!isToken(essence[0..slash]) or !isToken(essence[slash + 1 ..])) return null;
    var made: MimeType = .{ .essence = try std.ascii.allocLowerString(arena, essence) };
    var rest = text[end..];
    while (rest.len > 0) {
        rest = std.mem.trimStart(u8, rest[1..], whitespace);
        const name_end = std.mem.indexOfAny(u8, rest, ";=") orelse break;
        const name = rest[0..name_end];
        rest = rest[name_end..];
        if (rest[0] == ';') continue;
        const value = try valueAt(arena, &rest);
        if (value == null or !isToken(name) or !isQuotable(value.?)) continue;
        const own_name = try std.ascii.allocLowerString(arena, name);
        if (made.get(own_name) == null) try made.parameters.append(arena, .{ .name = own_name, .value = value.? });
    }
    return made;
}

/// The value after the `=` that `rest` starts with, which then starts with the next `;`. Null for an
/// empty one without quotes.
fn valueAt(arena: Allocator, rest: *[]const u8) !?[]const u8 {
    const text = rest.*[1..];
    if (text.len == 0 or text[0] != '"') {
        const end = std.mem.indexOfScalar(u8, text, ';') orelse text.len;
        rest.* = text[end..];
        const value = std.mem.trimEnd(u8, text[0..end], whitespace);
        return if (value.len == 0) null else value;
    }
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 1;
    while (i < text.len and text[i] != '"') : (i += 1) {
        if (text[i] == '\\' and i + 1 < text.len) i += 1;
        try out.append(arena, text[i]);
    }
    rest.* = text[std.mem.indexOfScalarPos(u8, text, @min(i, text.len), ';') orelse text.len ..];
    return out.items;
}

const whitespace = " \t\r\n";

pub fn isToken(text: []const u8) bool {
    for (text) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "!#$%&'*+-.^_`|~", c) == null) return false;
    return text.len > 0;
}

fn isQuotable(text: []const u8) bool {
    for (text) |c| if (c != '\t' and (c < ' ' or c == 0x7f)) return false;
    return true;
}

test "types are read and written as the standard says" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][2]?[]const u8{
        .{ " Text/HTML ;Charset=\"UTF-8\"; charset=latin1", "text/html;charset=UTF-8" },
        .{ "text/plain;a=b c ;d=\"e;\\\"f\" x;g=\"\"", "text/plain;a=\"b c\";d=\"e;\\\"f\";g=\"\"" },
        .{ "a/b;;c;=d;e=;f=g", "a/b;f=g" },
        .{ "a/b;c=\"d", "a/b;c=d" },
        .{ "a/b;c=\"d\\", "a/b;c=\"d\\\\\"" },
        .{ "a/b;", "a/b" },
        .{ "a/b;c d=e", "a/b" },
        .{ "text", null },
        .{ "text/", null },
        .{ "te xt/a", null },
        .{ "", null },
    }) |case| {
        const made = try parse(arena, case[0].?);
        if (case[1]) |expected| try std.testing.expectEqualStrings(expected, try made.?.serialize(arena)) else try std.testing.expectEqual(null, made);
    }
}
