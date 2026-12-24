const std = @import("std");
const css_v2 = @import("css_v2");

pub fn splitWhitespaceOutsideParens(raw: []const u8, out: [][]const u8) usize {
    var count: usize = 0;
    var i: usize = 0;
    while (i < raw.len and count < out.len) {
        while (i < raw.len and std.ascii.isWhitespace(raw[i])) : (i += 1) {}
        if (i >= raw.len) break;
        const start = i;
        var depth: usize = 0;
        while (i < raw.len) : (i += 1) {
            if (raw[i] == '(') {
                depth += 1;
            } else if (raw[i] == ')' and depth > 0) {
                depth -= 1;
            } else if (depth == 0 and std.ascii.isWhitespace(raw[i])) {
                break;
            }
        }
        out[count] = raw[start..i];
        count += 1;
    }
    return count;
}

pub fn splitTopLevelCommas(s: []const u8, out: [][]const u8) ?usize {
    var count: usize = 0;
    var depth: usize = 0;
    var start: usize = 0;

    for (s, 0..) |c, i| {
        if (c == '(') {
            depth += 1;
        } else if (c == ')') {
            if (depth == 0) return null;
            depth -= 1;
        } else if (c == ',' and depth == 0) {
            if (count >= out.len) return null;
            const part = css_v2.parser.trimCss(s[start..i]);
            if (part.len == 0) return null;
            out[count] = part;
            count += 1;
            start = i + 1;
        }
    }
    if (depth != 0) return null;
    if (count >= out.len) return null;
    const tail = css_v2.parser.trimCss(s[start..]);
    if (tail.len == 0) return null;
    out[count] = tail;
    count += 1;
    return count;
}

pub fn splitTopLevelWhitespace(s: []const u8, out: [][]const u8) ?usize {
    var count: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        while (i < s.len and isCssSpace(s[i])) : (i += 1) {}
        if (i >= s.len) break;
        if (count >= out.len) return null;
        const start = i;
        var depth: usize = 0;
        while (i < s.len) : (i += 1) {
            if (s[i] == '(') {
                depth += 1;
            } else if (s[i] == ')') {
                if (depth == 0) return null;
                depth -= 1;
            } else if (isCssSpace(s[i]) and depth == 0) {
                break;
            }
        }
        if (depth != 0) return null;
        out[count] = s[start..i];
        count += 1;
    }
    return count;
}

fn isCssSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == '\x0c';
}
