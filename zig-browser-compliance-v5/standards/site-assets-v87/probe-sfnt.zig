const std = @import("std");
const Metrics = @import("sfnt_metrics.zig").Font;
const outline = @import("sfnt_outline.zig");
const fonts = [_]struct { name: []const u8, source: []const u8, truetype: bool }{
 .{ .name="Optimistic_Display_W_Bd.sfnt", .source=@embedFile("sfnt/Optimistic_Display_W_Bd.sfnt"), .truetype=true },
 .{ .name="Optimistic_Display_W_Md.sfnt", .source=@embedFile("sfnt/Optimistic_Display_W_Md.sfnt"), .truetype=true },
 .{ .name="Optimistic_Display_W_SBd.sfnt", .source=@embedFile("sfnt/Optimistic_Display_W_SBd.sfnt"), .truetype=true },
 .{ .name="Optimistic_Text_W_Bd.sfnt", .source=@embedFile("sfnt/Optimistic_Text_W_Bd.sfnt"), .truetype=true },
 .{ .name="Optimistic_Text_W_It.sfnt", .source=@embedFile("sfnt/Optimistic_Text_W_It.sfnt"), .truetype=true },
 .{ .name="Optimistic_Text_W_Md.sfnt", .source=@embedFile("sfnt/Optimistic_Text_W_Md.sfnt"), .truetype=true },
 .{ .name="Optimistic_Text_W_Rg.sfnt", .source=@embedFile("sfnt/Optimistic_Text_W_Rg.sfnt"), .truetype=true },
 .{ .name="Source-Code-Pro-Bold.sfnt", .source=@embedFile("sfnt/Source-Code-Pro-Bold.sfnt"), .truetype=false },
 .{ .name="Source-Code-Pro-Regular.sfnt", .source=@embedFile("sfnt/Source-Code-Pro-Regular.sfnt"), .truetype=false },
 .{ .name="MozillaHeadline-SemiBold.bccc6c46c123.sfnt", .source=@embedFile("sfnt/MozillaHeadline-SemiBold.bccc6c46c123.sfnt"), .truetype=true },
 .{ .name="MozillaText-Bold.4af7ce689fd6.sfnt", .source=@embedFile("sfnt/MozillaText-Bold.4af7ce689fd6.sfnt"), .truetype=true },
 .{ .name="MozillaText-Regular.71c103450d6d.sfnt", .source=@embedFile("sfnt/MozillaText-Regular.71c103450d6d.sfnt"), .truetype=true },
 .{ .name="MozillaText-SemiBold.b126cc23eddf.sfnt", .source=@embedFile("sfnt/MozillaText-SemiBold.b126cc23eddf.sfnt"), .truetype=true },
};
test "unaltered layout and outline primitives on recovered faces at default coordinates" {
    var segments: [4096]outline.Segment = undefined;
    for (fonts) |f| {
        if (!f.truetype) {
            try std.testing.expectError(error.InvalidSfnt, outline.OutlineFont.parse(f.source));
            std.debug.print("{s}\tCFF outline unsupported\n", .{f.name});
            continue;
        }
        const m = try Metrics.parse(f.source);
        const face = try outline.OutlineFont.parse(f.source);
        var clean: usize = 0;
        var missing: usize = 0;
        var malformed: usize = 0;
        var visible_segments: usize = 0;
        var hmtx_total: usize = 0;
        for (32..127) |scalar| {
            const id = m.glyphForCodepoint(@intCast(scalar)) orelse { missing += 1; continue; };
            const selected = face.glyphSegments(id, &segments) catch { malformed += 1; continue; };
            clean += 1;
            visible_segments += selected.len;
            hmtx_total += m.advanceForGlyph(id) orelse return error.BadAdvance;
        }
        std.debug.print("{s}\t{d}/95 ASCII mapped+outlined, {d} unmapped, {d} rejected, {d} segments, {d} combined design-unit advances\n",
            .{ f.name, clean, missing, malformed, visible_segments, hmtx_total });
        try std.testing.expectEqual(@as(usize, 95), clean);
    }
}
