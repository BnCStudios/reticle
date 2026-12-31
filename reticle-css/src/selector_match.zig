const std = @import("std");
const selector = @import("selector.zig");

const ComplexSelector = selector.ComplexSelector;
const Element = selector.Element;
const SelectorPart = selector.SelectorPart;
const CompoundSelector = selector.CompoundSelector;
const AttrMatcher = selector.AttrMatcher;
const Combinator = selector.Combinator;
const RelativeSelector = selector.RelativeSelector;
const PseudoClass = selector.PseudoClass;

const max_match_depth: u8 = 32;

pub const default_max_match_work: u32 = 4096;

const MatchBudget = struct {
    work_remaining: u32,
    scope_root: ?usize = null,
    cache_filters: bool = false,
    exhausted: bool = false,

    fn consume(self: *MatchBudget) bool {
        if (self.work_remaining == 0) {
            self.exhausted = true;
            return false;
        }
        self.work_remaining -= 1;
        return true;
    }
};

pub fn matches(sel: ComplexSelector, elements: []const Element, index: usize) bool {
    return matchesWithScope(sel, elements, index, null, default_max_match_work);
}

pub fn matchesWithBudget(sel: ComplexSelector, elements: []const Element, index: usize, max_work: u32) bool {
    var budget = MatchBudget{ .work_remaining = max_work };
    return matchesDepth(sel, elements, index, 0, &budget) and !budget.exhausted;
}

/// Scope rules parse their selectors in scratch space that can be reused
/// for a different selector before the next element.
pub fn matchesTemporary(sel: ComplexSelector, elements: []const Element, index: usize, scope_root: ?usize) bool {
    var budget = MatchBudget{ .work_remaining = default_max_match_work, .scope_root = scope_root };
    return matchesDepth(sel, elements, index, 0, &budget) and !budget.exhausted;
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
        .cache_filters = max_work == default_max_match_work,
    };
    return matchesDepth(sel, elements, index, 0, &budget) and !budget.exhausted;
}

/// Whether a selector in a shadow tree matches the host of that tree, which is outside of it.
pub fn matchesHost(sel: ComplexSelector, elements: []const Element, host: usize) bool {
    if (sel.parts.len != 1) return false;
    var budget = MatchBudget{ .work_remaining = default_max_match_work };
    return matchesHostCompound(sel.parts[0].compound, elements, host, 0, &budget) and !budget.exhausted;
}

fn matchesHostCompound(comp: CompoundSelector, elements: []const Element, host: usize, depth: u8, budget: *MatchBudget) bool {
    if (!comp.isHost() or host >= elements.len) return false;
    for (comp.sheet_pseudos) |pseudo| if (pseudo.host) |arg| {
        if (!matchesDepth(arg.*, elements, host, depth + 1, budget)) return false;
    };
    return true;
}

/// Whether the first `len` parts of a selector match what is above `top`, an element without a parent.
fn matchesAbove(parts: []const SelectorPart, len: usize, elements: []const Element, top: usize, depth: u8, budget: *MatchBudget) bool {
    if (len != 1) return false;
    return matchesHostCompound(parts[0].compound, elements, elements[top].shadow_host orelse return false, depth, budget);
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
            const p = elem.parent orelse return matchesAbove(parts, part_idx, elements, elem_idx, depth, budget);
            if (p >= elements.len) return false;
            return matchFrom(parts, part_idx - 1, elements, p, depth, budget);
        },
        .descendant => {
            var top = elem_idx;
            var steps: usize = 0;
            while (elements[top].parent) |p| : (steps += 1) {
                if (steps >= elements.len or p >= elements.len) return false;
                if (!budget.consume()) return false;
                if (matchFrom(parts, part_idx - 1, elements, p, depth, budget)) return true;
                top = p;
            }
            return matchesAbove(parts, part_idx, elements, top, depth, budget);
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
    return matchesCompoundDepth(comp, elements, elem_idx, 0, &budget) and !budget.exhausted;
}

