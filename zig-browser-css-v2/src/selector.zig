const std = @import("std");
const parser = @import("parser.zig");

pub const Combinator = enum {
    descendant,
    child,
    adjacent_sibling,
    general_sibling,
};

pub const AttrOp = enum {
    exists,
    eq,
    includes,
    dash_match,
    prefix,
    suffix,
    substring,
};

pub const AttrMatcher = struct {
    name: []const u8,
    op: AttrOp = .exists,
    value: []const u8 = "",
    case_insensitive: bool = false,
};

pub const NthExpr = struct {
    a: i32,
    b: i32,

    pub fn matches(self: NthExpr, index_1based: usize) bool {
        const idx: i32 = @intCast(index_1based);
        if (self.a == 0) return idx == self.b;
        const diff = idx - self.b;
        if (@rem(diff, self.a) != 0) return false;
        const n = @divExact(diff, self.a);
        return n >= 0;
    }
};

pub const Specificity = struct {
    a: u32 = 0,
    b: u32 = 0,
    c: u32 = 0,

    pub fn add(self: Specificity, other: Specificity) Specificity {
        return .{
            .a = self.a + other.a,
            .b = self.b + other.b,
            .c = self.c + other.c,
        };
    }

    pub fn order(self: Specificity, other: Specificity) std.math.Order {
        if (self.a != other.a) return std.math.order(self.a, other.a);
        if (self.b != other.b) return std.math.order(self.b, other.b);
        return std.math.order(self.c, other.c);
    }

    pub fn eql(self: Specificity, other: Specificity) bool {
        return self.a == other.a and self.b == other.b and self.c == other.c;
    }
};

pub const PseudoClass = union(enum) {
    root,
    first_child,
    last_child,
    nth_child: NthExpr,
    not_selector: []const CompoundSelector,
    is_selector: []const ComplexSelector,
    where_selector: []const ComplexSelector,
    hover,
    focus,
    disabled,
    checked,
};

pub const CompoundSelector = struct {
    tag: ?[]const u8 = null,
    universal: bool = false,
    ids: []const []const u8 = &.{},
    classes: []const []const u8 = &.{},
    attrs: []const AttrMatcher = &.{},
    pseudos: []const PseudoClass = &.{},

    pub fn specificity(self: CompoundSelector) Specificity {
        var s = Specificity{
            .a = @intCast(self.ids.len),
            .b = @intCast(self.classes.len + self.attrs.len),
            .c = if (self.tag != null) 1 else 0,
        };
        for (self.pseudos) |p| {
            switch (p) {
                .not_selector => |args| {
                    var best = Specificity{};
                    for (args) |arg| {
                        const cs = arg.specificity();
                        if (cs.order(best) == .gt) best = cs;
                    }
                    s = s.add(best);
                },
                .is_selector => |args| {
                    var best = Specificity{};
                    for (args) |arg| {
                        const cs = arg.specificity();
                        if (cs.order(best) == .gt) best = cs;
                    }
                    s = s.add(best);
                },
                .where_selector => {},
                else => s.b += 1,
            }
        }
        return s;
    }
};

pub const SelectorPart = struct {
    compound: CompoundSelector,
    combinator_after: ?Combinator = null,
};

pub const ComplexSelector = struct {
    parts: []const SelectorPart,

    pub fn specificity(self: ComplexSelector) Specificity {
        var total = Specificity{};
        for (self.parts) |part| {
            total = total.add(part.compound.specificity());
        }
        return total;
    }
};

pub const Attribute = struct {
    name: []const u8,
    value: []const u8,
};

pub const ElementState = struct {
    hover: bool = false,
    focus: bool = false,
    disabled: bool = false,
    checked: bool = false,
};

pub const Element = struct {
    tag: []const u8,
    id: ?[]const u8 = null,
    classes: []const []const u8 = &.{},
    attrs: []const Attribute = &.{},
    state: ElementState = .{},
    parent: ?usize = null,
    prev_sibling: ?usize = null,
    next_sibling: ?usize = null,
};

