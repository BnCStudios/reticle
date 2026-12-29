//! The fonts of a document. A glyph gets a number of its own for each text that it stands for, so that a
//! reader can tell what a text says.

const std = @import("std");
const font_mod = @import("font");
const content_mod = @import("content.zig");
const document_mod = @import("document.zig");
const subset = @import("subset.zig");

const Allocator = std.mem.Allocator;
const Document = document_mod.Document;
const Ref = document_mod.Ref;

pub const Font = struct {
    loaded: *font_mod.library.Loaded,
    /// The numbers of glyphs with their texts. 0 stays free.
    codes: std.ArrayHashMapUnmanaged(Code, void, Code.Context, true) = .empty,

    /// Null once a document has more than a font can have.
    pub fn codeOf(self: *Font, arena: Allocator, glyph: u16, text: []const u8) error{OutOfMemory}!?u16 {
        const key: Code = .{ .glyph = glyph, .text = text[0..@min(text.len, max_text)] };
        const known = try self.codes.getOrPut(arena, key);
        if (!known.found_existing) {
            if (known.index >= std.math.maxInt(u16)) {
                _ = self.codes.pop();
                return null;
            }
            known.key_ptr.text = try arena.dupe(u8, key.text);
        }
        return @intCast(known.index + 1);
    }

    /// In thousandths of the size.
    pub fn width(self: *const Font, glyph: u16) f64 {
        const metric = self.loaded.font.horizontalMetrics(glyph) catch return 0;
        return @as(f64, @floatFromInt(metric.advance_width)) * self.scale();
    }

    fn scale(self: *const Font) f64 {
        return 1000 / @as(f64, @floatFromInt(@max(1, self.loaded.font.head.units_per_em)));
    }
};

const max_text = 64;

const Code = struct {
    glyph: u16,
    text: []const u8,

    const Context = struct {
        pub fn hash(_: Context, code: Code) u32 {
            return @truncate(std.hash.Wyhash.hash(code.glyph, code.text));
        }
        pub fn eql(_: Context, a: Code, b: Code, _: usize) bool {
            return a.glyph == b.glyph and std.mem.eql(u8, a.text, b.text);
        }
    };
};

pub const Fonts = struct {
    library: *font_mod.Library,
    /// By the number of the face.
    items: std.AutoArrayHashMapUnmanaged(u16, Font) = .empty,

    /// Null for a face that must not be part of a document, or cannot be read.
    pub fn get(self: *Fonts, arena: Allocator, face: u16) error{OutOfMemory}!?*Font {
        const known = try self.items.getOrPut(arena, face);
        if (known.found_existing) return known.value_ptr;
        errdefer _ = self.items.pop();
        const loaded = try self.library.loadedFace(face);
        if (loaded == null or !mayEmbed(loaded.?.font)) {
            _ = self.items.pop();
            return null;
        }
        known.value_ptr.* = .{ .loaded = loaded.? };
        return known.value_ptr;
    }

    pub fn numberOf(self: *const Fonts, font: *const Font) usize {
        return font - self.items.values().ptr;
    }

    /// Writes them, and their names with their objects to `names`.
    pub fn write(self: *const Fonts, doc: *Document, names: *std.ArrayList(u8)) document_mod.Error!void {
        const gpa = doc.gpa;
        for (self.items.keys(), self.items.values(), 0..) |face, *font, i| {
            const ref = try doc.reserve();
            try names.print(gpa, "/F{d} {f}", .{ i, ref });
            try writeOne(doc, ref, font, self.library.faces.items[face].description, i);
        }
    }
};

/// What the font itself says about it.
fn mayEmbed(font: font_mod.ttf.Font) bool {
    const os2 = font.lookupTable("OS/2".*) orelse return true;
    const rights = font_mod.ttf.readU16(os2, 8) catch return true;
    const restricted = rights & 0xF == 0x2;
    const only_pictures = rights & 0x200 != 0;
    return !restricted and !only_pictures;
}

