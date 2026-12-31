const std = @import("std");
const selector = @import("selector.zig");
const stylesheet = @import("stylesheet.zig");
const computed_style = @import("computed_style.zig");
const computed_math = @import("computed_math.zig");
const computed_values = @import("computed_values.zig");
const current_color = @import("current_color.zig");
const custom_properties = @import("custom_properties.zig");
const media_query = @import("media_query.zig");
const container_query = @import("container_query.zig");
const rule_index = @import("rule_index.zig");
const attribute_hints = @import("attribute_hints.zig");
const declarations = @import("declarations.zig");
const variables = @import("variables.zig");
const property_table = @import("property_table.zig");
const logical = @import("logical.zig");
const specified = @import("specified/specified.zig");

const ComputedStyle = computed_style.ComputedStyle;
const Setting = stylesheet.Setting;
const isInheritable = property_table.isInheritable;
const initialValue = property_table.initialValue;

pub const Cascade = rule_index.Cascade;
pub const Match = rule_index.Match;
pub const StyleSet = @import("style_set.zig").StyleSet;

pub const Origin = enum(u8) {
    user_agent = 0,
    author = 1,
};

pub const CascadeLevel = enum(u8) {
    ua_normal = 0,
    attribute = 1,
    /// What the shadow tree of an element says about it. The tree around the element knows better,
    /// but for what is important.
    host_normal = 2,
    author_normal = 3,
    inline_normal = 4,
    author_important = 5,
    inline_important = 6,
    host_important = 7,
    ua_important = 8,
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
            const is_important = (self.level == .author_important or self.level == .host_important or self.level == .ua_important);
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

/// The browser's sheet, what attributes say, the layers and rules of the element's shadow tree, then the layers of the author in their order, the rest of the author's
/// rules and the inline style. `revert-layer` goes down these steps.
fn stepOf(key: CascadeKey) u64 {
    return switch (key.level) {
        .ua_normal, .ua_important => 0,
        .attribute => 1,
        .host_normal, .host_important => 2 + if (key.layer_rank) |rank| @as(u64, rank) else std.math.maxInt(u32),
        .author_normal, .author_important => if (key.layer_rank) |rank| (1 << 33) + @as(u64, rank) else std.math.maxInt(u64) - 1,
        .inline_normal, .inline_important => std.math.maxInt(u64),
    };
}

pub const Declared = struct {
    setting: *const Setting,
    key: CascadeKey,

    pub fn text(self: Declared) []const u8 {
        return self.setting.value;
    }
};

/// The declarations that apply to one element, in no useful order.
const Declarations = struct {
    cascade: *const Cascade,
    matches: []const Match,
    /// Those of the shadow tree, which come after `matches`.
    host: ?HostRules = null,
    of_host: bool = false,
    attribute_settings: []const Setting,
    inline_settings: []const Setting,
    match: usize = 0,
    attributes_left: bool = true,
    at: usize = 0,

    fn next(self: *Declarations) ?Declared {
        while (true) : (self.match += 1) {
            if (self.match == self.matches.len) {
                const host = self.host orelse break;
                self.host = null;
                self.of_host = true;
                self.cascade = host.cascade;
                self.matches = host.matches;
                self.match = 0;
                if (host.matches.len == 0) break;
            }
            const m = self.matches[self.match];
            const found = &self.cascade.selectors[m.selector];
            const ref = &self.cascade.rules[found.rule];
            if (self.at == ref.rule.settings.len) {
                self.at = 0;
                continue;
            }
            defer self.at += 1;
            const setting = &ref.rule.settings[self.at];
            return .{ .setting = setting, .key = .{
                .level = switch (ref.origin) {
                    .user_agent => if (setting.important) .ua_important else .ua_normal,
                    .author => if (self.of_host)
                        (if (setting.important) .host_important else .host_normal)
                    else
                        (if (setting.important) .author_important else .author_normal),
                },
                .layer_rank = ref.layer_rank,
                .specificity = found.specificity,
                .scope_proximity = m.scope_proximity,
                .order = ref.first_order +| @as(u32, @intCast(self.at)),
            } };
        }
        if (self.attributes_left) {
            if (self.at < self.attribute_settings.len) {
                defer self.at += 1;
                return .{ .setting = &self.attribute_settings[self.at], .key = .{ .level = .attribute, .order = @intCast(self.at) } };
            }
            self.attributes_left = false;
            self.at = 0;
        }
        if (self.at == self.inline_settings.len) return null;
        defer self.at += 1;
        const setting = &self.inline_settings[self.at];
        return .{ .setting = setting, .key = .{
            .level = if (setting.important) .inline_important else .inline_normal,
            .order = self.cascade.next_order +| @as(u32, @intCast(self.at)),
        } };
    }
};

/// Finds what `revert` and `revert-layer` go back to. Few styles need that, so the declarations
/// that did not win are collected when the first one does.
pub const Rollback = struct {
    a: std.mem.Allocator,
    declarations: Declarations,
    /// By property, the strongest declaration first.
    ordered: ?std.StringHashMapUnmanaged(std.ArrayList(Declared)) = null,
    flow: logical.Flow = .{},

    pub fn before(self: *Rollback, from: Declared, keyword: Keyword) std.mem.Allocator.Error!?Declared {
        const limit: u64 = if (keyword == .revert) @min(1, stepOf(from.key)) else stepOf(from.key);
        if (self.ordered == null) try self.collect();
        const all = self.ordered.?.get(physicalName(from.setting, self.flow)) orelse return null;
        // The ones as strong as `from` or stronger can not be below it.
        const start = std.sort.partitionPoint(Declared, all.items, from, struct {
            fn above(than: Declared, d: Declared) bool {
                return !than.key.winsOver(d.key);
            }
        }.above);
        for (all.items[start..]) |d| if (stepOf(d.key) < limit) return d;
        return null;
    }

    fn collect(self: *Rollback) std.mem.Allocator.Error!void {
        var ordered: std.StringHashMapUnmanaged(std.ArrayList(Declared)) = .empty;
        var declarations_left = self.declarations;
        while (declarations_left.next()) |d| {
            const known = try ordered.getOrPutValue(self.a, physicalName(d.setting, self.flow), .empty);
            try known.value_ptr.append(self.a, d);
        }
        var lists = ordered.valueIterator();
        while (lists.next()) |list| std.mem.sort(Declared, list.items, {}, struct {
            fn before(_: void, x: Declared, y: Declared) bool {
                return !y.key.winsOver(x.key);
            }
        }.before);
        self.ordered = ordered;
    }
};

fn physicalName(setting: *const Setting, flow: logical.Flow) []const u8 {
    if (!setting.is_logical) return setting.property;
    return logical.find(setting.property).?.in(flow);
}

pub const unset_setting: Setting = .{ .property = "", .value = "unset", .important = false, .has_var = false };

const Keyword = enum { inherit, initial, unset, revert, revert_layer };

pub fn keywordOf(value: []const u8) ?Keyword {
    const eql = std.ascii.eqlIgnoreCase;
    if (eql(value, "inherit")) return .inherit;
    if (eql(value, "initial")) return .initial;
    if (eql(value, "unset")) return .unset;
    if (eql(value, "revert")) return .revert;
    return if (eql(value, "revert-layer")) .revert_layer else null;
}

/// Puts the values of the winning declarations into a style that already has what it inherits.
pub const Settling = struct {
    aa: std.mem.Allocator,
    /// For what is not needed after the style is done.
    scratch: std.mem.Allocator,
    rollback: *Rollback,
    result: *ComputedStyle,
    parent: ?*const ComputedStyle,
    vars: *const std.StringHashMap([]const u8),
    limits: stylesheet.Limits,
    /// What shorthands with variables stand for, by the place of their text.
    expanded: std.AutoHashMapUnmanaged([*]const u8, []const property_table.PropertyDecl) = .empty,
    /// The properties whose values may have math functions.
    functions: std.ArrayList([]const u8) = .empty,
    /// Those that may have `currentcolor` inside another colour.
    of_current_color: std.ArrayList([]const u8) = .empty,
    /// The colour of the parent, when that of this element is made from it.
    color_of_parent: ?[]const u8 = null,

    /// Takes what is inherited without a declaration.
    fn inheritAll(self: *Settling) std.mem.Allocator.Error!void {
        const parent = self.parent orelse return;
        var each = parent.properties.keyIterator();
        while (each.next()) |name| {
            if (!isInheritable(name.*)) continue;
            const own_name = try keepName(self.aa, name.*);
            try self.inheritFrom(parent, own_name);
        }
    }

    fn inheritFrom(self: *Settling, parent: *const ComputedStyle, prop: []const u8) std.mem.Allocator.Error!void {
        const unmixed = parent.unmixed.get(prop);
        if (unmixed != null) try self.of_current_color.append(self.scratch, prop);
        const value = unmixed orelse parent.properties.get(prop) orelse return;
        try self.result.properties.put(self.aa, prop, try self.aa.dupe(u8, value));
    }

    pub fn settle(self: *Settling, prop: []const u8, winner: Declared) std.mem.Allocator.Error!void {
        var declared = winner;
        while (true) {
            const value = try self.resolved(declared) orelse "unset";
            switch (keywordOf(value) orelse {
                if (computed_math.mayApply(value)) try self.functions.append(self.scratch, prop);
                if (current_color.mayBeIn(value)) {
                    // The colour of the text is not known before all is settled.
                    if (std.mem.eql(u8, prop, "color")) {
                        self.color_of_parent = self.result.getOrInitial(prop);
                    } else try self.of_current_color.append(self.scratch, prop);
                } else if (std.mem.eql(u8, prop, "color") and std.ascii.eqlIgnoreCase(value, "currentcolor")) return;
                return self.result.properties.put(self.aa, prop, try self.aa.dupe(u8, value));
            }) {
                .revert, .revert_layer => |keyword| declared = try self.rollback.before(declared, keyword) orelse return self.unset(prop),
                .inherit => {
                    if (isInheritable(prop)) return;
                    return self.inheritFrom(self.parent orelse return, prop);
                },
                .initial => return self.initial(prop),
                .unset => return self.unset(prop),
            }
        }
    }

    /// Puts the colour of the text where `currentcolor` is an argument, once the values have no other functions.
    fn finishColors(self: *Settling) std.mem.Allocator.Error!void {
        const properties = &self.result.properties;
        if (self.color_of_parent) |inherited| {
            // Here it is that of the parent.
            const mixed = try current_color.replaced(self.scratch, self.result.getOrInitial("color"), inherited);
            const own = if (mixed) |text| try current_color.computed(self.aa, text) else null;
            try properties.put(self.aa, "color", own orelse inherited);
        }
        if (self.of_current_color.items.len == 0) return;
        const written = self.result.getOrInitial("color");
        // A function would be in each of them.
        const color = if (std.mem.findScalar(u8, written, '(') == null) written else try current_color.computed(self.scratch, written) orelse written;
        for (self.of_current_color.items) |prop| {
            const value = properties.get(prop) orelse continue;
            const new = try current_color.replaced(self.scratch, value, color) orelse {
                try self.initial(prop);
                continue;
            };
            if (std.mem.eql(u8, new, value)) continue;
            try self.result.unmixed.put(self.aa, prop, value);
            try properties.put(self.aa, prop, try self.aa.dupe(u8, new));
        }
    }

    fn unset(self: *Settling, prop: []const u8) std.mem.Allocator.Error!void {
        if (!self.result.properties.contains(prop)) return self.initial(prop);
    }

    fn initial(self: *Settling, prop: []const u8) std.mem.Allocator.Error!void {
        if (initialValue(prop)) |v| return self.result.properties.put(self.aa, prop, v);
        _ = self.result.properties.remove(prop);
    }

    /// The value without variables, or null when they leave none that is valid.
    fn resolved(self: *Settling, declared: Declared) std.mem.Allocator.Error!?[]const u8 {
        const setting = declared.setting;
        if (!setting.has_var) return setting.value;
        const shorthand = setting.shorthand orelse return self.validWithoutVars(setting.property, setting.value);
        if (std.mem.eql(u8, shorthand, "all")) {
            const value = try self.withoutVars(setting.value) orelse return null;
            return if (keywordOf(value) != null) value else null;
        }
        const known = try self.expanded.getOrPut(self.scratch, setting.value.ptr);
        if (!known.found_existing) {
            known.value_ptr.* = &.{};
            if (try self.validWithoutVars(shorthand, setting.value)) |value| {
                if (try declarations.longhandsOf(self.scratch, property_table.find(shorthand).?, value)) |all| known.value_ptr.* = all;
            }
        }
        for (known.value_ptr.*) |*sub| {
            if (std.mem.eql(u8, sub.property, setting.property)) return try sub.text(self.scratch);
        }
        return null;
    }

    fn validWithoutVars(self: *Settling, property: []const u8, raw: []const u8) std.mem.Allocator.Error!?[]const u8 {
        const value = try self.withoutVars(raw) orelse return null;
        return if (try specified.accepts(self.scratch, property, value)) value else null;
    }

    fn withoutVars(self: *Settling, value: []const u8) std.mem.Allocator.Error!?[]const u8 {
        return variables.resolveVars(self.scratch, value, self.vars, self.limits) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => null,
        };
    }
};