fn matchesCompoundDepth(comp: CompoundSelector, elements: []const Element, elem_idx: usize, depth: u8, budget: *MatchBudget) bool {
    if (depth >= max_match_depth or elem_idx >= elements.len) return false;
    const elem = elements[elem_idx];

    if (comp.tag) |t| {
        if (!elem.namesMatch(elem.tag, t)) return false;
    }
    if (comp.namespace) |namespace| if (!std.mem.eql(u8, elem.namespace, namespace)) return false;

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
        if (!matchesAttr(matcher, elem)) return false;
    }

    for (comp.sheet_pseudos) |pseudo| switch (pseudo) {
        // No element in a tree is the host of that tree.
        .host, .never => return false,
        .lang => |ranges| if (!matchesLanguage(ranges, elements, elem_idx)) return false,
        else => if (!hasState(pseudo, elem)) return false,
    };

    for (comp.pseudos) |pseudo| {
        if (!matchesPseudo(pseudo, elements, elem_idx, depth, budget)) return false;
    }

    return true;
}

/// The states that follow from the element alone.
fn hasState(state: selector.SheetPseudo, elem: Element) bool {
    switch (state) {
        .focus_within => return elem.state.focus_within,
        .defined => return true,
        .read_only => return !hasState(.read_write, elem),
        .host, .never, .lang => return false,
        else => if (!elem.isHtml()) return false,
    }
    const tag = std.meta.stringToEnum(enum { a, area, input, textarea, select, progress, details, dialog }, elem.tag);
    const is_text = if (tag == .input) takesText(attributeOf(elem, "type") orelse "text") else tag == .textarea;
    return switch (state) {
        .link => (tag == .a or tag == .area) and attributeOf(elem, "href") != null,
        .required, .optional => {
            if (tag != .input and tag != .textarea and tag != .select) return false;
            return (attributeOf(elem, "required") != null) == (state == .required);
        },
        .read_write => {
            if (is_text) return elem.state.ability != .disabled and attributeOf(elem, "readonly") == null;
            const editable = attributeOf(elem, "contenteditable") orelse return false;
            return !std.ascii.eqlIgnoreCase(editable, "false");
        },
        .placeholder_shown => is_text and attributeOf(elem, "placeholder") != null and if (attributeOf(elem, "value")) |value| value.len == 0 else true,
        .indeterminate => tag == .progress and attributeOf(elem, "value") == null,
        .open => (tag == .details or tag == .dialog) and attributeOf(elem, "open") != null,
        else => unreachable,
    };
}

fn takesText(input_type: []const u8) bool {
    for ([_][]const u8{ "hidden", "range", "color", "checkbox", "radio", "file", "submit", "image", "reset", "button" }) |other| {
        if (std.ascii.eqlIgnoreCase(input_type, other)) return false;
    }
    return true;
}

fn attributeOf(elem: Element, name: []const u8) ?[]const u8 {
    for (elem.attrs) |a| if (a.namespace.len == 0 and elem.namesMatch(a.name, name)) return a.value;
    return null;
}

fn matchesLanguage(ranges: []const []const u8, elements: []const Element, index: usize) bool {
    var cur: ?usize = index;
    var steps: usize = 0;
    const language = while (cur) |i| : (steps += 1) {
        if (steps >= elements.len or i >= elements.len) return false;
        if (attributeOf(elements[i], "lang")) |value| break value;
        cur = elements[i].parent orelse elements[i].shadow_host;
    } else return false;
    for (ranges) |range| if (isInRange(language, range)) return true;
    return false;
}

/// Extended filtering (RFC 4647, 3.3.2).
fn isInRange(language: []const u8, range: []const u8) bool {
    if (language.len == 0 or range.len == 0) return language.len == range.len;
    var tags = std.mem.splitScalar(u8, language, '-');
    var wanted = std.mem.splitScalar(u8, range, '-');
    const first = wanted.first();
    if (!std.ascii.eqlIgnoreCase(tags.first(), first) and !std.mem.eql(u8, first, "*")) return false;
    while (wanted.next()) |part| {
        if (std.mem.eql(u8, part, "*")) continue;
        while (true) {
            const tag = tags.next() orelse return false;
            if (std.ascii.eqlIgnoreCase(tag, part)) break;
            // One letter begins an extension, which has other names.
            if (tag.len == 1) return false;
        }
    }
    return true;
}

