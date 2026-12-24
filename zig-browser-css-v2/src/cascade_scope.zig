const std = @import("std");
const stylesheet = @import("stylesheet.zig");
const selector = @import("selector.zig");
const selector_parser = @import("selector_parser.zig");
const selector_match = @import("selector_match.zig");

const ScopeMatch = struct {
    root_idx: ?usize,
    proximity: u32,
};

pub fn matchRuleScopes(
    aa: std.mem.Allocator,
    scopes: []const stylesheet.ScopeRule,
    elements: []const selector.Element,
    index: usize,
    max_not_depth: u8,
) std.mem.Allocator.Error!?ScopeMatch {
    if (index >= elements.len) return null;
    var active_root: ?usize = null;
    var active_prox: u32 = 0;

    for (scopes) |scope| {
        const matched = (try matchSingleScope(aa, scope, elements, index, active_root, max_not_depth)) orelse return null;
        active_root = matched.root_idx;
        active_prox = matched.proximity;
    }
    return .{ .root_idx = active_root, .proximity = active_prox };
}

fn matchSingleScope(
    aa: std.mem.Allocator,
    scope: stylesheet.ScopeRule,
    elements: []const selector.Element,
    index: usize,
    outer_scope_root: ?usize,
    max_not_depth: u8,
) std.mem.Allocator.Error!?ScopeMatch {
    var cur_opt: ?usize = index;
    var hops: u32 = 0;
    var steps: usize = 0;
    while (cur_opt) |cur| : (steps += 1) {
        if (steps >= elements.len or cur >= elements.len) return null;

        const is_root = if (scope.root_selectors.len == 0)
            elements[cur].parent == null
        else
            try matchesAnySelectorStr(aa, scope.root_selectors, elements, cur, outer_scope_root, max_not_depth);

        if (is_root) {
            if (!try isExcludedByScopeLimit(aa, scope.limit_selectors, elements, index, cur, max_not_depth)) {
                return .{ .root_idx = cur, .proximity = hops };
            }
        }

        cur_opt = elements[cur].parent;
        hops += 1;
    }
    return null;
}

fn isExcludedByScopeLimit(
    aa: std.mem.Allocator,
    limit_selectors: []const []const u8,
    elements: []const selector.Element,
    index: usize,
    root_idx: usize,
    max_not_depth: u8,
) std.mem.Allocator.Error!bool {
    if (limit_selectors.len == 0) return false;
    var cur_opt: ?usize = index;
    var steps: usize = 0;
    while (cur_opt) |cur| : (steps += 1) {
        if (cur == root_idx) return false;
        if (steps >= elements.len or cur >= elements.len) return false;
        if (try matchesAnySelectorStr(aa, limit_selectors, elements, cur, root_idx, max_not_depth)) {
            return true;
        }
        cur_opt = elements[cur].parent;
    }
    return false;
}

fn matchesAnySelectorStr(
    aa: std.mem.Allocator,
    sels: []const []const u8,
    elements: []const selector.Element,
    elem_idx: usize,
    scope_root: ?usize,
    max_not_depth: u8,
) std.mem.Allocator.Error!bool {
    for (sels) |sel_str| {
        const parsed = selector_parser.parseSelector(aa, sel_str, max_not_depth) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        if (selector_match.matchesWithScope(parsed, elements, elem_idx, scope_root, selector_match.default_max_match_work)) {
            return true;
        }
    }
    return false;
}
