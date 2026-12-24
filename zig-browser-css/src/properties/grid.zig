const std = @import("std");
const grammar = @import("grammar.zig");
const source_text = @import("../source_text.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;

const columns = [2][]const u8{ "grid-column-start", "grid-column-end" };
const rows = [2][]const u8{ "grid-row-start", "grid-row-end" };
const area = [4][]const u8{ "grid-row-start", "grid-column-start", "grid-row-end", "grid-column-end" };

pub const properties = [_]Property{
    .{ .name = "grid-template-columns", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "grid-template-rows", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "grid-column", .supports = grammar.anyValue, .expand = expandLines(&columns), .longhands = &columns, .join = .lines },
    .{ .name = "grid-row", .supports = grammar.anyValue, .expand = expandLines(&rows), .longhands = &rows, .join = .lines },
    .{ .name = "grid-area", .supports = grammar.anyValue, .expand = expandLines(&area), .longhands = &area, .join = .lines },
    .{ .name = "grid-column-start", .supports = grammar.anyValue, .initial = "auto" },
    .{ .name = "grid-column-end", .supports = grammar.anyValue, .initial = "auto" },
    .{ .name = "grid-row-start", .supports = grammar.anyValue, .initial = "auto" },
    .{ .name = "grid-row-end", .supports = grammar.anyValue, .initial = "auto" },
    .{ .name = "grid-auto-flow", .supports = grammar.anyValue, .kind = .keyword, .initial = "row" },
    .{ .name = "grid-auto-columns", .supports = grammar.anyValue, .initial = "auto" },
    .{ .name = "grid-auto-rows", .supports = grammar.anyValue, .initial = "auto" },
};

/// Values between slashes. A missing one is the name of the line it mirrors, or `auto`.
fn expandLines(comptime longhands: []const []const u8) *const fn (std.mem.Allocator, []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    return &struct {
        fn expand(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
            var values: [longhands.len][]const u8 = undefined;
            var count: usize = 0;
            var parts = std.mem.splitScalar(u8, value, '/');
            while (parts.next()) |part| : (count += 1) {
                if (count == longhands.len) return null;
                values[count] = source_text.trimCss(part);
                if (values[count].len == 0 or std.ascii.eqlIgnoreCase(values[count], "span")) return null;
            }
            for (values[count..], count..) |*v, i| {
                const mirrored = values[if (i >= 2) i - 2 else 0];
                v.* = if (isLineName(mirrored)) mirrored else "auto";
            }
            return grammar.assign(allocator, longhands, &values);
        }
    }.expand;
}

/// Whether a grid line is only a name, which also names the opposite edge.
pub fn isLineName(value: []const u8) bool {
    if (value.len == 0 or source_text.matchesAnyIgnoreCase(value, &.{ "auto", "span" })) return false;
    for (value) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c >= 0x80)) return false;
    }
    return !std.ascii.isDigit(value[0]) and !(value[0] == '-' and value.len > 1 and std.ascii.isDigit(value[1]));
}
