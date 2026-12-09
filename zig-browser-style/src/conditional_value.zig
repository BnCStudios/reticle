const std = @import("std");
const vars = @import("variables.zig");

const Scan = struct {
    has_var: bool = false,
};

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '-' or c >= 0x80;
}

fn skipTrivia(raw: []const u8, i: *usize) error{Invalid}!void {
    while (i.* < raw.len) {
        if (std.mem.indexOfScalar(u8, " \t\n\r\x0c", raw[i.*]) != null) {
            i.* += 1;
        } else if (std.mem.startsWith(u8, raw[i.*..], "/*")) {
            i.* = (std.mem.indexOfPos(u8, raw, i.* + 2, "*/") orelse return error.Invalid) + 2;
        } else return;
    }
}

fn quoted(raw: []const u8, i: *usize) error{Invalid}!void {
    const q = raw[i.*];
    i.* += 1;
    while (i.* < raw.len) : (i.* += 1) {
        const c = raw[i.*];
        if (c == q) {
            i.* += 1;
            return;
        }
        if (c == '\n' or c == '\r' or c == '\x0c') return error.Invalid;
        if (c == '\\') {
            i.* += 1;
            if (i.* == raw.len) return error.Invalid;
            if (raw[i.*] == '\r' and i.* + 1 < raw.len and raw[i.* + 1] == '\n') i.* += 1;
        }
    }
    return error.Invalid;
}

fn components(raw: []const u8, i: *usize, closing: ?u8, depth: usize, fallback: bool, result: *Scan) error{Invalid}!void {
    if (depth > 16) return error.Invalid;
    while (true) {
        try skipTrivia(raw, i);
        if (i.* == raw.len) {
            if (closing != null) return error.Invalid;
            return;
        }
        // These are CSS component tokens, not HTML comments. In particular
        // the exclamation mark inside a CDO is not a priority delimiter.
        if (vars.legacyMarkerLength(raw[i.*..])) |bytes| {
            i.* += bytes;
            continue;
        }
        const c = raw[i.*];
        if (closing != null and c == closing.?) {
            i.* += 1;
            return;
        }
        switch (c) {
            ')', ']', '}', '\\', 0 => return error.Invalid,
            '!', ';' => {
                if (fallback) return error.Invalid;
                if (depth == 0) {
                    if (c == ';') return error.Invalid;
                    i.* += 1;
                    try skipTrivia(raw, i);
                    const keyword = "important";
                    if (raw.len - i.* < keyword.len or !std.ascii.eqlIgnoreCase(raw[i.*..][0..keyword.len], keyword)) return error.Invalid;
                    i.* += keyword.len;
                    try skipTrivia(raw, i);
                    if (i.* != raw.len) return error.Invalid;
                    return;
                }
                i.* += 1;
            },
            '\'', '"' => {
                try quoted(raw, i);
            },
            '(', '[', '{' => {
                i.* += 1;
                const end: u8 = switch (c) {
                    '(' => ')',
                    '[' => ']',
                    '{' => '}',
                    else => unreachable,
                };
                try components(raw, i, end, depth + 1, false, result);
            },
            else => {
                if (!isWord(c) or c == '#') {
                    // Hash and at-keyword tokens cannot spell a var() function.
                    i.* += 1;
                    if (c == '#' or c == '@') while (i.* < raw.len and isWord(raw[i.*])) {
                        i.* += 1;
                    };
                    continue;
                }
                const start = i.*;
                while (i.* < raw.len and isWord(raw[i.*])) i.* += 1;
                const word = raw[start..i.*];
                if (i.* == raw.len or raw[i.*] != '(') continue;
                if (std.ascii.eqlIgnoreCase(word, "var")) {
                    i.* += 1;
                    try skipTrivia(raw, i);
                    const name_start = i.*;
                    while (i.* < raw.len and isWord(raw[i.*])) i.* += 1;
                    if (!vars.isName(raw[name_start..i.*])) return error.Invalid;
                    try skipTrivia(raw, i);
                    if (i.* == raw.len) return error.Invalid;
                    switch (raw[i.*]) {
                        ')' => i.* += 1,
                        ',' => {
                            i.* += 1;
                            try components(raw, i, ')', depth + 1, true, result);
                        },
                        else => return error.Invalid,
                    }
                    result.has_var = true;
                } else if (std.ascii.eqlIgnoreCase(word, "url")) {
                    // URL tokens have their own syntax, not nested functions.
                    i.* += 1;
                    try skipTrivia(raw, i);
                    if (i.* < raw.len and (raw[i.*] == '\'' or raw[i.*] == '"')) {
                        try quoted(raw, i);
                    } else {
                        while (i.* < raw.len and raw[i.*] != ')' and std.mem.indexOfScalar(u8, " \t\n\r\x0c", raw[i.*]) == null) : (i.* += 1) {
                            switch (raw[i.*]) {
                                '(', '\'', '"', '\\', 0...8, 11, 14...31, 127 => return error.Invalid,
                                else => {},
                            }
                        }
                    }
                    try skipTrivia(raw, i);
                    if (i.* == raw.len or raw[i.*] != ')') return error.Invalid;
                    i.* += 1;
                } else {
                    i.* += 1;
                    try components(raw, i, ')', depth + 1, false, result);
                }
            },
        }
    }
}

/// Bounded syntax inspection for @supports, not computed-value substitution.
/// Matching CSS-wide declaration values outside this grammar remain separate.
pub fn inspect(raw: []const u8) error{Invalid}!Scan {
    if (raw.len > vars.max_tokens) return error.Invalid;
    var i: usize = 0;
    var result: Scan = .{};
    try components(raw, &i, null, 0, false, &result);
    return result;
}
