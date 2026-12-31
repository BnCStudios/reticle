const std = @import("std");
const stylesheet = @import("stylesheet.zig");
const tokenizer = @import("tokenizer.zig");
const source_text = @import("source_text.zig");

const isIdentLike = source_text.isIdentLike;
const findMatchingParen = source_text.findMatchingParen;
const findTopLevelComma = source_text.findTopLevelComma;

pub const VarError = error{
    VarCycle,
    VarDepthExceeded,
    VarOutputTooLarge,
    VarNotFound,
    InvalidVarSyntax,
    OutOfMemory,
};

pub fn resolveVars(
    allocator: std.mem.Allocator,
    raw: []const u8,
    custom_props: *const std.StringHashMap([]const u8),
    limits: stylesheet.Limits,
) VarError![]u8 {
    var visited: [32][]const u8 = undefined;
    return resolveVarsInner(allocator, raw, custom_props, &visited, 0, 0, limits);
}

fn isValidCustomPropName(name: []const u8) bool {
    if (!std.mem.startsWith(u8, name, "--") or name.len <= 2) return false;
    for (name[2..]) |c| {
        if (tokenizer.isWhitespace(c)) return false;
        if (c == '(' or c == ')' or c == ',' or c == ';' or c == ':' or c == '"' or c == '\'' or c == '{' or c == '}') {
            return false;
        }
        if (c < 0x20 or c == 0x7f) return false;
    }
    return true;
}

const Call = struct { start: usize, end: usize, name: []const u8, fallback: ?[]const u8 };

/// The first `var()` in `raw` from `from` on.
fn nextCall(raw: []const u8, from: usize) error{InvalidVarSyntax}!?Call {
    var i = from;
    while (i + 4 <= raw.len) : (i += 1) {
        if (raw[i + 3] != '(' or !std.ascii.eqlIgnoreCase(raw[i .. i + 4], "var(") or (i > 0 and isIdentLike(raw[i - 1]))) continue;
        const close = findMatchingParen(raw, i + 3) orelse return error.InvalidVarSyntax;
        const inner = source_text.trimCss(raw[i + 4 .. close]);
        const comma = findTopLevelComma(inner);
        const name = source_text.trimCss(if (comma) |at| inner[0..at] else inner);
        if (!isValidCustomPropName(name)) return error.InvalidVarSyntax;
        return .{
            .start = i,
            .end = close + 1,
            .name = name,
            .fallback = if (comma) |at| source_text.trimCss(inner[at + 1 ..]) else null,
        };
    }
    return null;
}

/// A custom property that a value may need.
pub const Reference = struct {
    name: []const u8,
    /// Where to go on in the list when it has a value, past what its fallback refers to.
    after: usize,
};

/// Appends what `raw` refers to, each name before those in its fallback. Ends early where
/// `resolveVars` would fail.
pub fn appendReferences(a: std.mem.Allocator, out: *std.ArrayList(Reference), raw: []const u8, limits: stylesheet.Limits) error{OutOfMemory}!void {
    return appendReferencesAt(a, out, raw, 0, limits);
}

fn appendReferencesAt(a: std.mem.Allocator, out: *std.ArrayList(Reference), raw: []const u8, depth: u8, limits: stylesheet.Limits) error{OutOfMemory}!void {
    if (depth > limits.max_var_depth) return;
    var from: usize = 0;
    while (nextCall(raw, from) catch return) |call| : (from = call.end) {
        const at = out.items.len;
        try out.append(a, .{ .name = call.name, .after = undefined });
        if (call.fallback) |fallback| try appendReferencesAt(a, out, fallback, depth + 1, limits);
        out.items[at].after = out.items.len;
    }
}

fn append(allocator: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8, limits: stylesheet.Limits) VarError!void {
    if (text.len > limits.max_var_bytes -| out.items.len) return error.VarOutputTooLarge;
    try out.appendSlice(allocator, text);
}

fn resolveVarsInner(
    allocator: std.mem.Allocator,
    raw: []const u8,
    custom_props: *const std.StringHashMap([]const u8),
    visited: *[32][]const u8,
    visited_len: usize,
    depth: u8,
    limits: stylesheet.Limits,
) VarError![]u8 {
    if (depth > limits.max_var_depth or visited_len >= visited.len) return error.VarDepthExceeded;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var from: usize = 0;
    while (try nextCall(raw, from)) |call| : (from = call.end) {
        try append(allocator, &out, raw[from..call.start], limits);
        const text = valueOf(allocator, call.name, custom_props, visited, visited_len, depth, limits) catch |err| switch (err) {
            error.VarNotFound, error.VarCycle => try resolveVarsInner(allocator, call.fallback orelse return err, custom_props, visited, visited_len, depth + 1, limits),
            else => return err,
        };
        defer allocator.free(text);
        try append(allocator, &out, text, limits);
    }
    try append(allocator, &out, raw[from..], limits);
    return out.toOwnedSlice(allocator);
}

fn valueOf(
    allocator: std.mem.Allocator,
    name: []const u8,
    custom_props: *const std.StringHashMap([]const u8),
    visited: *[32][]const u8,
    visited_len: usize,
    depth: u8,
    limits: stylesheet.Limits,
) VarError![]u8 {
    for (visited[0..visited_len]) |known| if (std.mem.eql(u8, known, name)) return error.VarCycle;
    const value = custom_props.get(name) orelse return error.VarNotFound;
    visited[visited_len] = name;
    return resolveVarsInner(allocator, value, custom_props, visited, visited_len + 1, depth + 1, limits);
}
