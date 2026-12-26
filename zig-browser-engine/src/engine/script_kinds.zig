//! What the attributes of a `<script>` and the headers of its file say: whether it is script at all,
//! and of which kind.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const loads_mod = @import("loads.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const names = dom_runtime_mod.names;

pub const Kind = enum { classic, module };

const spaces = " \t\n\x0c\r";

/// WHATWG MIME Sniffing, "JavaScript MIME type".
const script_types = std.StaticStringMapWithEql(void, std.static_string_map.eqlAsciiIgnoreCase).initComptime(.{
    .{"application/ecmascript"}, .{"application/javascript"}, .{"application/x-ecmascript"}, .{"application/x-javascript"},
    .{"text/ecmascript"},        .{"text/javascript"},        .{"text/javascript1.0"},       .{"text/javascript1.1"},
    .{"text/javascript1.2"},     .{"text/javascript1.3"},     .{"text/javascript1.4"},       .{"text/javascript1.5"},
    .{"text/jscript"},           .{"text/livescript"},        .{"text/x-ecmascript"},        .{"text/x-javascript"},
});

/// Null for what is no script, such as data.
pub fn kindOf(doc: *const Dom, id: NodeId) ?Kind {
    const given = doc.getAttribute(id, "type");
    if (given) |text| {
        if (text.len == 0) return .classic;
        const trimmed = std.mem.trim(u8, text, spaces);
        if (std.ascii.eqlIgnoreCase(text, "module")) return .module;
        return if (script_types.has(trimmed)) .classic else null;
    }
    const language = doc.getAttribute(id, "language") orelse return .classic;
    if (language.len == 0) return .classic;
    var buf: [32]u8 = undefined;
    const as_type = std.fmt.bufPrint(&buf, "text/{s}", .{language}) catch return null;
    return if (script_types.has(as_type)) .classic else null;
}

/// The address as it is written, or null without one.
pub fn addressOf(doc: *const Dom, id: NodeId) ?[]const u8 {
    const n = doc.get(id).?;
    if (names.isHtml(n)) return doc.getAttribute(id, "src");
    if (doc.getAttribute(id, "href")) |href| return href;
    return n.attrs.items[dom_runtime_mod.attributes.findNs(n, names.xlink, "href") orelse return null].value;
}

/// The old attributes `for` and `event` can only say that a script runs as it always does.
pub fn isForLoading(doc: *const Dom, id: NodeId) bool {
    const target = std.mem.trim(u8, doc.getAttribute(id, "for") orelse return true, spaces);
    const event = std.mem.trim(u8, doc.getAttribute(id, "event") orelse return true, spaces);
    return std.ascii.eqlIgnoreCase(target, "window") and (std.ascii.eqlIgnoreCase(event, "onload") or std.ascii.eqlIgnoreCase(event, "onload()"));
}

/// The type in a header, without its parameters.
fn essenceOf(response: *const loads_mod.Response) ?[]const u8 {
    const text = response.header("content-type") orelse return null;
    return std.mem.trim(u8, text[0 .. std.mem.indexOfScalar(u8, text, ';') orelse text.len], spaces);
}

/// Whether the file may be used as such a script.
pub fn isScriptType(response: *const loads_mod.Response, kind: Kind) bool {
    const essence = essenceOf(response) orelse return kind == .classic;
    if (script_types.has(essence)) return true;
    if (kind == .module) return false;
    const sniffing = std.mem.trim(u8, response.header("x-content-type-options") orelse "", spaces);
    if (std.ascii.eqlIgnoreCase(sniffing, "nosniff")) return false;
    for ([_][]const u8{ "image/", "audio/", "video/", "text/csv" }) |other| if (std.ascii.startsWithIgnoreCase(essence, other)) return false;
    return true;
}

pub fn isJsonType(response: *const loads_mod.Response) bool {
    const essence = essenceOf(response) orelse return false;
    const slash = std.mem.indexOfScalar(u8, essence, '/') orelse return false;
    if (!isToken(essence[0..slash]) or !isToken(essence[slash + 1 ..])) return false;
    return std.ascii.eqlIgnoreCase(essence, "application/json") or std.ascii.eqlIgnoreCase(essence, "text/json") or std.ascii.endsWithIgnoreCase(essence, "+json");
}

/// WHATWG MIME Sniffing, "HTTP token code points".
fn isToken(text: []const u8) bool {
    for (text) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "!#$%&'*+-.^_`|~", c) == null) return false;
    return text.len > 0;
}

/// The attribute `crossorigin`.
pub fn corsOf(doc: *const Dom, id: NodeId) loads_mod.Cors {
    const given = doc.getAttribute(id, "crossorigin") orelse return .none;
    return if (std.ascii.eqlIgnoreCase(given, "use-credentials")) .credentials else .anonymous;
}

/// The text without a byte order mark.
pub fn withoutMark(text: []const u8) []const u8 {
    return if (std.mem.startsWith(u8, text, "\u{FEFF}")) text[3..] else text;
}
