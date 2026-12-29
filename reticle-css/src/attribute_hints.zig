//! What attributes of HTML elements say of their style (HTML, 15.2 "presentational hints"), as
//! declarations. They are made of parsed values only, so that no attribute can add others.

const std = @import("std");
const color = @import("color.zig");
const named_colors = @import("named_colors.zig");
const selector = @import("selector.zig");

const Allocator = std.mem.Allocator;
const Element = selector.Element;
const Out = std.ArrayList(u8);

const Tag = enum {
    body,
    br,
    caption,
    cell,
    column,
    div,
    font,
    frame,
    heading,
    hr,
    image,
    li,
    ol,
    pre,
    row,
    table,
    ul,
};

const tags = std.StaticStringMap(Tag).initComptime(.{
    .{ "body", .body },   .{ "caption", .caption }, .{ "td", .cell },     .{ "th", .cell },         .{ "div", .div },
    .{ "font", .font },   .{ "iframe", .frame },    .{ "p", .heading },   .{ "h1", .heading },      .{ "h2", .heading },
    .{ "h3", .heading },  .{ "h4", .heading },      .{ "h5", .heading },  .{ "h6", .heading },      .{ "hr", .hr },
    .{ "img", .image },   .{ "object", .image },    .{ "embed", .image }, .{ "li", .li },           .{ "ol", .ol },
    .{ "pre", .pre },     .{ "tr", .row },          .{ "thead", .row },   .{ "tbody", .row },       .{ "tfoot", .row },
    .{ "table", .table }, .{ "ul", .ul },           .{ "col", .column },  .{ "colgroup", .column },
});

const Name = enum {
    @"align",
    background,
    bgcolor,
    border,
    bordercolor,
    cellspacing,
    clear,
    color,
    face,
    frameborder,
    height,
    hspace,
    leftmargin,
    marginheight,
    marginwidth,
    noshade,
    nowrap,
    size,
    text,
    topmargin,
    type,
    valign,
    vspace,
    width,
    wrap,
};

/// Appends the declarations for an element.
pub fn write(a: Allocator, out: *Out, elements: []const Element, index: usize) Allocator.Error!void {
    const element = elements[index];
    if (!element.isHtml()) return;
    const tag = tags.get(element.tag) orelse return;
    if (tag == .cell) try ofTable(a, out, elements, index);
    for (element.attrs) |attr| {
        if (attr.namespace.len > 0) continue;
        try one(.{ .a = a, .out = out }, tag, std.meta.stringToEnum(Name, attr.name) orelse continue, attr.value, element);
    }
}

/// What a table says of its cells.
fn ofTable(a: Allocator, out: *Out, elements: []const Element, cell: usize) Allocator.Error!void {
    var at = cell;
    const table = while (elements[at].parent) |parent| {
        at = parent;
        if (!elements[at].isHtml()) return;
        switch (tags.get(elements[at].tag) orelse return) {
            .table => break elements[at],
            .row => {},
            else => return,
        }
    } else return;
    const w: Writer = .{ .a = a, .out = out };
    if (attribute(table, "cellpadding")) |raw| if (dimension(raw)) |d| if (!d.is_percent) try w.sides("padding", "", d);
    if (attribute(table, "border")) |raw| if (borderWidth(raw) > 0) {
        try w.sides("border", "-width", .{ .number = 1 });
        for (side_names) |side| try w.print("border-{s}-style:inset;", .{side});
    };
}

fn attribute(element: Element, name: []const u8) ?[]const u8 {
    for (element.attrs) |attr| if (attr.namespace.len == 0 and std.mem.eql(u8, attr.name, name)) return attr.value;
    return null;
}

const side_names = [_][]const u8{ "top", "right", "bottom", "left" };

