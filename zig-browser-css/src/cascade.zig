const std = @import("std");
const selector = @import("selector.zig");
const stylesheet = @import("stylesheet.zig");
const computed_style = @import("computed_style.zig");
const computed_values = @import("computed_values.zig");
const media_query = @import("media_query.zig");
const container_query = @import("container_query.zig");
const cascade_layers = @import("cascade_layers.zig");
const cascade_scope = @import("cascade_scope.zig");
const selector_match = @import("selector_match.zig");
const declarations = @import("declarations.zig");
const variables = @import("variables.zig");
const property_table = @import("property_table.zig");

const ComputedStyle = computed_style.ComputedStyle;
const LayerTable = cascade_layers.LayerTable;
const matchRuleScopes = cascade_scope.matchRuleScopes;
const isInheritable = property_table.isInheritable;
const initialValue = property_table.initialValue;

pub const Origin = enum(u8) {
    user_agent = 0,
    author = 1,
};

pub const CascadeLevel = enum(u8) {
    ua_normal = 0,
    author_normal = 1,
    inline_normal = 2,
    author_important = 3,
    inline_important = 4,
    ua_important = 5,
};

pub const CascadeKey = struct {
    level: CascadeLevel,
    layer_rank: ?u32 = null,
    specificity: selector.Specificity = .{},
    scope_proximity: ?u32 = null,
    order: u32 = 0,

    pub fn winsOver(self: CascadeKey, other: CascadeKey) bool {
        if (@backingInt(self.level) != @backingInt(other.level)) {
            return @backingInt(self.level) > @backingInt(other.level);
        }
        if (self.layer_rank != other.layer_rank) {
            const is_important = (self.level == .author_important or self.level == .ua_important);
            if (is_important) {
                // CSS Cascade Level 5: for `!important`, layered beats unlayered,
                // and earlier-declared layers (smaller rank) beat later-declared layers.
                if (self.layer_rank == null) return false;
                if (other.layer_rank == null) return true;
                return self.layer_rank.? < other.layer_rank.?;
            } else {
                // Normal declarations: unlayered beats layered,
                // and later-declared layers (larger rank) beat earlier-declared layers.
                if (self.layer_rank == null) return true;
                if (other.layer_rank == null) return false;
                return self.layer_rank.? > other.layer_rank.?;
            }
        }
        const spec_ord = self.specificity.order(other.specificity);
        if (spec_ord != .eq) return spec_ord == .gt;
        if (self.scope_proximity != other.scope_proximity) {
            // CSS Cascading Level 6: smaller hop distance to the scoping root wins on specificity tie;
            // scoped declarations win over unscoped declarations at equal specificity.
            if (self.scope_proximity == null) return false;
            if (other.scope_proximity == null) return true;
            return self.scope_proximity.? < other.scope_proximity.?;
        }
        return self.order >= other.order;
    }
};

/// The browser's sheet, then the layers of the author in their order, the rest of the author's
/// rules and the inline style. `revert-layer` goes down these steps.
fn stepOf(key: CascadeKey) u64 {
    return switch (key.level) {
        .ua_normal, .ua_important => 0,
        .author_normal, .author_important => if (key.layer_rank) |rank| 1 + @as(u64, rank) else std.math.maxInt(u64) - 1,
        .inline_normal, .inline_important => std.math.maxInt(u64),
    };
}

const Declared = struct {
    value: []const u8,
    key: CascadeKey,
    /// The shorthand that `value` belongs to when only its variables tell what the longhand gets.
    shorthand: ?[]const u8 = null,
};

/// The declarations of one property.
const Candidates = struct {
    winner: Declared,
    others: ?*const Other = null,

    const Other = struct { declared: Declared, next: ?*const Other };

    fn add(self: *Candidates, aa: std.mem.Allocator, declared: Declared) std.mem.Allocator.Error!void {
        const wins = declared.key.winsOver(self.winner.key);
        const other = try aa.create(Other);
        other.* = .{ .declared = if (wins) self.winner else declared, .next = self.others };
        self.others = other;
        if (wins) self.winner = declared;
    }
};

