const std = @import("std");
const stylesheet = @import("stylesheet.zig");
const selector = @import("selector.zig");
const selector_match = @import("selector_match.zig");

const ScopeMatch = struct {
    root_idx: ?usize,
    proximity: u32,
};

pub fn matchRuleScopes(scopes: []const stylesheet.ScopeRule, elements: []const selector.Element, index: usize) ?ScopeMatch {
    if (index >= elements.len) return null;
    var active: ScopeMatch = .{ .root_idx = null, .proximity = 0 };
    for (scopes) |scope| active = matchSingleScope(scope, elements, index, active.root_idx) orelse return null;
    return active;
}

fn matchSingleScope(scope: stylesheet.ScopeRule, elements: []const selector.Element, index: usize, outer_scope_root: ?usize) ?ScopeMatch {
    var cur_opt: ?usize = index;
    var hops: u32 = 0;
    var steps: usize = 0;
    while (cur_opt) |cur| : (steps += 1) {
        if (steps >= elements.len or cur >= elements.len) return null;

        const is_root = if (scope.roots) |roots|
            matchesAny(roots, elements, cur, outer_scope_root)
        else
            elements[cur].parent == null;
        if (is_root and !isExcludedByScopeLimit(scope.limits, elements, index, cur)) return .{ .root_idx = cur, .proximity = hops };

        cur_opt = elements[cur].parent;
        hops += 1;
    }
    return null;
}

fn isExcludedByScopeLimit(limits: []const selector.ComplexSelector, elements: []const selector.Element, index: usize, root_idx: usize) bool {
    if (limits.len == 0) return false;
    var cur_opt: ?usize = index;
    var steps: usize = 0;
    while (cur_opt) |cur| : (steps += 1) {
        if (cur == root_idx) return false;
        if (steps >= elements.len or cur >= elements.len) return false;
        if (matchesAny(limits, elements, cur, root_idx)) return true;
        cur_opt = elements[cur].parent;
    }
    return false;
}

fn matchesAny(selectors: []const selector.ComplexSelector, elements: []const selector.Element, index: usize, scope_root: ?usize) bool {
    for (selectors) |one| {
        if (selector_match.matchesWithScope(one, elements, index, scope_root, selector_match.default_max_match_work)) return true;
    }
    return false;
}
