//! Stock Chrome 158 feature queries have a smaller font-synthesis grammar
//! than the CSS Fonts grammar. This is not declaration or face admission.
const std = @import("std");
const cascade = @import("cascade");
const eq = std.ascii.eqlIgnoreCase;

/// Negative evidence only: leave every other query to normal validation.
/// Examine canonical parsed words, never substrings of custom properties,
/// escaped input, comments or pending substitutions.
pub fn rejects(property: []const u8, raw: []const u8) bool {
    if (eq(property, "font-synthesis-position")) return true;
    if (!eq(property, "font-synthesis") and !eq(property, "font-synthesis-style")) return false;
    const priority = cascade.declarationImportantAt(raw) catch return false;
    const value = std.mem.trim(u8, raw[0 .. priority orelse raw.len], " \t\n\r\x0c");
    switch (cascade.specifiedValue(property, value)) {
        .valid => |serial| {
            if (std.mem.indexOfScalar(u8, serial.slice(), '(') != null) return false;
            var words = std.mem.tokenizeScalar(u8, serial.slice(), ' ');
            while (words.next()) |word| {
                if (eq(word, "position") or eq(word, "oblique-only")) return true;
            }
        },
        .unsupported, .invalid => {},
    }
    return false;
}

test "stock synthesis support narrows only the reference query, not the specified grammar" {
    const check = std.testing.expect;
    for ([_][]const u8{ "position", "weight position", "position small-caps style", "oblique-only", "small-caps oblique-only", "OBLIQUE-ONLY !important" }) |raw| {
        try check(rejects("font-synthesis", raw));
    }
    try check(rejects("FONT-SYNTHESIS-STYLE", "Oblique-Only"));
    try check(rejects("font-synthesis-position", "initial"));
    for ([_][]const u8{ "none", "small-caps style weight", "style /*position*/", "weight", "var(--position)", "var(--f, position)", "var(--f, position weight)", "inherit" }) |raw| {
        try check(!rejects("font-synthesis", raw));
    }
    try check(!rejects("font-synthesis-weight", "none"));
    try check(!rejects("font-synthesis-style", "auto"));
    try check(!rejects("--font-synthesis", "position"));
    try check(cascade.declarationEvidence("font-synthesis:weight position") == .supported);
    try check(cascade.declarationEvidence("font-synthesis-style:oblique-only") == .supported);
    try check(cascade.declarationEvidence("font-synthesis-position:none") == .supported);
}
