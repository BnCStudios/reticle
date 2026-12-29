const std = @import("std");
const font = @import("font");
const pdf = @import("root.zig");
const render = @import("render");
const Reader = @import("tests_reader.zig").Reader;

const testing = std.testing;

/// A page of 100 by 100 pixels, one point each, with the small font for tests.
const Sheet = struct {
    arena: std.heap.ArenaAllocator,
    library: render.FontLibrary,
    page: render.PageContext,

    const plain: pdf.Options = .{ .paper = .{ .width = 120, .height = 120 }, .margins = .all(10) };

    fn init(self: *Sheet, html: []const u8) !void {
        return self.initWith(testing.allocator, html);
    }

    fn initWith(self: *Sheet, gpa: std.mem.Allocator, html: []const u8) !void {
        self.arena = .init(testing.allocator);
        errdefer self.arena.deinit();
        const bytes = try font.synthetic.build(self.arena.allocator(), .{ .capitals = true, .ellipsis = true, .ligature = true });
        self.library = .init(testing.allocator, .{ .families = .{ .serif = &.{"Shapes"}, .fallback = &.{"Shapes"} } });
        errdefer self.library.deinit();
        try self.library.addBytes(bytes);
        const text = try std.mem.concat(self.arena.allocator(), u8, &.{ "<!doctype html><style>body { margin: 0; font-size: 10px; line-height: 10px }</style>", html });
        self.page = try render.buildPage(gpa, text, .{ .viewport_width = 100, .viewport_height = 100, .fonts = &self.library });
    }

    fn deinit(self: *Sheet) void {
        self.page.deinit();
        self.library.deinit();
        self.arena.deinit();
    }

    fn print(self: *Sheet, options: pdf.Options, pages: usize) !Reader {
        var out: std.Io.Writer.Allocating = .init(self.arena.allocator());
        const result = try pdf.write(testing.allocator, &self.page, options, &out.writer);
        try testing.expectEqual(pdf.Result{ .pages = pages, .truncated = false }, result);
        const reader: Reader = try .init(self.arena.allocator(), out.written());
        try testing.expectEqual(pages, reader.pageCount());
        return reader;
    }
};

fn expectPart(text: []const u8, part: []const u8) !void {
    if (std.mem.find(u8, text, part) != null) return;
    std.debug.print("{s}\nhas no\n{s}\n", .{ text, part });
    return error.TestUnexpectedResult;
}

fn expectNoPart(text: []const u8, part: []const u8) !void {
    if (std.mem.find(u8, text, part) == null) return;
    std.debug.print("{s}\nhas\n{s}\n", .{ text, part });
    return error.TestUnexpectedResult;
}

inline fn repeated(comptime text: []const u8, comptime times: usize) []const u8 {
    return comptime blk: {
        var out: []const u8 = "";
        for (0..times) |_| out = out ++ text;
        break :blk out;
    };
}

test "text is text, with a font that holds its glyphs" {
    var sheet: Sheet = undefined;
    try sheet.init("<p style=\"margin: 0\">ABC A</p><p style=\"margin: 0; color: #ff0000; text-decoration: underline\">C</p>");
    defer sheet.deinit();
    const reader = try sheet.print(Sheet.plain, 1);
    // AB is one glyph.
    try testing.expectEqualStrings("ABC A\nC\n", try reader.textOf(0));
    const drawn = try reader.drawing(0);
    try expectPart(drawn, "1 0 0 -1 10 110 cm\n");
    try expectPart(drawn, "1 0 0 rg\nBT /F0 10 Tf\n1 0 0 -1 0 ");
    try expectPart(drawn, "1 0 0 rg\n0 ");
    const outer = try reader.named(reader.object(1), "/F0 ");
    try expectPart(outer, "/BaseFont/AAAAAA+Shapes/Encoding/Identity-H");
    const inner = try reader.named(outer, "/DescendantFonts[");
    const file = try reader.stream(try reader.named(try reader.named(inner, "/FontDescriptor "), "/FontFile2 "));
    try testing.expect(std.mem.startsWith(u8, file, "\x00\x01\x00\x00"));
    // The letters have glyphs. The font lacks the space.
    const places = try reader.stream(try reader.named(inner, "/CIDToGIDMap "));
    try testing.expectEqual(0, std.mem.readInt(u16, places[0..2], .big));
    for ([_]usize{ 1, 2, 4 }) |code| try testing.expect(std.mem.readInt(u16, places[code * 2 ..][0..2], .big) > 0);
}

