//! Text with its fonts, so that a reader can select and search it.

const std = @import("std");
const font_mod = @import("font");
const layout = @import("layout");
const render = @import("render");
const fonts_mod = @import("fonts.zig");
const painter_mod = @import("painter.zig");
const plan = @import("plan.zig");

const Color = layout.Color;
const Error = painter_mod.Error;
const Painter = painter_mod.Painter;
const Rect = layout.Rect;

/// What stands for a letter of a password.
const bullet = "\u{2022}";

/// Glyphs in the order of the page, from left to right.
const Run = struct {
    glyphs: []const font_mod.Glyph,
    text: []const u8,
    size: f32,
    x: f32,
    baseline: f32,
};

pub fn draw(to: *Painter, original: render.RenderCommand) Error!void {
    var command = original;
    const size = command.font.size;
    if (!(size > 0 and std.math.isFinite(size)) or command.text.len == 0) return;
    if (!to.background) command.color = darkened(command.color);
    const page = to.page;
    const extra = page.nodeExtra(command.node_id);
    const fonts = if (to.fonts) |*fonts| fonts else return paintPixels(to, command, extra);

    var arena: std.heap.ArenaAllocator = .init(to.gpa);
    defer arena.deinit();
    const measurer = page.textMeasurer();
    const stands = command.line.isVertical();
    const ellipsis = "\u{2026}";
    const cut = render.placing.ellipsis(measurer, ellipsis, command.text, command.rect.x, command.font, if (stands) command.rect.h else command.rect.w, command.ellipsis_max_x);
    if (cut.prefix_len == 0 and !cut.append_ellipsis) return;
    const pieces = if (stands)
        try standing(arena.allocator(), fonts, command, measurer)
    else pieces: {
        var both: std.ArrayList(Piece) = .empty;
        try both.append(arena.allocator(), .{ .run = try shape(arena.allocator(), fonts, command.font, command.text[0..cut.prefix_len], command.rect.x, command.baseline) });
        if (cut.append_ellipsis) {
            const x = command.rect.x + measurer.clusterX(command.text, cut.prefix_len, command.font);
            try both.append(arena.allocator(), .{ .run = try shape(arena.allocator(), fonts, command.font, ellipsis, x, command.baseline) });
        }
        break :pieces both.items;
    };
    try fonts.library.checkMemory();
    for (pieces) |piece| for (piece.run.glyphs) |glyph| {
        if (try fonts.get(to.arena, glyph.use.face) == null) return paintPixels(to, command, extra);
    };

    if (extra) |ex| if (to.background) {
        const shadows = page.getTextShadows(ex.text_shadows);
        var i = shadows.len;
        while (i > 0) {
            i -= 1;
            const shadow = shadows[i];
            if (shadow.color.a == 0) continue;
            if (shadow.blur_radius > 0) {
                var behind = command;
                behind.color = .transparent;
                var only: render.NodePaintExtra = .{ .text_shadows = ex.text_shadows };
                only.text_shadows.start += @intCast(i);
                only.text_shadows.len = 1;
                var place = plan.grown(command.rect, 2 * shadow.blur_radius + size + 4);
                place.x += shadow.offset_x;
                place.y += shadow.offset_y;
                try to.paintPixels(place, .{ .one = .{ .command = behind, .extra = only } });
            } else for (pieces) |piece| try drawPiece(to, piece, shadow.offset_x, shadow.offset_y, shadow.color);
        }
    };
    for (pieces) |piece| try drawPiece(to, piece, 0, 0, command.color);

    const lines = if (extra) |ex| ex.text_decoration else return;
    const color = if (to.background) lines.color orelse command.color else darkened(lines.color orelse command.color);
    if (!lines.any() or color.a == 0 or !(cut.rendered_width > 0)) return;
    const thickness = if (lines.thickness > 0) lines.thickness else @max(1, size / 14);
    try to.content.op("q", .{});
    if (stands) try to.content.matrix(turnInto(command, measurer), "cm");
    const x, const baseline = if (stands) .{ 0, 0 } else .{ command.rect.x, command.baseline };
    try to.setOpacity(@as(f32, @floatFromInt(color.a)) / 255);
    try to.content.fillColor(color);
    for ([_]struct { bool, f32 }{
        .{ lines.underline, @max(1, size * 0.12) },
        .{ lines.line_through, -0.3 * size },
        .{ lines.overline, -0.8 * size },
    }) |one| if (one[0]) {
        try to.content.rect(.{ .x = x, .y = baseline + one[1], .w = cut.rendered_width, .h = thickness });
    };
    try to.content.op("f Q", .{});
}

