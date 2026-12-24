const std = @import("std");

fn isJsIdentStart(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_' or c == '$';
}

fn isJsIdentContinue(c: u8) bool {
    return isJsIdentStart(c) or (c >= '0' and c <= '9');
}

fn skipWsAndComments(src: []const u8, start: usize) usize {
    var i = start;
    while (i < src.len) {
        const c = src[i];
        if (c == ' ' or c == '\t' or c == '\r' or c == '\n') {
            i += 1;
            continue;
        }
        if (c == '/' and i + 1 < src.len and src[i + 1] == '/') {
            i += 2;
            while (i < src.len and src[i] != '\n') : (i += 1) {}
            continue;
        }
        if (c == '/' and i + 1 < src.len and src[i + 1] == '*') {
            i += 2;
            while (i + 1 < src.len and !(src[i] == '*' and src[i + 1] == '/')) : (i += 1) {}
            i = if (i + 1 < src.len) i + 2 else src.len;
            continue;
        }
        break;
    }
    return i;
}

fn skipQuotedLiteral(src: []const u8, start: usize) usize {
    const quote = src[start];
    var i = start + 1;
    while (i < src.len) {
        if (src[i] == '\\') {
            i = @min(i + 2, src.len);
            continue;
        }
        if (src[i] == quote) return i + 1;
        i += 1;
    }
    return src.len;
}

fn findAssignRhsEnd(src: []const u8, start: usize) usize {
    var i = start;
    var paren_depth: usize = 0;
    var bracket_depth: usize = 0;
    var brace_depth: usize = 0;
    var last_sig: u8 = 0;

    while (i < src.len) {
        const c = src[i];
        if (c == '\'' or c == '"') {
            i = skipQuotedLiteral(src, i);
            last_sig = 's';
            continue;
        }
        if (c == '`') {
            i += 1;
            while (i < src.len) {
                if (src[i] == '\\') {
                    i = @min(i + 2, src.len);
                    continue;
                }
                if (src[i] == '$' and i + 1 < src.len and src[i + 1] == '{') {
                    i += 2;
                    var tpl_depth: usize = 1;
                    while (i < src.len and tpl_depth > 0) {
                        if (src[i] == '\'' or src[i] == '"') {
                            i = skipQuotedLiteral(src, i);
                            continue;
                        }
                        if (src[i] == '{') tpl_depth += 1 else if (src[i] == '}') tpl_depth -= 1;
                        i += 1;
                    }
                    continue;
                }
                if (src[i] == '`') {
                    i += 1;
                    break;
                }
                i += 1;
            }
            last_sig = 's';
            continue;
        }
        if (c == '/' and i + 1 < src.len and src[i + 1] == '/') {
            i += 2;
            while (i < src.len and src[i] != '\n') : (i += 1) {}
            continue;
        }
        if (c == '/' and i + 1 < src.len and src[i + 1] == '*') {
            i += 2;
            while (i + 1 < src.len and !(src[i] == '*' and src[i + 1] == '/')) : (i += 1) {}
            i = if (i + 1 < src.len) i + 2 else src.len;
            continue;
        }

        if (paren_depth == 0 and bracket_depth == 0 and brace_depth == 0) {
            if (c == ';' or c == ',' or c == ')' or c == ']' or c == '}') {
                return i;
            }
            if (c == '\n') {
                const continues = switch (last_sig) {
                    0, '+', '-', '*', '/', '%', '&', '|', '^', '?', ':', '=', '(', '[', '{', ',' => true,
                    else => false,
                };
                if (!continues) return i;
                i += 1;
                continue;
            }
        }

        switch (c) {
            '(' => paren_depth += 1,
            ')' => if (paren_depth > 0) {
                paren_depth -= 1;
            },
            '[' => bracket_depth += 1,
            ']' => if (bracket_depth > 0) {
                bracket_depth -= 1;
            },
            '{' => brace_depth += 1,
            '}' => if (brace_depth > 0) {
                brace_depth -= 1;
            },
            else => {},
        }
        if (c != ' ' and c != '\t' and c != '\r' and c != '\n') {
            last_sig = c;
        }
        i += 1;
    }
    return src.len;
}

/// Rewrites live `document.cookie` reads and writes in JS source into direct
/// host-backed `__zbe_getCookie()` / `__zbe_setCookie(...)` calls while
/// preserving string literals, template literals, and comments verbatim.
/// Returns `null` when `source` contains no `document.cookie` accesses.
pub fn rewriteDocumentCookieSourceAlloc(allocator: std.mem.Allocator, source: []const u8) !?[]u8 {
    if (std.mem.indexOf(u8, source, "cookie") == null) return null;
    if (std.mem.indexOf(u8, source, "document") == null) return null;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    const changed = try rewriteCookieSlice(allocator, source, &out, 0);
    if (!changed) {
        out.deinit(allocator);
        return null;
    }
    return try out.toOwnedSlice(allocator);
}

