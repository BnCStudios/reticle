const std = @import("std");
const render = @import("render");

const testing = std.testing;
const FieldView = render.FieldView;
const FieldPosition = render.FieldPosition;

/// Without a font every character is 0.6 em wide, so 10 px here.
const style = "<!doctype html><style>body { margin: 0; } input, textarea { position: absolute; left: 20px; top: 20px; margin: 0; border: 0; padding: 0; font-size: 16.6666667px; line-height: 20px; height: 20px; color: #000000; background: #ffffff; }</style>";

const Laid = struct {
    page: render.PageContext,

    fn init(html: []const u8) !Laid {
        const source = try std.mem.concat(testing.allocator, u8, &.{ style, html });
        defer testing.allocator.free(source);
        return .{ .page = try render.buildPage(testing.allocator, source, .{ .viewport_width = 320, .viewport_height = 240 }) };
    }

    fn deinit(self: *Laid) void {
        self.page.deinit();
    }

    fn view(self: *Laid) FieldView {
        return FieldView.of(&self.page, self.page.findLayoutNodeById("f").?).?;
    }

    fn show(self: *Laid, start: u32, end: u32, caret: ?FieldPosition) !void {
        self.page.edit = .{ .field = self.view().field.dom, .start = start, .end = end, .caret = caret };
        try self.page.rebuildRenderList();
    }

    /// Checks everything drawn over the box of the field: `[x,y wxh]` for a filled box, and text.
    fn expectDrawn(self: *Laid, expected: []const u8) !void {
        var out: std.Io.Writer.Allocating = .init(testing.allocator);
        defer out.deinit();
        const editor = self.view().field.editor;
        for (self.page.render_list.commands.items) |cmd| {
            if (cmd.node_id != editor) continue;
            switch (cmd.kind) {
                .fill_rect => try out.writer.print("[{d:.0},{d:.0} {d:.0}x{d:.0}]", .{ cmd.rect.x, cmd.rect.y, cmd.rect.w, cmd.rect.h }),
                .draw_text => try out.writer.print("{d:.0},{d:.0}{s}{s};", .{ cmd.rect.x, cmd.rect.y, if (cmd.color.r == 255) "*" else ":", cmd.text }),
                else => {},
            }
        }
        try testing.expectEqualStrings(expected, out.written());
    }
};

test "the text of a field is drawn with its selection or caret" {
    const Case = struct { html: []const u8, selected: [2]u32, caret: ?FieldPosition = null, drawn: []const u8 };
    for ([_]Case{
        .{ .html = "<input id=f value='hello world'>", .selected = .{ 2, 4 }, .drawn = "[40,20 20x20]20,20:he;40,20*ll;60,20:o world;" },
        .{ .html = "<input id=f value='ab'>", .selected = .{ 2, 2 }, .caret = .{ .offset = 2 }, .drawn = "20,20:ab;[40,21 1x17]" },
        .{ .html = "<input id=f value='ab' style='caret-color: transparent'>", .selected = .{ 1, 1 }, .caret = .{ .offset = 1 }, .drawn = "20,20:ab;" },
        .{ .html = "<input id=f placeholder=hint>", .selected = .{ 0, 0 }, .caret = .{}, .drawn = "20,20:hint;[20,21 1x17]" },
        // One bullet for each character, however many units it has.
        .{ .html = "<input id=f type=password value='a\u{1f600}b'>", .selected = .{ 1, 3 }, .drawn = "[30,20 10x20]20,20:\u{2022};30,20*\u{2022};40,20:\u{2022};" },
        // The line feed counts as a space, and a line can hold nothing else.
        .{ .html = "<textarea id=f style='width: 100px; height: 100px'>ab\n\ncd</textarea>", .selected = .{ 1, 5 }, .drawn = "[30,20 20x20]20,20:a;30,20*b;[20,40 10x20][20,60 10x20]20,60*c;30,60:d;" },
        .{ .html = "<input id=f value='a\tb'>", .selected = .{ 0, 0 }, .drawn = "20,20:a;100,20:b;" },
    }) |case| {
        errdefer std.debug.print("html: {s}\n", .{case.html});
        var laid = try Laid.init(case.html);
        defer laid.deinit();
        try laid.show(case.selected[0], case.selected[1], case.caret);
        try laid.expectDrawn(case.drawn);
    }
}