/// Letters beside each other, which can lie on their side as a whole.
const Piece = struct { run: Run, turn: ?render.Affine2D = null };

fn drawPiece(to: *Painter, piece: Piece, dx: f32, dy: f32, color: Color) Error!void {
    var run = piece.run;
    if (piece.turn) |turn| {
        try to.content.op("q", .{});
        try to.content.matrix(render.Affine2D.translation(dx, dy).multiply(turn), "cm");
        try drawRun(to, run, color);
        return to.content.op("Q", .{});
    }
    run.x += dx;
    run.baseline += dy;
    try drawRun(to, run, color);
}

/// From a line that lies to the vertical one of `command`: x runs along it, and y is 0 at its baseline.
fn turnInto(command: render.RenderCommand, measurer: layout.TextMeasurer) render.Affine2D {
    const rect = command.rect;
    const ascent = measurer.measure("", command.font).ascent;
    return if (command.line == .sideways_lr)
        .{ .a = 0, .b = -1, .c = 1, .d = 0, .e = rect.x + ascent, .f = rect.y + rect.h }
    else
        .{ .a = 0, .b = 1, .c = -1, .d = 0, .e = rect.x + rect.w - ascent, .f = rect.y };
}

/// A vertical line: stretches of letters that lie on their side, and upright ones one by one.
fn standing(arena: std.mem.Allocator, fonts: *const fonts_mod.Fonts, command: render.RenderCommand, measurer: layout.TextMeasurer) error{OutOfMemory}![]const Piece {
    const rect = command.rect;
    const turn = turnInto(command, measurer);
    const ascent = measurer.measure("", command.font).ascent;
    var lying = command.font;
    lying.letters = .along;
    var out: std.ArrayList(Piece) = .empty;
    var stretches: render.placing.Stretches = .{ .text = command.text, .letters = command.font.letters };
    var along: f32 = 0;
    while (stretches.next()) |stretch| {
        if (!stretch.upright) {
            try out.append(arena, .{ .run = try shape(arena, fonts, lying, stretch.text, along, 0), .turn = turn });
            along += measurer.measure(stretch.text, lying).width;
            continue;
        }
        const all = try shape(arena, fonts, lying, stretch.text, 0, 0);
        var i: usize = 0;
        while (i < all.glyphs.len) {
            // A letter with its marks.
            var end = i + 1;
            while (end < all.glyphs.len and all.glyphs[end].joined) end += 1;
            const letter = all.glyphs[i];
            const spacing = lying.spacingAfter(stretch.text[letter.start]);
            var own = all;
            own.glyphs = all.glyphs[i..end];
            own.x = rect.x + (rect.w - letter.advance + spacing) / 2 - letter.x;
            own.baseline = rect.y + along + ascent;
            try out.append(arena, .{ .run = own });
            along += measurer.clusterX(stretch.text, letter.end, command.font) - measurer.clusterX(stretch.text, letter.start, command.font);
            i = end;
        }
    }
    return out.items;
}

/// For letters that must not be part of a document, or have no font at all.
fn paintPixels(to: *Painter, command: render.RenderCommand, extra: ?*const render.NodePaintExtra) Error!void {
    return to.paintPixels(plan.grown(command.rect, 2 * command.font.size), .{ .one = .{ .command = command, .extra = if (extra) |known| known.* else .{} } });
}

fn shape(arena: std.mem.Allocator, fonts: *const fonts_mod.Fonts, font: layout.TextFont, text: []const u8, x: f32, baseline: f32) error{OutOfMemory}!Run {
    var shaper = fonts.library.shaper(font.id, font.size, text);
    shaper.rtl = font.rtl;
    shaper.letter_spacing = font.letter_spacing;
    shaper.word_spacing = font.word_spacing;
    var glyphs: std.ArrayList(font_mod.Glyph) = .empty;
    while (try shaper.next()) |glyph| if (glyph.visible or !glyph.joined) try glyphs.append(arena, glyph);
    if (shaper.rtl) {
        std.mem.reverse(font_mod.Glyph, glyphs.items);
        for (glyphs.items) |*glyph| glyph.x = shaper.x - glyph.x - glyph.advance;
    }
    return .{ .glyphs = glyphs.items, .text = text, .size = font.size, .x = x, .baseline = baseline };
}

