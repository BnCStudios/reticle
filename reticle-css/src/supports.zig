const std = @import("std");
const computed_math = @import("computed_math.zig");
const property_table = @import("property_table.zig");
const source_text = @import("source_text.zig");
const tokenizer = @import("tokenizer.zig");
const declarations = @import("declarations.zig");
const selector_parser = @import("selector_parser.zig");
const specified = @import("specified/specified.zig");
const grammar = @import("properties/grammar.zig");

const skipWsAndComments = source_text.skipWsAndComments;
const findBalancedParen = source_text.findBalancedParen;
const stripCommentsInline = source_text.stripCommentsInline;
const trimCss = source_text.trimCss;
const startsWithWordIgnoreCase = source_text.startsWithWordIgnoreCase;
const findTopLevelColon = source_text.findTopLevelColon;
const stripImportant = declarations.stripImportant;
const isValidPropertyName = declarations.isValidPropertyName;
const hasBalancedDelimiters = source_text.hasBalancedDelimiters;

const max_supports_depth: u8 = 16;

pub fn evalSupportsCondition(raw: []const u8) bool {
    return evalSupportsConditionDepth(raw, 0);
}

fn evalSupportsTerm(s: []const u8, pos: *usize, depth: u8) ?bool {
    pos.* = skipWsAndComments(s, pos.*);
    if (pos.* >= s.len) return null;

    if (s[pos.*] == '(') {
        const close = findBalancedParen(s, pos.*) orelse return null;
        const val = evalSupportsInParens(s[pos.* + 1 .. close], depth + 1);
        pos.* = close + 1;
        return val;
    }
    if (std.ascii.startsWithIgnoreCase(s[pos.*..], "selector(")) {
        const open_paren = pos.* + "selector".len;
        const close = findBalancedParen(s, open_paren) orelse return null;
        const inner = stripCommentsInline(trimCss(s[open_paren + 1 .. close]));
        pos.* = close + 1;
        return supportsSelector(inner);
    }
    // A function that is not known is valid and false (CSS Conditional 3, 6.1).
    if (tokenizer.isIdentStart(s, pos.*)) {
        const open = tokenizer.identEnd(s, pos.*);
        if (open < s.len and s[open] == '(') {
            pos.* = (findBalancedParen(s, open) orelse return null) + 1;
            return false;
        }
    }
    return null;
}

fn evalSupportsConditionDepth(raw: []const u8, depth: u8) bool {
    if (depth >= max_supports_depth) return false;
    const s = stripCommentsInline(trimCss(raw));
    if (s.len == 0) return false;

    if (startsWithWordIgnoreCase(s, "not")) {
        var pos: usize = 3;
        const term = evalSupportsTerm(s, &pos, depth) orelse return false;
        if (stripCommentsInline(trimCss(s[pos..])).len != 0) return false;
        return !term;
    }

    var pos: usize = 0;
    var acc = evalSupportsTerm(s, &pos, depth) orelse return false;

    var op_mode: enum { none, op_and, op_or } = .none;
    while (true) {
        pos = skipWsAndComments(s, pos);
        if (pos >= s.len) break;

        if (startsWithWordIgnoreCase(s[pos..], "and")) {
            if (op_mode == .op_or) return false;
            op_mode = .op_and;
            pos += 3;
        } else if (startsWithWordIgnoreCase(s[pos..], "or")) {
            if (op_mode == .op_and) return false;
            op_mode = .op_or;
            pos += 2;
        } else {
            return false;
        }

        const rhs = evalSupportsTerm(s, &pos, depth) orelse return false;

        acc = switch (op_mode) {
            .op_and => acc and rhs,
            .op_or => acc or rhs,
            .none => unreachable,
        };
    }

    return acc;
}

fn evalSupportsInParens(raw: []const u8, depth: u8) bool {
    if (depth >= max_supports_depth) return false;
    const inner = stripCommentsInline(trimCss(raw));
    if (inner.len == 0) return false;

    if (inner[0] == '(' or startsWithWordIgnoreCase(inner, "not") or std.ascii.startsWithIgnoreCase(inner, "selector(")) {
        return evalSupportsConditionDepth(inner, depth + 1);
    }

    const colon = findTopLevelColon(inner) orelse return false;
    const prop = stripCommentsInline(trimCss(inner[0..colon]));
    var val = stripCommentsInline(trimCss(inner[colon + 1 ..]));
    if (prop.len == 0 or val.len == 0) return false;
    if (stripImportant(val)) |stripped| {
        val = stripped;
    }
    if (val.len == 0) return false;
    return supportsDeclaration(prop, val);
}

fn supportsSelector(raw: []const u8) bool {
    if (raw.len == 0) return false;
    var buf: [8192]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    _ = selector_parser.parseSelectorWith(fba.allocator(), raw, 4, &.{}) catch return false;
    return true;
}

/// Whether the engine shows what the declaration says. It has no `!important`.
pub fn supportsDeclaration(prop: []const u8, val: []const u8) bool {
    if (!isValidPropertyName(prop)) return false;
    if (!hasBalancedDelimiters(val)) return false;

    if (std.mem.startsWith(u8, prop, "--")) {
        return prop.len > 2 and val.len > 0;
    }

    if (std.ascii.eqlIgnoreCase(prop, "all")) return grammar.isCssWideKeyword(val);
    if (declarations.containsVarCall(val)) return acceptsVariables(prop, val);
    return validFunction(prop, val) orelse property_table.supportsValue(prop, val);
}

/// Nothing is known of the value before the variables are, but its brackets have to fit.
fn acceptsVariables(prop: []const u8, val: []const u8) bool {
    if (property_table.find(prop) == null) return false;
    var room: [8192]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&room);
    return specified.accepts(fixed.allocator(), prop, val) catch false;
}

/// Whether `val` is valid. Null without a math function or a less common unit in it that every element has a value for.
fn validFunction(prop: []const u8, val: []const u8) ?bool {
    if (!computed_math.mayApply(val) or property_table.find(prop) == null) return null;
    var room: [8192]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&room);
    if (!(computed_math.canResolve(fixed.allocator(), val) catch return null)) return null;
    fixed.reset();
    return specified.accepts(fixed.allocator(), prop, val) catch null;
}
