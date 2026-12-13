//! Parser -> cascade -> normal layout. This deterministic face is only a
//! position fixture. Real font/paint comparisons belong to the CLI gate.
const std = @import("std");
const layout = @import("layout");
const intake = @import("intake.zig");
const a = std.testing.allocator;
const prefix =
    "<!doctype html><html><head><style>html,body{margin:0;padding:0}" ++
    "input,button{display:block;appearance:none;box-sizing:border-box;width:176px;height:40px;background:white;border:2px solid #345678;padding:6px;margin:0}" ++
    "input,button{font-family:'Noto Sans';font-size:16px;line-height:24px;color:#112233}" ++
    "input{appearance:base!important}</style></head><body>";
const suffix = "</body></html>";
const options: layout.Options = .{ .width = 450, .height = 240, .outer = 0, .padding = 0, .gap = 0 };
const ctx: u8 = 0;
const prefs: intake.Preferences = .{
    .text_metrics = .{ .ctx = &ctx, .resolve = fixture },
    .reference_runtime = .chromium_158_linux_headless_stock,
    .body_geometry = .standards_block_fixture,
    .initial_focus = .fresh_scripts_off,
    .initial_pointer_outside = true,
    .scroll_behavior = .static_fixed_offset,
};
fn fixture(_: *const anyopaque, req: intake.FontRequest) ?intake.FaceMetrics {
    if (req.font_px != 16 or req.weight != 400) return null;
    return .{ .face_id = 71, .ascent_64 = 1024, .descent_64 = 320, .normal_line_height = 22, .advances_64 = @splat(8 * layout.subpixels_per_px) };
}

pub fn exercise() !void {
    const frame = try a.create(intake.Frame);
    defer a.destroy(frame);
    frame.* = .{};
    var receipt: intake.Certification = .{};
    const source = prefix ++
        "<input value='  A &amp; B  ' style='appearance:base'><input type=text value='ab&#13;cd' style='height:auto'>" ++
        "<input type=button value='  OK  '><button type=button value='not label' style='height:60px'>  Click   here </button><input>" ++
        suffix;
    try intake.buildWithPreferences(a, source, options, prefs, null, &receipt, frame);
    try std.testing.expectEqual(@as(usize, 5), frame.result.boxes_written);
    try std.testing.expectEqual(@as(usize, 4), frame.result.lines_written);
    const labels = [_][]const u8{ "  A & B  ", "abcd", "  OK  ", "Click here", "" };
    const x = [_]u32{ 8, 8, 64, 48 };
    var top: u32 = 0;
    for (labels, 0..) |label, i| {
        const box = frame.boxes[i].geometry;
        try std.testing.expect(!box.actionable);
        try std.testing.expectEqualStrings(label, frame.label(box.id).?);
        try std.testing.expectEqual(top, box.rect.y);
        try std.testing.expectEqual(@as(u32, 176), box.rect.width);
        try std.testing.expectEqual(@as(u32, if (i == 3) 60 else 40), box.rect.height);
        if (label.len != 0) {
            const font = frame.lines[box.first_line].font.?;
            try std.testing.expectEqual(x[i] * layout.subpixels_per_px, font.x_64);
            try std.testing.expectEqual((top + (box.rect.height - 24) / 2) * layout.subpixels_per_px, font.top_64);
        }
        top += box.rect.height;
    }
    for ([_][]const u8{
        "<input type=password value='Hidden'>",
        "<input type=text disabled value='Disabled'>",
        "<input value='long value' style='width:24px'>",
        "<input value='A' style='height:32px'>",
        "<button type=button><span>Nested</span></button>",
        "<input value='A' style='appearance:auto'>",
    }, 0..) |bad, index| {
        const rejected = try std.mem.concat(a, u8, &.{ prefix, bad, suffix });
        defer a.free(rejected);
        receipt = .{};
        const expected: anyerror = if (index == 2) error.UnsupportedTextWrapping else error.UnsupportedAuthorAppearanceScope;
        try std.testing.expectError(expected, intake.buildWithPreferences(a, rejected, options, prefs, null, &receipt, frame));
        try std.testing.expectEqualStrings("  A & B  abcd  OK  Click here", frame.labels[0..frame.used]);
    }
}
