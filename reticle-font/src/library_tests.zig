const std = @import("std");
const synthetic = @import("synthetic.zig");
const describe = @import("describe.zig");
const library = @import("library.zig");
const testing = std.testing;
const Library = library.Library;

const Fonts = struct {
    library: Library,
    files: std.ArrayList([]u8) = .empty,

    fn init(options: Library.Options, fonts: []const synthetic.Options) !Fonts {
        var self: Fonts = .{ .library = .init(testing.allocator, options) };
        errdefer self.deinit();
        for (fonts) |o| {
            const bytes = try synthetic.build(testing.allocator, o);
            self.files.append(testing.allocator, bytes) catch |err| {
                testing.allocator.free(bytes);
                return err;
            };
            try self.library.addBytes(bytes);
        }
        return self;
    }

    fn deinit(self: *Fonts) void {
        self.library.deinit();
        for (self.files.items) |f| testing.allocator.free(f);
        self.files.deinit(testing.allocator);
    }

    fn faceOf(self: *Fonts, list: []const u8, weight: u16, italic: bool) !library.Use {
        return (try self.library.find(try self.library.select(list, weight, italic), 'A')).?.use;
    }
};

test "a font is chosen by family, weight and slant" {
    var fonts: Fonts = try .init(.{ .families = .{ .sans_serif = &.{ "Missing", "Plain" }, .monospace = &.{"Code"} } }, &.{
        .{ .family = "Other" },
        .{ .family = "Plain", .weight = 400 },
        .{ .family = "Plain", .weight = 700 },
        .{ .family = "Plain", .weight = 400, .italic = true },
        .{ .family = "Code", .weight = 400 },
    });
    defer fonts.deinit();
    const cases = [_]struct { []const u8, u16, bool, library.Use }{
        .{ "plain", 400, false, .{ .face = 1 } },
        .{ "\"Plain\", Other", 500, false, .{ .face = 1 } },
        .{ "Plain", 600, false, .{ .face = 2 } },
        .{ "Plain", 900, false, .{ .face = 2 } },
        .{ "Plain", 400, true, .{ .face = 3 } },
        .{ "Plain", 700, true, .{ .face = 3, .bold = true } },
        .{ "Nowhere, monospace", 400, false, .{ .face = 4 } },
        .{ "MonoSpace", 700, true, .{ .face = 4, .bold = true, .oblique = true } },
        // A quoted name is never a generic one, and the last resort is sans-serif.
        .{ "'monospace'", 400, false, .{ .face = 1 } },
        .{ "Nowhere", 700, false, .{ .face = 2 } },
        .{ "", 400, false, .{ .face = 1 } },
    };
    for (cases) |c| {
        errdefer std.debug.print("{s} {d} {}\n", .{ c[0], c[1], c[2] });
        try testing.expectEqual(c[3], try fonts.faceOf(c[0], c[1], c[2]));
    }
    try testing.expectEqual(try fonts.library.select("Plain", 400, false), try fonts.library.select("Nowhere,Plain", 400, false));
    try testing.expect(try fonts.library.select("Plain", 400, false) != try fonts.library.select("Plain", 700, false));
}

test "a page cannot make the library grow without end" {
    var fonts: Fonts = try .init(.{}, &.{ .{ .family = "One" }, .{ .family = "Two" } });
    defer fonts.deinit();
    var buffer: [400]u8 = undefined;
    for (0..9000) |i| {
        const list = try std.fmt.bufPrint(&buffer, "f{d}, {s}", .{ i, if (i % 2 == 0) "One" else "Two" });
        const choice = try fonts.library.select(list, @intCast(1 + i % 1000), i % 3 == 0);
        try testing.expectEqual(i % 2, (try fonts.library.find(choice, 'A')).?.use.face);
    }
    try testing.expect(fonts.library.choices.items.len <= 1024);
    try testing.expect(fonts.library.selected.count() <= 4096);
    @memset(&buffer, 'x');
    _ = try fonts.library.select(&buffer, 400, false);
}

