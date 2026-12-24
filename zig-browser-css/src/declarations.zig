const std = @import("std");
const stylesheet = @import("stylesheet.zig");
const source_text = @import("source_text.zig");
const tokenizer = @import("tokenizer.zig");

const Limits = stylesheet.Limits;
const ParseError = stylesheet.ParseError;
const Declaration = stylesheet.Declaration;
const trimCss = source_text.trimCss;
const stripCommentsInline = source_text.stripCommentsInline;
const isWhitespace = tokenizer.isWhitespace;

pub fn parseInlineDeclarations(allocator: std.mem.Allocator, input: []const u8, limits: Limits) ParseError![]Declaration {
    if (input.len > limits.max_input_bytes) return error.InputTooLarge;
    return parseDeclarations(allocator, input, limits.max_declarations_per_rule);
}

pub fn parseDeclarations(allocator: std.mem.Allocator, raw: []const u8, max_decls: usize) ![]Declaration {
    var decls: std.ArrayList(Declaration) = .empty;
    errdefer decls.deinit(allocator);

    var i: usize = 0;
    var decl_start: usize = 0;
    var paren_depth: usize = 0;
    var bracket_depth: usize = 0;
    var quote: u8 = 0;

    while (i <= raw.len) : (i += 1) {
        const at_end = (i == raw.len);
        if (!at_end) {
            const c = raw[i];
            if (quote != 0) {
                if (c == '\\' and i + 1 < raw.len) {
                    i += 1;
                } else if (c == quote) {
                    quote = 0;
                }
                continue;
            }
            if (c == '/' and i + 1 < raw.len and raw[i + 1] == '*') {
                i += 2;
                while (i + 1 < raw.len and !(raw[i] == '*' and raw[i + 1] == '/')) : (i += 1) {}
                if (i + 1 < raw.len) i += 1;
                continue;
            }
            if (c == '"' or c == '\'') {
                quote = c;
                continue;
            }
            if (c == '(') {
                paren_depth += 1;
                continue;
            }
            if (c == ')' and paren_depth > 0) {
                paren_depth -= 1;
                continue;
            }
            if (c == '[') {
                bracket_depth += 1;
                continue;
            }
            if (c == ']' and bracket_depth > 0) {
                bracket_depth -= 1;
                continue;
            }
            if (c != ';' or paren_depth > 0 or bracket_depth > 0) continue;
        }

        const chunk = trimCss(raw[decl_start..i]);
        decl_start = i + 1;
        if (chunk.len == 0) continue;
        if (decls.items.len >= max_decls) break;

        if (parseSingleDeclaration(chunk)) |decl| {
            try decls.append(allocator, decl);
        }
    }
    return decls.toOwnedSlice(allocator);
}

pub fn parseSingleDeclaration(chunk: []const u8) ?Declaration {
    const colon_idx = std.mem.indexOfScalar(u8, chunk, ':') orelse return null;
    const prop = stripCommentsInline(trimCss(chunk[0..colon_idx]));
    if (prop.len == 0) return null;
    if (!isValidPropertyName(prop)) return null;

    var val = trimCss(chunk[colon_idx + 1 ..]);
    if (val.len == 0) return null;

    var important = false;
    if (stripImportant(val)) |stripped| {
        val = stripped;
        important = true;
    }
    if (val.len == 0) return null;
    return .{
        .property = prop,
        .value = val,
        .important = important,
    };
}

pub fn isValidPropertyName(name: []const u8) bool {
    if (name.len == 0) return false;
    if (std.mem.startsWith(u8, name, "--")) return name.len > 2;
    for (name) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) return false;
    }
    return true;
}

pub fn stripImportant(val: []const u8) ?[]const u8 {
    const trimmed = trimCss(val);
    if (trimmed.len < 10) return null;
    const tail = trimmed[trimmed.len - 9 ..];
    if (!std.ascii.eqlIgnoreCase(tail, "important")) return null;
    var bang = trimmed.len - 9;
    while (bang > 0 and isWhitespace(trimmed[bang - 1])) : (bang -= 1) {}
    if (bang == 0 or trimmed[bang - 1] != '!') return null;
    return trimCss(trimmed[0 .. bang - 1]);
}