/// The attributes of HTML in whose values letter case does not count (HTML, 4.16.2).
const loose_attributes = std.StaticStringMapWithEql(void, std.ascii.eqlIgnoreCase).initComptime(.{
    .{"accept"},     .{"accept-charset"}, .{"align"},     .{"alink"},    .{"axis"},     .{"bgcolor"}, .{"charset"},
    .{"checked"},    .{"clear"},          .{"codetype"},  .{"color"},    .{"compact"},  .{"declare"}, .{"defer"},
    .{"dir"},        .{"direction"},      .{"disabled"},  .{"enctype"},  .{"face"},     .{"frame"},   .{"hreflang"},
    .{"http-equiv"}, .{"lang"},           .{"language"},  .{"link"},     .{"media"},    .{"method"},  .{"multiple"},
    .{"nohref"},     .{"noresize"},       .{"noshade"},   .{"nowrap"},   .{"readonly"}, .{"rel"},     .{"rev"},
    .{"rules"},      .{"scope"},          .{"scrolling"}, .{"selected"}, .{"shape"},    .{"target"},  .{"text"},
    .{"type"},       .{"valign"},         .{"valuetype"}, .{"vlink"},
});

fn matchesAttr(matcher: AttrMatcher, elem: Element) bool {
    const any_case = switch (matcher.letter_case) {
        .exact => false,
        .ignored => true,
        .of_name => matcher.op != .exists and !elem.has_exact_names and elem.isHtml() and loose_attributes.has(matcher.name),
    };
    for (elem.attrs) |a| {
        if (matcher.namespace) |namespace| if (!std.mem.eql(u8, a.namespace, namespace)) continue;
        // Several can have the name in any namespace.
        if (elem.namesMatch(a.name, matcher.name) and matchesValue(matcher, a.value, any_case)) return true;
    }
    return false;
}

