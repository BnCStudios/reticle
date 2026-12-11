//! Match :placeholder-shown from the immutable fresh stock HTML control
//! state. The value witness is distinct from painting ::placeholder glyphs.
const std = @import("std");
const cascade = @import("cascade");

fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn attribute(attrs: []const cascade.Attribute, name: []const u8) ?[]const u8 {
    for (attrs) |attr| if (eq(attr.name, name)) return attr.value;
    return null;
}

pub fn input(attrs: []const cascade.Attribute) ?bool {
    _ = attribute(attrs, "placeholder") orelse return false;
    const kind = attribute(attrs, "type") orelse "text";
    // HTML's invalid-value default is text. The listed distinct HTML
    // control states never expose a text placeholder.
    for ([_][]const u8{
        "hidden",   "date",  "month", "week",   "time",  "datetime-local", "range",  "color",
        "checkbox", "radio", "file",  "submit", "image", "reset",          "button",
    }) |no_placeholder| if (eq(kind, no_placeholder)) return false;
    const authored = attribute(attrs, "value") orelse return true;
    if (std.mem.indexOfAny(u8, authored, "&\x00") != null) return null;
    if (eq(kind, "number")) return !validHTMLFloatingPoint(authored);
    const strip_whitespace = eq(kind, "email") or eq(kind, "url");
    // The single-line value sanitizers remove CR/LF; email and URL
    // also strip ASCII whitespace, so an all-whitespace value is empty.
    for (authored) |byte| switch (byte) {
        '\r', '\n' => {},
        ' ', '\t', '\x0c' => if (!strip_whitespace) return false,
        else => return false,
    };
    return true;
}

fn validHTMLFloatingPoint(raw: []const u8) bool {
    if (raw.len == 0) return false;
    var i: usize = @intFromBool(raw[0] == '-');
    const begin = i;
    while (i < raw.len and std.ascii.isDigit(raw[i])) : (i += 1) {}
    const integral_n = i - begin;
    if (i < raw.len and raw[i] == '.') {
        i += 1;
        const begin_fraction = i;
        while (i < raw.len and std.ascii.isDigit(raw[i])) : (i += 1) {}
        if (i == begin_fraction) return false;
    } else if (integral_n == 0) return false;
    if (i < raw.len and (raw[i] == 'e' or raw[i] == 'E')) {
        i += 1;
        if (i < raw.len and (raw[i] == '-' or raw[i] == '+')) i += 1;
        const exponent_start = i;
        while (i < raw.len and std.ascii.isDigit(raw[i])) : (i += 1) {}
        if (i == exponent_start) return false;
    }
    return i == raw.len and std.math.isFinite(std.fmt.parseFloat(f64, raw) catch return false);
}

/// Blink's pinned HTML form-state lane. Disabled, readonly and
/// willValidate are intentionally separate from these two CSS states.
pub fn requirement(tag: []const u8, attrs: []const cascade.Attribute) cascade.FormRequirement {
    const authored = attribute(attrs, "required") != null;
    if (eq(tag, "textarea") or eq(tag, "select"))
        return if (authored) .required else .optional;
    if (eq(tag, "button")) return .optional;
    if (!eq(tag, "input")) return .not_applicable;
    const kind = attribute(attrs, "type") orelse "text";
    for ([_][]const u8{ "hidden", "range", "color", "submit", "image", "reset", "button" }) |not_required|
        if (eq(kind, not_required)) return .optional;
    return if (authored) .required else .optional;
}

pub fn textarea(attrs: []const cascade.Attribute, literal_rcdata: []const u8) ?bool {
    _ = attribute(attrs, "placeholder") orelse return false;
    if (std.mem.indexOfAny(u8, literal_rcdata, "&\x00") != null) return null;
    // Initial RCDATA drops one leading LF after newline preprocessing,
    // not all whitespace and not the content-independent value attr.
    const cleaned = if (std.mem.startsWith(u8, literal_rcdata, "\r\n"))
        literal_rcdata[2..]
    else if (literal_rcdata.len != 0 and (literal_rcdata[0] == '\r' or literal_rcdata[0] == '\n'))
        literal_rcdata[1..]
    else
        literal_rcdata;
    return cleaned.len == 0;
}

test "initial input and RCDATA sanitize without guessing unsupported reference bytes" {
    const test_ = std.testing;
    try test_.expectEqual(@as(?bool, true), input(&.{.{ .name = "placeholder", .value = "" }}));
    try test_.expectEqual(@as(?bool, false), input(&.{ .{ .name = "placeholder", .value = "" }, .{ .name = "value", .value = " " } }));
    try test_.expectEqual(@as(?bool, true), input(&.{ .{ .name = "placeholder", .value = "hint" }, .{ .name = "type", .value = "URL" }, .{ .name = "value", .value = " \t\r\n" } }));
    try test_.expectEqual(@as(?bool, false), input(&.{ .{ .name = "placeholder", .value = "" }, .{ .name = "type", .value = "date" } }));
    try test_.expectEqual(@as(?bool, null), input(&.{ .{ .name = "placeholder", .value = "" }, .{ .name = "value", .value = "&NewLine;" } }));
    for ([_][]const u8{ "1", "-1", ".1", "0.1", "-.1", "12e+2", "1E-12" }) |valid| try test_.expect(validHTMLFloatingPoint(valid));
    for ([_][]const u8{ "NaN", " ", "+1", "1.", "1e", "1e309", " 1", "-" }) |invalid| try test_.expect(!validHTMLFloatingPoint(invalid));
    const html: []const cascade.Attribute = &.{ .{ .name = "placeholder", .value = "" }, .{ .name = "value", .value = "not used" } };
    try test_.expectEqual(@as(?bool, true), textarea(html, "\r\n"));
    try test_.expectEqual(@as(?bool, false), textarea(html, "\r\n\n"));
    try test_.expectEqual(@as(?bool, false), textarea(html, " "));
    try test_.expectEqual(@as(?bool, null), textarea(html, "&#10;"));
}

test "initial required state follows applicability and boolean presence not string spellings or disabled validation" {
    const Req = cascade.FormRequirement;
    const a: []const cascade.Attribute = &.{ .{ .name = "required", .value = "false" }, .{ .name = "disabled", .value = "" } };
    try std.testing.expectEqual(Req.required, requirement("input", a));
    try std.testing.expectEqual(Req.required, requirement("textarea", a));
    try std.testing.expectEqual(Req.required, requirement("select", a));
    try std.testing.expectEqual(Req.optional, requirement("button", a));
    try std.testing.expectEqual(Req.not_applicable, requirement("fieldset", a));
    try std.testing.expectEqual(Req.not_applicable, requirement("div", a));
    try std.testing.expectEqual(Req.optional, requirement("input", &.{ .{ .name = "type", .value = "COLOR" }, .{ .name = "required", .value = "" } }));
    try std.testing.expectEqual(Req.required, requirement("input", &.{ .{ .name = "type", .value = "wrong name" }, .{ .name = "required", .value = "" } }));
    try std.testing.expectEqual(Req.optional, requirement("input", &.{}));
}
