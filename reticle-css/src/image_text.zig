//! Computed images: URLs and gradients.

const std = @import("std");
const color_mod = @import("color.zig");
const computed_style = @import("computed_style.zig");
const grammar = @import("properties/grammar.zig");
const length_value = @import("length_value.zig");
const media_query = @import("media_query.zig");
const serialize = @import("serialize.zig");
const source_text = @import("source_text.zig");
const tokenizer = @import("tokenizer.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const ComputedStyle = computed_style.ComputedStyle;
const eql = std.ascii.eqlIgnoreCase;

/// Makes a URL of a style sheet absolute.
pub const UrlResolver = struct {
    ctx: *const anyopaque,
    resolve: *const fn (ctx: *const anyopaque, a: Allocator, url: []const u8) Error![]const u8,
};

/// The images of `name`. Without `urls` they keep their URLs as authored.
pub fn imagesText(a: Allocator, style: *const ComputedStyle, name: []const u8, media: media_query.MediaContext, urls: ?UrlResolver) Error![]const u8 {
    var images: std.ArrayList([]const u8) = .empty;
    var rest = style.getOrInitial(name);
    while (true) {
        const comma = source_text.findTopLevelComma(rest);
        const image = source_text.trimCss(if (comma) |c| rest[0..c] else rest);
        const args = functionArgs(image);
        try images.append(a, if (args == null)
            try std.ascii.allocLowerString(a, image)
        else if (eql(image[0 .. args.?.ptr - image.ptr - 1], "url"))
            try urlText(a, args.?, urls)
        else if (std.ascii.endsWithIgnoreCase(image[0 .. args.?.ptr - image.ptr - 1], "gradient"))
            try gradientText(a, image, args.?, style, media)
        else
            image);
        rest = rest[(comma orelse break) + 1 ..];
    }
    return std.mem.join(a, ", ", images.items);
}

fn functionArgs(value: []const u8) ?[]const u8 {
    if (value.len == 0 or value[value.len - 1] != ')') return null;
    const open = std.mem.findScalar(u8, value, '(') orelse return null;
    return value[open + 1 .. value.len - 1];
}

fn urlText(a: Allocator, args: []const u8, urls: ?UrlResolver) Error![]const u8 {
    const text = source_text.trimCss(args);
    const quoted = text.len > 1 and (text[0] == '"' or text[0] == '\'') and text[text.len - 1] == text[0];
    const url = try tokenizer.unescapeString(a, if (quoted) text[1 .. text.len - 1] else text);
    // A fragment is one of this document, whatever its address is.
    const kept = url.len == 0 or url[0] == '#';
    const absolute = if (urls != null and !kept) try urls.?.resolve(urls.?.ctx, a, url) else url;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "url(");
    try serialize.appendString(a, &out, absolute);
    try out.append(a, ')');
    return out.items;
}

/// Colours and lengths as computed. What a gradient says about its shape stays as authored, except
/// for the direction that is implied.
fn gradientText(a: Allocator, image: []const u8, args: []const u8, style: *const ComputedStyle, media: media_query.MediaContext) Error![]const u8 {
    const linear = std.ascii.endsWithIgnoreCase(image[0 .. args.ptr - image.ptr - 1], "linear-gradient");
    var parts: std.ArrayList([]const u8) = .empty;
    var rest = args;
    var first = true;
    while (true) : (first = false) {
        const comma = source_text.findTopLevelComma(rest);
        const toks = try grammar.splitValueTokens(a, if (comma) |c| rest[0..c] else rest);
        if (!(first and linear and isDownwards(toks))) try stopText(a, &parts, toks, style, media);
        rest = rest[(comma orelse break) + 1 ..];
    }
    return std.mem.concat(a, u8, &.{
        try std.ascii.allocLowerString(a, image[0 .. args.ptr - image.ptr]),
        try std.mem.join(a, ", ", parts.items),
        ")",
    });
}

fn isDownwards(toks: []const []const u8) bool {
    if (toks.len == 1) return eql(toks[0], "180deg");
    return toks.len == 2 and eql(toks[0], "to") and eql(toks[1], "bottom");
}

fn stopText(a: Allocator, parts: *std.ArrayList([]const u8), toks: []const []const u8, style: *const ComputedStyle, media: media_query.MediaContext) Error!void {
    var color: ?[]const u8 = null;
    var words: std.ArrayList([]const u8) = .empty;
    for (toks) |t| {
        if (color_mod.parseColorWithScheme(t, media.color_scheme)) |value| {
            color = try serialize.colorText(a, switch (value) {
                .rgba => |c| c,
                .transparent => .{ .r = 0, .g = 0, .b = 0, .a = 0 },
                .current_color => serialize.usedColor(style, "color", media.color_scheme),
            });
            continue;
        }
        const len = length_value.parseLength(t);
        try words.append(a, if (len != null and !len.?.dependsOnPercentage())
            try serialize.pxText(a, len.?.toPx(style.lengthContext(media)))
        else
            try std.ascii.allocLowerString(a, t));
    }
    const of_stop = color orelse return parts.append(a, try std.mem.join(a, " ", words.items));
    if (words.items.len == 0) return parts.append(a, of_stop);
    // A stop with two places is two stops.
    for (words.items) |place| try parts.append(a, try std.mem.join(a, " ", &.{ of_stop, place }));
}