test "vertical lines" {
    var sheet: Sheet = undefined;
    try sheet.init("<p style=\"margin: 0; writing-mode: vertical-lr\">AC</p><p style=\"margin: 0; writing-mode: vertical-lr; text-orientation: upright\">AC</p>");
    defer sheet.deinit();
    const reader = try sheet.print(Sheet.plain, 1);
    // One is a line on its side, the other one has each letter below the one before.
    try testing.expectEqualStrings("AC\nA\nC\n", try reader.textOf(0));
    try expectPart(try reader.drawing(0), "q\n0 1 -1 0 ");
}

test "the same page gives the same bytes and stays as it is" {
    var sheet: Sheet = undefined;
    try sheet.init("<div style=\"height: 250px; background: linear-gradient(red, blue)\">ABC</div>");
    defer sheet.deinit();
    // The window of the engine is smaller than the document.
    const root = &sheet.page.tree.nodes.items[sheet.page.tree.root];
    root.style.overflow_y = .auto;
    root.geom.padding.h = 100;
    root.geom.scroll_size.h = 250;
    try testing.expect(try render.scrollPage(&sheet.page, 0, 0, 40));
    var before: render.Framebuffer = try .init(testing.allocator, 100, 100);
    defer before.deinit();
    try render.rasterize(&sheet.page, &before, .white);
    const first = try sheet.print(Sheet.plain, 3);
    const second = try sheet.print(Sheet.plain, 3);
    try testing.expectEqualStrings(first.bytes, second.bytes);
    try expectNoPart(first.bytes, "Date");
    var after: render.Framebuffer = try .init(testing.allocator, 100, 100);
    defer after.deinit();
    try render.rasterize(&sheet.page, &after, .white);
    try testing.expectEqualSlices(u8, before.pixels, after.pixels);
}

test "pages end between lines and before pictures" {
    var sheet: Sheet = undefined;
    // The tenth line would be cut at 100.
    try sheet.init("<div style=\"height: 5px\"></div>" ++ repeated("A<br>", 9) ++ repeated("B<br>", 10) ++ "C" ++
        "<div style=\"height: 60px\"></div><canvas style=\"display: block; width: 50px; height: 50px\"></canvas>");
    defer sheet.deinit();
    const reader = try sheet.print(Sheet.plain, 4);
    try testing.expectEqualStrings(repeated("A\n", 9), try reader.textOf(0));
    try testing.expectEqualStrings(repeated("B\n", 10), try reader.textOf(1));
    try testing.expectEqualStrings("C\n", try reader.textOf(2));
    try testing.expectEqualStrings("", try reader.textOf(3));
}

test "rows of a table stay whole and boxes that go on fill the page" {
    var sheet: Sheet = undefined;
    try sheet.init("<body style=\"background: #0000ff\"><div style=\"background: #00ff00\"><div style=\"height: 94px\"></div>" ++
        "<div style=\"background: #ff0000; height: 12px\"></div><div style=\"height: 100px\"></div></div>");
    defer sheet.deinit();
    const reader = try sheet.print(Sheet.plain, 3);
    const first = try reader.drawing(0);
    try expectPart(first, "0 0 100 100 re\nW n\n0 0 1 rg\n0 0 100 206 re\nf\n0 1 0 rg\n0 0 100 206 re\nf\n");
    try expectNoPart(first, "1 0 0 rg");
    try expectPart(try reader.drawing(1), "1 0 0 rg\n0 0 100 12 re\nf\n");
    // The green box ends here, the blue page does not.
    try expectPart(try reader.drawing(2), "0 0 1 rg\n0 -194 100 294 re\nf\n0 1 0 rg\n0 -194 100 206 re\nf\n");
}

test "boxes are shapes" {
    var sheet: Sheet = undefined;
    try sheet.init(
        \\<div style="position: absolute; left: 10px; top: 20px; width: 30px; height: 40px; background: #00ff00"></div>
        \\<div style="position: absolute; left: 50px; top: 20px; width: 20px; height: 20px; border: 2px solid #0000ff; border-radius: 5px"></div>
        \\<div style="position: absolute; left: 50px; top: 60px; width: 20px; height: 20px; border-top: 2px dashed #0000ff"></div>
        \\<div style="position: absolute; left: 5px; top: 80px; width: 9px; height: 9px; background: #ff0000; opacity: 0.4; mix-blend-mode: multiply"></div>
        \\<div style="position: absolute; left: 0; top: 0; width: 9px; height: 9px; background: #ff0000; transform: rotate(90deg)"></div>
    );
    defer sheet.deinit();
    const reader = try sheet.print(Sheet.plain, 1);
    const drawn = try reader.drawing(0);
    try expectPart(drawn, "0 1 0 rg\n10 20 30 40 re\nf\n");
    try expectPart(drawn, "0 0 1 rg\n55 20 m\n");
    try expectPart(drawn, "f*\n");
    try expectPart(drawn, "0 0 1 RG\n2 w\n[");
    try expectPart(drawn, "q\n/A102 gs\n/Bmultiply gs\n/X0 Do Q\n");
    try expectPart(drawn, "q\n0 1 -1 0 9 0 cm\n1 0 0 rg\n0 0 9 9 re\nf\nQ\n");
    try expectPart(try reader.stream(try reader.named(reader.page(0), "/X0 ")), "5 80 9 9 re");
    try expectNoPart(reader.bytes, "/Subtype/Image");
    try expectPart(reader.object(2), "/A102<</ca 0.4/CA 0.4>>");

    var without = Sheet.plain;
    without.background = false;
    try expectNoPart(try (try sheet.print(without, 1)).drawing(0), " rg\n10 20 30 40 re");
}