fn matchesValue(matcher: AttrMatcher, val: []const u8, any_case: bool) bool {
    return switch (matcher.op) {
        .exists => true,
        .eq => strEq(val, matcher.value, any_case),
        .includes => blk: {
            if (matcher.value.len == 0) break :blk false;
            var it = std.mem.tokenizeAny(u8, val, " \t\n\r\x0c");
            while (it.next()) |word| {
                if (strEq(word, matcher.value, any_case)) break :blk true;
            }
            break :blk false;
        },
        .dash_match => blk: {
            if (strEq(val, matcher.value, any_case)) break :blk true;
            if (val.len > matcher.value.len and val[matcher.value.len] == '-') {
                break :blk strEq(val[0..matcher.value.len], matcher.value, any_case);
            }
            break :blk false;
        },
        .prefix => blk: {
            if (matcher.value.len == 0 or val.len < matcher.value.len) break :blk false;
            break :blk strEq(val[0..matcher.value.len], matcher.value, any_case);
        },
        .suffix => blk: {
            if (matcher.value.len == 0 or val.len < matcher.value.len) break :blk false;
            break :blk strEq(val[val.len - matcher.value.len ..], matcher.value, any_case);
        },
        .substring => blk: {
            if (matcher.value.len == 0) break :blk false;
            if (any_case) {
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

fn isSameType(a: Element, b: Element) bool {
    return std.mem.eql(u8, a.namespace, b.namespace) and b.namesMatch(a.tag, b.tag);
}

fn positionOf(elements: []const Element, index: usize, same_type: bool, reverse: bool, budget: *MatchBudget) usize {
    const elem = elements[index];
    const known = if (same_type)
        (if (reverse) elem.type_from_end else elem.type_position)
    else
        (if (reverse) elem.position_from_end else elem.position);
    if (known != 0) return known;
    var pos: usize = 1;
    var cur = if (reverse) elem.next_sibling else elem.prev_sibling;
    while (cur) |i| {
        if (i >= elements.len) break;
        if (!budget.consume()) return 0;
        if (@import("builtin").is_test and !reverse) Element.predecessor_visits += 1;
        if (!same_type or isSameType(elements[i], elem)) pos += 1;
        cur = if (reverse) elements[i].next_sibling else elements[i].prev_sibling;
    }
    return pos;
}

fn filteredPosition(sels: []const ComplexSelector, elements: []const Element, index: usize, reverse: bool, depth: u8, budget: *MatchBudget) usize {
    const elem = elements[index];
    if (budget.cache_filters) if (elem.siblings) |group| {
        const ranks = ranksOf(group, sels, elements, depth, budget) orelse {
            budget.exhausted = true;
            return 0;
        };
        const pos = ranks.positions[elem.position - 1];
        return if (reverse and pos != 0) ranks.total - pos + 1 else pos;
    };
    if (!matchesAnySelector(sels, elements, index, depth, budget)) return 0;
    var pos: usize = 1;
    var cur = if (reverse) elem.next_sibling else elem.prev_sibling;
    while (cur) |i| {
        if (i >= elements.len) break;
        if (!budget.consume()) return 0;
        if (matchesAnySelector(sels, elements, i, depth, budget)) pos += 1;
        cur = if (reverse) elements[i].next_sibling else elements[i].prev_sibling;
    }
    return pos;
}

/// Build the complete list against shared work, so a per-element cutoff
/// never turns a partial count into a rank. Each table costs at least
/// four steps per sibling, bounding both the list of tables and their memory.
fn ranksOf(group: *selector.SiblingGroup, sels: []const ComplexSelector, elements: []const Element, depth: u8, budget: *MatchBudget) ?*selector.SiblingGroup.Ranks {
    var next = group.filtered;
    while (next) |known| : (next = known.next) {
        if (!budget.consume()) return null;
        if (known.selectors.ptr == sels.ptr and known.selectors.len == sels.len and known.scope == budget.scope_root) return known;
    }
    const len = elements[group.first].position_from_end;
    if (group.work_left < len or !budget.consume()) return null;
    var work: MatchBudget = .{ .work_remaining = group.work_left, .scope_root = budget.scope_root };
    defer group.work_left = work.work_remaining;
    const positions = group.arena.alloc(u32, len) catch return null;
    var cur: ?usize = group.first;
    var total: u32 = 0;
    for (positions) |*pos| {
        const i = cur orelse return null;
        if (i >= elements.len or !work.consume()) return null;
        const matched = matchesAnySelector(sels, elements, i, depth, &work);
        if (work.exhausted) return null;
        if (matched) total += 1;
        pos.* = if (matched) total else 0;
        cur = elements[i].next_sibling;
    }
    const ranks = group.arena.create(selector.SiblingGroup.Ranks) catch return null;
    ranks.* = .{ .selectors = sels, .scope = budget.scope_root, .positions = positions, .total = total, .next = group.filtered };
    group.filtered = ranks;
    return ranks;
}

fn matchesPseudo(pseudo: PseudoClass, elements: []const Element, elem_idx: usize, depth: u8, budget: *MatchBudget) bool {
    const elem = elements[elem_idx];
    return switch (pseudo) {
        .root => elem.parent == null and elem.shadow_host == null,
        .scope => if (budget.scope_root) |sr| elem_idx == sr else elem.parent == null and elem.shadow_host == null,
        .first_child => elem.prev_sibling == null,
        .last_child => elem.next_sibling == null,
        .only_child => elem.prev_sibling == null and elem.next_sibling == null,
        .first_of_type => positionOf(elements, elem_idx, true, false, budget) == 1,
        .last_of_type => positionOf(elements, elem_idx, true, true, budget) == 1,
        .only_of_type => positionOf(elements, elem_idx, true, false, budget) == 1 and positionOf(elements, elem_idx, true, true, budget) == 1,
        .nth_child => |expr| expr.matches(positionOf(elements, elem_idx, false, false, budget)),
        .nth_last_child => |expr| expr.matches(positionOf(elements, elem_idx, false, true, budget)),
        .nth_of_type => |expr| expr.matches(positionOf(elements, elem_idx, true, false, budget)),
        .nth_last_of_type => |expr| expr.matches(positionOf(elements, elem_idx, true, true, budget)),
        .nth_child_of => |nth| nth.expr.matches(filteredPosition(nth.selectors, elements, elem_idx, false, depth, budget)),
        .nth_last_child_of => |nth| nth.expr.matches(filteredPosition(nth.selectors, elements, elem_idx, true, depth, budget)),
        .not_selector => |args| !matchesAnySelector(args, elements, elem_idx, depth, budget),
        .is_selector, .where_selector => |args| matchesAnySelector(args, elements, elem_idx, depth, budget),
        .has_selector => |args| matchesHas(args, elements, elem_idx, depth, budget),
        .hover => elem.state.hover,
        .focus => elem.state.focus,
        .enabled => elem.state.ability == .enabled,
        .disabled => elem.state.ability == .disabled,
        .checked => elem.state.checked,
        .dir => |wanted| directionOf(elements, elem_idx) == wanted,
    };
}

fn directionOf(elements: []const Element, elem_idx: usize) selector.Direction {
    var cur: ?usize = elem_idx;
    var steps: usize = 0;
    while (cur) |i| : (steps += 1) {
        if (steps >= elements.len or i >= elements.len) break;
        if (elements[i].direction) |direction| return direction;
        cur = elements[i].parent;
    }
    return .ltr;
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
