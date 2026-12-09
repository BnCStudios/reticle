const std = @import("std");

const Error = error{ UnsupportedSelector, SelectorLimit };
const max_range = 80;
const max_count = 8;
const spaces = " \t\r\n\x0c";

pub const List = struct {
    source: []const u8,

    pub fn matches(list: List, tag: []const u8) bool {
        var remaining = list.source;
        while (true) {
            const range = read(&remaining) catch unreachable; // validated while parsing
            if (filter(tag, range)) return true;
            if (remaining.len == 0) return false;
            remaining = remaining[1..]; // comma
        }
    }
};

fn read(source: *[]const u8) Error![]const u8 {
    const s = std.mem.trimStart(u8, source.*, spaces);
    if (s.len == 0) return error.UnsupportedSelector;
    const quoted = s[0] == '"' or s[0] == '\'';
    var i: usize = @intFromBool(quoted);
    const begin = i;
    if (quoted) {
        while (i < s.len and s[i] != s[0]) : (i += 1) {
            if (s[i] == '\\' or s[i] < ' ') return error.UnsupportedSelector;
        }
        if (i == s.len) return error.UnsupportedSelector;
    } else {
        // The only admitted escape represents the BCP47 wildcard token;
        // arbitrary escaped identifiers remain outside this tokenizer.
        if (!(std.ascii.isAlphabetic(s[0]) or s[0] == '_' or s[0] == '-' or std.mem.startsWith(u8, s, "\\*"))) return error.UnsupportedSelector;
        while (i < s.len) : (i += 1) {
            if (i == 0 and std.mem.startsWith(u8, s, "\\*")) {
                i += 1;
                continue;
            }
            if (!(std.ascii.isAlphanumeric(s[i]) or s[i] == '-' or s[i] == '_')) break;
        }
    }
    const result = s[begin..i];
    if (result.len > max_range) return error.SelectorLimit;
    if (!quoted and (result.len == 0 or std.mem.eql(u8, result, "-"))) return error.UnsupportedSelector;
    source.* = std.mem.trimStart(u8, s[i + @intFromBool(quoted) ..], spaces);
    return result;
}

pub fn parse(input: []const u8, offset: *usize) Error!List {
    if (offset.* >= input.len or input[offset.*] != '(') return error.UnsupportedSelector;
    const start = offset.* + 1;
    var current = input[start..];
    for (0..max_count) |_| {
        _ = try read(&current);
        if (current.len == 0) return error.UnsupportedSelector;
        if (current[0] == ')') {
            const end = input.len - current.len;
            offset.* = end + 1;
            return .{ .source = input[start..end] };
        }
        if (current[0] != ',') return error.UnsupportedSelector;
        current = current[1..];
    }
    return error.SelectorLimit;
}

/// RFC 4647 §3.3.2 extended filtering over the authored tags. A single
/// unmatched extension key is a barrier; wildcards after the first subtag
/// don't consume language subtags.
fn filter(tag: []const u8, raw_range: []const u8) bool {
    const range = if (std.mem.startsWith(u8, raw_range, "\\*")) raw_range[1..] else raw_range;
    if (tag.len == 0 or range.len == 0) return range.len == tag.len;
    var tags = std.mem.splitScalar(u8, tag, '-');
    var ranges = std.mem.splitScalar(u8, range, '-');
    const first_tag = tags.next().?;
    const first_range = ranges.next().?;
    if (first_range.len == 0 or first_tag.len == 0) return false;
    if (!std.mem.eql(u8, first_range, "*") and !std.ascii.eqlIgnoreCase(first_tag, first_range)) return false;
    while (ranges.next()) |part| {
        if (std.mem.eql(u8, part, "*")) continue;
        if (part.len == 0) return false;
        while (tags.next()) |actual| {
            if (std.ascii.eqlIgnoreCase(part, actual)) break;
            if (actual.len <= 1) return false;
        } else return false;
    }
    return true;
}

test "language range is case insensitive, honors skipped subtags and cannot skip across extension keys" {
    try std.testing.expect(filter("de-Latn-DE-1996", "DE-de"));
    try std.testing.expect(filter("de-Latn-DE-1996", "*-DE"));
    try std.testing.expect(filter("de-Latn-DE-1996", "de-*-DE"));
    try std.testing.expect(!filter("de-Latn-x-DE", "de-DE"));
    try std.testing.expect(filter("de-Latn-x-DE", "de-x-DE"));
    try std.testing.expect(!filter("", "*"));
    try std.testing.expect(filter("", ""));
    var offset: usize = 0;
    const list = try parse("(ja, \"*-DE\", \\*-CH),p", &offset);
    try std.testing.expectEqualStrings(",p", "(ja, \"*-DE\", \\*-CH),p"[offset..]);
    try std.testing.expect(list.matches("de-Latn-DE"));
    try std.testing.expect(list.matches("fr-CH"));
}
