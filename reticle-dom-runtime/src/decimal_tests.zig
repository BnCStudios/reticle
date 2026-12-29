const std = @import("std");
const rt = @import("dom_runtime");

const Decimal = rt.decimal.Decimal;
const Range = rt.decimal.Range;
const testing = std.testing;

fn expectSteps(range: Range, from: []const u8, keys: []const u8, expected: []const u8) !void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    var now = Decimal.parse(from);
    var buf: [Decimal.max_text]u8 = undefined;
    for (keys) |key| {
        if (range.stepped(now, key == 'U')) |next| now = next;
        try out.appendSlice(testing.allocator, now.?.format(&buf));
        try out.append(testing.allocator, ' ');
    }
    try testing.expectEqualStrings(expected, std.mem.trimEnd(u8, out.items, " "));
}

test "steps end where Chrome's do" {
    const d = struct {
        fn d(text: []const u8) ?Decimal {
            return Decimal.parse(text);
        }
    }.d;
    try expectSteps(.{ .min = d("0"), .max = d("10"), .step = d("3") }, "5", "UUUDDDDD", "6 9 9 6 3 0 0 0");
    try expectSteps(.{ .base = d("0.1").?, .step = d("0.01") }, "0.1", "UUD", "0.11 0.12 0.11");
    try expectSteps(.{ .base = d("1.005").?, .step = null }, "1.005", "UD", "2.005 1.005");
    try expectSteps(.{ .base = d("-3").?, .max = d("-1") }, "-3", "UUU", "-2 -1 -1");
    try expectSteps(.{ .min = d("5"), .base = d("5").? }, "", "U", "5");
    try expectSteps(.{ .min = d("5"), .base = d("5").? }, "", "D", "5");
    try expectSteps(.{ .max = d("-5") }, "", "U", "-5");
    try expectSteps(.{ .max = d("-5") }, "", "D", "-5");
    try expectSteps(.{ .min = d("5"), .base = d("5").? }, "2", "D", "2");
    try expectSteps(.{ .min = d("5"), .base = d("5").? }, "2", "U", "5");
    try expectSteps(.{ .max = d("5"), .base = d("9").? }, "9", "U", "9");
    try expectSteps(.{ .max = d("5"), .base = d("9").? }, "9", "D", "5");
    try expectSteps(.{ .min = d("0.5"), .base = d("0.5").? }, "1", "UU", "1.5 2.5");
    try expectSteps(.{ .step = d("0.1") }, "1000000", "UU", "1000000.1 1000000.2");
    try expectSteps(.{ .min = d("10"), .max = d("1"), .base = d("10").? }, "5", "UD", "10 1");
    try expectSteps(.{ .step = d("1e-7") }, "1e-7", "UU", "2e-7 3e-7");
    try expectSteps(.{ .step = d("1.5") }, "1.5", "UUD", "3 4.5 3");
    try expectSteps(.{ .step = d("0.3") }, "0", "UUUUD", "0.3 0.6 0.9 1.2 0.9");
    try expectSteps(.{}, "0", "DDU", "-1 -2 -1");
}

test "numbers of any size are read and written as Chrome does" {
    for ([_][2][]const u8{
        .{ "1e18", "1e+18" },
        .{ "1e3", "1e+3" },
        .{ "1000", "1000" },
        .{ "-1e300", "-1e+300" },
        .{ "1e-300", "1e-300" },
        .{ "0.001", "0.001" },
        .{ "0.0000001", "1e-7" },
        .{ "123456789012345678901234", "1.23456789012345678e+23" },
        .{ "0.1234567890123456789012345", "0.123456789012346" },
        .{ "12345678901234567.5", "1.23456789012346e+16" },
        .{ "000000000000000000000012", "12" },
        .{ "0e99999999999", "0" },
        .{ "0.0000000000000000001", "0" },
        .{ "0.000000000000000001", "1e-18" },
        .{ "1e-19", "1e-19" },
        .{ "0.0000000000123456789012", "1.2345678e-11" },
        .{ "0.000000000000123456789", "1.23456e-13" },
        .{ "100000000000000000000.5", "1e+20" },
        .{ "123456789012345678901234.5678", "1.23456789012345678e+23" },
        .{ "1234567890.1234567890123456", "1234567890.12346" },
        .{ "1e-99999999999", "0" },
    }) |case| {
        var buf: [Decimal.max_text]u8 = undefined;
        try testing.expectEqualStrings(case[1], Decimal.parse(case[0]).?.format(&buf));
    }
    for ([_][]const u8{ "1e99999999999", "-", "", "1e", "1e+", "x", "1.2.3" }) |text| try testing.expectEqual(null, Decimal.parse(text));
}