fn writeOne(doc: *Document, ref: Ref, font: *const Font, description: font_mod.describe.Description, number: usize) document_mod.Error!void {
    const gpa = doc.gpa;
    const source = font.loaded.font;
    const codes = font.codes.keys();

    var glyphs: subset.Glyphs = .empty;
    defer glyphs.deinit(gpa);
    try glyphs.put(gpa, 0, {});
    const places = try gpa.alloc(u8, 2 * (codes.len + 1));
    defer gpa.free(places);
    @memset(places[0..2], 0);
    for (codes, 1..) |code, i| {
        const place = (try glyphs.getOrPut(gpa, code.glyph)).index;
        std.mem.writeInt(u16, places[i * 2 ..][0..2], @intCast(place), .big);
    }
    const file = try subset.make(gpa, source, &glyphs);
    defer gpa.free(file);

    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    const file_ref = try doc.reserve();
    try text.print(gpa, "/Length1 {d}", .{file.len});
    try doc.stream(file_ref, text.items, file);
    const places_ref = try doc.reserve();
    try doc.stream(places_ref, "", places);
    const unicode_ref = try doc.reserve();
    text.clearRetainingCapacity();
    try writeTexts(gpa, &text, codes);
    try doc.stream(unicode_ref, "", text.items);

    var name_buffer: [80]u8 = undefined;
    const name = nameOf(&name_buffer, &description, number);
    const scale = font.scale();
    const head = source.head;
    const descriptor_ref = try doc.reserve();
    text.clearRetainingCapacity();
    try text.print(gpa, "<</Type/FontDescriptor/FontName/{s}/Flags {d}/FontBBox[", .{ name, 4 + @as(u32, if (description.italic) 64 else 0) });
    for ([_]i16{ head.x_min, head.y_min, head.x_max, head.y_max }) |side| {
        try content_mod.appendNumber(gpa, &text, @as(f64, @floatFromInt(side)) * scale, 0);
        try text.append(gpa, ' ');
    }
    try text.print(gpa, "]/ItalicAngle {d}/Ascent ", .{@as(i32, if (description.italic) -12 else 0)});
    try content_mod.appendNumber(gpa, &text, @as(f64, @floatFromInt(source.hhea.ascent)) * scale, 0);
    try text.appendSlice(gpa, "/Descent ");
    try content_mod.appendNumber(gpa, &text, @as(f64, @floatFromInt(source.hhea.descent)) * scale, 0);
    try text.print(gpa, "/CapHeight 700/StemV {d}/FontFile2 {f}>>", .{ @as(u32, if (description.weight >= 600) 120 else 80), file_ref });
    try doc.object(descriptor_ref, text.items);

    const inner_ref = try doc.reserve();
    text.clearRetainingCapacity();
    try text.print(gpa, "<</Type/Font/Subtype/CIDFontType2/BaseFont/{s}/CIDSystemInfo<</Registry(Adobe)/Ordering(Identity)/Supplement 0>>/FontDescriptor {f}/CIDToGIDMap {f}/DW 0/W[1[", .{ name, descriptor_ref, places_ref });
    for (codes) |code| {
        try content_mod.appendNumber(gpa, &text, font.width(code.glyph), 2);
        try text.append(gpa, ' ');
    }
    try text.appendSlice(gpa, "]]>>");
    try doc.object(inner_ref, text.items);

    text.clearRetainingCapacity();
    try text.print(gpa, "<</Type/Font/Subtype/Type0/BaseFont/{s}/Encoding/Identity-H/DescendantFonts[{f}]/ToUnicode {f}>>", .{ name, inner_ref, unicode_ref });
    try doc.object(ref, text.items);
}

/// The letters in front say that glyphs are missing, and tell the fonts of a document apart.
fn nameOf(buffer: []u8, description: *const font_mod.describe.Description, number: usize) []const u8 {
    var len: usize = 0;
    var rest = number;
    while (len < 6) : (len += 1) {
        buffer[5 - len] = 'A' + @as(u8, @intCast(rest % 26));
        rest /= 26;
    }
    buffer[len] = '+';
    len += 1;
    for (description.names[0].text()) |c| if (std.ascii.isAlphanumeric(c) and len < buffer.len - 1) {
        buffer[len] = c;
        len += 1;
    };
    if (len == 7) {
        buffer[len] = 'F';
        len += 1;
    }
    return buffer[0..len];
}

fn writeTexts(gpa: Allocator, out: *std.ArrayList(u8), codes: []const Code) error{OutOfMemory}!void {
    try out.appendSlice(gpa,
        \\/CIDInit /ProcSet findresource begin
        \\12 dict begin
        \\begincmap
        \\/CIDSystemInfo <</Registry(Adobe)/Ordering(UCS)/Supplement 0>> def
        \\/CMapName /Adobe-Identity-UCS def
        \\/CMapType 2 def
        \\1 begincodespacerange
        \\<0000> <FFFF>
        \\endcodespacerange
        \\
    );
    // No more than this at once.
    var at: usize = 0;
    while (at < codes.len) {
        const some = codes[at..@min(codes.len, at + 100)];
        try out.print(gpa, "{d} beginbfchar\n", .{some.len});
        for (some, at + 1..) |code, number| {
            try out.print(gpa, "<{X:0>4}> <", .{number});
            try document_mod.appendUtf16(gpa, out, code.text);
            try out.appendSlice(gpa, ">\n");
        }
        try out.appendSlice(gpa, "endbfchar\n");
        at += some.len;
    }
    try out.appendSlice(gpa,
        \\endcmap
        \\CMapName currentdict /CMap defineresource pop
        \\end
        \\end
    );
}
