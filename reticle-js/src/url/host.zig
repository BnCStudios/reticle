//! The "host parser" of the URL Standard.

const std = @import("std");
const idna = @import("idna.zig");
const record = @import("record.zig");

const Allocator = std.mem.Allocator;
const Text = std.ArrayListUnmanaged(u8);

pub const Error = error{ OutOfMemory, InvalidUrl };

/// The host that `text` names, as it is shown. That of a special scheme names a computer.
pub fn parse(arena: Allocator, text: []const u8, is_special: bool) Error![]const u8 {
    if (std.mem.startsWith(u8, text, "[")) {
        if (!std.mem.endsWith(u8, text, "]")) return error.InvalidUrl;
        return try formatIpv6(arena, try parseIpv6(text[1 .. text.len - 1]));
    }
    if (!is_special) {
        for (text) |c| if (isForbidden(c)) return error.InvalidUrl;
        return try record.encoded(arena, text, .control);
    }
    const bytes = try decoded(arena, text);
    // URL's non-strict domain parser accepts ASCII labels as written,
    // including A-labels that strict Unicode conversion would reject.
    const domain = if (@import("../value/string.zig").asciiLen(bytes) == bytes.len)
        try std.ascii.allocLowerString(arena, bytes)
    else
        try idna.toAscii(arena, bytes);
    if (domain.len == 0) return error.InvalidUrl;
    for (domain) |c| if (isForbidden(c) or c < 0x20 or c == '%' or c == 0x7F) return error.InvalidUrl;
    if (!endsInNumber(domain)) return domain;
    const address = try parseIpv4(domain);
    return try std.fmt.allocPrint(arena, "{d}.{d}.{d}.{d}", .{ address >> 24, address >> 16 & 0xFF, address >> 8 & 0xFF, address & 0xFF });
}

fn isForbidden(c: u8) bool {
    return std.mem.indexOfScalar(u8, "\x00\t\n\r #/:<>?@[\\]^|", c) != null;
}

fn decoded(arena: Allocator, text: []const u8) error{OutOfMemory}![]const u8 {
    if (std.mem.indexOfScalar(u8, text, '%') == null) return text;
    var out: Text = try .initCapacity(arena, text.len);
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        if (text[i] == '%' and i + 2 < text.len) {
            if (std.fmt.charToDigit(text[i + 1], 16)) |high| if (std.fmt.charToDigit(text[i + 2], 16)) |low| {
                out.appendAssumeCapacity(high << 4 | low);
                i += 2;
                continue;
            } else |_| {} else |_| {}
        }
        out.appendAssumeCapacity(text[i]);
    }
    return out.items;
}

/// `text` without a dot at its end.
fn withoutEnd(text: []const u8) []const u8 {
    return if (std.mem.endsWith(u8, text, ".")) text[0 .. text.len - 1] else text;
}

fn endsInNumber(domain: []const u8) bool {
    const text = withoutEnd(domain);
    const last = text[if (std.mem.lastIndexOfScalar(u8, text, '.')) |dot| dot + 1 else 0..];
    if (last.len == 0) return false;
    for (last) |c| {
        if (!std.ascii.isDigit(c)) break;
    } else return true;
    return parseNumber(last) != null;
}

/// Decimal, octal after a zero, or hexadecimal after `0x`. A number that is too large stays so.
fn parseNumber(text: []const u8) ?u64 {
    if (text.len == 0) return null;
    var base: u8 = 10;
    var digits = text;
    if (std.ascii.startsWithIgnoreCase(text, "0x")) {
        base = 16;
        digits = text[2..];
    } else if (text.len > 1 and text[0] == '0') {
        base = 8;
        digits = text[1..];
    }
    var number: u64 = 0;
    for (digits) |c| number = number *| base +| (std.fmt.charToDigit(c, base) catch return null);
    return number;
}

