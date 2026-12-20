const std = @import("std");
const parser = @import("parser.zig");
const selector = @import("selector.zig");
const values = @import("values.zig");
const animation = @import("animation.zig");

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

pub const ComputedStyle = struct {
    properties: std.StringHashMapUnmanaged([]const u8),
    custom_props: std.StringHashMapUnmanaged([]const u8),
    color_scheme: parser.ColorScheme = .light,
    arena: std.heap.ArenaAllocator,

    pub fn init(allocator: std.mem.Allocator) ComputedStyle {
        return .{
            .properties = .empty,
            .custom_props = .empty,
            .arena = std.heap.ArenaAllocator.init(allocator),
        };
    }

    pub fn deinit(self: *ComputedStyle) void {
        self.arena.deinit();
    }

    pub fn get(self: *const ComputedStyle, name: []const u8) ?[]const u8 {
        if (std.mem.startsWith(u8, name, "--")) return self.custom_props.get(name);
        return self.properties.get(name);
    }

    pub fn getCustomProp(self: *const ComputedStyle, name: []const u8) ?[]const u8 {
        return self.custom_props.get(name);
    }

    pub fn getColor(self: *const ComputedStyle, name: []const u8) ?values.ColorValue {
        const val = self.get(name) orelse return null;
        return values.parseColorWithScheme(val, self.color_scheme);
    }

    pub fn getColorForScheme(self: *const ComputedStyle, name: []const u8, scheme: parser.ColorScheme) ?values.ColorValue {
        const val = self.get(name) orelse return null;
        return values.parseColorWithScheme(val, scheme);
    }

    pub fn getLengthPx(self: *const ComputedStyle, name: []const u8, ctx: values.LengthContext) ?f32 {
        const val = self.get(name) orelse return null;
        const len = values.parseLength(val) orelse return null;
        return len.toPx(ctx);
    }

    pub fn getAnimations(self: *const ComputedStyle, allocator: std.mem.Allocator) ![]animation.AnimationDescriptor {
        return animation.resolveAnimations(allocator, getStylePropThunk, self);
    }

    pub fn getTransitions(self: *const ComputedStyle, allocator: std.mem.Allocator) ![]animation.TransitionDescriptor {
        return animation.resolveTransitions(allocator, getStylePropThunk, self);
    }

    fn getStylePropThunk(ctx: *const anyopaque, name: []const u8) ?[]const u8 {
        const self: *const ComputedStyle = @ptrCast(@alignCast(ctx));
        return self.get(name);
    }
};

pub fn isInheritable(property: []const u8) bool {
    if (std.mem.startsWith(u8, property, "--")) return true;
    const list = [_][]const u8{
        "color",
        "font-size",
        "line-height",
        "text-align",
        "visibility",
        "font-family",
        "font-weight",
        "font-style",
    };
    for (list) |p| {
        if (std.ascii.eqlIgnoreCase(property, p)) return true;
    }
    return false;
}

pub fn initialValue(property: []const u8) ?[]const u8 {
    if (std.ascii.eqlIgnoreCase(property, "color")) return "black";
    if (std.ascii.eqlIgnoreCase(property, "font-size")) return "16px";
    if (std.ascii.eqlIgnoreCase(property, "line-height")) return "normal";
    if (std.ascii.eqlIgnoreCase(property, "text-align")) return "start";
    if (std.ascii.eqlIgnoreCase(property, "visibility")) return "visible";
    if (std.ascii.eqlIgnoreCase(property, "font-family")) return "sans-serif";
    if (std.ascii.eqlIgnoreCase(property, "font-weight")) return "normal";
    if (std.ascii.eqlIgnoreCase(property, "font-style")) return "normal";
    return null;
}

pub const StyleSheetSource = struct {
    sheet: *const parser.StyleSheet,
    origin: Origin = .author,
};