pub const SelectorError = error{
    InvalidSelector,
    NestingLimitExceeded,
    OutOfMemory,
};

pub fn parseSelector(allocator: std.mem.Allocator, raw: []const u8, max_not_depth: u8) SelectorError!ComplexSelector {
    return parseSelectorAtDepth(allocator, raw, 0, max_not_depth);
}

fn parseSelectorAtDepth(
    allocator: std.mem.Allocator,
    raw: []const u8,
    depth: u8,
    max_not_depth: u8,
) SelectorError!ComplexSelector {
    const trimmed = parser.trimCss(raw);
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

        const compound = try parseCompound(allocator, trimmed, &i, depth, max_not_depth);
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
        if (parser.isWhitespace(c) or c == '>' or c == '+' or c == '~' or c == ',' or c == ')') break;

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
            const pseudo = try parsePseudoClass(allocator, s, i, depth, max_not_depth);
            try pseudos.append(allocator, pseudo);
            consumed_any = true;
        } else if (isSelectorIdentStart(c)) {
            if (tag != null or universal) return error.InvalidSelector;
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
        while (i.* < s.len and s[i.*] != ']' and !parser.isWhitespace(s[i.*])) : (i.* += 1) {}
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
) SelectorError!PseudoClass {
    i.* += 1;
    if (i.* < s.len and s[i.*] == ':') i.* += 1;
    const name = readIdent(s, i);
    if (name.len == 0) return error.InvalidSelector;

    if (std.ascii.eqlIgnoreCase(name, "root")) return .root;
    if (std.ascii.eqlIgnoreCase(name, "first-child")) return .first_child;
    if (std.ascii.eqlIgnoreCase(name, "last-child")) return .last_child;
    if (std.ascii.eqlIgnoreCase(name, "hover")) return .hover;
    if (std.ascii.eqlIgnoreCase(name, "focus")) return .focus;
    if (std.ascii.eqlIgnoreCase(name, "disabled")) return .disabled;
    if (std.ascii.eqlIgnoreCase(name, "checked")) return .checked;

    if (std.ascii.eqlIgnoreCase(name, "nth-child")) {
        const inner = try readParenContent(s, i);
        const expr = parseNthExpr(inner) orelse return error.InvalidSelector;
        return .{ .nth_child = expr };
    }

    if (std.ascii.eqlIgnoreCase(name, "not")) {
        if (depth >= max_not_depth) return error.NestingLimitExceeded;
        const inner = try readParenContent(s, i);
        var args: std.ArrayList(CompoundSelector) = .empty;
        errdefer args.deinit(allocator);

        var j: usize = 0;
        while (j < inner.len) {
            _ = skipWs(inner, &j);
            if (j >= inner.len) break;
            const c = try parseCompound(allocator, inner, &j, depth + 1, max_not_depth);
            try args.append(allocator, c);
            _ = skipWs(inner, &j);
            if (j < inner.len and inner[j] == ',') j += 1;
        }
        if (args.items.len == 0) return error.InvalidSelector;
        return .{ .not_selector = try args.toOwnedSlice(allocator) };
    }

    if (std.ascii.eqlIgnoreCase(name, "is")) {
        if (depth >= max_not_depth) return error.NestingLimitExceeded;
        const inner = try readParenContent(s, i);
        const args = try parseForgivingSelectorList(allocator, inner, depth + 1, max_not_depth);
        return .{ .is_selector = args };
    }

    if (std.ascii.eqlIgnoreCase(name, "where")) {
        if (depth >= max_not_depth) return error.NestingLimitExceeded;
        const inner = try readParenContent(s, i);
        const args = try parseForgivingSelectorList(allocator, inner, depth + 1, max_not_depth);
        return .{ .where_selector = args };
    }

    return error.InvalidSelector;
}

