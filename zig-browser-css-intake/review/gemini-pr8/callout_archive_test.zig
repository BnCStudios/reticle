const std = @import("std");
const dom = @import("dom");
const gemini = @import("callout_card.zig");
const input = @embedFile("frozen-tailwind.html");
const p = 64;

test "original parsed Tailwind callout" {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(input, &digest, .{});
    try std.testing.expectEqualStrings("f3e1d6ab781c4edf4d2e375f199f577e4885481cc443ccdb7a40fd30ad117275", &std.fmt.bytesToHex(digest, .lower));
    const a = std.testing.allocator;
    const d = try dom.parse(a, input, .{});
    defer d.deinit(a);
    const card = try gemini.collect(d.nodes, 1266);
    try std.testing.expectEqual(@as(u16, 1268), card.icon_svg);
    try std.testing.expectEqual(@as(?u16, 1275), card.strong_elem);
    try std.testing.expectEqual(@as(u16, 1277), card.body_text);
    try std.testing.expectEqual(@as(u16, 1279), card.action_anchor);
    try std.testing.expectEqualStrings("Explore our framework guides", d.nodes[card.action_text].value);
}

// This compares the imported pure geometry with a pinned differential
// receipt only. Offers for the test are the observed native CSS/metrics;
// the shipping adapter must get authored CSS + shaped widths, not this data.
test "original callout ring source yields exact Chrome grid cells, no anchor rectangle claim" {
    const result = try gemini.measureNativeCells(22528, 115136, .{
        .width_64 = 864 * p,
        .pad_64 = 24 * p,
        .gap_x_64 = 12 * p,
        .gap_y_64 = 24 * p,
        .icon_w_64 = 22 * p,
        .icon_h_64 = 28 * p,
        .prose_block_64 = 84 * p,
        .button_w_64 = 15223,
        .button_h_64 = 28 * p,
        .ring_spread_64 = p,
        .adjacent_xl = true,
    });
    try std.testing.expectEqual(gemini.Rect64{ .x = 22528, .y = 115136, .w = 55296, .h = 8448 }, result.card);
    try std.testing.expectEqual(gemini.Rect64{ .x = 24064, .y = 116672, .w = 1408, .h = 5376 }, result.icon_cell);
    try std.testing.expectEqual(gemini.Rect64{ .x = 24064, .y = 116672, .w = 1408, .h = 1792 }, result.icon_ink_offer);
    try std.testing.expectEqual(gemini.Rect64{ .x = 26240, .y = 116672, .w = 34057, .h = 5376 }, result.prose_cell);
    try std.testing.expectEqual(gemini.Rect64{ .x = 61065, .y = 118464, .w = 15223, .h = 1792 }, result.action_cell);
    // The real inline anchor spills 3px above and 2px below that cell.
    try std.testing.expect(result.action_cell.y != 118272 and result.action_cell.h != 2112);
}