test "characters that a font lacks come from another" {
    var fonts: Fonts = try .init(.{}, &.{
        .{ .family = "Letters", .include_format12 = false },
        .{ .family = "Full" },
    });
    defer fonts.deinit();
    const l = &fonts.library;
    const letters = try l.select("Letters", 400, false);
    try testing.expectEqual(library.Library.Found{ .use = .{ .face = 1 }, .glyph = 4 }, (try l.find(letters, 0x1F600)).?);
    try testing.expectEqual(library.Library.Found{ .use = .{ .face = 0 }, .glyph = 0 }, (try l.find(letters, 0x4E2D)).?);
    // Again, from what was remembered.
    try testing.expectEqual(1, (try l.find(letters, 0x1F600)).?.use.face);
    try expectGlyphs(l, letters, "A\u{1F600}", &.{ .{ 0, 11.2 }, .{ 11.2, 12 } });
}

test "a missing character comes from an upright face of normal weight" {
    var fonts: Fonts = try .init(.{}, &.{
        .{ .family = "Letters", .include_format12 = false },
        .{ .family = "Full", .weight = 700 },
        .{ .family = "Full", .italic = true },
        .{ .family = "Full" },
    });
    defer fonts.deinit();
    const l = &fonts.library;
    for ([_]struct { u16, bool }{ .{ 400, false }, .{ 700, false }, .{ 400, true }, .{ 700, true } }) |c| {
        const use = (try l.find(try l.select("Letters", c[0], c[1]), 0x1F600)).?.use;
        try testing.expectEqual(library.Use{ .face = 3, .bold = c[0] == 700, .oblique = c[1] }, use);
    }
}

/// Compares where the glyphs are and how wide, at 16 pixels.
fn expectGlyphs(l: *Library, choice: u32, text: []const u8, expected: []const [2]f32) !void {
    var glyphs = l.shaper(choice, 16, text);
    for (expected, 0..) |e, i| {
        errdefer std.debug.print("glyph {d}\n", .{i});
        const glyph = (try glyphs.next()).?;
        try testing.expectApproxEqAbs(e[0], glyph.x, 0.001);
        try testing.expectApproxEqAbs(e[1], glyph.advance, 0.001);
    }
    try testing.expectEqual(null, try glyphs.next());
}

test "glyphs stand at their advances, moved by kerning" {
    var fonts: Fonts = try .init(.{}, &.{ .{ .family = "Old" }, .{ .family = "New", .pair_table = true } });
    defer fonts.deinit();
    const l = &fonts.library;
    try expectGlyphs(l, try l.select("Old", 400, false), "ABC", &.{ .{ 0, 11.2 }, .{ 9.92, 10.4 }, .{ 20.8, 9.6 } });
    const new = try l.select("New", 400, false);
    try expectGlyphs(l, new, "ABAC", &.{ .{ 0, 11.2 }, .{ 11.2, 10.4 }, .{ 21.6, 11.2 }, .{ 29.6, 9.6 } });
    // Marks and invisible characters take no room and do not part a pair; a tab is wide.
    try expectGlyphs(l, new, "A\u{301}\u{200B}C", &.{ .{ 0, 11.2 }, .{ 11.2, 0 }, .{ 11.2, 0 }, .{ 8, 9.6 } });
    try expectGlyphs(l, new, "A\tC", &.{ .{ 0, 11.2 }, .{ 11.2, 64 }, .{ 75.2, 9.6 } });
    // Each byte that is not UTF-8 is one unknown character.
    try expectGlyphs(l, new, "A\xFF\xF0\x9F", &.{ .{ 0, 11.2 }, .{ 11.2, 8 }, .{ 19.2, 8 }, .{ 27.2, 8 } });
    // Advances are made for whole 64ths of a pixel.
    var glyphs = l.shaper(new, 16.01, "A");
    try testing.expectApproxEqAbs(11.2, (try glyphs.next()).?.advance, 0.001);
}

test "a ligature is one glyph for all its letters" {
    var fonts: Fonts = try .init(.{}, &.{.{ .ligature = true }});
    defer fonts.deinit();
    const l = &fonts.library;
    var glyphs = l.shaper(try l.select("Shapes", 400, false), 16, "AABAC");
    const expected = [_][3]usize{ .{ 1, 0, 1 }, .{ 4, 1, 3 }, .{ 1, 3, 4 }, .{ 3, 4, 5 } };
    for (expected) |e| {
        const glyph = (try glyphs.next()).?;
        try testing.expectEqual(e, [3]usize{ glyph.glyph, glyph.start, glyph.end });
    }
    try testing.expectEqual(null, try glyphs.next());
}

