//! Which kinds of target a client wants to hear of.

const std = @import("std");

pub const Kind = enum { page, tab, browser };

pub const Filter = std.EnumSet(Kind);

/// Without a filter Chrome leaves out the tabs, which only repeat the pages.
pub const default: Filter = .initMany(&.{.page});

/// The first entry that fits a kind decides, and one without a type fits all.
pub fn parse(value: ?std.json.Value) error{InvalidParams}!Filter {
    const entries = switch (value orelse return default) {
        .array => |array| array.items,
        else => return error.InvalidParams,
    };
    var out: Filter = .empty;
    for (std.enums.values(Kind)) |kind| for (entries) |entry| {
        if (entry != .object) return error.InvalidParams;
        if (entry.object.get("type")) |wanted| {
            if (wanted != .string) return error.InvalidParams;
            if (!std.mem.eql(u8, wanted.string, @tagName(kind))) continue;
        }
        const is_out = if (entry.object.get("exclude")) |exclude| exclude == .bool and exclude.bool else false;
        if (!is_out) out.insert(kind);
        break;
    };
    return out;
}

test parse {
    for ([_]struct { []const u8, error{InvalidParams}!Filter }{
        .{ "[{}]", .full },
        .{ "[]", .empty },
        .{ "[{\"type\":\"page\",\"exclude\":true},{}]", .initMany(&.{ .tab, .browser }) },
        .{ "[{\"type\":\"page\"},{\"type\":\"iframe\"}]", .initMany(&.{.page}) },
        .{ "[1]", error.InvalidParams },
        .{ "{}", error.InvalidParams },
    }) |case| {
        const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, case[0], .{});
        defer parsed.deinit();
        const got = parse(parsed.value);
        if (case[1]) |expected| try std.testing.expect(expected.eql(try got)) else |err| try std.testing.expectError(err, got);
    }
    try std.testing.expect((try parse(null)).eql(default));
}
