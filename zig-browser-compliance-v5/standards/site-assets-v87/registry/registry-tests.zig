const std = @import("std");
const reg = @import("capture_font_registry.zig");
const assets = @import("fixtures.zig");
const Segment = @import("font_deps").outlines.Segment;

test "real CSS family, style, 400/500 pivot and weight mapping" {
    var font = reg.Registry.init(std.testing.allocator);
    defer font.deinit();
    const m400 = try font.register(assets.mo_regular.descriptor, assets.mo_regular.pin, assets.mo_regular.captured);
    const m600 = try font.register(assets.mo_medium.descriptor, assets.mo_medium.pin, assets.mo_medium.captured);
    const m700 = try font.register(assets.mo_bold.descriptor, assets.mo_bold.pin, assets.mo_bold.captured);
    const headline = try font.register(assets.mo_headline.descriptor, assets.mo_headline.pin, assets.mo_headline.captured);
    const optimistic = try font.register(assets.react_regular.descriptor, assets.react_regular.pin, assets.react_regular.captured);
    const italic = try font.register(assets.react_italic.descriptor, assets.react_italic.pin, assets.react_italic.captured);
    for ([_]f64{ 300, 400, 450, 500 }) |w| try std.testing.expectEqual(m400, font.resolve("mozILLA teXt", .normal, w, 'H').?);
    for ([_]f64{ 500.01, 599, 600 }) |w| try std.testing.expectEqual(m600, font.resolve("Mozilla Text", .normal, w, 'H').?);
    for ([_]f64{ 601, 700, 780 }) |w| try std.testing.expectEqual(m700, font.resolve("Mozilla Text", .normal, w, 'H').?);
    try std.testing.expectEqual(headline, font.resolve("Mozilla Headline", .normal, 600, 'H').?);
    try std.testing.expectEqual(optimistic, font.resolve("Optimistic Text", .normal, 400, 'H').?);
    try std.testing.expectEqual(italic, font.resolve("Optimistic Text", .italic, 400, 'H').?);
    try std.testing.expect(font.resolve("Mozilla Text", .italic, 400, 'H') == null);
    try std.testing.expect(font.resolve("Unknown Face", .normal, 400, 'H') == null);
    try std.testing.expect(font.resolve("Mozilla Text", .normal, std.math.nan(f64), 'H') == null);
    try std.testing.expect(font.resolve("Mozilla Text", .normal, 400, 0x2026) == null);
}

test "real glyph metrics and outline identity for 642 scoped face-scalar pairs" {
    var font = reg.Registry.init(std.testing.allocator);
    defer font.deinit();
    var cmd: [4096]Segment = undefined;
    for ([_]assets.Fixture{ assets.mo_regular, assets.mo_medium, assets.mo_bold, assets.mo_headline, assets.react_regular, assets.react_italic }) |f| {
        var descriptor = f.descriptor;
        descriptor.ranges = &assets.extended_ranges;
        const id = try font.register(descriptor, f.pin, f.captured);
        try std.testing.expectEqual(@as(usize, 107), f.golden.len);
        var advance: usize = 0;
        var ink: usize = 0;
        for (f.golden) |golden| {
            const cp = golden.scalar;
            try std.testing.expectEqual(id, font.resolve(f.descriptor.family, f.descriptor.style, @floatFromInt(f.descriptor.weight), cp).?);
            const g = try font.glyph(id, cp, &cmd);
            try std.testing.expectEqual(id, g.face);
            try std.testing.expectEqual(golden.glyph, g.id);
            try std.testing.expectEqual(golden.advance, g.advance);
            try std.testing.expect(g.id != 0 and g.advance > 0 and g.units_per_em > 0 and g.ascent > 0 and g.descent <= 0);
            try std.testing.expectEqual(cp != 32 and cp != 0xa0, g.segments.len > 0);
            advance += g.advance;
            ink += g.segments.len;
        }
        std.debug.print("{s} {d} {s}: {d} aggregate advance, {d} outline commands\n", .{
            f.descriptor.family, f.descriptor.weight, @tagName(f.descriptor.style), advance, ink,
        });
    }
}