test "spacing follows every character and parts a ligature" {
    var fonts: Fonts = try .init(.{}, &.{.{ .ligature = true }});
    defer fonts.deinit();
    const l = &fonts.library;
    var glyphs = l.shaper(try l.select("Shapes", 400, false), 16, "AB\u{301} \u{A0}A");
    glyphs.letter_spacing = -2;
    glyphs.word_spacing = 5;
    // "B" is kerned, the mark takes no room, and neither space is in the font.
    const expected = [_]f32{ 0, 7.92, 16.32, 16.32, 27.32, 38.32 };
    for (expected) |x| try testing.expectApproxEqAbs(x, (try glyphs.next()).?.x, 0.001);
    try testing.expectEqual(null, try glyphs.next());
}

test "line metrics are whole pixels" {
    var fonts: Fonts = try .init(.{}, &.{.{}});
    defer fonts.deinit();
    const l = &fonts.library;
    const choice = try l.select("Shapes", 400, false);
    try testing.expectEqual(Library.LineMetrics{ .ascent = 13, .descent = 3, .line_gap = 2 }, (try l.lineMetrics(choice, 16)).?);
    try testing.expectEqual(Library.LineMetrics{ .ascent = 11, .descent = 3, .line_gap = 1 }, (try l.lineMetrics(choice, 14)).?);
}

test "the height of an x comes from the font, if it says one" {
    var fonts: Fonts = try .init(.{}, &.{ .{ .family = "Known", .x_height = 750 }, .{ .family = "Unknown" } });
    defer fonts.deinit();
    const l = &fonts.library;
    try testing.expectEqual(15, try l.xHeight(try l.select("Known", 400, false), 20));
    try testing.expectEqual(null, try l.xHeight(try l.select("Unknown", 400, false), 20));
}

const Files = struct {
    good: []const u8,
    loads: usize = 0,

    fn load(ctx: *anyopaque, allocator: std.mem.Allocator, path: []const u8) error{ OutOfMemory, Unreadable }![]u8 {
        const self: *Files = @ptrCast(@alignCast(ctx));
        self.loads += 1;
        if (std.mem.eql(u8, path, "gone")) return error.Unreadable;
        return allocator.dupe(u8, if (std.mem.eql(u8, path, "broken")) self.good[0..100] else self.good);
    }
};

test "font files are read once, when text needs them" {
    const good = try synthetic.build(testing.allocator, .{});
    defer testing.allocator.free(good);
    var files: Files = .{ .good = good };
    var l: Library = .init(testing.allocator, .{ .loader = .{ .ctx = &files, .load = Files.load } });
    defer l.deinit();
    for ([_][]const u8{ "gone", "broken", "good" }) |path| {
        var description: describe.Description = .{};
        @memcpy(description.names[0].bytes[0..path.len], path);
        description.names[0].len = @intCast(path.len);
        try l.addPath(path, 0, description);
    }
    const choice = try l.select("gone, broken, good", 400, false);
    try testing.expectEqual(0, files.loads);
    for (0..2) |_| {
        try testing.expectEqual(2, (try l.find(choice, 'A')).?.use.face);
        try testing.expectEqual(3, files.loads);
    }
    // A list without a usable font takes what there is.
    const gone = try l.select("gone", 400, false);
    var glyphs = l.shaper(gone, 16, "A");
    try testing.expectEqual(2, (try glyphs.next()).?.use.face);
}

test "a font without the character x still has lines" {
    const good = try synthetic.build(testing.allocator, .{});
    defer testing.allocator.free(good);
    var files: Files = .{ .good = good };
    var l: Library = .init(testing.allocator, .{ .loader = .{ .ctx = &files, .load = Files.load } });
    defer l.deinit();
    var description: describe.Description = .{};
    @memcpy(description.names[0].bytes[0..4], "gone");
    description.names[0].len = 4;
    try l.addPath("gone", 0, description);
    try testing.expectEqual(null, try l.lineMetrics(try l.select("gone", 400, false), 16));
    var both: Library = .init(testing.allocator, .{ .loader = .{ .ctx = &files, .load = Files.load } });
    defer both.deinit();
    try both.addPath("gone", 0, description);
    try both.addBytes(good);
    const choice = try both.select("gone", 400, false);
    var glyphs = both.shaper(choice, 16, "A");
    try testing.expectEqual(1, (try glyphs.next()).?.use.face);
    try testing.expectEqual(13, (try both.lineMetrics(choice, 16)).?.ascent);
}