fn rewriteCookieSlice(
    allocator: std.mem.Allocator,
    source: []const u8,
    out: *std.ArrayList(u8),
    depth: usize,
) !bool {
    if (depth > 16) {
        try out.appendSlice(allocator, source);
        return false;
    }

    var changed = false;
    var i: usize = 0;
    var prev_sig: u8 = 0;

    while (i < source.len) {
        const c = source[i];

        // Preserve single/double-quoted strings verbatim.
        if (c == '\'' or c == '"') {
            const end = skipQuotedLiteral(source, i);
            try out.appendSlice(allocator, source[i..end]);
            i = end;
            prev_sig = 's';
            continue;
        }

        // Preserve template literals, rewriting inside `${...}` interpolations.
        if (c == '`') {
            try out.append(allocator, '`');
            i += 1;
            while (i < source.len) {
                if (source[i] == '\\') {
                    const end = @min(i + 2, source.len);
                    try out.appendSlice(allocator, source[i..end]);
                    i = end;
                    continue;
                }
                if (source[i] == '$' and i + 1 < source.len and source[i + 1] == '{') {
                    try out.appendSlice(allocator, "${");
                    i += 2;
                    const expr_start = i;
                    var tpl_depth: usize = 1;
                    while (i < source.len and tpl_depth > 0) {
                        if (source[i] == '\'' or source[i] == '"') {
                            i = skipQuotedLiteral(source, i);
                            continue;
                        }
                        if (source[i] == '{') {
                            tpl_depth += 1;
                        } else if (source[i] == '}') {
                            tpl_depth -= 1;
                            if (tpl_depth == 0) break;
                        }
                        i += 1;
                    }
                    const inner_changed = try rewriteCookieSlice(allocator, source[expr_start..i], out, depth + 1);
                    if (inner_changed) changed = true;
                    if (i < source.len and source[i] == '}') {
                        try out.append(allocator, '}');
                        i += 1;
                    }
                    continue;
                }
                const tc = source[i];
                try out.append(allocator, tc);
                i += 1;
                if (tc == '`') break;
            }
            prev_sig = 's';
            continue;
        }

        // Preserve line comments verbatim.
        if (c == '/' and i + 1 < source.len and source[i + 1] == '/') {
            const start = i;
            i += 2;
            while (i < source.len and source[i] != '\n') : (i += 1) {}
            try out.appendSlice(allocator, source[start..i]);
            continue;
        }

        // Preserve block comments verbatim.
        if (c == '/' and i + 1 < source.len and source[i + 1] == '*') {
            const start = i;
            i += 2;
            while (i + 1 < source.len and !(source[i] == '*' and source[i + 1] == '/')) : (i += 1) {}
            i = if (i + 1 < source.len) i + 2 else source.len;
            try out.appendSlice(allocator, source[start..i]);
            continue;
        }

        // Match standalone `document.cookie` or `document["cookie"]` / `document['cookie']`.
        if (prev_sig != '.' and
            std.mem.startsWith(u8, source[i..], "document") and
            (i == 0 or !isJsIdentContinue(source[i - 1])) and
            (i + 8 == source.len or !isJsIdentContinue(source[i + 8])))
        {
            const after_doc = skipWsAndComments(source, i + 8);
            var after_cookie: ?usize = null;

            if (after_doc < source.len and source[after_doc] == '.') {
                const prop_start = skipWsAndComments(source, after_doc + 1);
                if (std.mem.startsWith(u8, source[prop_start..], "cookie") and
                    (prop_start + 6 == source.len or !isJsIdentContinue(source[prop_start + 6])))
                {
                    after_cookie = prop_start + 6;
                }
            } else if (after_doc < source.len and source[after_doc] == '[') {
                const key_start = skipWsAndComments(source, after_doc + 1);
                if (std.mem.startsWith(u8, source[key_start..], "'cookie'") or
                    std.mem.startsWith(u8, source[key_start..], "\"cookie\""))
                {
                    const close_pos = skipWsAndComments(source, key_start + 8);
                    if (close_pos < source.len and source[close_pos] == ']') {
                        after_cookie = close_pos + 1;
                    }
                }
            }

            if (after_cookie) |end_cookie| {
                const op_pos = skipWsAndComments(source, end_cookie);
                const is_plain_assign = op_pos < source.len and
                    source[op_pos] == '=' and
                    (op_pos + 1 == source.len or (source[op_pos + 1] != '=' and source[op_pos + 1] != '>'));
                const is_plus_assign = op_pos + 1 < source.len and
                    source[op_pos] == '+' and source[op_pos + 1] == '=';

                if (is_plain_assign or is_plus_assign) {
                    const rhs_start = skipWsAndComments(source, op_pos + (if (is_plus_assign) @as(usize, 2) else @as(usize, 1)));
                    const rhs_end = findAssignRhsEnd(source, rhs_start);
                    changed = true;
                    if (is_plus_assign) {
                        try out.appendSlice(allocator, "(__zbe_setCookie(__zbe_getCookie() + (");
                        _ = try rewriteCookieSlice(allocator, source[rhs_start..rhs_end], out, depth + 1);
                        try out.appendSlice(allocator, ")))");
                    } else {
                        try out.appendSlice(allocator, "(__zbe_setCookie(");
                        _ = try rewriteCookieSlice(allocator, source[rhs_start..rhs_end], out, depth + 1);
                        try out.appendSlice(allocator, "))");
                    }
                    i = rhs_end;
                    prev_sig = ')';
                    continue;
                } else {
                    changed = true;
                    try out.appendSlice(allocator, "(__zbe_getCookie())");
                    i = end_cookie;
                    prev_sig = ')';
                    continue;
                }
            }
        }

        try out.append(allocator, c);
        if (c != ' ' and c != '\t' and c != '\r' and c != '\n') {
            prev_sig = c;
        }
        i += 1;
    }

    return changed;
}