/// Goes back from the winner to the declarations that `revert` and `revert-layer` leave.
const Rollback = struct {
    candidates: *const Candidates,
    /// The declarations that did not win, the strongest first.
    ordered: ?[]const Declared = null,
    at: usize = 0,

    fn next(self: *Rollback, aa: std.mem.Allocator, from: Declared, keyword: Keyword) std.mem.Allocator.Error!?Declared {
        const limit: u64 = switch (keyword) {
            .revert => @min(1, stepOf(from.key)),
            .revert_layer => stepOf(from.key),
            else => unreachable,
        };
        const ordered = self.ordered orelse blk: {
            var all: std.ArrayList(Declared) = .empty;
            var other = self.candidates.others;
            while (other) |o| : (other = o.next) try all.append(aa, o.declared);
            std.mem.sort(Declared, all.items, {}, struct {
                fn before(_: void, x: Declared, y: Declared) bool {
                    return !y.key.winsOver(x.key);
                }
            }.before);
            self.ordered = all.items;
            break :blk all.items;
        };
        while (self.at < ordered.len) {
            defer self.at += 1;
            if (stepOf(ordered[self.at].key) < limit) return ordered[self.at];
        }
        return null;
    }
};

const Keyword = enum { inherit, initial, unset, revert, revert_layer };

fn keywordOf(value: []const u8) ?Keyword {
    const eql = std.ascii.eqlIgnoreCase;
    if (eql(value, "inherit")) return .inherit;
    if (eql(value, "initial")) return .initial;
    if (eql(value, "unset")) return .unset;
    if (eql(value, "revert")) return .revert;
    return if (eql(value, "revert-layer")) .revert_layer else null;
}

const Winners = std.StringHashMap(Candidates);

/// Puts the values of the winning declarations into a style that already has what it inherits.
const Settling = struct {
    aa: std.mem.Allocator,
    result: *ComputedStyle,
    parent: ?*const ComputedStyle,
    vars: *const std.StringHashMap([]const u8),
    limits: stylesheet.Limits,
    /// What shorthands with variables stand for, by the place of their text.
    expanded: std.AutoHashMapUnmanaged([*]const u8, []const property_table.PropertyDecl) = .empty,

    fn settle(self: *Settling, prop: []const u8, candidates: *const Candidates) std.mem.Allocator.Error!void {
        var rollback: Rollback = .{ .candidates = candidates };
        var declared = candidates.winner;
        while (true) {
            const value = try self.resolved(prop, declared) orelse "unset";
            switch (keywordOf(value) orelse {
                return self.result.properties.put(self.aa, prop, try self.aa.dupe(u8, value));
            }) {
                .revert, .revert_layer => |keyword| declared = try rollback.next(self.aa, declared, keyword) orelse return self.unset(prop),
                .inherit => {
                    if (isInheritable(prop)) return;
                    const inherited = if (self.parent) |p| p.properties.get(prop) else null;
                    return self.result.properties.put(self.aa, prop, try self.aa.dupe(u8, inherited orelse return));
                },
                .initial => return self.initial(prop),
                .unset => return self.unset(prop),
            }
        }
    }

    fn unset(self: *Settling, prop: []const u8) std.mem.Allocator.Error!void {
        if (!self.result.properties.contains(prop)) return self.initial(prop);
    }

    fn initial(self: *Settling, prop: []const u8) std.mem.Allocator.Error!void {
        if (initialValue(prop)) |v| return self.result.properties.put(self.aa, prop, v);
        _ = self.result.properties.remove(prop);
    }

    /// The value without variables, or null when they leave none.
    fn resolved(self: *Settling, prop: []const u8, declared: Declared) std.mem.Allocator.Error!?[]const u8 {
        const shorthand = declared.shorthand orelse return self.withoutVars(declared.value);
        const known = try self.expanded.getOrPut(self.aa, declared.value.ptr);
        if (!known.found_existing) {
            known.value_ptr.* = &.{};
            if (try self.withoutVars(declared.value)) |value| {
                if (try property_table.expandShorthand(self.aa, shorthand, value)) |all| known.value_ptr.* = all;
            }
        }
        for (known.value_ptr.*) |*sub| {
            if (std.mem.eql(u8, sub.property, prop)) return try sub.text(self.aa);
        }
        return null;
    }

    fn withoutVars(self: *Settling, value: []const u8) std.mem.Allocator.Error!?[]const u8 {
        return variables.resolveVars(self.aa, value, self.vars, self.limits) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => null,
        };
    }
};