test "without fonts there are no glyphs" {
    var l: Library = .init(testing.allocator, .{});
    defer l.deinit();
    try l.addBytes("not a font");
    const choice = try l.select("serif", 400, false);
    var glyphs = l.shaper(choice, 16, "text");
    try testing.expectEqual(null, try glyphs.next());
    try testing.expectEqual(null, try l.lineMetrics(choice, 16));
}

fn drawText(allocator: std.mem.Allocator, bytes: []const u8) !void {
    var l: Library = .init(allocator, .{ .families = .{ .fallback = &.{"Shapes"} } });
    defer l.deinit();
    l.glyphs.max_entries = 2;
    try l.addBytes(bytes);
    const choice = try l.select("Shapes, serif", 700, true);
    for (0..2) |_| {
        var glyphs = l.shaper(choice, 16, "ABC\u{1F600}?");
        while (try glyphs.next()) |g| {
            _ = try l.mask(g.use, g.glyph, 16, 1);
            _ = try l.mask(.{ .face = g.use.face }, g.glyph, 16, 1);
        }
    }
}

test "text drawing survives running out of memory at any point" {
    const bytes = try synthetic.build(testing.allocator, .{ .ligature = true, .pair_table = true });
    defer testing.allocator.free(bytes);
    try testing.checkAllAllocationFailures(testing.allocator, drawText, .{bytes});
}

test "a damaged font draws something or nothing" {
    const bytes = try synthetic.build(testing.allocator, .{ .ligature = true, .pair_table = true });
    defer testing.allocator.free(bytes);
    var random: std.Random.DefaultPrng = .init(7);
    const damaged = try testing.allocator.alloc(u8, bytes.len);
    defer testing.allocator.free(damaged);
    for (0..400) |_| {
        @memcpy(damaged, bytes);
        for (0..1 + random.random().uintLessThan(usize, 6)) |_| {
            // The table directory stays, or most damage would go unread.
            const at = random.random().intRangeLessThan(usize, 12 + 16 * 12, bytes.len);
            damaged[at] = random.random().int(u8);
        }
        try drawText(testing.allocator, damaged);
    }
}

test "a family that is not installed is replaced as its name asks" {
    var fonts: Fonts = try .init(.{ .families = .{
        .sans_serif = &.{ "Wide", "Plain" },
        .standard = &.{"Paper"},
        .fallback = &.{ "Missing", "Plain" },
        .stand_ins = &.{ .{ "Wide", &.{ "Missing", "Broad" } }, .{ "Paper", &.{"Sheet"} } },
        .whole_pixels = true,
    } }, &.{ .{ .family = "Broad" }, .{ .family = "Plain" } });
    defer fonts.deinit();
    const asked = [_]struct { []const u8, library.Use }{
        .{ "wide", .{ .face = 0 } },
        .{ "Nowhere, Wide, Plain", .{ .face = 0 } },
        .{ "sans-serif", .{ .face = 0 } },
        .{ "Plain", .{ .face = 1 } },
        .{ "Nowhere, 'Paper'", .{ .face = 1, .whole = true } },
        .{ "", .{ .face = 1, .whole = true } },
    };
    for (asked) |c| try testing.expectEqual(c[1], try fonts.faceOf(c[0], 400, false));

    var standard: Fonts = try .init(.{ .families = .{
        .standard = &.{"Paper"},
        .fallback = &.{"Plain"},
        .stand_ins = &.{.{ "Paper", &.{"Sheet"} }},
        .whole_pixels = true,
    } }, &.{ .{ .family = "Plain" }, .{ .family = "Sheet" } });
    defer standard.deinit();
    try testing.expectEqual(library.Use{ .face = 1 }, try standard.faceOf("Nowhere", 400, false));
}

test "letters of a font that was not asked for stand on whole pixels" {
    // At 13 pixels A is 9.1 wide, B 8.45, and B follows A 1.04 closer.
    for ([_]?synthetic.Instructions{ null, .{ .font = &.{0x18} } }) |instructions| {
        var fonts: Fonts = try .init(.{ .families = .{ .whole_pixels = true } }, &.{.{ .instructions = instructions }});
        defer fonts.deinit();
        const cases = [_]struct { []const u8, [3]f32 }{ .{ "Nowhere", .{ 9, 8, 16 } }, .{ "Shapes", .{ 9.1, 8.06, 16.51 } } };
        for (cases) |c| {
            var glyphs = fonts.library.shaper(try fonts.library.select(c[0], 400, false), 13, "AB");
            const a = (try glyphs.next()).?;
            const b = (try glyphs.next()).?;
            for (c[1], [_]f32{ a.advance, b.x, b.x + b.advance }) |want, got| try testing.expectApproxEqAbs(want, got, 0.001);
        }
    }
}

