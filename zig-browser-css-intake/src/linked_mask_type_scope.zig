//! A sufficient, selector-independent competition check for literal inline
//! SVG mask-type. This is not an author stylesheet parser or paint grant.
const std = @import("std");
const Hold = error{UnprovedMaskCompetition};
const ws = " \t\r\n\x0c";

fn space(c: u8) bool {
    return std.mem.indexOfScalar(u8, ws, c) != null;
}

fn consumeWhitespace(s: []const u8, i: *usize) void {
    const cr = s[i.*] == '\r';
    i.* += 1;
    if (cr and i.* < s.len and s[i.*] == '\n') i.* += 1;
}

fn trivia(s: []const u8, i: *usize) Hold!void {
    while (i.* < s.len) {
        if (space(s[i.*])) {
            consumeWhitespace(s, i);
        } else if (std.mem.startsWith(u8, s[i.*..], "/*")) {
            const j = std.mem.indexOfPos(u8, s, i.* + 2, "*/") orelse return error.UnprovedMaskCompetition;
            i.* = j + 2;
        } else return;
    }
}

fn escapeChar(s: []const u8, i: *usize) Hold!u32 {
    i.* += 1;
    if (i.* == s.len or std.mem.indexOfScalar(u8, "\r\n\x0c", s[i.*]) != null) return error.UnprovedMaskCompetition;
    var value: u32 = 0;
    const begin = i.*;
    while (i.* < s.len and i.* - begin < 6) : (i.* += 1) {
        const digit = std.fmt.charToDigit(s[i.*], 16) catch break;
        value = value * 16 + digit;
    }
    if (begin == i.*) {
        const plain = s[i.*];
        i.* += 1;
        return plain;
    }
    if (i.* < s.len and space(s[i.*])) consumeWhitespace(s, i);
    return value;
}

fn isName(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '-' or c >= 0x80 or c == '\\';
}

const Kind = enum { mask_type, all, keyframes, starting_style, import, other };
fn readName(s: []const u8, i: *usize) Hold!Kind {
    var small: [32]u8 = undefined;
    var count: usize = 0;
    while (i.* < s.len and isName(s[i.*])) {
        const ch: u32 = if (s[i.*] == '\\')
            try escapeChar(s, i)
        else byte: {
            i.* += 1;
            break :byte s[i.* - 1];
        };
        if (count < small.len) small[count] = if (ch < 128) std.ascii.toLower(@intCast(ch)) else 0;
        count += 1;
    }
    if (count > small.len) return .other;
    const name = small[0..count];
    for ([_]struct { []const u8, Kind }{
        .{ "all", .all },                     .{ "mask-type", .mask_type },           .{ "keyframes", .keyframes },
        .{ "-webkit-keyframes", .keyframes }, .{ "starting-style", .starting_style }, .{ "import", .import },
    }) |entry| if (std.mem.eql(u8, name, entry[0])) return entry[1];
    return .other;
}

fn skipString(s: []const u8, i: *usize) Hold!void {
    const end = s[i.*];
    i.* += 1;
    while (i.* < s.len) {
        const c = s[i.*];
        if (c == end) {
            i.* += 1;
            return;
        }
        if (std.mem.indexOfScalar(u8, "\r\n\x0c", c) != null) return error.UnprovedMaskCompetition;
        if (c != '\\') {
            i.* += 1;
        } else if (i.* + 1 < s.len and std.mem.indexOfScalar(u8, "\r\n\x0c", s[i.* + 1]) != null) {
            i.* += 1;
            consumeWhitespace(s, i);
        } else _ = try escapeChar(s, i);
    }
    return error.UnprovedMaskCompetition;
}

