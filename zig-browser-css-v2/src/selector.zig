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
        if (index_1based == 0) return false;
        const idx: i64 = std.math.cast(i64, index_1based) orelse return false;
        const a64: i64 = self.a;
        const b64: i64 = self.b;
        if (a64 == 0) return idx == b64;
        const diff = idx - b64;
        if (@rem(diff, a64) != 0) return false;
        const n = @divExact(diff, a64);
        return n >= 0;
    }
};

pub const NthOfSelector = struct {
    expr: NthExpr,
    selectors: []const ComplexSelector,
};

pub const RelativeSelector = struct {
    leading_combinator: Combinator = .descendant,
    selector: ComplexSelector,

    pub fn specificity(self: RelativeSelector) Specificity {
        return self.selector.specificity();
    }
};

pub const Specificity = struct {
    a: u32 = 0,
    b: u32 = 0,
    c: u32 = 0,

    pub fn add(self: Specificity, other: Specificity) Specificity {
        return .{
            .a = self.a +| other.a,
            .b = self.b +| other.b,
            .c = self.c +| other.c,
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
    scope,
    first_child,
    last_child,
    only_child,
    first_of_type,
    last_of_type,
    only_of_type,
    nth_child: NthExpr,
    nth_last_child: NthExpr,
    nth_of_type: NthExpr,
    nth_last_of_type: NthExpr,
    nth_child_of: NthOfSelector,
    nth_last_child_of: NthOfSelector,
    not_selector: []const ComplexSelector,
    is_selector: []const ComplexSelector,
    where_selector: []const ComplexSelector,
    has_selector: []const RelativeSelector,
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
                .not_selector, .is_selector => |args| {
                    var best = Specificity{};
                    for (args) |arg| {
                        const cs = arg.specificity();
                        if (cs.order(best) == .gt) best = cs;
                    }
                    s = s.add(best);
                },
                .has_selector => |args| {
                    var best = Specificity{};
                    for (args) |arg| {
                        const cs = arg.specificity();
                        if (cs.order(best) == .gt) best = cs;
                    }
                    s = s.add(best);
                },
                .nth_child_of, .nth_last_child_of => |nth_of| {
                    s.b +|= 1;
                    var best = Specificity{};
                    for (nth_of.selectors) |arg| {
                        const cs = arg.specificity();
                        if (cs.order(best) == .gt) best = cs;
                    }
                    s = s.add(best);
                },
                .where_selector => {},
                else => s.b +|= 1,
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

const max_match_depth: u8 = 32;
const max_selector_parts: usize = 64;
pub const default_max_match_work: u32 = 4096;

const MatchBudget = struct {
    work_remaining: u32,
    scope_root: ?usize = null,

    fn consume(self: *MatchBudget) bool {
        if (self.work_remaining == 0) return false;
        self.work_remaining -= 1;
        return true;
    }
};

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
        if (paren_depth == 0 and bracket_depth == 0 and i > 0 and parser.isWhitespace(inner[i - 1])) {
            if (i + 2 < inner.len and
                (inner[i] == 'o' or inner[i] == 'O') and
                (inner[i + 1] == 'f' or inner[i + 1] == 'F') and
                (parser.isWhitespace(inner[i + 2]) or inner[i + 2] == '.' or inner[i + 2] == '#' or inner[i + 2] == '[' or inner[i + 2] == ':' or inner[i + 2] == '*'))
            {
                return .{
                    .anb = parser.trimCss(inner[0..i]),
                    .of_selector = parser.trimCss(inner[i + 2 ..]),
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
    const trimmed = parser.trimCss(inner);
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

        const item = parser.trimCss(trimmed[seg_start..pos]);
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

        const item = parser.trimCss(inner[seg_start..pos]);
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
    const trimmed = parser.trimCss(inner);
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

        const item = parser.trimCss(trimmed[seg_start..pos]);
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
            rest = parser.trimCss(rest[1..]);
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
    return parser.trimCss(s[start .. i.* - 1]);
}

pub fn parseNthExpr(raw: []const u8) ?NthExpr {
    const s = parser.trimCss(raw);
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

    const rest = parser.trimCss(s[n_idx + 1 ..]);
    if (rest.len == 0) return .{ .a = a, .b = 0 };

    // Must begin with '+' or '-' followed by optional whitespace and unsigned digits.
    const sign_char = rest[0];
    if (sign_char != '+' and sign_char != '-') return null;
    const digits = parser.trimCss(rest[1..]);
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

pub fn matches(sel: ComplexSelector, elements: []const Element, index: usize) bool {
    var budget = MatchBudget{ .work_remaining = default_max_match_work };
    return matchesDepth(sel, elements, index, 0, &budget);
}

pub fn matchesWithBudget(sel: ComplexSelector, elements: []const Element, index: usize, max_work: u32) bool {
    var budget = MatchBudget{ .work_remaining = max_work };
    return matchesDepth(sel, elements, index, 0, &budget);
}

pub fn matchesWithScope(
    sel: ComplexSelector,
    elements: []const Element,
    index: usize,
    scope_root: ?usize,
    max_work: u32,
) bool {
    var budget = MatchBudget{
        .work_remaining = max_work,
        .scope_root = scope_root,
    };
    return matchesDepth(sel, elements, index, 0, &budget);
}

fn matchesDepth(sel: ComplexSelector, elements: []const Element, index: usize, depth: u8, budget: *MatchBudget) bool {
    if (depth >= max_match_depth or sel.parts.len == 0 or index >= elements.len) return false;
    if (!budget.consume()) return false;
    return matchFrom(sel.parts, sel.parts.len - 1, elements, index, depth, budget);
}

fn matchFrom(
    parts: []const SelectorPart,
    part_idx: usize,
    elements: []const Element,
    elem_idx: usize,
    depth: u8,
    budget: *MatchBudget,
) bool {
    if (elem_idx >= elements.len) return false;
    if (!budget.consume()) return false;
    if (!matchesCompoundDepth(parts[part_idx].compound, elements, elem_idx, depth, budget)) return false;
    if (part_idx == 0) return true;

    const comb = parts[part_idx - 1].combinator_after orelse return false;
    const elem = elements[elem_idx];

    switch (comb) {
        .child => {
            const p = elem.parent orelse return false;
            if (p >= elements.len) return false;
            return matchFrom(parts, part_idx - 1, elements, p, depth, budget);
        },
        .descendant => {
            var cur = elem.parent;
            var steps: usize = 0;
            while (cur) |p| : (steps += 1) {
                if (steps >= elements.len or p >= elements.len) return false;
                if (!budget.consume()) return false;
                if (matchFrom(parts, part_idx - 1, elements, p, depth, budget)) return true;
                cur = elements[p].parent;
            }
            return false;
        },
        .adjacent_sibling => {
            const prev = elem.prev_sibling orelse return false;
            if (prev >= elements.len) return false;
            return matchFrom(parts, part_idx - 1, elements, prev, depth, budget);
        },
        .general_sibling => {
            var cur = elem.prev_sibling;
            var steps: usize = 0;
            while (cur) |prev| : (steps += 1) {
                if (steps >= elements.len or prev >= elements.len) return false;
                if (!budget.consume()) return false;
                if (matchFrom(parts, part_idx - 1, elements, prev, depth, budget)) return true;
                cur = elements[prev].prev_sibling;
            }
            return false;
        },
    }
}

pub fn matchesCompound(comp: CompoundSelector, elements: []const Element, elem_idx: usize) bool {
    var budget = MatchBudget{ .work_remaining = default_max_match_work };
    return matchesCompoundDepth(comp, elements, elem_idx, 0, &budget);
}

fn matchesCompoundDepth(comp: CompoundSelector, elements: []const Element, elem_idx: usize, depth: u8, budget: *MatchBudget) bool {
    if (depth >= max_match_depth or elem_idx >= elements.len) return false;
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
        if (!matchesPseudo(pseudo, elements, elem_idx, depth, budget)) return false;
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

fn matchesAnySelector(sels: []const ComplexSelector, elements: []const Element, idx: usize, depth: u8, budget: *MatchBudget) bool {
    for (sels) |sel| {
        if (!budget.consume()) return false;
        if (matchesDepth(sel, elements, idx, depth + 1, budget)) return true;
    }
    return false;
}

fn isDescendantOf(elements: []const Element, candidate: usize, ancestor: usize, budget: *MatchBudget) bool {
    if (candidate >= elements.len or ancestor >= elements.len or candidate == ancestor) return false;
    var cur = elements[candidate].parent;
    var steps: usize = 0;
    while (cur) |p| : (steps += 1) {
        if (steps >= elements.len or p >= elements.len) return false;
        if (!budget.consume()) return false;
        if (p == ancestor) return true;
        cur = elements[p].parent;
    }
    return false;
}

fn matchRelativeForward(
    parts: []const SelectorPart,
    part_idx: usize,
    comb: Combinator,
    elements: []const Element,
    base_idx: usize,
    depth: u8,
    budget: *MatchBudget,
) bool {
    if (depth >= max_match_depth or part_idx >= parts.len or base_idx >= elements.len) return false;
    if (!budget.consume()) return false;

    switch (comb) {
        .child => {
            for (elements, 0..) |el, k| {
                if (!budget.consume()) return false;
                if (el.parent != base_idx) continue;
                if (matchesCompoundDepth(parts[part_idx].compound, elements, k, depth + 1, budget)) {
                    if (part_idx + 1 == parts.len) return true;
                    const next_comb = parts[part_idx].combinator_after orelse return false;
                    if (matchRelativeForward(parts, part_idx + 1, next_comb, elements, k, depth + 1, budget)) return true;
                }
            }
            return false;
        },
        .descendant => {
            for (0..elements.len) |k| {
                if (!budget.consume()) return false;
                if (!isDescendantOf(elements, k, base_idx, budget)) continue;
                if (matchesCompoundDepth(parts[part_idx].compound, elements, k, depth + 1, budget)) {
                    if (part_idx + 1 == parts.len) return true;
                    const next_comb = parts[part_idx].combinator_after orelse return false;
                    if (matchRelativeForward(parts, part_idx + 1, next_comb, elements, k, depth + 1, budget)) return true;
                }
            }
            return false;
        },
        .adjacent_sibling => {
            const next = elements[base_idx].next_sibling orelse return false;
            if (next >= elements.len) return false;
            if (!matchesCompoundDepth(parts[part_idx].compound, elements, next, depth + 1, budget)) return false;
            if (part_idx + 1 == parts.len) return true;
            const next_comb = parts[part_idx].combinator_after orelse return false;
            return matchRelativeForward(parts, part_idx + 1, next_comb, elements, next, depth + 1, budget);
        },
        .general_sibling => {
            var cur = elements[base_idx].next_sibling;
            var steps: usize = 0;
            while (cur) |next| : (steps += 1) {
                if (steps >= elements.len or next >= elements.len) return false;
                if (!budget.consume()) return false;
                if (matchesCompoundDepth(parts[part_idx].compound, elements, next, depth + 1, budget)) {
                    if (part_idx + 1 == parts.len) return true;
                    const next_comb = parts[part_idx].combinator_after orelse return false;
                    if (matchRelativeForward(parts, part_idx + 1, next_comb, elements, next, depth + 1, budget)) return true;
                }
                cur = elements[next].next_sibling;
            }
            return false;
        },
    }
}

fn matchesHas(rels: []const RelativeSelector, elements: []const Element, anchor_idx: usize, depth: u8, budget: *MatchBudget) bool {
    if (depth >= max_match_depth) return false;
    for (rels) |rel| {
        if (!budget.consume()) return false;
        if (matchRelativeForward(rel.selector.parts, 0, rel.leading_combinator, elements, anchor_idx, depth, budget)) {
            return true;
        }
    }
    return false;
}

fn countPrevSiblings(elements: []const Element, elem_idx: usize, same_tag_only: bool) usize {
    const elem = elements[elem_idx];
    var pos: usize = 1;
    var cur = elem.prev_sibling;
    var steps: usize = 0;
    while (cur) |prev| : (steps += 1) {
        if (steps >= elements.len or prev >= elements.len) break;
        if (!same_tag_only or std.ascii.eqlIgnoreCase(elements[prev].tag, elem.tag)) {
            pos += 1;
        }
        cur = elements[prev].prev_sibling;
    }
    return pos;
}

fn countNextSiblings(elements: []const Element, elem_idx: usize, same_tag_only: bool) usize {
    const elem = elements[elem_idx];
    var pos: usize = 1;
    var cur = elem.next_sibling;
    var steps: usize = 0;
    while (cur) |next| : (steps += 1) {
        if (steps >= elements.len or next >= elements.len) break;
        if (!same_tag_only or std.ascii.eqlIgnoreCase(elements[next].tag, elem.tag)) {
            pos += 1;
        }
        cur = elements[next].next_sibling;
    }
    return pos;
}

fn matchesPseudo(pseudo: PseudoClass, elements: []const Element, elem_idx: usize, depth: u8, budget: *MatchBudget) bool {
    const elem = elements[elem_idx];
    return switch (pseudo) {
        .root => elem.parent == null,
        .scope => if (budget.scope_root) |sr| elem_idx == sr else elem.parent == null,
        .first_child => elem.prev_sibling == null,
        .last_child => elem.next_sibling == null,
        .only_child => elem.prev_sibling == null and elem.next_sibling == null,
        .first_of_type => countPrevSiblings(elements, elem_idx, true) == 1,
        .last_of_type => countNextSiblings(elements, elem_idx, true) == 1,
        .only_of_type => countPrevSiblings(elements, elem_idx, true) == 1 and countNextSiblings(elements, elem_idx, true) == 1,
        .nth_child => |expr| expr.matches(countPrevSiblings(elements, elem_idx, false)),
        .nth_last_child => |expr| expr.matches(countNextSiblings(elements, elem_idx, false)),
        .nth_of_type => |expr| expr.matches(countPrevSiblings(elements, elem_idx, true)),
        .nth_last_of_type => |expr| expr.matches(countNextSiblings(elements, elem_idx, true)),
        .nth_child_of => |nth_of| blk: {
            if (!matchesAnySelector(nth_of.selectors, elements, elem_idx, depth, budget)) break :blk false;
            var pos: usize = 1;
            var cur = elem.prev_sibling;
            var steps: usize = 0;
            while (cur) |prev| : (steps += 1) {
                if (steps >= elements.len or prev >= elements.len) break;
                if (matchesAnySelector(nth_of.selectors, elements, prev, depth, budget)) pos += 1;
                cur = elements[prev].prev_sibling;
            }
            break :blk nth_of.expr.matches(pos);
        },
        .nth_last_child_of => |nth_of| blk: {
            if (!matchesAnySelector(nth_of.selectors, elements, elem_idx, depth, budget)) break :blk false;
            var pos: usize = 1;
            var cur = elem.next_sibling;
            var steps: usize = 0;
            while (cur) |next| : (steps += 1) {
                if (steps >= elements.len or next >= elements.len) break;
                if (matchesAnySelector(nth_of.selectors, elements, next, depth, budget)) pos += 1;
                cur = elements[next].next_sibling;
            }
            break :blk nth_of.expr.matches(pos);
        },
        .not_selector => |args| !matchesAnySelector(args, elements, elem_idx, depth, budget),
        .is_selector, .where_selector => |args| matchesAnySelector(args, elements, elem_idx, depth, budget),
        .has_selector => |args| matchesHas(args, elements, elem_idx, depth, budget),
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
