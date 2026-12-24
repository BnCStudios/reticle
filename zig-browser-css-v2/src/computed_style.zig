const std = @import("std");
const media_query = @import("media_query.zig");
const color = @import("color.zig");
const length_value = @import("length_value.zig");
const animation = @import("animation.zig");

pub const ComputedStyle = struct {
    properties: std.StringHashMapUnmanaged([]const u8),
    custom_props: std.StringHashMapUnmanaged([]const u8),
    color_scheme: media_query.ColorScheme = .light,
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
