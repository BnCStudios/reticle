//! Emulation: another viewport and other preferences than the host gave. What the engine cannot be is
//! refused, so that no client takes a picture of something else for it.

const std = @import("std");
const css_mod = @import("css");
const Request = @import("request.zig").Request;
const layout_mod = @import("layout");
const Preferences = @import("../engine/style.zig").Preferences;
const max_viewport_dim = @import("../engine/options.zig").max_viewport_dim;

/// What the host gave, once a client has put something in its place.
pub const Replaced = struct {
    viewport: ?[2]u32 = null,
    preferences: ?Preferences = null,
    background: ?layout_mod.Color = null,
};

pub fn setDeviceMetrics(it: Request) ![]u8 {
    const st = it.engine.state;
    const host = st.devtools.replaced.viewport orelse [2]u32{ st.options.viewport_width, st.options.viewport_height };
    var size: [2]u32 = undefined;
    for (&size, host, [_][]const u8{ "width", "height" }) |*to, from, name| {
        const wanted = it.int(name) orelse return it.invalid("width and height are required");
        if (wanted < 0 or wanted > max_viewport_dim) return it.invalid(std.fmt.comptimePrint("Width and height have to be from 0 to {d}", .{max_viewport_dim}));
        // Nothing is overridden by this one.
        to.* = if (wanted == 0) from else @intCast(wanted);
    }
    const factor = it.float("deviceScaleFactor") orelse return it.invalid("deviceScaleFactor: a number is required");
    if (factor != 0 and factor != 1) return it.refuse("Only a deviceScaleFactor of 1 is supported");
    if (it.boolean("mobile") orelse return it.invalid("mobile: a boolean is required")) return it.refuse("Mobile emulation is not supported");
    if ((it.float("scale") orelse 1) != 1) return it.refuse("Only a scale of 1 is supported");
    st.devtools.replaced.viewport = host;
    try it.engine.setViewport(size[0], size[1]);
    return it.done();
}

pub fn clearDeviceMetrics(it: Request) ![]u8 {
    if (it.engine.state.devtools.replaced.viewport) |host| {
        it.engine.state.devtools.replaced.viewport = null;
        try it.engine.setViewport(host[0], host[1]);
    }
    return it.done();
}

/// Sets every preference: one that the message leaves out is that of the host again.
pub fn setMedia(it: Request) ![]u8 {
    const st = it.engine.state;
    const host: Preferences = st.devtools.replaced.preferences orelse it.engine.preferences();
    const medium = it.string("media") orelse "";
    var wanted = host;
    if (medium.len > 0) wanted.medium = std.meta.stringToEnum(css_mod.Medium, medium) orelse return it.refuse("Only the media screen and print are supported");
    const features: []const std.json.Value = if (it.params) |params| if (params.get("features")) |list| switch (list) {
        .array => |array| array.items,
        else => return it.invalid("features: an array is required"),
    } else &.{} else &.{};
    for (features) |feature| {
        if (feature != .object) return it.invalid("features: an object is required");
        const of: Request = .{ .engine = it.engine, .allocator = it.allocator, .id = it.id, .params = feature.object };
        const name = of.string("name") orelse return it.invalid("features: a name is required");
        const value = of.string("value") orelse return it.invalid("features: a value is required");
        if (value.len == 0) continue;
        if (std.mem.eql(u8, name, "prefers-color-scheme")) {
            wanted.color_scheme = std.meta.stringToEnum(css_mod.ColorScheme, value) orelse return it.refuse("This prefers-color-scheme is not supported");
        } else if (std.mem.eql(u8, name, "prefers-reduced-motion")) {
            wanted.reduced_motion = if (std.mem.eql(u8, value, "reduce")) .reduce else .no_preference;
        } else if (!std.mem.eql(u8, value, "none") and !std.mem.eql(u8, value, "no-preference")) {
            return it.refuse("This media feature cannot be emulated");
        }
    }
    st.devtools.replaced.preferences = host;
    it.engine.setPreferences(wanted);
    return it.done();
}

/// What is behind a page that has no background of its own. Without a color it is that of the host again.
pub fn setBackground(it: Request) ![]u8 {
    const st = it.engine.state;
    const host = st.devtools.replaced.background orelse st.options.background;
    var wanted = host;
    if (if (it.params) |params| params.get("color") else null) |given| {
        if (given != .object) return it.invalid("color: an object is required");
        const of: Request = .{ .engine = it.engine, .allocator = it.allocator, .id = it.id, .params = given.object };
        inline for (.{ "r", "g", "b" }) |name| {
            const part = of.int(name) orelse return it.invalid("color: r, g and b are required");
            @field(wanted, name) = @intCast(std.math.clamp(part, 0, 255));
        }
        const opacity = of.float("a") orelse 1;
        if (!std.math.isFinite(opacity)) return it.invalid("color: this opacity is no number");
        wanted.a = @round(std.math.clamp(opacity, 0, 1) * 255);
    }
    st.devtools.replaced.background = host;
    if (!std.meta.eql(st.options.background, wanted)) {
        st.options.background = wanted;
        st.layout_dirty = true;
    }
    return it.done();
}

pub fn setTouch(it: Request) ![]u8 {
    if (it.boolean("enabled") orelse return it.invalid("enabled: a boolean is required")) return it.refuse("Touch input is not supported");
    return it.done();
}
