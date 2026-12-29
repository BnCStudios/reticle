//! What is known about where documents came from. History brings documents back without a word to the
//! host, so this goes by origin and not by document.

const std = @import("std");
const net = @import("net");
const headers = @import("headers.zig");
const local_files = @import("local_files.zig");

const AddressSpace = net.policy.AddressSpace;

const Known = struct {
    origin: []u8,
    space: AddressSpace,
    referrer: headers.ReferrerPolicy,
};

pub const Origins = struct {
    list: std.ArrayList(Known) = .empty,

    pub fn deinit(self: *Origins, gpa: std.mem.Allocator) void {
        for (self.list.items) |known| gpa.free(known.origin);
        self.list.deinit(gpa);
        self.* = undefined;
    }

    /// A name that leads to a public server and then to a private one keeps to what is public, so a page
    /// gains nothing from changing where its name leads.
    pub fn note(self: *Origins, gpa: std.mem.Allocator, url: []const u8, space: AddressSpace, referrer: headers.ReferrerPolicy) !void {
        const origin = originOf(url);
        if (self.find(origin)) |known| {
            known.space = known.space.farther(space);
            known.referrer = referrer;
            return;
        }
        const own = try gpa.dupe(u8, origin);
        errdefer gpa.free(own);
        try self.list.append(gpa, .{ .origin = own, .space = space, .referrer = referrer });
    }

    /// Where the server of the page at `url` is. A page without a server, such as a file or what a program
    /// made, counts as one of this machine. That holds for a page that a person or a program made. A frame with
    /// `about:blank`, `srcdoc` or `blob:` has to take the space of the page that made it.
    pub fn spaceOf(self: *const Origins, url: []const u8) AddressSpace {
        if (!isNetwork(url)) return .loopback;
        return if (self.find(originOf(url))) |known| known.space else .public;
    }

    pub fn referrerOf(self: *const Origins, url: []const u8) headers.ReferrerPolicy {
        return if (self.find(originOf(url))) |known| known.referrer else .strict_origin_when_cross_origin;
    }

    fn find(self: *const Origins, origin: []const u8) ?*Known {
        for (self.list.items) |*known| if (std.mem.eql(u8, known.origin, origin)) return known;
        return null;
    }
};

pub fn isNetwork(url: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(url, "http://") or std.ascii.startsWithIgnoreCase(url, "https://");
}

/// The part of an absolute address, in the form that `net.url` writes, that says who the server is.
fn originOf(url: []const u8) []const u8 {
    if (local_files.isFile(url)) return "file:";
    const start = (std.mem.indexOf(u8, url, "://") orelse return url) + 3;
    return url[0 .. std.mem.indexOfAnyPos(u8, url, start, "/?#") orelse url.len];
}
