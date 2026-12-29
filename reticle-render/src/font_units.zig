//! What the CSS units `ex` and `ch` measure in the fonts of a page.

const std = @import("std");
const css_mod = @import("css");
const font_mod = @import("font");
const text_measurer = @import("text_measurer.zig");
const selectFont = @import("style/text.zig").selectFont;

const Library = font_mod.Library;
const Sizes = css_mod.FontUnits.Sizes;

pub fn of(fonts: ?*Library) ?css_mod.FontUnits {
    const library = fonts orelse return null;
    return .{ .ctx = library, .serial = library.serial, .measure = measure };
}

fn measure(ctx: *const anyopaque, style: *const css_mod.ComputedStyle) Sizes {
    const library: *Library = @ptrCast(@alignCast(@constCast(ctx)));
    const size = style.font_size;
    return sizesIn(library, style, size) catch {
        library.out_of_memory = true;
        return .{ .ex = size / 2, .ch = size / 2 };
    };
}

fn sizesIn(library: *Library, style: *const css_mod.ComputedStyle, size: f32) error{OutOfMemory}!Sizes {
    const id = try selectFont(library, style);
    return .{
        .ex = try library.xHeight(id, size) orelse size / 2,
        .ch = text_measurer.of(library).measure("0", .{ .size = size, .id = id }).width,
    };
}