test "borders that look raised, and those that cells of a table share" {
    var sheet: Sheet = undefined;
    try sheet.init(
        \\<div style="width: 40px; height: 20px; border: 6px ridge #800000"></div>
        \\<table style="border-collapse: collapse"><tr><td style="width: 20px; height: 10px; padding: 0; border: 2px solid #0000ff"><td style="width: 20px; padding: 0; border: 2px dashed #00ff00"></table>
    );
    defer sheet.deinit();
    for ([_]bool{ true, false }) |background| {
        var options = Sheet.plain;
        options.background = background;
        const reader = try sheet.print(options, 1);
        const drawn = try reader.drawing(0);
        // The outer line at the left is lit, the inner one is dark, and the corners are cut off.
        const lit = "0.831 0 0 rg\n";
        const dark = "0.173 0 0 rg\n";
        try expectPart(drawn, lit ++ "0 0 m\n52 0 l\n49.5 3 l\n2.5 3 l\nh\nf\n");
        try expectPart(drawn, dark ++ "2.5 3 m\n49.5 3 l\n46.5 6 l\n5.5 6 l\nh\nf\n");
        try expectPart(drawn, lit ++ "0 0 m\n0 32 l\n3 29 l\n3 3 l\nh\nf\n");
        // The solid lines are shared, the others are dashed.
        try expectPart(drawn, "0 0 1 rg\n0 32 ");
        try expectPart(drawn, "0 1 0 RG\n2 w\n[");
        try expectNoPart(reader.bytes, "/Subtype/Image");
    }
}

test "what has no other form becomes a picture of that part" {
    var sheet: Sheet = undefined;
    try sheet.init(
        \\<div style="position: absolute; left: 10px; top: 20px; width: 30px; height: 40px; background: linear-gradient(#ff0000, #ff0000)"></div>
        \\<div style="margin-top: 170px; width: 30px; height: 20px; filter: grayscale(1); background: #ff0000"></div>
    );
    defer sheet.deinit();
    const reader = try sheet.print(Sheet.plain, 2);
    try expectPart(try reader.drawing(0), "q\n10 20 30 40 re\nW n\nq\n30 0 0 -40 10 60 cm\n/X0 Do Q\nQ\n");
    const picture = try reader.named(reader.page(0), "/X0 ");
    try expectPart(picture, "/Width 30/Height 40/");
    const pixels = try reader.stream(picture);
    try testing.expectEqualSlices(u8, "\x02\xff\x00\x00\xff\x00\x00", pixels[0..7]);
    try expectNoPart(try reader.drawing(0), "/X1");
    try expectPart(try reader.drawing(1), "/X1 Do");
}

test "a picture is in the document once" {
    const gpa = testing.allocator;
    const png = try render.encodePng(gpa, 4, 2, &@as([4 * 2 * 4]u8, @splat(255)));
    defer gpa.free(png);
    const html = try std.fmt.allocPrint(gpa, "<style>img {{ display: block }} div {{ width: 8px; height: 2px; background: url(\"data:image/png;base64,{b64}\") }}</style>" ++
        "<img style=\"width: 40px; height: 20px\" src=\"data:image/png;base64,{b64}\"><div></div>", .{ png, png });
    defer gpa.free(html);
    var sheet: Sheet = undefined;
    try sheet.init(html);
    defer sheet.deinit();
    const reader = try sheet.print(Sheet.plain, 1);
    const drawn = try reader.drawing(0);
    try expectPart(drawn, "q\n40 0 0 -20 0 20 cm\n/X0 Do Q\n");
    // Two of them fill the box.
    try testing.expectEqual(2, std.mem.count(u8, drawn, "q\n4 0 0 -2 "));
    try testing.expect(std.mem.count(u8, reader.bytes, "/Subtype/Image") == 1);
}

