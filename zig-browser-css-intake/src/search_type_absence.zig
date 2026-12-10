//! Exact form-control type absence over original immutable HTML bytes. Not an
//! HTML tokenizer, CSS evaluator, or evidence about effective input types.
const std = @import("std");
const ws = " \t\r\n\x0c";
const max_source = 64 * 1024;
const max_candidates = 2048;

fn space(c: u8) bool {
    return std.mem.indexOfScalar(u8, ws, c) != null;
}

pub const ControlType = enum { search, color, file, range };

fn possibleTypeValue(suffix: []const u8, wanted: ControlType) bool {
    // A type attribute's raw name is ASCII-case-insensitively "type".
    // After the name the tokenizer either encounters HTML space / '='
    // or there can be no nonempty type value on this lexical candidate.
    const rest = std.mem.trimStart(u8, suffix, ws);
    if (rest.len == 0 or rest[0] != '=') return false;
    const raw = std.mem.trimStart(u8, rest[1..], ws);
    if (raw.len == 0) return true;
    const quoted = raw[0] == '\'' or raw[0] == '"';
    const candidate = if (quoted) value: {
        const end = std.mem.indexOfScalarPos(u8, raw, 1, raw[0]) orelse return true;
        break :value raw[1..end];
    } else value: {
        var end: usize = 0;
        while (end < raw.len and !space(raw[end]) and raw[end] != '>') : (end += 1) {}
        if (end == raw.len or end == 0) return true;
        break :value raw[0..end];
    };
    // No entity decode, malformed delimiters, control bytes, or Unicode
    // guesses: uncertainty means the selector cannot be proven absent.
    for (candidate) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '/' or
            c == ':' or c == '.' or c == '+')) return true;
    }
    return std.ascii.eqlIgnoreCase(candidate, @tagName(wanted));
}

/// Call only for a validated, scripts-off, fixed top-level HTML frame.
/// Deliberately considers every raw substring, even inside comments, other
/// attribute names/values and unrendered subtrees. This can only suppress
/// an optimization. The raw scan catches duplicate/hidden authored type
/// text and does not assume that selector matching uses input.type.
pub fn definitelyAbsent(source: []const u8) bool {
    return definitelyAbsentForControl(source, .search);
}

pub fn definitelyAbsentForControl(source: []const u8, wanted: ControlType) bool {
    if (source.len == 0 or source.len > max_source or !std.unicode.utf8ValidateSlice(source) or
        std.mem.indexOfScalar(u8, source, 0) != null or
        std.ascii.findIgnoreCase(source, "shadowroot") != null or
        std.ascii.findIgnoreCase(source, "<isindex") != null) return false;
    var tail = source;
    var budget: usize = max_candidates;
    while (std.ascii.findIgnoreCase(tail, "type")) |at| {
        if (budget == 0 or possibleTypeValue(tail[at + "type".len ..], wanted)) return false;
        budget -= 1;
        tail = tail[at + 1 ..];
    }
    return true;
}

test "input effective type and existence of unrelated type values are not used as selector proof" {
    for ([_][]const u8{
        "<input>",                             "<input type=text placeholder=Search>", "<meta name=search>",    "<link type='image/png'>",
        "<button type=submit>Search</button>", "<div>search</div>",                    "<div id=search></div>",
    }) |source| try std.testing.expect(definitelyAbsent(source));
    for ([_][]const u8{
        "<input type=search>",                       "<INPUT TYPE='SEARCH'>",        "<input type='se&#97;rch'>",
        "<div type=search></div>",                   "<svg type=search></svg>",      "<input type=text type=search>",
        "<!-- <input type=search> -->",              "<div data-type=search></div>", "<input type='search",
        "<template shadowrootmode=open></template>", "<input type=search>\x00",      "<input type=\"s\\earch\">",
        "<isindex>",
    }) |source| try std.testing.expect(!definitelyAbsent(source));
}

test "color and file absence retain live or ambiguous authored types" {
    inline for (.{ ControlType.color, ControlType.file, ControlType.range }) |kind| {
        try std.testing.expect(definitelyAbsentForControl("<input type=text><button type=submit>", kind));
        try std.testing.expect(!definitelyAbsentForControl("<input type=" ++ @tagName(kind) ++ ">", kind));
        try std.testing.expect(!definitelyAbsentForControl("<input type=text type=" ++ @tagName(kind) ++ ">", kind));
        try std.testing.expect(!definitelyAbsentForControl("<input type='&#102;ile'>", kind));
    }
}