pub const StyleSheetSource = struct {
    sheet: *const stylesheet.StyleSheet,
    origin: Origin = .author,
};

pub fn computeElementStyle(
    allocator: std.mem.Allocator,
    elements: []const selector.Element,
    index: usize,
    sheets: []const StyleSheetSource,
    inline_style: ?[]const u8,
    parent_style: ?*const ComputedStyle,
    media_ctx: media_query.MediaContext,
    limits: stylesheet.Limits,
) !ComputedStyle {
    return computeElementStyleWithContainers(
        allocator,
        elements,
        index,
        sheets,
        inline_style,
        parent_style,
        media_ctx,
        &.{},
        limits,
    );
}

pub fn computeElementStyleWithContainers(
    allocator: std.mem.Allocator,
    elements: []const selector.Element,
    index: usize,
    sheets: []const StyleSheetSource,
    inline_style: ?[]const u8,
    parent_style: ?*const ComputedStyle,
    media_ctx: media_query.MediaContext,
    containers: []const container_query.ContainerContext,
    limits: stylesheet.Limits,
) !ComputedStyle {
    var result = ComputedStyle.init(allocator);
    errdefer result.deinit();
    result.color_scheme = media_ctx.color_scheme;
    const aa = result.arena.allocator();

    var ua_layers = try LayerTable.build(aa, sheets, .user_agent, limits.max_layers);
    var author_layers = try LayerTable.build(aa, sheets, .author, limits.max_layers);

    var winners = Winners.init(aa);
    var order_counter: u32 = 0;
    const names: selector.Names = .ofElement(elements[index]);

    for (sheets, 0..) |src, sheet_idx| {
        const layer_table: *const LayerTable = switch (src.origin) {
            .user_agent => &ua_layers,
            .author => &author_layers,
        };
        for (src.sheet.rules) |*rule| {
            if (!rule.subjects.meets(names)) continue;
            if (!rule.matchesMedia(media_ctx)) continue;
            if (!rule.matchesContainers(containers)) continue;

            var scope_root: ?usize = null;
            var scope_proximity: ?u32 = null;
            if (rule.scopes.len > 0) {
                const sm = (try matchRuleScopes(aa, rule.scopes, elements, index, limits.max_not_depth)) orelse continue;
                scope_root = sm.root_idx;
                scope_proximity = sm.proximity;
            }

            var matched_spec: ?selector.Specificity = null;
            for (rule.parsed_selectors) |parsed| {
                if (selector_match.matchesWithScope(parsed, elements, index, scope_root, selector_match.default_max_match_work)) {
                    const sp = parsed.specificity();
                    if (matched_spec == null or sp.order(matched_spec.?) == .gt) {
                        matched_spec = sp;
                    }
                }
            }

            if (matched_spec) |sp| {
                const rank = layer_table.rankOf(sheet_idx, rule.layer_path);
                for (rule.declarations) |decl| {
                    const level: CascadeLevel = switch (src.origin) {
                        .user_agent => if (decl.important) .ua_important else .ua_normal,
                        .author => if (decl.important) .author_important else .author_normal,
                    };
                    const key = CascadeKey{
                        .level = level,
                        .layer_rank = rank,
                        .specificity = sp,
                        .scope_proximity = scope_proximity,
                        .order = order_counter,
                    };
                    order_counter += 1;
                    try applyDecl(aa, &winners, decl.property, decl.value, key);
                }
            }
        }
    }

    if (inline_style) |raw_inline| {
        const decls = try declarations.parseInlineDeclarations(aa, raw_inline, limits);
        for (decls) |decl| {
            const level: CascadeLevel = if (decl.important) .inline_important else .inline_normal;
            const key = CascadeKey{ .level = level, .specificity = .{}, .order = order_counter };
            order_counter += 1;
            try applyDecl(aa, &winners, decl.property, decl.value, key);
        }
    }

    // Build raw custom property map: inherited parent values + this element's winning `--*` rules.
    var raw_custom = std.StringHashMap([]const u8).init(aa);
    if (parent_style) |ps| {
        var cp_it = ps.custom_props.iterator();
        while (cp_it.next()) |entry| {
            const k = try aa.dupe(u8, entry.key_ptr.*);
            const v = try aa.dupe(u8, entry.value_ptr.*);
            try raw_custom.put(k, v);
            try result.custom_props.put(aa, k, v);
        }
    }

    var w_it = winners.iterator();
    while (w_it.next()) |entry| {
        const prop = entry.key_ptr.*;
        if (std.mem.startsWith(u8, prop, "--")) {
            const candidates = entry.value_ptr;
            var rollback: Rollback = .{ .candidates = candidates };
            while (keywordOf(candidates.winner.value)) |keyword| {
                if (keyword != .revert and keyword != .revert_layer) break;
                candidates.winner = try rollback.next(aa, candidates.winner, keyword) orelse
                    .{ .value = "unset", .key = candidates.winner.key };
            }
            const val = candidates.winner.value;
            if (std.ascii.eqlIgnoreCase(val, "inherit") or std.ascii.eqlIgnoreCase(val, "unset")) {
                if (parent_style) |ps| {
                    if (ps.custom_props.get(prop)) |pv| {
                        const duped = try aa.dupe(u8, pv);
                        try raw_custom.put(prop, duped);
                        try result.custom_props.put(aa, prop, duped);
                        continue;
                    }
                }
                _ = raw_custom.remove(prop);
                _ = result.custom_props.remove(prop);
            } else if (std.ascii.eqlIgnoreCase(val, "initial")) {
                _ = raw_custom.remove(prop);
                _ = result.custom_props.remove(prop);
            } else {
                try raw_custom.put(prop, val);
            }
        }
    }

    // Resolve `var()` inside custom properties declared on this element at computed-value time.
    // Any cyclic or invalid custom property becomes guaranteed-invalid (removed from `result.custom_props`).
    var w_cp_it = winners.iterator();
    while (w_cp_it.next()) |entry| {
        const prop = entry.key_ptr.*;
        if (!std.mem.startsWith(u8, prop, "--")) continue;
        const val = entry.value_ptr.winner.value;
        if (std.ascii.eqlIgnoreCase(val, "inherit") or
            std.ascii.eqlIgnoreCase(val, "unset") or
            std.ascii.eqlIgnoreCase(val, "initial"))
        {
            continue;
        }
        const resolved_cp = variables.resolveCustomProp(aa, prop, val, &raw_custom, limits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                _ = result.custom_props.remove(prop);
                continue;
            },
        };
        try result.custom_props.put(aa, prop, try aa.dupe(u8, resolved_cp));
    }

    if (parent_style) |ps| {
        var p_it = ps.properties.iterator();
        while (p_it.next()) |entry| {
            const prop = entry.key_ptr.*;
            if (isInheritable(prop)) {
                try result.properties.put(aa, try aa.dupe(u8, prop), try aa.dupe(u8, entry.value_ptr.*));
            }
        }
    }

    var cp_view = std.StringHashMap([]const u8).init(aa);
    var cp_vit = result.custom_props.iterator();
    while (cp_vit.next()) |e| try cp_view.put(e.key_ptr.*, e.value_ptr.*);

    const inherited_font_size = result.properties.get("font-size");

    var settling: Settling = .{ .aa = aa, .result = &result, .parent = parent_style, .vars = &cp_view, .limits = limits };
    var r_it = winners.iterator();
    while (r_it.next()) |entry| {
        if (std.mem.startsWith(u8, entry.key_ptr.*, "--")) continue;
        try settling.settle(entry.key_ptr.*, entry.value_ptr);
    }

    try computed_values.finish(aa, &result, .{
        .parent = parent_style,
        .font_size = inherited_font_size,
        .is_root = elements[index].parent == null and std.ascii.eqlIgnoreCase(elements[index].tag, "html"),
    }, media_ctx);
    return result;
}

