//! Accessors for `members.zig` that show an attribute: HTML, "reflecting content attributes".

const std = @import("std");
const js_mod = @import("js");
const documents = @import("documents.zig");
const members_mod = @import("members.zig");

const Call = members_mod.Call;
const Member = members_mod.Member;
const Value = js_mod.Value;
const accessor = members_mod.accessor;
const boolean = members_mod.boolean;

/// The text of the attribute.
pub fn shown(comptime property: []const u8, comptime attribute: []const u8) Member {
    return accessor(property, Text(attribute).get, Text(attribute).set);
}

/// Whether there is such an attribute.
pub fn flag(comptime property: []const u8, comptime attribute: []const u8) Member {
    return accessor(property, Flag(attribute).get, Flag(attribute).set);
}

/// The address that the attribute stands for.
pub fn address(comptime property: []const u8, comptime attribute: []const u8) Member {
    return accessor(property, Address(attribute).get, Text(attribute).set);
}

/// The one of `known` that the attribute is, without regard to case, or `other`.
pub fn oneOf(comptime property: []const u8, comptime attribute: []const u8, comptime known: []const []const u8, comptime other: []const u8) Member {
    return wordOf(property, attribute, known, other, other);
}

/// The same for an attribute that is not there, `missing`, and one that is none of them, `other`.
pub fn wordOf(comptime property: []const u8, comptime attribute: []const u8, comptime known: []const []const u8, comptime missing: []const u8, comptime other: []const u8) Member {
    return accessor(property, OneOf(attribute, known, missing, other).get, Text(attribute).set);
}

/// An `unsigned long`.
pub fn count(comptime property: []const u8, comptime attribute: []const u8) Member {
    return accessor(property, Count(attribute).get, Count(attribute).set);
}

pub const cross_origin = accessor("crossOrigin", crossOrigin, setCrossOrigin);

pub const referrer_policy = oneOf("referrerPolicy", "referrerpolicy", &.{
    "no-referrer",   "no-referrer-when-downgrade", "same-origin",                     "origin",
    "strict-origin", "origin-when-cross-origin",   "strict-origin-when-cross-origin", "unsafe-url",
}, "");

pub const fetch_priority = oneOf("fetchPriority", "fetchpriority", &.{ "high", "low" }, "auto");

pub fn Text(comptime attribute: []const u8) type {
    return struct {
        pub fn get(it: *Call) !Value {
            return try it.string(it.dom().getAttribute(it.id, attribute) orelse "");
        }

        pub fn set(it: *Call) !Value {
            try it.dom().setAttribute(it.id, attribute, try it.text(0));
            return .undefined;
        }
    };
}

pub fn Flag(comptime attribute: []const u8) type {
    return struct {
        pub fn get(it: *Call) !Value {
            return boolean(it.dom().hasAttribute(it.id, attribute));
        }

        pub fn set(it: *Call) !Value {
            if (it.arg(0).isTruthy()) {
                try it.dom().setAttribute(it.id, attribute, "");
            } else {
                _ = it.dom().removeAttribute(it.id, attribute);
            }
            return .undefined;
        }
    };
}

fn Address(comptime attribute: []const u8) type {
    return struct {
        fn get(it: *Call) !Value {
            const raw = it.dom().getAttribute(it.id, attribute) orelse return try it.shared("");
            const url = try documents.resolveAt(it.bridge, it.id, raw) orelse return try it.string(raw);
            defer it.bridge.allocator.free(url);
            return try it.string(url);
        }
    };
}

fn OneOf(comptime attribute: []const u8, comptime known: []const []const u8, comptime missing: []const u8, comptime other: []const u8) type {
    return struct {
        fn get(it: *Call) !Value {
            const given = it.dom().getAttribute(it.id, attribute) orelse return try it.shared(missing);
            for (known) |word| if (std.ascii.eqlIgnoreCase(given, word)) return try it.shared(word);
            return try it.shared(other);
        }
    };
}

/// HTML, "rules for parsing non-negative integers", up to what a `long` holds.
pub fn parseCount(text: []const u8) ?u31 {
    return std.fmt.parseInt(u31, countDigits(text) orelse return null, 10) catch null;
}

/// The same for an attribute that is "clamped to the range", so no number is too large.
pub fn parseClamped(text: []const u8, least: u31, most: u31) ?u31 {
    const n = std.fmt.parseInt(u31, countDigits(text) orelse return null, 10) catch most;
    return std.math.clamp(n, least, most);
}

/// The digits of a number that is not negative.
fn countDigits(text: []const u8) ?[]const u8 {
    var rest = std.mem.trimStart(u8, text, " \t\r\n\x0c");
    if (rest.len > 0 and (rest[0] == '+' or rest[0] == '-')) {
        const is_negative = rest[0] == '-';
        rest = rest[1..];
        if (is_negative and std.mem.trimStart(u8, digitsOf(rest), "0").len > 0) return null;
    }
    const digits = digitsOf(rest);
    return if (digits.len == 0) null else digits;
}

fn digitsOf(text: []const u8) []const u8 {
    var end: usize = 0;
    while (end < text.len and std.ascii.isDigit(text[end])) end += 1;
    return text[0..end];
}

pub fn countText(buf: *[10]u8, given: u32) []const u8 {
    return std.fmt.bufPrint(buf, "{d}", .{if (given > std.math.maxInt(u31)) 0 else given}) catch unreachable;
}

pub fn Count(comptime attribute: []const u8) type {
    return struct {
        fn get(it: *Call) !Value {
            return members_mod.number(parseCount(it.dom().getAttribute(it.id, attribute) orelse "") orelse 0);
        }

        pub fn set(it: *Call) !Value {
            var buf: [10]u8 = undefined;
            try it.dom().setAttribute(it.id, attribute, countText(&buf, try it.index(0)));
            return .undefined;
        }
    };
}

fn crossOrigin(it: *Call) !Value {
    const given = it.dom().getAttribute(it.id, "crossorigin") orelse return .null_val;
    return try it.shared(if (std.ascii.eqlIgnoreCase(given, "use-credentials")) "use-credentials" else "anonymous");
}

fn setCrossOrigin(it: *Call) !Value {
    if (!it.arg(0).isNullish()) return Text("crossorigin").set(it);
    _ = it.dom().removeAttribute(it.id, "crossorigin");
    return .undefined;
}