pub fn computeElementStyle(
    allocator: std.mem.Allocator,
    elements: []const selector.Element,
    index: usize,
    sheets: []const StyleSheetSource,
    inline_style: ?[]const u8,
    parent_style: ?*const ComputedStyle,
    media_ctx: parser.MediaContext,
    limits: parser.Limits,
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
    media_ctx: parser.MediaContext,
    containers: []const parser.ContainerContext,
    limits: parser.Limits,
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
                const parsed = selector.parseSelector(aa, sel_str, limits.max_not_depth) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => continue,
                };
                if (selector.matchesWithScope(parsed, elements, index, scope_root, selector.default_max_match_work)) {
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
        const decls = try parser.parseInlineDeclarations(aa, raw_inline, limits);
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
        const resolved_cp = values.resolveCustomProp(aa, prop, val, &raw_custom, limits) catch |err| switch (err) {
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

        const resolved = values.resolveVars(aa, raw_val, &cp_view, limits) catch |err| switch (err) {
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
            if (try values.expandShorthand(aa, prop, resolved)) |expanded| {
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
        if (try values.expandShorthand(aa, lower_prop, value)) |expanded| {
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
    media_ctx: parser.MediaContext,
    limits: parser.Limits,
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

const LayerNode = struct {
    name: []const u8,
    sheet_scope: ?usize,
    children: std.ArrayList(u32) = .empty,
    rank: u32 = 0,
};

const LayerTable = struct {
    nodes: std.ArrayList(LayerNode) = .empty,

    fn build(
        aa: std.mem.Allocator,
        sheets: []const StyleSheetSource,
        origin: Origin,
        max_layers: usize,
    ) !LayerTable {
        var tbl = LayerTable{};
        // Node 0 is the virtual root.
        try tbl.nodes.append(aa, .{ .name = "", .sheet_scope = null });

        for (sheets, 0..) |src, sheet_idx| {
            if (src.origin != origin) continue;
            for (src.sheet.layer_declarations) |path| {
                try tbl.registerPath(aa, sheet_idx, path, max_layers);
            }
            for (src.sheet.rules) |rule| {
                if (rule.layer_path.len > 0) {
                    try tbl.registerPath(aa, sheet_idx, rule.layer_path, max_layers);
                }
            }
        }

        // Assign post-order DFS ranks: sublayers rank BEFORE their parent layer,
        // and earlier sibling layers rank BEFORE later sibling layers.
        var next_rank: u32 = 0;
        tbl.assignPostOrder(0, &next_rank, 0);
        return tbl;
    }

    fn registerPath(
        self: *LayerTable,
        aa: std.mem.Allocator,
        sheet_idx: usize,
        path: []const []const u8,
        max_layers: usize,
    ) !void {
        var cur: u32 = 0;
        for (path) |seg| {
            const scope: ?usize = if (std.mem.startsWith(u8, seg, "__anon_")) sheet_idx else null;
            if (self.findChild(cur, seg, scope)) |child_idx| {
                cur = child_idx;
            } else {
                if (self.nodes.items.len > max_layers) return;
                const new_idx: u32 = @intCast(self.nodes.items.len);
                try self.nodes.append(aa, .{ .name = seg, .sheet_scope = scope });
                try self.nodes.items[cur].children.append(aa, new_idx);
                cur = new_idx;
            }
        }
    }

    fn findChild(self: *const LayerTable, parent_idx: u32, name: []const u8, scope: ?usize) ?u32 {
        for (self.nodes.items[parent_idx].children.items) |child_idx| {
            const node = self.nodes.items[child_idx];
            if (node.sheet_scope == scope and std.mem.eql(u8, node.name, name)) {
                return child_idx;
            }
        }
        return null;
    }

    fn assignPostOrder(self: *LayerTable, node_idx: u32, next_rank: *u32, depth: u8) void {
        if (depth >= 32) return;
        for (self.nodes.items[node_idx].children.items) |child_idx| {
            self.assignPostOrder(child_idx, next_rank, depth + 1);
        }
        if (node_idx != 0) {
            self.nodes.items[node_idx].rank = next_rank.*;
            next_rank.* += 1;
        }
    }

    fn rankOf(self: *const LayerTable, sheet_idx: usize, path: []const []const u8) ?u32 {
        if (path.len == 0) return null;
        var cur: u32 = 0;
        for (path) |seg| {
            const scope: ?usize = if (std.mem.startsWith(u8, seg, "__anon_")) sheet_idx else null;
            cur = self.findChild(cur, seg, scope) orelse return null;
        }
        return self.nodes.items[cur].rank;
    }
};

const ScopeMatch = struct {
    root_idx: ?usize,
    proximity: u32,
};

fn matchRuleScopes(
    aa: std.mem.Allocator,
    scopes: []const parser.ScopeRule,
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
    scope: parser.ScopeRule,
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
        const parsed = selector.parseSelector(aa, sel_str, max_not_depth) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        if (selector.matchesWithScope(parsed, elements, elem_idx, scope_root, selector.default_max_match_work)) {
            return true;
        }
    }
    return false;
}