/// Prove a strict sufficient author-cascade envelope, not a general CSS
/// parser. The actual linked compiler must still independently accept all
/// sheets. Normal author 'all' loses to the local explicit inline value.
/// Reject every named mask-type writer and any high-origin 'all' writer,
/// including inside keyframes and starting styles.
pub fn proveNoWriter(s: []const u8) Hold!void {
    var i: usize = 0;
    var possible_all = false;
    var pending_effect = false;
    var effect_depth: ?usize = null;
    var depth: usize = 0;
    // Sibling token bounds: a closing brace in an unquoted URL/function
    // cannot accidentally terminate a real animation block.
    var sub: [128]u8 = undefined;
    var sub_n: usize = 0;
    while (i < s.len) {
        try trivia(s, &i);
        if (i == s.len) break;
        switch (s[i]) {
            '"', '\'' => try skipString(s, &i),
            '@' => {
                i += 1;
                const kind = try readName(s, &i);
                switch (kind) {
                    .import => return error.UnprovedMaskCompetition,
                    .keyframes, .starting_style => pending_effect = true,
                    else => {},
                }
            },
            ';' => {
                if (sub_n == 0) {
                    possible_all = false;
                    pending_effect = false;
                }
                i += 1;
            },
            '{' => {
                if (possible_all) return error.UnprovedMaskCompetition;
                if (sub_n == 0) {
                    depth += 1;
                    if (pending_effect and effect_depth == null) effect_depth = depth;
                    pending_effect = false;
                }
                i += 1;
            },
            '}' => {
                if (sub_n == 0) {
                    if (depth == 0) return error.UnprovedMaskCompetition;
                    if (effect_depth == depth) effect_depth = null;
                    depth -= 1;
                    possible_all = false;
                    pending_effect = false;
                }
                i += 1;
            },
            '(', '[' => {
                if (possible_all or sub_n == sub.len) return error.UnprovedMaskCompetition;
                sub[sub_n] = if (s[i] == '(') ')' else ']';
                sub_n += 1;
                i += 1;
            },
            ')', ']' => {
                if (sub_n == 0 or sub[sub_n - 1] != s[i]) return error.UnprovedMaskCompetition;
                sub_n -= 1;
                i += 1;
            },
            '!' => {
                if (possible_all) return error.UnprovedMaskCompetition;
                i += 1;
            },
            else => {
                const kind = if (isName(s[i])) try readName(s, &i) else skip: {
                    i += 1;
                    break :skip Kind.other;
                };
                if (kind == .mask_type or kind == .all) {
                    try trivia(s, &i);
                    if (i < s.len and s[i] == ':') {
                        if (kind == .mask_type or effect_depth != null) return error.UnprovedMaskCompetition;
                        possible_all = true;
                    }
                }
            },
        }
    }
    if (depth != 0 or sub_n != 0 or pending_effect) return error.UnprovedMaskCompetition;
}
test "normal author all, custom names and punctuation in comments and strings cannot supply high-origin mode" {
    try proveNoWriter(".x{all:unset}.wall{--all:inherit !important;color:red!important}[name=all]{fill:white}");
    try proveNoWriter(".\\[all\\:inherit\\]{all:inherit}.x{background:url(\"mask-type:alpha !important\")}");
    try proveNoWriter("@keyframes k { 0%{opacity:0} to {opacity:1}} @starting-style{.x {opacity:0}}");
}
test "literal and escaped writers, CSS animations and imports hold" {
    for ([_][]const u8{
        "mask{mask-type:a !important}",
        "mask{m\\61 sk-type:a !/**/impor\\74 ant}",
        "mask{\\000061ll/**/:unset!important}",
        "mask{all:initial\\;!important}",
        "mask{all:var(--x,foo;bar)!important}",
        "mask{mask-type:/*",
        "mask{foo:'unterminated",
        "@-webkit-keyfr\\61 mes k{to{all:initial}}",
        "@keyframes k{0%{opacity:0}to{MASK-type:alpha}}",
        "@media all{@starting-style { mask{all:unset} }}",
        "@\\69mport url(a.css);",
        "mask{all:unset ! important",
        "{/* unterminated",
    }) |s| try std.testing.expectError(error.UnprovedMaskCompetition, proveNoWriter(s));
}
