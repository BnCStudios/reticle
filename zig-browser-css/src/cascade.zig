const std = @import("std");
const selector = @import("selector.zig");
const stylesheet = @import("stylesheet.zig");
const computed_style = @import("computed_style.zig");
const media_query = @import("media_query.zig");
const container_query = @import("container_query.zig");
const cascade_layers = @import("cascade_layers.zig");
const cascade_scope = @import("cascade_scope.zig");
const selector_parser = @import("selector_parser.zig");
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

const WinningDecl = struct {
    value: []const u8,
    key: CascadeKey,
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

    var winners = std.StringHashMap(WinningDecl).init(aa);
    var order_counter: u32 = 0;

    for (sheets, 0..) |src, sheet_idx| {
        const layer_table: *const LayerTable = switch (src.origin) {
            .user_agent => &ua_layers,
            .author => &author_layers,
        };
        for (src.sheet.rules) |rule| {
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
            for (rule.selectors) |sel_str| {
                const parsed = selector_parser.parseSelector(aa, sel_str, limits.max_not_depth) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => continue,
                };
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
        const val = entry.value_ptr.value;
        if (std.mem.startsWith(u8, prop, "--")) {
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
        const val = entry.value_ptr.value;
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
        try result.custom_props.put(aa, prop, resolved_cp);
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

    var r_it = winners.iterator();
    while (r_it.next()) |entry| {
        const prop = entry.key_ptr.*;
        if (std.mem.startsWith(u8, prop, "--")) continue;
        const raw_val = entry.value_ptr.value;

        if (std.ascii.eqlIgnoreCase(raw_val, "inherit")) {
            if (parent_style) |ps| {
                if (ps.properties.get(prop)) |pv| {
                    try result.properties.put(aa, prop, try aa.dupe(u8, pv));
                }
            }
            continue;
        }
        if (std.ascii.eqlIgnoreCase(raw_val, "initial")) {
            if (initialValue(prop)) |iv| {
                try result.properties.put(aa, prop, iv);
            } else {
                _ = result.properties.remove(prop);
            }
            continue;
        }
        if (std.ascii.eqlIgnoreCase(raw_val, "unset")) {
            if (isInheritable(prop)) {
                if (parent_style) |ps| {
                    if (ps.properties.get(prop)) |pv| {
                        try result.properties.put(aa, prop, try aa.dupe(u8, pv));
                        continue;
                    }
                }
            }
            if (initialValue(prop)) |iv| {
                try result.properties.put(aa, prop, iv);
            } else {
                _ = result.properties.remove(prop);
            }
            continue;
        }

        const resolved = variables.resolveVars(aa, raw_val, &cp_view, limits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                // Invalid at computed-value time: acts as `unset`.
                if (isInheritable(prop)) {
                    if (parent_style) |ps| {
                        if (ps.properties.get(prop) != null) continue;
                    }
                }
                if (initialValue(prop)) |iv| {
                    try result.properties.put(aa, prop, iv);
                } else {
                    _ = result.properties.remove(prop);
                }
                continue;
            },
        };

        if (containsVarCall(raw_val)) {
            if (try property_table.expandShorthand(aa, prop, resolved)) |expanded| {
                for (expanded) |sub| {
                    const sub_name = try std.ascii.allocLowerString(aa, sub.property);
                    if (winners.get(sub_name)) |existing_sub| {
                        if (!entry.value_ptr.key.winsOver(existing_sub.key)) continue;
                    }
                    try result.properties.put(aa, sub_name, sub.value);
                }
                continue;
            }
        }
        try result.properties.put(aa, prop, resolved);
    }

    return result;
}

fn applyDecl(
    aa: std.mem.Allocator,
    winners: *std.StringHashMap(WinningDecl),
    property: []const u8,
    value: []const u8,
    key: CascadeKey,
) !void {
    if (std.mem.startsWith(u8, property, "--")) {
        try setWinner(aa, winners, property, value, key);
        return;
    }

    const lower_prop = try std.ascii.allocLowerString(aa, property);
    if (!containsVarCall(value)) {
        if (try property_table.expandShorthand(aa, lower_prop, value)) |expanded| {
            for (expanded) |sub| {
                const sub_name = try std.ascii.allocLowerString(aa, sub.property);
                try setWinner(aa, winners, sub_name, sub.value, key);
            }
            return;
        }
    }

    try setWinner(aa, winners, lower_prop, value, key);
}

fn containsVarCall(s: []const u8) bool {
    if (s.len < 4) return false;
    var i: usize = 0;
    while (i + 4 <= s.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(s[i .. i + 4], "var(")) return true;
    }
    return false;
}

fn setWinner(
    aa: std.mem.Allocator,
    winners: *std.StringHashMap(WinningDecl),
    prop: []const u8,
    value: []const u8,
    key: CascadeKey,
) !void {
    if (winners.getPtr(prop)) |existing| {
        if (key.winsOver(existing.key)) {
            existing.value = try aa.dupe(u8, value);
            existing.key = key;
        }
    } else {
        try winners.put(try aa.dupe(u8, prop), .{
            .value = try aa.dupe(u8, value),
            .key = key,
        });
    }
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
