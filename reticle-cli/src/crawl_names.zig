//! The names of the files that a crawl writes.

const std = @import("std");

const max_words = 80;
/// Of the digest of the address, in bytes. Whoever finds two addresses with the same one overwrites his own page.
const digest_bytes = 8;

/// Small letters, digits and hyphens, a hyphen and a digest: no address makes a name that leads into another
/// directory, that Windows keeps for a device, or that differs from another one by its case only. The same
/// address always has the same name.
pub fn of(gpa: std.mem.Allocator, url: []const u8, extension: []const u8) ![]u8 {
    const start = if (std.mem.indexOf(u8, url, "://")) |at| at + 3 else 0;
    var words: [max_words]u8 = undefined;
    var len: usize = 0;
    var is_apart = false;
    for (url[start..]) |c| {
        if (!std.ascii.isAlphanumeric(c)) {
            is_apart = len > 0;
            continue;
        }
        if (len + @intFromBool(is_apart) >= words.len) break;
        if (is_apart) {
            words[len] = '-';
            len += 1;
            is_apart = false;
        }
        words[len] = std.ascii.toLower(c);
        len += 1;
    }
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(url, &digest, .{});
    const hex = std.fmt.bytesToHex(digest[0..digest_bytes].*, .lower);
    return std.mem.concat(gpa, u8, &.{ words[0..len], if (len > 0) "-" else "", &hex, ".", extension });
}

test of {
    const gpa = std.testing.allocator;
    for ([_][2][]const u8{
        .{ "https://www.example.org/A/b.html?q=1&r=%2F", "www-example-org-a-b-html-q-1-r-2f-" },
        .{ "http://127.0.0.1:8080/", "127-0-0-1-8080-" },
        .{ "http://con/..\\..\\nul", "con-nul-" },
        .{ "http://[::1]/../../etc/passwd", "1-etc-passwd-" },
        .{ "http:///%2e%2e/C:/x \u{e4}\n/.", "2e-2e-c-x-" },
        .{ "://", "" },
        .{ "http://" ++ @as([5000]u8, @splat('A')), &@as([max_words]u8, @splat('a')) },
    }) |case| {
        const name = try of(gpa, case[0], "md");
        defer gpa.free(name);
        errdefer std.debug.print("{s}\n", .{name});
        const words = std.mem.trimEnd(u8, case[1], "-");
        try std.testing.expectEqualStrings(words, name[0..words.len]);
        try std.testing.expectEqual(words.len + @intFromBool(words.len > 0) + 2 * digest_bytes + ".md".len, name.len);
        for (name[0 .. name.len - 3]) |c| try std.testing.expect(std.ascii.isDigit(c) or std.ascii.isLower(c) or c == '-');
    }
    const one = try of(gpa, "http://a/B", "html");
    defer gpa.free(one);
    const other = try of(gpa, "http://a/b", "html");
    defer gpa.free(other);
    try std.testing.expect(!std.ascii.eqlIgnoreCase(one, other));
}
