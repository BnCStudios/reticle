const std = @import("std");
const cascade = @import("cascade");
const dom = @import("dom");
const indexed = @import("indexed_source.zig");
const cert = @import("certified.zig");
const fit = @import("independent_fit_height.zig");
const a = std.testing.allocator;
const source = "<html><body><section><div><div><p><b></b></p></div></div></section></body></html>";
const profile = cascade.SourceProfile.container_certified_linked_shape_file_list_display;
const rule = ".fit{height:fit-content}";

fn check(css: []const u8, arms: []const cert.RetainedOffset, inline_outer: ?[]const u8, hidden: bool, foreign_subject: bool) !void {
    const document = try dom.parse(a, source, .{});
    defer document.deinit(a);
    try std.testing.expectEqual(@as(usize, 7), document.nodes.len);
    var indexes: [7]indexed.NodeInfo = @splat(.{});
    for (document.nodes, &indexes, 0..) |node, *row, i| row.element = .{
        .tag = node.value,
        .root = i == 0,
        .relational_tree_complete = true,
        .html_dir_values = if (foreign_subject and i == 5) .unknown else .folded,
        .classes = if (i == 5) &.{"fit"} else &.{},
        .attributes = if (hidden and i == 2) &.{.{ .name = "hidden", .value = "until-found" }} else &.{},
    };
    indexes[2].attrs.style = inline_outer;
    const sheet = try a.create(cascade.Program);
    defer a.destroy(sheet);
    try cascade.parseInto(css, profile.withIndependentFitHeight(), sheet);
    try fit.verify(a, document, &indexes, sheet, arms);
}

test "independent block fit retains only the literal ordinary property" {
    const sheet = try a.create(cascade.Program);
    defer a.destroy(sheet);
    try std.testing.expectError(error.UnsupportedValue, cascade.parseInto(rule, profile, sheet));
    try cascade.parseInto(rule, profile.withIndependentFitHeight(), sheet);
    try std.testing.expect(sheet.has_independent_fit_height and sheet.ruleDeclaresIndependentFitHeight(0));
    try std.testing.expect(!sheet.vectorHintsEnabled());
    try std.testing.expectError(error.UnsupportedProperty, cascade.parseInto(".fit{scale:1}", profile.withIndependentFitHeight(), sheet));
    try std.testing.expectError(error.UnsupportedValue, cascade.parseInto(".fit{height:fit-content(10px)}", profile.withIndependentFitHeight(), sheet));
    try std.testing.expectError(error.UnsupportedUsedIntrinsicBlockSize, cascade.parseInto(".fit::before{height:fit-content}", profile.withIndependentFitHeight(), sheet));
}

test "independent block fit uses the actual winning display and formatting box" {
    try check(rule ++ "section{display:none!important}section{display:block}", &.{}, null, false, false);
    try check(rule ++ ".fit{display:none}", &.{}, null, false, false);
    try check(rule ++ ".fit{height:22px}", &.{}, null, false, false);
    try std.testing.expectError(error.UnsupportedUsedIntrinsicBlockSize, check(rule, &.{}, null, false, false));
    try std.testing.expectError(error.UnsupportedUsedIntrinsicBlockSize, check(rule ++ "section{display:none}section{display:block}", &.{}, null, false, false));
    try std.testing.expectError(error.UnsupportedUsedIntrinsicBlockSize, check(rule ++ "section{display:none!important}", &.{}, "display:block!important", false, false));
    try std.testing.expectError(error.UnsupportedUsedIntrinsicBlockSize, check(rule ++ "section{visibility:hidden;opacity:0}", &.{}, null, false, false));
    try std.testing.expectError(error.UnsupportedUsedIntrinsicBlockSize, check(rule ++ "section{display:contents}", &.{}, null, false, false));
    try std.testing.expectError(error.UnsupportedUsedIntrinsicBlockSize, check(rule, &.{}, null, true, false));
}

test "independent block fit refuses unproved actual conditional or foreign edges" {
    const css = rule ++ "section{display:none}";
    const mark: cert.RetainedOffset = .{ .flat_offset = rule.len, .compiled_ordinal = 1, .compiled_offset = rule.len };
    try std.testing.expectError(error.UnprovedFitHeightConditional, check(css, &.{mark}, null, false, false));
    try std.testing.expectError(error.UnprovedFitHeightOwner, check(css, &.{.{ .flat_offset = rule.len, .compiled_ordinal = 0, .compiled_offset = rule.len }}, null, false, false));
    try std.testing.expectError(error.UnprovedFitHeightOwner, check(css, &.{}, null, false, true));
}