test "steps of numbers that are large or fine end where Chrome's do" {
    const d = Decimal.parse;
    const cases = [_]struct { Range, []const u8, []const u8, []const u8 }{
        .{ .{ .step = d("1e18") }, "5", "1e+18", "-1e+18" },
        .{ .{ .step = d("1e18") }, "25e17", "3e+18", "2e+18" },
        .{ .{ .step = d("1e19") }, "3e19", "4e+19", "2e+19" },
        .{ .{ .step = d("7e20") }, "5", "7e+20", "-7e+20" },
        .{ .{ .step = d("1e-25") }, "5.5", "5.5", "5.5" },
        .{ .{ .step = d("3") }, "1e17", "100000000000000002", "99999999999999996" },
        .{ .{ .max = d("1e300") }, "5", "6", "4" },
        .{ .{ .min = d("1e300"), .base = d("1e300").? }, "1e300", "", "" },
        .{ .{ .max = d("1e18") }, "1e19", "", "1e+18" },
        .{ .{ .step = d("1e29") }, "1e30", "1.1e+30", "9e+29" },
        .{ .{ .step = d("0.3") }, "0.90000000001", "1.2", "0.6" },
        .{ .{ .step = d("1e3") }, "1500", "2000", "1000" },
        .{ .{ .step = d("1e2"), .min = d("1e2"), .max = d("1e3"), .base = d("1e2").? }, "1e2", "2e+2", "" },
    };
    for (cases) |case| for ([_]bool{ true, false }, [_][]const u8{ case[2], case[3] }) |up, wanted| {
        errdefer std.debug.print("{s} {}\n", .{ case[1], up });
        var buf: [Decimal.max_text]u8 = undefined;
        const next = case[0].stepped(d(case[1]), up);
        try testing.expectEqualStrings(wanted, if (next) |number| number.format(&buf) else "");
    };
}

test "a slider takes the nearest number" {
    const d = Decimal.parse;
    const all: Range = .{ .min = d("0"), .max = d("100") };
    var buf: [Decimal.max_text]u8 = undefined;
    const cases = [_]struct { Range, []const u8, []const u8 }{
        .{ all, "33.7", "34" },                                                                                         .{ all, ".5", "1" },
        .{ all, "-4", "0" },                                                                                            .{ all, "400", "100" },
        .{ all, "", "50" },                                                                                             .{ .{ .min = d("0"), .max = d("5"), .step = null }, "", "2.5" },
        .{ .{ .min = d("0"), .max = d("10"), .step = d("4") }, "10", "8" },                                             .{ .{ .min = d("7"), .max = d("3"), .base = d("7").? }, "5", "7" },
        .{ .{ .min = d("1"), .max = d("10"), .step = d("4"), .base = d("1").? }, "3", "5" },                            .{ .{ .min = d("1e18"), .max = d("2e18"), .base = d("1e18").? }, "5", "1e+18" },
        .{ .{ .min = d("0"), .max = d("1e30") }, "", "5e+29" },                                                         .{ .{ .min = d("0"), .max = d("1e30") }, "1e31", "1e+30" },
        .{ .{ .min = d("0"), .max = d("10"), .step = d("1e19") }, "5", "0" },                                           .{ .{ .min = d("0"), .max = d("1e20"), .step = d("3e19") }, "5e19", "6e+19" },
        .{ .{ .min = d("0"), .max = d("1"), .step = d("1e-25") }, "0.5", "0.5" },                                       .{ .{ .min = d("1e21"), .max = d("1e20"), .base = d("1e21").? }, "5", "1e+21" },
        .{ .{ .min = d("0"), .max = d("1e25"), .step = null }, "123456789012345678901234", "1.23456789012345678e+23" }, .{ .{ .min = d("0"), .max = d("1e3") }, "5000", "1000" },
        .{ .{ .min = d("0"), .max = d("1e3"), .step = null }, "5000", "1e+3" },                                         .{ .{ .min = d("-1e300"), .max = d("1e300"), .base = d("-1e300").? }, "", "0" },
        .{ .{ .min = d("0"), .max = d("1e-3") }, "5", "0" },
    };
    for (cases) |case| try testing.expectEqualStrings(case[2], case[0].nearest(d(case[1])).format(&buf));
}

test "a number out of step has one on either side, as far as the limits go" {
    const d = Decimal.parse;
    const cases = [_]struct { Range, []const u8, []const []const u8 }{
        .{ .{ .step = d("3"), .base = d("1").? }, "5", &.{ "4", "7" } },
        .{ .{ .step = d("2"), .base = d("0.5").? }, "3", &.{ "2.5", "4.5" } },
        .{ .{ .step = d("2") }, "-3", &.{ "-4", "-2" } },
        .{ .{ .step = d("100"), .min = d("20"), .max = d("80"), .base = d("20").? }, "50", &.{"20"} },
        .{ .{ .step = d("0.1") }, "0.3", &.{} },
        .{ .{ .step = null }, "0.15", &.{} },
        .{ .{ .step = d("1e18") }, "25e17", &.{ "2e+18", "3e+18" } },
        .{ .{ .step = d("3") }, "1e16", &.{ "9999999999999999", "10000000000000002" } },
        .{ .{ .step = d("3") }, "1e17", &.{} },
        .{ .{ .step = d("0.3") }, "0.90000000001", &.{} },
        .{ .{}, "1.0000001", &.{ "1", "2" } },
        .{ .{}, "1.00000001", &.{} },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case[1]});
        const near = case[0].around(d(case[1]).?);
        try testing.expectEqual(case[2].len > 0, near != null);
        var buf: [Decimal.max_text]u8 = undefined;
        if (near) |n| {
            try testing.expectEqualStrings(case[2][0], n[0].format(&buf));
            try testing.expectEqual(case[2].len > 1, n[1] != null);
            if (n[1]) |above| try testing.expectEqualStrings(case[2][1], above.format(&buf));
        }
    }
}