fn applyDecl(aa: std.mem.Allocator, winners: *Winners, property: []const u8, value: []const u8, key: CascadeKey) !void {
    const own: Declared = .{ .value = value, .key = key };
    if (std.mem.startsWith(u8, property, "--")) return addDeclared(aa, winners, try aa.dupe(u8, property), own);

    const known = property_table.find(property) orelse
        return addDeclared(aa, winners, try std.ascii.allocLowerString(aa, property), own);
    if (known.expand != null) {
        if (containsVarCall(value)) {
            for (known.longhands) |name| {
                try addDeclared(aa, winners, name, .{ .value = own.value, .key = key, .shorthand = known.name });
            }
            return;
        }
        if (try property_table.expandShorthand(aa, known.name, own.value)) |expanded| {
            for (expanded) |sub| try addDeclared(aa, winners, sub.property, .{ .value = try sub.text(aa), .key = key });
            return;
        }
    }
    return addDeclared(aa, winners, known.name, own);
}

fn containsVarCall(s: []const u8) bool {
    return std.ascii.findIgnoreCase(s, "var(") != null;
}

fn addDeclared(aa: std.mem.Allocator, winners: *Winners, prop: []const u8, declared: Declared) !void {
    const known = try winners.getOrPut(prop);
    if (known.found_existing) return known.value_ptr.add(aa, declared);
    known.value_ptr.* = .{ .winner = declared };
}