test "reject authentication mismatch before changing IDs, byte budget or output" {
    const a = assets.mo_regular;
    var font = reg.Registry.init(std.testing.allocator);
    defer font.deinit();
    var changed = a.captured;
    changed.origin = "https://www.mozilla.invalid";
    try std.testing.expectError(error.RouteMismatch, font.register(a.descriptor, a.pin, changed));
    changed = a.captured;
    changed.host_decoded_sfnt = assets.mo_bold.captured.host_decoded_sfnt;
    try std.testing.expectError(error.ResourceIdentityMismatch, font.register(a.descriptor, a.pin, changed));
    changed = a.captured;
    changed.raw_woff2 = assets.mo_bold.captured.raw_woff2;
    try std.testing.expectError(error.ResourceIdentityMismatch, font.register(a.descriptor, a.pin, changed));
    changed = a.captured;
    changed.raw_woff2 = changed.raw_woff2[0..47];
    try std.testing.expectError(error.InvalidWOFF2Envelope, font.register(a.descriptor, a.pin, changed));
    try std.testing.expectError(error.InvalidWOFF2Envelope, font.register(assets.cff.descriptor, assets.cff.pin, assets.cff.captured));
    try std.testing.expectEqual(@as(usize, 0), font.stored_bytes);
    const id = try font.register(a.descriptor, a.pin, a.captured);
    try std.testing.expectEqual(@as(u8, 0), @backingInt(id));
    try std.testing.expectError(error.OverlappingDescriptor, font.register(a.descriptor, a.pin, a.captured));
    try std.testing.expectEqual(a.captured.host_decoded_sfnt.len, font.stored_bytes);
    var cmd: [1]Segment = .{.close};
    try std.testing.expectError(error.UncoveredScalar, font.glyph(id, 0x2026, &cmd));
    try std.testing.expectError(error.UnknownFace, font.glyph(@fromBackingInt(@intCast(99)), 'A', &cmd));
    try std.testing.expectError(error.BufferTooSmall, font.glyph(id, 'A', &cmd));
    try std.testing.expectEqual(std.meta.Tag(Segment).close, std.meta.activeTag(cmd[0]));
}

test "registered decoded bytes and name/ranges are not borrowed from caller" {
    const a = assets.mo_regular;
    var font = reg.Registry.init(std.testing.allocator);
    defer font.deinit();
    const owned = try std.testing.allocator.dupe(u8, a.captured.host_decoded_sfnt);
    defer std.testing.allocator.free(owned);
    var family = "Mozilla Text".*;
    var ranges = [_]reg.Range{.{ .first = 32, .last = 126 }};
    const id = try font.register(.{ .family = family[0..], .weight = 400, .style = .normal, .ranges = &ranges }, a.pin, .{ .origin = a.captured.origin, .path = a.captured.path, .raw_woff2 = a.captured.raw_woff2, .host_decoded_sfnt = owned });
    @memset(owned, 0);
    @memset(&family, 'X');
    ranges[0] = .{ .first = 0, .last = 0 };
    try std.testing.expectEqual(id, font.resolve("Mozilla Text", .normal, 500, 'A').?);
    var cmd: [4096]Segment = undefined;
    try std.testing.expect((try font.glyph(id, 'A', &cmd)).segments.len > 0);
}

test "nonoverlapping same-descriptor ranges and missing scalar refuse explicitly" {
    const a = assets.mo_regular;
    var font = reg.Registry.init(std.testing.allocator);
    defer font.deinit();
    var d = a.descriptor;
    d.ranges = &.{.{ .first = 32, .last = 65 }};
    const a_id = try font.register(d, a.pin, a.captured);
    d.ranges = &.{.{ .first = 66, .last = 126 }};
    const b_id = try font.register(d, a.pin, a.captured);
    try std.testing.expectEqual(a_id, font.resolve("Mozilla Text", .normal, 400, 'A').?);
    try std.testing.expectEqual(b_id, font.resolve("Mozilla Text", .normal, 400, 'B').?);
    d.ranges = &.{.{ .first = 0x1f600, .last = 0x1f600 }};
    const missing = try font.register(d, a.pin, a.captured);
    try std.testing.expect(font.resolve("Mozilla Text", .normal, 400, 0x1f600) == null);
    var cmd: [1]Segment = .{.close};
    try std.testing.expectError(error.UncoveredScalar, font.glyph(missing, 0x1f600, &cmd));
}

test "bounded sixteen slots do not admit a seventeenth face" {
    var font = reg.Registry.init(std.testing.allocator);
    defer font.deinit();
    const a = assets.mo_regular;
    const alphabet = "ABCDEFGHIJKLMNOP";
    for (alphabet, 0..) |symbol, i| {
        var label = "Capture A".*;
        label[label.len - 1] = symbol;
        const id = try font.register(.{ .family = label[0..], .weight = 400, .style = .normal, .ranges = a.descriptor.ranges }, a.pin, a.captured);
        try std.testing.expectEqual(@as(u8, @intCast(i)), @backingInt(id));
    }
    try std.testing.expectError(error.FaceLimit, font.register(a.descriptor, a.pin, a.captured));
    try std.testing.expectEqual(reg.max_faces * a.captured.host_decoded_sfnt.len, font.stored_bytes);
    try std.testing.expectEqual(@as(u8, reg.max_faces - 1), @backingInt(font.resolve("Capture P", .normal, 400, 'H').?));
}
