//! The text of a script or a style sheet that came as a file: HTML, "fetch a classic script", and CSS
//! Syntax, "determine the fallback encoding". Modules are always UTF-8.

const std = @import("std");
const charset = @import("net").charset;
const ContentType = @import("net").content_type.ContentType;
const loads_mod = @import("loads.zig");
const script_kinds = @import("script_kinds.zig");

const Encoding = charset.Encoding;

pub const FileText = struct {
    text: []const u8,
    made: ?[]u8 = null,

    /// `attribute` is what the element says of the encoding, and `usual` that of its document. The text
    /// can be that of the answer.
    pub fn of(allocator: std.mem.Allocator, answer: *const loads_mod.Response, kind: enum { script, sheet }, attribute: ?[]const u8, usual: Encoding) !FileText {
        const encoding = charset.ofMark(answer.body) orelse
            named(if (answer.header("content-type")) |full| ContentType.parse(full).charset() else null) orelse
            (if (kind == .sheet) ofRule(answer.body) else null) orelse
            named(attribute) orelse
            usual;
        if (encoding == .utf8) return .{ .text = script_kinds.withoutMark(answer.body) };
        const made = try charset.toUtf8(allocator, answer.body, encoding);
        return .{ .text = made, .made = made };
    }

    pub fn deinit(self: *const FileText, allocator: std.mem.Allocator) void {
        if (self.made) |text| allocator.free(text);
    }
};

fn named(label: ?[]const u8) ?Encoding {
    return charset.named(label orelse return null);
}

/// `@charset` at the very start of a sheet.
fn ofRule(bytes: []const u8) ?Encoding {
    const rest = std.mem.cutPrefix(u8, bytes[0..@min(bytes.len, 1024)], "@charset \"") orelse return null;
    const label = rest[0 .. std.mem.indexOf(u8, rest, "\";") orelse return null];
    return switch (charset.ofLabel(label) orelse return null) {
        // It was read as ASCII, so it cannot be that.
        .utf16le, .utf16be => .utf8,
        else => |found| found,
    };
}

test "a file is read as its mark, its server, its rule, its element or its document says" {
    const gpa = std.testing.allocator;
    const Header = @typeInfo(@FieldType(loads_mod.Answer, "headers")).pointer.child;
    for ([_]struct { ?[]const u8, []const u8, ?[]const u8, []const u8 }{
        .{ "text/css; charset=big5", "\xef\xbb\xbf\xc3\xa4", null, "ä" },
        .{ "text/css; charset=koi8-r", "@charset \"utf-8\";\xc1", "utf-8", "@charset \"utf-8\";а" },
        .{ "text/css", "@charset \"koi8-r\";\xc1", "utf-8", "@charset \"koi8-r\";а" },
        .{ null, "@charset 'koi8-r';\xc3\xa4", "utf-8", "@charset 'koi8-r';ä" },
        .{ null, "@charset \"utf-16\";\xc3\xa4", "koi8-r", "@charset \"utf-16\";ä" },
        .{ null, "\xe4", "x-unknown", "ä" },
    }) |case| {
        const header = [_]Header{.{ .name = "content-type", .value = case[0] orelse "" }};
        var answer: loads_mod.Response = try .copy(gpa, "http://a/", .{ .body = case[1], .headers = if (case[0] == null) &.{} else &header });
        defer answer.deinit(gpa);
        const read: FileText = try .of(gpa, &answer, .sheet, case[2], .windows1252);
        defer read.deinit(gpa);
        try std.testing.expectEqualStrings(case[3], read.text);
    }
}
