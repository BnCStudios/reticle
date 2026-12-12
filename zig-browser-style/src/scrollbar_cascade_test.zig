const std = @import("std");
const c = @import("cascade.zig");
const a = std.testing.allocator;
test "scrollbar material inherits but width and gutter do not; real variables and both-edges normalize" {
    const p = try a.create(c.Program);
    defer a.destroy(p);
    try c.parseInto("main{--bar:rgb(100 25 255/.5);scrollbar-width:none;scrollbar-color:var(--bar) transparent;scrollbar-gutter:both-edges stable}" ++
        ".thin{scrollbar-width:thin!important}.initial{scrollbar-color:initial}.unset{scrollbar-color:unset}.var{scrollbar-width:var(--unknown,thin)}", .container_certified_linked_passive_block_fit, p);
    try std.testing.expect(p.has_scrollbar_appearance);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const el: c.Element = .{ .tag = "main" };
    const parent = try p.computeResolved(el, &.{}, null, .{}, arena.allocator());
    try std.testing.expectEqual(@as(?c.Scrollbar.Width, .none), parent.style.scrollbar_width);
    try std.testing.expectEqual(@as(?c.Scrollbar.Gutter, .stable_both_edges), parent.style.scrollbar_gutter);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), parent.style.scrollbar_color.?.colors.thumb.rgba[3], 1e-8);
    const child = try p.computeResolved(.{ .tag = "span" }, &.{el}, null, parent, arena.allocator());
    try std.testing.expect(child.style.scrollbar_width == null and child.style.scrollbar_gutter == null);
    try std.testing.expectEqual(parent.style.scrollbar_color, child.style.scrollbar_color);
    const reset = try p.computeResolved(.{ .tag = "p", .classes = &.{ "var", "initial" } }, &.{el}, null, parent, arena.allocator());
    try std.testing.expectEqual(@as(?c.Scrollbar.Width, .thin), reset.style.scrollbar_width);
    try std.testing.expectEqual(@as(?c.Scrollbar.Material, .auto), reset.style.scrollbar_color);
    const inherits = try p.computeResolved(.{ .tag = "p", .classes = &.{ "thin", "unset" } }, &.{el}, "scrollbar-width:none", parent, arena.allocator());
    try std.testing.expectEqual(@as(?c.Scrollbar.Width, .thin), inherits.style.scrollbar_width);
    try std.testing.expectEqual(parent.style.scrollbar_color, inherits.style.scrollbar_color);
    try std.testing.expectError(error.UnsupportedProperty, c.parseInto("main{scrollbar-width:none}", .linked, p));
    try c.parseInto("main{color:red}", .container_certified_linked_passive_block_fit, p);
    try std.testing.expectError(error.UnsupportedProperty, p.computeResolvedWithScratchForRender(el, &.{}, "scrollbar-width:none", .{}, arena.allocator(), arena.allocator()));
}