fn resolve(ctx: *anyopaque, arena: std.mem.Allocator, href: []const u8) anyerror!?pdf.Target {
    const calls: *usize = @ptrCast(@alignCast(ctx));
    calls.* += 1;
    if (std.mem.eql(u8, href, "same#end")) return .{ .place = "end" };
    return .{ .address = try std.mem.concat(arena, u8, &.{ if (std.mem.startsWith(u8, href, "javascript:")) "" else "https://a.example/", href }) };
}

test "links lead to addresses and to places" {
    var sheet: Sheet = undefined;
    try sheet.init(
        \\<style>a { display: block; height: 10px }</style>
        \\<a href="(b)">A <b>A</b></a><a href="#end">A</a><a href="same#end">A</a><a href="#gone">A</a><a href="javascript:alert(1)">A</a>
        \\<div style="height: 200px"></div><p id="end" style="margin: 0">C</p>
    );
    defer sheet.deinit();
    var calls: usize = 0;
    var options = Sheet.plain;
    options.links = .{ .ctx = &calls, .resolve = resolve };
    const reader = try sheet.print(options, 3);
    const page = reader.page(0);
    try expectPart(page, "/Rect[10 100 110 110 ]/A<</S/URI/URI(https://a.example/\\(b\\))>>");
    try testing.expectEqual(1, std.mem.count(u8, page, "/URI("));
    // The document says where the third page is.
    try testing.expectEqual(2, std.mem.count(u8, page, "/Dest[6 0 R/XYZ null "));
    try testing.expectEqual(3, std.mem.count(u8, page, "/Subtype/Link"));
    try testing.expectEqual(3, calls);
}

test "paper, margins and limits" {
    try testing.expectEqual(.{ 794, 1122 }, .{ (try (pdf.Options{ .margins = .all(0) }).window(1)).width, (try (pdf.Options{ .margins = .all(0) }).window(1)).height });
    try testing.expectEqual(408, (try (pdf.Options{ .paper = .letter, .margins = .all(0) }).window(2)).width);
    for ([_]f32{ 60, -1, std.math.nan(f32) }) |margin| {
        var options = Sheet.plain;
        options.margins = .all(margin);
        try testing.expectError(error.InvalidPaper, options.window(1));
    }
    try testing.expectError(error.InvalidPaper, Sheet.plain.window(0));

    var sheet: Sheet = undefined;
    try sheet.init("<html lang=\"de\"><div style=\"height: 1000px; background: #ff0000\"></div>");
    defer sheet.deinit();
    var options = Sheet.plain;
    options.title = "Gr\u{fc}n";
    const reader = try sheet.print(options, 10);
    try expectPart(reader.bytes, "/Lang(de)");
    try expectPart(reader.bytes, "/Title<FEFF0047007200FC006E>");
    options.max_pages = 4;
    var out: std.Io.Writer.Discarding = .init(&.{});
    try testing.expectEqual(pdf.Result{ .pages = 4, .truncated = true }, try pdf.write(testing.allocator, &sheet.page, options, &out.writer));
    options.max_bytes = 500;
    try testing.expectError(error.PdfTooLarge, pdf.write(testing.allocator, &sheet.page, options, &out.writer));
}

test "numbers that no paper has room for" {
    var sheet: Sheet = undefined;
    try sheet.init(
        \\<div style="width: 1e30px; height: 1e30px; border: 1e20px solid red; border-radius: 1e30px; box-shadow: 1e30px 0 0 1e30px red">A</div>
        \\<div style="transform: scale(1e30) rotate(1deg); letter-spacing: -1e30px">ABC</div>
        \\<div style="transform: scale(0)">ABC</div><div style="font-size: 1e30px">A</div>
    );
    defer sheet.deinit();
    var options = Sheet.plain;
    options.max_pages = 5;
    var out: std.Io.Writer.Allocating = .init(sheet.arena.allocator());
    _ = try pdf.write(testing.allocator, &sheet.page, options, &out.writer);
    const reader: Reader = try .init(sheet.arena.allocator(), out.written());
    for (0..reader.pageCount()) |i| {
        const drawn = try reader.drawing(i);
        for ([_][]const u8{ "nan", "inf", "e+" }) |word| try expectNoPart(drawn, word);
    }
}

test "without memory the page can be made again" {
    var failing: testing.FailingAllocator = undefined;
    var at: usize = 0;
    while (true) : (at += 1 + at / 8) {
        var sheet: Sheet = undefined;
        try sheet.init("<p>ABC</p><div style=\"height: 90px; background: linear-gradient(red, blue); opacity: 0.5\"><a href=\"#x\">A</a></div>");
        defer sheet.deinit();
        failing = .init(testing.allocator, .{ .fail_index = at });
        var out: std.Io.Writer.Discarding = .init(&.{});
        _ = pdf.write(failing.allocator(), &sheet.page, Sheet.plain, &out.writer) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        break;
    }
    try testing.expect(at > 20);
}
