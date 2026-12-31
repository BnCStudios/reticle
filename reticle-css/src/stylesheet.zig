const std = @import("std");
const media_query = @import("media_query.zig");
const container_query = @import("container_query.zig");
const animation = @import("animation.zig");
const selector = @import("selector.zig");
const Registration = @import("registered_property.zig").Registration;

const MediaQuery = media_query.MediaQuery;
const ContainerQuery = container_query.ContainerQuery;
const MediaContext = media_query.MediaContext;
const ContainerContext = container_query.ContainerContext;

pub const Limits = struct {
    max_input_bytes: usize = 4 << 20,
    max_tokens: usize = 4 << 20,
    max_rules: usize = 65_536,
    /// In all rules together.
    max_selectors: usize = 262_144,
    max_selectors_per_rule: usize = 4_096,
    max_declarations_per_rule: usize = 8_192,
    max_media_depth: u8 = 16,
    max_container_depth: u8 = 4,
    max_scope_depth: u8 = 4,
    max_nesting_depth: u8 = 8,
    max_layers: usize = 256,
    max_layer_depth: u8 = 8,
    max_keyframes: usize = 256,
    max_registrations: usize = 4_096,
    max_keyframe_stops: usize = 128,
    max_not_depth: u8 = 4,
    max_var_depth: u8 = 16,
    max_var_bytes: usize = 4_096,
};

pub const Declaration = struct {
    property: []const u8,
    value: []const u8,
    important: bool = false,
};

/// A declaration of one longhand.
pub const Setting = struct {
    /// In lower case, unless it is a custom property.
    property: []const u8,
    value: []const u8,
    important: bool,
    has_var: bool,
    /// The shorthand that `value` belongs to when only its variables tell what the longhand gets.
    shorthand: ?[]const u8 = null,
    /// `property` names a side by the direction of the text.
    is_logical: bool = false,
};

pub const ScopeRule = struct {
    /// What a scope begins at. The root of the document when nothing says it.
    roots: ?[]const selector.ComplexSelector = null,
    /// What is no longer in it, with all below that.
    limits: []const selector.ComplexSelector = &.{},
};

pub const Rule = struct {
    selectors: []const []const u8,
    /// The `selectors` that parse, for matching.
    parsed_selectors: []const selector.ComplexSelector,
    declarations: []const Declaration,
    /// The same as the cascade uses them.
    settings: []const Setting,
    media_queries: []const MediaQuery,
    container_queries: []const ContainerQuery = &.{},
    scopes: []const ScopeRule = &.{},
    layer_path: []const []const u8 = &.{},
    order: u32,

    pub fn matchesMedia(self: Rule, ctx: MediaContext) bool {
        for (self.media_queries) |mq| {
            if (!mq.matches(ctx)) return false;
        }
        return true;
    }

    pub fn matchesContainers(self: Rule, containers: []const ContainerContext) bool {
        for (self.container_queries) |cq| {
            if (!cq.matchesNearest(containers)) return false;
        }
        return true;
    }
};

pub const StyleSheet = struct {
    rules: []Rule,
    layer_declarations: []const []const []const u8 = &.{},
    has_layers: bool,
    keyframes: []animation.KeyframeRule = &.{},
    registrations: []const Registration = &.{},
    arena: std.heap.ArenaAllocator,

    pub fn deinit(self: *StyleSheet) void {
        self.arena.deinit();
    }

    pub fn findKeyframes(self: *const StyleSheet, name: []const u8, media_ctx: MediaContext) ?animation.KeyframeRule {
        var found: ?animation.KeyframeRule = null;
        for (self.keyframes) |kf| {
            if (std.mem.eql(u8, kf.name, name) and kf.matchesMedia(media_ctx)) {
                found = kf;
            }
        }
        return found;
    }
};

pub const ParseError = error{
    InputTooLarge,
    TokenLimitExceeded,
    RuleLimitExceeded,
    OutOfMemory,
};