pub const StyleSheetSource = struct {
    sheet: *const stylesheet.StyleSheet,
    origin: Origin = .author,
};

/// The style of one element. Callers with many elements keep a `Cascade` or a `StyleSet`.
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
    var cascade = try Cascade.init(allocator, sheets, media_ctx, limits);
    defer cascade.deinit();
    var found: std.ArrayList(Match) = .empty;
    defer found.deinit(allocator);
    try cascade.match(allocator, &found, elements, index, null, null, containers);
    var hints: std.ArrayList(u8) = .empty;
    defer hints.deinit(allocator);
    try attribute_hints.write(allocator, &hints, elements, index);
    return computeStyle(allocator, &cascade, found.items, .{ .text = inline_style, .hints = hints.items }, parent_style, .of(elements, index));
}

/// What `Cascade.matchHost` found in the style sheets of an element's own shadow tree.
pub const HostRules = struct {
    cascade: *const Cascade,
    matches: []const Match,
};

/// The declarations that an element has on its own.
pub const Own = struct {
    /// Its style attribute. One that is too large counts as none.
    text: ?[]const u8 = null,
    /// Those of `attribute_hints`.
    hints: []const u8 = "",
    host: ?HostRules = null,
};

pub const Role = computed_values.Role;
pub const isRoot = computed_values.isRoot;

