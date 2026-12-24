//! Which files to run, in which variants, with which harness files, and which
//! host facilities each target can really offer.

const std = @import("std");
const meta = @import("meta.zig");

const Meta = meta.Meta;

pub const Target = enum { zig, chrome };

pub const Variant = enum {
    default,
    module,
    raw,
    strict,

    pub fn isStrict(self: Variant) bool {
        return self == .strict;
    }
};

pub const strict_prefix = "\"use strict\";\n";

pub const Variants = struct {
    items: [2]Variant,
    len: usize,

    pub fn slice(self: *const Variants) []const Variant {
        return self.items[0..self.len];
    }
};

/// INTERPRETING.md, "Strict Mode": twice unless a flag says otherwise.
pub fn variants(m: *const Meta) Variants {
    if (m.has(.module)) return .{ .items = .{ .module, undefined }, .len = 1 };
    if (m.has(.raw)) return .{ .items = .{ .raw, undefined }, .len = 1 };
    if (m.has(.onlyStrict)) return .{ .items = .{ .strict, undefined }, .len = 1 };
    if (m.has(.noStrict)) return .{ .items = .{ .default, undefined }, .len = 1 };
    return .{ .items = .{ .default, .strict }, .len = 2 };
}

/// Names under `harness/`, in evaluation order.
pub fn harnessFiles(arena: std.mem.Allocator, m: *const Meta) ![]const []const u8 {
    if (m.has(.raw)) return &.{};
    var names: std.ArrayList([]const u8) = .empty;
    try names.appendSlice(arena, &.{ "assert.js", "sta.js" });
    if (m.has(.async)) try names.append(arena, "doneprintHandle.js");
    try names.appendSlice(arena, m.includes);
    return names.items;
}

pub fn isTestFile(path: []const u8) bool {
    return std.mem.endsWith(u8, path, ".js") and std.mem.indexOf(u8, path, "_FIXTURE") == null;
}

pub const Slice = enum { bigint, all };

pub fn selected(slice: Slice, path: []const u8, m: *const Meta) bool {
    return switch (slice) {
        .bigint => isBigIntPath(path) or m.hasFeature("BigInt"),
        .all => std.mem.startsWith(u8, path, "test/language/") or std.mem.startsWith(u8, path, "test/built-ins/"),
    };
}

fn isBigIntPath(path: []const u8) bool {
    if (std.mem.startsWith(u8, path, "test/built-ins/BigInt/")) return true;
    if (std.mem.startsWith(u8, path, "test/language/literals/bigint/")) return true;
    return std.mem.startsWith(u8, path, "test/language/expressions/") and
        std.mem.startsWith(u8, std.fs.path.basenamePosix(path), "bigint");
}

/// Members of `$262` that a target implements with the specified behavior.
pub fn hostMembers(target: Target) []const []const u8 {
    return switch (target) {
        .zig => &.{"evalScript"},
        .chrome => &.{ "evalScript", "createRealm", "detachArrayBuffer", "global", "IsHTMLDDA" },
    };
}

pub const no_modules = "the engine has no entry point for module code";

/// Why a target cannot host a file at all, or null when it must be run. A
/// language or library feature that an engine lacks is never a reason here.
pub fn unsupported(arena: std.mem.Allocator, target: Target, path: []const u8, m: *const Meta, sources: []const []const u8) !?[]const u8 {
    if (target != .chrome) {
        if (m.has(.module)) return no_modules;
        if (m.has(.CanBlockIsFalse) or m.has(.CanBlockIsTrue)) return "the engine does not define [[CanBlock]]";
        if (std.mem.startsWith(u8, path, "test/intl402/")) return "the engine has no ECMA-402";
    } else if (m.has(.CanBlockIsTrue)) {
        return "[[CanBlock]] is false in a page";
    }
    for (sources) |source| {
        if (missingHostMember(target, source)) |name| return try std.fmt.allocPrint(arena, "the host cannot provide $262.{s}", .{name});
    }
    return null;
}

fn missingHostMember(target: Target, source: []const u8) ?[]const u8 {
    const code_start = if (std.mem.indexOf(u8, source, "---*/")) |at| at + 5 else 0;
    var lines = std.mem.splitAny(u8, source[code_start..], "\r\n");
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t"), "//")) continue;
        var from: usize = 0;
        while (std.mem.indexOfPos(u8, line, from, "$262.")) |at| {
            const start = at + "$262.".len;
            var end = start;
            while (end < line.len and (std.ascii.isAlphanumeric(line[end]) or line[end] == '_')) end += 1;
            from = end;
            for (hostMembers(target)) |name| {
                if (std.mem.eql(u8, name, line[start..end])) break;
            } else return line[start..end];
        }
    }
    return null;
}
