const std = @import("std");
const selector = @import("selector.zig");
const source_text = @import("source_text.zig");
const tokenizer = @import("tokenizer.zig");

const SelectorError = selector.SelectorError;
const ComplexSelector = selector.ComplexSelector;
const SelectorPart = selector.SelectorPart;
const Combinator = selector.Combinator;
const CompoundSelector = selector.CompoundSelector;
const AttrMatcher = selector.AttrMatcher;
const PseudoClass = selector.PseudoClass;
const AttrOp = selector.AttrOp;
const RelativeSelector = selector.RelativeSelector;
const NthExpr = selector.NthExpr;

const max_selector_parts: usize = 64;

pub fn parseSelector(allocator: std.mem.Allocator, raw: []const u8, max_not_depth: u8) SelectorError!ComplexSelector {
    return parseSelectorAtDepth(allocator, raw, 0, max_not_depth, false);
}

fn parseSelectorAtDepth(
    allocator: std.mem.Allocator,
    raw: []const u8,
    depth: u8,
    max_not_depth: u8,
    in_has: bool,
) SelectorError!ComplexSelector {
    const trimmed = source_text.trimCss(raw);
    if (trimmed.len == 0) return error.InvalidSelector;

    var parts: std.ArrayList(SelectorPart) = .empty;
    errdefer parts.deinit(allocator);

    var i: usize = 0;
    var pending_comb: ?Combinator = null;

    while (i < trimmed.len) {
        const had_ws = skipWs(trimmed, &i);
        if (i >= trimmed.len) break;

        const c = trimmed[i];
        if (c == '>' or c == '+' or c == '~') {
            if (parts.items.len == 0 or pending_comb != null) return error.InvalidSelector;
            pending_comb = switch (c) {
                '>' => .child,
                '+' => .adjacent_sibling,
                '~' => .general_sibling,
                else => unreachable,
            };
            i += 1;
            _ = skipWs(trimmed, &i);
            continue;
        }

        if (parts.items.len > 0) {
            const comb = pending_comb orelse (if (had_ws) Combinator.descendant else return error.InvalidSelector);
            parts.items[parts.items.len - 1].combinator_after = comb;
            pending_comb = null;
        }

        if (parts.items.len >= max_selector_parts) return error.NestingLimitExceeded;
        const compound = try parseCompound(allocator, trimmed, &i, depth, max_not_depth, in_has);
        try parts.append(allocator, .{ .compound = compound, .combinator_after = null });
    }

    if (parts.items.len == 0 or pending_comb != null) return error.InvalidSelector;
    return .{ .parts = try parts.toOwnedSlice(allocator) };
}

fn parseCompound(
    allocator: std.mem.Allocator,
    s: []const u8,
    i: *usize,
    depth: u8,
    max_not_depth: u8,
    in_has: bool,
) SelectorError!CompoundSelector {
    var tag: ?[]const u8 = null;
    var universal = false;
    var ids: std.ArrayList([]const u8) = .empty;
    errdefer ids.deinit(allocator);
    var classes: std.ArrayList([]const u8) = .empty;
    errdefer classes.deinit(allocator);
    var attrs: std.ArrayList(AttrMatcher) = .empty;
    errdefer attrs.deinit(allocator);
    var pseudos: std.ArrayList(PseudoClass) = .empty;
    errdefer pseudos.deinit(allocator);
    var consumed_any = false;

    while (i.* < s.len) {
        const c = s[i.*];
        if (tokenizer.isWhitespace(c) or c == '>' or c == '+' or c == '~' or c == ',' or c == ')') break;

        if (c == '*') {
            if (consumed_any) return error.InvalidSelector;
            universal = true;
            consumed_any = true;
            i.* += 1;
        } else if (c == '#') {
            i.* += 1;
            const name = readIdent(s, i);
            if (name.len == 0) return error.InvalidSelector;
            try ids.append(allocator, name);
            consumed_any = true;
        } else if (c == '.') {
            i.* += 1;
            const name = readIdent(s, i);
            if (name.len == 0) return error.InvalidSelector;
            try classes.append(allocator, name);
            consumed_any = true;
        } else if (c == '[') {
            const matcher = try parseAttrMatcher(s, i);
            try attrs.append(allocator, matcher);
            consumed_any = true;
        } else if (c == ':') {
            const pseudo = try parsePseudoClass(allocator, s, i, depth, max_not_depth, in_has);
            try pseudos.append(allocator, pseudo);
            consumed_any = true;
        } else if (isSelectorIdentStart(c)) {
            if (consumed_any) return error.InvalidSelector;
            const name = readIdent(s, i);
            if (name.len == 0) return error.InvalidSelector;
            tag = name;
            consumed_any = true;
        } else {
            return error.InvalidSelector;
        }
    }

    if (!consumed_any) return error.InvalidSelector;
    return .{
        .tag = tag,
        .universal = universal,
        .ids = try ids.toOwnedSlice(allocator),
        .classes = try classes.toOwnedSlice(allocator),
        .attrs = try attrs.toOwnedSlice(allocator),
        .pseudos = try pseudos.toOwnedSlice(allocator),
    };
}

