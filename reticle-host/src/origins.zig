//! What is known about where documents came from. History brings documents back without a word to the
//! host, so this goes by origin and not by document.

const std = @import("std");
const net = @import("net");
const headers = @import("headers.zig");

const AddressSpace = net.policy.AddressSpace;

/// Of one page. What comes after that many counts as unknown.
const max_known = 4096;

const Known = struct {
    space: AddressSpace,
    referrer: headers.ReferrerPolicy,
};

pub const Origins = struct {
    map: std.StringHashMapUnmanaged(Known) = .empty,

    pub fn deinit(self: *Origins, gpa: std.mem.Allocator) void {
        var it = self.map.keyIterator();
        while (it.next()) |origin| gpa.free(origin.*);
        self.map.deinit(gpa);
        self.* = undefined;
    }

    /// A name that leads to a public server and then to a private one keeps to what is public, so a page
    /// gains nothing from changing where its name leads. No origin makes place for another one for the same
    /// reason. Documents without a server are not noted, as nobody asks for them.
    pub fn note(self: *Origins, gpa: std.mem.Allocator, url: []const u8, space: AddressSpace, referrer: headers.ReferrerPolicy) !void {
        if (!isNetwork(url)) return;
        const origin = originOf(url);
        if (self.map.getPtr(origin)) |known| {
            known.space = known.space.farther(space);
            known.referrer = referrer;
            return;
        }
        if (self.map.count() == max_known) return;
        try self.map.ensureUnusedCapacity(gpa, 1);
        self.map.putAssumeCapacityNoClobber(try gpa.dupe(u8, origin), .{ .space = space, .referrer = referrer });
    }

    /// Where the server of the page at `url` is. A page without a server, such as a file or what a program
    /// made, counts as one of this machine. That holds for a page that a person or a program made. A frame with
    /// `about:blank`, `srcdoc` or `blob:` has to take the space of the page that made it.
    pub fn spaceOf(self: *const Origins, url: []const u8) AddressSpace {
        if (!isNetwork(url)) return .loopback;
        return if (self.map.get(originOf(url))) |known| known.space else .public;
    }

    pub fn referrerOf(self: *const Origins, url: []const u8) headers.ReferrerPolicy {
        if (self.map.get(originOf(url))) |known| return known.referrer;
        // One that found no place may have asked for less.
        return if (self.map.count() == max_known) .no_referrer else .strict_origin_when_cross_origin;
    }
};

pub fn isNetwork(url: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(url, "http://") or std.ascii.startsWithIgnoreCase(url, "https://");
}

/// The part of an absolute address, in the form that `net.url` writes, that says who the server is.
fn originOf(url: []const u8) []const u8 {
    const start = (std.mem.indexOf(u8, url, "://") orelse return url) + 3;
    return url[0 .. std.mem.indexOfAnyPos(u8, url, start, "/?#") orelse url.len];
}

test "a page remembers so many origins, and what comes after them is unknown" {
    const gpa = std.testing.allocator;
    var origins: Origins = .{};
    defer origins.deinit(gpa);
    try origins.note(gpa, "http://first.test/a", .public, .unsafe_url);
    try origins.note(gpa, "data:text/html,a", .loopback, .unsafe_url);
    try std.testing.expectEqual(1, origins.map.count());
    var buf: [64]u8 = undefined;
    for (0..max_known) |i| try origins.note(gpa, try std.fmt.bufPrint(&buf, "http://{d}.test/", .{i}), .loopback, .origin);
    try std.testing.expectEqual(max_known, origins.map.count());
    try std.testing.expectEqual(.loopback, origins.spaceOf("http://5.test/b"));
    try std.testing.expectEqual(.origin, origins.referrerOf("http://5.test/b"));
    const last = try std.fmt.bufPrint(&buf, "http://{d}.test/", .{max_known - 1});
    try std.testing.expectEqual(.public, origins.spaceOf(last));
    try std.testing.expectEqual(.no_referrer, origins.referrerOf(last));
    // The first one is still held to what it was.
    try origins.note(gpa, "http://first.test/b", .loopback, .origin);
    try std.testing.expectEqual(.public, origins.spaceOf("http://first.test/"));
}
