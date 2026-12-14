//! Isolated ordinary passive-sheet author ownership regressions.
const std = @import("std");
const recovered = @import("recovered_page.zig");
const cascade = @import("cascade");
const intake = @import("intake");
const layout = @import("layout");

test "recovered static head preserves exact passive sheets without external authority" {
    const fixture =
        "<!doctype html><html><head><meta charset=utf-8>" ++
        "<link rel=stylesheet>" ++
        "<link rel=StyleSheet href=/inactive-disabled.css disabled=false>" ++
        "<link rel=stylesheet href=/inactive-plain.css type=text/plain>" ++
        "<link rel=stylesheet href=/inactive-json.css type=APPLICATION/JSON>" ++
        "<style>body{margin:0}#box{width:61px;height:43px;background:blue}</style>" ++
        "</head><body><div id=box></div></body></html>";
    const allocator = std.testing.allocator;
    const opts: layout.Options = .{ .width = 800, .height = 600, .outer = 0, .padding = 0, .gap = 0 };
    const prefs: intake.Preferences = .{ .body_geometry = .standards_block_fixture, .recovered_static_html = true };
    const frame = try allocator.create(intake.Frame);
    defer allocator.destroy(frame);
    frame.* = .{};
    var receipt: intake.Certification = .{};
    try recovered.prepare(allocator, fixture, opts, prefs, &receipt, frame);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    const rect: layout.Rect = .{ .x = 0, .y = 0, .width = 61, .height = 43 };
    try std.testing.expectEqual(rect, frame.boxes[0].geometry.rect);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 0, .b = 255 }, frame.boxes[0].background_color.?);

    const negative = [_]struct { source: []const u8, err: anyerror }{
        .{ .source = "<link rel=stylesheet href=/required.css>", .err = error.UnsupportedRecoveredExternalResource },
        .{ .source = "<link rel=stylesheet href=''>", .err = error.UnsupportedRecoveredExternalResource },
        .{ .source = "<link rel='stylesheet preload' href=/required.css disabled>", .err = error.UnsupportedRecoveredExternalResource },
        .{ .source = "<base href=/docs/>", .err = error.UnsupportedRecoveredDocumentScope },
    };
    inline for (negative) |case| {
        receipt = .{};
        try std.testing.expectError(case.err, recovered.prepare(allocator, "<!doctype html><head>" ++ case.source ++ "</head>", opts, prefs, &receipt, frame));
        try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
        try std.testing.expectEqual(rect, frame.boxes[0].geometry.rect);
    }
}

test "recovered passive head links do not spend a captured sheet slot or change active sheet order" {
    const fixture =
        "<!doctype html><html><head><meta charset=utf-8>" ++
        "<link rel=stylesheet href=/first.css><link rel=stylesheet>" ++
        "<link rel=stylesheet href=/inactive-disabled.css disabled>" ++
        "<link rel=stylesheet href=/second.css>" ++
        "<link rel=stylesheet href=/inactive-plain.css type=text/plain>" ++
        "<style>body{margin:0}#box{height:43px}</style>" ++
        "</head><body><div id=box></div></body></html>";
    const Fixture = struct {
        calls: usize = 0,
        fn load(raw: *anyopaque, href: []const u8, budget: usize) anyerror![]const u8 {
            const self: *@This() = @ptrCast(@alignCast(raw));
            const routes = [_][]const u8{ "/first.css", "/second.css" };
            const sheets = [_][]const u8{ "#box{width:52px;background:red}", "#box{width:61px;background:green}" };
            if (self.calls == routes.len or !std.mem.eql(u8, routes[self.calls], href))
                return error.UnexpectedFixtureStylesheet;
            const css = sheets[self.calls];
            if (css.len > budget) return error.StylesheetLimit;
            self.calls += 1;
            return css;
        }
    };
    const allocator = std.testing.allocator;
    const opts: layout.Options = .{ .width = 800, .height = 600, .outer = 0, .padding = 0, .gap = 0 };
    const prefs: intake.Preferences = .{ .body_geometry = .standards_block_fixture, .recovered_static_html = true, .capture_sheet_budget = true, .linked_css_byte_input = .utf8_document };
    var witness: Fixture = .{};
    const loader: intake.StylesheetLoader = .{ .ctx = &witness, .load = Fixture.load };
    const frame = try allocator.create(intake.Frame);
    defer allocator.destroy(frame);
    frame.* = .{};
    var receipt: intake.Certification = .{};
    try recovered.prepareWithCapture(allocator, fixture, opts, prefs, loader, &receipt, frame);
    try std.testing.expectEqual(@as(usize, 2), witness.calls);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    try std.testing.expectEqual(layout.Rect{ .x = 0, .y = 0, .width = 61, .height = 43 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, frame.boxes[0].background_color.?);
}