pub fn computeStylesForTree(
    allocator: std.mem.Allocator,
    elements: []const selector.Element,
    sheets: []const StyleSheetSource,
    inline_styles: []const ?[]const u8,
    media_ctx: media_query.MediaContext,
    limits: stylesheet.Limits,
) ![]ComputedStyle {
    const styles = try allocator.alloc(ComputedStyle, elements.len);
    const computed = allocator.alloc(bool, elements.len) catch |err| {
        allocator.free(styles);
        return err;
    };
    defer allocator.free(computed);
    @memset(computed, false);

    var initialized: usize = 0;
    errdefer {
        for (styles[0..elements.len], 0..) |*s, idx| {
            if (computed[idx]) s.deinit();
        }
        allocator.free(styles);
    }

    var pass: usize = 0;
    while (initialized < elements.len and pass <= elements.len) : (pass += 1) {
        var progressed = false;
        for (elements, 0..) |elem, idx| {
            if (computed[idx]) continue;
            const parent_ptr: ?*const ComputedStyle = blk: {
                if (elem.parent) |p| {
                    if (p < elements.len) {
                        if (!computed[p]) continue;
                        break :blk &styles[p];
                    }
                }
                break :blk null;
            };
            const inl: ?[]const u8 = if (idx < inline_styles.len) inline_styles[idx] else null;
            styles[idx] = try computeElementStyle(allocator, elements, idx, sheets, inl, parent_ptr, media_ctx, limits);
            computed[idx] = true;
            initialized += 1;
            progressed = true;
        }
        if (!progressed) {
            for (elements, 0..) |_, idx| {
                if (computed[idx]) continue;
                const inl: ?[]const u8 = if (idx < inline_styles.len) inline_styles[idx] else null;
                styles[idx] = try computeElementStyle(allocator, elements, idx, sheets, inl, null, media_ctx, limits);
                computed[idx] = true;
                initialized += 1;
            }
        }
    }

    return styles;
}