fn drawRun(to: *Painter, run: Run, color: Color) Error!void {
    if (color.a == 0 or run.glyphs.len == 0) return;
    const content = &to.content;
    try content.op("q", .{});
    try to.setOpacity(@as(f32, @floatFromInt(color.a)) / 255);
    try content.fillColor(color);
    var rest = run.glyphs;
    while (rest.len > 0) {
        const use = rest[0].use;
        var count: usize = 1;
        while (count < rest.len and std.meta.eql(rest[count].use, use)) count += 1;
        try drawPart(to, run, rest[0..count], use, color);
        rest = rest[count..];
    }
    try content.op("Q", .{});
}

/// Glyphs of one font.
fn drawPart(to: *Painter, run: Run, glyphs: []const font_mod.Glyph, use: font_mod.library.Use, color: Color) Error!void {
    const content = &to.content;
    const fonts = &to.fonts.?;
    const font = (try fonts.get(to.arena, use.face)).?;
    try content.print("BT /F{d} ", .{fonts.numberOf(font)});
    try content.op("Tf", .{run.size});
    if (use.bold) {
        // As wide as painting makes such letters.
        const t = std.math.clamp((run.size - 9) / (36 - 9), 0, 1);
        try content.strokeColor(color);
        try content.op("w 2 Tr", .{run.size * std.math.lerp(1.0 / 24.0, 1.0 / 32.0, t)});
    }
    // Letters stand upright although the y axis points down.
    try content.matrix(.{ .a = 1, .b = 0, .c = if (use.oblique) 0.25 else 0, .d = -1, .e = run.x + glyphs[0].x, .f = run.baseline }, "Tm");
    try content.print("[<", .{});
    // Where the next glyph would go by itself, in thousandths of the size.
    var at: f64 = 0;
    for (glyphs) |glyph| {
        const text = run.text[glyph.start..glyph.end];
        if (glyph.glyph == 0 and std.mem.eql(u8, text, bullet)) continue;
        const code = try font.codeOf(to.arena, glyph.glyph, if (glyph.visible) text else " ") orelse {
            to.truncated = true;
            continue;
        };
        const wanted = @as(f64, glyph.x - glyphs[0].x) * 1000 / run.size;
        const back = @round((at - wanted) * 10) / 10;
        if (@abs(back) >= 1) {
            try content.print("> ", .{});
            try content.number(back, 1);
            try content.print("<", .{});
            at -= back;
        }
        try content.print("{X:0>4}", .{code});
        at += @round(font.width(glyph.glyph) * 100) / 100;
    }
    try content.print(">] TJ{s} ET\n", .{if (use.bold) " 0 Tr" else ""});
    for (glyphs) |glyph| {
        if (glyph.glyph != 0 or !std.mem.eql(u8, run.text[glyph.start..glyph.end], bullet)) continue;
        // The font lacks it, so it is a circle, as on the screen.
        const wide = @max(2, run.size * 0.35);
        const rect: Rect = .{ .x = run.x + glyph.x + (glyph.advance - wide) / 2, .y = run.baseline - run.size * 0.36 - wide / 2, .w = wide, .h = wide };
        try content.box(rect, .uniform(wide / 2, wide, wide));
        try content.op("f", .{});
    }
}

/// Bright letters need a background. Without it they become dark, as Chrome does it.
fn darkened(color: Color) Color {
    var far: i32 = 0;
    for ([_]u8{ color.r, color.g, color.b }) |part| far += (255 - @as(i32, part)) * (255 - @as(i32, part));
    if (far > 65025) return color;
    if (color.r == 255 and color.g == 255 and color.b == 255) return .{ .r = 84, .g = 84, .b = 84, .a = color.a };
    const brightest = @as(f32, @floatFromInt(@max(color.r, color.g, color.b))) / 255;
    const by = @max(0, (brightest - 0.33) / brightest);
    return .{ .r = scaled(color.r, by), .g = scaled(color.g, by), .b = scaled(color.b, by), .a = color.a };
}

fn scaled(part: u8, by: f32) u8 {
    return @intFromFloat(@round(@as(f32, @floatFromInt(part)) * std.math.clamp(by, 0, 1)));
}

test darkened {
    try std.testing.expectEqual(Color{ .r = 84, .g = 84, .b = 84 }, darkened(.white));
    try std.testing.expectEqual(Color.black, darkened(.black));
    try std.testing.expectEqual(Color{ .r = 0, .g = 0, .b = 200 }, darkened(.{ .r = 0, .g = 0, .b = 200 }));
    try std.testing.expectEqual(Color{ .r = 171, .g = 171, .b = 0 }, darkened(.{ .r = 255, .g = 255, .b = 0 }));
}