const Writer = struct {
    a: Allocator,
    out: *Out,

    fn print(self: Writer, comptime format: []const u8, args: anytype) Allocator.Error!void {
        try self.out.print(self.a, format, args);
    }

    fn length(self: Writer, property: []const u8, d: Dimension) Allocator.Error!void {
        try self.print("{s}:{d}{s};", .{ property, d.number, if (d.is_percent) "%" else "px" });
    }

    fn sides(self: Writer, comptime before: []const u8, comptime after: []const u8, d: Dimension) Allocator.Error!void {
        inline for (side_names) |side| try self.length(before ++ "-" ++ side ++ after, d);
    }

    fn colour(self: Writer, property: []const u8, raw: []const u8) Allocator.Error!void {
        const c = legacyColor(raw) orelse return;
        try self.print("{s}:rgb({d},{d},{d});", .{ property, c.r, c.g, c.b });
    }
};

fn one(w: Writer, tag: Tag, name: Name, raw: []const u8, element: Element) Allocator.Error!void {
    const is_box = switch (tag) {
        .table, .row, .cell, .column => true,
        else => false,
    };
    switch (name) {
        .@"align" => try alignment(w, tag, raw),
        .valign => if (is_box) for ([_][]const u8{ "top", "middle", "bottom", "baseline" }) |known| {
            if (is(raw, known)) try w.print("vertical-align:{s};", .{known});
        },
        .bgcolor => if (tag == .body or is_box) try w.colour("background-color", raw),
        .background => if (tag == .body or is_box) try image(w, raw),
        .width => if (tag == .table or tag == .cell or tag == .column) {
            if (dimension(raw)) |d| if (d.number > 0) try w.length("width", d);
        } else if (tag == .hr) {
            if (dimension(raw)) |d| try w.length("width", d);
        },
        .height => if (tag == .table or tag == .cell or tag == .row) {
            if (dimension(raw)) |d| if (d.number > 0) try w.length("height", d);
        },
        .cellspacing => if (tag == .table) if (dimension(raw)) |d| if (!d.is_percent) try w.length("border-spacing", d),
        .border => if (tag == .table or tag == .image) {
            const width = if (tag == .table) borderWidth(raw) else integer(raw) orelse return;
            try w.sides("border", "-width", .{ .number = width });
            const style = if (tag == .image or attribute(element, "bordercolor") != null) "solid" else "outset";
            for (side_names) |side| try w.print("border-{s}-style:{s};", .{ side, style });
        },
        .bordercolor => if (tag == .table) inline for (side_names) |side| try w.colour("border-" ++ side ++ "-color", raw),
        .hspace => if (tag == .table or tag == .image) try margins(w, raw, .{ "left", "right" }),
        .vspace => if (tag == .table or tag == .image) try margins(w, raw, .{ "top", "bottom" }),
        .leftmargin, .marginwidth => if (tag == .body) try margins(w, raw, .{ "left", "right" }),
        .topmargin, .marginheight => if (tag == .body) try margins(w, raw, .{ "top", "bottom" }),
        .nowrap => if (tag == .cell) try w.print("white-space:nowrap;", .{}),
        .wrap => if (tag == .pre) try w.print("white-space:pre-wrap;", .{}),
        .text => if (tag == .body) try w.colour("color", raw),
        .color => switch (tag) {
            .font => try w.colour("color", raw),
            .hr => {
                for (side_names) |side| try w.print("border-{s}-style:solid;", .{side});
                inline for (side_names) |side| try w.colour("border-" ++ side ++ "-color", raw);
                try w.colour("background-color", raw);
            },
            else => {},
        },
        .noshade => if (tag == .hr) {
            for (side_names) |side| try w.print("border-{s}-style:solid;", .{side});
            // The colour that Chrome takes.
            if (attribute(element, "color") == null) {
                inline for (side_names) |side| try w.colour("border-" ++ side ++ "-color", "darkgray");
                try w.colour("background-color", "darkgray");
            }
        },
        .size => switch (tag) {
            .font => if (fontSize(raw)) |keyword| try w.print("font-size:{s};", .{keyword}),
            .hr => if (integer(raw)) |size| {
                if (size <= 1) try w.print("border-bottom-width:0;", .{}) else try w.length("height", .{ .number = size - 2 });
            },
            else => {},
        },
        .face => if (tag == .font and isPlain(raw)) try w.print("font-family:{s};", .{raw}),
        .type => if (tag == .li or tag == .ol or tag == .ul) if (marker(raw)) |style| try w.print("list-style-type:{s};", .{style}),
        .frameborder => if (tag == .frame) {
            const is_off = is(raw, "no") or (integer(raw) orelse 1) == 0;
            if (is_off) try w.sides("border", "-width", .{ .number = 0 });
        },
        // The style sheet of the browser has the rule.
        .clear => {},
    }
}

