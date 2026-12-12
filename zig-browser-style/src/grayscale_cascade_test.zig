const std = @import("std");
const c = @import("cascade.zig");
const a = std.testing.allocator;
const probe_rule = ".grayscale{--effect:grayscale(100%);filter:var(--tw-blur) var(--effect)}";
fn solve(css: []const u8, child_inline: ?[]const u8, group_inline: ?[]const u8) ![3]c.NativeGray.Effect {
    const p = try a.create(c.Program);
    defer a.destroy(p);
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const s = arena.allocator();
    try c.parseCompactInto(css, .neutral_grayscale_probe, p, s);
    const root: c.Element = .{ .tag = "html", .root = true };
    const group: c.Element = .{ .tag = "div", .classes = &.{"grayscale"} };
    const child: c.Element = .{ .tag = "span" };
    const rr = try p.computeResolvedWithScratchForRender(root, &.{}, null, .{}, s, a);
    const gg = try p.computeResolvedWithScratchForRender(group, &.{root}, group_inline, rr, s, a);
    const cc = try p.computeResolvedWithScratchForRender(child, &.{ group, root }, child_inline, gg, s, a);
    return .{ rr.style.neutral_filter orelse .none, gg.style.neutral_filter orelse .none, cc.style.neutral_filter orelse .none };
}
test "inherited authored filter values resolve the sole active grayscale" {
    const rule = ":root{--tw-blur: }" ++ probe_rule;
    try std.testing.expectEqual([3]c.NativeGray.Effect{ .none, .full, .none }, try solve(rule, null, null));
    try std.testing.expectEqual([3]c.NativeGray.Effect{ .none, .full, .full }, try solve(rule, "filter:inherit", null));
    try std.testing.expectEqual([3]c.NativeGray.Effect{ .none, .full, .none }, try solve(rule, "filter:unset", null));
    try std.testing.expectEqual([3]c.NativeGray.Effect{ .none, .none, .none }, try solve(rule, null, "filter:none!important"));
    for ([_][]const u8{ ":root{--tw-blur:blur(1px)}", ":root{--tw-opacity:opacity(.5)}div.grayscale{filter:var(--tw-opacity)}" }) |parent| {
        const authored = try std.fmt.allocPrint(a, "{s}{s}", .{ rule, parent });
        defer a.free(authored);
        try std.testing.expectError(error.UncertifiedComputedValue, solve(authored, null, null));
    }
    try std.testing.expectError(error.UncertifiedComputedValue, solve("div{filter:var(--no-source)}", null, null));
}
test "filter probe cannot change default original CSS admission" {
    const p = try a.create(c.Program);
    defer a.destroy(p);
    try std.testing.expectError(error.UnsupportedValue, c.parseInto(".grayscale{filter:grayscale(1)}", .container_certified_linked, p));
    try std.testing.expectError(error.UnsupportedValue, c.parseInto(".grayscale{filter:grayscale(1) grayscale(1)}", .neutral_grayscale_probe, p));
    try std.testing.expectError(error.UnsupportedValue, c.parseInto(".grayscale{all:inherit}", .neutral_grayscale_probe, p));
}
