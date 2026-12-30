//! What `content` puts into a pseudo-element.

const std = @import("std");
const component = @import("specified/component.zig");

const Allocator = std.mem.Allocator;

pub const Item = union(enum) {
    text: []const u8,
    attribute: struct { name: []const u8, lower_name: []const u8, fallback: []const u8 = "" },
    counter: Counter,
    quote: Quote,
};

/// `separator` is null for the innermost counter alone.
pub const Counter = struct { name: []const u8, separator: ?[]const u8 = null, style: []const u8 = "decimal" };

pub const Quote = enum { open, close, no_open, no_close };

/// What `counter-reset`, `counter-increment` or `counter-set` says of one counter.
pub const Change = struct { name: []const u8, by: i32 };

/// The items of a computed value. Null when there is no pseudo-element.
pub fn itemsOf(a: Allocator, value: []const u8) Allocator.Error!?[]const Item {
    const parts = try component.parse(a, value) orelse return null;
    if (parts.len == 0 or parts[0].isAny(&.{ "none", "normal" })) return null;
    var out: std.ArrayList(Item) = .empty;
    for (parts) |*part| {
        // What follows is read out instead.
        if (part.kind == .slash) break;
        if (part.kind == .string) {
            try out.append(a, .{ .text = part.text });
        } else if (part.isFunction("attr") and part.children.len > 0 and part.children[0].kind == .ident) {
            const last = &part.children[part.children.len - 1];
            try out.append(a, .{ .attribute = .{
                .name = part.children[0].text,
                .lower_name = try std.ascii.allocLowerString(a, part.children[0].text),
                .fallback = if (part.children.len > 1 and last.kind == .string) last.text else "",
            } });
        } else if (part.isFunction("counter") or part.isFunction("counters")) {
            if (counterOf(part)) |counter| try out.append(a, .{ .counter = counter });
        } else for ([_][]const u8{ "open-quote", "close-quote", "no-open-quote", "no-close-quote" }, std.enums.values(Quote)) |name, quote| {
            if (part.is(name)) try out.append(a, .{ .quote = quote });
        }
    }
    return out.items;
}

fn counterOf(part: *const component.Component) ?Counter {
    const args = part.children;
    if (args.len == 0 or args[0].kind != .ident) return null;
    var out: Counter = .{ .name = args[0].text };
    var next: usize = 2;
    if (part.isFunction("counters")) {
        if (args.len < 3 or args[2].kind != .string) return null;
        out.separator = args[2].text;
        next = 4;
    }
    if (args.len > next and args[next].kind == .ident) out.style = args[next].text;
    return out;
}

/// The changes of a computed value, where a counter without a number has `default`.
pub fn changesOf(a: Allocator, value: []const u8, default: i32) Allocator.Error![]const Change {
    const parts = try component.parse(a, value) orelse return &.{};
    var out: std.ArrayList(Change) = .empty;
    for (parts) |*part| switch (part.kind) {
        .ident => if (!part.is("none")) try out.append(a, .{ .name = part.text, .by = default }),
        .number => if (out.items.len > 0) {
            out.items[out.items.len - 1].by = std.math.lossyCast(i32, part.number);
        },
        else => {},
    };
    return out.items;
}

/// The marks of each depth that a computed value of `quotes` has.
pub fn marksOf(a: Allocator, value: []const u8) Allocator.Error![]const [2][]const u8 {
    const parts = try component.parse(a, value) orelse return &.{};
    if (parts.len == 1 and parts[0].is("auto")) return &.{ .{ "\u{201C}", "\u{201D}" }, .{ "\u{2018}", "\u{2019}" } };
    const out = try a.alloc([2][]const u8, parts.len / 2);
    for (out, 0..) |*marks, i| marks.* = .{ parts[2 * i].text, parts[2 * i + 1].text };
    return out;
}