fn alignment(w: Writer, tag: Tag, raw: []const u8) Allocator.Error!void {
    const middle = is(raw, "center") or is(raw, "middle");
    const left = is(raw, "left");
    const right = is(raw, "right");
    switch (tag) {
        .table => if (left or right) {
            try w.print("float:{s};", .{if (left) "left" else "right"});
        } else if (middle) try w.print("margin-left:auto;margin-right:auto;", .{}),
        .hr => if (left or right or middle) try w.print("margin-left:{s};margin-right:{s};", .{ if (left) "0" else "auto", if (right) "0" else "auto" }),
        .caption => if (is(raw, "bottom")) try w.print("caption-side:bottom;", .{}),
        .cell, .row, .div => if (middle or left or right) {
            try w.print("text-align:-webkit-{s};", .{if (left) "left" else if (right) "right" else "center"});
        } else if (is(raw, "justify")) {
            try w.print("text-align:justify;", .{});
        } else if (is(raw, "absmiddle")) try w.print("text-align:center;", .{}),
        .heading => if (middle or left or right or is(raw, "justify")) {
            try w.print("text-align:{s};", .{if (left) "left" else if (right) "right" else if (middle) "center" else "justify"});
        },
        .image, .frame => {
            const places = [_][2][]const u8{
                .{ "left", "float:left;vertical-align:top;" }, .{ "right", "float:right;vertical-align:top;" }, .{ "top", "vertical-align:top;" },
                .{ "texttop", "vertical-align:text-top;" },    .{ "middle", "vertical-align:middle;" },         .{ "center", "vertical-align:middle;" },
                .{ "absmiddle", "vertical-align:middle;" },    .{ "bottom", "vertical-align:baseline;" },       .{ "absbottom", "vertical-align:bottom;" },
            };
            for (places) |place| if (is(raw, place[0])) try w.out.appendSlice(w.a, place[1]);
        },
        else => {},
    }
}

fn margins(w: Writer, raw: []const u8, comptime sides: [2][]const u8) Allocator.Error!void {
    const d = dimension(raw) orelse return;
    inline for (sides) |side| try w.length("margin-" ++ side, d);
}

fn image(w: Writer, raw: []const u8) Allocator.Error!void {
    const url = trimmed(raw);
    if (url.len == 0) return;
    try w.print("background-image:url(\"", .{});
    for (url) |c| {
        if (c < ' ' or c == '"' or c == '\\') try w.print("\\{x} ", .{c}) else try w.out.append(w.a, c);
    }
    try w.print("\");", .{});
}

/// Whether a list of font names can stand in a declaration as it is.
fn isPlain(raw: []const u8) bool {
    if (trimmed(raw).len == 0) return false;
    for (raw) |c| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', ' ', ',', '-', '_', 0x80...0xff => {},
        else => return false,
    };
    return true;
}

fn marker(raw: []const u8) ?[]const u8 {
    const letters = [_][2][]const u8{
        .{ "1", "decimal" }, .{ "a", "lower-alpha" }, .{ "A", "upper-alpha" }, .{ "i", "lower-roman" }, .{ "I", "upper-roman" },
    };
    for (letters) |letter| if (std.mem.eql(u8, raw, letter[0])) return letter[1];
    for ([_][]const u8{ "disc", "circle", "square", "none" }) |name| if (is(raw, name)) return name;
    return null;
}

/// HTML, "rules for parsing a legacy font size".
fn fontSize(raw: []const u8) ?[]const u8 {
    const names = [_][]const u8{ "x-small", "small", "medium", "large", "x-large", "xx-large", "xxx-large" };
    const text = std.mem.trimStart(u8, raw, spaces);
    if (text.len == 0) return null;
    const sign: i32 = switch (text[0]) {
        '+' => 1,
        '-' => -1,
        else => 0,
    };
    const digits = digitsOf(if (sign == 0) text else text[1..]);
    if (digits.len == 0) return null;
    const number: i32 = @min(100, std.fmt.parseInt(u31, digits, 10) catch 100);
    const size = if (sign == 0) number else 3 + sign * number;
    return names[@intCast(std.math.clamp(size, 1, 7) - 1)];
}

