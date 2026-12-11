const std = @import("std");
const declarations = @import("cssom_declarations.zig");
const css = @import("cssom_computed.zig");

test "logical shorthand removal and invalid setter retain declaration integrity" {
    var block: declarations.Block = .{};
    try block.set("BORDER-INLINE", "red dashed 4px", "");
    try block.set("border-inline", "solid dotted red", "");
    try std.testing.expectEqualStrings("4px dashed red", (try block.get("border-inline")).value.slice());
    try std.testing.expectEqualStrings("4px", (try block.get("border-inline-end-width")).value.slice());
    try block.set("border-inline", "", "");
    try std.testing.expectEqualStrings("", (try block.get("border-inline")).value.slice());
    try std.testing.expectEqualStrings("", (try block.get("border-inline-end-width")).value.slice());
}

test "cssText keeps serializing preexisting aliases and spills new shorthand without new reorder" {
    var block: declarations.Block = .{};
    try block.set("border-inline", "red dashed 4px", "");
    var output: [512]u8 = undefined;
    try std.testing.expectEqualStrings("border-inline: 4px dashed red;", try block.serialize(&output));
    try block.set("border-left-width", "2px", "");
    const css_text = try block.serialize(&output);
    try std.testing.expect(std.mem.indexOf(u8, css_text, "border-inline:") == null);
    try std.testing.expect(std.mem.indexOf(u8, css_text, "border-left-width: 2px;") != null);
    try block.setText("border-inline-start-width: 4px; border-left-width: 2px;");
    const prior_order = try block.serialize(&output);
    try std.testing.expectEqualStrings("border-inline-start-width: 4px; border-left-width: 2px;", prior_order);
}

test "computed shorthand exposes actual style color and used width on the mapped physical side" {
    const ctx: css.Context = .{ .setup = &.{
        .{ .selector = "#target", .property = "writing-mode", .value = "sideways-lr" },
        .{ .selector = "#target", .property = "border-inline", .value = "red hidden 3px" },
        .{ .selector = "#target", .property = "border-bottom-color", .value = "blue" },
    } };
    const start = css.computedBorder("border-inline-start", ctx);
    try std.testing.expectEqual(css.Status.valid, start.status);
    try std.testing.expectEqualStrings("0px hidden rgb(0, 0, 255)", start.computed.slice());
    const pair = css.computedBorder("border-inline", ctx);
    try std.testing.expectEqual(css.Status.valid, pair.status);
    try std.testing.expectEqualStrings("", pair.computed.slice());
}