fn parseAttrMatcher(s: []const u8, i: *usize) SelectorError!AttrMatcher {
    i.* += 1;
    _ = skipWs(s, i);
    const name = readIdent(s, i);
    if (name.len == 0) return error.InvalidSelector;
    _ = skipWs(s, i);

    if (i.* < s.len and s[i.*] == ']') {
        i.* += 1;
        return .{ .name = name, .op = .exists };
    }

    const op: AttrOp = blk: {
        if (i.* >= s.len) return error.InvalidSelector;
        if (s[i.*] == '=') {
            i.* += 1;
            break :blk .eq;
        }
        if (i.* + 1 < s.len and s[i.* + 1] == '=') {
            const prefix = s[i.*];
            i.* += 2;
            break :blk switch (prefix) {
                '~' => .includes,
                '|' => .dash_match,
                '^' => .prefix,
                '$' => .suffix,
                '*' => .substring,
                else => return error.InvalidSelector,
            };
        }
        return error.InvalidSelector;
    };

    _ = skipWs(s, i);
    var value: []const u8 = "";
    if (i.* < s.len and (s[i.*] == '"' or s[i.*] == '\'')) {
        const q = s[i.*];
        i.* += 1;
        const start = i.*;
        while (i.* < s.len and s[i.*] != q) {
            if (s[i.*] == '\\' and i.* + 1 < s.len) i.* += 2 else i.* += 1;
        }
        if (i.* >= s.len) return error.InvalidSelector;
        value = s[start..i.*];
        i.* += 1;
    } else {
        const start = i.*;
        while (i.* < s.len and s[i.*] != ']' and !tokenizer.isWhitespace(s[i.*])) : (i.* += 1) {}
        value = s[start..i.*];
    }

    _ = skipWs(s, i);
    var case_insensitive = false;
    if (i.* < s.len and (s[i.*] == 'i' or s[i.*] == 'I')) {
        case_insensitive = true;
        i.* += 1;
        _ = skipWs(s, i);
    } else if (i.* < s.len and (s[i.*] == 's' or s[i.*] == 'S')) {
        i.* += 1;
        _ = skipWs(s, i);
    }

    if (i.* >= s.len or s[i.*] != ']') return error.InvalidSelector;
    i.* += 1;
    return .{
        .name = name,
        .op = op,
        .value = value,
        .case_insensitive = case_insensitive,
    };
}