test "a field finds the position under a point and the way between lines" {
    var laid = try Laid.init("<textarea id=f style='width: 100px; height: 60px'>first\nthe quick brown fox\n\nabcdefghijklmn</textarea>");
    defer laid.deinit();
    const view = laid.view();
    // first | the quick_ | brown fox | | abcdefghij | klmn
    const Hit = struct { [2]f32, FieldPosition };
    for ([_]Hit{
        .{ .{ 20, 25 }, .{ .offset = 0 } },
        .{ .{ 34, 25 }, .{ .offset = 1 } },
        .{ .{ 36, 25 }, .{ .offset = 2 } },
        .{ .{ 300, 25 }, .{ .offset = 5 } },
        .{ .{ -50, -50 }, .{ .offset = 0 } },
        .{ .{ 200, 45 }, .{ .offset = 16, .upstream = true } },
        .{ .{ 21, 65 }, .{ .offset = 16 } },
        .{ .{ 50, 900 }, .{ .offset = 40 } },
        .{ .{ std.math.nan(f32), 25 }, .{} },
        .{ .{ 21, std.math.inf(f32) }, .{ .offset = 37 } },
    }) |hit| {
        errdefer std.debug.print("point: {any}\n", .{hit[0]});
        try testing.expectEqual(hit[1], view.positionAt(hit[0][0], hit[0][1]));
    }

    const at: FieldPosition = .{ .offset = 13 };
    try testing.expectEqual(@as(f32, 70), view.columnOf(at));
    try testing.expectEqual(FieldPosition{ .offset = 5 }, view.vertical(at, -1, 70));
    try testing.expectEqual(FieldPosition{ .offset = 23 }, view.vertical(at, 1, 70));
    try testing.expectEqual(FieldPosition{ .offset = 26 }, view.vertical(at, 2, 70));
    try testing.expectEqual(FieldPosition{ .offset = 0 }, view.vertical(at, -2, 70));
    try testing.expectEqual(FieldPosition{ .offset = 41 }, view.vertical(at, std.math.maxInt(i64), 70));
    try testing.expectEqual(FieldPosition{ .offset = 6 }, view.lineStart(at));
    try testing.expectEqual(FieldPosition{ .offset = 16, .upstream = true }, view.lineEnd(at));
    try testing.expectEqual(FieldPosition{ .offset = 6 }, view.lineStart(view.lineEnd(at)));
    try testing.expectEqual(@as(i64, 2), view.linesOutOfParagraph(at, false));
    try testing.expectEqual(@as(i64, 1), view.linesOutOfParagraph(at, true));
    try testing.expectEqual(@as(i64, 0), view.linesOutOfParagraph(.{}, true));
    try testing.expectEqual(@as(i64, 0), view.linesOutOfParagraph(.{ .offset = 41 }, false));
}

test "a field scrolls no further than to show the caret" {
    var laid = try Laid.init("<input id=f value='0123456789' style='width: 60px'>");
    defer laid.deinit();
    const view = laid.view();
    try testing.expectEqual([2]f32{ 0, 0 }, view.scrollToShow(.{ 0, 0 }, .{ .offset = 5 }));
    try testing.expectEqual([2]f32{ 11, 0 }, view.scrollToShow(.{ 0, 0 }, .{ .offset = 7 }));
    try testing.expectEqual([2]f32{ 40, 0 }, view.scrollToShow(.{ 11, 0 }, .{ .offset = 10 }));
    try testing.expectEqual([2]f32{ 20, 0 }, view.scrollToShow(.{ 40, 0 }, .{ .offset = 2 }));
    try testing.expectEqual([2]f32{ 40, 0 }, view.setScroll(.{ 900, 900 }));
    try laid.show(10, 10, .{ .offset = 10 });
    // Only the characters that can be seen, and one more, are drawn.
    try laid.expectDrawn("20,20:456789;[79,21 1x17]");
    try testing.expectEqual(FieldPosition{ .offset = 4 }, view.positionAt(20, 25));

    var area = try Laid.init("<textarea id=f style='width: 100px; height: 60px'>0\n1\n2\n3\n4\n5</textarea>");
    defer area.deinit();
    const tall = area.view();
    try testing.expectEqual(@as(i64, 2), tall.pageLines());
    try testing.expectEqual([2]f32{ 0, 18 }, tall.scrollToShow(.{ 0, 0 }, .{ .offset = 7 }));
    try testing.expectEqual([2]f32{ 0, 60 }, tall.setScroll(.{ 0, 1e30 }));
    try area.show(0, 0, null);
    try area.expectDrawn("20,20:3;20,40:4;20,60:5;");
}

