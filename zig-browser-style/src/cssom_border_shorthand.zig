//! Pure CSSOM border shorthand syntax and specified readback. The caller
//! supplies its tokenizer and existing longhand canonicalizers; no cascade,
//! declaration mutation, or computed/paint policy is owned here.
const std = @import("std");

pub const Group = struct { name: []const u8, members: []const []const u8 };
const block_start = .{ "border-block-start-width", "border-block-start-style", "border-block-start-color" };
const block_end = .{ "border-block-end-width", "border-block-end-style", "border-block-end-color" };
const inline_start = .{ "border-inline-start-width", "border-inline-start-style", "border-inline-start-color" };
const inline_end = .{ "border-inline-end-width", "border-inline-end-style", "border-inline-end-color" };
pub const groups = [_]Group{
    .{ .name = "border-block", .members = &(block_start ++ block_end) },
    .{ .name = "border-inline", .members = &(inline_start ++ inline_end) },
    .{ .name = "border-block-start", .members = &block_start },
    .{ .name = "border-block-end", .members = &block_end },
    .{ .name = "border-inline-start", .members = &inline_start },
    .{ .name = "border-inline-end", .members = &inline_end },
};

pub fn members(name: []const u8) ?[]const []const u8 {
    for (groups) |g| if (std.ascii.eqlIgnoreCase(name, g.name)) return g.members;
    return null;
}

pub const initials = [3][]const u8{ "medium", "none", "currentcolor" };
pub const styles = "none hidden dotted dashed solid double groove ridge inset outset";
pub const Mode = enum { border, outline };

fn keyword(raw: []const u8, words: []const u8) ?[]const u8 {
    var it = std.mem.tokenizeScalar(u8, words, ' ');
    while (it.next()) |word| if (std.ascii.eqlIgnoreCase(word, raw)) return word;
    return null;
}

pub fn Owner(comptime Serial: type, comptime Fault: type) type {
    return struct {
        pub const Codec = struct {
            tokenise: *const fn ([]const u8, [][]const u8) Fault![]const []const u8,
            make: *const fn ([]const u8) Fault!Serial,
            width: *const fn ([]const u8) Fault!Serial,
            color: *const fn ([]const u8) Fault!Serial,
        };
        pub const Parts = struct {
            width: ?Serial = null,
            style: ?Serial = null,
            color: ?Serial = null,

            pub fn withInitials(parts: Parts, comptime codec: Codec) Fault![3]Serial {
                return .{
                    parts.width orelse try codec.make(initials[0]),
                    parts.style orelse try codec.make(initials[1]),
                    parts.color orelse try codec.make(initials[2]),
                };
            }
        };

        pub fn parseTokens(tokens: []const []const u8, mode: Mode, comptime codec: Codec) Fault!Parts {
            if (tokens.len == 0 or tokens.len > 3) return error.Invalid;
            var out: Parts = .{};
            for (tokens) |token| {
                if (keyword(token, if (mode == .outline) styles ++ " auto" else styles)) |style| {
                    if (out.style != null) return error.Invalid;
                    out.style = try codec.make(style);
                } else if (codec.width(token)) |width| {
                    if (out.width != null) return error.Invalid;
                    out.width = width;
                } else |width_err| {
                    if (out.color != null) return error.Invalid;
                    out.color = codec.color(token) catch |color_err| return if (width_err == error.Unsupported and color_err == error.Invalid)
                        width_err
                    else
                        color_err;
                }
            }
            return out;
        }

        /// Recognises a CSS-wide keyword only as the sole raw value. The
        /// caller supplies its own CSS-wide vocabulary to avoid divergence.
        pub fn parseRaw(raw: []const u8, wide: []const u8, comptime codec: Codec) Fault!Parts {
            var storage: [8][]const u8 = undefined;
            const tokens = try codec.tokenise(raw, &storage);
            if (tokens.len == 1) if (keyword(tokens[0], wide)) |word| {
                const value = try codec.make(word);
                return .{ .width = value, .style = value, .color = value };
            };
            return parseTokens(tokens, .border, codec);
        }

        /// The declaration owner checks eligibility, priority, and CSS-wide
        /// consistency before passing canonical, ordered components here.
        pub fn specifiedLogical(first: [3][]const u8, second: ?[3][]const u8) Fault!Serial {
            if (second) |other| {
                for (first, other) |a, b| if (!std.mem.eql(u8, a, b)) return .{};
            }
            var out: Serial = .{};
            for (first, initials) |component, initial| {
                if (std.ascii.eqlIgnoreCase(component, initial)) continue;
                if (out.slice().len != 0) try out.add(" ");
                try out.add(component);
            }
            if (out.slice().len == 0 and second == null) try out.add("medium none currentcolor");
            return out;
        }
    };
}
