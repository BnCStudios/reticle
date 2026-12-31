//! The rules of a set of style sheets, found by the names in the last part of their selectors.

const std = @import("std");
const selector = @import("selector.zig");
const selector_match = @import("selector_match.zig");
const stylesheet = @import("stylesheet.zig");
const media_query = @import("media_query.zig");
const container_query = @import("container_query.zig");
const cascade_layers = @import("cascade_layers.zig");
const cascade_scope = @import("cascade_scope.zig");
const cascade_mod = @import("cascade.zig");

const Allocator = std.mem.Allocator;
const Registration = @import("registered_property.zig").Registration;
const AncestorFilter = selector.AncestorFilter;
const StyleSheetSource = cascade_mod.StyleSheetSource;

/// A rule that applies to an element.
pub const Match = struct {
    /// The most specific of its selectors that match, in `Cascade.selectors`.
    selector: u32,
    scope_proximity: ?u32 = null,
};

/// What the cascade knows before it sees an element. The style sheets must outlive it.
pub const Cascade = struct {
    arena: std.heap.ArenaAllocator,
    media: media_query.MediaContext,
    limits: stylesheet.Limits,
    /// The rules whose media queries match, in the order of the cascade.
    rules: []const RuleRef,
    /// The selectors of those rules, in the same order.
    selectors: []const SelectorRef,
    /// The selectors that need a name in the element itself.
    by_name: std.AutoHashMapUnmanaged(u64, []const u32),
    /// The selectors that may match any element.
    others: []const u32,
    /// The selectors that match only the host of the shadow tree that the style sheets are in.
    of_host: []const u32,
    /// Those that have a rule.
    pseudo_elements: std.EnumSet(selector.PseudoElement),
    /// The custom properties with a definition, by name. The last definition counts.
    registered: std.StringHashMapUnmanaged(*const Registration),
    /// The place of a declaration after all of the style sheets.
    next_order: u32,

    const RuleRef = struct {
        rule: *const stylesheet.Rule,
        origin: cascade_mod.Origin,
        layer_rank: ?u32,
        first_order: u32,
    };

    const SelectorRef = struct {
        rule: u32,
        selector: selector.ComplexSelector,
        specificity: selector.Specificity,
        ancestors: AncestorFilter,
        pseudo_element: ?selector.PseudoElement,
    };

    pub fn init(
        allocator: Allocator,
        sheets: []const StyleSheetSource,
        media: media_query.MediaContext,
        limits: stylesheet.Limits,
    ) Allocator.Error!Cascade {
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const a = arena.allocator();
        const LayerTable = cascade_layers.LayerTable;
        const layers = [_]LayerTable{
            try LayerTable.build(a, sheets, .user_agent, limits.max_layers),
            try LayerTable.build(a, sheets, .author, limits.max_layers),
        };

        var rules: std.ArrayList(RuleRef) = .empty;
        var selectors: std.ArrayList(SelectorRef) = .empty;
        var by_name: std.AutoHashMapUnmanaged(u64, std.ArrayList(u32)) = .empty;
        var others: std.ArrayList(u32) = .empty;
        var of_host: std.ArrayList(u32) = .empty;
        var order: u32 = 0;
        var pseudo_elements: std.EnumSet(selector.PseudoElement) = .empty;
        for (sheets, 0..) |source, i| {
            for (source.sheet.rules) |*rule| {
                if (rule.parsed_selectors.len == 0 or !rule.matchesMedia(media)) continue;
                for (rule.parsed_selectors) |parsed| {
                    if (parsed.parts.len == 0) continue;
                    const at: u32 = @intCast(selectors.items.len);
                    try selectors.append(a, .{
                        .rule = @intCast(rules.items.len),
                        .selector = parsed,
                        .specificity = parsed.specificity(),
                        .ancestors = .neededBy(parsed),
                        .pseudo_element = parsed.pseudoElement(),
                    });
                    if (parsed.pseudoElement()) |which| pseudo_elements.insert(which);
                    const list = if (parsed.parts[parsed.parts.len - 1].compound.isHost()) &of_host else if (subjectKey(parsed)) |key| blk: {
                        const known = try by_name.getOrPutValue(a, key, .empty);
                        break :blk known.value_ptr;
                    } else &others;
                    try list.append(a, at);
                }
                try rules.append(a, .{
                    .rule = rule,
                    .origin = source.origin,
                    .layer_rank = layers[@backingInt(source.origin)].rankOf(i, rule.layer_path),
                    .first_order = order,
                });
                order +|= @intCast(rule.settings.len);
            }
        }

        var registered: std.StringHashMapUnmanaged(*const Registration) = .empty;
        for (sheets) |source| for (source.sheet.registrations) |*registration| {
            if (registration.matchesMedia(media)) try registered.put(a, registration.name, registration);
        };

        var names: std.AutoHashMapUnmanaged(u64, []const u32) = .empty;
        try names.ensureTotalCapacity(a, by_name.count());
        var lists = by_name.iterator();
        while (lists.next()) |entry| names.putAssumeCapacity(entry.key_ptr.*, entry.value_ptr.items);
        return .{
            .arena = arena,
            .media = media,
            .limits = limits,
            .rules = rules.items,
            .selectors = selectors.items,
            .by_name = names,
            .others = others.items,
            .of_host = of_host.items,
            .pseudo_elements = pseudo_elements,
            .registered = registered,
            .next_order = order,
        };
    }

    pub fn deinit(self: *Cascade) void {
        self.arena.deinit();
        self.* = undefined;
    }

    /// Replaces `out` with the rules that apply to an element or to one of its pseudo-elements, in the order of the cascade.
    /// `ancestors` saves the search for ancestors that do not exist.
    pub fn match(
        self: *const Cascade,
        allocator: Allocator,
        out: *std.ArrayList(Match),
        elements: []const selector.Element,
        index: usize,
        pseudo_element: ?selector.PseudoElement,
        ancestors: ?*const AncestorFilter,
        containers: []const container_query.ContainerContext,
    ) Allocator.Error!void {
        out.clearRetainingCapacity();
        const element = elements[index];
        const is_html = element.isHtml();
        const wanted: Wanted = .{ .pseudo_element = pseudo_element, .is_html = is_html, .ancestors = ancestors };
        try self.addCandidates(allocator, out, self.others, wanted);
        try self.addNamed(allocator, out, .tag, element.tag, wanted);
        if (element.id) |id| try self.addNamed(allocator, out, .id, id, wanted);
        for (element.classes) |class| try self.addNamed(allocator, out, .class, class, wanted);
        std.mem.sortUnstable(Match, out.items, {}, before);
        try self.keepMatches(allocator, out, elements, index, containers, false);
    }

    /// The same for the host of the shadow tree that the style sheets are in.
    pub fn matchHost(
        self: *const Cascade,
        allocator: Allocator,
        out: *std.ArrayList(Match),
        elements: []const selector.Element,
        host: usize,
        pseudo_element: ?selector.PseudoElement,
        containers: []const container_query.ContainerContext,
    ) Allocator.Error!void {
        out.clearRetainingCapacity();
        try self.addCandidates(allocator, out, self.of_host, .{ .pseudo_element = pseudo_element, .is_html = elements[host].isHtml(), .ancestors = null });
        try self.keepMatches(allocator, out, elements, host, containers, true);
    }

    fn keepMatches(
        self: *const Cascade,
        allocator: Allocator,
        out: *std.ArrayList(Match),
        elements: []const selector.Element,
        index: usize,
        containers: []const container_query.ContainerContext,
        is_host: bool,
    ) Allocator.Error!void {
        const candidates = out.items;
        var kept: usize = 0;
        var i: usize = 0;
        while (i < candidates.len) {
            const rule_at = self.selectors[candidates[i].selector].rule;
            const first = i;
            while (i < candidates.len and self.selectors[candidates[i].selector].rule == rule_at) i += 1;
            if (try self.matchRule(allocator, candidates[first..i], elements, index, containers, is_host)) |found| {
                candidates[kept] = found;
                kept += 1;
            }
        }
        out.shrinkRetainingCapacity(kept);
    }

    /// What is known of the rules that can apply.
    const Wanted = struct {
        pseudo_element: ?selector.PseudoElement,
        is_html: bool,
        ancestors: ?*const AncestorFilter,
    };

    fn before(_: void, a: Match, b: Match) bool {
        return a.selector < b.selector;
    }

    fn addNamed(
        self: *const Cascade,
        allocator: Allocator,
        out: *std.ArrayList(Match),
        kind: selector.NameKind,
        name: []const u8,
        wanted: Wanted,
    ) Allocator.Error!void {
        const list = self.by_name.get(selector.nameKey(kind, name)) orelse return;
        try self.addCandidates(allocator, out, list, wanted);
    }

    fn addCandidates(
        self: *const Cascade,
        allocator: Allocator,
        out: *std.ArrayList(Match),
        list: []const u32,
        wanted: Wanted,
    ) Allocator.Error!void {
        for (list) |at| {
            if (self.selectors[at].pseudo_element != wanted.pseudo_element) continue;
            if (wanted.ancestors) |have| if (!have.contains(&self.selectors[at].ancestors)) continue;
            // The rules of the user agent are only for HTML.
            if (!wanted.is_html and self.rules[self.selectors[at].rule].origin == .user_agent) continue;
            try out.append(allocator, .{ .selector = at });
        }
    }

    /// The most specific of the selectors of one rule that match, or null.
    fn matchRule(
        self: *const Cascade,
        allocator: Allocator,
        candidates: []const Match,
        elements: []const selector.Element,
        index: usize,
        containers: []const container_query.ContainerContext,
        is_host: bool,
    ) Allocator.Error!?Match {
        const rule = self.rules[self.selectors[candidates[0].selector].rule].rule;
        if (!rule.matchesContainers(containers)) return null;

        var scope_root: ?usize = null;
        var proximity: ?u32 = null;
        if (rule.scopes.len > 0) {
            if (is_host) return null;
            var scratch = std.heap.ArenaAllocator.init(allocator);
            defer scratch.deinit();
            const scope = (try cascade_scope.matchRuleScopes(scratch.allocator(), rule.scopes, elements, index, self.limits.max_not_depth)) orelse return null;
            scope_root = scope.root_idx;
            proximity = scope.proximity;
        }

        var best: ?u32 = null;
        for (candidates) |candidate| {
            const ref = &self.selectors[candidate.selector];
            if (best) |b| if (ref.specificity.order(self.selectors[b].specificity) != .gt) continue;
            const matches = if (is_host)
                selector_match.matchesHost(ref.selector, elements, index)
            else
                selector_match.matchesWithScope(ref.selector, elements, index, scope_root, selector_match.default_max_match_work);
            if (matches) {
                best = candidate.selector;
            }
        }
        return .{ .selector = best orelse return null, .scope_proximity = proximity };
    }
};

/// The key of a name that every element has which the selector matches.
fn subjectKey(parsed: selector.ComplexSelector) ?u64 {
    const subject = parsed.parts[parsed.parts.len - 1].compound;
    if (subject.ids.len > 0) return selector.nameKey(.id, subject.ids[0]);
    if (subject.classes.len > 0) return selector.nameKey(.class, subject.classes[0]);
    return selector.nameKey(.tag, subject.tag orelse return null);
}