test "text of any bytes and size is laid out" {
    var text: [30_000]u8 = undefined;
    for (&text, 0..) |*c, i| c.* = "ab \t\xff\n\xe2x"[i * 7 % 8];
    const html = try std.fmt.allocPrint(testing.allocator, "<textarea id=f style='width: 1px; height: 60px'>{s}</textarea>", .{text[0..]});
    defer testing.allocator.free(html);
    var laid = try Laid.init(html);
    defer laid.deinit();
    const view = laid.view();
    var last: u32 = 0;
    var y: f32 = 25;
    while (y < 4000) : (y += 20) {
        const at = view.positionAt(21, y);
        try testing.expect(at.offset >= last);
        last = at.offset;
    }
    try testing.expect(last > 100);
    try laid.show(0, std.math.maxInt(u32), null);
}

test "a long word is broken without measuring it again for every line" {
    const text = try testing.allocator.alloc(u8, 200_000);
    defer testing.allocator.free(text);
    @memset(text, 'a');
    const html = try std.fmt.allocPrint(testing.allocator, "<textarea id=f style='width: 100px; height: 60px'>{s}</textarea>", .{text});
    defer testing.allocator.free(html);
    var laid = try Laid.init(html);
    defer laid.deinit();
    const lines = laid.view().field.lines;
    try testing.expectEqual(@as(usize, 20_000), lines.len);
    for (lines) |line| try testing.expectEqual(@as(usize, 10), line.end - line.start);
}

test "a press beside a tab finds the nearer end of it" {
    var laid = try Laid.init("<textarea id=f style='width: 200px'>a\tb</textarea>");
    defer laid.deinit();
    for ([_][2]f32{ .{ 12, 1 }, .{ 40, 1 }, .{ 50, 2 }, .{ 84, 2 }, .{ 86, 3 } }) |case| {
        errdefer std.debug.print("at {d}\n", .{case[0]});
        try testing.expectEqual(@as(u32, @intFromFloat(case[1])), laid.view().positionAt(20 + case[0], 25).offset);
    }
}