test "a font's instructions shape its letters, but not slanted ones" {
    var fonts: Fonts = try .init(.{ .families = .{ .fallback = &.{"Shapes"}, .whole_pixels = true } }, &.{.{
        .instructions = .{
            .font = &.{0x18},
            // Rounds the upper corners.
            .box = &.{ 0x00, 0xB0, 1, 0x2F, 0xB0, 0, 0x2F, 0x30 },
        },
    }});
    defer fonts.deinit();
    const upright = try fonts.faceOf("Nowhere", 400, false);
    const slanted = try fonts.faceOf("Nowhere", 400, true);
    try testing.expect(slanted.oblique);
    // 8.4 pixels high; the instructions make that 8.
    try testing.expectEqual(8, (try fonts.library.mask(upright, 1, 12, 0)).height);
    try testing.expectEqual(9, (try fonts.library.mask(slanted, 1, 12, 0)).height);
    // More sizes than are kept.
    for (0..80) |i| _ = try fonts.library.mask(upright, 1, 8 + @as(f32, @floatFromInt(i)) / 4, 0);
    try testing.expectEqual(8, (try fonts.library.mask(upright, 1, 12, 0)).height);
}

test "weights are tried in the order of CSS" {
    const cases = [_]struct { [2]u16, u16, u16 }{
        .{ .{ 300, 500 }, 400, 1 },
        .{ .{ 300, 600 }, 400, 0 },
        .{ .{ 400, 600 }, 500, 0 },
        .{ .{ 100, 400 }, 300, 0 },
        .{ .{ 400, 900 }, 300, 0 },
        .{ .{ 500, 900 }, 600, 1 },
        .{ .{ 400, 500 }, 700, 1 },
    };
    for (cases) |c| {
        errdefer std.debug.print("{d} of {any}\n", .{ c[1], c[0] });
        var fonts: Fonts = try .init(.{}, &.{ .{ .weight = c[0][0] }, .{ .weight = c[0][1] } });
        defer fonts.deinit();
        try testing.expectEqual(c[2], (try fonts.faceOf("Shapes", c[1], false)).face);
    }
}

test "every library has a number of its own" {
    var first: Library = .init(testing.allocator, .{});
    const serial = first.serial;
    first.deinit();
    first = .init(testing.allocator, .{});
    defer first.deinit();
    try testing.expect(first.serial != serial);
}

test "what is remembered of one glyph is not taken for another's" {
    var fonts: Fonts = try .init(.{}, &.{.{ .ligature = true }});
    defer fonts.deinit();
    const loaded = (try fonts.library.loadedFace(0)).?;
    // These share a place.
    for (0..2) |_| {
        try testing.expectEqual(-80, loaded.kern(1, 2));
        try testing.expectEqual(0, loaded.kern(1, 1026));
        try testing.expectEqual(-80, loaded.kern(1, 2));
        try testing.expectEqual(0, loaded.kern(1025, 2));
        try testing.expect(loaded.startsLigature(1));
        try testing.expect(!loaded.startsLigature(257));
    }
}

test "sizes without sense give metrics, widths and masks" {
    var fonts: Fonts = try .init(.{}, &.{.{ .family = "Plain" }});
    defer fonts.deinit();
    const choice = try fonts.library.select("Plain", 700, true);
    const plain = try fonts.library.select("Plain", 400, false);
    for ([_]f32{ 0, -1, 1e-40, 5000, 3.4e7, 2e9, -2e9, std.math.floatMax(f32), std.math.inf(f32), -std.math.inf(f32), std.math.nan(f32) }) |size| {
        for ([_]u32{ choice, plain }) |c| {
            _ = try fonts.library.lineMetrics(c, size);
            var shaper = fonts.library.shaper(c, size, "AB A");
            while (try shaper.next()) |glyph| {
                for ([_]bool{ false, true }) |whole| {
                    var use = glyph.use;
                    use.whole = whole;
                    _ = try fonts.library.advance(use, glyph.glyph, size);
                    const mask = try fonts.library.mask(use, glyph.glyph, size, 3);
                    if (!(size > 0 and size <= 4000)) try testing.expectEqual(0, mask.pixels.len);
                }
            }
        }
    }
}
