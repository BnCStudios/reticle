//! Exact form-control type absence over original immutable HTML bytes. Not an
//! HTML tokenizer, CSS evaluator, or evidence about effective input types.
const std = @import("std");
const ws = " \t\r\n\x0c";
const max_source = 64 * 1024;
const max_fixed_capture_source = 128 * 1024;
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
    return definitelyAbsentWithBudget(source, wanted, false);
}

/// The same raw reader and candidate ceiling, with the broader input cost
/// explicitly authorized only by the fixed, captured host profile.
pub fn definitelyAbsentWithBudget(source: []const u8, wanted: ControlType, fixed_capture: bool) bool {
    const limit: usize = if (fixed_capture) max_fixed_capture_source else max_source;
    return definitelyAbsentBounded(source, wanted, limit);
}

/// This is usable only after the same original HTML binding that owns the
/// larger archival DOM budget. Keep the very same raw witness and limits on
/// possible attributes and ambiguity (including shadow/legacy input).
pub fn definitelyAbsentInAuthenticatedArchive(source: []const u8, wanted: ControlType) bool {
    return definitelyAbsentBounded(source, wanted, 384 * 1024);
}

fn definitelyAbsentBounded(source: []const u8, wanted: ControlType, limit: usize) bool {
    if (source.len == 0 or source.len > limit or !std.unicode.utf8ValidateSlice(source) or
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

/// Bound whole authored bytes; do not infer absence from projected DOM.
pub fn noInputOpenerInArchive(source: []const u8) bool {
    if (source.len == 0 or source.len > 384 * 1024 or !std.unicode.utf8ValidateSlice(source) or
        std.mem.indexOfScalar(u8, source, 0) != null) return false;
    // Input elements cannot be implied by the HTML binding. Treat even
    // lexical false positives (comments, attributes, longer names) as
    // unknown. Keep shadow and legacy input synthesis out of this witness.
    return std.ascii.findIgnoreCase(source, "<input") == null and
        std.ascii.findIgnoreCase(source, "<isindex") == null and
        std.ascii.findIgnoreCase(source, "shadowroot") == null;
}

test "archived no-input opener proof refuses late, ambiguous and legacy controls" {
    const a = std.testing.allocator;
    const padded = try a.alloc(u8, 384 * 1024 + 1);
    defer a.free(padded);
    @memset(padded, ' ');
    try std.testing.expect(noInputOpenerInArchive(padded[0 .. padded.len - 1]));
    try std.testing.expect(!noInputOpenerInArchive(padded));
    for ([_][]const u8{ "<iNPut type='&#102;ile'>", "<isindex>", "<template shadowrootmode=open>", "<!-- <input -->" }) |witness| {
        const region = padded[0 .. padded.len - 1];
        @memcpy(region[region.len - witness.len ..], witness);
        try std.testing.expect(!noInputOpenerInArchive(region));
        @memset(region[region.len - witness.len ..], ' ');
    }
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

test "fixed capture scanner retains late or encoded candidate values in larger documents" {
    const a = std.testing.allocator;
    const owned = try a.alloc(u8, max_fixed_capture_source + 1);
    defer a.free(owned);
    @memset(owned, ' ');
    const term = "<input type=text>";
    @memcpy(owned[0..term.len], term);
    const over_legacy = owned[0 .. max_source + 32];
    try std.testing.expect(!definitelyAbsentForControl(over_legacy, .search));
    try std.testing.expect(definitelyAbsentWithBudget(over_legacy, .search, true));
    try std.testing.expect(definitelyAbsentWithBudget(owned[0..max_fixed_capture_source], .search, true));
    try std.testing.expect(!definitelyAbsentWithBudget(owned, .search, true));
    const late = "<input type='se&#97;rch'>";
    @memcpy(over_legacy[over_legacy.len - late.len ..], late);
    try std.testing.expect(!definitelyAbsentWithBudget(over_legacy, .search, true));
}

test "authenticated archive keeps real, encoded or late search and file values" {
    const a = std.testing.allocator;
    const html = try a.alloc(u8, 384 * 1024 + 1);
    defer a.free(html);
    @memset(html, ' ');
    const bounded = html[0 .. html.len - 1];
    try std.testing.expect(!definitelyAbsentWithBudget(bounded, .search, true));
    inline for (.{ ControlType.search, ControlType.file }) |wanted| {
        try std.testing.expect(definitelyAbsentInAuthenticatedArchive(bounded, wanted));
        try std.testing.expect(!definitelyAbsentInAuthenticatedArchive(html, wanted));
        const late = "<input type=text TYPE=" ++ @tagName(wanted) ++ ">";
        @memcpy(bounded[bounded.len - late.len ..], late);
        try std.testing.expect(!definitelyAbsentInAuthenticatedArchive(bounded, wanted));
        @memset(bounded[bounded.len - late.len ..], ' ');
        const encoded = "<input type='&#102;ile'>";
        @memcpy(bounded[bounded.len - encoded.len ..], encoded);
        try std.testing.expect(!definitelyAbsentInAuthenticatedArchive(bounded, wanted));
        @memset(bounded[bounded.len - encoded.len ..], ' ');
    }
}