fn parseForgivingSelectorList(
    allocator: std.mem.Allocator,
    inner: []const u8,
    depth: u8,
    max_not_depth: u8,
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

        const item = parser.trimCss(inner[seg_start..pos]);
        seg_start = pos + 1;
        if (item.len == 0) continue;

        const parsed = parseSelectorAtDepth(allocator, item, depth, max_not_depth) catch |err| switch (err) {
            error.InvalidSelector => continue,
            error.NestingLimitExceeded, error.OutOfMemory => return err,
        };
        try args.append(allocator, parsed);
    }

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
    return parser.trimCss(s[start .. i.* - 1]);
}

pub fn parseNthExpr(raw: []const u8) ?NthExpr {
    const s = parser.trimCss(raw);
    if (s.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(s, "odd")) return .{ .a = 2, .b = 1 };
    if (std.ascii.eqlIgnoreCase(s, "even")) return .{ .a = 2, .b = 0 };

    const n_idx_opt = std.mem.indexOfAny(u8, s, "nN");
    if (n_idx_opt == null) {
        const b = std.fmt.parseInt(i32, s, 10) catch return null;
        return .{ .a = 0, .b = b };
    }

    const n_idx = n_idx_opt.?;
    const a_str = parser.trimCss(s[0..n_idx]);
    const a: i32 = if (a_str.len == 0 or std.mem.eql(u8, a_str, "+"))
        1
    else if (std.mem.eql(u8, a_str, "-"))
        -1
    else
        std.fmt.parseInt(i32, a_str, 10) catch return null;

    const rest = parser.trimCss(s[n_idx + 1 ..]);
    if (rest.len == 0) return .{ .a = a, .b = 0 };

    var b_str_buf: [32]u8 = undefined;
    var blen: usize = 0;
    for (rest) |c| {
        if (parser.isWhitespace(c)) continue;
        if (blen >= b_str_buf.len) return null;
        b_str_buf[blen] = c;
        blen += 1;
    }
    const b = std.fmt.parseInt(i32, b_str_buf[0..blen], 10) catch return null;
    return .{ .a = a, .b = b };
}

pub fn matches(sel: ComplexSelector, elements: []const Element, index: usize) bool {
    if (sel.parts.len == 0 or index >= elements.len) return false;
    return matchFrom(sel.parts, sel.parts.len - 1, elements, index);
}

fn matchFrom(parts: []const SelectorPart, part_idx: usize, elements: []const Element, elem_idx: usize) bool {
    if (!matchesCompound(parts[part_idx].compound, elements, elem_idx)) return false;
    if (part_idx == 0) return true;

    const comb = parts[part_idx - 1].combinator_after orelse return false;
    const elem = elements[elem_idx];

    switch (comb) {
        .child => {
            const p = elem.parent orelse return false;
            return matchFrom(parts, part_idx - 1, elements, p);
        },
        .descendant => {
            var cur = elem.parent;
            var steps: usize = 0;
            while (cur) |p| : (steps += 1) {
                if (steps >= elements.len) return false;
                if (matchFrom(parts, part_idx - 1, elements, p)) return true;
                cur = elements[p].parent;
            }
            return false;
        },
        .adjacent_sibling => {
            const prev = elem.prev_sibling orelse return false;
            return matchFrom(parts, part_idx - 1, elements, prev);
        },
        .general_sibling => {
            var cur = elem.prev_sibling;
            var steps: usize = 0;
            while (cur) |prev| : (steps += 1) {
                if (steps >= elements.len) return false;
                if (matchFrom(parts, part_idx - 1, elements, prev)) return true;
                cur = elements[prev].prev_sibling;
            }
            return false;
        },
    }
}