fn parseIpv4(domain: []const u8) error{InvalidUrl}!u32 {
    var parts = std.mem.splitScalar(u8, withoutEnd(domain), '.');
    var address: u64 = 0;
    var count: u6 = 0;
    while (parts.next()) |part| {
        count += 1;
        if (count > 4) return error.InvalidUrl;
        const number = parseNumber(part) orelse return error.InvalidUrl;
        if (parts.peek() == null) {
            // The last one stands for all bytes that are left.
            const left = 8 * (5 - count);
            if (number >= @as(u64, 1) << left) return error.InvalidUrl;
            return @intCast(address << left | number);
        }
        if (number > 255) return error.InvalidUrl;
        address = address << 8 | number;
    }
    return error.InvalidUrl;
}

fn parseIpv6(text: []const u8) error{InvalidUrl}![8]u16 {
    var pieces: [8]u16 = @splat(0);
    var count: usize = 0;
    var gap: ?usize = null;
    var i: usize = 0;
    if (std.mem.startsWith(u8, text, ":")) {
        if (!std.mem.startsWith(u8, text, "::")) return error.InvalidUrl;
        i = 2;
        gap = 0;
    }
    while (i < text.len) {
        // The gap stands for one piece at least.
        const taken = count + @intFromBool(gap != null);
        if (taken == 8) return error.InvalidUrl;
        if (text[i] == ':') {
            if (gap != null) return error.InvalidUrl;
            i += 1;
            gap = count;
            continue;
        }
        const start = i;
        var piece: u16 = 0;
        while (i < text.len and i - start < 4) : (i += 1) {
            piece = piece << 4 | (std.fmt.charToDigit(text[i], 16) catch break);
        }
        if (i < text.len and text[i] == '.') {
            if (i == start or taken > 6) return error.InvalidUrl;
            const address = try parsePlainIpv4(text[start..]);
            pieces[count] = @intCast(address >> 16);
            pieces[count + 1] = @truncate(address);
            count += 2;
            break;
        }
        if (i < text.len) {
            if (text[i] != ':' or i + 1 == text.len) return error.InvalidUrl;
            i += 1;
        }
        pieces[count] = piece;
        count += 1;
    }
    if (gap) |at| {
        const moved = count - at;
        std.mem.copyBackwards(u16, pieces[8 - moved ..], pieces[at..count]);
        @memset(pieces[at .. 8 - moved], 0);
    } else if (count != 8) return error.InvalidUrl;
    return pieces;
}

/// Four decimal numbers without zeros before them.
fn parsePlainIpv4(text: []const u8) error{InvalidUrl}!u32 {
    var parts = std.mem.splitScalar(u8, text, '.');
    var address: u32 = 0;
    var count: usize = 0;
    while (parts.next()) |part| : (count += 1) {
        if (count == 4 or part.len == 0 or part.len > 3 or (part.len > 1 and part[0] == '0')) return error.InvalidUrl;
        var number: u32 = 0;
        for (part) |c| number = number * 10 + (std.fmt.charToDigit(c, 10) catch return error.InvalidUrl);
        if (number > 255) return error.InvalidUrl;
        address = address << 8 | number;
    }
    return if (count == 4) address else error.InvalidUrl;
}

fn formatIpv6(arena: Allocator, pieces: [8]u16) error{OutOfMemory}![]const u8 {
    // The first of the longest runs of zeros is left out.
    var gap: usize = 8;
    var gap_len: usize = 1;
    var i: usize = 0;
    while (i < 8) {
        const start = i;
        while (i < 8 and pieces[i] == 0) i += 1;
        if (i - start > gap_len) {
            gap = start;
            gap_len = i - start;
        }
        if (i == start) i += 1;
    }
    var out: Text = .empty;
    try out.append(arena, '[');
    i = 0;
    while (i < 8) {
        if (i == gap) {
            try out.appendSlice(arena, if (i == 0) "::" else ":");
            i += gap_len;
            continue;
        }
        try out.print(arena, "{x}", .{pieces[i]});
        i += 1;
        if (i < 8) try out.append(arena, ':');
    }
    try out.append(arena, ']');
    return out.items;
}