fn parsePseudoClass(
    allocator: std.mem.Allocator,
    s: []const u8,
    i: *usize,
    depth: u8,
    max_not_depth: u8,
    in_has: bool,
) SelectorError!PseudoClass {
    i.* += 1;
    if (i.* < s.len and s[i.*] == ':') i.* += 1;
    const name = readIdent(s, i);
    if (name.len == 0) return error.InvalidSelector;

    if (std.ascii.eqlIgnoreCase(name, "root")) return .root;
    if (std.ascii.eqlIgnoreCase(name, "scope")) return .scope;
    if (std.ascii.eqlIgnoreCase(name, "first-child")) return .first_child;
    if (std.ascii.eqlIgnoreCase(name, "last-child")) return .last_child;
    if (std.ascii.eqlIgnoreCase(name, "only-child")) return .only_child;
    if (std.ascii.eqlIgnoreCase(name, "first-of-type")) return .first_of_type;
    if (std.ascii.eqlIgnoreCase(name, "last-of-type")) return .last_of_type;
    if (std.ascii.eqlIgnoreCase(name, "only-of-type")) return .only_of_type;
    if (std.ascii.eqlIgnoreCase(name, "hover")) return .hover;
    if (std.ascii.eqlIgnoreCase(name, "focus")) return .focus;
    if (std.ascii.eqlIgnoreCase(name, "disabled")) return .disabled;
    if (std.ascii.eqlIgnoreCase(name, "checked")) return .checked;

    if (std.ascii.eqlIgnoreCase(name, "nth-child") or std.ascii.eqlIgnoreCase(name, "nth-last-child")) {
        const is_last = std.ascii.eqlIgnoreCase(name, "nth-last-child");
        const inner = try readParenContent(s, i);
        if (splitNthOf(inner)) |split| {
            if (depth >= max_not_depth) return error.NestingLimitExceeded;
            const expr = parseNthExpr(split.anb) orelse return error.InvalidSelector;
            const of_sels = try parseStrictSelectorList(allocator, split.of_selector, depth + 1, max_not_depth, in_has);
            return if (is_last)
                .{ .nth_last_child_of = .{ .expr = expr, .selectors = of_sels } }
            else
                .{ .nth_child_of = .{ .expr = expr, .selectors = of_sels } };
        }
        const expr = parseNthExpr(inner) orelse return error.InvalidSelector;
        return if (is_last) .{ .nth_last_child = expr } else .{ .nth_child = expr };
    }

    if (std.ascii.eqlIgnoreCase(name, "nth-of-type") or std.ascii.eqlIgnoreCase(name, "nth-last-of-type")) {
        const is_last = std.ascii.eqlIgnoreCase(name, "nth-last-of-type");
        const inner = try readParenContent(s, i);
        const expr = parseNthExpr(inner) orelse return error.InvalidSelector;
        return if (is_last) .{ .nth_last_of_type = expr } else .{ .nth_of_type = expr };
    }

    if (std.ascii.eqlIgnoreCase(name, "not")) {
        if (depth >= max_not_depth) return error.NestingLimitExceeded;
        const inner = try readParenContent(s, i);
        const args = try parseStrictSelectorList(allocator, inner, depth + 1, max_not_depth, in_has);
        return .{ .not_selector = args };
    }

    if (std.ascii.eqlIgnoreCase(name, "is")) {
        if (depth >= max_not_depth) return error.NestingLimitExceeded;
        const inner = try readParenContent(s, i);
        const args = try parseForgivingSelectorList(allocator, inner, depth + 1, max_not_depth, in_has);
        return .{ .is_selector = args };
    }

    if (std.ascii.eqlIgnoreCase(name, "where")) {
        if (depth >= max_not_depth) return error.NestingLimitExceeded;
        const inner = try readParenContent(s, i);
        const args = try parseForgivingSelectorList(allocator, inner, depth + 1, max_not_depth, in_has);
        return .{ .where_selector = args };
    }

    if (std.ascii.eqlIgnoreCase(name, "has")) {
        // Per CSS Selectors Level 4, nested `:has()` is disallowed.
        if (in_has) return error.InvalidSelector;
        if (depth >= max_not_depth) return error.NestingLimitExceeded;
        const inner = try readParenContent(s, i);
        const args = try parseRelativeSelectorList(allocator, inner, depth + 1, max_not_depth);
        return .{ .has_selector = args };
    }

    return error.InvalidSelector;
}

const NthOfSplit = struct {
    anb: []const u8,
    of_selector: []const u8,
};

fn splitNthOf(inner: []const u8) ?NthOfSplit {
    var paren_depth: usize = 0;
    var bracket_depth: usize = 0;
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < inner.len) : (i += 1) {
        const c = inner[i];
        if (quote != 0) {
            if (c == '\\' and i + 1 < inner.len) {
                i += 1;
            } else if (c == quote) {
                quote = 0;
            }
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
        if (paren_depth == 0 and bracket_depth == 0 and i > 0 and tokenizer.isWhitespace(inner[i - 1])) {
            if (i + 2 < inner.len and
                (inner[i] == 'o' or inner[i] == 'O') and
                (inner[i + 1] == 'f' or inner[i + 1] == 'F') and
                (tokenizer.isWhitespace(inner[i + 2]) or inner[i + 2] == '.' or inner[i + 2] == '#' or inner[i + 2] == '[' or inner[i + 2] == ':' or inner[i + 2] == '*'))
            {
                return .{
                    .anb = source_text.trimCss(inner[0..i]),
                    .of_selector = source_text.trimCss(inner[i + 2 ..]),
                };
            }
        }
    }
    return null;
}