const Dimension = struct { number: f32, is_percent: bool = false };

/// The largest size that is taken from an attribute.
const max_size = 33554428;

/// HTML, "rules for parsing dimension values".
fn dimension(raw: []const u8) ?Dimension {
    const text = std.mem.trimStart(u8, raw, spaces);
    const whole = digitsOf(text);
    if (whole.len == 0) return null;
    var end = whole.len;
    if (end < text.len and text[end] == '.') {
        const fraction = digitsOf(text[end + 1 ..]);
        if (fraction.len > 0) end += 1 + fraction.len;
    }
    const number = std.fmt.parseFloat(f32, text[0..end]) catch return null;
    const after = if (std.mem.startsWith(u8, text[end..], ".")) text[end + 1 ..] else text[end..];
    return .{ .number = @min(number, max_size), .is_percent = std.mem.startsWith(u8, after, "%") };
}

/// HTML, "rules for parsing non-negative integers".
fn integer(raw: []const u8) ?f32 {
    const text = std.mem.trimStart(u8, raw, spaces);
    const digits = digitsOf(if (std.mem.startsWith(u8, text, "+")) text[1..] else text);
    if (digits.len == 0) return null;
    return @min(std.fmt.parseFloat(f32, digits) catch return null, max_size);
}

/// Anything but a number stands for one pixel.
fn borderWidth(raw: []const u8) f32 {
    return integer(raw) orelse 1;
}

fn digitsOf(text: []const u8) []const u8 {
    const end = for (text, 0..) |c, i| {
        if (!std.ascii.isDigit(c)) break i;
    } else text.len;
    return text[0..end];
}

/// HTML, "rules for parsing a legacy color value".
pub fn legacyColor(raw: []const u8) ?color.Color {
    if (raw.len == 0) return null;
    var text = trimmed(raw);
    if (is(text, "transparent")) return null;
    if (named_colors.lookupNamedColor(text)) |known| return known;
    if (text.len == 4 and text[0] == '#') {
        var parts: [3]u8 = undefined;
        for (&parts, text[1..]) |*part, c| {
            part.* = 17 * (std.fmt.charToDigit(c, 16) catch break);
        } else return .{ .r = parts[0], .g = parts[1], .b = parts[2] };
    }
    // As many digits as UTF-16 has units, and a zero for each that is none.
    var digits: [128]u8 = undefined;
    var count: usize = 0;
    var i: usize = 0;
    while (i < text.len and count < digits.len) {
        const size = std.unicode.utf8ByteSequenceLength(text[i]) catch 1;
        for (0..if (size == 4) 2 else 1) |_| if (count < digits.len) {
            digits[count] = text[i];
            count += 1;
        };
        i += size;
    }
    text = digits[0..count];
    if (text.len > 0 and text[0] == '#') text = text[1..];
    var padded: [129]u8 = @splat('0');
    for (text, padded[0..text.len]) |c, *to| to.* = if (std.ascii.isHex(c)) c else '0';
    const each = @max(1, std.math.divCeil(usize, text.len, 3) catch unreachable);
    var parts = [3][]const u8{ padded[0..each], padded[each..][0..each], padded[2 * each ..][0..each] };
    if (each > 8) for (&parts) |*part| {
        part.* = part.*[each - 8 ..];
    };
    while (parts[0].len > 2 and parts[0][0] == '0' and parts[1][0] == '0' and parts[2][0] == '0') {
        for (&parts) |*part| part.* = part.*[1..];
    }
    var out: [3]u8 = undefined;
    for (&out, parts) |*value, part| value.* = std.fmt.parseInt(u8, part[0..@min(2, part.len)], 16) catch 0;
    return .{ .r = out[0], .g = out[1], .b = out[2] };
}

const spaces = " \t\n\r\x0c";

fn trimmed(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, spaces);
}

fn is(raw: []const u8, name: []const u8) bool {
    return std.ascii.eqlIgnoreCase(raw, name);
}