pub fn matchesCompound(comp: CompoundSelector, elements: []const Element, elem_idx: usize) bool {
    const elem = elements[elem_idx];

    if (comp.tag) |t| {
        if (!std.ascii.eqlIgnoreCase(elem.tag, t)) return false;
    }

    for (comp.ids) |want_id| {
        const have_id = elem.id orelse return false;
        if (!std.mem.eql(u8, have_id, want_id)) return false;
    }

    for (comp.classes) |want_cls| {
        var found = false;
        for (elem.classes) |have_cls| {
            if (std.mem.eql(u8, have_cls, want_cls)) {
                found = true;
                break;
            }
        }
        if (!found) return false;
    }

    for (comp.attrs) |matcher| {
        if (!matchesAttr(matcher, elem.attrs)) return false;
    }

    for (comp.pseudos) |pseudo| {
        if (!matchesPseudo(pseudo, elements, elem_idx)) return false;
    }

    return true;
}

fn matchesAttr(matcher: AttrMatcher, attrs: []const Attribute) bool {
    var found_val: ?[]const u8 = null;
    for (attrs) |a| {
        if (std.ascii.eqlIgnoreCase(a.name, matcher.name)) {
            found_val = a.value;
            break;
        }
    }
    const val = found_val orelse return false;
    return switch (matcher.op) {
        .exists => true,
        .eq => strEq(val, matcher.value, matcher.case_insensitive),
        .includes => blk: {
            if (matcher.value.len == 0) break :blk false;
            var it = std.mem.tokenizeAny(u8, val, " \t\n\r\x0c");
            while (it.next()) |word| {
                if (strEq(word, matcher.value, matcher.case_insensitive)) break :blk true;
            }
            break :blk false;
        },
        .dash_match => blk: {
            if (strEq(val, matcher.value, matcher.case_insensitive)) break :blk true;
            if (val.len > matcher.value.len and val[matcher.value.len] == '-') {
                break :blk strEq(val[0..matcher.value.len], matcher.value, matcher.case_insensitive);
            }
            break :blk false;
        },
        .prefix => blk: {
            if (matcher.value.len == 0 or val.len < matcher.value.len) break :blk false;
            break :blk strEq(val[0..matcher.value.len], matcher.value, matcher.case_insensitive);
        },
        .suffix => blk: {
            if (matcher.value.len == 0 or val.len < matcher.value.len) break :blk false;
            break :blk strEq(val[val.len - matcher.value.len ..], matcher.value, matcher.case_insensitive);
        },
        .substring => blk: {
            if (matcher.value.len == 0) break :blk false;
            if (matcher.case_insensitive) {
                break :blk containsIgnoreCase(val, matcher.value);
            }
            break :blk std.mem.indexOf(u8, val, matcher.value) != null;
        },
    };
}

fn matchesPseudo(pseudo: PseudoClass, elements: []const Element, elem_idx: usize) bool {
    const elem = elements[elem_idx];
    return switch (pseudo) {
        .root => elem.parent == null,
        .first_child => elem.prev_sibling == null,
        .last_child => elem.next_sibling == null,
        .nth_child => |expr| blk: {
            var pos: usize = 1;
            var cur = elem.prev_sibling;
            var steps: usize = 0;
            while (cur) |prev| : (steps += 1) {
                if (steps >= elements.len) break;
                pos += 1;
                cur = elements[prev].prev_sibling;
            }
            break :blk expr.matches(pos);
        },
        .not_selector => |args| blk: {
            for (args) |arg| {
                if (matchesCompound(arg, elements, elem_idx)) break :blk false;
            }
            break :blk true;
        },
        .is_selector, .where_selector => |args| blk: {
            for (args) |arg| {
                if (matches(arg, elements, elem_idx)) break :blk true;
            }
            break :blk false;
        },
        .hover => elem.state.hover,
        .focus => elem.state.focus,
        .disabled => elem.state.disabled,
        .checked => elem.state.checked,
    };
}

fn strEq(a: []const u8, b: []const u8, ci: bool) bool {
    return if (ci) std.ascii.eqlIgnoreCase(a, b) else std.mem.eql(u8, a, b);
}

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(haystack[i .. i + needle.len], needle)) return true;
    }
    return false;
}

fn skipWs(s: []const u8, i: *usize) bool {
    const start = i.*;
    while (i.* < s.len and parser.isWhitespace(s[i.*])) : (i.* += 1) {}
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