fn parseStrictSelectorList(
    allocator: std.mem.Allocator,
    inner: []const u8,
    depth: u8,
    max_not_depth: u8,
    in_has: bool,
) SelectorError![]const ComplexSelector {
    const trimmed = source_text.trimCss(inner);
    if (trimmed.len == 0) return error.InvalidSelector;

    var args: std.ArrayList(ComplexSelector) = .empty;
    errdefer args.deinit(allocator);

    var pos: usize = 0;
    var seg_start: usize = 0;
    var paren_depth: usize = 0;
    var bracket_depth: usize = 0;
    var quote: u8 = 0;

    while (pos <= trimmed.len) : (pos += 1) {
        const at_end = (pos == trimmed.len);
        if (!at_end) {
            const c = trimmed[pos];
            if (quote != 0) {
                if (c == '\\' and pos + 1 < trimmed.len) {
                    pos += 1;
                } else if (c == quote) {
                    quote = 0;
                }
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
            if (c != ',' or paren_depth > 0 or bracket_depth > 0) continue;
        }

        const item = source_text.trimCss(trimmed[seg_start..pos]);
        seg_start = pos + 1;
        if (item.len == 0) return error.InvalidSelector;

        const parsed = try parseSelectorAtDepth(allocator, item, depth, max_not_depth, in_has);
        try args.append(allocator, parsed);
    }

    if (args.items.len == 0) return error.InvalidSelector;
    return args.toOwnedSlice(allocator);
}

fn parseForgivingSelectorList(
    allocator: std.mem.Allocator,
    inner: []const u8,
    depth: u8,
    max_not_depth: u8,
    in_has: bool,
) SelectorError![]const ComplexSelector {
    if (inner.len == 0) return error.InvalidSelector;

    var args: std.ArrayList(ComplexSelector) = .empty;
    errdefer args.deinit(allocator);

    var pos: usize = 0;
    var seg_start: usize = 0;
    var paren_depth: usize = 0;
    var bracket_depth: usize = 0;
    var quote: u8 = 0;

    while (pos <= inner.len) : (pos += 1) {
        const at_end = (pos == inner.len);
        if (!at_end) {
            const c = inner[pos];
            if (quote != 0) {
                if (c == '\\' and pos + 1 < inner.len) {
                    pos += 1;
                } else if (c == quote) {
                    quote = 0;
                }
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
            if (c != ',' or paren_depth > 0 or bracket_depth > 0) continue;
        }

        const item = source_text.trimCss(inner[seg_start..pos]);
        seg_start = pos + 1;
        if (item.len == 0) continue;

        const parsed = parseSelectorAtDepth(allocator, item, depth, max_not_depth, in_has) catch |err| switch (err) {
            error.InvalidSelector => continue,
            error.NestingLimitExceeded, error.OutOfMemory => return err,
        };
        try args.append(allocator, parsed);
    }

    return args.toOwnedSlice(allocator);
}

fn parseRelativeSelectorList(
    allocator: std.mem.Allocator,
    inner: []const u8,
    depth: u8,
    max_not_depth: u8,
) SelectorError![]const RelativeSelector {
    const trimmed = source_text.trimCss(inner);
    if (trimmed.len == 0) return error.InvalidSelector;

    var args: std.ArrayList(RelativeSelector) = .empty;
    errdefer args.deinit(allocator);

    var pos: usize = 0;
    var seg_start: usize = 0;
    var paren_depth: usize = 0;
    var bracket_depth: usize = 0;
    var quote: u8 = 0;

    while (pos <= trimmed.len) : (pos += 1) {
        const at_end = (pos == trimmed.len);
        if (!at_end) {
            const c = trimmed[pos];
            if (quote != 0) {
                if (c == '\\' and pos + 1 < trimmed.len) {
                    pos += 1;
                } else if (c == quote) {
                    quote = 0;
                }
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
            if (c != ',' or paren_depth > 0 or bracket_depth > 0) continue;
        }

        const item = source_text.trimCss(trimmed[seg_start..pos]);
        seg_start = pos + 1;
        if (item.len == 0) return error.InvalidSelector;

        var leading: Combinator = .descendant;
        var rest = item;
        if (rest[0] == '>' or rest[0] == '+' or rest[0] == '~') {
            leading = switch (rest[0]) {
                '>' => .child,
                '+' => .adjacent_sibling,
                '~' => .general_sibling,
                else => unreachable,
            };
            rest = source_text.trimCss(rest[1..]);
            if (rest.len == 0) return error.InvalidSelector;
        }

        const parsed = try parseSelectorAtDepth(allocator, rest, depth, max_not_depth, true);
        try args.append(allocator, .{
            .leading_combinator = leading,
            .selector = parsed,
        });
    }

    if (args.items.len == 0) return error.InvalidSelector;
    return args.toOwnedSlice(allocator);
}

fn readParenContent(s: []const u8, i: *usize) SelectorError![]const u8 {
    if (i.* >= s.len or s[i.*] != '(') return error.InvalidSelector;
    i.* += 1;
    const start = i.*;
    var depth: usize = 1;
    var quote: u8 = 0;
    while (i.* < s.len and depth > 0) : (i.* += 1) {
        const c = s[i.*];
        if (quote != 0) {
            if (c == '\\' and i.* + 1 < s.len) {
                i.* += 1;
            } else if (c == quote) {
                quote = 0;
            }
            continue;
        }
        if (c == '"' or c == '\'') {
            quote = c;
        } else if (c == '(') {
            depth += 1;
        } else if (c == ')') {
            depth -= 1;
        }
    }
    if (depth != 0) return error.InvalidSelector;
    return source_text.trimCss(s[start .. i.* - 1]);
}

pub fn parseNthExpr(raw: []const u8) ?NthExpr {
    const s = source_text.trimCss(raw);
    if (s.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(s, "odd")) return .{ .a = 2, .b = 1 };
    if (std.ascii.eqlIgnoreCase(s, "even")) return .{ .a = 2, .b = 0 };

    const n_idx_opt = std.mem.indexOfAny(u8, s, "nN");
    if (n_idx_opt == null) {
        // Pure integer B (optional leading +/- followed by ASCII digits only).
        var j: usize = 0;
        if (s[j] == '+' or s[j] == '-') j += 1;
        if (j >= s.len) return null;
        for (s[j..]) |c| {
            if (!std.ascii.isDigit(c)) return null;
        }
        const b = std.fmt.parseInt(i32, s, 10) catch return null;
        return .{ .a = 0, .b = b };
    }

    const n_idx = n_idx_opt.?;
    // Per CSS Syntax Level 3 An+B, no whitespace is allowed between A and 'n'.
    const a_str = s[0..n_idx];
    const a: i32 = if (a_str.len == 0 or std.mem.eql(u8, a_str, "+"))
        1
    else if (std.mem.eql(u8, a_str, "-"))
        -1
    else blk: {
        var j: usize = 0;
        if (a_str[j] == '+' or a_str[j] == '-') j += 1;
        if (j >= a_str.len) return null;
        for (a_str[j..]) |c| {
            if (!std.ascii.isDigit(c)) return null;
        }
        break :blk std.fmt.parseInt(i32, a_str, 10) catch return null;
    };

    const rest = source_text.trimCss(s[n_idx + 1 ..]);
    if (rest.len == 0) return .{ .a = a, .b = 0 };

    // Must begin with '+' or '-' followed by optional whitespace and unsigned digits.
    const sign_char = rest[0];
    if (sign_char != '+' and sign_char != '-') return null;
    const digits = source_text.trimCss(rest[1..]);
    if (digits.len == 0) return null;
    for (digits) |c| {
        if (!std.ascii.isDigit(c)) return null;
    }

    var b_buf: [16]u8 = undefined;
    if (1 + digits.len > b_buf.len) return null;
    b_buf[0] = sign_char;
    @memcpy(b_buf[1 .. 1 + digits.len], digits);
    const b = std.fmt.parseInt(i32, b_buf[0 .. 1 + digits.len], 10) catch return null;
    return .{ .a = a, .b = b };
}

fn skipWs(s: []const u8, i: *usize) bool {
    const start = i.*;
    while (i.* < s.len and tokenizer.isWhitespace(s[i.*])) : (i.* += 1) {}
    return i.* > start;
}

fn isSelectorIdentStart(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_' or c == '-' or c >= 0x80;
}

fn readIdent(s: []const u8, i: *usize) []const u8 {
    const start = i.*;
    while (i.* < s.len) {
        const c = s[i.*];
        if (std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c >= 0x80) {
            i.* += 1;
        } else {
            break;
        }
    }
    return s[start..i.*];
}
