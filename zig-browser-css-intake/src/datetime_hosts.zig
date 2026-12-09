//! Conservative raw opener witness for stock Chromium temporal-control parts.
//! A true result means no possible host, not that live controls render.
const std = @import("std");

fn space(ch: u8) bool {
    return switch (ch) {
        ' ', '\t', '\r', '\n', '\x0c' => true,
        else => false,
    };
}

fn name(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '-' or ch == '_' or ch == ':' or ch == '.';
}

const non_temporal = [_][]const u8{
    "text",   "search",   "tel",   "url",  "email",  "password", "number", "range",
    "color",  "checkbox", "radio", "file", "button", "submit",   "reset",  "image",
    "hidden",
};

fn safeType(value: []const u8) bool {
    for (non_temporal) |kind|
        if (std.ascii.eqlIgnoreCase(kind, value)) return true;
    return false;
}

/// Parse a deliberately narrow subset of input openers. Prefix hits in
/// comments, text, unrelated longer names and unexpected token syntax can
/// make the whole document unproved. No tokenizer recovery is imitated.
fn nonTemporalInput(tail: []const u8) bool {
    const raw = tail[0..@min(tail.len, 2048)];
    var i: usize = 0;
    var saw_type = false;
    while (i < raw.len) {
        if (raw[i] == '>') return true;
        if (std.mem.startsWith(u8, raw[i..], "/>")) return true;
        if (!space(raw[i])) return false;
        while (i < raw.len and space(raw[i])) i += 1;
        if (i == raw.len) return false;
        if (raw[i] == '>' or std.mem.startsWith(u8, raw[i..], "/>")) continue;
        const at = i;
        while (i < raw.len and name(raw[i])) i += 1;
        if (i == at) return false;
        const is_type = std.ascii.eqlIgnoreCase(raw[at..i], "type");
        const name_end = i;
        while (i < raw.len and space(raw[i])) i += 1;
        if (i == raw.len) return false;
        if (raw[i] != '=') {
            if (is_type) return false;
            i = name_end;
            continue;
        }
        i += 1;
        while (i < raw.len and space(raw[i])) i += 1;
        if (i == raw.len) return false;
        const q = raw[i];
        var start = i;
        if (q == '\'' or q == '"') {
            i += 1;
            start = i;
            while (i < raw.len and raw[i] != q) i += 1;
            if (i == raw.len) return false;
        } else {
            while (i < raw.len and !space(raw[i]) and raw[i] != '>') : (i += 1) {
                switch (raw[i]) {
                    '\'', '"', '<', '=', '`' => return false,
                    else => {},
                }
            }
            if (i == raw.len or i == start) return false;
        }
        if (is_type) {
            if (saw_type or !safeType(raw[start..i])) return false;
            saw_type = true;
        }
        if (q == '\'' or q == '"') i += 1;
    }
    return false;
}

/// Call only for fresh immutable, scripts-off UTF-8 HTML and a trusted
/// profile pinned to the verified Chromium model. Absent type is HTML's
/// text default; explicit unknown/encoded/ambiguous type always refuses.
pub fn definitelyNoDatetimeHosts(source: []const u8) bool {
    if (source.len == 0 or source.len > 64 * 1024 or !std.unicode.utf8ValidateSlice(source) or
        std.mem.indexOfScalar(u8, source, 0) != null or std.ascii.findIgnoreCase(source, "<isindex") != null)
        return false;
    var rest = source;
    var remaining: usize = 256;
    while (std.ascii.findIgnoreCase(rest, "<input")) |at| {
        if (remaining == 0 or !nonTemporalInput(rest[at + "<input".len ..])) return false;
        remaining -= 1;
        // Do not jump to the end of this ambiguous candidate. A quoted
        // lookalike could cover an actual opener in another HTML context.
        rest = rest[at + 1 ..];
    }
    return true;
}

pub fn knownDatetimePart(name_bytes: []const u8) bool {
    for ([_][]const u8{
        "-webkit-datetime-edit-day-field",
        "-webkit-datetime-edit-fields-wrapper",
        "-webkit-datetime-edit-hour-field",
        "-webkit-datetime-edit-minute-field",
        "-webkit-datetime-edit-month-field",
        "-webkit-datetime-edit-text",
        "-webkit-datetime-edit-year-field",
    }) |part| {
        if (std.ascii.eqlIgnoreCase(name_bytes, part)) return true;
    }
    return false;
}

test "possible temporal hosts and HTML parser ambiguities never prove absence" {
    for ([_][]const u8{
        "<!doctype html><p>No input</p>",                 "<input>",
        "<INPUT TYPE='TeXt' aria-label='text > arrows'>", "<input type = text disabled >",
        "<input name='type=date' type=search />",         "<input value='a &amp; b'>",
        "<input id=foo type='checkbox'/>",                "<!-- <input type=text> -->",
    }) |source| try std.testing.expect(definitelyNoDatetimeHosts(source));

    for ([_][]const u8{
        "<input type=date>",          "<input type=TIME>",                            "<input type=month>",
        "<input type=week>",          "<input type=DATETIME-LOCAL>",                  "<input type='d&#97;te'>",
        "<input type=' date '>",      "<input type=text TYPE=date>",                  "<input type=date TYPE=text>",
        "<input type=unrecognized>",  "<input type>",                                 "<input type=''>",
        "<input type=>",              "<input type=text/>",                           "<input data='x'type=date>",
        "<input x='unterminated",     "<input x=foo=bar type=text>",                  "<input-other>",
        "<!-- <input type=date> -->", "<script>const s='<input type=date>'</script>", "<isindex>",
        "<input type=text>\x00",      "<input type=text>\xff",                        "<input x='outer <input type=date>' type=text>",
    }) |source| try std.testing.expect(!definitelyNoDatetimeHosts(source));
}