test "number and search fields show their buttons" {
    for ([_]struct { []const u8, f32, usize, ?render.FieldButton }{
        .{ "<input id=f type=number value=12 style='width: 60px'>", 73, 4, .up },
        .{ "<input id=f type=search value=ab style='width: 60px'>", 70, 20, .clear },
        .{ "<input id=f value=ab style='width: 60px'>", 73, 0, null },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var laid = try Laid.init(case[0]);
        defer laid.deinit();
        try testing.expectEqual(null, laid.view().buttonAt(case[1], 26));
        try laid.show(0, 0, null);
        const plain = laid.page.render_list.commands.items.len;
        for (laid.page.fields.items) |*field| field.buttons_shown = true;
        try laid.page.rebuildRenderList();
        const added = laid.page.render_list.commands.items.len - plain;
        if (case[2] == 0) try testing.expectEqual(0, added) else try testing.expect(added >= case[2]);
        try testing.expectEqual(case[3], laid.view().buttonAt(case[1], 26));
        try testing.expectEqual(null, laid.view().buttonAt(30, 26));
    }
}

test "the arrows of a number field are as large as in Chrome" {
    // By the height of a button, the rows of the upper arrow from its tip on as `row:start+width`, and those
    // of a held one.
    const Case = struct { f32, []const u8, []const u8 };
    const cases = [_]Case{
        .{ 4, "0:6+2 1:5+4 2:4+6 ", "0:7+1 1:6+3 2:5+5 " },
        .{ 5, "1:7+1 2:6+3 3:5+5 ", "1:7+1 2:6+3 3:5+5 " },
        .{ 6, "0:7+1 1:6+3 2:5+5 3:4+7 ", "1:6+2 2:5+4 3:4+6 " },
        .{ 7, "1:7+1 2:6+3 3:5+5 4:4+7 ", "1:7+1 2:6+3 3:5+5 4:4+7 " },
        .{ 8, "2:6+2 3:5+4 4:4+6 5:3+8 ", "2:6+2 3:5+4 4:4+6 " },
        .{ 9, "2:7+1 3:6+3 4:5+5 5:4+7 6:3+9 ", "2:7+1 3:6+3 4:5+5 5:4+7 " },
        .{ 10, "3:6+2 4:5+4 5:4+6 6:3+8 ", "3:6+2 4:5+4 5:4+6 " },
        .{ 12, "4:6+2 5:5+4 6:4+6 7:3+8 ", "4:6+2 5:5+4 6:4+6 " },
        .{ 14, "5:6+2 6:5+4 7:4+6 8:3+8 ", "5:6+2 6:5+4 7:4+6 " },
        .{ 16, "5:7+1 6:6+3 7:5+5 8:4+7 9:3+9 ", "5:7+1 6:6+3 7:5+5 8:4+7 " },
        .{ 20, "6:7+1 7:6+3 8:5+5 9:4+7 10:3+9 11:2+11 ", "7:7+1 8:6+3 9:5+5 10:4+7 11:3+9 " },
    };
    var seen: [cases.len]bool = @splat(false);
    for (4..60) |size| {
        const html = try std.fmt.allocPrint(testing.allocator, "<input id=f type=number style='width: 80px; height: 80px; font-size: {d}px'>", .{size});
        defer testing.allocator.free(html);
        var laid = try Laid.init(html);
        defer laid.deinit();
        for ([_]?render.FieldButton{ null, .up, .down }) |held| {
            for (laid.page.fields.items) |*field| {
                field.buttons_shown = true;
                field.pressed_button = held;
            }
            try laid.page.rebuildRenderList();
            const list = laid.page.render_list.commands.items;
            const first = for (list, 0..) |cmd, i| {
                if (cmd.kind == .fill_rect and cmd.color.r == 0xfc) break i;
            } else return error.NoArrows;
            const box = list[first].rect;
            const at = for (cases, 0..) |case, i| {
                if (case[0] == box.h / 2) break i;
            } else continue;
            seen[at] = true;
            for ([_]render.FieldButton{ .up, .down }) |button| {
                errdefer std.debug.print("{d}px, {?t} held, {t}\n", .{ size, held, button });
                var buf: [96]u8 = undefined;
                var rows: std.Io.Writer = .fixed(&buf);
                for (list[first + 1 ..]) |cmd| {
                    if (cmd.kind != .fill_rect or cmd.rect.h != 1) break;
                    const y = if (button == .up) cmd.rect.y - box.y else box.bottom() - 1 - cmd.rect.y;
                    if (y >= box.h / 2) continue;
                    try testing.expectEqual(@as(u8, if (held == button) 0x63 else 0x8b), cmd.color.r);
                    try rows.print("{d}:{d}+{d} ", .{ y, cmd.rect.x - box.x, cmd.rect.w });
                }
                try testing.expectEqualStrings(if (held == button) cases[at][2] else cases[at][1], rows.buffered());
            }
        }
    }
    try testing.expect(std.mem.count(bool, &seen, &.{true}) >= 8);
}

fn layoutNodeAt(page: *const render.PageContext, x: f32, y: f32) ?u32 {
    return if (render.hitTestPage(page, x, y)) |hit| hit.layout_node else null;
}

test "a notice is under its control, over it where there is more room, and inside the viewport" {
    const Case = struct { style: []const u8, box: [4]f32, point: [2]f32, first: []const u8 = "Say what it" };
    for ([_]Case{
        .{ .style = "left: 120px; top: 20px; width: 80px", .box = .{ 80, 48, 160, 57 }, .point = .{ 128, 40 } },
        .{ .style = "left: 0px; top: 20px; width: 80px", .box = .{ 0, 48, 160, 57 }, .point = .{ 18, 40 } },
        .{ .style = "left: 150px; top: 20px; width: 4px", .box = .{ 72, 48, 160, 57 }, .point = .{ 152, 40 } },
        .{ .style = "left: 230px; top: 20px; width: 80px", .box = .{ 220, 48, 100, 73 }, .point = .{ 238, 40 }, .first = "Say" },
        .{ .style = "left: 120px; top: 155px; width: 80px", .box = .{ 80, 183, 160, 57 }, .point = .{ 128, 175 } },
        .{ .style = "left: 120px; top: 156px; width: 80px", .box = .{ 80, 91, 160, 57 }, .point = .{ 128, 155 } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case.style});
        const html = try std.fmt.allocPrint(testing.allocator, "<input id=f style='{s}'>", .{case.style});
        defer testing.allocator.free(html);
        var laid = try Laid.init(html);
        defer laid.deinit();
        const plain = laid.page.render_list.commands.items.len;
        const under = layoutNodeAt(&laid.page, case.box[0] + 60, case.box[1] + 20);
        laid.page.notice = try .init(&laid.page, laid.page.findLayoutNodeById("f").?, .{ 320, 240 }, "Say what it is", "");
        try laid.page.rebuildRenderList();
        const commands = laid.page.render_list.commands.items[plain..];
        // Its shadow comes first and is translucent.
        const box = for (commands) |cmd| {
            if (cmd.kind == .rounded_rect and cmd.color.a == 255) break cmd.rect;
        } else return error.TestUnexpectedResult;
        try testing.expectEqual(case.box, [4]f32{ box.x, box.y, box.w, box.h });
        const point = for (commands) |cmd| {
            if (cmd.kind == .fill_rect and cmd.rect.contains(case.point[0], case.point[1])) break true;
        } else false;
        try testing.expect(point);
        const text = for (commands) |cmd| {
            if (cmd.kind == .draw_text) break cmd.text;
        } else "";
        try testing.expectEqualStrings(case.first, std.mem.trimEnd(u8, text, " "));

        // It is no part of the page.
        try testing.expectEqual(under, layoutNodeAt(&laid.page, box.x + 60, box.y + 20));
    }
}

test "a notice is higher by the lines of its detail alone" {
    for ([_]struct { []const u8, f32, f32 }{
        .{ "", 0, 0 },
        .{ " ", 0, 0 },
        .{ "Only x", 15, 1 },
        .{ "Only the letter x, which needs more than one line", 75, 5 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var laid = try Laid.init("<input id=f style='left: 120px; top: 20px; width: 80px'>");
        defer laid.deinit();
        const plain = laid.page.render_list.commands.items.len;
        laid.page.notice = try .init(&laid.page, laid.page.findLayoutNodeById("f").?, .{ 320, 240 }, "Say what it is", case[0]);
        try laid.page.rebuildRenderList();
        var box: ?[2]f32 = null;
        var details: f32 = 0;
        for (laid.page.render_list.commands.items[plain..]) |cmd| {
            if (cmd.kind == .rounded_rect and cmd.color.a == 255 and box == null) box = .{ cmd.rect.y, cmd.rect.h };
            if (cmd.kind != .draw_text or cmd.font.size != 13) continue;
            // The first line is 4 below the message.
            if (details == 0) try testing.expectEqual(box.?[0] + 12 + 32 + 4, cmd.rect.y);
            details += 1;
        }
        try testing.expectEqual(57 + case[1], box.?[1]);
        try testing.expectEqual(case[2], details);
    }
}
