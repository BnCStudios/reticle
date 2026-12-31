const std = @import("std");
const media_query = @import("media_query.zig");
const color = @import("color.zig");
const length_value = @import("length_value.zig");
const animation = @import("animation.zig");
const property_table = @import("property_table.zig");

pub const ComputedStyle = struct {
    properties: std.StringHashMapUnmanaged([]const u8),
    custom_props: std.StringHashMapUnmanaged([]const u8),
    /// The values in `properties` that `currentcolor` is part of, as they were before the colour of this element came
    /// into them. Who inherits one has another colour.
    unmixed: std.StringHashMapUnmanaged([]const u8) = .empty,
    color_scheme: media_query.ColorScheme = .light,
    /// Pixels of `1em` and `1rem`.
    font_size: f32 = 16,
    root_font_size: f32 = 16,
    /// Pixels of `1lh` and `1rlh`.
    line_height: f32 = 19.2,
    root_line_height: f32 = 19.2,
    /// The size of the nearest container for what is in this element, as far as its style says it.
    container_width: ?f32 = null,
    container_height: ?f32 = null,
    /// The font size does not go back to the default one, so it does not follow the font family.
    fixed_font_size: bool = false,
    monospace: bool = false,
    flex_or_grid_item: bool = false,
    /// Whether the box would be part of a line if it were not floating, out of flow or an item.
    inline_by_itself: bool = false,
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
        return self.properties.get(name) orelse self.sharedValue(name);
    }

    /// The value of a shorthand when all its longhands have the same one.
    fn sharedValue(self: *const ComputedStyle, name: []const u8) ?[]const u8 {
        const shorthand = property_table.find(name) orelse return null;
        if (shorthand.longhands.len == 0) return null;
        const first = self.properties.get(shorthand.longhands[0]) orelse return null;
        for (shorthand.longhands[1..]) |longhand| {
            if (!std.mem.eql(u8, first, self.properties.get(longhand) orelse return null)) return null;
        }
        return first;
    }

    /// The value of a property, or the one it has when nothing sets it.
    pub fn getOrInitial(self: *const ComputedStyle, name: []const u8) []const u8 {
        return self.properties.get(name) orelse property_table.initialValue(name) orelse "";
    }

    /// Units of this element. Percentages are of its font size.
    pub fn lengthContext(self: *const ComputedStyle, media: media_query.MediaContext) length_value.LengthContext {
        return .{
            .em_px = self.font_size,
            .rem_px = self.root_font_size,
            .viewport_width = media.viewport_width,
            .viewport_height = media.viewport_height,
            .percent_base = self.font_size,
            .line_px = self.line_height,
            .root_line_px = self.root_line_height,
        };
    }

    pub fn getCustomProp(self: *const ComputedStyle, name: []const u8) ?[]const u8 {
        return self.custom_props.get(name);
    }

    pub fn getColor(self: *const ComputedStyle, name: []const u8) ?color.ColorValue {
        const val = self.get(name) orelse return null;
        return color.parseColorWithScheme(val, self.color_scheme);
    }

    pub fn getColorForScheme(self: *const ComputedStyle, name: []const u8, scheme: media_query.ColorScheme) ?color.ColorValue {
        const val = self.get(name) orelse return null;
        return color.parseColorWithScheme(val, scheme);
    }

    pub fn getLengthPx(self: *const ComputedStyle, name: []const u8, ctx: length_value.LengthContext) ?f32 {
        const val = self.get(name) orelse return null;
        const len = length_value.parseLength(val) orelse return null;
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