/// The style of an element that `matches` apply to. It keeps nothing of the style sheets, `own` or
/// the parent.
pub fn computeStyle(
    allocator: std.mem.Allocator,
    cascade: *const Cascade,
    matches: []const Match,
    own: Own,
    parent_style: ?*const ComputedStyle,
    role: Role,
) std.mem.Allocator.Error!ComputedStyle {
    const media_ctx = cascade.media;
    const limits = cascade.limits;
    var result = ComputedStyle.init(allocator);
    errdefer result.deinit();
    result.color_scheme = media_ctx.color_scheme;
    const aa = result.arena.allocator();

    var scratch = std.heap.ArenaAllocator.init(allocator);
    defer scratch.deinit();
    const sa = scratch.allocator();

    const inline_settings: []const Setting = if (own.text) |text| (if (text.len <= limits.max_input_bytes)
        try declarations.settingsOf(sa, try declarations.parseDeclarations(sa, text, limits.max_declarations_per_rule), null)
    else
        &.{}) else &.{};
    const attribute_settings: []const Setting = if (own.hints.len == 0) &.{} else try declarations.settingsOf(sa, try declarations.parseDeclarations(sa, own.hints, limits.max_declarations_per_rule), null);
    const all: Declarations = .{ .cascade = cascade, .matches = matches, .host = own.host, .attribute_settings = attribute_settings, .inline_settings = inline_settings };
    var rollback: Rollback = .{ .a = sa, .declarations = all };
    var winners: std.StringHashMapUnmanaged(Declared) = .empty;
    var some_logical = false;
    var left = all;
    while (left.next()) |declared| {
        some_logical = some_logical or declared.setting.is_logical;
        const known = try winners.getOrPut(sa, declared.setting.property);
        if (!known.found_existing or declared.key.winsOver(known.value_ptr.key)) known.value_ptr.* = declared;
    }

    var custom: custom_properties.Resolver = .{
        .aa = aa,
        .sa = sa,
        .result = &result,
        .parent = parent_style,
        .cascade = cascade,
        .winners = &winners,
        .rollback = &rollback,
        .values = .init(sa),
    };
    try custom.settle();

    var settling: Settling = .{
        .aa = aa,
        .scratch = sa,
        .rollback = &rollback,
        .result = &result,
        .parent = parent_style,
        .vars = &custom.values,
        .limits = limits,
    };
    try settling.inheritAll();
    const inherited_font_size = result.properties.get("font-size");
    if (some_logical) {
        for ([_][]const u8{ "direction", "writing-mode" }) |name| {
            if (winners.fetchRemove(name)) |found| try settling.settle(try keepName(aa, name), found.value);
        }
        rollback.flow = .of(&result);
        try makePhysical(sa, &winners, rollback.flow);
    }
    var r_it = winners.iterator();
    while (r_it.next()) |entry| {
        if (std.mem.startsWith(u8, entry.key_ptr.*, "--")) continue;
        try settling.settle(try keepName(aa, entry.key_ptr.*), entry.value_ptr.*);
    }

    try computed_values.finish(aa, &result, .{
        .parent = parent_style,
        .font_size = inherited_font_size,
        .role = role,
    }, .{ .scratch = sa, .names = settling.functions.items }, media_ctx);
    try settling.finishColors();
    return result;
}

/// Puts what won for each logical property up against what won for the physical one that it is in
/// this flow.
fn makePhysical(sa: std.mem.Allocator, winners: *std.StringHashMapUnmanaged(Declared), flow: logical.Flow) std.mem.Allocator.Error!void {
    for (&logical.all) |*longhand| {
        const declared = (winners.fetchRemove(longhand.name) orelse continue).value;
        const known = try winners.getOrPut(sa, longhand.in(flow));
        if (!known.found_existing or declared.key.winsOver(known.value_ptr.key)) known.value_ptr.* = declared;
    }
}

/// A name of a property that does not need the style sheet it came from.
fn keepName(aa: std.mem.Allocator, name: []const u8) std.mem.Allocator.Error![]const u8 {
    return if (property_table.find(name)) |p| p.name else aa.dupe(u8, name);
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
