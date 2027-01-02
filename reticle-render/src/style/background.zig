const std = @import("std");
const css_mod = @import("css");
const page_mod = @import("../page.zig");
const image_fit = @import("../image_fit.zig");
const gradient = @import("../gradient.zig");
const background_image = @import("../background_image.zig");
const page_images = @import("../page_images.zig");
const style_map = @import("../style_map.zig");
const convert = @import("convert.zig");

const RenderError = page_mod.RenderError;
const max_gradients = page_mod.max_gradients;
const StyleMap = style_map.StyleMap;
const resolveColorValue = convert.resolveColorValue;
const splitWhitespaceOutsideParens = @import("../value_tokens.zig").splitWhitespaceOutsideParens;

pub fn map(m: *StyleMap) RenderError!void {
    const page = m.page;
    const cs = m.cs;
    const out = &m.out;
    const extra = &m.extra;

    if (cs.getColorForScheme("background-color", m.scheme)) |cv| {
        out.background_color = resolveColorValue(cv, out.color);
    }

    var images: Values = .of(cs.get("background-image") orelse return);
    var repeats: Values = .of(cs.get("background-repeat"));
    var sizes: Values = .of(cs.get("background-size"));
    var positions: Values = .of(cs.get("background-position"));
    var attachments: Values = .of(cs.get("background-attachment"));
    const start: u32 = @intCast(page.backgrounds.items.len);
    var is_painted = false;
    while (true) {
        var layer = try layerOf(m, images.next().?);
        if (repeats.next()) |text| layer.image.repeat = background_image.parseBackgroundRepeat(text);
        if (sizes.next()) |text| layer.image.size = try sizeOf(m, text);
        if (positions.next()) |text| layer.image.position = try image_fit.parsePosition2D(page.text_arena.allocator(), text, m.len_ctx, image_fit.Position2D.top_left);
        if (attachments.next()) |text| layer.image.is_fixed = std.ascii.eqlIgnoreCase(css_mod.parser.trimCss(text), "fixed");
        // One without a picture shows what is below it.
        if (layer.gradient_index != null or layer.image.image_id > 0) {
            if (is_painted) {
                try page.backgrounds.append(page.allocator, layer);
            } else {
                extra.gradient_index = layer.gradient_index;
                extra.bg_image = layer.image;
                is_painted = true;
            }
        }
        if (images.isAtStart()) break;
    }
    extra.lower_backgrounds = .{ .start = start, .len = @intCast(page.backgrounds.items.len - start) };
    if (is_painted and !out.background_color.isVisible()) {
        // Emit a background display command at the exact stacking slot
        // while skipping solid fill in raster.zig.
        extra.has_solid_bg = false;
        out.background_color = .{ .r = 0, .g = 0, .b = 0, .a = 1 };
    }
}

fn layerOf(m: *StyleMap, image: []const u8) RenderError!page_mod.BackgroundLayer {
    const page = m.page;
    if (gradient.parseBackgroundGradientWithScheme(image, m.out.color, m.len_ctx, m.scheme)) |grad| {
        if (page.gradients.items.len >= max_gradients) return .{};
        try page.gradients.append(page.allocator, grad);
        return .{ .gradient_index = @intCast(page.gradients.items.len - 1) };
    }
    const url = try background_image.urlOf(page.text_arena.allocator(), image) orelse return .{};
    const picture = try page_images.styleImage(page, &m.options, url) orelse return .{};
    return .{ .image = .{ .image_id = picture.id } };
}

fn sizeOf(m: *StyleMap, text: []const u8) RenderError!background_image.BackgroundSize {
    var size = background_image.parseBackgroundSize(text, m.len_ctx);
    // A calculation can need the area that the image is placed in.
    if (size != .explicit or std.mem.findScalar(u8, text, '(') == null) return size;
    var words: [2][]const u8 = undefined;
    const count = splitWhitespaceOutsideParens(text, &words);
    size.explicit.w = try convert.parsedLength(m, words[0]);
    if (count == 2) size.explicit.h = try convert.parsedLength(m, words[1]);
    return size;
}

/// The values of a property for one layer after the other. A list that is too short starts again
/// (CSS Backgrounds 3, 2.3).
const Values = struct {
    all: ?[]const u8,
    rest: []const u8 = "",

    fn of(list: ?[]const u8) Values {
        return .{ .all = list, .rest = list orelse "" };
    }

    fn next(self: *Values) ?[]const u8 {
        const all = self.all orelse return null;
        const comma = css_mod.parser.findTopLevelComma(self.rest) orelse {
            defer self.rest = all;
            return self.rest;
        };
        defer self.rest = self.rest[comma + 1 ..];
        return self.rest[0..comma];
    }

    fn isAtStart(self: *const Values) bool {
        return self.rest.ptr == self.all.?.ptr;
    }
};
