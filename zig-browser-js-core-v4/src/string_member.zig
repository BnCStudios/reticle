//! String built-in identity, metadata and Annex B tag dispatch. Enum order
//! is also the native function index; append new entries after existing ones.
const Html = @import("string_html.zig").Wrapper;

pub const Member = enum {
    length,
    includes,
    startsWith,
    endsWith,
    indexOf,
    lastIndexOf,
    slice,
    substring,
    trim,
    trimStart,
    trimEnd,
    trimLeft,
    trimRight,
    toString,
    valueOf,
    at,
    charAt,
    charCodeAt,
    codePointAt,
    concat,
    repeat,
    isWellFormed,
    toWellFormed,
    padStart,
    padEnd,
    substr,
    split,
    replace,
    replaceAll,
    toLowerCase,
    toUpperCase,
    match,
    matchAll,
    search,
    anchor,
    big,
    blink,
    bold,
    fixed,
    fontcolor,
    fontsize,
    italics,
    link,
    small,
    strike,
    sub,
    sup,

    pub fn canonical(method: Member) Member {
        return switch (method) {
            .trimLeft => .trimStart,
            .trimRight => .trimEnd,
            else => method,
        };
    }

    pub fn arity(method: Member) f64 {
        if (method.html()) |wrapper| return if (wrapper.attribute == null) 0 else 1;
        return switch (method) {
            .trim, .trimStart, .trimEnd, .trimLeft, .trimRight, .isWellFormed, .toWellFormed, .valueOf, .toString, .toUpperCase, .toLowerCase => 0,
            .substr, .substring, .slice, .split, .replace, .replaceAll => 2,
            else => 1,
        };
    }

    pub fn html(method: Member) ?Html {
        return switch (method) {
            .anchor => .{ .tag = "a", .attribute = "name" },
            .fontcolor => .{ .tag = "font", .attribute = "color" },
            .fontsize => .{ .tag = "font", .attribute = "size" },
            .link => .{ .tag = "a", .attribute = "href" },
            .bold => .{ .tag = "b" },
            .fixed => .{ .tag = "tt" },
            .italics => .{ .tag = "i" },
            .big, .blink, .small, .strike, .sub, .sup => .{ .tag = @tagName(method) },
            else => null,
        };
    }
};
